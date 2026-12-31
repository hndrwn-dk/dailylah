import 'dart:async';
// Shared fakes and set-up for the regression tests (see docs/QA.md).
//
// Bundles are read from the committed copies in ../web/data, so screens render with
// real Singapore data. The API, location and storage are faked; nothing touches the network.
import 'dart:convert';
import 'dart:io';

import 'package:dailylah/ui/more_settings.dart';
import 'package:dailylah/ui/more.dart';
import 'package:dailylah/api.dart';
import 'package:dailylah/data.dart';
import 'package:dailylah/logic.dart' show FoodKind;
import 'package:dailylah/main.dart';
import 'package:dailylah/models.dart';
import 'package:dailylah/providers.dart';
import 'package:dailylah/ui/app_frame.dart';
import 'package:dailylah/ui/theme.dart';
import 'package:dailylah/store.dart';
import 'package:dailylah/ui/widgets.dart' show foodIcon;
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';

// ------------------------------------------------------------------ fixtures

const tampinesInt = BusStop(code: '75009', name: 'Tampines Int', road: 'Tampines Ctrl 1', lat: 1.354076, lng: 103.943391);
const fullertonSq = BusStop(code: '03011', name: 'Fullerton Sq', road: 'Fullerton Rd', lat: 1.285618, lng: 103.853422);

/// A fully set-up household: HDB home in Tampines, office in Raffles Place, a school,
/// a custom place, starred lines, two compared blocks and one watched block.
const householdFavorites = Favorites(
  places: {
    PlaceKind.home: Place(
      kind: PlaceKind.home,
      stops: [tampinesInt],
      address: '156 TAMPINES ST 12',
      postal: '521156',
      addrLat: 1.35159,
      addrLng: 103.94503,
    ),
    PlaceKind.work: Place(
      kind: PlaceKind.work,
      stops: [fullertonSq],
      address: '1 RAFFLES PLACE',
      addrLat: 1.2841,
      addrLng: 103.8514,
      go: TimeOfDayHM(8, 0),
      back: TimeOfDayHM(18, 0),
    ),
    PlaceKind.school: Place(
      kind: PlaceKind.school,
      address: 'TAMPINES PRIMARY SCHOOL',
      addrLat: 1.3496,
      addrLng: 103.9433,
      go: TimeOfDayHM(7, 0),
      back: TimeOfDayHM(13, 30),
    ),
  },
  extraPlaces: [
    Place(kind: PlaceKind.other, name: 'Gym', address: 'TAMPINES HUB', addrLat: 1.3533, addrLng: 103.9402),
  ],
  lines: {'EWL', 'DTL'},
  onboarded: true,
  showPrayer: true,
  showHalal: true,
  evPlug: 'Type 2',
  compareBlocks: ['156|TAMPINES ST 12', '508|TAMPINES CTRL 1'],
  watchedBlocks: {'156|TAMPINES ST 12': 0},
);

/// A few days of logged trips, parking and meals for the History tab.
Habits sampleHabits(DateTime now) => Habits(
      trips: [
        TripLog(route: 'home>work', start: now.subtract(const Duration(days: 1, hours: 1)), minutes: 42, mode: 'transit', km: 18.2),
        TripLog(route: 'work>home', start: now.subtract(const Duration(hours: 13)), minutes: 55, rainy: true, costCents: 219),
        TripLog(route: 'home>school', start: now.subtract(const Duration(days: 9)), minutes: 18, mode: 'car'),
      ],
      parkings: [
        ParkLog(name: 'Tampines Mall Car Park With A Very Long Name', start: now.subtract(const Duration(days: 2)), minutes: 130, costCents: 360),
      ],
      meals: [MealLog(hawkerId: 'unknown-id', at: now.subtract(const Duration(hours: 20)))],
    );

/// Tuesday 07:00, Tuesday 19:00 and Saturday 10:00 (no commute: weekend card).
final tuesdayMorning = DateTime(2026, 10, 20, 7);
final tuesdayEvening = DateTime(2026, 10, 20, 19);
final saturdayMorning = DateTime(2026, 10, 24, 10);

