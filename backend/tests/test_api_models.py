"""PANTRYPATH_A1_MODEL / PANTRYPATH_A2_MODEL: A1 (reads the chat) and A2 (a dish's
ingredients, and the guided dish plan) on the local champion (default) or on the hosted
model the .env sets up, like PANTRYPATH_A3_MODEL (test_a3_model.py)."""

import logging
from types import SimpleNamespace

import pytest

from app.settings import load_settings


@pytest.fixture
def no_env_file(monkeypatch, tmp_path):
    monkeypatch.setenv("PANTRYPATH_ENV_FILE", str(tmp_path / "none.env"))
    for name in ("PANTRYPATH_A1_MODEL", "PANTRYPATH_A2_MODEL"):
        monkeypatch.delenv(name, raising=False)
    return monkeypatch


# ------------------------------------------------------------ the settings


@pytest.mark.parametrize("task", ["a1", "a2"])
def test_stays_local_by_default(no_env_file, task):
    assert getattr(load_settings(), f"{task}_model") == "local"


@pytest.mark.parametrize("task", ["a1", "a2"])
def test_can_be_switched_to_the_api(no_env_file, task):
    no_env_file.setenv(f"PANTRYPATH_{task.upper()}_MODEL", " API ")
    assert getattr(load_settings(), f"{task}_model") == "api"


@pytest.mark.parametrize("task", ["a1", "a2"])
def test_an_unknown_model_is_refused(no_env_file, task):
    no_env_file.setenv(f"PANTRYPATH_{task.upper()}_MODEL", "claude")
    with pytest.raises(ValueError, match=f"PANTRYPATH_{task.upper()}_MODEL"):
        load_settings()


# ------------------------------------------------------------ choosing the client


CFG = {"llm": {"effort": "low"}}
HOSTED = SimpleNamespace(provider="anthropic", model="claude-haiku-5-5")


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
        return HOSTED

    monkeypatch.setattr("pantrypath_pipeline.llm.make_provider_client", fake)
    monkeypatch.setenv("LLM_API_KEY", "test-key")
    return calls


def test_a1_on_the_api_is_never_cached(made, tmp_path):
    """A1's prompt holds the shopper's chat, and chats are never stored."""
    from app.stronger_model import choose

    client, label = choose("a1", "api", hosted(), "QWEN", CFG)
    assert client is HOSTED and label == "Claude (claude-haiku-5-5)"
    assert made == [("anthropic", "test-key", "claude-haiku-5-5", CFG["llm"])]
    assert list(tmp_path.iterdir()) == []


def test_a2_on_the_api_caches_replies_per_model(made, tmp_path):
    """A2's prompts hold only a dish name: replies are kept like the champion's."""
    from app.stronger_model import choose
    from pantrypath_pipeline.llm import CachedClient

    client, label = choose("a2", "api", hosted(), "QWEN", CFG, cache_dir=tmp_path)
    assert isinstance(client, CachedClient) and client.inner is HOSTED
    assert client.cache.dir == tmp_path / "anthropic-claude-haiku-5-5"
    assert label == "Claude (claude-haiku-5-5)"


@pytest.mark.parametrize("task", ["a1", "a2"])
def test_local_keeps_the_champion(made, task):
    from app.stronger_model import choose

    assert choose(task, "local", hosted(), "QWEN", CFG) == ("QWEN", "local")
    assert made == []


@pytest.mark.parametrize("task", ["a1", "a2"])
def test_without_a_hosted_model_stays_local_and_says_why(made, caplog, task):
    from app.stronger_model import choose

    with caplog.at_level(logging.WARNING):
        assert choose(task, "api", hosted(available=False), "QWEN", CFG) == ("QWEN", "local")
    assert f"PANTRYPATH_{task.upper()}_MODEL=api" in caplog.text
    assert "LLM_API_KEY is empty" in caplog.text and made == []
