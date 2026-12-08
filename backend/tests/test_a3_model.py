"""PANTRYPATH_A3_MODEL: A3 (the shopping list writer) on the local champion (default) or on
the hosted model the .env sets up (LLM_PROVIDER / LLM_MODEL / LLM_API_KEY), with the
local model kept when no hosted model is set up."""

import logging

import pytest

from app.settings import load_settings


@pytest.fixture
def no_env_file(monkeypatch, tmp_path):
    monkeypatch.setenv("PANTRYPATH_ENV_FILE", str(tmp_path / "none.env"))
    monkeypatch.delenv("PANTRYPATH_A3_MODEL", raising=False)
    return monkeypatch


# ------------------------------------------------------------ the setting


def test_a3_stays_local_by_default(no_env_file):
    assert load_settings().a3_model == "local"


def test_a3_can_be_switched_to_the_api(no_env_file):
    no_env_file.setenv("PANTRYPATH_A3_MODEL", " API ")
    assert load_settings().a3_model == "api"


def test_an_unknown_a3_model_is_refused(no_env_file):
    no_env_file.setenv("PANTRYPATH_A3_MODEL", "gemini")
    with pytest.raises(ValueError, match="PANTRYPATH_A3_MODEL"):
        load_settings()


# ------------------------------------------------------------ choosing A3's client


CFG = {"llm": {"temperature": 0.2}}


def hosted(available=True):
    from app.stronger_model import StrongerModel

    if not available:
        return StrongerModel(False, reason="LLM_API_KEY is empty")
    return StrongerModel(True, label="Claude", provider="anthropic", model="claude-haiku-5-5")


@pytest.fixture
def made(monkeypatch):
    """Stands in for the pipeline's provider clients: records what would be built."""
    pytest.importorskip("pantrypath_pipeline")
    calls = []

    def fake(provider, api_key, model, settings):
        calls.append((provider, api_key, model, settings))
        return "HOSTED"

    monkeypatch.setattr("pantrypath_pipeline.llm.make_provider_client", fake)
    monkeypatch.setenv("LLM_API_KEY", "test-key")
    return calls


def test_local_keeps_the_champion(made):
    from app.stronger_model import choose

    assert choose("a3", "local", hosted(), "QWEN", CFG) == ("QWEN", "local")
    assert made == []


def test_api_uses_the_hosted_model(made):
    from app.stronger_model import choose

    client, label = choose("a3", "api", hosted(), "QWEN", CFG)
    assert client == "HOSTED" and label == "Claude (claude-haiku-5-5)"
    assert made == [("anthropic", "test-key", "claude-haiku-5-5", CFG["llm"])]


def test_api_answers_even_when_the_champion_has_no_a3(made):
    from app.stronger_model import choose

    assert choose("a3", "api", hosted(), None, CFG)[0] == "HOSTED"


def test_api_without_a_hosted_model_stays_local_and_says_why(made, caplog):
    from app.stronger_model import choose

    with caplog.at_level(logging.WARNING):
        assert choose("a3", "api", hosted(available=False), "QWEN", CFG) == ("QWEN", "local")
    assert "LLM_API_KEY is empty" in caplog.text and made == []