// ------------------------------------------------------------------ fakes

/// A train alerts answer with LTA's messages, posted at 6.40 am on the test day; [segments] make it a disruption.
Map<String, dynamic> trainNotice(List<String> messages,
        {List<Map<String, String>> segments = const [], String at = '2026-10-20 06:40:00'}) =>
    {
      'data': {
        'value': {
          'Status': segments.isEmpty ? 1 : 2,
          'AffectedSegments': segments,
          'Message': [for (final m in messages) {'Content': m, 'CreatedDate': at}],
        },
      },
    };

const delayMessage =
    '0640hrs: EWL - Additional travelling time of 15 minutes between Tampines and Paya Lebar stations due to a train fault.';
const diversionMessage = '20/10/2026 06:40-Bus service 10 has been diverted from Tampines Avenue 5 to ply along '
    'Tampines Avenue 2 in the Kent Ridge Direction, due to a burst pipe. 2 bus stops skipped: BS 75059 & BS 75049.';

/// Typical live answers: showers in Tampines, all lines normal, buses on the way.
class FakeApi extends DailyLahApi {
  FakeApi({this.disruptedLine, this.liftsOut = const []});

  /// Rows of /v1/lifts: none out unless a test says so.
  final List<Map<String, String>> liftsOut;

  /// What was asked of /v1/walk (from, to).
  final walks = <(double, double, double, double)>[];

  /// The answer of /v1/walk: the contract's example, down Stamford Road and up Canning Rise.
  Map<String, dynamic> walkAnswer = {
    'fetched_at': 1793850000,
    'data': {
      'metres': 395,
      'line': 'cq{F_uzxRw@pB{@nBy@fBUlCOnC',
      'steps': [
        {'t': 'Right', 'r': 'STAMFORD ROAD', 'm': 210, 'la': 1.29314, 'lo': 103.85248},
        {'t': 'Left', 'r': 'CANNING RISE', 'm': 185, 'la': 1.29401, 'lo': 103.85083},
      ],
    },
  };

  @override
  Future<Map<String, dynamic>> walk(double fromLat, double fromLng, double toLat, double toLng) async {
    walks.add((fromLat, fromLng, toLat, toLng));
    return walkAnswer;
  }

  @override
  Future<Map<String, dynamic>> lifts() async => {'fetched_at': 1793850000, 'data': liftsOut};

  /// When set (e.g. 'EWL'), train alerts report a disruption on that line.
  final String? disruptedLine;

  /// The whole answer of /v1/train-alerts, for LTA's notices ([trainNotice]).
  Map<String, dynamic>? trainBody;

  @override
  Future<Map<String, dynamic>> forecast() async => {
        'fetched_at': 0,
        'data': {
          'data': {
            'area_metadata': [
              {'name': 'Tampines', 'label_location': {'latitude': 1.345, 'longitude': 103.944}},
              {'name': 'City', 'label_location': {'latitude': 1.292, 'longitude': 103.844}},
            ],
            'items': [
              {
                'valid_period': {'text': '7 to 9 AM'},
                'forecasts': [
                  {'area': 'Tampines', 'forecast': 'Thundery Showers'},
                  {'area': 'City', 'forecast': 'Partly Cloudy (Day)'},
                ],
              },
            ],
          },
        },
      };

  @override
  Future<Map<String, dynamic>> trainAlerts() async => trainBody ?? (disruptedLine == null
      ? {
          'data': {'value': {'Status': 1, 'AffectedSegments': [], 'Message': []}},
        }
      : {
          'data': {
            'value': {
              'Status': 2,
              'AffectedSegments': [
                {
                  'Line': disruptedLine,
                  'Direction': 'Pasir Ris',
                  'Stations': 'EW1,EW2,EW3',
                  'FreePublicBus': 'EW1,EW2,EW3',
                  'FreeMRTShuttle': 'EW1,EW3',
                  'MRTShuttleDirection': 'Both',
                },
              ],
              'Message': [
                {'Content': 'Train service delayed between Pasir Ris and Simei.', 'CreatedDate': '2026-10-20 06:50:00'},
              ],
            },
          },
        });

