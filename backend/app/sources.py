"""Thin async clients for data.gov.sg and LTA DataMall."""

import io
import json
import logging
import re
import zipfile
from dataclasses import dataclass

import httpx

from .config import Settings
from .datagov import DataGovKey
from .limits import RefusalPause

log = logging.getLogger("dailylah.sources")


_SIGNED = re.compile(r"[?&](?:x-amz-|signature=|awsaccesskeyid=)", re.IGNORECASE)


def _file_link(body: object) -> str | None:
    """The first link to a zip or a signed file anywhere in a DataMall answer."""
    if isinstance(body, str):
        link = body.strip()
        is_file = ".zip" in link.lower() or _SIGNED.search(link)
        return link if link.lower().startswith("https://") and is_file else None
    items = body.values() if isinstance(body, dict) else body if isinstance(body, list) else ()
    return next((link for x in items if (link := _file_link(x))), None)


def _shape(body: object, depth: int = 0) -> str:
    """What an answer looks like, for an error: field names, types and lengths, no values."""
    if isinstance(body, dict) and depth < 4:
        names = [(k if re.fullmatch(r"[\w.@ -]{1,40}", k) else "?", v) for k, v in body.items()]
        return "{" + ", ".join(f"{k}: {_shape(v, depth + 1)}" for k, v in names[:10]) + "}"
    if isinstance(body, list) and depth < 4:
        return f"list({len(body)})" + (f"[{_shape(body[0], depth + 1)}]" if body else "")
    size = f"({len(body)})" if isinstance(body, str | list | dict) else ""
    return type(body).__name__ + size


class _HideSignature(logging.Filter):
    """Drops the query of DataMall's download links from httpx's request log line."""

    def filter(self, record: logging.LogRecord) -> bool:
        msg = record.getMessage()
        if _SIGNED.search(msg):
            record.msg = re.sub(r"(https?://[^\s?\"]+)\?[^\s\"]*", r"\1?***", msg)
            record.args = ()
        return True


logging.getLogger("httpx").addFilter(_HideSignature())


@dataclass(frozen=True)
class Dataset:
    key: str  # cache key, e.g. "nea:two-hr-forecast"
    path: str  # path under data.gov.sg real-time API
    every_s: int  # minimum interval between polls
    ttl_s: int  # how long the cached value is served
    params: dict | None = None


# Real-time NEA datasets polled centrally by /internal/poll.
# Endpoints: https://api-open.data.gov.sg/v2/real-time/api/<path>
NEA_DATASETS: list[Dataset] = [
    Dataset("nea:two-hr-forecast", "two-hr-forecast", every_s=600, ttl_s=1800),
    Dataset("nea:rainfall", "rainfall", every_s=300, ttl_s=900),
    Dataset("nea:psi", "psi", every_s=1800, ttl_s=3600),
    Dataset("nea:pm25", "pm25", every_s=1800, ttl_s=3600),
    Dataset("nea:uv", "uv", every_s=1800, ttl_s=3600),
    Dataset("nea:wbgt", "weather", every_s=900, ttl_s=1800, params={"api": "wbgt"}),
    Dataset("nea:lightning", "weather", every_s=300, ttl_s=900, params={"api": "lightning"}),
]

# LTA datasets polled centrally (small, shared by everyone).
LTA_DATASETS: list[Dataset] = [
    Dataset("lta:train-alerts", "TrainServiceAlerts", every_s=120, ttl_s=600),
]


_KEYS: dict[str | None, DataGovKey] = {}


def _key_for(key: str | None) -> DataGovKey:
    """One DataGovKey per key value, so a rejected key is skipped for the life of the
    process (a new key in the env restarts the service)."""
    if key not in _KEYS:
        _KEYS[key] = DataGovKey(key)
    return _KEYS[key]


class LtaPaused(httpx.HTTPError):
    """Not asked: DataMall refused the last calls. Handled like any other upstream error."""


