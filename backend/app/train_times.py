"""First and last trains from the train timetable (GTFS Schedule), for train_times.json.

Only the late trains (from 10 pm) and the early ones (until 7:30 am) are kept, for the days from
yesterday to two weeks ahead:

    {"dates": {"2026-12-30": 0, ...},          the set of trains that runs on a day of service
     "runs": [[set, line, [code, ...], [minutes from the first stop, ...], [start, ...]], ...]}

Minutes count from 0:00 of the day of service, so 24:12 is 1452. A date that is not listed is not
known: the app then shows no train times rather than those of another day (works on a line may end
service early on one night). `line` is "" when the feed's route is none of the app's lines.
The feed is read by the GTFS reference; what could not be matched goes into the build report.
"""

import csv
import io
import json
import re
from collections import Counter
from collections.abc import Iterator
from datetime import date, timedelta

DAYS_AHEAD = 14
LATE_FROM = 22 * 60
EARLY_UNTIL = 7 * 60 + 30
DAY_FROM = 4 * 60
MAX_BYTES = 2_000_000  # every phone downloads it: more means the feed is not what we expect
WEEKDAYS = ("monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday")

# Line codes of the app, and how a feed may write them.
_LINES = {
    "NSL": "NSL",
    "EWL": "EWL",
    "CGL": "EWL",
    "NEL": "NEL",
    "CCL": "CCL",
    "CEL": "CCL",
    "DTL": "DTL",
    "TEL": "TEL",
    "BPL": "BPL",
    "BPLRT": "BPL",
    "SLRT": "SLRT",
    "SKLRT": "SLRT",
    "STL": "SLRT",
    "PLRT": "PLRT",
    "PGLRT": "PLRT",
    "PTL": "PLRT",
}
_LINE_NAMES = (
    ("north south", "NSL"),
    ("east west", "EWL"),
    ("north east", "NEL"),
    ("circle", "CCL"),
    ("downtown", "DTL"),
    ("thomson", "TEL"),
    ("bukit panjang", "BPL"),
    ("sengkang", "SLRT"),
    ("punggol", "PLRT"),
)


def _rows(files: dict[str, str], name: str) -> Iterator[dict[str, str]]:
    for r in csv.DictReader(io.StringIO(files.get(name, "")), skipinitialspace=True):
        yield {
            k: (v or "").strip()
            for k, v in r.items()
            if isinstance(k, str) and not isinstance(v, list)
        }


def _seconds(v: str) -> int | None:
    m = re.fullmatch(r"(\d{1,2}):(\d{2}):(\d{2})", v)
    return int(m[1]) * 3600 + int(m[2]) * 60 + int(m[3]) if m else None


def _name(v: str) -> str:
    v = re.sub(r"\b(mrt|lrt|station|stn|platform\s*\w*)\b", " ", v.lower())
    return re.sub(r"[^a-z0-9]+", "", v)


def _line(route: dict[str, str]) -> str:
    for k in ("route_short_name", "route_id", "route_long_name"):
        for word in re.findall(r"[A-Z]{3,5}", route.get(k, "").upper()):
            if word in _LINES:
                return _LINES[word]
    text = re.sub(r"[^a-z]+", " ", " ".join(route.values()).lower())
    return next((line for name, line in _LINE_NAMES if name in text), "")


def _station_codes(files: dict[str, str], stations: list[dict]) -> tuple[dict[str, str], list[str]]:
    """Station code of the app per stop_id, and the stops that match none."""
    known = {c for s in stations for c in s["c"]}
    by_name = {_name(s["n"]): s["c"][0] for s in stations if s["c"]}
    stops = {r.get("stop_id", ""): r for r in _rows(files, "stops.txt")}

    def match(r: dict[str, str]) -> str | None:
        for v in (r.get("stop_code", ""), r.get("stop_id", "")):
            for c in re.findall(r"[A-Z]{2,3}\d*", v.upper()):
                if c in known:
                    return c
        return by_name.get(_name(r.get("stop_name", "")))

    out: dict[str, str] = {}
    unknown = []
    for sid, r in stops.items():
        code = match(r) or match(stops.get(r.get("parent_station", ""), {}))
        if code:
            out[sid] = code
        else:
            unknown.append(f"{sid} {r.get('stop_name', '')}"[:60])
    return out, unknown


def _services(files: dict[str, str], day: date) -> frozenset[str]:
    """The service_ids that run on [day]."""
    ymd = day.strftime("%Y%m%d")
    on = {
        r["service_id"]
        for r in _rows(files, "calendar.txt")
        if r.get(WEEKDAYS[day.weekday()]) == "1"
        and r.get("start_date", "") <= ymd <= r.get("end_date", "")
    }
    for r in _rows(files, "calendar_dates.txt"):
        if r.get("date") == ymd:
            (on.add if r.get("exception_type") == "1" else on.discard)(r["service_id"])
    return frozenset(on)


