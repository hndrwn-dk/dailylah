"""Lifts under maintenance at MRT stations (/v1/lifts)."""

import httpx
import pytest
import respx
from fastapi.testclient import TestClient

from app.config import get_settings
from app.main import app
from app.sources import compact_lifts

URL = "https://datamall2.mytransport.sg/ltaodataservice/v2/FacilitiesMaintenance"
ROW = {
    "Line": "NEL",
    "StationCode": "ne12 ",
    "StationName": "Serangoon",
    "LiftID": None,
    "LiftDesc": "Exit B  Street level -\n Concourse",
}


@pytest.fixture
def client(monkeypatch):
    monkeypatch.setenv("ENV", "dev")
    monkeypatch.setenv("LTA_ACCOUNT_KEY", "test-key")
    monkeypatch.delenv("REDIS_URL", raising=False)
    get_settings.cache_clear()
    with TestClient(app) as c:
        yield c
    get_settings.cache_clear()


def test_rows_are_cleaned_and_a_missing_lift_id_is_fine():
    assert compact_lifts({"value": [ROW, {"LiftID": "B1L01"}, "x"]}) == [
        {"c": "NE12", "n": "Serangoon", "id": "", "d": "Exit B Street level - Concourse"}
    ]


@respx.mock
def test_asked_once_and_an_empty_list_is_an_answer(client):
    route = respx.get(URL).mock(return_value=httpx.Response(200, json={"value": []}))
    assert client.get("/v1/lifts").json()["data"] == []
    client.get("/v1/lifts")
    assert route.call_count == 1


@pytest.mark.parametrize(
    "answer",
    [
        httpx.Response(500),
        httpx.Response(200, text="<html>"),
        httpx.Response(200, json={}),
        httpx.Response(200, json=[]),
        # The first version of LTA's feed: a link to a file, not the lifts.
        httpx.Response(200, json={"value": [{"Link": "https://example.com/file"}]}),
    ],
)
@respx.mock
def test_a_failed_or_changed_feed_never_reads_as_no_lift_out(client, answer):
    respx.get(URL).mock(return_value=answer)
    assert client.get("/v1/lifts").status_code == 502
