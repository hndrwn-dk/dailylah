"""DailyLah API.

Public, read-only endpoints for the Flutter app (/v1/*) and one internal
endpoint (/internal/poll) called by an Upstash QStash schedule.
"""

import asyncio
import logging
import re
import secrets
import time
from contextlib import asynccontextmanager

import httpx
from fastapi import Depends, FastAPI, HTTPException, Request

from . import trip_extras as tx
from . import walk as wk
from .cache import Cache
from .config import Settings, get_settings
from .geoapify import Geoapify, GeoapifyError
from .limits import (
    Blocked,
    Breaker,
    RateGate,
    RefusalPause,
    Tally,
    budget_key,
    client_address,
    client_key,
)
from .onemap import OneMap
from .sources import (
    CEA_REG_RE,
    LTA_DATASETS,
    NEA_DATASETS,
    TRAIN_LINES,
    Sources,
    compact_ev_live,
    compact_lifts,
)

log = logging.getLogger("dailylah")
STOP_RE = re.compile(r"[0-9]{5}")
POSTAL_RE = re.compile(r"[0-9]{6}")
WEATHER_KEYS = {
    "forecast": "nea:two-hr-forecast",
    "rainfall": "nea:rainfall",
    "psi": "nea:psi",
    "pm25": "nea:pm25",
    "uv": "nea:uv",
    "wbgt": "nea:wbgt",
    "lightning": "nea:lightning",
}


# Path parts that are user input the server must not log: bus stop codes, EV postal codes
# and CEA registration numbers. The endpoint name stays, the value becomes "*".
_PRIVATE_PATH = re.compile(r"^(/v1/(?:bus-arrival|ev|agent))/[^/]+")


def redact_access_path(path: str) -> str:
    """The path as the access log may show it: no query string, no private path value."""
    return _PRIVATE_PATH.sub(r"\1/*", path.split("?", 1)[0])


class _RedactAccessLog(logging.Filter):
    """Uvicorn's access log writes each request line with its full path and query string,
    which hold search text (/v1/search?q=, /v1/places?q=) and the codes above. Keep the
    client, method, endpoint and status; redact the rest."""

    def filter(self, record: logging.LogRecord) -> bool:
        args = record.args
        if isinstance(args, tuple) and len(args) == 5 and isinstance(args[2], str):
            record.args = (args[0], args[1], redact_access_path(args[2]), args[3], args[4])
        return True


def install_access_log_filter() -> None:
    access = logging.getLogger("uvicorn.access")
    if not any(isinstance(f, _RedactAccessLog) for f in access.filters):
        access.addFilter(_RedactAccessLog())


install_access_log_filter()


@asynccontextmanager
async def lifespan(app: FastAPI):
    install_access_log_filter()
    s = get_settings()
    app.state.http = httpx.AsyncClient(timeout=s.http_timeout)
    app.state.cache = Cache(s.redis_url)
    app.state.sources = Sources(s, app.state.http, RefusalPause())
    app.state.onemap = OneMap(app.state.http, s.onemap_email, s.onemap_password)
    app.state.geoapify = Geoapify(app.state.http, s.geoapify_api_key)
    app.state.places_gate = RateGate(s.places_per_second)
    app.state.places_breaker = Breaker()
    app.state.places_spent_day = ""  # the UTC day whose budget is used up (skips Redis)
    app.state.places_blocked = Blocked()  # clients over their share (skips Redis)
    app.state.bicycle_gate = RateGate(s.bicycle_per_second)
    app.state.lta_gate = RateGate(s.lta_per_second)
    app.state.lta_tally = Tally()
    app.state.walk_gate = RateGate(s.walk_per_second)
    app.state.client_salt = secrets.token_hex(16)  # client counts kept in memory only
    app.state.last_poll: dict[str, float] = {}
    app.state.locks: dict[str, asyncio.Lock] = {}
    yield
    await app.state.http.aclose()
    await app.state.cache.close()


app = FastAPI(title="DailyLah API", version="0.1.0", lifespan=lifespan)


