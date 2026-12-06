"""The model monitor: has the data shifted, or has the deployed champion decayed, since the
champion was chosen? If so, the model pipeline runs again (evaluation and selection,
release off: releases stay by hand) and an alert says which check fired.

Retraining here means re-running evaluation and selection on the pre-trained model; no
weights are trained. The checks, with thresholds in configs/monitoring.yaml:
- data_shift: the catalog's DVC hashes (the committed .dvc pointers) against those at the
  champion's commit (registry/champion.json git_commit), and the data pipeline's
  reports/stats.json now against that commit's copy, with drift.py's comparisons. Git
  only, no DVC pull.
- decay: the champion on the CI evaluation slice (`select final --ci`, gates.yaml ci)
  against gates.yaml. The workflow runs the evaluation and passes its final.json here.
  When it couldn't run (no DVC access, Ollama down) the check is "unavailable", never a
  pass.

    python -m pantrypath_ml.monitor check [--decay-final reports/final/<id>-ci/final.json
        | --decay-unavailable REASON | --decay-skipped] [--simulate data_shift|decay]

Writes reports/monitor/<id>/monitor.json and monitor.md and prints the decision as one
line of JSON: which checks fired or were unavailable, whether to start the model
pipeline, and the alert's event and subject (for pantrypath_ml.notify).
"""

import argparse
import json
import logging
import subprocess
from collections.abc import Callable
from pathlib import Path
from typing import Any

import yaml

from pantrypath_ml import config
from pantrypath_ml.reporting import new_run_id, write_json
from pantrypath_pipeline.config import Config
from pantrypath_pipeline.logging_setup import setup_logging
from pantrypath_pipeline.validate import drift

log = logging.getLogger(__name__)

CHECKS = ("data_shift", "decay")
OK, FIRED, UNAVAILABLE, SKIPPED = "ok", "fired", "unavailable", "skipped"
# A file's text at some version, or None when it doesn't exist there
Reader = Callable[[str], str | None]


def repo_root() -> Path:
    return config.ML_HOME.parent


def read_worktree(root: Path) -> Reader:
    def read(path: str) -> str | None:
        file = root / path
        return file.read_text() if file.is_file() else None
    return read


def read_at_commit(root: Path, commit: str) -> Reader:
    """Files as they were at `commit` (`git show`)."""
    def read(path: str) -> str | None:
        out = subprocess.run(["git", "show", f"{commit}:{path}"], cwd=root,
                             capture_output=True, text=True)
        return out.stdout if out.returncode == 0 else None
    return read


def commit_exists(root: Path, commit: str) -> bool:
    out = subprocess.run(["git", "cat-file", "-e", f"{commit}^{{commit}}"], cwd=root,
                         capture_output=True)
    return out.returncode == 0


def dvc_hash(text: str | None) -> str | None:
    """The md5 of a .dvc pointer's first output."""
    if text is None:
        return None
    outs = (yaml.safe_load(text) or {}).get("outs") or [{}]
    return outs[0].get("md5")


def check(name: str, status: str, reasons: list[str], **details: Any) -> dict[str, Any]:
    return {"check": name, "status": status, "reasons": reasons, **details}


# ---------------------------------------------------------------- the checks


