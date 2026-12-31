import json
import logging
import re
from datetime import date, timedelta
from pathlib import Path

import httpx
import pytest
import respx

from app import build_static
from app import bundles as b
from app.config import get_settings

LTA = "https://datamall2.mytransport.sg/ltaodataservice"


def test_compact_hawkers_parses_closures():
    rows = [
        {
            "serial_no": "1",
            "name": "Adam Road Food Centre",
            "q1_cleaningstartdate": "30/3/2026",
            "q1_cleaningenddate": "31/3/2026",
            "q2_cleaningstartdate": "NA",
            "q2_cleaningenddate": "NA",
            "other_works_startdate": "1/11/2026",
            "other_works_enddate": "30/11/2026",
            "latitude_hc": "1.324131966",
            "longitude_hc": "103.8141632",
            "address_myenv": "2, Adam Road, Singapore 289876",
            "status": "Existing",
        },
        {
            "serial_no": "2",
            "name": "Gone",
            "status": "Under Renovation",
            "latitude_hc": "1",
            "longitude_hc": "1",
        },
        {
            "serial_no": "3",
            "name": "No coords",
            "status": "Existing",
            "latitude_hc": "",
            "longitude_hc": "",
        },
    ]
    out = b.compact_hawkers(rows)
    assert len(out) == 1
    assert out[0]["c"] == [
        ["2026-03-30", "2026-03-31", "cleaning"],
        ["2026-11-01", "2026-11-30", "works"],
    ]
    assert out[0]["la"] == 1.32413


def test_dengue_centroid_and_radius():
    square = [[103.94, 1.35], [103.942, 1.35], [103.942, 1.352], [103.94, 1.352], [103.94, 1.35]]
    geo = {
        "features": [
            {
                "properties": {"LOCALITY": "Tampines St 81", "CASE_SIZE": 12},
                "geometry": {"type": "Polygon", "coordinates": [square]},
            },
            {"properties": {"LOCALITY": "Bad"}, "geometry": None},
        ]
    }
    out = b.compact_dengue(geo)["clusters"]
    assert out[0]["loc"] == "Tampines St 81"
    assert out[0]["n"] == 12
    assert 100 < out[0]["r"] < 200
    assert abs(out[0]["la"] - 1.3508) < 0.001


def test_points_from_html_description_and_mrt_dedupe():
    geo = {
        "features": [
            {
                "properties": {
                    "Name": "kml_1",
                    "Description": "<table><tr><th>NAME</th> "
                    "<td>Tampines Regional Library</td></tr></table>",
                },
                "geometry": {"type": "Point", "coordinates": [103.9446, 1.3529, 0]},
            }
        ]
    }
    assert b.compact_points(geo)[0]["n"] == "Tampines Regional Library"
    exits = {
        "features": [
            {
                "properties": {"STATION_NA": "TAMPINES MRT STATION"},
                "geometry": {"type": "Point", "coordinates": [103.944, 1.353]},
            },
            {
                "properties": {"STATION_NA": "TAMPINES MRT STATION"},
                "geometry": {"type": "Point", "coordinates": [103.946, 1.355]},
            },
        ]
    }
    mrt = b.compact_mrt(exits)
    assert mrt == [{"n": "Tampines MRT Station", "la": 1.354, "lo": 103.945}]


def test_sports_filter():
    rows = [
        {
            "VenueName": "TAMPINES SPORTS CENTRE",
            "SportsFacility": "Swimming Pool",
            "Latitude": "1.35",
            "Longitude": "103.94",
        },
        {
            "VenueName": "TAMPINES SPORTS CENTRE",
            "SportsFacility": "Sports Hall",
            "Latitude": "1.35",
            "Longitude": "103.94",
        },
        {
            "VenueName": "ECO Condominium",
            "SportsFacility": "Swimming Pool",
            "Latitude": "1.3",
            "Longitude": "103.9",
        },
        {
            "VenueName": "Some Park",
            "SportsFacility": "Fitness Corner",
            "Latitude": "1.3",
            "Longitude": "103.9",
        },
    ]
    out = b.compact_sports(rows)
    assert len(out) == 1
    assert out[0]["d"] == "Sports Hall, Swimming Pool"


def test_carparks_convert_svy21():
    out = b.compact_carparks(
        [
            {
                "car_park_no": "ACB",
                "address": "BLK 270/271 ALBERT CENTRE BASEMENT CAR PARK",
                "x_coord": "30314.7936",
                "y_coord": "31490.4942",
                "car_park_type": "BASEMENT CAR PARK",
                "free_parking": "NO",
                "night_parking": "YES",
            }
        ]
    )
    assert out[0]["id"] == "ACB"
    assert abs(out[0]["la"] - 1.3011) < 0.001 and abs(out[0]["lo"] - 103.8541) < 0.001


def test_resale_and_rent_summaries():
    rows = [
        {
            "month": "2026-09",
            "town": "BEDOK",
            "flat_type": "4 ROOM",
            "block": "123",
            "street_name": "BEDOK NTH ST 2",
            "resale_price": "500000",
        },
        {
            "month": "2026-01",
            "town": "BEDOK",
            "flat_type": "4 ROOM",
            "block": "123",
            "street_name": "BEDOK NTH ST 2",
            "resale_price": "460000",
        },
        {
            "month": "2025-06",
            "town": "BEDOK",
            "flat_type": "4 ROOM",
            "block": "123",
            "street_name": "BEDOK NTH ST 2",
            "resale_price": "480000",
        },
        {
            "month": "2023-01",
            "town": "BEDOK",
            "flat_type": "4 ROOM",
            "block": "123",
            "street_name": "BEDOK NTH ST 2",
            "resale_price": "1",
        },
    ]
    s = b.summarise_resale(rows, "2024-10")
    assert s["blocks"]["123|BEDOK NTH ST 2"]["4 ROOM"] == [480000, 3, "2026-09", 500000]
    assert s["towns"]["BEDOK"]["4 ROOM"] == 480000
    assert s["block_town"]["123|BEDOK NTH ST 2"] == "BEDOK"
    assert (s["from"], s["to"]) == ("2025-06", "2026-09")

    rent = b.summarise_rent(
        [
            {
                "rent_approval_date": "2026-09",
                "town": "BEDOK",
                "flat_type": "4-ROOM",
                "monthly_rent": str(v),
            }
            for v in (2800, 3000, 3200)
        ]
        + [
            {
                "rent_approval_date": "2026-09",
                "town": "BEDOK",
                "flat_type": "1-ROOM",
                "monthly_rent": "900",
            }
        ],
        "2026-04",
    )
    assert rent["towns"] == {"BEDOK": {"4-ROOM": 3000}}
    assert b.months_back(date(2026, 10, 20), 24) == "2024-10"
    assert b.months_back(date(2026, 1, 5), 1) == "2025-12"