  @override
  Future<Map<String, dynamic>> busArrival(String stopCode) async {
    String at(int min) => DateTime(2026, 10, 20, 7, min).toIso8601String();
    return {
      'data': {
        'Services': [
          {
            'ServiceNo': '10',
            'NextBus': {'EstimatedArrival': at(3), 'Load': 'SEA', 'Feature': 'WAB', 'Type': 'DD'},
            'NextBus2': {'EstimatedArrival': at(12), 'Load': 'SDA', 'Feature': 'WAB', 'Type': 'DD'},
          },
          {
            'ServiceNo': '858A',
            'NextBus': {'EstimatedArrival': at(7), 'Load': 'LSD', 'Feature': '', 'Type': 'SD'},
          },
        ],
      },
    };
  }

  @override
  Future<Map<String, dynamic>> weather(String kind) async => {'fetched_at': 0, 'data': {}};

  @override
  Future<Map<String, dynamic>> carparks() async => {'data': {}};

  @override
  Future<Map<String, dynamic>> taxis() async => {
        'data': [
          [1.354, 103.943],
          [1.3541, 103.9431],
          [1.3525, 103.9450],
        ],
      };

  @override
  Future<Map<String, dynamic>> parking() async => {'data': []};

  @override
  Future<Map<String, dynamic>> trafficIncidents() async => {'data': []};

  /// Every point /v1/trip-extras was asked for, as (mode, lat, lng).
  final List<(String, double, double)> extrasAsked = [];

  /// Set to make /v1/trip-extras fail, or to answer with no places.
  bool extrasDown = false;
  bool extrasEmpty = false;

  @override
  Future<Map<String, dynamic>> tripExtras(String mode, double lat, double lng) async {
    extrasAsked.add((mode, lat, lng));
    if (extrasDown) throw StateError('LTA down');
    const at = 1793850000; // 5 Nov 2026 02:20 UTC
    return {
      'fetched_at': at,
      'data': switch (mode) {
        'taxi' => {'mode': mode, 'radius': 500, 'count': 12},
        'bicycle' => {
            'mode': mode,
            'radius': 500,
            'items': extrasEmpty
                ? const <Object>[]
                : [
                    {'name': 'SIGLAP SOUTH CC', 'type': 'Yellow Box', 'racks': 24, 'sheltered': true, 'la': lat, 'lo': lng, 'm': 40},
                    {'name': 'BLK 1 RACKS', 'type': 'Racks', 'racks': 1, 'sheltered': false, 'la': lat, 'lo': lng, 'm': 210},
                  ],
          },
        _ => {
            'mode': mode,
            'radius': 1000,
            'items': extrasEmpty
                ? const <Object>[]
                : [
                    {'id': 'A1', 'name': 'BLK 1 CAR PARK', 'agency': 'HDB', 'lots': mode == 'car' ? 102 : 1, 'm': 120, 'la': lat, 'lo': lng},
                    {'id': 'U2', 'name': 'EAST COAST RD', 'agency': 'URA', 'lots': 0, 'm': 480, 'la': lat, 'lo': lng},
                  ],
          },
      },
    };
  }

  @override
  Future<Map<String, dynamic>> crowd(String line, {String kind = 'realtime'}) async =>
      kind == 'forecast' ? crowdForecast : {'data': {}};

  /// The answer of /v1/crowd/{line}?kind=forecast; see [crowdForecastFor].
  Map<String, dynamic> crowdForecast = {'data': {}};

  @override
  Future<Map<String, dynamic>> agent(String regNo) async => {'data': {}};

