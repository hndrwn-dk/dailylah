"""train_times.json: first and last trains from LTA's GTFS timetable."""

import io
import logging
import zipfile
from datetime import date

import httpx
import pytest
import respx

from app.config import Settings
from app.sources import Sources
from app.train_times import build_train_times

LTA = "https://datamall2.mytransport.sg/ltaodataservice"
S3 = "https://dmprod-datasets.s3.ap-southeast-1.amazonaws.com/gtfs.zip"
STATIONS = [
    {"n": "Raffles Place", "c": ["EW14", "NS26"]},
    {"n": "City Hall", "c": ["EW13", "NS25"]},
    {"n": "Bugis", "c": ["EW12", "DT14"]},
]
WED = date(2026, 12, 30)


def feed(**more: str) -> dict[str, str]:
    files = {
        "routes.txt": "route_id,route_short_name,route_long_name\nEWL,EWL,East West Line\n",
        "trips.txt": "route_id,service_id,trip_id\n"
        "EWL,WD,t1\nEWL,WD,t2\nEWL,WD,mid\nEWL,WD,early\nEWL,SUN,s1\n",
        "stops.txt": "stop_id,stop_name,parent_station\n"
        "EW14,Raffles Place,\nEW14_E,Platform B,EW14\nx13,City Hall MRT Station,\nEW12,Bugis,\n",
        "stop_times.txt": "trip_id,arrival_time,departure_time,stop_id,stop_sequence\n"
        "t1,23:38:40,23:38:50,EW14_E,1\nt1,23:40:00,23:40:30,x13,2\nt1,23:42:30,23:43:00,EW12,3\n"
        "t2,24:08:40,24:08:50,EW14_E,1\nt2,24:10:00,24:10:30,x13,2\nt2,24:12:30,24:13:00,EW12,3\n"
        "mid,13:00:00,13:00:00,EW14_E,1\nmid,13:02:00,13:02:00,x13,2\n"
        "early,05:41:00,05:41:00,EW14_E,1\nearly,05:43:00,05:43:00,x13,2\n"
        "s1,23:20:00,23:20:00,EW14_E,1\ns1,23:22:00,23:22:00,x13,2\ns1,23:24:00,23:24:00,EW12,3\n",
        "calendar.txt": "service_id,monday,tuesday,wednesday,thursday,friday,saturday,sunday,"
        "start_date,end_date\nWD,1,1,1,1,1,0,0,20261201,20270131\nSUN,0,0,0,0,0,1,1,20261201,20270131\n",
        # New Year's Day (a Friday) runs as a Sunday.
        "calendar_dates.txt": "service_id,date,exception_type\nWD,20270101,2\nSUN,20270101,1\n",
    }
    return files | {k.replace("_txt", ".txt"): v for k, v in more.items()}


def test_late_and_early_trains_per_day_of_service():
    notes: dict = {}
    got = build_train_times(feed(), STATIONS, WED, notes)
    wd, sun = got["dates"]["2026-12-30"], got["dates"]["2027-01-03"]
    assert wd != sun
    assert got["dates"]["2027-01-01"] == sun  # the public holiday
    assert got["dates"]["2026-12-29"] == wd  # yesterday's service is still running after midnight
    # 23:38 and 24:08 are one row; the train at 1 pm is left out.
    assert [r for r in got["runs"] if r[0] == wd] == [
        [wd, "EWL", ["EW14", "EW13"], [0, 2], [341]],
        [wd, "EWL", ["EW14", "EW13", "EW12"], [0, 2, 5], [1418, 1448]],
    ]
    assert [r for r in got["runs"] if r[0] == sun] == [
        [sun, "EWL", ["EW14", "EW13", "EW12"], [0, 2, 4], [1400]]
    ]
    assert notes["stops_unknown"] == 0


def test_days_with_the_same_trains_share_a_set(monkeypatch):
    more = feed()
    more["calendar_dates.txt"] += "WED2,20270106,1\nWD,20270106,2\n"
    more["trips.txt"] += "EWL,WED2,w1\nEWL,WED2,w2\nEWL,WED2,w3\n"
    times = more["stop_times.txt"].splitlines()
    for old, new in (("t1", "w1"), ("t2", "w2"), ("early", "w3")):
        times += [new + x[len(old) :] for x in times if x.startswith(old + ",")]
    more["stop_times.txt"] = "\n".join(times)
    got = build_train_times(more, STATIONS, WED)
    assert got["dates"]["2027-01-06"] == got["dates"]["2026-12-30"]
    assert {r[0] for r in got["runs"]} == {0, 1}
    monkeypatch.setattr("app.train_times.MAX_BYTES", 100)
    with pytest.raises(ValueError, match="too large"):
        build_train_times(more, STATIONS, WED)


def test_a_train_at_ten_past_midnight_is_not_the_first_of_the_day():
    more = feed()
    more["trips.txt"] += "EWL,WD,x\n"
    more["stop_times.txt"] += "x,00:12:00,00:12:00,EW14_E,1\nx,00:14:00,00:14:00,x13,2\n"
    notes: dict = {}
    got = build_train_times(more, STATIONS, WED, notes)
    assert notes["before_4am"] == 1
    assert min(min(r[4]) for r in got["runs"]) == 341


