// The special day card: holidays from holidays.json on their own, special_days.json on top of them, and what a night
// with later buses says about the last ones.
import 'dart:convert';
import 'dart:io';

import 'package:dailylah/data.dart';
import 'package:dailylah/l10n.dart';
import 'package:dailylah/last_ride.dart';
import 'package:dailylah/logic.dart';
import 'package:dailylah/models.dart';
import 'package:dailylah/providers.dart';
import 'package:dailylah/special_day.dart';
import 'package:dailylah/ui/last_ride.dart';
import 'package:dailylah/ui/special_day.dart';
import 'package:dailylah/ui/trip.dart';
import 'package:dailylah/ui/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart' show GeolocatorPlatform;

import 'support/harness.dart';

const _s = S();
const _phone = Condition('phone', size: Size(390, 1500));

Object? _file(String name) => jsonDecode(File('../web/data/$name.json').readAsStringSync());

/// A file that is published while the app is open.
class _Changing extends NightBundles {
  Object? now;
  int refreshed = 0;

  @override
  void refresh() => refreshed++;

  @override
  Future<Object?> load(String name) async => name == 'special_days' ? now : await super.load(name);
}

void main() {
  final holidays = Holiday.fromBundle(_file('holidays'));
  final nye = SpecialDay.fromJson(newYearsEve)!;
  SpecialDay entry(Map<String, Object?> change) => SpecialDay.fromJson({...newYearsEve, ...change})!;
  SpecialCard? card(DateTime now, [List<SpecialDay> days = const []]) => specialCards(holidays, days, now).firstOrNull;
  List<String> titles(SpecialCard c) => [for (final l in specialCardLines(_s, c)) l.title];

  group('public holidays on their own', () {
    test('Chinese New Year 2027 is one card from the day before to the end of the observed day', () {
      expect(holidayRuns(holidays).where((r) => r.first.name == 'Chinese New Year').single, hasLength(3));
      expect(card(DateTime(2027, 2, 4, 23)), isNull);
      expect(card(DateTime(2027, 2, 5, 3)), isNull);
      final ids = <String>{};
      for (final (now, title, about) in [
        (DateTime(2027, 2, 5, 19), 'Tomorrow: Chinese New Year', 'Public holiday from Sat 6 to Mon 8 Feb'),
        (DateTime(2027, 2, 6, 0, 20), 'Chinese New Year', 'Public holiday until Mon 8 Feb'),
        (DateTime(2027, 2, 7, 9), 'Chinese New Year', 'Public holiday until Mon 8 Feb'),
        (DateTime(2027, 2, 8, 23, 59), 'Chinese New Year', 'Public holiday today'),
      ]) {
        final all = specialCards(holidays, const [], now);
        expect(all, hasLength(1));
        ids.add(all.single.id);
        expect((specialTitle(_s, all.single), specialWhen(_s, all.single)), (title, about));
      }
      expect(ids, {'holiday-2027-02-06'});
      expect(card(DateTime(2027, 2, 9, 0, 30)), isNull);
    });

    test('every 2027 holiday has a card the day before and on the day', () {
      for (final h in holidays.where((h) => h.date.year == 2027)) {
        expect(card(h.date.subtract(const Duration(hours: 12))), isNotNull, reason: h.name);
        expect(card(h.date.add(const Duration(hours: 12)))!.daysAway, 0, reason: h.name);
      }
    });

    test('a long weekend is said only when it is 3 days or more, and not on its last day', () {
      String? weekend(DateTime now) => titles(card(now)!).where((t) => t.startsWith('Long')).firstOrNull;
      expect(weekend(DateTime(2027, 3, 25, 9)), _s.longWeekend(3)); // Good Friday
      expect(weekend(DateTime(2027, 5, 16, 9)), _s.longWeekend(3)); // Hari Raya Haji, a Monday
      expect(weekend(DateTime(2027, 5, 17, 9)), isNull);
      expect(weekend(DateTime(2027, 3, 9, 9)), isNull); // a Wednesday
      expect(weekend(DateTime(2027, 4, 30, 9)), isNull); // Labour Day, a Saturday
    });

    test('Sunday times are what the bus timetable uses on a holiday', () {
      const times = BusTimes({'10|1': [['A', 330, 1432, 340, 1452, 360, 1400]]});
      final wed = DateTime(2027, 3, 10, 12);
      expect(times.ends('10|1', 'A', wed, DaysOff(holidays: holidays))!.last, DateTime(2027, 3, 10, 23, 20));
      expect(times.ends('10|1', 'A', wed, const DaysOff())!.last, DateTime(2027, 3, 10, 23, 52));
      expect(titles(card(wed)!), [_s.busesOnSundayTimes]);
      // On the Sunday of a run the row is about the days left.
      expect(specialCardLines(_s, card(DateTime(2027, 2, 7, 9))!).last.sub, contains('Sun 7 to Mon 8 Feb'));
    });

    test('two holidays in a row are named together', () {
      final c = specialCards([Holiday(DateTime(2027, 5, 2), 'A Day (Observed)'), Holiday(DateTime(2027, 5, 1), 'A Day'), Holiday(DateTime(2027, 5, 3), 'B Day')],
          const [], DateTime(2027, 5, 1, 9)).single;
      expect(c.name, 'A Day and B Day');
    });

    test('an event near home fills the last row, for the day of the holiday', () {
      final e = PublicEvent(name: 'Concert', url: 'https://x', start: DateTime(2027, 3, 10, 20), end: DateTime(2027, 3, 10, 22), lat: 1.35, lng: 103.94, place: 'Hub');
      final c = card(DateTime(2027, 3, 9, 9))!;
      expect(specialEventsDay(c), DateTime(2027, 3, 10));
      final last = specialCardLines(_s, c, nearby: (e, 850)).last;
      expect((last.title, last.sub), ('Concert', 'Hub · 850 m'));
    });
  });

  group('what people wrote', () {
    test("joins the holiday it is the eve of: one card, named after the day it is", () {
      for (final (now, title) in [
        (DateTime(2026, 12, 30, 9), "Tomorrow: New Year's Eve"),
        (DateTime(2026, 12, 31, 18), "New Year's Eve"),
        (DateTime(2027, 1, 1, 0, 20), "New Year's Eve"),
        (DateTime(2027, 1, 1, 9), 'New Year’s Day'),
      ]) {
        final all = specialCards(holidays, [nye], now);
        expect(all, hasLength(1));
        expect((all.single.id, specialTitle(_s, all.single)), ('holiday-2027-01-01', title));
      }
      expect(card(DateTime(2026, 12, 30, 3), [nye]), isNull);
      expect(specialWhen(_s, card(DateTime(2027, 1, 1, 0, 20), [nye])!), 'New Year’s Day: public holiday today');
      expect(titles(card(DateTime(2026, 12, 31, 18), [nye])!),
          ['Fireworks from 10:30 PM', 'Roads closed 6 PM to 2 AM', 'Trains and some buses run later']);
      // Over at 4 am: the holiday goes on without it.
      final day = card(DateTime(2027, 1, 1, 9), [nye])!;
      expect(day.extras, isEmpty);
      expect(titles(day), [_s.longWeekend(3), _s.busesOnSundayTimes]);
    });

    test('a day that is no holiday has its own card, until 4 am after its last night', () {
      final f1 = entry({'id': 'f1', 'name': 'Race', 'day': '2027-10-08', 'until': '2027-10-10', 'show': '2027-10-07'});
      expect(card(DateTime(2027, 10, 6, 9), [f1]), isNull);
      final c = card(DateTime(2027, 10, 7, 9), [f1])!;
      expect((c.id, specialTitle(_s, c), specialWhen(_s, c)), ('f1', 'Tomorrow: Race', 'Fri 8 to Sun 10 Oct'));
      expect(card(DateTime(2027, 10, 11, 3, 59), [f1])!.daysAway, 0);
      expect(card(DateTime(2027, 10, 11, 4), [f1]), isNull);
    });

    test('of two at once the nearest comes first', () {
      final a = entry({'id': 'later', 'day': '2027-07-05', 'show': '2027-07-01'});
      final b = entry({'id': 'sooner', 'day': '2027-07-03', 'show': '2027-07-01'});
      expect([for (final c in specialCards(holidays, [a, b], DateTime(2027, 7, 1, 9))) c.id], ['sooner', 'later']);
      expect(specialTitle(_s, specialCards(holidays, [a, b], DateTime(2027, 7, 1, 9)).first), "In 2 days: New Year's Eve");
    });

    test('the file of the site: unchecked entries stay hidden', () {
      final raw = [for (final e in _file('special_days')! as List) (e as Map).cast<String, Object?>()];
      final days = SpecialDay.fromBundle(raw);
      expect([for (final d in days) d.id], [for (final e in raw) if (e['checked'] != null) e['id']]);
      expect([for (final d in days) d.id], isNot(anyOf(contains('cny-eve-2027'), contains('ndp-2027'))));
      // National Day keeps the card of the holiday, without the parade nobody could check yet.
      final eve = DateTime(2027, 8, 8, 9);
      expect(card(DateTime(2027, 8, 9, 9), days)!.name, 'National Day');
      expect(card(eve, days)!.extras, isEmpty);
      expect(titles(card(eve, days)!), isNot(contains('National Day Parade 2027')));
      // Once someone has checked it, it is on that card.
      final ndp = raw.singleWhere((e) => e['id'] == 'ndp-2027');
      final checked = SpecialDay.fromBundle([{...ndp, 'checked': '2027-07-26'}]);
      expect(card(DateTime(2027, 8, 9, 9), checked)!.name, 'National Day');
      expect(titles(card(eve, checked)!).first, 'National Day Parade 2027');
      expect(titles(card(DateTime(2027, 10, 9, 9), days)!), ['Race on Sun 10 Oct']);
    });

    test('a bad entry is skipped, a bad row is left out, the rest stays', () {
      for (final bad in <Object?>[
        null, 1, 'x', const <String, Object?>{},
        for (final change in const <Map<String, Object?>>[
          {'id': 3}, {'name': ''}, {'name': 'a name that goes on and on and on for ever'}, {'day': '2026-02-30'}, {'day': '31 Dec'},
          {'checked': null}, {'checked': true}, {'show': '2027-01-02'}, {'show': '2026-01-01'}, {'until': '2026-12-30'}, {'until': '2027-02-01'},
        ])
          {...newYearsEve, ...change},
      ]) {
        expect(SpecialDay.fromBundle([bad, newYearsEve]), hasLength(1), reason: '$bad');
      }
      for (final raw in [null, 'x', 5, const {'a': 1}]) {
        expect(SpecialDay.fromBundle(raw), isEmpty);
      }
      final d = entry({
        'future': {'x': 1},
        'events': [1, {'p': 'no name'}, {'n': 'Show', 't': '29:00', 'p': 7}],
        'roads': 'none',
        'stations': [for (var i = 0; i < 9; i++) {'n': 'S$i'}],
        'rides': [{'n': 'Late', 'lines': ['NSL', 'XX', 4]}],
        'later': 5,
      });
      expect((d.events.single.name, d.events.single.minutes, d.events.single.place), ('Show', null, ''));
      expect((d.roads.length, d.stations.length, d.rides.single.lines.join()), (0, 4, 'NSL'));
      expect(d.buses.none && d.lines.isEmpty, isTrue);
    });

    test('only https links to official sites', () {
      expect(officialLink('https://www.lta.gov.sg/x')?.host, 'www.lta.gov.sg');
      for (final bad in [
        null, 4, '', 'www.lta.gov.sg', 'http://www.lta.gov.sg/', 'javascript:alert(1)', 'https://example.com/lta.gov.sg',
        'https://lta.gov.sg.example.com/', 'https://notlta.gov.sg/', 'https://www.lta.gov.sg@example.com/', 'https://a@www.lta.gov.sg/',
        'https://www.lta.gov.sg:8443/', 'intent://www.lta.gov.sg/', 'https://go.gov.sg/x',
      ]) {
        expect(officialLink(bad), isNull, reason: '$bad');
      }
      expect(entry({'links': [{'n': 'x', 'u': 'https://example.com/'}]}).links, isEmpty);
    });
  });

  test('the last hidden cards are kept, once each, and survive a restart', () {
    var hidden = <String>[];
    for (var i = 0; i < 12; i++) {
      hidden = withHiddenDay(withHiddenDay(hidden, 'd$i'), 'd$i');
    }
    expect((hidden.length, hidden.first, hidden.last), (10, 'd2', 'd11'));
    expect(Favorites.fromJson(Favorites(hiddenDays: hidden).toJson()).hiddenDays, hidden);
    expect(Favorites.fromJson(const {'hiddenDays': 3}).hiddenDays, isEmpty);
  });

  group('last buses on a special night', () {
    const stop = BusStop(code: 'A', name: 'A', road: '', lat: 1.3, lng: 103.8);
    const times = BusTimes({'10|1': [['A', 330, 1432]], '12|1': [['A', 330, 1400]]});
    NightWay way(DateTime now, List<SpecialDay> days, {bool coming = false}) => busNightWay(
        times, const [(stop: stop, walk: 5, services: {'10': '10|1', '12': '12|1'})], now, const DaysOff(),
        late: LateRides.on(days, now).bus, coming: coming)!;
    NightState? state(DateTime now, List<SpecialDay> days) => nightState(now, bus: way(now, days), home: true, complete: true);
    final gone = DateTime(2027, 1, 1, 0, 20);

    test('may run later until 4 am, never gone; the next night is as usual', () {
      expect(state(gone, const []), NightState.gone);
      expect(state(gone, [nye]), NightState.last);
      expect(way(gone, [nye]).later, isTrue);
      expect(state(DateTime(2027, 1, 1, 3, 59), [nye]), NightState.last);
      expect(state(DateTime(2027, 1, 1, 5), [nye]), NightState.notYet);
      expect(state(DateTime(2027, 1, 1, 23, 58), [nye]), NightState.gone);
      expect(way(DateTime(2026, 12, 31, 5), [nye]).running, isFalse);
    });

    test('a list of services: only those', () {
      final only = entry({'later': {'buses': ['12'], 'lines': <String>[]}});
      final before = way(DateTime(2026, 12, 31, 23, 40), [only]);
      expect((before.last!.name, before.later), ('10', false));
      final after = way(gone, [only]);
      expect((after.last!.name, after.later, after.running), ('12', true, true));
      final other = entry({'later': {'buses': ['99'], 'lines': <String>[]}});
      expect(state(gone, [other]), NightState.gone);
    });

    test('a line that runs later: only the entry says so, no time is added', () {
      const a = MrtStation(name: 'A', codes: ['EW1'], lat: 1.3, lng: 103.8), b = MrtStation(name: 'B', codes: ['EW2'], lat: 1.31, lng: 103.8);
      final trains = TrainTimes.fromBundle(const {
        'dates': {'2026-12-31': 0},
        'runs': [[0, 'EWL', ['EW1', 'EW2'], [0, 3], [330, 1410]]],
      });
      const choice = MrtChoice(
          plan: MrtPlan(board: a, alight: b, walkToBoard: 100, walkFromAlight: 100),
          ride: MrtRide(stations: [a, b], lines: {'EWL'}, legLines: ['EWL']));
      final usual = trainNightWay(trains, choice, gone)!, late = trainNightWay(trains, choice, gone, late: const {'EWL'})!;
      expect((usual.running, usual.later), (false, false));
      expect((late.running, late.later, late.last!.at), (true, true, DateTime(2026, 12, 31, 23, 30)));
      expect(LateRides.on([nye], gone).lines, {'SLRT', 'PLRT'});
    });

    test('none, or an unchecked entry, changes nothing', () {
      expect(state(gone, [entry({'later': {'buses': 'none', 'lines': <String>[]}})]), NightState.gone);
      expect(state(gone, SpecialDay.fromBundle([{...newYearsEve, 'checked': null}])), NightState.gone);
    });
  });

  group('on Today', () {
    Future<void> show(WidgetTester tester, DateTime now, {Object? special = const [newYearsEve], bool out = false}) async {
      await applyCondition(tester, _phone);
      final w = householdFavorites.places[PlaceKind.work]!;
      GeolocatorPlatform.instance = FakeGeolocator(_phone.location, at: (lat: w.lat, lng: w.lng));
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(appUnder(_phone, householdFavorites, now, bundles: SpecialBundles(special), api: out ? NoBusesApi() : null));
      await settle(tester);
    }

    double top(WidgetTester tester, Type type) => tester.getTopLeft(find.byType(type)).dy;

    testWidgets('above the trip in the evening, under it after midnight', (tester) async {
      await show(tester, DateTime(2026, 12, 31, 18, 5));
      expect(top(tester, SpecialDayCard), lessThan(top(tester, TripSection)));
      await show(tester, DateTime(2027, 1, 1, 0, 20), out: true);
      await tester.scrollUntilVisible(find.byType(SpecialDayCard), 300, scrollable: find.byType(Scrollable).first);
      expect(top(tester, SpecialDayCard), greaterThan(top(tester, TripSection)));
      expect(find.text("New Year's Eve"), findsOneWidget);
    });

    testWidgets('before the usual last bus "may run later" with the safe time to leave, after it never gone', (tester) async {
      await show(tester, DateTime(2026, 12, 31, 23, 30));
      final ride = find.byType(LastRideCard);
      expect(find.descendant(of: ride, matching: find.text('11:52 PM, may run later')), findsOneWidget);
      expect(find.descendant(of: ride, matching: find.textContaining('Leave by')), findsOneWidget);
      await show(tester, DateTime(2027, 1, 1, 0, 20), out: true);
      expect(find.descendant(of: ride, matching: find.text(_s.mayRunLaterTonight)), findsOneWidget);
      expect(find.descendant(of: ride, matching: find.textContaining('Usual last bus 11:52 PM')), findsOneWidget);
      expect(find.text(_s.usualLastGone(bus: true, time: '11:52 PM')), findsWidgets);
      expect(find.text(_s.lastBusLeft('11:52 PM')), findsNothing);
      // The same night without an entry: as always.
      await show(tester, DateTime(2027, 1, 1, 0, 20), special: null, out: true);
      expect(find.text(_s.lastBusLeft('11:52 PM')), findsWidgets);
      expect(find.text(_s.mayRunLaterTonight), findsNothing);
    });

    testWidgets('a file that is missing or broken leaves the holiday card', (tester) async {
      for (final bad in <Object?>[null, 'x', const {'a': 1}, const [1, {'id': 'x'}]]) {
        await show(tester, DateTime(2026, 12, 31, 18, 5), special: bad);
        expect(find.text('Tomorrow: New Year’s Day'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('pull to refresh looks for a new file', (tester) async {
      final bundles = _Changing();
      await applyCondition(tester, _phone);
      await tester.pumpWidget(appUnder(_phone, householdFavorites, DateTime(2027, 7, 5, 18), bundles: bundles));
      await settle(tester);
      expect(find.byType(SpecialDayCard), findsNothing);
      bundles.now = [{...newYearsEve, 'day': '2027-07-05', 'show': '2027-07-05'}];
      await tester.fling(find.byType(RefreshIndicator), const Offset(0, 500), 1500);
      await settle(tester);
      expect(bundles.refreshed, 1);
      expect(find.byType(SpecialDayCard), findsOneWidget);
    });

    testWidgets('a holiday says it once: the card, or the banner when the card is hidden', (tester) async {
      await show(tester, DateTime(2027, 3, 10, 7, 30));
      final banner = find.widgetWithText(AlertBanner, _s.publicHolidayToday('Hari Raya Puasa'));
      expect(find.byType(SpecialDayCard), findsOneWidget);
      expect(find.textContaining(_s.holidayNoTrip), findsOneWidget);
      expect(banner, findsNothing);
      await tester.tap(find.byTooltip(_s.specialHide));
      await settle(tester);
      expect(find.byType(SpecialDayCard), findsNothing);
      expect(banner, findsOneWidget);
      expect(containerOf(tester).read(favoritesProvider).hiddenDays, ['holiday-2027-03-10']);
    });
  });
}