class Sources:
    def __init__(
        self,
        settings: Settings,
        client: httpx.AsyncClient,
        lta_pause: RefusalPause | None = None,
    ) -> None:
        """[lta_pause]: the API's guard for DataMall; the daily build runs without one."""
        self.s = settings
        self.http = client
        self.key = _key_for(settings.datagov_api_key)
        self.lta_pause = lta_pause

    async def datagov(self, ds: Dataset) -> dict:
        r = await self.key.get(self.http, f"{self.s.datagov_base_url}/{ds.path}", ds.params)
        r.raise_for_status()
        return r.json()

    async def lta(self, path: str, params: dict | None = None) -> dict:
        if not self.s.lta_account_key:
            raise RuntimeError("LTA_ACCOUNT_KEY is not set")
        pause = self.lta_pause
        if pause is not None and pause.paused():
            raise LtaPaused("DataMall calls are paused")
        r = await self.http.get(
            f"{self.s.lta_base_url}/{path}",
            params=params,
            headers={"AccountKey": self.s.lta_account_key, "accept": "application/json"},
            follow_redirects=False,  # the key goes to DataMall only
        )
        if pause is not None and pause.record(r.status_code):
            log.warning(
                "DataMall refused %d calls in a row (last HTTP %d); pausing for %d s. "
                "See docs/INCIDENTS.md.",
                pause.in_a_row,
                r.status_code,
                pause.seconds,
            )
        r.raise_for_status()
        return r.json()

    async def bus_arrival(self, stop_code: str) -> dict:
        return await self.lta("v3/BusArrival", {"BusStopCode": stop_code})

    async def ev_points(self, postal: str) -> dict:
        """EV charging points at one postal code, with live charger status."""
        return await self.lta("EVChargingPoints", {"PostalCode": postal})

    async def ev_batch(self) -> dict:
        """All EV charging points in Singapore: EVCBatch returns a link to one JSON file."""
        links = (await self.lta("EVCBatch")).get("value") or []
        link = links[0].get("Link") if isinstance(links, list) and links else None
        if not link:
            raise RuntimeError("EVCBatch returned no download link")
        return json.loads(await self._download(link))

    async def _download(self, link: str, max_bytes: int = 60_000_000) -> bytes:
        """The file behind a DataMall download link. The link is signed: it stays out of the logs
        (`_HideSignature`) and out of errors, which go into the published build report."""
        try:
            r = await self.http.get(link)
        except httpx.HTTPError as e:
            raise RuntimeError(f"DataMall download failed: {type(e).__name__}") from None
        if r.status_code != 200:
            raise RuntimeError(f"DataMall download failed: HTTP {r.status_code}")
        if len(r.content) > max_bytes:
            raise RuntimeError(f"DataMall download too large: {len(r.content)} bytes")
        return r.content

    async def train_gtfs(self) -> dict[str, str]:
        """The train timetable (GTFS Schedule): the text of each file in LTA's zip, by name."""
        body = await self.lta("GTFSScheduleTrain")
        link = _file_link(body)
        if not link:
            # The error is published (build report): the shape of the answer, never its values.
            raise RuntimeError(f"GTFSScheduleTrain returned no download link: {_shape(body)}")
        files: dict[str, str] = {}
        with zipfile.ZipFile(io.BytesIO(await self._download(link))) as z:
            for info in z.infolist():
                name = info.filename.rsplit("/", 1)[-1]
                if not name.endswith(".txt"):
                    continue
                if info.file_size > 200_000_000:
                    raise RuntimeError(f"GTFS file too large: {name}")
                files[name] = z.read(info).decode("utf-8-sig")
        return files

    async def crowd(self, line: str, kind: str) -> dict:
        """Platform crowd density for one train line. kind: "realtime" or "forecast"."""
        path = "PCDRealTime" if kind == "realtime" else "PCDForecast"
        return await self.lta(path, {"TrainLine": line})

    async def lift_maintenance(self) -> dict:
        """Lifts under maintenance at MRT stations now, all stations (LTA updates it ad hoc)."""
        return await self.lta("v2/FacilitiesMaintenance")

    async def carpark_availability(self) -> dict[str, list[int]]:
        """All HDB car parks: {"ACB": [total_car_lots, available_car_lots]}."""
        r = await self.key.get(self.http, self.s.carpark_url)
        r.raise_for_status()
        return compact_carparks(r.json())

    async def taxis(self, page_size: int = 500, max_pages: int = 20) -> list[list[float]]:
        """Available taxi positions, rounded to ~10 m: [[lat, lng], ...]."""
        pts: list[dict] = []
        for page in range(max_pages):
            batch = (await self.lta("Taxi-Availability", {"$skip": page * page_size})).get(
                "value", []
            )
            pts.extend(batch)
            if len(batch) < page_size:
                break
        return compact_taxis(pts)

    async def cea_agent(self, reg_no: str) -> list[dict]:
        """CEA salesperson register rows for one registration number."""
        r = await self.key.get(
            self.http,
            self.s.datastore_url,
            {
                "resource_id": self.s.cea_dataset_id,
                "filters": json.dumps({"registration_no": reg_no}),
                "limit": 5,
            },
        )
        r.raise_for_status()
        rows = r.json().get("result", {}).get("records", [])
        return [
            {
                "name": row.get("salesperson_name", ""),
                "registration_no": row.get("registration_no", ""),
                "start": row.get("registration_start_date", ""),
                "end": row.get("registration_end_date", ""),
                "agency": row.get("estate_agent_name", ""),
                "agency_licence": row.get("estate_agent_license_no", ""),
            }
            for row in rows
        ]

    async def taxi_stands(self, page_size: int = 500, max_pages: int = 10) -> list[dict]:
        """All taxi stands and stops (static, refreshed daily in the data bundle)."""
        rows: list[dict] = []
        for page in range(max_pages):
            batch = (await self.lta("TaxiStands", {"$skip": page * page_size})).get("value", [])
            rows.extend(batch)
            if len(batch) < page_size:
                break
        return rows

    async def _lta_all(self, path: str, page_size: int = 500, max_pages: int = 80) -> list[dict]:
        rows: list[dict] = []
        for page in range(max_pages):
            batch = (await self.lta(path, {"$skip": page * page_size})).get("value", [])
            rows.extend(batch)
            if len(batch) < page_size:
                break
        return rows

    async def bicycle_parking(
        self, lat: float, lng: float, dist_km: float, page_size: int = 500, max_pages: int = 2
    ) -> list[dict]:
        """Bicycle parking within dist_km of a point (LTA answers per location, 500 a page).
        Raises ValueError when the answer is not the documented {"value": [...]}: the caller
        keeps the answer for a day, so a body without the list must not read as "none here"."""
        rows: list[dict] = []
        for page in range(max_pages):
            body = await self.lta(
                "BicycleParkingv2",
                {"Lat": lat, "Long": lng, "Dist": dist_km, "$skip": page * page_size},
            )
            batch = body.get("value") if isinstance(body, dict) else None
            if not isinstance(batch, list):
                raise ValueError("BicycleParkingv2: no value list")
            rows.extend(r for r in batch if isinstance(r, dict))
            if len(batch) < page_size:
                break
        return rows

    async def parking(self) -> list[list]:
        """Live lots for LTA, URA and HDB car parks, by lot type (C car, Y motorcycle, H heavy)."""
        return compact_parking(await self._lta_all("CarParkAvailabilityv2", max_pages=12))

    async def traffic_incidents(self) -> list[list]:
        return compact_incidents((await self.lta("TrafficIncidents")).get("value", []))

    async def bus_route_rows(self) -> list[dict]:
        """Every stop of every bus route, with its first and last bus."""
        return await self._lta_all("BusRoutes", max_pages=80)

    async def bus_stops(self, page_size: int = 500, max_pages: int = 40) -> list[dict]:
        """All bus stops. LTA pages results 500 at a time via $skip."""
        stops: list[dict] = []
        for page in range(max_pages):
            batch = (await self.lta("BusStops", {"$skip": page * page_size})).get("value", [])
            stops.extend(batch)
            if len(batch) < page_size:
                break
        return stops