def test_trips_by_frequency():
    got = build_train_times(
        feed(
            frequencies_txt="trip_id,start_time,end_time,headway_secs\n"
            "t1,22:00:00,23:00:00,1200\nt2,23:30:00,24:00:00,900\ns1,23:00:00,23:10:00,600\n"
        ),
        STATIONS,
        WED,
    )
    wd = got["dates"]["2026-12-30"]
    row = next(r for r in got["runs"] if r[0] == wd and len(r[2]) == 3)
    assert row[4] == [1320, 1340, 1360, 1410, 1425]


@pytest.mark.parametrize(
    "broken",
    [
        {"stop_times_txt": "trip_id,arrival_time,departure_time,stop_id,stop_sequence\n"},
        {"stops_txt": "stop_id,stop_name\nA,Somewhere\n"},
        {"calendar_txt": "service_id,monday\n", "calendar_dates_txt": "service_id,date\n"},
    ],
)
def test_a_feed_that_does_not_read_like_trains_is_refused(broken):
    with pytest.raises(ValueError, match="late train|no service"):
        build_train_times(feed(**broken), STATIONS, WED)


def zipped(files: dict[str, str]) -> bytes:
    out = io.BytesIO()
    with zipfile.ZipFile(out, "w") as z:
        for name, text in files.items():
            z.writestr(name, text)
    return out.getvalue()


@respx.mock
@pytest.mark.parametrize("query", ["X-Amz-Signature=sss", "AWSAccessKeyId=a&Signature=sss"])
async def test_the_signed_link_gets_no_key_and_stays_out_of_the_log(caplog, query):
    respx.get(f"{LTA}/GTFSScheduleTrain").mock(
        return_value=httpx.Response(200, json={"value": [{"Link": f"{S3}?{query}"}]})
    )
    body = zipped({"gtfs/routes.txt": "\ufeffroute_id\nEWL\n", "../evil.py": "x"})
    route = respx.get(url__startswith=S3).mock(return_value=httpx.Response(200, content=body))
    with caplog.at_level(logging.INFO):
        async with httpx.AsyncClient() as http:
            files = await Sources(Settings(lta_account_key="k"), http).train_gtfs()
    assert files == {"routes.txt": "route_id\nEWL\n"}
    assert "AccountKey" not in route.calls[0].request.headers
    assert "gtfs.zip" in caplog.text
    assert "sss" not in caplog.text


@respx.mock
@pytest.mark.parametrize(
    "answer",
    [httpx.Response(403), httpx.ConnectError(f"{S3}?X-Amz-Signature=sss")],
)
async def test_a_failed_download_does_not_tell_the_link(answer):
    respx.get(f"{LTA}/GTFSScheduleTrain").mock(
        return_value=httpx.Response(200, json={"value": [{"Link": f"{S3}?X-Amz-Signature=sss"}]})
    )
    respx.get(url__startswith=S3).mock(
        **({"side_effect": answer} if isinstance(answer, Exception) else {"return_value": answer})
    )
    async with httpx.AsyncClient() as http:
        with pytest.raises(RuntimeError) as e:
            await Sources(Settings(lta_account_key="k"), http).train_gtfs()
    assert "sss" not in repr(e.value)
    assert "amazonaws" not in repr(e.value)


@respx.mock
@pytest.mark.parametrize(
    "answer",
    [
        {"value": [{"link": f"{S3}?X-Amz-Signature=sss"}]},
        {"value": {"Link": S3}},
        {"value": f" {S3} "},
        {"Link": S3},
        [{"URL": S3}],
        {"odata.metadata": f"{LTA}/$metadata", "value": [{"Name": "x"}, {"Link": S3}]},
    ],
)
async def test_the_link_is_found_wherever_the_answer_has_it(answer):
    respx.get(f"{LTA}/GTFSScheduleTrain").mock(return_value=httpx.Response(200, json=answer))
    respx.get(url__startswith=S3).mock(
        return_value=httpx.Response(200, content=zipped({"routes.txt": "route_id\n"}))
    )
    async with httpx.AsyncClient() as http:
        files = await Sources(Settings(lta_account_key="k"), http).train_gtfs()
    assert files == {"routes.txt": "route_id\n"}


@respx.mock
@pytest.mark.parametrize(
    ("answer", "shape"),
    [
        ({"odata.metadata": "abc", "value": []}, "{odata.metadata: str(3), value: list(0)}"),
        ({"value": [{"Link": ""}]}, "{value: list(1)[{Link: str(0)}]}"),
        ({"value": [{"Link": None}]}, "{value: list(1)[{Link: NoneType}]}"),
        ({"Link": "http://x.sg/sss.zip"}, "{Link: str(19)}"),
        ({"https://x.sg/?sss": 1}, "{?: int}"),
    ],
)
async def test_without_a_link_the_error_tells_the_shape_and_no_values(answer, shape):
    respx.get(f"{LTA}/GTFSScheduleTrain").mock(return_value=httpx.Response(200, json=answer))
    async with httpx.AsyncClient() as http:
        with pytest.raises(RuntimeError) as e:
            await Sources(Settings(lta_account_key="k"), http).train_gtfs()
    assert str(e.value) == f"GTFSScheduleTrain returned no download link: {shape}"