def test_residential_blocks_and_prayer():
    rows = [
        {
            "blk_no": "123",
            "street": "BEDOK NTH ST 2",
            "residential": "Y",
            "bldg_contract_town": "BD",
            "year_completed": "1980",
            "max_floor_lvl": "12",
        },
        {"blk_no": "1", "street": "X", "residential": "N"},
    ]
    assert b.residential_blocks(rows, {}) == [
        {"b": "123", "s": "BEDOK NTH ST 2", "t": "BEDOK", "y": 1980, "f": 12}
    ]
    p = b.compact_prayer(
        [
            {
                "Date": "2024-01-01",
                "Subuh": "05:44",
                "Syuruk": "07:07",
                "Zohor": "01:10",
                "Asar": "04:34",
                "Maghrib": "07:10",
                "Isyak": "08:25",
            },
            {
                "Date": "2026-01-01",
                "Subuh": "05:44",
                "Syuruk": "07:08",
                "Zohor": "13:10",
                "Asar": "16:34",
                "Maghrib": "19:11",
                "Isyak": "20:25",
            },
        ]
    )
    assert p["days"]["2024-01-01"] == ["05:44", "07:07", "13:10", "16:34", "19:10", "20:25"]
    assert p["days"]["2026-01-01"][5] == "20:25"


@respx.mock
async def test_datastore_pages_until_stop_and_retries_429():
    calls = {"n": 0}

    def handler(request):
        calls["n"] += 1
        if calls["n"] == 1:
            return httpx.Response(429)
        offset = int(request.url.params["offset"])
        rows = [{"month": "2026-09" if offset == 0 else "2020-01"}] * b.PAGE
        return httpx.Response(200, json={"result": {"records": rows}})

    respx.get(b.DATASTORE_URL).mock(side_effect=handler)
    async with httpx.AsyncClient() as c:
        rows = await b.DataGov(c, pause=0).rows(
            "x", sort="month desc", stop=lambda r: r["month"] < "2024-10"
        )
    assert len(rows) == b.PAGE
    assert calls["n"] == 3


@respx.mock
async def test_geocoder_caches_and_matches_block(tmp_path):
    route = respx.get(b.ONEMAP_SEARCH_URL).mock(
        return_value=httpx.Response(
            200,
            json={
                "results": [
                    {"BLK_NO": "12", "LATITUDE": "1.1", "LONGITUDE": "103.1"},
                    {"BLK_NO": "123", "LATITUDE": "1.33", "LONGITUDE": "103.93"},
                ]
            },
        )
    )
    cache = tmp_path / "geo.json"
    async with httpx.AsyncClient() as c:
        g = b.Geocoder(c, cache)
        assert await g.find("123 BEDOK NTH ST 2", block="123") == (1.33, 103.93)
        assert await g.find("123 bedok nth st 2", block="123") == (1.33, 103.93)
        g.save()
    assert route.call_count == 1
    assert json.loads(cache.read_text())["123 BEDOK NTH ST 2"] == [1.33, 103.93]


@respx.mock
async def test_build_keeps_previous_bundle_when_upstream_fails(tmp_path, monkeypatch):
    monkeypatch.setenv("LTA_ACCOUNT_KEY", "test-key")
    get_settings.cache_clear()
    stops = [
        {
            "BusStopCode": f"{i:05d}",
            "Description": "S",
            "RoadName": "R",
            "Latitude": 1.3,
            "Longitude": 103.8,
        }
        for i in range(4100)
    ]
    respx.get(f"{LTA}/BusStops").mock(
        side_effect=lambda r: httpx.Response(
            200,
            json={"value": stops[int(r.url.params["$skip"]) : int(r.url.params["$skip"]) + 500]},
        )
    )
    respx.get(b.DATASTORE_URL).mock(return_value=httpx.Response(500))
    respx.get(url__startswith="https://api-open.data.gov.sg/v1/public/api/datasets/").mock(
        return_value=httpx.Response(500)
    )
    respx.get(b.ONEMAP_SEARCH_URL).mock(return_value=httpx.Response(200, json={"results": []}))
    (tmp_path / "hawkers.json").write_text('[{"id":"1"}]')

    async with httpx.AsyncClient() as c:
        manifest = await build_static.build(
            tmp_path, c, geocode_cache=None, pause=0, today=date(2026, 10, 20)
        )
    assert manifest["files"]["bus_stops"]["count"] == 4100
    assert manifest["files"]["hawkers"]["count"] == 1  # kept from the previous run
    assert "dengue" not in manifest["files"]
    get_settings.cache_clear()


@pytest.mark.parametrize("value", ["", "31/02/2026", "2026-01-01"])
def test_bad_dates_are_ignored(value):
    assert b._dmy(value) is None