def cache(request: Request) -> Cache:
    return request.app.state.cache


def sources(request: Request) -> Sources:
    return request.app.state.sources


def onemap(request: Request) -> OneMap:
    return request.app.state.onemap


def geoapify(request: Request) -> Geoapify:
    return request.app.state.geoapify


def _client_address(request: Request) -> str:
    return client_address(
        request.headers.get("cf-connecting-ip"),
        request.headers.getlist("x-forwarded-for"),
        request.client.host if request.client else "",
    )


def datamall_turn(request: Request, s: Settings) -> None:
    """May this request call LTA DataMall now? Asked only when the answer is not cached. No
    account key (also the off switch, docs/INCIDENTS.md) or too many calls this second: 503;
    a client over its share: 429. Counted in memory under a scrambled form of the address."""
    if not s.lta_account_key:
        raise HTTPException(503, "data not available")
    state = request.app.state
    window = s.lta_client_window
    client = "lta:" + client_key(state.client_salt, _client_address(request), window)
    if state.cache.incr_memory(client, window) > s.lta_client_limit:
        _turned_away(state.lta_tally, "client share")
        raise HTTPException(429, "too many requests", {"Retry-After": str(window)})
    if not state.lta_gate.take():
        _turned_away(state.lta_tally, "per second")
        raise HTTPException(503, "live data busy")


def _turned_away(tally: Tally, kind: str) -> None:
    summary = tally.add(kind)
    if summary:
        log.warning("DataMall requests turned away since the last report: %s", summary)


@app.get("/health")
async def health() -> dict:
    return {"status": "ok"}


@app.get("/v1/weather/{kind}")
async def weather(kind: str, request: Request) -> dict:
    key = WEATHER_KEYS.get(kind)
    if key is None:
        raise HTTPException(404, f"unknown weather kind: {kind}")
    return await _serve(request, key)


@app.get("/v1/train-alerts")
async def train_alerts(request: Request) -> dict:
    return await _serve(request, "lta:train-alerts")


@app.get("/v1/bus-arrival/{stop_code}")
async def bus_arrival(
    stop_code: str,
    request: Request,
    c: Cache = Depends(cache),
    src: Sources = Depends(sources),
    s: Settings = Depends(get_settings),
) -> dict:
    """On-demand, memory-cached per stop. Never polled for all ~5,000 stops."""
    if not STOP_RE.fullmatch(stop_code):
        raise HTTPException(422, "stop_code must be 5 digits")
    key = f"lta:bus:{stop_code}"
    hit = c.get_memory(key)  # never in Redis
    if hit is not None:
        return hit
    datamall_turn(request, s)
    try:
        data = await src.bus_arrival(stop_code)
    except httpx.HTTPError as e:
        raise HTTPException(502, "upstream LTA error") from e
    data = {"fetched_at": int(time.time()), "data": data}
    c.set_memory_only(key, data, s.bus_arrival_ttl)  # memory only: saves Redis commands
    return data


@app.get("/v1/ev/{postal}")
async def ev_chargers(
    postal: str,
    request: Request,
    c: Cache = Depends(cache),
    src: Sources = Depends(sources),
    s: Settings = Depends(get_settings),
) -> dict:
    """Live EV charger status at one car park's postal code. On demand, memory-cached for
    a couple of minutes; the list of locations comes from the daily ev.json bundle."""
    if not POSTAL_RE.fullmatch(postal):
        raise HTTPException(422, "postal must be 6 digits")
    key = f"lta:ev:{postal}"
    hit = c.get_memory(key)  # never in Redis
    if hit is not None:
        return hit
    datamall_turn(request, s)
    try:
        data = compact_ev_live(await src.ev_points(postal))
    except httpx.HTTPError as e:
        raise HTTPException(502, "upstream LTA error") from e
    data = {"fetched_at": int(time.time()), "data": data}
    c.set_memory_only(key, data, s.ev_ttl)  # memory only: saves Redis commands
    return data