# Train line codes accepted by LTA's platform crowd density APIs.
TRAIN_LINES = {"CCL", "CEL", "CGL", "DTL", "EWL", "NEL", "NSL", "TEL", "BPL", "SLRT", "PLRT"}


def compact_bus_stops(raw: list[dict]) -> list[dict]:
    """Shrink LTA BusStops rows for the app's offline bundle (~5k stops)."""
    out = []
    for s in raw:
        try:
            out.append(
                {
                    "c": s["BusStopCode"],
                    "n": s["Description"],
                    "r": s.get("RoadName", ""),
                    "la": round(float(s["Latitude"]), 6),
                    "lo": round(float(s["Longitude"]), 6),
                }
            )
        except (KeyError, TypeError, ValueError):
            continue
    out.sort(key=lambda x: x["c"])
    return out


CEA_REG_RE = re.compile(r"^[A-Z]\d{6}[A-Z]$")


def compact_carparks(payload: dict) -> dict[str, list[int]]:
    """data.gov.sg v1 carpark-availability -> {"ACB": [total, available]} for car lots."""
    out: dict[str, list[int]] = {}
    items = payload.get("items") or []
    if not items:
        return out
    for cp in items[0].get("carpark_data", []):
        for info in cp.get("carpark_info", []):
            if info.get("lot_type") != "C":
                continue
            try:
                out[cp["carpark_number"]] = [int(info["total_lots"]), int(info["lots_available"])]
            except (KeyError, TypeError, ValueError):
                continue
    return out


