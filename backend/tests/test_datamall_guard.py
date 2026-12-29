"""How the API treats LTA DataMall: the account key, the calls it makes and when it stops."""

import httpx
import pytest
import respx
from fastapi.testclient import TestClient

from app.config import Settings, get_settings
from app.limits import RefusalPause, Tally
from app.main import app

LTA = "https://datamall2.mytransport.sg/ltaodataservice"
KEY = "test-key"
ON_DEMAND = ["/v1/bus-arrival/83139", "/v1/ev/123456", "/v1/crowd/NSL", "/v1/lifts"]


@pytest.fixture
def make_client(monkeypatch):
    """A client for the app started with the given env (None removes a variable)."""
    clients = []

    def start(**env):
        monkeypatch.setenv("ENV", "dev")
        monkeypatch.setenv("LTA_ACCOUNT_KEY", KEY)
        monkeypatch.delenv("REDIS_URL", raising=False)
        for name, value in env.items():
            if value is None:
                monkeypatch.delenv(name, raising=False)
            else:
                monkeypatch.setenv(name, value)
        get_settings.cache_clear()
        c = TestClient(app)
        c.__enter__()
        clients.append(c)
        return c

    yield start
    for c in clients:
        c.__exit__(None, None, None)
    get_settings.cache_clear()


class CountingRedis:
    def __init__(self):
        self.calls = 0

    async def get(self, key):
        self.calls += 1

    async def aclose(self):
        pass


def bus(**kw):
    return respx.get(f"{LTA}/v3/BusArrival").mock(**kw)


ok = httpx.Response(200, json={"Services": []})


# The key


@pytest.mark.parametrize("pasted", ["abc123==\n", "  abc123==", "abc\r\n123==", "abc123==\u200b"])
def test_a_key_pasted_with_spaces_or_line_breaks_is_cleaned(pasted):
    s = Settings(
        _env_file=None,
        lta_account_key=pasted,
        datagov_api_key=pasted,
        ura_access_key=pasted,
        geoapify_api_key=pasted,
        qstash_current_signing_key=pasted,
        qstash_next_signing_key=pasted,
    )
    assert s.lta_account_key == s.datagov_api_key == s.ura_access_key == "abc123=="
    assert s.geoapify_api_key == "abc123=="
    assert s.qstash_current_signing_key == s.qstash_next_signing_key == "abc123=="


def test_a_blank_key_counts_as_not_set():
    assert not Settings(_env_file=None, lta_account_key=" \n").lta_account_key


@respx.mock
def test_the_key_goes_to_datamall_only_also_when_it_redirects(make_client):
    elsewhere = respx.get(url__startswith="https://example.com").mock(return_value=ok)
    bus(return_value=httpx.Response(302, headers={"Location": "https://example.com/x"}))
    r = make_client().get("/v1/bus-arrival/83139")
    assert r.status_code == 502
    assert not elsewhere.called


@pytest.mark.parametrize("path", ON_DEMAND)
@respx.mock
def test_without_the_key_nothing_is_asked_and_the_answer_is_503(make_client, path):
    lta = respx.get(url__startswith=LTA).mock(return_value=ok)
    assert make_client(LTA_ACCOUNT_KEY=None).get(path).status_code == 503
    assert not lta.called


# Calls on demand


@pytest.mark.parametrize("path", ["/v1/bus-arrival/8313%0A", "/v1/bus-arrival/83139%0A"])
@respx.mock
def test_a_stop_code_is_exactly_five_digits(make_client, path):
    lta = bus(return_value=ok)
    assert make_client().get(path).status_code == 422
    assert not lta.called


@respx.mock
def test_codes_take_plain_digits_only(make_client):
    lta = respx.get(url__startswith=LTA).mock(return_value=ok)
    c = make_client()
    assert c.get("/v1/bus-arrival/８３１３９").status_code == 422
    assert c.get("/v1/ev/１２３４５６").status_code == 422
    assert c.get("/v1/ev/123456%0A").status_code == 422
    assert not lta.called