  /// One EV location (id "EV1") at every postal code: Type 2, 1 of 2 chargers free.
  @override
  Future<Map<String, dynamic>> ev(String postal) async => {
        'fetched_at': 0,
        'data': [
          {
            'id': 'EV1',
            'n': 'Test car park',
            'pl': [
              {'t': 'Type 2', 'c': 'AC', 'kw': 7.4, 'p': 0.698, 'pu': 'kWh', 'n': 2, 'a': 1},
            ],
          },
        ],
      };
}

/// LTA's crowd forecast for [stations] on [day]: quiet, but for [levels] by half-hour ('19:30': 'h').
Map<String, dynamic> crowdForecastFor(DateTime day, List<String> stations, Map<String, String> levels) {
  String two(int n) => '$n'.padLeft(2, '0');
  final date = '${day.year}-${two(day.month)}-${two(day.day)}';
  return {
    'fetched_at': 0,
    'data': {
      'value': [
        {
          'Date': '${date}T00:00:00+08:00',
          'Stations': [
            for (final st in stations)
              {
                'Station': st,
                'Interval': [
                  for (var i = 0; i < 48; i++)
                    if ('${two(i ~/ 2)}:${i.isEven ? '00' : '30'}' case final time)
                      {'Start': '${date}T$time:00+08:00', 'CrowdLevel': levels[time] ?? 'l'},
                ],
              },
          ],
        },
      ],
    },
  };
}

/// Saves the forecast, train alerts and UV of [at] on the phone, as if the app had been open then.
Future<void> seedLiveCache(DateTime at) async {
  final api = FakeApi(), cache = LiveCache();
  for (final (name, body) in [
    ('forecast', await api.forecast()),
    ('train-alerts', await api.trainAlerts()),
    ('weather-uv', await api.weather('uv')),
  ]) {
    await cache.write(name, {...body, 'fetched_at': at.millisecondsSinceEpoch ~/ 1000});
  }
}

/// No network at all: every call fails the way dio fails without a connection.
class OfflineApi extends FakeApi {
  @override
  Future<Map<String, dynamic>> walk(double fromLat, double fromLng, double toLat, double toLng) async => _down('/v1/walk');
  Never _down(String path) => throw DioException(
        requestOptions: RequestOptions(path: path),
        type: DioExceptionType.connectionError,
        message: 'offline (test)',
      );

  @override
  Future<Map<String, dynamic>> forecast() async => _down('/v1/weather/forecast');
  @override
  Future<Map<String, dynamic>> trainAlerts() async => _down('/v1/train-alerts');
  @override
  Future<Map<String, dynamic>> busArrival(String stopCode) async => _down('/v1/bus-arrival');
  @override
  Future<Map<String, dynamic>> weather(String kind) async => _down('/v1/weather/$kind');
  @override
  Future<Map<String, dynamic>> carparks() async => _down('/v1/carpark');
  @override
  Future<Map<String, dynamic>> taxis() async => _down('/v1/taxi');
  @override
  Future<Map<String, dynamic>> parking() async => _down('/v1/parking');
  @override
  Future<Map<String, dynamic>> trafficIncidents() async => _down('/v1/traffic-incidents');
  @override
  Future<Map<String, dynamic>> tripExtras(String mode, double lat, double lng) async => _down('/v1/trip-extras');
  @override
  Future<Map<String, dynamic>> lifts() async => _down('/v1/lifts');
  @override
  Future<Map<String, dynamic>> crowd(String line, {String kind = 'realtime'}) async => _down('/v1/crowd');
  @override
  Future<Map<String, dynamic>> agent(String regNo) async => _down('/v1/agent');
  @override
  Future<Map<String, dynamic>> ev(String postal) async => _down('/v1/ev');
}

/// Bundles from the committed web/data folder, parsed once per test run.
class FileBundles extends BundleRepository {
  static final _cache = <String, Object?>{};

  @override
  Future<Object?> load(String name) async => _cache.putIfAbsent(name, () {
        final f = File('../web/data/$name.json');
        return f.existsSync() ? jsonDecode(f.readAsStringSync()) : null;
      });
}