def test_match_blocks_uses_street_codes_and_prefix():
    blocks = [
        {"b": "1", "s": "BEDOK STH AVE 1", "t": "BEDOK", "y": 1975, "f": 14},
        {"b": "2", "s": "BEDOK STH AVE 1", "t": "BEDOK", "y": 1975, "f": 14},
        {"b": "1", "s": "BEACH RD", "t": "KALLANG/WHAMPOA", "y": 1970, "f": 16},
        {"b": "9", "s": "NOWHERE ST", "t": "X", "y": 1990, "f": 10},
    ]
    buildings = b.compact_buildings(
        {
            "features": [
                {
                    "properties": {"BLK_NO": blk, "ST_COD": code, "POSTAL_COD": pc},
                    "geometry": {"type": "Point", "coordinates": [lng, lat]},
                }
                for blk, code, pc, lat, lng in [
                    ("1", "BED05S", "460001", 1.321, 103.94),
                    ("2", "BED05S", "460002", 1.322, 103.94),
                    ("1", "BEA01R", "190001", 1.30, 103.86),
                ]
            ]
        }
    )
    out = {(x["b"], x["s"]): x for x in b.match_blocks(blocks, buildings)}
    assert out[("1", "BEDOK STH AVE 1")]["p"] == "460001"
    assert out[("1", "BEACH RD")]["p"] == "190001"
    assert ("9", "NOWHERE ST") not in out


def test_emergency_layers():
    aeds = b.compact_aeds(
        {
            "features": [
                {
                    "properties": {
                        "HOUSE_NUMBER": "22",
                        "ROAD_NAME": "Sentosa Gateway",
                        "BUILDING_NAME": "SEA Aquarium",
                        "AED_LOCATION_DESCRIPTION": "Open Ocean Habitat",
                        "AED_LOCATION_FLOOR_LEVEL": "B1M",
                        "OPERATING_HOURS": "Mon - Sun 00:00-23:59;",
                        "LATITUDE": 1.258654,
                        "LONGITUDE": 103.8183899,
                    },
                    "geometry": {"type": "Point", "coordinates": [103.81839, 1.25865]},
                }
            ]
        }
    )
    assert aeds == [
        {
            "n": "SEA Aquarium",
            "la": 1.25865,
            "lo": 103.81839,
            "d": "Level B1M · Open Ocean Habitat",
            "h": "Mon - Sun 00:00-23:59",
        }
    ]
    fire = b.compact_fire_stations(
        {
            "features": [
                {
                    "properties": {
                        "NAME": "Jurong Fire Station",
                        "ADDRESS": "22 Jurong West st 26 Singapore 648126",
                        "DESCRIPTION": "Tel: 6267 4700/1 Fax: 6261 5614",
                    },
                    "geometry": {"type": "Point", "coordinates": [103.7, 1.35]},
                }
            ]
        }
    )
    assert fire[0]["t"] == "62674700"
    desc = (
        "<table><tr> <th>HCI_NAME</th> <td>Acumed Medical Group</td> </tr>"
        "<tr> <th>HCI_TEL</th> <td>68615755</td> </tr>"
        "<tr> <th>BLK_HSE_NO</th> <td>1</td> </tr>"
        "<tr> <th>STREET_NAME</th> <td>JOO KOON CIRCLE</td> </tr></table>"
    )
    clinics = b.compact_clinics(
        {
            "features": [
                {
                    "properties": {"Description": desc},
                    "geometry": {"type": "Point", "coordinates": [103.68, 1.33]},
                }
            ]
        }
    )
    assert clinics[0] == {
        "n": "Acumed Medical Group",
        "a": "1 Joo Koon Circle",
        "la": 1.33,
        "lo": 103.68,
        "t": "68615755",
    }


def test_mrt_stations_merge_codes_and_exits():
    exits = {
        "features": [
            {
                "properties": {"STATION_NA": "MARINE PARADE MRT STATION"},
                "geometry": {"type": "Point", "coordinates": [103.905, 1.302]},
            },
            {
                "properties": {"STATION_NA": "PROMENADE MRT STATION", "EXIT_CODE": "Exit B"},
                "geometry": {"type": "Point", "coordinates": [103.861, 1.293]},
            },
            {
                "properties": {"STATION_NA": "PROMENADE MRT STATION", "EXIT_CODE": "Exit A"},
                "geometry": {"type": "Point", "coordinates": [103.861, 1.295]},
            },
            {
                "properties": {"STATION_NA": "NOWHERE MRT STATION"},
                "geometry": {"type": "Point", "coordinates": [103.8, 1.3]},
            },
        ]
    }
    rows = [
        {"stn_code": "CC4", "mrt_station_english": "Promenade"},
        {"stn_code": "DT15", "mrt_station_english": "Promenade"},
    ]
    out = {x["n"]: x for x in b.compact_mrt_stations(exits, rows)}
    assert out["Promenade"]["c"] == ["CC4", "DT15"]
    assert out["Promenade"]["la"] == 1.294
    assert out["Promenade"]["e"] == [["A", 1.295, 103.861], ["B", 1.293, 103.861]]
    assert out["Marine Parade"]["c"] == ["TE26"]
    assert "e" not in out["Marine Parade"]  # no exit is named: the app walks from the station
    assert "Nowhere" not in out
    assert b.LAST_STATIONS_WITHOUT_CODE == ["NOWHERE"]