def compact_parking(rows: list[dict]) -> list[list]:
    """[[id, agency, lat, lng, lot_type, available, name]], skipping heavy-vehicle lots."""
    out = []
    for r in rows:
        lot = str(r.get("LotType", ""))
        if lot not in ("C", "Y"):
            continue
        try:
            lat, lng = (round(float(x), 5) for x in str(r["Location"]).split())
            avail = int(r["AvailableLots"])
        except (KeyError, TypeError, ValueError):
            continue
        out.append(
            [
                str(r.get("CarParkID", "")),
                str(r.get("Agency", "")),
                lat,
                lng,
                lot,
                avail,
                str(r.get("Development", "")).strip(),
            ]
        )
    return out


def compact_incidents(rows: list[dict]) -> list[list]:
    """[[type, lat, lng, message]] for current traffic incidents."""
    out = []
    for r in rows:
        try:
            out.append(
                [
                    str(r.get("Type", "")),
                    round(float(r["Latitude"]), 5),
                    round(float(r["Longitude"]), 5),
                    str(r.get("Message", "")).strip(),
                ]
            )
        except (KeyError, TypeError, ValueError):
            continue
    return out


def compact_bus_routes(rows: list[dict]) -> dict:
    """{"<service>|<direction>": [[stop_code, km_from_start], ...]} in stop order."""
    routes: dict[str, list[tuple[int, str, float]]] = {}
    for r in rows:
        try:
            key = f"{r['ServiceNo']}|{int(r['Direction'])}"
            seq = int(r["StopSequence"])
            dist = round(float(r.get("Distance") or 0), 1)
        except (KeyError, TypeError, ValueError):
            continue
        routes.setdefault(key, []).append((seq, str(r.get("BusStopCode", "")), dist))
    return {k: [[code, dist] for _, code, dist in sorted(v)] for k, v in sorted(routes.items())}


def _bus_minutes(first: object, last: object) -> tuple[int, int] | tuple[None, None]:
    """ "0530", "0012" -> minutes from the start of the day of service (0:00). A time before 4 am
    belongs to the night of the day before, so it counts on from 24:00. No service: (None, None)."""
    out = []
    for v in (first, last):
        m = re.fullmatch(r"(\d{2})(\d{2})", str(v or "").strip())
        if not m or int(m[1]) > 24 or int(m[2]) > 59:
            return None, None
        x = int(m[1]) * 60 + int(m[2])
        out.append(x + 1440 if x < 240 else x)
    if out[1] < out[0]:
        return None, None
    return out[0], out[1]