/// Late at night: no bus at any stop.
class NoBusesApi extends FakeApi {
  @override
  Future<Map<String, dynamic>> busArrival(String stopCode) async => {'data': {'Services': []}};
}

/// The bundles with last and first rides: bus 10 at Fullerton Sq 5:30 am to 11:52 pm on weekdays, the East-West Line
/// from Raffles Place 5:41 am to 11:38 pm on Tuesday 20 and Wednesday 21 October 2026.
class NightBundles extends FileBundles {
  NightBundles({this.trains = true});
  final bool trains;

  @override
  Future<Object?> load(String name) async => switch (name) {
        'bus_times' => {
            for (final d in const [1, 2])
              '10|$d': [
                ['03011', 330, 1432, 335, 1420, 360, 1400],
                ['75009', 335, 1425],
              ],
          },
        'train_times' when trains => {
            'dates': {'2026-10-20': 0, '2026-10-21': 0},
            'runs': [
              [0, 'EWL', ['EW14', 'EW13', 'EW2', 'EW1'], [0, 2, 24, 27], [341, 1410, 1418]],
              [0, 'EWL', ['EW1', 'EW2', 'EW13', 'EW14'], [0, 3, 25, 27], [330, 1405]],
            ],
          },
        'train_times' => null,
        _ => await super.load(name),
      };
}

/// New Year's Eve 2026 as an entry of special_days.json. Sample facts for the tests, not checked ones.
const newYearsEve = <String, Object?>{
  'id': 'nye-2026',
  'name': "New Year's Eve",
  'day': '2026-12-31',
  'show': '2026-12-30',
  'checked': '2026-12-31',
  'events': [
    {'n': 'Marina Bay Countdown 2027', 'p': 'Marina Bay', 't': '22:30', 'note': 'Fireworks from 10:30 PM'},
    {'n': 'Tampines countdown', 'p': 'Our Tampines Hub', 't': null},
  ],
  'roads': [
    {'n': 'Bayfront Avenue, Esplanade Drive', 'from': '18:00', 'to': '26:00'},
  ],
  'stations': [
    {'n': 'Bayfront, Stadium', 'note': 'Trains may not stop here when it is crowded'},
  ],
  'rides': [
    {'n': 'Last trains from City Hall 2:15 AM', 'lines': ['NSL', 'EWL']},
  ],
  'later': {'buses': 'some', 'lines': ['SLRT', 'PLRT']},
  'links': [
    {'n': 'SMRT: late trains and buses', 'u': 'https://www.smrt.com.sg/'},
  ],
};

/// The night times with [special] as special_days.json; the holidays are those of web/data.
class SpecialBundles extends NightBundles {
  SpecialBundles([this.special = const [newYearsEve]]);
  final Object? special;

  @override
  Future<Object?> load(String name) async => name == 'special_days' ? special : await super.load(name);
}

/// First install with no network: no bundle has ever been downloaded.
class NoBundles extends BundleRepository {
  @override
  Future<Object?> load(String name) async => null;
}

/// Location with a chosen permission answer. Granted = standing at Tampines Int.
class FakeGeolocator extends GeolocatorPlatform {
  FakeGeolocator(this.permission, {this.gate, this.at, this.roughFirst});
  final LocationPermission permission;

  /// When set, the first current position comes only once the test completes it (a slow GPS
  /// fix); later ones come at once.
  final Completer<void>? gate;

  /// Where the phone is (Tampines Int when null), to 10 m.
  final ({double lat, double lng})? at;

  /// When set, the first fix is here and rough (150 m); later fixes give [at].
  final ({double lat, double lng})? roughFirst;

  /// How many current positions were asked for.
  int fixes = 0;

  /// How many position streams were opened.
  int streams = 0;

  Position _fix(double lat, double lng, double accuracy) => Position.fromMap({
        'latitude': lat,
        'longitude': lng,
        'timestamp': DateTime(2026, 10, 20, 7).millisecondsSinceEpoch,
        'accuracy': accuracy,
      });