def test_stations_opened_or_renumbered_since_ltas_code_file():
    names = ["CANBERRA", "KEPPEL", "CANTONMENT", "PRINCE EDWARD ROAD", "MARINA BAY", "BAYFRONT"]
    names += ["XILIN", "SUNGEI BEDOK", "BEDOK SOUTH"]
    exits = {
        "features": [
            {
                "properties": {"STATION_NA": f"{n} MRT STATION"},
                "geometry": {"type": "Point", "coordinates": [103.8, 1.3]},
            }
            for n in names
        ]
    }
    rows = [
        {"stn_code": "CE2", "mrt_station_english": "Marina Bay"},
        {"stn_code": "NS27", "mrt_station_english": "Marina Bay"},
        {"stn_code": "CE1", "mrt_station_english": "Bayfront"},
        {"stn_code": "DT16", "mrt_station_english": "Bayfront"},
    ]
    assert {x["n"]: x["c"] for x in b.compact_mrt_stations(exits, rows)} == {
        "Canberra": ["NS12"],
        "Keppel": ["CC30"],
        "Cantonment": ["CC31"],
        "Prince Edward Road": ["CC32"],
        # App versions up to 2.43.0 ride from Promenade on the CE codes: keep them.
        "Marina Bay": ["CC33", "CE2", "NS27", "TE20"],
        "Bayfront": ["CC34", "CE1", "DT16"],
        "Xilin": ["DT36"],
        "Sungei Bedok": ["DT37", "TE31"],
        "Bedok South": ["TE30"],
    }


@pytest.mark.parametrize(
    ("code", "label"),
    [("Exit A", "A"), ("EXIT 3", "3"), ("A1", "A1"), ("", None), (None, None), ("Lift & B", None)],
)
def test_exit_label(code, label):
    assert b.exit_label(code) == label


def test_school_level_reads_moe_codes():
    assert b.school_level("PRIMARY") == "PRIMARY"
    assert b.school_level("SECONDARY (S1-S5)") == "SECONDARY"
    assert b.school_level("MIXED LEVEL (S1-JC2)") == "SECONDARY"
    assert b.school_level("MIXED LEVEL (P1-S4)") == "PRIMARY"
    assert b.school_level("JUNIOR COLLEGE") == "SECONDARY"
    assert b.school_level(None) is None


def test_project_dates():
    assert b.project_date("20240626") == "2024-06"
    assert b.project_date("3Q 2026") == "3Q 2026"
    assert b.project_date("2Q2026") == "2Q 2026"
    assert b.project_date("4Q 2999") == ""
    assert b.project_date("") == ""


def test_compact_projects_keep_current_work_near_a_spot():
    rows = [
        {
            "NAME": "MARINE DRIVE(MP12)",
            "DESCRIPTION": "LUP - Lift Upgrading Programme",
            "STATUS": "U/C",
            "CNSTRN_CMCMNT": "20250601",
            "ESTMT_CNSTRN_CMPLTN": "4Q 2027",
            "IMPLMT_ORG": "HDB",
            "QSM_CONTACT": "https://www.hdb.gov.sg/efeedback",
            "Type": "Polygon",
            "LatLng": "[[103.9095, 1.3037], [103.9099, 1.3037], "
            "[103.9099, 1.3041], [103.9095, 1.3041]]",
        },
        {  # finished long ago
            "NAME": "OLD WORK",
            "STATUS": "U/C",
            "ESTMT_CNSTRN_CMPLTN": "4Q 2018",
            "LatLng": "[[103.9, 1.3], [103.91, 1.31]]",
        },
        {"NAME": "LTA_RDPROJ_UNCLASS", "LatLng": "[[103.9, 1.3]]"},
    ]
    rows.append(dict(rows[0], LatLng="[[103.9200, 1.3100]]"))  # same project, second site
    rows.append(
        {"NAME": "ENDED", "STATUS": "U/C", "ESTMT_CNSTRN_CMPLTN": "2Q 2026", "LatLng": "1.3,103.9"}
    )
    out = b.compact_projects("lup", rows, date(2026, 10, 21))
    assert len(out) == 1
    p = out[0]
    assert len(p["p"]) == 5
    assert p["k"] == "lup" and p["s"] == "Under construction"
    assert p["from"] == "2025-06" and p["to"] == "4Q 2027"
    assert p["r"] > 1000  # merged sites


def test_compact_theme_points():
    rows = [
        {
            "NAME": "MARINE PARADE NEIGHBOURHOOD POLICE CENTRE",
            "DESCRIPTION": "Neighbourhood Police Centre",
            "TELEPHONE": "64404123",
            "OPERATING_HOURS": "24 hours",
            "ADDRESSBLOCKHOUSENUMBER": "3",
            "ADDRESSSTREETNAME": "MARINE PARADE CENTRAL",
            "ADDRESSPOSTALCODE": "449267",
            "Type": "Point",
            "LatLng": "1.3022,103.9067",
        },
        {"NAME": "", "LatLng": "1.3,103.9"},
    ]
    out = b.compact_theme_points(rows, "DESCRIPTION", "TELEPHONE", "OPERATING_HOURS")
    assert out == [
        {
            "n": "Marine Parade Neighbourhood Police Centre",
            "la": 1.3022,
            "lo": 103.9067,
            "a": "3 Marine Parade Central 449267",
            "d": "Neighbourhood Police Centre",
            "t": "64404123",
            "h": "24 hours",
        }
    ]


def test_theme_point_names_and_text_are_cleaned():
    rows = [
        {"NAME": "NPARKS_BBQ_PIT", "LatLng": "1.3,103.9"},
        {
            "NAME": "East Coast Park",
            "META_DESCRIPTION": "youâ€™ll love it",
            "LatLng": "1.3,103.9",
            "ADDRESSPOSTALCODE": "0",
            "ADDRESSSTREETNAME": "East Coast Parkway",
        },
    ]
    out = b.compact_theme_points(rows, "META_DESCRIPTION", None, None, "BBQ pit")
    assert out[0]["n"] == "BBQ pit"
    assert out[1]["d"] == "you\u2019ll love it"
    assert out[1]["a"] == "East Coast Parkway"


