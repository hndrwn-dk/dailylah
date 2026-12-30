// Notification rules from the PRD ("Aturan notifikasi proaktif"), checked by running the
// real background pass (runChecks) with a fake API and capturing what would be shown.
//
// Tests marked `skip: 'PRD gap …'` describe what the PRD asks for but the app does not do
// yet. They are listed in docs/QA.md; remove the skip once the gap is fixed.
import 'dart:convert';

import 'package:dailylah/background.dart';
import 'package:dailylah/l10n.dart';
import 'package:dailylah/logic.dart';
import 'package:dailylah/models.dart';
import 'package:dailylah/store.dart' show HabitsStore;
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import 'support/harness.dart';

const _notifChannel = MethodChannel('dexterous.com/flutter/local_notifications');
const _widgetChannel = MethodChannel('home_widget');
const _richChannel = MethodChannel('dailylah/notify');

/// Notifications "shown" during a test: the plain ones as the plugin's method-channel
/// arguments, and the ones with the custom layout as their note (id, title, body, pills).
final shown = <Map<Object?, Object?>>[];

/// Only the plain ones (flutter_local_notifications).
final plain = <Map<Object?, Object?>>[];

/// Notes sent to the custom layout (dailylah_notify), posted or not.
final rich = <Map<Object?, Object?>>[];

/// The "Don't show this again" button sent with each note, null without one.
final offs = <Map<Object?, Object?>?>[];

/// What Android answers to a note: true = posted with the custom layout.
var richOk = true;

List<String> pillsOf(Map<Object?, Object?> note) =>
    [for (final p in note['pills'] as List) '${(p as Map)['text']}'];

/// NSL and EWL both disrupted, NSL listed first.
class TwoLinesApi extends FakeApi {
  @override
  Future<Map<String, dynamic>> trainAlerts() async => {
        'data': {
          'value': {
            'Status': 2,
            'AffectedSegments': [
              {'Line': 'NSL', 'Direction': 'Both', 'Stations': 'NS1,NS2'},
              {'Line': 'EWL', 'Direction': 'Both', 'Stations': 'EW1,EW2,EW3'},
            ],
            'Message': [],
          },
        },
      };
}

/// Heat stress High at the station next to the household's home, UV index 8 (or no reading).
class HotApi extends FakeApi {
  HotApi({this.uvFails = false});
  final bool uvFails;

  @override
  Future<Map<String, dynamic>> weather(String kind) async {
    if (kind == 'wbgt') {
      return {
        'data': {
          'data': {
            'records': [
              {
                'item': {
                  'readings': [
                    {
                      'station': {'location': {'latitude': 1.3516, 'longitude': 103.945}},
                      'heatStress': 'High',
                    },
                  ],
                },
              },
            ],
          },
        },
      };
    }
    if (kind == 'uv') {
      if (uvFails) throw StateError('uv down (test)');
      return {
        'data': {
          'data': {
            'records': [
              {
                'index': [
                  {'hour': '2026-10-20T07:00:00+08:00', 'value': 8},
                ],
              },
            ],
          },
        },
      };
    }
    return super.weather(kind);
  }
}

/// Bus 10 in 8 and 20 minutes on the evening of the fixture's Tuesday.
class _EveningApi extends FakeApi {
  _EveningApi([this.from = const (17, 50), this.tapLeaving = false]);

  /// The pass's clock (hour, minute): the buses come 8 and 20 minutes after it.
  final (int, int) from;

  /// The rider taps "I'm leaving" for the trip home (a minute after the pass started) while it
  /// fetches the bus times.
  final bool tapLeaving;

  @override
  Future<Map<String, dynamic>> busArrival(String stopCode) async {
    if (tapLeaving) {
      final start = DateTime(2026, 10, 20, from.$1, from.$2 + 1);
      // The trip of the pass's note: to work in the morning, home in the evening.
      final h = Habits(tripStart: start, tripRoute: from.$1 < 12 ? 'home>work' : 'work>home');
      // Written as the app's isolate would: to the store, not to this isolate's cached copy.
      await SharedPreferencesStorePlatform.instance.setValue('String', 'flutter.habits.v1', jsonEncode(h.toJson()));
    }
    String at(int plus) => DateTime(2026, 10, 20, from.$1, from.$2 + plus).toIso8601String();
    return {
      'data': {
        'Services': [
          {
            'ServiceNo': '10',
            'NextBus': {'EstimatedArrival': at(8), 'Load': 'SEA'},
            'NextBus2': {'EstimatedArrival': at(20), 'Load': 'SEA'},
          },
        ],
      },
    };
  }
}

/// Rain everywhere, bus 10 in 8 and 20 minutes from [now], and the EWL disrupted unless [mrt] is false.
class _NightApi extends FakeApi {
  _NightApi(this.now, {bool mrt = true}) : super(disruptedLine: mrt ? 'EWL' : null);
  final DateTime now;

  @override
  Future<Map<String, dynamic>> busArrival(String stopCode) async => {
        'data': {
          'Services': [
            {
              'ServiceNo': '10',
              'NextBus': {'EstimatedArrival': now.add(const Duration(minutes: 8)).toIso8601String(), 'Load': 'SEA'},
              'NextBus2': {'EstimatedArrival': now.add(const Duration(minutes: 20)).toIso8601String(), 'Load': 'SEA'},
            },
          ],
        },
      };
}

/// [rows] of /v1/lifts (null: an answer that is no list), counting how often it is asked.
class _LiftApi extends FakeApi {
  _LiftApi(this.rows);
  final List<Map<String, String>>? rows;
  int asked = 0;

  @override
  Future<Map<String, dynamic>> lifts() async {
    asked++;
    return {'data': rows};
  }
}

/// Home screen widget data saved during a test (HomeWidget.saveWidgetData).
final widgetSaved = <String, Object?>{};

Future<void> _withFavorites(Favorites fav, {List<String> sent = const []}) async {
  SharedPreferences.setMockInitialValues({
    'favorites.v1': jsonEncode(fav.toJson()),
    if (sent.isNotEmpty) 'alerts.sent': sent,
  });
}

Iterable<String> get titles => shown.map((m) => '${m['title']}');

/// Rain alerts are titled "Rain before you leave." (S.rainNoteTitle).
Iterable<String> get rainTitles => titles.where((t) => t.startsWith('Rain before'));

