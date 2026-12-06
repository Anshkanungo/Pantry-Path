"""The model monitor: data shift, decay, and when it starts the model pipeline and alerts."""

import json
import subprocess
from pathlib import Path

import pytest

from pantrypath_ml import config, monitor, notify
from pantrypath_pipeline.config import Config

ML_HOME = Path(__file__).resolve().parents[1]  # the real ml/ (config.ML_HOME is a temp copy)

PROFILES = "data-pipeline/data/processed/dish_profiles.json.dvc"
SQLITE = "data-pipeline/data/processed/pantrypath.sqlite.dvc"
STATS = "data-pipeline/reports/stats.json"
QUOTAS = {"american": 3, "european": 1}


def pointer(md5: str, path: str = "dish_profiles.json") -> str:
    return f"outs:\n- md5: {md5}\n  size: 10\n  hash: md5\n  path: {path}\n"


def stats(off_rows: int = 400_000, allergens: float = 0.6) -> str:
    return json.dumps({
        "off": {"rows": off_rows, "evidence_rate": {"allergens": allergens}},
        "catalog": {"dishes": 4, "ingredients_total": 40, "cuisine": dict(QUOTAS)},
    })


def files(md5: str = "aaa", **kw) -> dict[str, str]:
    return {PROFILES: pointer(md5), SQLITE: pointer("bbb", "pantrypath.sqlite"),
            STATS: stats(**kw)}


@pytest.fixture
def mon() -> Config:
    return config.load("monitoring")


@pytest.fixture
def pipeline(tmp_path) -> Config:
    return Config({"catalog": {"quotas": dict(QUOTAS)}}, tmp_path)


def shift(mon, pipeline, now: dict, then: dict) -> dict:
    return monitor.data_shift(mon, pipeline, now.get, then.get)


def final(passed: bool = True, failures: list[str] | None = None) -> dict:
    return {"final_id": "20261205T000000Z-ci", "kind": "ci", "passed": passed,
            "metrics": {"a1": {"allergens_captured": 1.0 if passed else 0.9}},
            "gates": {"a1": {"passed": passed, "failures": failures or [],
                             "warnings": ["bias gap not measurable (insufficient data)"]},
                      "a2": {"passed": True, "failures": [], "warnings": []}}}


# ---------------------------------------------------------------- data shift


def test_dvc_hash_reads_the_pointer():
    assert monitor.dvc_hash(pointer("076bc5")) == "076bc5"
    assert monitor.dvc_hash(None) is None


def test_same_data_as_the_champion_is_ok(mon, pipeline):
    result = shift(mon, pipeline, files(), files())
    assert result["status"] == monitor.OK and result["reasons"] == []
    assert result["catalog"][PROFILES] == {"champion": "aaa", "now": "aaa"}


def test_a_new_catalog_version_fires(mon, pipeline):
    result = shift(mon, pipeline, files(md5="ccc"), files(md5="aaa"))
    assert result["status"] == monitor.FIRED
    assert result["reasons"] == ["dish_profiles.json: DVC hash aaa at the champion's commit, "
                                 "ccc now"]


def test_a_catalog_file_the_champion_never_had_fires(mon, pipeline):
    then = files()
    del then[SQLITE]
    result = shift(mon, pipeline, files(), then)
    assert result["status"] == monitor.FIRED
    assert "pantrypath.sqlite: DVC hash not tracked" in result["reasons"][0]


def test_statistics_drift_uses_drift_py_with_the_monitors_thresholds(mon, pipeline):
    # 40% fewer products: over fail_row_change (0.30); allergen evidence +10 points: a warning
    result = shift(mon, pipeline, files(off_rows=240_000, allergens=0.7), files())
    assert result["status"] == monitor.FIRED
    assert any(r.startswith("off.rows: 400000 -> 240000 (-40.0%)") for r in result["reasons"])
    assert any(r.startswith("off.evidence_rate.allergens") for r in result["reasons"])
    assert {c["status"] for c in result["drift"]} == {"failed", "warning"}


def test_fire_on_failed_ignores_warnings(mon, pipeline):
    mon.data["data_shift"]["fire_on"] = ["failed"]
    small = shift(mon, pipeline, files(off_rows=340_000), files())  # -15%: a warning only
    assert small["status"] == monitor.OK and small["drift"][0]["status"] == "warning"
    assert shift(mon, pipeline, files(off_rows=200_000), files())["status"] == monitor.FIRED