HALAL_PAGE = """
<div class="card-box"><div class="card-content"><div class="card-name" data-v-e>
      WINGSTOP
    </div><div class="address-box" data-v-e>53 ANG MO KIO AVENUE 3 #01-04/05 AMK HUB 569933</div>
</div></div>
<div class="card-box"><div class="card-content">
<div class="card-name" data-v-e>Abang Gemuk (S9) &amp; Co</div>
<div class="address-box" data-v-e>134 BUKIT BATOK WEST AVENUE 6 650134</div></div></div>
<script>window.__NUXT__=(function(a){return {data:[{halal_places:[
{id:1,name:a,lat:1.369002,lon:103.848159,
address:"53 ANG MO KIO AVENUE 3 #01-04\\u002F05 AMK HUB 569933"},
{id:3,name:"no card",lat:1.3,lon:103.8,address:"NOWHERE 000000"},
{id:2,name:"x",lat:1.351591,lon:103.74451,address:"134 BUKIT BATOK WEST AVENUE 6 650134"}],
total:2}]}}("WINGSTOP"))</script>
"""


def test_parse_halal_page():
    out = b.parse_halal_page(HALAL_PAGE)
    assert out == [
        {
            "n": "Wingstop",
            "a": "53 Ang Mo Kio Avenue 3 #01-04/05 Amk Hub 569933",
            "la": 1.369,
            "lo": 103.84816,
        },
        {
            "n": "Abang Gemuk (S9) & Co",
            "a": "134 Bukit Batok West Avenue 6 650134",
            "la": 1.35159,
            "lo": 103.74451,
        },
    ]
    assert b.parse_halal_page("<html>no results</html>") == []


# Nuxt turns values used more than once on a page into the arguments of its wrapper function:
# two shops in one mall share lat, lon (and here the postal code) as variables.
HALAL_PAGE_SHARED = """
<div class="card-box"><div class="card-name" data-v-e>TANG TEA HOUSE</div>
<div class="address-box" data-v-e>1 WOODLANDS SQ #07-03 CAUSEWAY POINT 738099</div></div>
<div class="card-box"><div class="card-name" data-v-e>Jiak Papa Handmade Noodle</div>
<div class="address-box" data-v-e>1 WOODLANDS SQ #07-03(A) CAUSEWAY POINT 738099</div></div>
<div class="card-box"><div class="card-name" data-v-e>Same Address Twice</div>
<div class="address-box" data-v-e>3 TEMASEK BLVD #01-341/342 SUNTEC CITY 038983</div></div>
<script>window.__NUXT__=(function(a,b,c,d,e,f){return {data:[{halal_places:[
{id:1,name:"x",lat:b,lon:c,address:"1 WOODLANDS SQ #07-03 CAUSEWAY POINT 738099",postal_code:d},
{id:2,name:"y",lat:b,lon:c,address:"1 WOODLANDS SQ #07-03(A) CAUSEWAY POINT 738099"},
{id:3,name:"z",lat:1.295712,lon:103.858553,address:f}],
total:3}]}}(1,1.43607,103.785982,"738099",null,
"3 TEMASEK BLVD #01-341\\u002F342 SUNTEC CITY 038983"))</script>
"""


def test_parse_halal_page_reads_values_nuxt_shares():
    out = b.parse_halal_page(HALAL_PAGE_SHARED)
    assert [(x["n"], x["la"], x["lo"]) for x in out] == [
        ("Tang Tea House", 1.43607, 103.78598),
        ("Jiak Papa Handmade Noodle", 1.43607, 103.78598),
        ("Same Address Twice", 1.29571, 103.85855),
    ]


@respx.mock
async def test_build_halal_walks_to_the_listed_total():
    route = respx.get(b.HALAL_URL).mock(return_value=httpx.Response(200, text=HALAL_PAGE))
    async with httpx.AsyncClient() as c:
        out = await b.build_halal(c, pause=0)
    assert len(out) == 2 and route.call_count == 1  # total 2 fits on one page
    assert b.halal_total(HALAL_PAGE) == 2


def test_compact_holidays_keeps_recent_and_sorts():
    from datetime import date

    from app.bundles import compact_holidays

    rows = [
        {"date": "2026-12-25", "day": "Friday", "holiday": "Christmas Day"},
        {"Date": "2026-10-20", "Day": "Tuesday", "Holiday": "Deepavali"},
        {"date": "2025-01-01", "day": "Wednesday", "holiday": "New Year's Day"},
        {"date": "", "holiday": "broken"},
    ]
    out = compact_holidays(rows, date(2026, 10, 22))
    assert out == [{"d": "2026-10-20", "n": "Deepavali"}, {"d": "2026-12-25", "n": "Christmas Day"}]


def test_pick_matches_loose_column_names():
    from app.bundles import _pick

    row = {"BUSINESS_NAME": "FairPrice", "premise_address": "Blk 1", "POSTAL_CODE": "310001"}
    assert _pick(row, "business_name", "name") == "FairPrice"
    assert _pick(row, "postal") == "310001"
    assert _pick(row, "missing") == ""


def test_attach_facilities_by_distance_and_name():
    def pt(lat, lng, cls, name="X"):
        return {
            "type": "Feature",
            "geometry": {"type": "Point", "coordinates": [lng, lat]},
            "properties": {"NAME": name, "CLASS": cls},
        }

    geo = {
        "features": [
            pt(1.3000, 103.8000, "PLAYGROUND"),  # at the park
            pt(1.3010, 103.8000, "TOILET"),  # ~110 m away
            pt(1.3100, 103.8000, "CARPARK"),  # ~1.1 km away, too far
            pt(1.3200, 103.8200, "FITNESS AREA", name="Bishan Park"),  # far, but same name
            pt(1.3000, 103.8001, "LAMP POST"),  # not a chip
        ]
    }
    parks = [{"n": "Bishan Park", "la": 1.3, "lo": 103.8}, {"n": "Empty", "la": 1.4, "lo": 103.9}]
    out = b.attach_facilities(parks, geo)
    assert out[0]["f"] == ["Playground", "Fitness corner", "Toilet"]
    assert "f" not in out[1]
    assert "f" not in parks[0]  # input left untouched