@app.get("/v1/crowd/{line}")
async def crowd(
    line: str,
    request: Request,
    kind: str = "realtime",
    c: Cache = Depends(cache),
    src: Sources = Depends(sources),
    s: Settings = Depends(get_settings),
) -> dict:
    """Platform crowd density per line, on demand. LTA refreshes realtime every 10 min."""
    line = line.upper()
    if line not in TRAIN_LINES:
        raise HTTPException(404, f"unknown train line: {line}")
    if kind not in ("realtime", "forecast"):
        raise HTTPException(422, "kind must be realtime or forecast")
    key = f"lta:crowd:{kind}:{line}"
    hit = c.get_memory(key)  # never in Redis
    if hit is not None:
        return hit
    datamall_turn(request, s)
    try:
        data = await src.crowd(line, kind)
    except httpx.HTTPError as e:
        raise HTTPException(502, "upstream LTA error") from e
    data = {"fetched_at": int(time.time()), "data": data}
    c.set_memory_only(key, data, 600 if kind == "realtime" else 1800)
    return data


LIFTS_KEY = "lta:lifts"
LIFTS_TTL = 600


@app.get("/v1/lifts")
async def lifts(
    request: Request,
    c: Cache = Depends(cache),
    src: Sources = Depends(sources),
    s: Settings = Depends(get_settings),
) -> dict:
    """Lifts under maintenance at all MRT stations: [{"c", "n", "id", "d"}]. The whole list, so
    the app never says which station it is about. On demand, kept in memory for 10 minutes."""
    hit = c.get_memory(LIFTS_KEY)
    if hit is not None:
        return hit
    datamall_turn(request, s)
    try:
        data = compact_lifts(await src.lift_maintenance())
    except (httpx.HTTPError, ValueError) as e:
        raise HTTPException(502, "upstream LTA error") from e
    data = {"fetched_at": int(time.time()), "data": data}
    c.set_memory_only(LIFTS_KEY, data, LIFTS_TTL)
    return data


CARPARK_KEY = "dg:carpark"
TAXI_KEY = "lta:taxi"
PARKING_KEY = "lta:parking"
INCIDENTS_KEY = "lta:incidents"


@app.get("/v1/carpark")
async def carpark(request: Request) -> dict:
    """All HDB car parks: {"data": {"ACB": [total, available]}}. Polled every 3 min."""
    return await _serve(request, CARPARK_KEY)


@app.get("/v1/taxi")
async def taxi(request: Request) -> dict:
    """Available taxi positions [[lat, lng]], rounded. Polled every 5 min."""
    return await _serve(request, TAXI_KEY)


@app.get("/v1/parking")
async def parking(request: Request) -> dict:
    """Live lots for LTA/URA/HDB car parks: [[id, agency, lat, lng, lot_type, available, name]].
    lot_type C is cars, Y is motorcycles. Polled every 3 min."""
    return await _serve(request, PARKING_KEY)


@app.get("/v1/traffic-incidents")
async def traffic_incidents(request: Request) -> dict:
    """Current traffic incidents: [[type, lat, lng, message]]. Polled every 5 min."""
    return await _serve(request, INCIDENTS_KEY)


