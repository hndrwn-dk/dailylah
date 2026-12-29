"""The walk from a bus stop or station exit to a place (/v1/walk), on OneMap's walking route.

The app sends both ends of the last walk of a trip, never the phone's own position. They are
rounded to 4 decimals (about 11 m), used for this answer and for a cache in memory, and never
logged: httpx's request log is redacted here. The answer is cut down to what the app draws:
the length, the line and the turns.
"""

import logging
import math
import re

# Longest walk the app asks for, in a straight line; anything longer is not a last walk.
MAX_METRES = 3000
MAX_STEPS = 60
MAX_LINE = 6000

_ENDS = re.compile(r"\b(start=|end=)[^&\s'\"]+")
_LATLNG = re.compile(r"^\s*(-?\d+(?:\.\d+)?)\s*,\s*(-?\d+(?:\.\d+)?)\s*$")
# An encoded polyline uses the characters from "?" to "~" only.
_LINE = re.compile(r"[?-~]+")


class _RedactEnds(logging.Filter):
    """httpx logs every request URL at INFO: the two ends of the walk stay out of the log."""

    def filter(self, record: logging.LogRecord) -> bool:
        msg = record.getMessage()
        redacted = _ENDS.sub(r"\1***", msg)
        if redacted != msg:
            record.msg = redacted
            record.args = ()
        return True


for _name in ("httpx", "httpcore"):
    logging.getLogger(_name).addFilter(_RedactEnds())


def _number(v: object) -> float | None:
    if isinstance(v, bool) or not isinstance(v, int | float) or not math.isfinite(v) or v < 0:
        return None
    return float(v)


def compact_walk(body: object) -> dict | None:
    """OneMap's walking route as {"metres", "line", "steps": [{"t", "r", "m", "la", "lo"}]}: the
    turn, the road (OneMap leaves it empty for walks), the metres until the next step and where it
    starts. None when OneMap found no route. Raises ValueError for a body that is not the
    documented shape."""
    if not isinstance(body, dict):
        raise ValueError("not an object")
    line, rows = body.get("route_geometry"), body.get("route_instructions")
    if line is None and rows is None:
        return None
    if not isinstance(line, str) or not isinstance(rows, list):
        raise ValueError("no route in the body")
    if len(line) > MAX_LINE or not _LINE.fullmatch(line):
        raise ValueError("bad line")
    summary = body.get("route_summary")
    metres = _number(summary.get("total_distance")) if isinstance(summary, dict) else None
    steps = []
    for row in rows[:MAX_STEPS]:
        # [turn, road, metres, "lat,lng", seconds, "134m", from, to, mode, sentence]
        if not isinstance(row, list) or len(row) < 4:
            raise ValueError("bad step")
        m, at = _number(row[2]), _LATLNG.match(str(row[3]))
        if m is None or at is None:
            raise ValueError("bad step")
        steps.append(
            {
                "t": str(row[0] or "").strip()[:40],
                "r": " ".join(str(row[1] or "").split())[:80],
                "m": round(m),
                "la": round(float(at[1]), 5),
                "lo": round(float(at[2]), 5),
            }
        )
    # The last row is the arrival; OneMap sometimes calls it a turn of 0 m, which means nothing.
    while len(steps) > 1 and steps[-1]["m"] == 0:
        steps.pop()
    if not steps:
        return None
    if metres is None:  # no total in the answer: the turns add up to it
        metres = sum(s["m"] for s in steps)
    return {"metres": round(metres), "line": line, "steps": steps}