def test_pick_prayer_datasets_by_year():
    names = {
        "d_all": "Muslim Prayer Timetable (consolidated) 2024-2027",
        "d_26": "Muslim Prayer Timetable 2026",
        "d_27": "Muslim Prayer Timetable 2027",
    }
    assert b.pick_prayer_datasets(names, [2026, 2027]) == ["d_26", "d_27"]
    assert b.pick_prayer_datasets(names, [2028]) == []


def _prayer_row(d: str) -> dict:
    return {
        "Date": d,
        "Subuh": "05:44",
        "Syuruk": "07:07",
        "Zohor": "13:10",
        "Asar": "16:34",
        "Maghrib": "19:10",
        "Isyak": "20:25",
    }


@pytest.mark.asyncio
@respx.mock
async def test_build_prayer_merges_this_and_next_year():
    respx.get(b.COLLECTION_META_URL.format(id=b.PRAYER_COLLECTION)).mock(
        return_value=httpx.Response(
            200, json={"data": {"collectionMetadata": {"childDatasets": ["d_26", "d_27"]}}}
        )
    )
    for i, n in (
        ("d_26", "Muslim Prayer Timetable 2026"),
        ("d_27", "Muslim Prayer Timetable 2027"),
    ):
        respx.get(b.DATASET_META_URL.format(id=i)).mock(
            return_value=httpx.Response(200, json={"data": {"name": n}})
        )

    def rows(request):
        rid = request.url.params["resource_id"]
        dates = {"d_26": ["2025-12-31", "2026-12-31"], "d_27": ["2027-01-01"]}[rid]
        return httpx.Response(200, json={"result": {"records": [_prayer_row(d) for d in dates]}})

    respx.get(url__startswith=b.DATASTORE_URL).mock(side_effect=rows)
    async with httpx.AsyncClient() as c:
        out = await b.build_prayer(b.DataGov(c, pause=0), date(2026, 10, 24))
    assert list(out["days"])[:2] == ["2026-12-31", "2027-01-01"]
    # data.gov.sg wins over the saved copy (07:08); days it lacks come from the copy.
    assert out["days"]["2027-01-01"][1] == "07:07"
    assert out["days"]["2027-01-02"][1] == "07:08"


@pytest.mark.asyncio
@respx.mock
@pytest.mark.parametrize("today", [date(2026, 12, 31), date(2027, 1, 1)])
async def test_build_prayer_uses_saved_timetable_when_datagov_lacks_the_year(today):
    respx.get(b.COLLECTION_META_URL.format(id=b.PRAYER_COLLECTION)).mock(
        return_value=httpx.Response(
            200, json={"data": {"collectionMetadata": {"childDatasets": ["d_26"]}}}
        )
    )
    respx.get(b.DATASET_META_URL.format(id="d_26")).mock(
        return_value=httpx.Response(200, json={"data": {"name": "Muslim Prayer Timetable 2026"}})
    )
    respx.get(url__startswith=b.DATASTORE_URL).mock(
        return_value=httpx.Response(200, json={"result": {"records": [_prayer_row("2026-12-31")]}})
    )
    async with httpx.AsyncClient() as c:
        out = await b.build_prayer(b.DataGov(c, pause=0), today)
    assert out["days"]["2027-01-01"] == ["05:44", "07:08", "13:10", "16:34", "19:10", "20:25"]
    assert ("2026-12-31" in out["days"]) == (today.year == 2026)
    assert sum(d.startswith("2027") for d in out["days"]) == 365


def test_saved_prayer_timetables_are_complete():
    files = sorted(Path(b.__file__).parent.glob("prayer_*.json"))
    assert files
    for f in files:
        year = int(f.stem.removeprefix("prayer_"))
        days = b.saved_prayer_days(year)
        first = date(year, 1, 1)
        n = (date(year + 1, 1, 1) - first).days
        assert list(days) == [(first + timedelta(days=i)).isoformat() for i in range(n)]
        for d, times in days.items():
            assert len(times) == 6 and times == sorted(times), d
            assert all(re.fullmatch(r"[012]\d:[0-5]\d", t) for t in times), d
    assert b.saved_prayer_days(1999) == {}


@pytest.mark.asyncio
@respx.mock
async def test_build_prayer_falls_back_to_known_dataset():
    respx.get(url__startswith="https://api-production.data.gov.sg").mock(
        return_value=httpx.Response(500)
    )
    route = respx.get(url__startswith=b.DATASTORE_URL).mock(
        return_value=httpx.Response(200, json={"result": {"records": [_prayer_row("2026-10-24")]}})
    )
    async with httpx.AsyncClient() as c:
        out = await b.build_prayer(b.DataGov(c, pause=0), date(2026, 10, 24))
    assert route.calls.last.request.url.params["resource_id"] == b.PRAYER_TIMES
    assert out["days"]["2026-10-24"][0] == "05:44"


def test_in_sg_drops_bad_coordinates():
    assert b.in_sg(1.3521, 103.8198)
    assert not b.in_sg(1.01626, 103.58175)
    assert not b.in_sg(None, "x")


def test_attach_facilities_records_unknown_classes():
    geo = {
        "type": "FeatureCollection",
        "features": [
            {
                "type": "Feature",
                "properties": {"NAME": "X", "CLASS": "NOTICEBOARD"},
                "geometry": {"type": "Point", "coordinates": [103.9, 1.35]},
            },
            {
                "type": "Feature",
                "properties": {"NAME": "X", "CLASS": "TOILET"},
                "geometry": {"type": "Point", "coordinates": [103.9, 1.35]},
            },
        ],
    }
    out = b.attach_facilities([{"n": "X", "la": 1.35, "lo": 103.9}], geo)
    assert out[0]["f"] == ["Toilet"]
    assert dict(b.LAST_UNKNOWN_FACILITIES) == {"NOTICEBOARD": 1}


# ---------------------------------------------------------------- toilets


def _geo_toilet(name, lat, lng, categories=("amenity.toilet",), street=""):
    props = {"lat": lat, "lon": lng, "categories": list(categories)}
    if name:
        props["name"] = name
    if street:
        props["street"] = street
    return {"type": "Feature", "properties": props, "geometry": None}