def compact_bus_times(rows: list[dict]) -> dict:
    """First and last bus: {"<service>|<direction>": [[stop_code, first, last (weekdays), first,
    last (Saturday), first, last (Sunday and public holidays)], ...]} in stop order, in minutes
    (`_bus_minutes`), null on a day without service. Days at the end that are the same as the day
    before them are left out, which halves the file."""
    routes: dict[str, list[tuple[int, list]]] = {}
    for r in rows:
        try:
            key = f"{r['ServiceNo']}|{int(r['Direction'])}"
            seq = int(r["StopSequence"])
        except (KeyError, TypeError, ValueError):
            continue
        times: list[int | None] = []
        for day in ("WD", "SAT", "SUN"):
            times += _bus_minutes(r.get(f"{day}_FirstBus"), r.get(f"{day}_LastBus"))
        while len(times) > 2 and times[-2:] == times[-4:-2]:
            del times[-2:]
        if any(x is not None for x in times):
            routes.setdefault(key, []).append((seq, [str(r.get("BusStopCode", "")), *times]))
    return {k: [x for _, x in sorted(v, key=lambda e: e[0])] for k, v in sorted(routes.items())}


EV_POSTAL_RE = re.compile(r"\b(\d{6})\b")


def _ev_locations(body: object) -> list[dict]:
    """evLocationsData from an EVChargingPoints or EVCBatch body, wrapped in "value" or not."""
    for cand in (body, body.get("value") if isinstance(body, dict) else None):
        if isinstance(cand, dict) and isinstance(cand.get("evLocationsData"), list):
            return cand["evLocationsData"]
        if isinstance(cand, list):
            rows: list[dict] = []
            for item in cand:
                if isinstance(item, dict) and isinstance(item.get("evLocationsData"), list):
                    rows.extend(item["evLocationsData"])
            if rows:
                return rows
    return []


def _num(v: object) -> float | None:
    """LTA sends numbers as numbers or strings ("7.4", "0.6980")."""
    try:
        return float(v)  # type: ignore[arg-type]
    except (TypeError, ValueError):
        return None


def _ev_plugs(loc: dict, live: bool) -> list[dict]:
    """Chargers at one location grouped by plug, current and speed, fastest first:
    {"t": "Type 2", "c": "AC", "kw": 7.4, "p": 0.698, "pu": "kWh", "n": total, "a": free (live)}.

    The two LTA feeds differ: EVChargingPoints has powerRating "AC" and chargingSpeed "7.4";
    the EVCBatch file has current "AC" and powerRating "7.4". A charger's own status is used
    when its connector status is empty ("1" available, "0" occupied, "100" not available)."""
    groups: dict[tuple, dict] = {}
    for cp in loc.get("chargingPoints") or []:
        cp_status = str(cp.get("status") or "")
        for pt in cp.get("plugTypes") or []:
            rating = pt.get("powerRating")
            kw = _num(pt.get("chargingSpeed"))
            if kw is None:
                kw = _num(rating)
            current = str(pt.get("current") or "").strip()
            if not current and _num(rating) is None:
                current = str(rating or "").strip()
            kw = round(kw or 0.0, 1)
            plug = str(pt.get("plugType") or "").strip()
            g = groups.setdefault(
                (plug, current, kw),
                {"t": plug, "c": current, "kw": kw, "p": None, "pu": "", "n": 0},
            )
            price = _num(pt.get("price"))
            if price is not None and (g["p"] is None or price < g["p"]):
                g["p"], g["pu"] = round(price, 3), str(pt.get("priceType") or "")
            ids = pt.get("evIds") or [{}]
            g["n"] += len(ids)
            if live:
                free = sum(1 for e in ids if (str(e.get("status") or "") or cp_status) == "1")
                g["a"] = g.get("a", 0) + free
    return sorted(groups.values(), key=lambda g: (-g["kw"], g["t"]))


