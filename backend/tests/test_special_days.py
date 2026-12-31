"""web/data/special_days.json is written by hand (web/data/README.md): every entry must read, or a
pull request fails. The app skips what does not read (app/lib/special_day.dart), so without this a
typing mistake would only make a card disappear."""

import copy
import json
import re
from datetime import date
from pathlib import Path
from urllib.parse import urlsplit

import pytest

ROOT = Path(__file__).resolve().parents[2]
ENTRIES = json.loads((ROOT / "web/data/special_days.json").read_text())
DART = (ROOT / "app/lib/special_day.dart").read_text()
HOSTS = re.findall(r"'([a-z0-9.-]+)'", DART.split("const officialHosts = [")[1].split("];")[0])
LINES = set(
    re.findall(
        r"'([A-Z]+)':",
        (ROOT / "app/lib/models.dart").read_text().split("const trainLines =")[1].split("};")[0],
    )
)

NAME, LINE, NOTE, ROWS, SHOW, SPAN = 40, 80, 120, 4, 7, 4
KEYS = {"id", "name", "day", "until", "show", "checked", "todo"}
LISTS = {
    "events": {"n", "p", "t", "note"},
    "roads": {"n", "from", "to"},
    "stations": {"n", "note"},
    "rides": {"n", "lines"},
    "links": {"n", "u"},
}


def _day(value: object) -> date:
    assert isinstance(value, str) and re.fullmatch(r"\d{4}-\d{2}-\d{2}", value), value
    return date.fromisoformat(value)


def _text(value: object, limit: int) -> None:
    assert isinstance(value, str) and value == value.strip() and 0 < len(value) <= limit, value


def _time(value: object) -> None:
    """Minutes past midnight go on to 28:00: they belong to the same night."""
    m = re.fullmatch(r"([0-2]\d):([0-5]\d)", value) if isinstance(value, str) else None
    assert m and int(m[1]) * 60 + int(m[2]) <= 28 * 60, value


def _lines(value: object) -> None:
    assert isinstance(value, list) and set(value) <= LINES, value


def check(entries: object) -> None:
    assert isinstance(entries, list)
    ids = [e["id"] for e in entries]
    assert len(ids) == len(set(ids)), "ids are used once"
    for e in entries:
        assert set(e) <= KEYS | set(LISTS) | {"later"}, e["id"]
        assert re.fullmatch(r"[a-z0-9-]{3,40}", e["id"]), e["id"]
        _text(e["name"], NAME)
        day = _day(e["day"])
        assert 0 <= (_day(e.get("until", e["day"])) - day).days <= SPAN
        assert 0 <= (day - _day(e["show"])).days <= SHOW
        if e["checked"] is not None:
            assert _day(e["checked"]) <= day and "todo" not in e
            assert e["links"], "a shown entry names an official page"
        for key, allowed in LISTS.items():
            assert isinstance(e[key], list) and len(e[key]) <= ROWS, key
            for row in e[key]:
                assert set(row) <= allowed, row
                _text(row["n"], LINE)
                if "p" in row:
                    _text(row["p"], LINE)
                if "note" in row:
                    _text(row["note"], NOTE)
                for t in ("t", "from", "to"):
                    if row.get(t) is not None:
                        _time(row[t])
                if "lines" in row:
                    _lines(row["lines"])
                if key == "links":
                    url = urlsplit(row["u"])
                    assert url.scheme == "https" and url.netloc == url.hostname, row["u"]
                    assert any(url.hostname == h or url.hostname.endswith("." + h) for h in HOSTS)
        assert set(e["later"]) == {"buses", "lines"}
        buses = e["later"]["buses"]
        if isinstance(buses, list):
            assert buses and all(re.fullmatch(r"\d{1,3}[A-Z]?", b) for b in buses)
        else:
            assert buses in ("none", "some", "unknown")
        _lines(e["later"]["lines"])


def test_the_file_reads():
    assert "lta.gov.sg" in HOSTS and {"NSL", "SLRT"} <= LINES
    check(ENTRIES)


@pytest.mark.parametrize(
    ("key", "value"),
    [
        ("id", "NYE 2026"),
        ("name", "x" * 41),
        ("name", ""),
        ("day", "2027-02-30"),
        ("show", "2027-10-09"),
        ("until", "2027-10-20"),
        ("checked", "2027-12-31"),
        ("extra", 1),
        ("events", [{"n": "Fireworks", "t": "29:00"}]),
        ("events", [{"n": "Fireworks", "url": "https://www.lta.gov.sg/"}]),
        ("roads", [{"n": "Road"}] * 5),
        ("rides", [{"n": "Late trains", "lines": ["XXL"]}]),
        ("links", []),
        ("links", [{"n": "LTA", "u": "http://www.lta.gov.sg/"}]),
        ("links", [{"n": "LTA", "u": "https://lta.gov.sg.example.com/"}]),
        ("links", [{"n": "LTA", "u": "https://evil-lta.gov.sg@example.com/"}]),
        ("links", [{"n": "LTA", "u": "https://notlta.gov.sg/"}]),
        ("later", {"buses": "maybe", "lines": []}),
        ("later", {"buses": [], "lines": []}),
    ],
)
def test_a_mistake_is_found(key, value):
    entries = copy.deepcopy(ENTRIES)
    next(e for e in entries if e["id"] == "f1-2027")[key] = value
    with pytest.raises((AssertionError, ValueError)):
        check(entries)


def test_ids_are_used_once():
    with pytest.raises(AssertionError):
        check([*ENTRIES, ENTRIES[0]])
