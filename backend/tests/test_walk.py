"""/v1/walk: the last walk of a trip on OneMap's walking route."""

import json
import logging
from pathlib import Path

import httpx
import pytest
import respx
from fastapi.testclient import TestClient

from app.config import get_settings
from app.limits import RateGate
from app.main import app, redact_access_path
from app.walk import compact_walk

ROUTE = "https://www.onemap.gov.sg/api/public/routingsvc/route"
TOKEN = "https://www.onemap.gov.sg/api/auth/post/getToken"
EXAMPLE = json.loads(
    (Path(__file__).resolve().parents[2] / "contracts" / "v1" / "walk.json").read_text()
)
UPSTREAM = EXAMPLE["upstream"]
ENDS = {"from_lat": 1.293123, "from_lng": 103.852456, "to_lat": 1.294234, "to_lng": 103.849412}


@pytest.fixture
def client(monkeypatch):
    monkeypatch.setenv("ENV", "dev")
    monkeypatch.setenv("ONEMAP_EMAIL", "dev@example.com")
    monkeypatch.setenv("ONEMAP_PASSWORD", "x")
    monkeypatch.delenv("REDIS_URL", raising=False)
    get_settings.cache_clear()
    with TestClient(app) as c:
        yield c
    get_settings.cache_clear()


def mock(**kw):
    respx.post(TOKEN).mock(
        return_value=httpx.Response(
            200, json={"access_token": "T", "expiry_timestamp": "9999999999"}
        )
    )
    return respx.get(ROUTE).mock(**kw)


def ok():
    return mock(return_value=httpx.Response(200, json=UPSTREAM))


@respx.mock
def test_answer_is_cut_down_and_cached(client):
    route = ok()
    r = client.get("/v1/walk", params=ENDS)
    assert r.status_code == 200, r.text
    data = r.json()["data"]
    assert data["metres"] == 395 and data["line"] == UPSTREAM["route_geometry"]
    assert data["steps"][0] == {
        "t": "Right",
        "r": "STAMFORD ROAD",
        "m": 210,
        "la": 1.29314,
        "lo": 103.85248,
    }
    sent = route.calls[0].request.url.params
    assert sent["start"] == "1.2931,103.8525" and sent["end"] == "1.2942,103.8494"
    assert sent["routeType"] == "walk"
    # Another door of the same building: the same answer, no second call.
    assert client.get("/v1/walk", params={**ENDS, "to_lat": 1.29424}).status_code == 200
    assert route.call_count == 1


@respx.mock
def test_neither_end_reaches_the_log(client, caplog):
    route = ok()
    with caplog.at_level(logging.DEBUG):
        assert client.get("/v1/walk", params=ENDS).status_code == 200
        route.mock(return_value=httpx.Response(500))
        assert client.get("/v1/walk", params={**ENDS, "to_lat": 1.2955}).status_code == 502
    ours = [r.getMessage() for r in caplog.records if ROUTE in r.getMessage()]
    assert ours, "httpx logs the call"
    assert not any("1.29" in m or "103.8" in m for m in ours)
    assert redact_access_path("/v1/walk?from_lat=1.2931") == "/v1/walk"


@pytest.mark.parametrize(
    "change",
    [
        {"from_lat": 3.1},
        {"to_lng": 100},
        {"to_lat": "nan"},
        {"to_lat": 1.35},  # over 3 km away
        {"to_lat": "x"},
    ],
)
@respx.mock
def test_bad_ends_are_refused_without_a_call(client, change):
    route = ok()
    assert client.get("/v1/walk", params={**ENDS, **change}).status_code == 422
    assert route.call_count == 0


@respx.mock
def test_no_route_is_null(client):
    mock(return_value=httpx.Response(404, json={"message": "No route"}))
    r = client.get("/v1/walk", params=ENDS)
    assert r.status_code == 200 and r.json()["data"] is None


@pytest.mark.parametrize(
    "answer",
    [
        {"status_code": 500},
        {"status_code": 200, "text": "<html>"},
        {"status_code": 200, "json": []},
        {"status_code": 200, "json": {**UPSTREAM, "route_geometry": "has space"}},
        {"status_code": 200, "json": {**UPSTREAM, "route_instructions": [["Left"]]}},
    ],
)
@respx.mock
def test_an_odd_answer_is_502_and_not_kept(client, answer):
    route = mock(return_value=httpx.Response(**answer))
    assert client.get("/v1/walk", params=ENDS).status_code == 502
    route.mock(return_value=httpx.Response(200, json=UPSTREAM))
    assert client.get("/v1/walk", params=ENDS).status_code == 200


@respx.mock
def test_timeout_is_502(client):
    mock(side_effect=httpx.ReadTimeout("slow"))
    assert client.get("/v1/walk", params=ENDS).status_code == 502


@respx.mock
def test_limits(client, monkeypatch):
    route = ok()
    app.state.walk_gate = RateGate(0)
    assert client.get("/v1/walk", params=ENDS).status_code == 503
    app.state.walk_gate = RateGate(1000)
    monkeypatch.setattr(get_settings(), "walk_client_limit", 2)
    assert client.get("/v1/walk", params=ENDS).status_code == 200
    r = client.get("/v1/walk", params={**ENDS, "to_lat": 1.2952})
    assert r.status_code == 429 and r.headers["Retry-After"]
    # What is cached costs nothing.
    assert client.get("/v1/walk", params=ENDS).status_code == 200
    assert route.call_count == 1


def test_not_configured(client, monkeypatch):
    app.state.onemap.email = None
    assert client.get("/v1/walk", params=ENDS).status_code == 503


def test_compact_walk_limits_the_steps_and_text():
    row = ["Left" * 40, "R" * 300, 5, "1.3,103.8"]
    out = compact_walk({**UPSTREAM, "route_instructions": [row] * 200})
    assert len(out["steps"]) == 60
    assert len(out["steps"][0]["t"]) == 40 and len(out["steps"][0]["r"]) == 80
    assert compact_walk({}) is None


def test_the_arrival_is_no_turn():
    left = ["Left", "", 87, "1.29316,103.85254"]
    for last in ("Right", "Destination"):
        rows = [left, ["Slight Left", "", 0, "1.2940,103.8495"], [last, "", 0, "1.29417,103.84945"]]
        out = compact_walk({**UPSTREAM, "route_instructions": rows})
        assert [s["m"] for s in out["steps"]] == [87]
    # A 0 m turn on the way stays, and one row alone does too.
    rows = [left, ["Right", "", 0, "1.2935,103.8520"], ["Left", "", 90, "1.2936,103.8519"]]
    assert len(compact_walk({**UPSTREAM, "route_instructions": rows})["steps"]) == 3
    alone = compact_walk({**UPSTREAM, "route_instructions": [["Left", "", 0, "1.3,103.8"]]})
    assert len(alone["steps"]) == 1


def test_without_a_total_the_turns_add_up():
    walk = compact_walk({**UPSTREAM, "route_summary": None})
    assert walk is not None and walk["metres"] == 210 + 185