def test_a_cuisine_off_its_quota_fires(mon, pipeline):
    pipeline.data["catalog"]["quotas"]["european"] = 2
    result = shift(mon, pipeline, files(), files())
    assert result["reasons"] == ["catalog.cuisine.european: 1 dishes, quota 2"]


def test_no_statistics_at_the_champions_commit_is_noted(mon, pipeline):
    then = files()
    del then[STATS]
    result = shift(mon, pipeline, files(), then)
    assert result["status"] == monitor.OK
    assert "only the cuisine quotas are checked" in result["notes"][0]


def test_no_statistics_now_is_not_a_pass(mon, pipeline):
    now = files()
    del now[STATS]
    result = shift(mon, pipeline, now, files())
    assert result["status"] == monitor.UNAVAILABLE
    assert result["reasons"] == [f"{STATS} not found: statistics not compared"]
    now[PROFILES] = pointer("ccc")  # a catalog change still fires
    assert shift(mon, pipeline, now, files())["status"] == monitor.FIRED


# ---------------------------------------------------------------- decay


def test_the_champion_record_runs_as_the_ci_evaluations_setting(monkeypatch):
    """monitor.yml passes the champion (`jq .champion registry/champion.json`) to
    `select final --ci --proposed`; its report is what decay reads."""
    from pantrypath_ml import bias, evaluate_a1, evaluate_a2, evaluate_a3, select

    calls = []

    def fake_run(task):
        def run(candidate, split, **kw):
            calls.append((task, candidate, split, kw["limit"], kw["variant"]))
            hard = config.load("gates")["hard"][task]
            return {"run_id": kw["run_id"], "params": {"prompt_version": f"{task}/1"},
                    "cases": kw["limit"], **{m: rule.get("min", 0.0) for m, rule in hard.items()}}
        return run
    for module, task in ((evaluate_a1, "a1"), (evaluate_a2, "a2"), (evaluate_a3, "a3")):
        monkeypatch.setattr(module, "run", fake_run(task))
    gap = {"largest_gap": {"allergens_captured": {"gap": None}, "recall": {"gap": None}}}
    monkeypatch.setattr(bias, "run", lambda *a, **k: {"a1": gap, "a2": gap})
    record = json.loads((ML_HOME / "registry" / "champion.json").read_text())["champion"]
    result = select.final(record, ci=True, use_mlflow=False)
    limits = config.load("gates")["ci"]["limit"]
    assert [(t, s, n) for t, _, s, n, _ in calls] == [
        ("a1", "dev", limits["a1"]), ("a2", "dev", limits["a2"]), ("a3", "dev", limits["a3"])]
    assert {c[4] for c in calls} == {record[t]["prompt_variant"] for t in ("a1", "a2", "a3")}
    assert result["kind"] == "ci" and result["passed"]
    assert monitor.decay(result)["status"] == monitor.OK


def test_decay_passes_fires_or_says_why_it_couldnt_run():
    assert monitor.decay(final())["status"] == monitor.OK
    fired = monitor.decay(final(False, ["allergens_captured 0.9 < 1.0"]))
    assert fired["status"] == monitor.FIRED
    assert fired["reasons"] == ["a1: allergens_captured 0.9 < 1.0"]
    assert fired["warnings"] == ["a1: bias gap not measurable (insufficient data)"]
    missing = monitor.decay(None, unavailable="the dish catalog couldn't be pulled")
    assert missing["status"] == monitor.UNAVAILABLE
    assert missing["reasons"] == ["the dish catalog couldn't be pulled"]
    assert monitor.decay(None)["status"] == monitor.UNAVAILABLE  # never a silent pass
    assert monitor.decay(None, skipped=True)["status"] == monitor.SKIPPED


# ---------------------------------------------------------------- decision


def status(name: str, value: str) -> dict:
    return monitor.check(name, value, [])


def test_nothing_fired_starts_nothing_and_sends_no_alert():
    decision = monitor.decide([status("data_shift", "ok"), status("decay", "ok")])
    assert decision["dispatch"] is False and decision["alert"] is False
    assert decision["event"] is None
    skipped = monitor.decide([status("data_shift", "ok"), status("decay", "skipped")])
    assert skipped["dispatch"] is False and skipped["alert"] is False


def test_a_fired_check_starts_the_pipeline_and_names_the_check():
    decision = monitor.decide([status("data_shift", "fired"), status("decay", "ok")])
    assert decision["dispatch"] and decision["alert"]
    assert decision["event"] == "retrain_triggered" and decision["fired"] == ["data_shift"]
    assert decision["subject"] == "retraining triggered by data_shift"
    both = monitor.decide([status("data_shift", "fired"), status("decay", "fired")])
    assert both["subject"] == "retraining triggered by data_shift, decay"