def test_compact_geoapify_toilets_reads_name_position_and_kind():
    body = {
        "features": [
            _geo_toilet("Jurong Point", 1.339912, 103.706512),
            _geo_toilet("", 1.35, 103.85, street="Bishan Road"),
            _geo_toilet("Outside", 1.0, 103.8),  # not in Singapore
            {"properties": {"name": "No position"}},
            "junk",
        ]
    }
    out = b.compact_geoapify_toilets(body)
    assert out == [
        {"n": "Jurong Point", "la": 1.33991, "lo": 103.70651, "k": "mall"},
        {"n": "Toilet, Bishan Road", "la": 1.35, "lo": 103.85, "k": "other"},
    ]
    assert b.compact_geoapify_toilets({"features": "x"}) == []
    assert b.compact_geoapify_toilets(None) == []


@pytest.mark.parametrize(
    ("name", "cats", "kind"),
    [
        ("Toa Payoh Bus Interchange", (), "station"),
        ("Bishan MRT Station", (), "station"),
        ("Punggol LRT", (), "station"),
        ("Plaza Singapura", (), "mall"),
        ("Northpoint City", (), "mall"),
        ("Tiong Bahru Market", (), "hawker"),
        ("Old Airport Road Food Centre", (), "hawker"),
        ("Bishan Park", (), "park"),
        ("East Coast Park C2", (), "park"),
        ("Toilet", (), "other"),
        ("", ("amenity.toilet", "commercial.shopping_mall"), "mall"),
        ("", ("amenity.toilet", "public_transport.subway"), "station"),
        ("", ("amenity.toilet", "leisure.park"), "park"),
    ],
)
def test_toilet_kind_from_name_and_categories(name, cats, kind):
    assert b.toilet_kind(name, list(cats)) == kind


def test_merge_toilets_dedupes_within_30_m_and_keeps_the_clearest_name():
    out = b.merge_toilets(
        [
            {"n": "Toilet", "la": 1.30000, "lo": 103.80000, "k": "other"},
            {"n": "Bedok Interchange Hawker Centre", "la": 1.30010, "lo": 103.80010, "k": "hawker"},
            {"n": "Toilet, Bedok North Road", "la": 1.30000, "lo": 103.80020, "k": "other"},
            {"n": "Far away", "la": 1.30050, "lo": 103.80000, "k": "other"},  # ~55 m
        ]
    )
    names = sorted(t["n"] for t in out)
    assert names == ["Bedok Interchange Hawker Centre", "Far away"]
    kept = next(t for t in out if t["n"].startswith("Bedok"))
    assert kept["k"] == "hawker"


def test_merge_toilets_keeps_a_specific_kind_from_a_dropped_twin():
    out = b.merge_toilets(
        [
            {"n": "Jurong Point Shopping Centre", "la": 1.3, "lo": 103.7, "k": "other"},
            {"n": "Toilet", "la": 1.3001, "lo": 103.7, "k": "mall"},
        ]
    )
    assert out == [{"n": "Jurong Point Shopping Centre", "la": 1.3, "lo": 103.7, "k": "mall"}]


def test_park_toilet_points_takes_nparks_toilets_with_the_park_name():
    def pt(lat, lng, cls, name=""):
        return {
            "type": "Feature",
            "geometry": {"type": "Point", "coordinates": [lng, lat]},
            "properties": {"NAME": name, "CLASS": cls},
        }

    geo = {
        "features": [
            pt(1.3001, 103.8, "TOILET"),
            pt(1.3002, 103.8, "PUBLIC WASHROOM"),
            pt(1.3003, 103.8, "PLAYGROUND"),
            pt(1.4, 103.95, "TOILET", name="Coney Island"),
            pt(1.45, 103.7, "TOILET"),
        ]
    }
    parks = [{"n": "Bishan Park", "la": 1.3, "lo": 103.8}]
    out = b.park_toilet_points(geo, parks)
    assert out == [
        {"n": "Bishan Park", "la": 1.3001, "lo": 103.8, "k": "park"},
        {"n": "Bishan Park", "la": 1.3002, "lo": 103.8, "k": "park"},
        {"n": "Coney Island", "la": 1.4, "lo": 103.95, "k": "park"},
        {"n": "Park toilet", "la": 1.45, "lo": 103.7, "k": "park"},
    ]