@app.get("/v1/trip-extras")
async def trip_extras(
    mode: str,
    lat: float,
    lng: float,
    request: Request,
    c: Cache = Depends(cache),
    src: Sources = Depends(sources),
) -> dict:
    """What LTA DataMall knows for one mode of a planned trip, near one point: the nearest
    car parks with car or motorcycle lots and bicycle parking (near the destination), or the
    free taxis around (near the start). The answer is a short filtered list, never the dataset.

    The point is rounded to 4 decimals, used for this answer only and never logged or stored
    (the access log drops query strings). Car parks and taxis come from the datasets the poller
    already keeps for everyone; bicycle parking is asked from LTA per area of about 1 km and
    kept in memory for a day, so the cache key is the area, not the point. `fetched_at` is when
    LTA's data was read."""
    if mode not in tx.MODES:
        raise HTTPException(422, "mode must be bicycle, car, motorcycle or taxi")
    at = tx.point(lat, lng)
    if at is None:
        raise HTTPException(422, "lat and lng must be a point in Singapore")
    if not get_settings().lta_account_key:
        raise HTTPException(503, "data not available")
    if mode == "taxi":
        live = await _serve(request, TAXI_KEY)
        data = {
            "mode": mode,
            "radius": tx.TAXI_RADIUS_M,
            "count": tx.taxis_within(live["data"], *at),
        }
        return {"fetched_at": live["fetched_at"], "data": data}
    if mode in tx.LOT_TYPE:
        live = await _serve(request, PARKING_KEY)
        items = tx.nearest_parking(live["data"], *at, tx.LOT_TYPE[mode])
        data = {"mode": mode, "radius": tx.PARKING_RADIUS_M, "items": items}
        return {"fetched_at": live["fetched_at"], "data": data}
    cell = tx.area(*at)
    key = f"lta:bicycle:{cell[0]:.2f},{cell[1]:.2f}"
    hit = c.get_memory(key)
    if hit is None:
        if not request.app.state.bicycle_gate.take():
            raise HTTPException(503, "bicycle parking busy")
        try:
            rows = tx.compact_bicycle(await src.bicycle_parking(*cell, tx.BICYCLE_DIST_KM))
        except (httpx.HTTPError, ValueError, TypeError, AttributeError) as e:
            # Also a body that is not JSON, or not the list LTA documents.
            raise HTTPException(502, "upstream LTA error") from e
        hit = {"fetched_at": int(time.time()), "rows": rows}
        c.set_memory_only(key, hit, tx.BICYCLE_TTL_S)
    data = {
        "mode": mode,
        "radius": tx.BICYCLE_RADIUS_M,
        "items": tx.nearest_bicycle(hit["rows"], *at),
    }
    return {"fetched_at": hit["fetched_at"], "data": data}


@app.get("/v1/search")
async def search(
    q: str,
    c: Cache = Depends(cache),
    om: OneMap = Depends(onemap),
    s: Settings = Depends(get_settings),
) -> dict:
    """Address and postal code search on OneMap, with our token. The query is not
    logged; results are kept in memory only for a day (same answer for everyone)."""
    query = " ".join(q.split())
    if not 2 <= len(query) <= 80:
        raise HTTPException(422, "query must be 2 to 80 characters")
    key = f"onemap:search:{query.upper()}"
    hit = c.get_memory(key)
    if hit is not None:
        return hit
    try:
        body = await om.search(query)
    except httpx.HTTPError as e:
        # Why, but never what was searched for.
        log.warning("OneMap search failed: %s", om.why_failed(e))
        raise HTTPException(502, "upstream OneMap error") from e
    data = {"fetched_at": int(time.time()), "data": body}
    c.set_memory_only(key, data, s.search_ttl)
    return data


@app.get("/v1/walk")
async def walk(
    from_lat: float,
    from_lng: float,
    to_lat: float,
    to_lng: float,
    request: Request,
    c: Cache = Depends(cache),
    om: OneMap = Depends(onemap),
    s: Settings = Depends(get_settings),
) -> dict:
    """The walk from a bus stop or station exit to a place, turn by turn, on OneMap's route.

    Both ends are rounded to 4 decimals and never logged; the answer is kept in memory only for
    a day. The app never sends the phone's own position. `data` is null when OneMap knows no
    route. A call that is not cached passes one client's share (429) and a per-second cap
    (503); the app then shows the direction and distance on its own."""
    start, end = tx.point(from_lat, from_lng), tx.point(to_lat, to_lng)
    if start is None or end is None:
        raise HTTPException(422, "both ends must be points in Singapore")
    if tx.metres(*start, *end) > wk.MAX_METRES:
        raise HTTPException(422, "too far to walk")
    if not om.configured:
        raise HTTPException(503, "walking routes not configured")
    key = f"onemap:walk:{start[0]},{start[1]}:{end[0]},{end[1]}"
    hit = c.get_memory(key)
    if hit is not None:
        return hit
    state = request.app.state
    window = s.walk_client_window
    client = "walk:" + client_key(state.client_salt, _client_address(request), window)
    if c.incr_memory(client, window) > s.walk_client_limit:
        raise HTTPException(429, "too many requests", {"Retry-After": str(window)})
    if not state.walk_gate.take():
        raise HTTPException(503, "walking routes busy")
    try:
        data = {"fetched_at": int(time.time()), "data": wk.compact_walk(await om.walk(start, end))}
    except httpx.HTTPError as e:
        log.warning("OneMap walk failed: %s", om.why_failed(e))
        raise HTTPException(502, "upstream OneMap error") from None
    except ValueError:
        log.warning("OneMap walk failed: not the documented answer")
        raise HTTPException(502, "upstream OneMap error") from None
    c.set_memory_only(key, data, s.search_ttl)
    return data