def data_shift(mon: Config, pipeline: Config, now: Reader, then: Reader) -> dict[str, Any]:
    """The catalog's DVC hashes and the data pipeline's statistics, now (`now`) against the
    champion's commit (`then`)."""
    settings = mon["data_shift"]
    reasons: list[str] = []
    hashes = {}
    for path in settings["catalog"]:
        before, after = dvc_hash(then(path)), dvc_hash(now(path))
        hashes[path] = {"champion": before, "now": after}
        if before != after:
            name = Path(path).name.removesuffix(".dvc")
            reasons.append(f"{name}: DVC hash {before or 'not tracked'} at the champion's "
                           f"commit, {after or 'not tracked'} now")
    stats_now, stats_then = read_json(now, settings["stats"]), read_json(then, settings["stats"])
    drift_checks: list[dict[str, Any]] = []
    notes = []
    if stats_now is None:
        notes.append(f"{settings['stats']} not found: statistics not compared")
    else:
        if stats_then is None:
            notes.append(f"{settings['stats']} not at the champion's commit: only the cuisine "
                         "quotas are checked")
        # drift.py's comparisons with the monitor's thresholds; the quotas stay the pipeline's
        dcfg = Config({**pipeline.data, "drift": settings["thresholds"]}, pipeline.home)
        drift_checks = drift.compare(stats_now, stats_then, dcfg)
        fire_on = set(settings["fire_on"])
        reasons += [drift.describe(c) for c in drift_checks if c["status"] in fire_on]
    # Without today's statistics only half the check ran: not a pass
    status = FIRED if reasons else UNAVAILABLE if stats_now is None else OK
    return check("data_shift", status, reasons or (notes if status == UNAVAILABLE else []),
                 notes=notes, catalog=hashes,
                 drift=[c for c in drift_checks if c["status"] != drift.OK])


def read_json(read: Reader, path: str) -> dict | None:
    text = read(path)
    return json.loads(text) if text is not None else None


def decay(final: dict[str, Any] | None, *, unavailable: str | None = None,
          skipped: bool = False) -> dict[str, Any]:
    """The champion's CI evaluation (a final.json of kind "ci") against the gates."""
    if skipped:
        return check("decay", SKIPPED, ["not run: the evaluation was switched off for this run"])
    if final is None:
        return check("decay", UNAVAILABLE,
                     [unavailable or "no evaluation report: the CI evaluation didn't run"])
    failures = [f"{task}: {problem}" for task, verdict in final["gates"].items()
                for problem in verdict["failures"]]
    if not final["passed"] and not failures:
        failures = ["a gate failed (see final.md)"]
    warnings = [f"{task}: {w}" for task, verdict in final["gates"].items()
                for w in verdict.get("warnings", [])]
    return check("decay", OK if final["passed"] else FIRED, failures,
                 final_id=final["final_id"], kind=final["kind"], warnings=warnings,
                 metrics=final["metrics"])


# ---------------------------------------------------------------- the decision


def decide(checks: list[dict[str, Any]], simulate: str | None = None) -> dict[str, Any]:
    """Which checks fired; start the model pipeline when one did (or one is simulated); alert
    when one fired or couldn't run."""
    fired = [c["check"] for c in checks if c["status"] == FIRED]
    unavailable = [c["check"] for c in checks if c["status"] == UNAVAILABLE]
    triggers = list(fired)
    if simulate and simulate not in fired:
        triggers.append(f"{simulate} (simulated)")
    dispatch = bool(triggers)
    if dispatch:
        event = "retrain_triggered"
        subject = "retraining triggered by " + ", ".join(triggers)
        if unavailable:
            subject += f"; {', '.join(unavailable)} check couldn't run"
    elif unavailable:
        event = "failure"
        subject = f"model monitor: {', '.join(unavailable)} check couldn't run"
    else:
        event = None
        subject = "model monitor: no check fired"
    return {"fired": fired, "simulated": simulate, "unavailable": unavailable,
            "dispatch": dispatch, "alert": event is not None, "event": event,
            "subject": subject}