def compact_ev_sites(body: object) -> list[dict]:
    """EVCBatch file -> [{"id", "n", "a", "pc", "la", "lo", "op": [operators], "pl": plugs}]
    for the daily ev.json bundle (no live status; the app asks /v1/ev/{postal} for that).
    The batch file spells longitude "longtitude", has "postalCode" and no locationId."""
    out = []
    for loc in _ev_locations(body):
        lat = _num(loc.get("latitude"))
        lng = _num(loc.get("longitude", loc.get("longtitude")))
        if lat is None or lng is None or not (1.1 < lat < 1.5 and 103.5 < lng < 104.1):
            continue
        addr = str(loc.get("address") or "").strip()
        postal = str(loc.get("postalCode") or "").strip()
        if not re.fullmatch(r"\d{6}", postal):
            m = EV_POSTAL_RE.search(addr)
            if not m:
                continue
            postal = m.group(1)
        ops = sorted(
            {str(cp.get("operator") or "").strip() for cp in loc.get("chargingPoints") or []} - {""}
        )
        out.append(
            {
                "id": str(loc.get("locationId") or ""),
                "n": str(loc.get("name") or "").strip(),
                "a": addr,
                "pc": postal,
                "la": round(lat, 5),
                "lo": round(lng, 5),
                "op": ops,
                "pl": _ev_plugs(loc, live=False),
            }
        )
    return out


def compact_ev_live(body: object) -> list[dict]:
    """EVChargingPoints for one postal code -> [{"id", "n", "pl": plugs with "a" free}]."""
    return [
        {
            "id": str(loc.get("locationId") or ""),
            "n": str(loc.get("name") or "").strip(),
            "pl": _ev_plugs(loc, live=True),
        }
        for loc in _ev_locations(body)
    ]


def compact_lifts(body: object) -> list[dict]:
    """LTA FacilitiesMaintenance v2 -> [{"c": station code, "n": station, "id": lift, "d": where}].

    An empty list means no lift is out. Anything that is not the documented shape raises
    ValueError, so a changed feed never reads as "no lift is out".
    """
    rows = body.get("value") if isinstance(body, dict) else None
    if not isinstance(rows, list):
        raise ValueError("FacilitiesMaintenance: no value list")
    out = []
    for r in rows:
        code = str(r.get("StationCode") or "").strip().upper() if isinstance(r, dict) else ""
        if not code:
            continue
        out.append(
            {
                "c": code,
                "n": str(r.get("StationName") or "").strip(),
                "id": str(r.get("LiftID") or "").strip(),
                "d": " ".join(str(r.get("LiftDesc") or "").split()),
            }
        )
    if rows and not out:
        raise ValueError("FacilitiesMaintenance: no row has a station code")
    return out


def compact_taxi_stands(rows: list[dict]) -> list[dict]:
    """LTA TaxiStands -> [{"n": name, "la", "lo", "d": "Taxi stand · Barrier-free"}]."""
    out = []
    for r in rows:
        try:
            lat, lng = round(float(r["Latitude"]), 5), round(float(r["Longitude"]), 5)
        except (KeyError, TypeError, ValueError):
            continue
        kind = "Taxi stop" if str(r.get("Type", "")).lower() == "stop" else "Taxi stand"
        detail = kind + (" · Barrier-free" if str(r.get("Bfa", "")).lower() == "yes" else "")
        name = str(r.get("Name") or r.get("TaxiCode") or "").strip()
        out.append({"n": name, "la": lat, "lo": lng, "d": detail})
    return out


def compact_taxis(points: list[dict]) -> list[list[float]]:
    """LTA Taxi-Availability rows -> [[lat, lng]] rounded to 4 decimals (~11 m)."""
    out = []
    for p in points:
        try:
            out.append([round(float(p["Latitude"]), 4), round(float(p["Longitude"]), 4)])
        except (KeyError, TypeError, ValueError):
            continue
    return out