@app.get("/v1/places")
async def places(
    q: str,
    request: Request,
    c: Cache = Depends(cache),
    geo: Geoapify = Depends(geoapify),
    s: Settings = Depends(get_settings),
) -> dict:
    """Place names (shops, restaurants, malls) in Singapore on Geoapify, for Plan a trip.
    Like /v1/search: the query is not logged and results stay in memory only for a day.
    The answer is cut down to name, address, postal, lat, lng and type.

    The Geoapify credits are shared with another app, so a call that is not cached first passes
    a pause after Geoapify refused, a per-second cap, one client's share and a daily budget
    (app/limits.py). A client over its share gets 429, the other guards answer 503, and the app
    searches OneMap instead."""
    query = " ".join(q.split())
    if not 2 <= len(query) <= 80:
        raise HTTPException(422, "query must be 2 to 80 characters")
    if not geo.configured:
        raise HTTPException(503, "place search not configured")
    key = f"geoapify:places:{query.upper()}"
    hit = c.get_memory(key)
    if hit is not None:
        return hit
    state = request.app.state
    if state.places_breaker.paused():
        raise HTTPException(503, "place search paused")
    day = budget_key()
    if state.places_spent_day == day:
        raise HTTPException(503, "place search daily limit reached")
    window = s.places_client_window
    client = client_key(geo.api_key or "", _client_address(request), window)
    too_many = HTTPException(429, "too many place searches", {"Retry-After": str(window)})
    if state.places_blocked.has(client):
        raise too_many
    if not state.places_gate.take():
        raise HTTPException(503, "place search busy")
    used = await c.incr_shared(client, window)
    if used is None:
        used = c.incr_memory(client, window)
    if used > s.places_client_limit:
        state.places_blocked.add(client, window)
        raise too_many
    # Only the shared count may spend the whole budget; a count kept in this process starts
    # again at every restart, so it gets a small one.
    spent = await c.incr_shared(day, 2 * 86400)
    if spent is None:
        allowed = min(s.places_memory_budget, s.places_daily_budget)
        over = c.incr_memory(day + ":memory", 2 * 86400) > allowed
    else:
        over = spent > s.places_daily_budget
        if over:
            state.places_spent_day = day
    if over:
        raise HTTPException(503, "place search daily limit reached")
    try:
        rows = await geo.autocomplete(query)
    except GeoapifyError as e:
        if e.status == 429:  # quota or rate limit
            state.places_breaker.pause(60)
        elif e.status in (401, 403):  # key revoked or blocked: no use asking again soon
            state.places_breaker.pause(600)
        raise HTTPException(502, "upstream Geoapify error") from None
    data = {"fetched_at": int(time.time()), "data": rows}
    c.set_memory_only(key, data, s.places_ttl)
    return data


@app.get("/v1/agent/{reg_no}")
async def agent(
    reg_no: str,
    c: Cache = Depends(cache),
    src: Sources = Depends(sources),
    s: Settings = Depends(get_settings),
) -> dict:
    """CEA salesperson register lookup. Public register data, cached for a day."""
    reg = reg_no.strip().upper()
    if not CEA_REG_RE.match(reg):
        raise HTTPException(422, "registration number looks like R012345A")
    key = f"cea:{reg}"
    hit = c.get_memory(key)  # never in Redis
    if hit is not None:
        return hit
    try:
        rows = await src.cea_agent(reg)
    except httpx.HTTPError as e:
        raise HTTPException(502, "upstream data.gov.sg error") from e
    data = {"fetched_at": int(time.time()), "data": rows}
    c.set_memory_only(key, data, s.agent_ttl)
    return data