def render(decision: dict[str, Any], checks: list[dict[str, Any]],
           champion: dict[str, Any]) -> str:
    lines = [f"# {decision['subject']}", "",
             f"Champion: `{champion['candidate']}` {champion['quantization']}, prompts "
             f"{', '.join(f'{t} `{v}`' for t, v in champion['prompt_versions'].items())}, "
             f"final `{champion.get('final_id')}`, commit `{champion.get('git_commit')}`.", "",
             "| Check | Status | Why |", "|---|---|---|"]
    for c in checks:
        why = "<br>".join(c["reasons"]) or "within the thresholds"
        lines.append(f"| {c['check']} | {c['status']} | {why} |")
    if decision["simulated"]:
        lines += ["", f"Simulated: `{decision['simulated']}` fired on request (monitor.yml "
                  "`simulate`), whatever the check found."]
    for c in checks:
        for note in c.get("notes", []):
            lines += ["", f"Note ({c['check']}): {note}"]
        if c.get("warnings"):
            lines += ["", f"Warnings ({c['check']}): " + "; ".join(c["warnings"])]
    lines += ["", ("Next: the model pipeline runs again with release off (evaluation and "
                   "selection). A release stays by hand." if decision["dispatch"] else
                   "Next: nothing started.")]
    if decision["unavailable"]:
        lines += ["", "A check that couldn't run is not a pass: fix the cause (the run's log) "
                  "and run the monitor again."]
    return "\n".join(lines) + "\n"


# ---------------------------------------------------------------- CLI


def run(*, champion_path: Path, decay_final: Path | None, decay_unavailable: str | None,
        decay_skipped: bool, simulate: str | None, out: Path) -> dict[str, Any]:
    mon = config.load("monitoring")
    champion = json.loads(champion_path.read_text())["champion"]
    root = repo_root()
    commit = champion.get("git_commit") or "unknown"
    if commit == "unknown" or not commit_exists(root, commit):
        shift = check("data_shift", UNAVAILABLE, [f"the champion's commit {commit} isn't in "
                      "this checkout (a shallow clone? check out with full history)"])
    else:
        shift = data_shift(mon, config.pipeline_config(), read_worktree(root),
                           read_at_commit(root, commit))
    final = json.loads(decay_final.read_text()) if decay_final and decay_final.is_file() else None
    if decay_final and final is None and not decay_unavailable:
        decay_unavailable = f"{decay_final} not found: the CI evaluation stopped early"
    checks = [shift, decay(final, unavailable=decay_unavailable, skipped=decay_skipped)]
    decision = decide(checks, simulate)
    write_json(out / "monitor.json", {**decision, "checks": checks,
                                      "champion_commit": commit})
    (out / "monitor.md").write_text(render(decision, checks, champion))
    for c in checks:
        log.info("%s: %s%s", c["check"], c["status"],
                 f" ({'; '.join(c['reasons'])})" if c["reasons"] else "")
    return decision


def main(argv: list[str] | None = None) -> int:
    from pantrypath_ml.select import CHAMPION

    parser = argparse.ArgumentParser(prog="pantrypath_ml.monitor",
                                     description=__doc__.splitlines()[0])
    parser.add_argument("command", choices=["check"])
    parser.add_argument("--champion", type=Path, default=CHAMPION)
    group = parser.add_mutually_exclusive_group()
    group.add_argument("--decay-final", type=Path,
                       help="final.json of the champion's CI evaluation (select final --ci)")
    group.add_argument("--decay-unavailable", metavar="REASON",
                       help="the CI evaluation couldn't run, and why")
    group.add_argument("--decay-skipped", action="store_true",
                       help="the CI evaluation was switched off for this run")
    parser.add_argument("--simulate", choices=CHECKS,
                        help="act as if this check fired (the alert says it's simulated)")
    parser.add_argument("--out", type=Path, help="default reports/monitor/<id>/")
    args = parser.parse_args(argv)
    setup_logging()
    if not (args.decay_final or args.decay_unavailable or args.decay_skipped):
        parser.error("say what happened to the decay check: --decay-final, "
                     "--decay-unavailable or --decay-skipped")
    out = args.out or config.REPORTS / "monitor" / new_run_id("monitor")
    decision = run(champion_path=args.champion, decay_final=args.decay_final,
                   decay_unavailable=args.decay_unavailable, decay_skipped=args.decay_skipped,
                   simulate=args.simulate, out=out)
    print(json.dumps({**decision, "report": str(out)}))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