  Position get _here => _fix(at?.lat ?? tampinesInt.lat, at?.lng ?? tampinesInt.lng, 10);

  bool get _ok => permission == LocationPermission.always || permission == LocationPermission.whileInUse;

  @override
  Future<LocationPermission> checkPermission() async => permission;
  @override
  Future<LocationPermission> requestPermission() async => permission;
  @override
  Future<bool> isLocationServiceEnabled() async => true;
  @override
  Future<Position?> getLastKnownPosition({bool forceLocationManager = false}) async => _ok ? _here : null;
  @override
  Future<Position> getCurrentPosition({LocationSettings? locationSettings}) async {
    if (!_ok) throw const PermissionDeniedException('denied (test)');
    final first = fixes++ == 0;
    if (first && gate != null) await gate!.future;
    if (first && roughFirst != null) return _fix(roughFirst!.lat, roughFirst!.lng, 150);
    return _here;
  }

  @override
  Stream<Position> getPositionStream({LocationSettings? locationSettings}) {
    streams++;
    return _ok ? Stream.value(_here) : Stream.error(const PermissionDeniedException('denied (test)'));
  }
}

// ------------------------------------------------------------------ conditions

/// One row of the "special conditions" table in docs/QA.md, section 4.
class Condition {
  const Condition(
    this.name, {
    this.offline = false,
    this.cachedBundles = true,
    this.location = LocationPermission.whileInUse,
    this.textScale = 1.0,
    this.size = const Size(412, 915),
    this.dark = false,
  });

  final String name;
  final bool offline;
  final bool cachedBundles;
  final LocationPermission location;
  final double textScale;
  final Size size; // logical pixels
  final bool dark;
}

const conditions = [
  Condition('normal'),
  Condition('offline with cache', offline: true),
  Condition('offline first install', offline: true, cachedBundles: false),
  Condition('location denied forever', location: LocationPermission.deniedForever),
  Condition('text 200%', textScale: 2.0, size: Size(360, 780)),
  Condition('dark mode', dark: true),
  Condition('small screen 320dp', size: Size(320, 568)),
  Condition('text 200% on 320dp', textScale: 2.0, size: Size(320, 640)),
  // A Galaxy Z Fold opened flat and held on its side: wide and short.
  Condition('foldable landscape 880dp', size: Size(880, 600)),
  // The narrowest two columns there are: 416 dp each, at the largest text that still gets two.
  Condition('foldable landscape 880dp, text 130%', textScale: 1.3, size: Size(880, 600)),
  // Wider than the two-column layout gets: the page colour shows beside it.
  Condition('tablet 1280dp', size: Size(1280, 800)),
  // The smallest phone still common (360x640 dp) at the first step of larger text.
  Condition('phone 360x640dp, text 130%', textScale: 1.3, size: Size(360, 640)),
  // A phone on its side: one 600 dp column and very little height.
  Condition('phone on its side 640x360dp', size: Size(640, 360)),
  // The wide window with the largest text (one 600 dp column again) in dark mode.
  Condition('foldable landscape 880dp, dark, text 200%', textScale: 2.0, size: Size(880, 600), dark: true),
];

/// Applies a condition to the test view and fakes. Call at the start of each test.
Future<void> applyCondition(WidgetTester tester, Condition c, {Map<String, Object> prefs = const {}}) async {
  SharedPreferences.setMockInitialValues(prefs);
  GeolocatorPlatform.instance = FakeGeolocator(c.location);
  tester.view.devicePixelRatio = 3;
  tester.view.physicalSize = c.size * 3;
  tester.platformDispatcher.textScaleFactorTestValue = c.textScale;
  tester.platformDispatcher.platformBrightnessTestValue = c.dark ? Brightness.dark : Brightness.light;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearAllTestValues);
}