async def verify_qstash(request: Request, s: Settings = Depends(get_settings)) -> None:
    if s.env == "dev" and not s.qstash_current_signing_key:
        return  # local dev: allow manual curl
    signature = request.headers.get("Upstash-Signature")
    if not signature:
        raise HTTPException(401, "missing signature")
    from qstash import Receiver

    receiver = Receiver(
        current_signing_key=s.qstash_current_signing_key,
        next_signing_key=s.qstash_next_signing_key,
    )
    body = (await request.body()).decode()
    try:
        receiver.verify(body=body, signature=signature, url=f"{s.public_base_url}/internal/poll")
    except Exception as e:  # noqa: BLE001 - SDK raises its own error types
        raise HTTPException(401, "invalid signature") from e


def _jobs(src: Sources, with_lta: bool) -> dict[str, tuple[int, int, object]]:
    """Every centrally polled key: (poll every s, cache ttl s, fetch)."""
    jobs: dict[str, tuple[int, int, object]] = {
        ds.key: (ds.every_s, ds.ttl_s, (lambda ds=ds: src.datagov(ds))) for ds in NEA_DATASETS
    }
    jobs[CARPARK_KEY] = (180, 900, src.carpark_availability)
    if with_lta:
        for ds in LTA_DATASETS:
            jobs[ds.key] = (ds.every_s, ds.ttl_s, (lambda ds=ds: src.lta(ds.path)))
        jobs[TAXI_KEY] = (300, 900, src.taxis)
        jobs[PARKING_KEY] = (180, 900, src.parking)
        jobs[INCIDENTS_KEY] = (300, 900, src.traffic_incidents)
    return jobs


async def _poll_key(
    request: Request, key: str, every_s: int, ttl_s: int, fetch, force: bool = False
) -> str:
    """Runs fetch() if [key] is due (or forced), and caches its result.
    One bad source never stops the rest."""
    st = request.app.state
    lock = st.locks.setdefault(key, asyncio.Lock())
    async with lock:
        now = time.monotonic()
        if not force and now - st.last_poll.get(key, -1e9) < every_s:
            return "skipped"
        if force and await st.cache.get(key) is not None:
            return "skipped"  # another request filled it while we waited
        try:
            data = await fetch()
        except Exception as e:  # noqa: BLE001
            log.warning("poll %s failed: %s", key, e)
            return "error"
        st.last_poll[key] = now
        changed = await st.cache.set(key, {"fetched_at": int(time.time()), "data": data}, ttl_s)
        return "changed" if changed else "unchanged"


async def _serve(request: Request, key: str) -> dict:
    """Cached value, or fetched now when the poller has not filled it (cold start,
    or the QStash schedule stopped). Concurrent misses share one upstream call."""
    c: Cache = request.app.state.cache
    data = await c.get(key)
    if data is not None:
        return data
    job = _jobs(request.app.state.sources, bool(get_settings().lta_account_key)).get(key)
    if job is None:
        raise HTTPException(503, "data not available")
    every_s, ttl_s, fetch = job
    await _poll_key(request, key, every_s, ttl_s, fetch, force=True)
    data = await c.get(key)
    if data is None:
        raise HTTPException(502, "upstream error")
    return data


@app.post("/internal/poll", dependencies=[Depends(verify_qstash)])
async def poll(request: Request) -> dict:
    """Called every ~2 min by QStash. Each dataset keeps its own interval."""
    jobs = _jobs(request.app.state.sources, bool(get_settings().lta_account_key))
    return {
        key: await _poll_key(request, key, every_s, ttl_s, fetch)
        for key, (every_s, ttl_s, fetch) in jobs.items()
    }