@pytest.mark.parametrize("path", [*ON_DEMAND[:3], "/v1/agent/R012345A"])
@respx.mock
def test_answers_kept_in_memory_only_cost_no_redis_command(make_client, path):
    respx.get(url__startswith="https://").mock(return_value=httpx.Response(200, json={}))
    c = make_client()
    redis = CountingRedis()
    app.state.cache._redis = redis
    assert c.get(path).status_code == 200
    assert redis.calls == 0


@respx.mock
def test_one_client_has_a_share_of_the_calls_and_cached_answers_are_free(make_client, caplog):
    lta = bus(return_value=ok)
    c = make_client(LTA_CLIENT_LIMIT="2")
    me = {"CF-Connecting-IP": "203.0.113.9"}
    assert c.get("/v1/bus-arrival/00001", headers=me).status_code == 200
    assert c.get("/v1/bus-arrival/00002", headers=me).status_code == 200
    r = c.get("/v1/bus-arrival/00003", headers=me)
    assert r.status_code == 429
    assert r.headers["Retry-After"] == "60"
    assert c.get("/v1/bus-arrival/00001", headers=me).status_code == 200  # cached
    other = {"CF-Connecting-IP": "198.51.100.7"}
    assert c.get("/v1/bus-arrival/00003", headers=other).status_code == 200
    assert lta.call_count == 3
    # The log says that it happened, not who or what was asked.
    assert "client share" in caplog.text
    server = "\n".join(r.getMessage() for r in caplog.records if r.name.startswith("dailylah"))
    assert "203.0.113.9" not in server and "00003" not in server


@respx.mock
def test_all_clients_together_have_a_cap_per_second(make_client):
    lta = bus(return_value=ok)
    c = make_client(LTA_PER_SECOND="0")
    assert c.get("/v1/bus-arrival/83139").status_code == 503
    assert not lta.called


# When DataMall refuses


@respx.mock
def test_datamall_refusing_again_and_again_pauses_the_calls_and_says_so(make_client, caplog):
    lta = respx.get(url__startswith=LTA).mock(return_value=httpx.Response(401))
    c = make_client()
    for i in range(8):
        assert c.get(f"/v1/bus-arrival/0000{i}").status_code == 502
    assert lta.call_count == 5
    said = [r for r in caplog.records if "DataMall refused" in r.getMessage()]
    assert len(said) == 1
    assert "401" in said[0].getMessage()
    assert KEY not in caplog.text


def test_a_refusal_now_and_then_does_not_pause():
    now = [0.0]
    p = RefusalPause(after=3, seconds=60, clock=lambda: now[0])
    for status in (401, 403, 200, 429, 401):
        assert p.record(status) is False
    assert not p.paused()
    assert p.record(403) is True
    assert p.paused()
    now[0] = 60.0
    assert not p.paused()
    assert p.record(401) is True  # still refused: one try, then wait again
    now[0] = 120.0
    assert p.record(200) is False
    assert p.record(401) is False  # it answered in between: counted from the start


def test_other_errors_are_not_refusals():
    p = RefusalPause(after=1, seconds=60)
    assert p.record(500) is False
    assert not p.paused()


def test_the_tally_reports_at_most_once_a_minute():
    now = [100.0]
    t = Tally(clock=lambda: now[0])
    assert t.add("busy") == "busy 1"
    assert t.add("busy") is None
    now[0] = 130.0
    assert t.add("client share") is None
    now[0] = 160.0
    assert t.add("busy") == "busy 2, client share 1"


# The poll endpoint


@respx.mock
def test_the_poll_needs_a_signature_unless_env_says_dev(make_client):
    c = make_client(ENV=None, QSTASH_CURRENT_SIGNING_KEY=None, QSTASH_NEXT_SIGNING_KEY=None)
    assert c.post("/internal/poll").status_code == 401
    r = c.post("/internal/poll", headers={"Upstash-Signature": "x.y.z"})
    assert r.status_code == 401