def build_train_times(
    files: dict[str, str], stations: list[dict], today: date, notes: dict | None = None
) -> dict:
    """The bundle; raises ValueError when the feed does not read like a train timetable."""
    notes = {} if notes is None else notes
    codes, unknown = _station_codes(files, stations)
    routes = {r.get("route_id", ""): _line(r) for r in _rows(files, "routes.txt")}
    trips = {
        r["trip_id"]: (r.get("service_id", ""), routes.get(r.get("route_id", ""), ""))
        for r in _rows(files, "trips.txt")
    }
    notes.update(
        files=sorted(files),
        lines=dict(Counter(line or "?" for line in routes.values())),
        trips=len(trips),
        stops_unknown=len(unknown),
        stops_unknown_first=unknown[:10],
    )

    sets: list[frozenset[str]] = []
    dates: dict[str, int] = {}
    for n in range(-1, DAYS_AHEAD + 1):
        day = today + timedelta(days=n)
        on = _services(files, day)
        if not on:
            continue
        if on not in sets:
            sets.append(on)
        dates[day.isoformat()] = sets.index(on)
    if not dates:
        raise ValueError("no service on any of the next days")
    wanted = frozenset().union(*sets)

    # Stops of each trip that runs on one of these days, by stop_sequence.
    calls: dict[str, list[tuple[int, str, int, int]]] = {}
    for r in _rows(files, "stop_times.txt"):
        trip = r.get("trip_id", "")
        if trip not in trips or trips[trip][0] not in wanted:
            continue
        code = codes.get(r.get("stop_id", ""))
        dep = _seconds(r.get("departure_time", "")) or _seconds(r.get("arrival_time", ""))
        arr = _seconds(r.get("arrival_time", "")) or dep
        # A stop without a time (allowed between timepoints) is left out, not guessed.
        if code is None or dep is None or arr is None:
            continue
        calls.setdefault(trip, []).append((int(r.get("stop_sequence") or 0), code, arr, dep))

    # A trip in frequencies.txt runs again and again; its own times only give the ride.
    repeats: dict[str, list[int]] = {}
    for r in _rows(files, "frequencies.txt"):
        a, z = _seconds(r.get("start_time", "")), _seconds(r.get("end_time", ""))
        step = int(r.get("headway_secs") or 0)
        if a is not None and z is not None and step >= 30:
            repeats.setdefault(r.get("trip_id", ""), []).extend(range(a, z, step))

    # The same line, stations and minutes between them: one row with all its start times.
    unclear = 0
    runs: dict[tuple, set[int]] = {}
    for trip, stops in calls.items():
        service, line = trips[trip]
        stops.sort()
        base = stops[0][3]
        for start in repeats.get(trip, [base]):
            # Whole minutes, rounded down: a train is never said to leave later than it does.
            at = [(start - base + dep) // 60 for _, _, _, dep in stops]
            if len(at) < 2 or (at[-1] < LATE_FROM and at[0] > EARLY_UNTIL):
                continue
            # "00:12" instead of "24:12": which night is meant is not clear, so it is left out
            # rather than read as the first train of the day.
            if at[0] < DAY_FROM:
                unclear += 1
                continue
            key = (service, line, tuple(c for _, c, _, _ in stops), tuple(x - at[0] for x in at))
            runs.setdefault(key, set()).add(at[0])

    # Days with the same trains share one set, whatever their service_ids are called.
    contents: list[list] = []
    same: dict[int, int] = {}
    for i, on in enumerate(sets):
        merged: dict[tuple, set[int]] = {}
        for (service, line, stops, offsets), starts in runs.items():
            if service in on:
                merged.setdefault((line, stops, offsets), set()).update(starts)
        content = [[k[0], list(k[1]), list(k[2]), sorted(v)] for k, v in sorted(merged.items())]
        if content not in contents:
            contents.append(content)
        same[i] = contents.index(content)
    dates = {day: same[i] for day, i in dates.items()}
    out = [[i, *row] for i, content in enumerate(contents) for row in content]

    # Does it read like trains in Singapore? Most stations have one after 11 pm on every day.
    names = {c: s["n"] for s in stations for c in s["c"]}
    for i in range(len(contents)):
        late = {
            names[c]
            for j, _, stops, offsets, starts in out
            if j == i
            for c, off in zip(stops, offsets, strict=True)
            if 23 * 60 <= starts[-1] + off <= 26 * 60
        }
        if len(late) < len(stations) * 0.6:
            raise ValueError(f"only {len(late)} of {len(stations)} stations have a late train")
    bundle = {"dates": dates, "runs": out}
    size = len(json.dumps(bundle, separators=(",", ":")))
    notes.update(
        before_4am=unclear, sets=len(contents), dates=len(dates), runs=len(out), bytes=size
    )
    if size > MAX_BYTES:
        raise ValueError(f"train times too large: {size} bytes")
    return bundle