def _places_page(n, start=0):
    return {
        "type": "FeatureCollection",
        "features": [
            # A 100 x 10 grid ~330 m apart in the south-west, away from the hawker and park.
            _geo_toilet(f"Toilet {k}", 1.16 + (k // 100) * 0.003, 103.65 + (k % 100) * 0.003)
            for k in range(start, start + n)
        ],
    }


@respx.mock
async def test_build_toilets_pages_geoapify_until_an_empty_page():
    pages = {0: _places_page(500), 500: _places_page(500, 500), 1000: {"features": []}}

    def answer(request):
        assert request.url.params["categories"] == "amenity.toilet"
        assert request.url.params["filter"] == "rect:103.59,1.15,104.1,1.48"
        assert request.url.params["limit"] == "500"
        assert request.url.params["apiKey"] == "secret-key"
        return httpx.Response(200, json=pages[int(request.url.params["offset"])])

    route = respx.get(b.GEOAPIFY_PLACES_URL).mock(side_effect=answer)
    hawkers = [{"id": "1", "n": "Adam Road Food Centre", "la": 1.32413, "lo": 103.81416}]
    parks = [{"n": "Bishan Park", "la": 1.36, "lo": 103.84, "k": "park"}]
    async with httpx.AsyncClient() as c:
        out = await b.build_toilets(c, "secret-key", hawkers, parks)
    assert route.call_count == 3
    assert len(out) == 1002
    assert {"n": "Adam Road Food Centre", "la": 1.32413, "lo": 103.81416, "k": "hawker"} in out
    assert {"n": "Bishan Park", "la": 1.36, "lo": 103.84, "k": "park"} in out
    assert "secret-key" not in json.dumps(out)


@respx.mock
async def test_build_toilets_stops_after_a_short_page_and_at_max_pages():
    route = respx.get(b.GEOAPIFY_PLACES_URL).mock(
        return_value=httpx.Response(200, json=_places_page(3))
    )
    async with httpx.AsyncClient() as c:
        out = await b.build_toilets(c, "k", [], [])
    assert route.call_count == 1
    assert len(out) == 3

    route.mock(side_effect=lambda r: httpx.Response(200, json=_places_page(500)))
    async with httpx.AsyncClient() as c:
        await b.build_toilets(c, "k", [], [], max_pages=4)
    assert route.call_count == 1 + 4


async def test_build_toilets_needs_a_key():
    async with httpx.AsyncClient() as c:
        with pytest.raises(RuntimeError, match="GEOAPIFY_API_KEY"):
            await b.build_toilets(c, None, [], [])


@respx.mock
async def test_build_toilets_error_never_names_the_key(caplog):
    caplog.set_level(logging.INFO)  # httpx logs every request URL at INFO
    respx.get(b.GEOAPIFY_PLACES_URL).mock(return_value=httpx.Response(401))
    async with httpx.AsyncClient() as c:
        with pytest.raises(RuntimeError) as err:
            await b.build_toilets(c, "secret-key", [], [])
    assert "secret-key" not in str(err.value)
    assert err.value.__cause__ is None and err.value.__suppress_context__
    assert "apiKey=***" in caplog.text  # the request was logged, with the key masked
    assert "secret-key" not in caplog.text


@respx.mock
async def test_build_keeps_previous_toilets_when_geoapify_fails(tmp_path, monkeypatch):
    monkeypatch.setenv("LTA_ACCOUNT_KEY", "test-key")
    monkeypatch.setenv("GEOAPIFY_API_KEY", "secret-key")
    get_settings.cache_clear()
    stops = [
        {
            "BusStopCode": f"{i:05d}",
            "Description": "S",
            "RoadName": "R",
            "Latitude": 1.3,
            "Longitude": 103.8,
        }
        for i in range(4100)
    ]
    respx.get(f"{LTA}/BusStops").mock(
        side_effect=lambda r: httpx.Response(
            200,
            json={"value": stops[int(r.url.params["$skip"]) : int(r.url.params["$skip"]) + 500]},
        )
    )
    respx.get(b.DATASTORE_URL).mock(return_value=httpx.Response(500))
    respx.get(url__startswith="https://api-open.data.gov.sg/v1/public/api/datasets/").mock(
        return_value=httpx.Response(500)
    )
    respx.get(b.ONEMAP_SEARCH_URL).mock(return_value=httpx.Response(200, json={"results": []}))
    respx.get(b.GEOAPIFY_PLACES_URL).mock(return_value=httpx.Response(500))
    (tmp_path / "toilets.json").write_text('[{"n":"Old","la":1.3,"lo":103.8,"k":"mall"}]')

    async with httpx.AsyncClient() as c:
        manifest = await build_static.build(
            tmp_path, c, geocode_cache=None, pause=0, today=date(2026, 10, 20)
        )
    assert manifest["files"]["toilets"]["count"] == 1  # kept from the previous run
    assert "Old" in (tmp_path / "toilets.json").read_text()
    report = json.loads((tmp_path.parent / "build_report.json").read_text())
    assert "secret-key" not in json.dumps(report)
    get_settings.cache_clear()


@respx.mock
async def test_build_keeps_previous_park_toilets_when_nparks_fails(tmp_path, monkeypatch):
    monkeypatch.setenv("LTA_ACCOUNT_KEY", "test-key")
    monkeypatch.setenv("GEOAPIFY_API_KEY", "secret-key")
    get_settings.cache_clear()
    b.LAST_PARK_TOILETS[:] = [{"n": "Stale", "la": 1.2, "lo": 103.7, "k": "park"}]
    stops = [
        {
            "BusStopCode": f"{i:05d}",
            "Description": "S",
            "RoadName": "R",
            "Latitude": 1.3,
            "Longitude": 103.8,
        }
        for i in range(4100)
    ]
    respx.get(f"{LTA}/BusStops").mock(
        side_effect=lambda r: httpx.Response(
            200,
            json={"value": stops[int(r.url.params["$skip"]) : int(r.url.params["$skip"]) + 500]},
        )
    )
    respx.get(b.DATASTORE_URL).mock(return_value=httpx.Response(500))
    respx.get(url__startswith="https://api-open.data.gov.sg/v1/public/api/datasets/").mock(
        return_value=httpx.Response(500)
    )
    respx.get(b.ONEMAP_SEARCH_URL).mock(return_value=httpx.Response(200, json={"results": []}))
    respx.get(b.GEOAPIFY_PLACES_URL).mock(return_value=httpx.Response(200, json=_places_page(350)))
    old = [
        {"n": "Bishan Park", "la": 1.36, "lo": 103.84, "k": "park"},
        {"n": "Old mall", "la": 1.3, "lo": 103.8, "k": "mall"},
    ]
    (tmp_path / "toilets.json").write_text(json.dumps(old))

    async with httpx.AsyncClient() as c:
        await build_static.build(tmp_path, c, geocode_cache=None, pause=0, today=date(2026, 10, 20))
    out = json.loads((tmp_path / "toilets.json").read_text())
    names = {t["n"] for t in out}
    assert len(out) == 351  # today's Geoapify toilets + yesterday's park toilet
    assert "Bishan Park" in names  # NParks failed today: yesterday's park toilets stay
    assert "Old mall" not in names  # the rest is today's data
    assert "Stale" not in names  # nothing left over from an earlier build in this process
    get_settings.cache_clear()