def test_simulate_fires_and_says_so():
    decision = monitor.decide([status("data_shift", "ok"), status("decay", "ok")],
                              simulate="decay")
    assert decision["dispatch"] and decision["fired"] == []
    assert decision["subject"] == "retraining triggered by decay (simulated)"
    real = monitor.decide([status("data_shift", "fired"), status("decay", "ok")],
                          simulate="data_shift")
    assert real["subject"] == "retraining triggered by data_shift"  # not listed twice


def test_an_unavailable_check_alerts_but_starts_nothing():
    decision = monitor.decide([status("data_shift", "ok"), status("decay", "unavailable")])
    assert decision["dispatch"] is False and decision["alert"] is True
    assert decision["event"] == "failure" and decision["unavailable"] == ["decay"]
    assert decision["subject"] == "model monitor: decay check couldn't run"
    mixed = monitor.decide([status("data_shift", "fired"), status("decay", "unavailable")])
    assert mixed["dispatch"] and mixed["event"] == "retrain_triggered"
    assert mixed["subject"] == ("retraining triggered by data_shift; decay check couldn't run")


def test_notify_knows_the_monitors_event():
    assert notify.notify("retrain_triggered", "retraining triggered by decay", "") == {
        "emailed": False, "slack": False}


# ---------------------------------------------------------------- end to end (real git)


def git(root, *args: str) -> str:
    return subprocess.run(["git", "-c", "user.name=test", "-c", "user.email=test@example.com",
                           "-c", "commit.gpgsign=false", *args], cwd=root, check=True,
                          capture_output=True, text=True).stdout.strip()


def write_files(root, contents: dict[str, str]) -> None:
    for path, text in contents.items():
        (root / path).parent.mkdir(parents=True, exist_ok=True)
        (root / path).write_text(text)


def test_check_compares_with_the_champions_commit(tmp_path, monkeypatch, pipeline, capsys):
    root = config.ML_HOME.parent  # the temp copy of the repo (conftest)
    monkeypatch.setattr(config, "pipeline_config", lambda: pipeline)
    git(root, "init", "-q")
    write_files(root, files())
    git(root, "add", "-A")
    git(root, "commit", "-qm", "champion")
    champion = tmp_path / "champion.json"
    champion.write_text(json.dumps({"champion": {
        "candidate": "qwen3-4b", "quantization": "4bit", "final_id": "f1",
        "prompt_versions": {"a1": "parse_request/1"}, "git_commit": git(root, "rev-parse",
                                                                        "HEAD")}}))
    write_files(root, {PROFILES: pointer("ccc")})  # a new catalog version since
    git(root, "commit", "-qam", "new catalog")

    out = tmp_path / "report"
    assert monitor.main(["check", "--champion", str(champion), "--out", str(out),
                         "--decay-unavailable", "the dish catalog couldn't be pulled"]) == 0
    decision = json.loads(capsys.readouterr().out)
    assert decision["fired"] == ["data_shift"] and decision["unavailable"] == ["decay"]
    assert decision["dispatch"] and decision["event"] == "retrain_triggered"
    md = (out / "monitor.md").read_text()
    assert "| data_shift | fired | dish_profiles.json: DVC hash aaa" in md
    assert "| decay | unavailable | the dish catalog couldn't be pulled |" in md
    assert json.loads((out / "monitor.json").read_text())["checks"][0]["status"] == "fired"


def test_check_without_the_champions_commit_is_unavailable(tmp_path, monkeypatch, pipeline,
                                                           capsys):
    root = config.ML_HOME.parent
    monkeypatch.setattr(config, "pipeline_config", lambda: pipeline)
    git(root, "init", "-q")
    champion = tmp_path / "champion.json"
    champion.write_text(json.dumps({"champion": {
        "candidate": "qwen3-4b", "quantization": "4bit", "prompt_versions": {},
        "git_commit": "0" * 40}}))
    report = tmp_path / "final.json"
    report.write_text(json.dumps(final()))
    monitor.main(["check", "--champion", str(champion), "--out", str(tmp_path / "r"),
                  "--decay-final", str(report)])
    decision = json.loads(capsys.readouterr().out)
    assert decision["unavailable"] == ["data_shift"] and decision["dispatch"] is False
    assert decision["event"] == "failure"


def test_check_needs_to_know_what_happened_to_decay(tmp_path):
    with pytest.raises(SystemExit):
        monitor.main(["check", "--champion", str(tmp_path / "champion.json")])