/// Toilets for the tests ("Need a toilet?"), fixed so the tests do not change with the daily
/// `toilets` bundle: around Tampines Int, along bus 10 towards Changi General Hospital, and at Bedok.
const harnessToilets = [
  Toilet(name: 'Our Tampines Hub', lat: 1.35325, lng: 103.94060, kind: ToiletKind.mall),
  Toilet(name: 'Tampines Mall', lat: 1.35260, lng: 103.94480, kind: ToiletKind.mall),
  Toilet(name: 'Tampines Round Market', lat: 1.35350, lng: 103.94280, kind: ToiletKind.hawker),
  Toilet(name: 'Toilet, Simei Street 3', lat: 1.34020, lng: 103.94850),
  Toilet(name: 'Bedok Mall', lat: 1.32480, lng: 103.92920, kind: ToiletKind.mall),
];

/// Two stations with lifts out: Raffles Place, listed under both its lines, and Ang Mo Kio.
const sampleLiftsOut = [
  {'c': 'EW14', 'n': 'Raffles Place', 'id': 'B1L01', 'd': 'Exit B Street level - Concourse'},
  {'c': 'NS26', 'n': 'Raffles Place', 'id': 'B1L01', 'd': 'Exit B Street level - Concourse'},
  {'c': 'NS16', 'n': 'Ang Mo Kio', 'id': '', 'd': ''},
];

List<Override> overridesFor(Condition c, Favorites fav, DateTime now,
        {String? disruptedLine, List<Map<String, String>> liftsOut = const [], FakeApi? api, BundleRepository? bundles}) => [
      toiletsProvider.overrideWith((ref) async => c.cachedBundles ? harnessToilets : const <Toilet>[]),
      initialFavoritesProvider.overrideWithValue(fav),
      apiProvider.overrideWithValue(api ?? (c.offline ? OfflineApi() : FakeApi(disruptedLine: disruptedLine, liftsOut: liftsOut))),
      bundleRepoProvider.overrideWithValue(bundles ?? (c.cachedBundles ? FileBundles() : NoBundles())),
      clockProvider.overrideWith((ref) => Stream.value(now)),
    ];

/// The whole app (setup or tabs, depending on [fav.onboarded]).
Widget appUnder(Condition c, Favorites fav, DateTime now,
        {String? disruptedLine, List<Map<String, String>> liftsOut = const [], FakeApi? api, BundleRepository? bundles}) => ProviderScope(retry: noRetry,
      overrides: overridesFor(c, fav, now, disruptedLine: disruptedLine, liftsOut: liftsOut, api: api, bundles: bundles),
      child: const DailyLahApp(),
    );

/// A single page, themed like the app.
Widget pageUnder(Condition c, Favorites fav, DateTime now, Widget page, {FakeApi? api, BundleRepository? bundles}) => ProviderScope(retry: noRetry,
      overrides: overridesFor(c, fav, now, api: api, bundles: bundles),
      child: MaterialApp(
        theme: buildTheme(Brightness.light),
        darkTheme: buildTheme(Brightness.dark),
        // As in the app: the frame, and a pushed page in its phone-wide column.
        builder: (context, child) => AppFrame(child: child!),
        home: PhoneColumn(child: page),
      ),
    );

/// Lets futures, bundle parsing and first animations finish without waiting for
/// repeating timers (live bus refresh, pulses) that would make pumpAndSettle time out.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(const Duration(milliseconds: 250));
  }
}

/// A tap target the accessibility check lets through for now: an open finding in docs/QA.md
/// ("Open findings"). [minWidth] and [minHeight] are its size today, so it may not shrink
/// further, and it is let through only while [screen] is in the tree (any screen when null).
/// Remove the entry in the pull request that fixes the finding.
class KnownSmallTarget {
  const KnownSmallTarget(this.id, this.node,
      {required this.minWidth, required this.minHeight, this.screen, this.maxViewWidth});
  final String id;
  final RegExp node;
  final double minWidth;
  final double minHeight;
  final Type? screen;

  /// Only on a window at most this wide (dp); any width when null.
  final double? maxViewWidth;
}

/// Empty since 2.11.1 fixed QA-01, QA-03 and QA-04: a tap target under 48 dp is fixed, not listed.
final knownSmallTargets = <KnownSmallTarget>[];