/// MRT alerts are titled "Disruption on `<lines>`" (S.mrtAlert).
Iterable<String> get mrtTitles => titles.where((t) => t.startsWith('Disruption'));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    shown.clear();
    plain.clear();
    rich.clear();
    offs.clear();
    richOk = true;
    widgetSaved.clear();
    resetWidgetCache();
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_notifChannel, (call) async {
      if (call.method == 'show') {
        final args = (call.arguments as Map).cast<Object?, Object?>();
        shown.add(args);
        plain.add(args);
      }
      if (call.method == 'initialize') return true;
      return null;
    });
    messenger.setMockMethodCallHandler(_richChannel, (call) async {
      final note = ((call.arguments as Map)['note'] as Map).cast<Object?, Object?>();
      rich.add(note);
      offs.add(((call.arguments as Map)['off'] as Map?)?.cast<Object?, Object?>());
      if (richOk) shown.add(note);
      return richOk;
    });
    messenger.setMockMethodCallHandler(_widgetChannel, (call) async {
      if (call.method == 'saveWidgetData') {
        final args = (call.arguments as Map).cast<String, Object?>();
        widgetSaved['${args['id']}'] = args['data'];
      }
      return true;
    });
  });

  // Commute: leave home 08:00 on weekdays (household fixture).
  final rainyBeforeWork = DateTime(2026, 10, 20, 7, 20); // Tuesday, 40 min before leaving
  final lateNight = DateTime(2026, 10, 20, 23, 0);
  final earlyMorning = DateTime(2026, 10, 20, 5, 30);

  group('home screen widget', () {
    test('the background pass saves weather, MRT, trip and clears an old bus', () async {
      await _withFavorites(householdFavorites);
      await runChecks(FakeApi(disruptedLine: 'EWL'), rainyBeforeWork, bundles: FileBundles());
      expect(widgetSaved['dl_card'], 'Morning');
      expect(widgetSaved['dl_trip'], 'To Work · usual 08.00');
      expect(widgetSaved['dl_mrt'], 'EWL disrupted');
      expect(widgetSaved['dl_mrt_bad'], '1');
      expect('${widgetSaved['dl_wx']}', isNotEmpty);
      expect(widgetSaved['dl_updated'], '${rainyBeforeWork.millisecondsSinceEpoch}');
      // 07:20 is before the leave window (07:35): no bus yet, and any old one is cleared.
      expect(widgetSaved['dl_bus'], '');
    });

    test('nothing is saved for the widget before setup', () async {
      await _withFavorites(const Favorites());
      await runChecks(FakeApi(), rainyBeforeWork, bundles: FileBundles());
      expect(widgetSaved, isEmpty);
    });
  });

  group('MRT disruption', () {
    test('sends one alert for a disruption on a starred line', () async {
      await _withFavorites(householdFavorites);
      await runChecks(FakeApi(disruptedLine: 'EWL'), rainyBeforeWork, bundles: FileBundles());
      expect(mrtTitles, isNotEmpty);
    });

    test('does not repeat the same disruption on the next run', () async {
      await _withFavorites(householdFavorites);
      await runChecks(FakeApi(disruptedLine: 'EWL'), rainyBeforeWork, bundles: FileBundles());
      final first = shown.length;
      await runChecks(FakeApi(disruptedLine: 'EWL'), rainyBeforeWork.add(const Duration(minutes: 15)),
          bundles: FileBundles());
      expect(shown.length, first, reason: 'one event = one notification');
    });

    test('stays silent when the MRT toggle is off', () async {
      await _withFavorites(householdFavorites.copyWith(mrtAlerts: false));
      await runChecks(FakeApi(disruptedLine: 'EWL'), rainyBeforeWork, bundles: FileBundles());
      expect(mrtTitles, isEmpty);
    });

    test('ignores lines that are not starred', () async {
      await _withFavorites(householdFavorites.copyWith(lines: {'NSL'}));
      await runChecks(FakeApi(disruptedLine: 'EWL'), rainyBeforeWork, bundles: FileBundles());
      expect(mrtTitles, isEmpty);
    });

    test('still alerts in the early morning (PRD: quiet hours except morning MRT disruptions)', () async {
      await _withFavorites(householdFavorites);
      await runChecks(FakeApi(disruptedLine: 'EWL'), earlyMorning, bundles: FileBundles());
      expect(mrtTitles, isNotEmpty);
    });

    test('from 5 am on, never before, and once for the day', () async {
      await _withFavorites(householdFavorites);
      final api = FakeApi(disruptedLine: 'EWL');
      await runChecks(api, DateTime(2026, 10, 20, 4, 55), bundles: FileBundles());
      expect(mrtTitles, isEmpty);
      await runChecks(api, DateTime(2026, 10, 20, 5), bundles: FileBundles());
      expect(mrtTitles, hasLength(1));
      await runChecks(api, DateTime(2026, 10, 20, 6, 10), bundles: FileBundles());
      expect(mrtTitles, hasLength(1));
    });
  });

  group('Rain', () {
    test('alerts before the usual departure when rain is forecast at home', () async {
      await _withFavorites(householdFavorites);
      await runChecks(FakeApi(), rainyBeforeWork, bundles: FileBundles());
      expect(rainTitles, hasLength(1));
    });

    test('only once per window', () async {
      await _withFavorites(householdFavorites);
      await runChecks(FakeApi(), rainyBeforeWork, bundles: FileBundles());
      await runChecks(FakeApi(), rainyBeforeWork.add(const Duration(minutes: 15)), bundles: FileBundles());
      expect(rainTitles, hasLength(1));
    });

    test('stays silent when the rain toggle is off', () async {
      await _withFavorites(householdFavorites.copyWith(rainAlerts: false));
      await runChecks(FakeApi(), rainyBeforeWork, bundles: FileBundles());
      expect(rainTitles, isEmpty);
    });

  });

  group('alerts with pills (custom layout)', () {
    test('morning: no "Time to go" once the rider has tapped I\'m leaving; the widget keeps its bus', () async {
      final morning = DateTime(2026, 10, 20, 7, 50); // Tuesday, 10 min before the usual 08:00
      await _withFavorites(householdFavorites);
      await runChecks(_EveningApi((7, 50)), morning, bundles: FileBundles());
      expect(rich.where((n) => n['title'] == 'Time to go'), hasLength(1));
      final bus = widgetSaved['dl_bus'];
      expect('$bus', isNotEmpty);

      rich.clear();
      await _withFavorites(householdFavorites);
      await (await SharedPreferences.getInstance()).setString('habits.v1',
          jsonEncode(Habits(tripStart: morning.subtract(const Duration(minutes: 5)), tripRoute: 'home>work').toJson()));
      await runChecks(_EveningApi((7, 50)), morning, bundles: FileBundles());
      expect(rich.where((n) => n['title'] == 'Time to go'), isEmpty);
      expect(widgetSaved['dl_bus'], bus);

      // "I'm leaving" tapped in the app while the pass fetches the bus times: no note either.
      rich.clear();
      await _withFavorites(householdFavorites);
      await runChecks(_EveningApi((7, 50), true), morning, bundles: FileBundles());
      expect(rich.where((n) => n['title'] == 'Time to go'), isEmpty);
      expect(widgetSaved['dl_bus'], bus);
    });

    test('a night shift: leave for work in the evening, for home the next morning', () async {
      final work = householdFavorites.places[PlaceKind.work]!;
      final night = householdFavorites.copyWith(places: {
        ...householdFavorites.places,
        PlaceKind.work: work.copyWith(go: const TimeOfDayHM(20, 0), back: const TimeOfDayHM(8, 0)),
      });
      await _withFavorites(night);
      await runChecks(_EveningApi((19, 50)), DateTime(2026, 10, 20, 19, 50), bundles: FileBundles());
      expect(rich.where((n) => n['id'] == 26), isEmpty);
      expect(rich.where((n) => n['id'] == 9), hasLength(1));
      rich.clear();
      await runChecks(_EveningApi((7, 50)), DateTime(2026, 10, 20, 7, 50), bundles: FileBundles());
      expect(rich.where((n) => n['id'] == 9), isEmpty);
      expect(rich.singleWhere((n) => n['id'] == 26)['title'], startsWith('Leave Work'));
    });

    test('evening: one note to leave for home from today\'s place, none at home or from a school', () async {
      final eve = DateTime(2026, 10, 20, 17, 50); // Tuesday, 10 min before the usual 18:00
      Iterable<Map<Object?, Object?>> notes() => rich.where((n) => n['id'] == 26);
      // A plain office day: from Work (Fullerton Sq), bus 10 to Tampines.
      await _withFavorites(householdFavorites);
      await runChecks(_EveningApi(), eve, bundles: FileBundles());
      expect(notes().single['title'], startsWith('Leave Work'));
      expect(pillsOf(notes().single).first, '10');
      await runChecks(_EveningApi(), eve.add(const Duration(minutes: 15)), bundles: FileBundles());
      expect(notes(), hasLength(1), reason: 'once a day');

      // Already on the way ("I'm leaving" 10 minutes ago), or already home after a short ride: no
      // note. A trip from this morning does not hold the note back.
      rich.clear();
      Future<void> withHabits(Habits h) async {
        await _withFavorites(householdFavorites);
        await (await SharedPreferences.getInstance()).setString('habits.v1', jsonEncode(h.toJson()));
      }

      await withHabits(Habits(tripStart: eve.subtract(const Duration(minutes: 10)), tripRoute: 'work>home'));
      await runChecks(_EveningApi(), eve, bundles: FileBundles());
      expect(notes(), isEmpty);
      await withHabits(Habits(
          trips: [TripLog(route: 'work>home', start: eve.subtract(const Duration(minutes: 15)), minutes: 9)]));
      await runChecks(_EveningApi(), eve, bundles: FileBundles());
      expect(notes(), isEmpty);
      // "I'm leaving" tapped in the app while the pass fetches the bus times: no note.
      await withHabits(const Habits());
      await runChecks(_EveningApi((17, 50), true), eve, bundles: FileBundles());
      expect(notes(), isEmpty);
      // This morning's trip and an errand an hour ago do not hold the note back.
      await withHabits(Habits(trips: [
        TripLog(route: 'home>work', start: eve.subtract(const Duration(hours: 10)), minutes: 40),
        TripLog(route: 'work>NTUC', start: eve.subtract(const Duration(minutes: 60)), minutes: 8),
      ]));
      await runChecks(_EveningApi(), eve, bundles: FileBundles());
      expect(notes(), hasLength(1));

      // A day at a customer's (a searched place with no stops of its own, at Excelsior Gdns).
      rich.clear();
      const customer = Place(kind: PlaceKind.other, name: 'Customer', address: 'x', addrLat: 1.325011, addrLng: 103.95232);
      Favorites on(DayPlanKind k, DateTime day, [Place? p]) =>
          householdFavorites.copyWith(dayPlan: DayPlan(day: day, kind: k, place: p));
      await _withFavorites(on(DayPlanKind.place, DateTime(2026, 10, 20), customer));
      await runChecks(_EveningApi(), eve, bundles: FileBundles());
      expect(notes().single['title'], startsWith('Leave Customer'));

      // Working from home, yesterday's customer plan, the switch off, a school-only day: per the rules.
      rich.clear();
      await _withFavorites(on(DayPlanKind.home, DateTime(2026, 10, 20)));
      await runChecks(_EveningApi(), eve, bundles: FileBundles());
      expect(notes(), isEmpty);
      await _withFavorites(on(DayPlanKind.place, DateTime(2026, 10, 19), customer));
      await runChecks(_EveningApi(), eve, bundles: FileBundles());
      expect(notes().single['title'], startsWith('Leave Work'));
      // Tomorrow's plan changes nothing this evening, and stays on the phone.
      rich.clear();
      await _withFavorites(on(DayPlanKind.home, DateTime(2026, 10, 21)));
      await runChecks(_EveningApi(), eve, bundles: FileBundles());
      expect(notes().single['title'], startsWith('Leave Work'));
      expect((jsonDecode((await SharedPreferences.getInstance()).getString('favorites.v1')!) as Map)['dp'], hasLength(1));
      rich.clear();
      await _withFavorites(on(DayPlanKind.place, DateTime(2026, 10, 19), customer));
      await runChecks(_EveningApi(), eve, bundles: FileBundles());
      final evening = notes().single['title'];
      // A shift that ends at 22:00 is not reminded of the usual evening trip, and a day off has none.
      rich.clear();
      const late = Shift(id: 1, name: 'Late', go: TimeOfDayHM(13, 0), back: TimeOfDayHM(22, 0));
      await _withFavorites(householdFavorites.copyWith(
          shifts: const [late],
          dayPlan: DayPlan(day: DateTime(2026, 10, 20), kind: DayPlanKind.office, shift: 1)));
      await runChecks(_EveningApi(), eve, bundles: FileBundles());
      expect(notes(), isEmpty);
      await _withFavorites(on(DayPlanKind.off, DateTime(2026, 10, 20)));
      await runChecks(_EveningApi(), eve, bundles: FileBundles());
      expect(notes(), isEmpty);
      await _withFavorites(householdFavorites.copyWith(
          shifts: [Shift(id: 1, name: 'Day', go: late.go, back: TimeOfDayHM(eve.hour, eve.minute))],
          dayPlan: DayPlan(day: DateTime(2026, 10, 20), kind: DayPlanKind.office, shift: 1)));
      await runChecks(_EveningApi(), eve, bundles: FileBundles());
      expect(notes().single['title'], evening);
      rich.clear();
      await _withFavorites(on(DayPlanKind.place, DateTime(2026, 10, 19), customer));
      await runChecks(_EveningApi(), eve, bundles: FileBundles());
      // That pass also dropped yesterday's plan from the phone.
      final saved = jsonDecode((await SharedPreferences.getInstance()).getString('favorites.v1')!) as Map;
      expect(saved.containsKey('dp'), isFalse);
      rich.clear();
      await _withFavorites(householdFavorites.copyWith(leaveAlerts: false));
      await runChecks(_EveningApi(), eve, bundles: FileBundles());
      expect(notes(), isEmpty);
      final schoolOnly = householdFavorites.copyWith(places: {
        for (final e in householdFavorites.places.entries)
          if (e.key != PlaceKind.work) e.key: e.value,
      });
      // The school (leaves 13:30) with stops that have bus 10 home in 8 minutes: only the rule
      // keeps the note away. The same place as a work place is the control.
      final school = schoolOnly.places[PlaceKind.school]!;
      Favorites at(PlaceKind kind) => schoolOnly.copyWith(places: {
            PlaceKind.home: schoolOnly.places[PlaceKind.home]!,
            kind: Place(kind: kind, stops: const [fullertonSq], address: school.address, addrLat: 1.2841, addrLng: 103.8514,
                go: school.go, back: school.back),
          });
      await _withFavorites(at(PlaceKind.school));
      await runChecks(_EveningApi((13, 20)), DateTime(2026, 10, 20, 13, 20), bundles: FileBundles());
      expect(notes(), isEmpty, reason: "a school may be a child's: never the rider's start");
      await _withFavorites(at(PlaceKind.work));
      await runChecks(_EveningApi((13, 20)), DateTime(2026, 10, 20, 13, 20), bundles: FileBundles());
      expect(notes().single['title'], startsWith('Leave Work'));

      // A place whose saved stop is on the wrong side of the road: a nearby stop with a direct bus is used.
      rich.clear();
      const wrongSide = BusStop(code: '85039', name: 'Opp Excelsior Gdns', road: 'Bedok Rd', lat: 1.324425, lng: 103.952986);
      await _withFavorites(on(DayPlanKind.place, DateTime(2026, 10, 20),
          const Place(kind: PlaceKind.other, name: 'Customer', address: 'x', addrLat: 1.325011, addrLng: 103.95232, stops: [wrongSide])));
      await runChecks(_EveningApi(), eve, bundles: FileBundles());
      expect(notes().single['title'], startsWith('Leave Customer'));
    });

    test('several stops: the usual leave note for the first only, none to leave for home, the widget follows', () async {
      const customer = Place(kind: PlaceKind.other, name: 'Customer', address: 'x', addrLat: 1.325011, addrLng: 103.95232);
      final work = householdFavorites.places[PlaceKind.work]!;
      Favorites at(int done, List<Place> stops) => householdFavorites.copyWith(
          dayPlan: DayPlan(day: DateTime(2026, 10, 20), kind: DayPlanKind.stops, stops: stops, done: done));
      final morning = DateTime(2026, 10, 20, 7, 50), eve = DateTime(2026, 10, 20, 17, 50);
      await _withFavorites(at(0, [work, customer]));
      await runChecks(_EveningApi((7, 50)), morning, bundles: FileBundles());
      expect(rich.where((n) => n['id'] == 9), hasLength(1));
      expect(widgetSaved['dl_trip'], 'Next: Work');
      rich.clear();
      // Home > Work is the second leg here: the same bus, but not the usual time for it.
      await _withFavorites(at(1, [householdFavorites.places[PlaceKind.home]!, work]));
      await runChecks(_EveningApi((7, 50)), morning, bundles: FileBundles());
      expect(rich.where((n) => n['id'] == 9), isEmpty);
      await _withFavorites(at(2, [work, customer]));
      await runChecks(_EveningApi(), eve, bundles: FileBundles());
      expect(rich.where((n) => n['id'] == 26), isEmpty);
      expect(widgetSaved['dl_trip'], 'Heading home');
    });

    test('a stop with a visit time: one note when it is time to leave, from the stop before it', () async {
      const customer = Place(
          kind: PlaceKind.other, name: 'Customer', address: 'x', addrLat: 1.325011, addrLng: 103.95232, visitAt: TimeOfDayHM(15, 0));
      final work = householdFavorites.places[PlaceKind.work]!;
      Favorites at(int done, {bool alerts = true, TimeOfDayHM? first}) => householdFavorites.copyWith(
          leaveAlerts: alerts,
          dayPlan: DayPlan(
              day: DateTime(2026, 10, 20), kind: DayPlanKind.stops, stops: [work.withVisit(first), customer], done: done));
      final way = await wayMinutesFor(FakeApi(), FileBundles(), at(1), null);
      final v = visitsToday(const S(), at(1), DateTime(2026, 10, 20, 12), way: way).single;
      List<Map> notes() => [for (final n in rich) if (n['id'] == 28) n];
      Future<void> check(Favorites f, DateTime now) async {
        await _withFavorites(f);
        await runChecks(FakeApi(), now, bundles: FileBundles());
      }

      await check(at(1), v.leave.subtract(const Duration(minutes: 20)));
      expect(notes(), isEmpty, reason: 'too early');
      await check(at(1, alerts: false), v.leave.subtract(const Duration(minutes: 5)));
      expect(notes(), isEmpty, reason: 'leave reminders are off');
      // On the way already.
      await _withFavorites(at(1));
      await HabitsStore().save(Habits(tripStart: v.leave.subtract(const Duration(minutes: 10)), tripRoute: 'work>Customer'));
      await runChecks(FakeApi(), v.leave.subtract(const Duration(minutes: 5)), bundles: FileBundles());
      expect(notes(), isEmpty, reason: 'the rider has left');
      await _withFavorites(at(1));
      await runChecks(FakeApi(), v.leave.subtract(const Duration(minutes: 5)), bundles: FileBundles());
      await runChecks(FakeApi(), v.leave.add(const Duration(minutes: 5)), bundles: FileBundles());
      expect(notes().single['title'], 'Customer at 15.00');
      expect(notes().single['body'], contains('min from Work'));

      // A first stop with a time: its own note, not the one for the usual time to leave.
      rich.clear();
      await _withFavorites(at(0, first: const TimeOfDayHM(9, 0)));
      await runChecks(_EveningApi((7, 50)), DateTime(2026, 10, 20, 7, 50), bundles: FileBundles());
      expect(rich.where((n) => n['id'] == 9), isEmpty);
      final f = visitsToday(const S(), at(0, first: const TimeOfDayHM(9, 0)), DateTime(2026, 10, 20, 7), way: way).first;
      await runChecks(FakeApi(), f.leave.subtract(const Duration(minutes: 5)), bundles: FileBundles());
      expect(notes().single['title'], 'Work at 09.00');
    });

    test('a planned place with a time: one note by the best way, and none at the usual time to leave', () async {
      const bea = Place(
          kind: PlaceKind.other, name: 'BEA Building', address: 'x', addrLat: 1.2779, addrLng: 103.8482, visitAt: TimeOfDayHM(14, 0));
      final fav = householdFavorites.copyWith(
          dayPlan: DayPlan(day: DateTime(2026, 10, 20), kind: DayPlanKind.place, place: bea));
      List<Map> notes() => [for (final n in rich) if (n['id'] == 28) n];
      await _withFavorites(fav);
      await runChecks(_EveningApi((7, 50)), DateTime(2026, 10, 20, 7, 50), bundles: FileBundles());
      expect(rich.where((n) => n['id'] == 9 || n['id'] == 28), isEmpty);
      // Passes every 15 minutes: one note, early enough for the way worked out from the bus and MRT data.
      DateTime? told;
      for (var t = DateTime(2026, 10, 20, 11, 30); t.isBefore(DateTime(2026, 10, 20, 14, 30)); t = t.add(const Duration(minutes: 15))) {
        await runChecks(FakeApi(), t, bundles: FileBundles());
        if (notes().isNotEmpty) told ??= t;
      }
      expect(notes(), hasLength(1));
      expect(notes().single['title'], 'BEA Building at 14.00');
      final way = await wayMinutesFor(FakeApi(), FileBundles(), fav, null);
      final v = visitsToday(const S(), fav, DateTime(2026, 10, 20, 12), way: way).single;
      expect(v.minutes, inInclusiveRange(20, 90));
      expect(v.leave.difference(told!).inMinutes, inInclusiveRange(0, 15));
    });

    test('lunch: once at the time set on a work day, only when switched on, never on a day off', () async {
      final lunchOn = householdFavorites.copyWith(lunchAlerts: true);
      final noon = DateTime(2026, 10, 20, 12, 5);
      await _withFavorites(householdFavorites);
      await runChecks(FakeApi(), noon, bundles: FileBundles());
      expect(rich.where((n) => n['id'] == 23), isEmpty, reason: 'off until switched on');

      await _withFavorites(lunchOn);
      await runChecks(FakeApi(), DateTime(2026, 10, 20, 11, 50), bundles: FileBundles());
      expect(rich.where((n) => n['id'] == 23), isEmpty, reason: 'before the time set');
      await runChecks(FakeApi(), noon, bundles: FileBundles());
      await runChecks(FakeApi(), noon.add(const Duration(minutes: 15)), bundles: FileBundles());
      final note = rich.where((n) => n['id'] == 23).single;
      expect(note['title'], 'Lunch time');
      // A hawker centre near the office (Raffles Place), from the hawkers bundle.
      expect(note['body'], startsWith('Near Work: '));
      expect(pillsOf(note).first, contains(' m'));
      expect(note['link'], 'dailylah://nearby/eat');

      // Saturday: no work, no lunch suggestion.
      rich.clear();
      await runChecks(FakeApi(), DateTime(2026, 10, 24, 12, 5), bundles: FileBundles());
      expect(rich.where((n) => n['id'] == 23), isEmpty);
    });

    test('the rain alert goes out as a rich note with the umbrella pill, not as plain text', () async {
      await _withFavorites(householdFavorites);
      await runChecks(FakeApi(), rainyBeforeWork, bundles: FileBundles());
      final note = rich.singleWhere((n) => n['id'] == 2);
      expect(note['title'], 'Rain before you leave.');
      expect(note['body'], 'Rain near home (Tampines): Thundery Showers. Bring an umbrella.');
      expect(pillsOf(note), ['☂ Rain near Home', 'Forecast 7 to 9 AM']);
      expect(note['link'], 'dailylah://today');
      expect(plain.where((n) => n['id'] == 2), isEmpty);
    });

    test('when the layout cannot be posted the plain rain alert shows, once', () async {
      richOk = false;
      await _withFavorites(householdFavorites);
      await runChecks(FakeApi(), rainyBeforeWork, bundles: FileBundles());
      await runChecks(FakeApi(), rainyBeforeWork.add(const Duration(minutes: 15)), bundles: FileBundles());
      final rain = plain.where((n) => n['id'] == 2).toList();
      expect(rain, hasLength(1));
      expect(rain.single['title'], 'Rain before you leave.');
      expect(rain.single['body'], 'Rain near home (Tampines): Thundery Showers. Bring an umbrella.');
    });

    test('rich notes still fire once per event', () async {
      await _withFavorites(householdFavorites);
      await runChecks(FakeApi(disruptedLine: 'EWL'), rainyBeforeWork, bundles: FileBundles());
      await runChecks(FakeApi(disruptedLine: 'EWL'), rainyBeforeWork.add(const Duration(minutes: 15)),
          bundles: FileBundles());
      expect(rich.where((n) => n['id'] == 2), hasLength(1));
      expect(rich.where((n) => n['id'] == 1), hasLength(1));
    });

    test('MRT: a disruption on the way to work shows the line, Disrupted and a direct bus', () async {
      await _withFavorites(householdFavorites);
      await runChecks(FakeApi(disruptedLine: 'EWL'), rainyBeforeWork, bundles: FileBundles());
      final note = rich.singleWhere((n) => n['id'] == 1);
      expect(note['title'], 'Disruption on EWL');
      final pills = (note['pills'] as List).cast<Map>();
      expect(pills.take(2).map((p) => p['text']), ['EWL', 'Disrupted']);
      expect(pills.first['lineColor'], 0x009645);
      expect(pills, hasLength(3), reason: 'the household has a direct bus from home to work');
      expect(pills.last['tone'], 'board');
    });

    test('MRT: with two lines disrupted, the pill shows the line of the trip the bus goes around', () async {
      // NSL and EWL are watched; the trip home > work rides EWL. LTA lists NSL first.
      await _withFavorites(householdFavorites.copyWith(lines: {'NSL', 'EWL'}));
      await runChecks(TwoLinesApi(), rainyBeforeWork, bundles: FileBundles());
      final note = rich.singleWhere((n) => n['id'] == 1);
      expect(pillsOf(note).take(2), ['EWL', 'Disrupted']);
      expect(pillsOf(note), hasLength(3));
    });

    test('MRT: a disruption on a line that is not on the trip has no bus pill', () async {
      await _withFavorites(householdFavorites.copyWith(lines: {}));
      await runChecks(FakeApi(disruptedLine: 'NEL'), rainyBeforeWork, bundles: FileBundles());
      expect(pillsOf(rich.singleWhere((n) => n['id'] == 1)), ['NEL', 'Disrupted']);
    });

    test('heat: the note has the UV pill when there is a reading', () async {
      await _withFavorites(householdFavorites);
      await runChecks(HotApi(), rainyBeforeWork, bundles: FileBundles());
      final note = rich.singleWhere((n) => n['id'] == 5);
      expect(note['title'], 'Heat stress high.');
      expect(pillsOf(note), ['Heat stress High', 'UV 8']);
    });

    test('heat: no UV pill when the UV reading fails, and the alert still shows', () async {
      await _withFavorites(householdFavorites);
      await runChecks(HotApi(uvFails: true), rainyBeforeWork, bundles: FileBundles());
      expect(pillsOf(rich.singleWhere((n) => n['id'] == 5)), ['Heat stress High']);
    });
  });

  group('Quiet hours 22:00-06:00', () {
    // The household's office at other hours; 20 Oct 2026 is a Tuesday.
    Favorites shift(TimeOfDayHM go, TimeOfDayHM back) => householdFavorites.copyWith(homesAlerts: false, places: {
          ...householdFavorites.places,
          PlaceKind.work: householdFavorites.places[PlaceKind.work]!.copyWith(go: go, back: back),
        });
    Future<void> pass(int day, int h, int m, {bool mrt = true}) =>
        runChecks(_NightApi(DateTime(2026, 10, day, h, m), mrt: mrt), DateTime(2026, 10, day, h, m), bundles: FileBundles());
    // Notes sent since the last call, by ID: 1 MRT, 2 rain, 9 leave for work, 13 a saved place, 26 leave for home.
    List<int> sent() {
      final ids = [for (final n in shown) n['id']! as int]..sort();
      shown.clear();
      return ids;
    }

    test('a day worker gets nothing at 23:00, and at 05:30 only an MRT disruption', () async {
      await _withFavorites(householdFavorites);
      await runChecks(FakeApi(disruptedLine: 'EWL'), lateNight, bundles: FileBundles());
      expect(shown, isEmpty);
      await runChecks(FakeApi(disruptedLine: 'EWL'), earlyMorning, bundles: FileBundles());
      expect(shown.map((n) => n['id']), [1]);
    });

    test('a shift from 23:00 to 05:30: alerts around both trips only', () async {
      await _withFavorites(shift(const TimeOfDayHM(23, 0), const TimeOfDayHM(5, 30)));
      await pass(20, 22, 5);
      expect(sent(), [1, 2]);
      await pass(20, 22, 50);
      expect(sent(), [9]);
      await pass(21, 2, 0);
      expect(sent(), isEmpty);
      await pass(21, 4, 35);
      expect(sent(), [1, 2]);
      await pass(21, 5, 20);
      expect(sent(), [26]);
      // The switches still hold, and Friday night has no shift after it.
      await _withFavorites(shift(const TimeOfDayHM(23, 0), const TimeOfDayHM(5, 30))
          .copyWith(mrtAlerts: false, rainAlerts: false, leaveAlerts: false));
      await pass(20, 22, 50);
      await _withFavorites(shift(const TimeOfDayHM(23, 0), const TimeOfDayHM(5, 30)));
      await pass(24, 22, 50); // Saturday
      expect(sent(), isEmpty);
    });

    test('a trip at 00:10: each alert once, before or after midnight', () async {
      final fav = shift(const TimeOfDayHM(0, 10), const TimeOfDayHM(8, 0));
      await _withFavorites(fav);
      await pass(20, 23, 50);
      expect(sent(), [1, 2, 9]);
      // The widget keeps to the day it is.
      expect(widgetSaved['dl_bus'], '');
      await pass(21, 0, 5);
      expect(sent(), isEmpty);
      // The next night is another trip.
      await pass(21, 23, 50);
      expect(sent(), [1, 2, 9]);
      // A disruption told in the evening is not told again on either side of midnight.
      await _withFavorites(fav);
      await pass(20, 21, 30);
      expect(sent(), [1]);
      await pass(20, 23, 15);
      await pass(21, 0, 5);
      expect(sent(), isNot(contains(1)));
    });

    test('a late shift home at 00:10: told once that night, and again on the way to work the next day', () async {
      await _withFavorites(shift(const TimeOfDayHM(16, 0), const TimeOfDayHM(0, 10)));
      await pass(20, 23, 50);
      expect(sent(), [1, 2, 26]);
      await pass(21, 0, 5);
      expect(sent(), isEmpty);
      await pass(21, 15, 50);
      expect(sent(), [1, 2, 9]);
    });

    test('after a night shift: nothing while asleep, MRT told once awake, own trips and saved places still come', () async {
      final fav = shift(const TimeOfDayHM(20, 0), const TimeOfDayHM(8, 0));
      final work = fav.places[PlaceKind.work]!;
      await _withFavorites(fav);
      await pass(21, 7, 50);
      expect(sent(), contains(26));
      SharedPreferences.setMockInitialValues({});
      await _withFavorites(fav);
      for (final h in [9, 11, 16]) {
        await pass(21, h, 30);
        expect(sent(), isEmpty, reason: '$h:30');
      }
      await pass(21, 17, 5);
      expect(sent(), [1]);
      await pass(21, 19, 50);
      expect(sent(), contains(9));
      // Heat and lightning wait too; with the switch off, or after a day at home, they do not.
      DateTime noon(int day) => DateTime(2026, 10, day, 11, 30);
      await _withFavorites(fav);
      resetWidgetCache();
      widgetSaved.clear();
      await runChecks(HotApi(), noon(21), bundles: FileBundles());
      expect(sent(), isEmpty);
      // Quiet, not hidden: the widget still says so.
      expect(widgetSaved['dl_alert'], contains('eat stress'));
      await _withFavorites(fav.copyWith(restQuiet: false));
      await runChecks(HotApi(), noon(21), bundles: FileBundles());
      expect(sent(), contains(5));
      await _withFavorites(fav.copyWith(dayPlan: DayPlan(day: DateTime(2026, 10, 20), kind: DayPlanKind.home)));
      await pass(21, 11, 30);
      expect(sent(), [1]);
      await _withFavorites(fav.copyWith(extraPlaces: [
        Place(
            kind: PlaceKind.other,
            name: 'Gym',
            stops: work.stops,
            addrLat: work.addrLat,
            addrLng: work.addrLng,
            go: const TimeOfDayHM(12, 0)),
      ]));
      await pass(21, 11, 50);
      expect(sent(), [13]);
    });

    group('a lift out on the way', () {
      final fav = householdFavorites.copyWith(needsLifts: true, homesAlerts: false);
      Future<_LiftApi> at(int day, int h, int m, {List<Map<String, String>>? out}) async {
        final api = _LiftApi(out ?? sampleLiftsOut);
        await runChecks(api, DateTime(2026, 10, day, h, m), bundles: FileBundles());
        return api;
      }

      Iterable<Map<Object?, Object?>> lifts() => shown.where((n) => n['id'] == liftNoteId);

      test('told once in the hour before leaving, and once before the trip home', () async {
        await _withFavorites(fav);
        await at(20, 6, 50);
        expect(lifts(), isEmpty, reason: 'more than an hour before 08:00');
        await at(20, 7, 10);
        expect(lifts().single['title'], 'Lift out at Raffles Place');
        expect(lifts().single['body'], startsWith('Exit B Street level - Concourse. Another way: '));
        await at(20, 7, 40);
        expect(lifts(), hasLength(1));
        await at(20, 17, 30);
        expect(lifts(), hasLength(2));
      });

      test('nothing for others, after leaving, by car, on a day off, or with no lift out on the way', () async {
        final work = fav.places[PlaceKind.work]!;
        for (final (why, f, day, h, m, out) in [
          ('switch off', fav.copyWith(needsLifts: false), 20, 7, 10, null),
          ('left', fav, 20, 8, 10, null),
          ('by car', fav.copyWith(places: {...fav.places, PlaceKind.work: work.copyWith(modes: const [TravelMode.car])}), 20, 7, 10, null),
          ('Saturday', fav, 24, 7, 10, null),
          ('another station', fav, 20, 7, 10, [sampleLiftsOut.last]),
        ]) {
          await _withFavorites(f);
          final api = await at(day, h, m, out: out);
          expect(lifts(), isEmpty, reason: why);
          expect(api.asked, why == 'another station' ? 1 : 0, reason: '$why: asked for only when it can matter');
        }
      });

      test('nothing once he has tapped I am leaving for that trip; a trip elsewhere does not count', () async {
        await _withFavorites(fav);
        await HabitsStore().save(Habits(tripStart: DateTime(2026, 10, 20, 7, 5), tripRoute: 'home>work'));
        await at(20, 7, 10);
        expect(lifts(), isEmpty);
        await HabitsStore().save(Habits(tripStart: DateTime(2026, 10, 20, 7, 5), tripRoute: 'home>school'));
        await at(20, 7, 20);
        expect(lifts(), hasLength(1));
      });

      test('a list that cannot be read, or no answer, says nothing and is asked again', () async {
        await _withFavorites(fav);
        await runChecks(_LiftApi(null), DateTime(2026, 10, 20, 7, 10), bundles: FileBundles());
        expect(lifts(), isEmpty);
        await at(20, 7, 20);
        expect(lifts(), hasLength(1));
      });

      test('a saved place with a usual time, such as a clinic, also on a day without work', () async {
        final work = fav.places[PlaceKind.work]!;
        await _withFavorites(fav.copyWith(extraPlaces: [
          Place(
              kind: PlaceKind.other,
              name: 'Clinic',
              addrLat: work.addrLat,
              addrLng: work.addrLng,
              go: const TimeOfDayHM(11, 0)),
        ]));
        await at(24, 9, 30);
        expect(lifts(), isEmpty);
        await at(24, 10, 20);
        await at(24, 10, 50);
        expect(lifts(), hasLength(1));
      });
    });

    test('an early start: rain before 06:00; a saved place at the time set', () async {
      await _withFavorites(shift(const TimeOfDayHM(6, 15), const TimeOfDayHM(15, 0)));
      await pass(20, 5, 20, mrt: false);
      expect(sent(), [2]);
      final work = householdFavorites.places[PlaceKind.work]!;
      await _withFavorites(householdFavorites.copyWith(extraPlaces: [
        Place(
            kind: PlaceKind.other,
            name: 'Gym',
            stops: work.stops,
            addrLat: work.addrLat,
            addrLng: work.addrLng,
            go: const TimeOfDayHM(22, 30)),
      ]));
      await pass(20, 22, 20, mrt: false);
      expect(sent(), [13]);
      await pass(20, 22, 32, mrt: false);
      expect(sent(), isEmpty);
    });
  });

  group('Set-up guard', () {
    test('a phone that was never set up gets no notifications', () async {
      await _withFavorites(const Favorites());
      await runChecks(FakeApi(disruptedLine: 'EWL'), rainyBeforeWork, bundles: FileBundles());
      expect(shown, isEmpty);
    });

    test('a failing API does not stop the run', () async {
      await _withFavorites(householdFavorites);
      await expectLater(runChecks(OfflineApi(), rainyBeforeWork, bundles: FileBundles()), completes);
    });
  });

  group('PRD notification requirements', () {
    test('an alert has a "Don\'t show this again" button for its kind', () async {
      await _withFavorites(householdFavorites);
      await runChecks(FakeApi(disruptedLine: 'EWL'), rainyBeforeWork, bundles: FileBundles());
      expect(offs.map((o) => o?['key']), containsAll(['alerts.off.mrt', 'alerts.off.rain']));
      for (final o in offs) {
        expect(o!['label'], "Don't show this again");
        expect(o['done'], contains('More > Alerts'));
      }
    });

    test('an alert ended on its notification stays away, and the others still come', () async {
      SharedPreferences.setMockInitialValues({
        'favorites.v1': jsonEncode(householdFavorites.toJson()),
        'alerts.off.rain': true, // as Android writes it
      });
      await runChecks(FakeApi(disruptedLine: 'EWL'), rainyBeforeWork, bundles: FileBundles());
      expect(rainTitles, isEmpty);
      expect(mrtTitles, isNotEmpty);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('alerts.off.rain'), isTrue, reason: 'the app has not taken it over yet');
    });

    test('an example has the button, but it switches nothing off', () async {
      SharedPreferences.setMockInitialValues({'alerts.off.rain': true});
      await showNote(rainNote(const S(), placeKind: 'work', f: const AreaForecast(area: 'A', forecast: 'Showers')).asSample('Example'),
          example: true);
      expect(offs.single!['key'], isNull);
      expect(offs.single!['done'], startsWith('Only an example'));
    });

    test('what the rider started (parking, the ride) has no such button', () async {
      SharedPreferences.setMockInitialValues({});
      await showNote(parkNote(const S(), 'Blk 1'));
      await showNote(rideNextNote(const S(), 'Bugis'));
      expect(offs, [null, null]);
    });

    test('at most 3 alerts a day, MRT not counted; the next day starts again', () async {
      Future<void> pass(int shownToday, {int limit = 3, String day = '2026-10-20'}) async {
        shown.clear();
        SharedPreferences.setMockInitialValues({
          'favorites.v1': jsonEncode(householdFavorites.copyWith(alertLimit: limit).toJson()),
          'alerts.count': '$day $shownToday',
        });
        await runChecks(FakeApi(disruptedLine: 'EWL'), rainyBeforeWork, bundles: FileBundles());
      }

      Future<List<String>> sent() async => (await SharedPreferences.getInstance()).getStringList('alerts.sent') ?? [];

      await pass(2);
      expect(rainTitles, hasLength(1));
      expect((await SharedPreferences.getInstance()).getString('alerts.count'), '2026-10-20 3');
      await pass(3);
      expect(rainTitles, isEmpty);
      expect(mrtTitles, hasLength(1), reason: 'a disruption always comes');
      expect((await sent()).where((id) => id.contains(':rain:')), isEmpty, reason: 'held back is not sent');
      await pass(3, limit: 5);
      expect(rainTitles, hasLength(1));
      await pass(40, limit: 0);
      expect(rainTitles, hasLength(1));
      await pass(3, day: '2026-10-19');
      expect(rainTitles, hasLength(1));
    });

    test('leave reminders come at the limit too', () async {
      SharedPreferences.setMockInitialValues({
        'favorites.v1': jsonEncode(householdFavorites.toJson()),
        'alerts.count': '2026-10-20 3',
      });
      await runChecks(_EveningApi(), DateTime(2026, 10, 20, 17, 50), bundles: FileBundles());
      expect(shown.map((n) => n['id']), contains(26));
    });

    test('default settings match the PRD table', () {
      const f = Favorites();
      expect(f.mrtAlerts, isTrue);
      expect(f.rainAlerts, isTrue);
      expect(f.hawkerAlerts, isTrue);
      expect(f.dengueAlerts, isTrue);
      expect(f.heatAlerts, isTrue, reason: 'one switch with lightning and haze, which are about safety');
      expect(f.alertLimit, 3);
    });

    test('religion-neutral defaults: prayer times and halal are off', () {
      const f = Favorites();
      expect(f.showPrayer, isFalse);
      expect(f.showHalal, isFalse);
    });
  });

  group('public holidays', () {
    // Monday 9 Nov 2026 is Deepavali (Observed) in web/data/holidays.json; work leaves at 08:00.
    final deepavaliMorning = DateTime(2026, 11, 9, 7, 45);

    test('one holiday notification replaces "Time to go", once a day', () async {
      await _withFavorites(householdFavorites);
      await runChecks(FakeApi(), deepavaliMorning, bundles: FileBundles());
      final holiday = shown.where((m) => m['id'] == 20).toList();
      expect(holiday, hasLength(1));
      expect('${holiday.single['title']}', contains('Deepavali (Observed)'));
      expect('${holiday.single['body']}', isNotEmpty);
      expect(titles, isNot(contains('Time to go')));
      expect(widgetSaved['dl_trip'], '');

      shown.clear();
      await runChecks(FakeApi(), deepavaliMorning.add(const Duration(minutes: 10)), bundles: FileBundles());
      expect(shown.where((m) => m['id'] == 20), isEmpty);
    });

    test('working from home on a holiday is still a holiday; a planned office day is not', () async {
      Favorites on(DayPlanKind k) =>
          householdFavorites.copyWith(dayPlan: DayPlan(day: DateTime(2026, 11, 9), kind: k));
      await _withFavorites(on(DayPlanKind.home));
      await runChecks(FakeApi(), deepavaliMorning, bundles: FileBundles());
      expect(shown.where((m) => m['id'] == 20), hasLength(1));

      shown.clear();
      await _withFavorites(on(DayPlanKind.office));
      await runChecks(FakeApi(), deepavaliMorning, bundles: FileBundles());
      expect(shown.where((m) => m['id'] == 20), isEmpty);
    });

    test('no holiday notification on a normal workday or with leave alerts off', () async {
      await _withFavorites(householdFavorites);
      await runChecks(FakeApi(), DateTime(2026, 11, 10, 7, 45), bundles: FileBundles());
      expect(shown.where((m) => m['id'] == 20), isEmpty);
      expect(widgetSaved['dl_trip'], 'To Work · usual 08.00');

      shown.clear();
      await _withFavorites(householdFavorites.copyWith(leaveAlerts: false));
      await runChecks(FakeApi(), deepavaliMorning, bundles: FileBundles());
      expect(shown.where((m) => m['id'] == 20), isEmpty);
    });
  });
}