final _nodeRect = RegExp(r'Rect\.fromLTRB\(([-0-9.]+), ([-0-9.]+), ([-0-9.]+), ([-0-9.]+)\)');

/// What is on screen now can be used with TalkBack and a finger: every tappable thing is at least
/// 48 dp in both directions (Android's guideline) and has a label a screen reader can say.
/// Tap targets listed in [knownSmallTargets] are let through at the size they have today.
Future<void> expectAccessible(WidgetTester tester) async {
  final handle = tester.ensureSemantics();
  try {
    await tester.pump();
    final viewWidth = tester.view.physicalSize.width / tester.view.devicePixelRatio;
    final small = await androidTapTargetGuideline.evaluate(tester);
    if (!small.passed) {
      final nodes = (small.reason ?? '').split('\n').where((l) => l.contains('SemanticsNode#')).toList();
      final fresh = nodes.where((l) {
        final r = _nodeRect.firstMatch(l);
        if (r == null) return true;
        final width = double.parse(r[3]!) - double.parse(r[1]!);
        final height = double.parse(r[4]!) - double.parse(r[2]!);
        return !knownSmallTargets.any((k) =>
            k.node.hasMatch(l) &&
            width >= k.minWidth - 0.01 &&
            height >= k.minHeight - 0.01 &&
            (k.maxViewWidth == null || viewWidth <= k.maxViewWidth! + 0.01) &&
            (k.screen == null || find.byType(k.screen!).evaluate().isNotEmpty));
      }).toList();
      if (nodes.isEmpty || fresh.isNotEmpty) {
        fail('Tap targets under 48 dp:\n${nodes.isEmpty ? small.reason : fresh.join('\n')}');
      }
    }
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
  } finally {
    handle.dispose();
  }
}

ProviderContainer containerOf(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(MaterialApp)));

/// Scrolls the main list to the end so every widget below the fold is built and laid out.
/// With [accessible], what comes on screen on the way is checked too ([expectAccessible], every
/// other drag), so a small tap target in the middle of a long page is measured as well.
Future<void> scrollThrough(WidgetTester tester, {int times = 8, bool accessible = false}) async {
  final lists = find.byType(Scrollable).hitTestable();
  if (lists.evaluate().isEmpty) return;
  for (var i = 0; i < times; i++) {
    await tester.drag(lists.first, const Offset(0, -600), warnIfMissed: false);
    await tester.pump(const Duration(milliseconds: 200));
    if (accessible && i.isOdd) await expectAccessible(tester);
  }
}

/// The icons a halal place's row can have ([foodIcon]): none of them is the hawker centre's.
final halalIcons = {for (final k in FoodKind.values) foodIcon(k)};

/// From the More tab to one of its pages: [hub] is 'Alerts' or 'Extras'.
Future<void> openSettings(WidgetTester tester, String hub) async {
  final card = find.widgetWithText(SettingsHub, hub);
  await tester.scrollUntilVisible(card, 200,
      scrollable: find.descendant(of: find.byType(MorePage), matching: find.byType(Scrollable)).first);
  await Scrollable.ensureVisible(tester.element(card), alignment: 0.3);
  await settle(tester);
  await tester.tap(card);
  await settle(tester);
  expect(hub == 'Alerts' ? find.byType(AlertsPage) : find.byType(ExtrasPage), findsOneWidget);
}

/// A row of the page opened with [openSettings], scrolled to where it can be tapped.
Future<Finder> settingRow(WidgetTester tester, String title) async {
  final row = find.widgetWithText(SettingRow, title);
  final page = find.ancestor(of: find.byType(SettingGroup).first, matching: find.byType(Scaffold)).first;
  await tester.scrollUntilVisible(row, 200, scrollable: find.descendant(of: page, matching: find.byType(Scrollable)).first);
  await Scrollable.ensureVisible(tester.element(row), alignment: 0.5);
  await settle(tester);
  return row;
}
