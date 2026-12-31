// Persona journeys (docs/QA.md "Persona journeys"): what eight kinds of people do with the app, as
// far as the other tests do not already follow it. Each test is one journey through the real
// widgets with the fakes in support/harness.dart: a fixed clock, a fake API, no network.
//
//   Office worker      fixed commute, Wake me on the bus, the app killed in the middle of a trip
//   Night-shift worker a shift over midnight, from the trip to work to the trip home
//   Sales person       a different customer first, another in the afternoon, home from there, several stops in a row
//   Flexible worker    office on some days, home or a library on the others
//   Student            school as the only commute, MOE school holidays, a code from a parent, student fares
//   University student a server that is slow to wake up
//   Homemaker          only a home saved, no commute at all, errands one after the other
//   Senior             the largest text, every permission denied, senior fares, lifts out at stations
//
// A new feature adds its case to the persona it matters to.
import 'package:dailylah/api.dart' show BundleRepository;
import 'package:dailylah/bus_watch.dart';
import 'package:dailylah/export.dart';
import 'package:dailylah/l10n.dart';
import 'package:dailylah/logic.dart';
import 'package:dailylah/main.dart';
import 'package:dailylah/mrt_ride.dart';
import 'package:dailylah/models.dart';
import 'package:dailylah/providers.dart';
import 'package:dailylah/trip_nav.dart';
import 'package:dailylah/ui/history.dart';
import 'package:dailylah/ui/home.dart';
import 'package:dailylah/ui/last_ride.dart';
import 'package:dailylah/ui/more.dart';
import 'package:dailylah/ui/more_settings.dart';
import 'package:dailylah/ui/special_day.dart';
import 'package:dailylah/ui/setup.dart';
import 'package:dailylah/ui/today.dart';
import 'package:dailylah/ui/day_plan.dart';
import 'package:dailylah/transit.dart';
import 'package:dailylah/ui/theme.dart';
import 'package:dailylah/ui/trip.dart';
import 'package:dailylah/ui/visit_plan.dart' show visitClock;
import 'package:dailylah/ui/walk_guide.dart';
import 'package:dailylah/ui/wake.dart';
import 'package:dailylah/ui/widgets.dart';
import 'package:dailylah/wake_session.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';

import 'support/harness.dart';

const _normal = Condition('normal');
const _s = S();
const _tabs = ['Today', 'Nearby', 'Home', 'History', 'More'];
const _nearbySections = ['bus', 'eat', 'green', 'park', 'taxi', 'toilet', 'prayer', 'help'];

final _home = householdFavorites.places[PlaceKind.home]!;
final _school = householdFavorites.places[PlaceKind.school]!;

/// Someone at home all day: a home and nothing else.
final _homeOnly = Favorites(places: {PlaceKind.home: _home}, onboarded: true);

/// A student: home and school, no work.
final _student = Favorites(places: {PlaceKind.home: _home, PlaceKind.school: _school}, onboarded: true);

/// The server takes [wait] to answer (Render waking up from sleep).
class _SlowApi extends FakeApi {
  _SlowApi(this.wait);
  final Duration wait;

  @override
  Future<Map<String, dynamic>> forecast() => Future.delayed(wait, super.forecast);
  @override
  Future<Map<String, dynamic>> trainAlerts() => Future.delayed(wait, super.trainAlerts);
  @override
  Future<Map<String, dynamic>> busArrival(String stopCode) => Future.delayed(wait, () => super.busArrival(stopCode));
  @override
  Future<Map<String, dynamic>> weather(String kind) => Future.delayed(wait, () => super.weather(kind));
  @override
  Future<Map<String, dynamic>> taxis() => Future.delayed(wait, super.taxis);
}

/// Every alert the app posts through its notification plugin while the test runs.
List<Map<Object?, Object?>> _alerts(WidgetTester tester) {
  final shown = <Map<Object?, Object?>>[];
  const channel = MethodChannel('dailylah/notify');
  const plain = MethodChannel('dexterous.com/flutter/local_notifications');
  AndroidFlutterLocalNotificationsPlugin.registerWith();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(plain, (call) async => switch (call.method) {
        'initialize' || 'areNotificationsEnabled' || 'requestNotificationsPermission' => true,
        _ => null,
      });
  messenger.setMockMethodCallHandler(channel, (call) async {
    if (call.method == 'show') shown.add((call.arguments as Map).cast<Object?, Object?>());
    return true;
  });
  addTearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    messenger.setMockMethodCallHandler(plain, null);
  });
  return shown;
}

/// Waits (in real time, up to about 5 s) until [done]: what a plugin, a position stream or stored
/// data brings in arrives when the machine gets to it, not after a fixed number of frames.
Future<void> _until(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 100 && !done(); i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// Logs one 7 km bus trip, picks [card] in More > Extras, and reads its fare in History.
Future<void> _pickFareCard(WidgetTester tester, FareCard card, {required int before, required int after}) async {
  final box = containerOf(tester);
  final start = tuesdayMorning.subtract(const Duration(hours: 1));
  await box
      .read(habitsProvider.notifier)
      .restore(Habits(trips: [TripLog(route: 'home>school', start: start, minutes: 30, mode: 'transit', km: 7)]));
  Future<void> tab(String name) async {
    box.read(shellTabProvider.notifier).state = _tabs.indexOf(name);
    await settle(tester);
  }

  await tab('History');
  expect(find.textContaining(_s.money(before), findRichText: true), findsWidgets, reason: 'an adult fare at first');

  await tab('More');
  await openSettings(tester, 'Extras');
  final tile = await settingRow(tester, _s.fareCardTitle);
  await tester.tap(tile);
  await settle(tester);
  expect(find.text(_s.fareCardAsk), findsOneWidget);
  await expectAccessible(tester);
  final choice = find.widgetWithText(ListTile, _s.fareCardName(card));
  await tester.ensureVisible(choice);
  await tester.pump();
  await tester.tap(choice);
  await settle(tester);
  expect(box.read(favoritesProvider).fareCard, card);
  expect(find.descendant(of: tile, matching: find.text(_s.fareCardName(card))), findsOneWidget);
  await tester.pageBack();
  await settle(tester);
  expect(find.textContaining('on · ${_s.fareCardShort(card)}'), findsOneWidget, reason: 'the Extras card on More');

  await tab('History');
  expect(find.textContaining(_s.money(after), findRichText: true), findsWidgets);
  expect(find.textContaining(_s.money(before), findRichText: true), findsNothing);
  expect(tester.takeException(), isNull);
}

/// The taxi count is down until [up] is set.
class _NoTaxiCount extends FakeApi {
  bool up = false;

  @override
  Future<Map<String, dynamic>> taxis() async => up ? super.taxis() : throw StateError('taxis down');
}

void main() {
  group('Office worker', () {
    testWidgets('Rain on the way to work: one card says it, and switching to Taxi changes its tip', (tester) async {
      await applyCondition(tester, _normal);
      await tester.pumpWidget(appUnder(_normal, householdFavorites, tuesdayMorning));
      await settle(tester);

      // The forecast says showers at home: said once, in the weather card, with no banner under it.
      expect(find.text(_s.bringUmbrella), findsOneWidget);
      expect(find.textContaining('Rain expected near'), findsNothing);
      // By bus there is no tip; by taxi the card says to book early, and the trip adds no rain banner.
      expect(find.text(_s.rainTip(TripAdvice.rainTaxi)!), findsNothing);
      await tester.scrollUntilVisible(find.byType(ModeRail), 200, scrollable: find.byType(Scrollable).first);
      await tester.tap(find.byTooltip('Taxi'));
      await settle(tester);
      expect(find.text(_s.tripBy('Taxi')), findsOneWidget);
      expect(find.text(_s.tripAdvice(TripAdvice.rainTaxi)), findsNothing);
      await tester.scrollUntilVisible(find.text(_s.bringUmbrella), -200, scrollable: find.byType(Scrollable).first);
      expect(find.text(_s.rainTip(TripAdvice.rainTaxi)!), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Before leaving: the line is slow and the bus is diverted, and both say so where the trip is', (tester) async {
      await applyCondition(tester, _normal);
      final api = FakeApi()..trainBody = trainNotice([delayMessage, diversionMessage]);
      await tester.pumpWidget(appUnder(_normal, householdFavorites, tuesdayMorning, api: api));
      await settle(tester);
      final list = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(find.text(_s.busSkipsOther(['10'], 2)), 200, scrollable: list);
      await tester.scrollUntilVisible(find.text(_s.mrtOption), 200, scrollable: list);
      await settle(tester);
      expect(find.text(_s.mrtLinesDelayed(1)), findsWidgets);
      expect(find.text(_s.mrtRunning), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Wake me keeps watching on every tab, and Stop ends it', (tester) async {
      await applyCondition(tester, _normal);
      final alerts = _alerts(tester);
      await tester.pumpWidget(appUnder(_normal, householdFavorites, tuesdayEvening));
      await settle(tester);
      final box = containerOf(tester);
      // On bus 10 at Tampines Int, a long way from Fullerton Sq.
      await tester.runAsync(() => box.read(wakeProvider.notifier).start('10', fullertonSq, null, from: tampinesInt));
      await _until(tester, () => box.read(wakeProvider)?.left != null);
      await settle(tester);

      final riding = find.descendant(
          of: find.byType(WakeBanner), matching: find.textContaining(_s.wakeRiding('10', 'Fullerton Sq')));
      for (var tab = 0; tab < _tabs.length; tab++) {
        box.read(shellTabProvider.notifier).state = tab;
        await settle(tester);
        expect(riding, findsOneWidget, reason: 'the banner is gone on ${_tabs[tab]}');
      }
      expect(box.read(wakeProvider)!.left, greaterThan(5000));
      expect(alerts, isEmpty, reason: 'far from the stop: nothing to say yet');

      await tester.tap(find.descendant(of: find.byType(WakeBanner), matching: find.text(_s.wakeStop)));
      await settle(tester);
      expect(box.read(wakeProvider), isNull);
      expect(riding, findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Wake me at the stop: one alert, and the page says the stop is next', (tester) async {
      await applyCondition(tester, _normal);
      final alerts = _alerts(tester);
      // The phone is at Tampines Int, the stop to wake at.
      await tester.pumpWidget(
          pageUnder(_normal, householdFavorites, tuesdayEvening, const WakeMePage(service: '10', alight: tampinesInt)));
      await _until(tester, () => alerts.isNotEmpty);
      await settle(tester);
      expect(find.text(_s.wakeNowAt('Tampines Int')), findsOneWidget);
      expect(alerts, hasLength(1));
      expect('${(alerts.single['note'] as Map)['body']}', contains('Tampines Int'));
      expect(containerOf(tester).read(wakeProvider)!.done, isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Wake me without location says why and watches nothing', (tester) async {
      const denied = Condition('location denied', location: LocationPermission.deniedForever);
      await applyCondition(tester, denied);
      final alerts = _alerts(tester);
      await tester.pumpWidget(
          pageUnder(denied, householdFavorites, tuesdayEvening, const WakeMePage(service: '10', alight: fullertonSq)));
      await _until(tester, () => find.text(_s.locationDenied).evaluate().isNotEmpty);
      await settle(tester);
      expect(find.text(_s.locationDenied), findsOneWidget);
      expect(containerOf(tester).read(wakeProvider)!.left, isNull);
      expect(alerts, isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets("A trip by train then bus: I've arrived at the change station moves on, it does not end the trip",
        (tester) async {
      await applyCondition(tester, _normal);
      await tester.pumpWidget(appUnder(_normal, householdFavorites, tuesdayMorning));
      await settle(tester);
      final box = containerOf(tester);
      await box.read(habitsProvider.notifier).startTrip('Ang Mo Kio>ST Engineering Hub', DateTime.now(),
          mode: 'transit',
          to: const Place(kind: PlaceKind.other, name: 'ST Engineering Hub', addrLat: 1.3917, addrLng: 103.8480),
          steps: const [
            TripStep(kind: StepKind.walk, from: '', to: 'mrt:Ang Mo Kio', fromName: '', toName: 'Ang Mo Kio', minutes: 4),
            TripStep(
                kind: StepKind.mrt,
                from: 'mrt:Ang Mo Kio',
                to: 'mrt:Yio Chu Kang',
                fromName: 'Ang Mo Kio',
                toName: 'Yio Chu Kang',
                service: 'NSL',
                stops: 1,
                minutes: 5),
            TripStep(
                kind: StepKind.bus,
                from: '55059',
                to: '55051',
                fromName: 'Yio Chu Kang Stn',
                toName: 'ST Engineering',
                service: '857',
                stops: 3,
                minutes: 9,
                routeKey: '857|1'),
            TripStep(kind: StepKind.walk, from: '55051', to: '', fromName: 'ST Engineering', toName: '', minutes: 2),
          ]);
      await settle(tester);
      await box.read(tripNavProvider.notifier).next();
      await settle(tester);
      expect(box.read(rideProvider), isNotNull);
      await tester.tap(find.text(_s.arrived).first);
      await settle(tester);
      final h = box.read(habitsProvider);
      expect(h.tripStart, isNotNull, reason: 'the trip goes on to its bus');
      expect(h.tripStepIndex, 2);
      expect(h.trips.where((t) => t.route == 'Ang Mo Kio>ST Engineering Hub'), isEmpty);
      expect(box.read(rideProvider), isNull);
    });

    testWidgets('Waiting at the stop, a faster way turns up; Keep my way, and it is not offered again', (tester) async {
      await applyCondition(tester, _normal);
      await tester.pumpWidget(appUnder(_normal, householdFavorites, tuesdayMorning));
      await settle(tester);
      final box = containerOf(tester);
      await box.read(habitsProvider.notifier).startTrip('Marine Parade>ST Engineering Hub', DateTime.now(),
          mode: 'transit',
          to: const Place(kind: PlaceKind.other, name: 'ST Engineering Hub', addrLat: 1.3917, addrLng: 103.8480),
          steps: const [
            TripStep(kind: StepKind.walk, from: '', to: '92271', fromName: '', toName: "Opp D'Ecosia", minutes: 3),
            TripStep(
                kind: StepKind.bus,
                from: '92271',
                to: '60089',
                fromName: "Opp D'Ecosia",
                toName: "Opp St. Andrew's Village",
                service: '13',
                minutes: 80,
                routeKey: '13|1'),
            TripStep(kind: StepKind.walk, from: '60089', to: '', fromName: 'x', toName: '', minutes: 30),
          ]);
      await settle(tester);
      await tester.tap(find.textContaining('Step 1 of 3'));
      await settle(tester);
      await tester.runAsync(() => box.read(transitNetProvider.future));
      await box.read(tripNavProvider.notifier).checkBetter(DateTime.now(), inBackground: false);
      await settle(tester);
      expect(find.text(_s.betterWayKeep), findsOneWidget);
      await tester.tap(find.text(_s.betterWayKeep));
      await settle(tester);
      expect(find.text(_s.betterWaySwitch), findsNothing);
      await box.read(tripNavProvider.notifier).checkBetter(DateTime.now(), inBackground: false);
      await settle(tester);
      expect(find.text(_s.betterWaySwitch), findsNothing, reason: 'kept for this step');
      expect(box.read(habitsProvider).tripSteps.any((st) => st.service == '13'), isTrue);
    });

    testWidgets('A trip being timed is still there after the app is killed and opened again', (tester) async {
      await applyCondition(tester, _normal);
      await tester.pumpWidget(appUnder(_normal, householdFavorites, tuesdayMorning));
      await settle(tester);
      await containerOf(tester)
          .read(habitsProvider.notifier)
          .startTrip('home>work', DateTime.now().subtract(const Duration(minutes: 10)), mode: 'transit', km: 18);
      await settle(tester);
      final arrived = find.descendant(of: find.byType(TripBanner), matching: find.text('Arrived'));
      expect(arrived, findsOneWidget);

      // Killed and opened again: a new app on the same stored data.
      await tester.pumpWidget(KeyedSubtree(key: UniqueKey(), child: appUnder(_normal, householdFavorites, tuesdayMorning)));
      await settle(tester);
      await _until(tester, () => containerOf(tester).read(habitsProvider).tripRoute != null);
      expect(containerOf(tester).read(habitsProvider).tripRoute, 'home>work');
      expect(arrived, findsOneWidget);
      await tester.tap(arrived);
      await settle(tester);
      final trip = containerOf(tester).read(habitsProvider).trips.single;
      expect(trip.route, 'home>work');
      expect(trip.minutes, inInclusiveRange(10, 11));
      expect(arrived, findsNothing);
    });
  });

  group('Office worker, no signal', () {
    testWidgets('Underground: Today says how old it is; the taxi sheet asks again, then has its count', (tester) async {
      await applyCondition(tester, _normal);
      await seedLiveCache(DateTime(2026, 10, 20, 6, 48));
      final api = _NoTaxiCount();
      await tester.pumpWidget(appUnder(const Condition('offline', offline: true), householdFavorites, tuesdayMorning));
      await settle(tester);
      expect(find.text('No connection · updated 6:48 AM'), findsWidgets);

      await tester.pumpWidget(KeyedSubtree(
          key: UniqueKey(),
          child: pageUnder(_normal, householdFavorites, tuesdayMorning,
              TaxiPage(origin: householdFavorites.places[PlaceKind.home]!),
              api: api)));
      await settle(tester);
      // No bar that never ends and no empty radar; the stand and the booking apps are there.
      expect(find.text(_s.noTaxiCount), findsOneWidget);
      expect(find.text(_s.noTaxiCountStand), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.byType(TaxiRadar), findsNothing);
      expect(find.text('Grab'), findsOneWidget);

      api.up = true;
      await tester.tap(find.text(_s.retryShort));
      await settle(tester);
      expect(find.text(_s.noTaxiCount), findsNothing);
      expect(find.byType(TaxiEaseCard), findsOneWidget);
    });

    testWidgets('Saved car parks say when free lots cannot be loaded', (tester) async {
      await applyCondition(tester, _normal);
      final park = (await FileBundles().load('carparks') as List).first as Map;
      await tester.pumpWidget(appUnder(const Condition('offline', offline: true),
          householdFavorites.copyWith(carparks: {'${park['id']}'}), tuesdayMorning));
      await settle(tester);
      await tester.scrollUntilVisible(find.text(_s.lotsUnavailable), 300,
          scrollable: find.byType(Scrollable).hitTestable().first);
      expect(find.text(_s.parkingAt), findsOneWidget);
    });
  });

  group('Office worker, a day at a customer', () {
    testWidgets('Tells Today he is at the gym\'s building today: the trip goes there, and tomorrow is the office again',
        (tester) async {
      await applyCondition(tester, _normal);
      await tester.pumpWidget(appUnder(_normal, householdFavorites, tuesdayMorning));
      await settle(tester);
      expect(tester.widget<TripSection>(find.byType(TripSection)).to.kind, PlaceKind.work);
      await tester.tap(find.byType(DayPlanRow));
      await settle(tester);
      await tester.tap(find.descendant(of: find.byType(DayPlanSheet), matching: find.text('Gym')));
      await settle(tester);
      expect(find.text(_s.dayPlanRow('Gym')), findsOneWidget);
      expect(tester.widget<TripSection>(find.byType(TripSection)).to.name, 'Gym');
      // The plan is for that day only: the rules read the office again the next morning.
      final fav = containerOf(tester).read(favoritesProvider);
      expect(dayPlace(fav, tuesdayMorning)?.name, 'Gym');
      expect(dayPlace(fav, tuesdayMorning.add(const Duration(days: 1)))?.kind, PlaceKind.work);
      expect(tester.takeException(), isNull);
    });
  });

  group('Office worker, lunch', () {
    testWidgets('Looks around the office: Work from the place list, then how far the food is before tapping',
        (tester) async {
      await applyCondition(tester, _normal);
      await tester.pumpWidget(appUnder(_normal, householdFavorites, tuesdayMorning));
      await settle(tester);
      containerOf(tester).read(shellTabProvider.notifier).state = 1;
      await settle(tester);

      // At home in the morning: the button says Current location. Switch to the office.
      await tester.tap(find.byTooltip(_s.nearbyChangePlace));
      await settle(tester);
      await tester.tap(find.widgetWithText(ListTile, 'Work'));
      await settle(tester);
      expect(find.text('Work · 1 RAFFLES PLACE'), findsOneWidget);

      await tester.tap(find.text('Eat'));
      await settle(tester);
      // Every food row says how far it is in large figures and shows that it opens.
      final rows = tester.widgetList<PlaceRow>(find.byType(PlaceRow)).toList();
      expect(rows, isNotEmpty);
      for (final r in rows) {
        expect(r.figure, isNotNull, reason: r.title);
        expect(r.figureLabel, anyOf('m', 'km'), reason: r.title);
      }
      expect(find.byIcon(Icons.chevron_right), findsNWidgets(rows.length));
      await expectAccessible(tester);

      final first = find.byType(PlaceRow).first;
      await tester.ensureVisible(first);
      await tester.pump();
      await tester.tap(first);
      await settle(tester);
      expect(find.text(_s.ateHere), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('Office worker, spending', () {
    testWidgets('Checks the week: the totals filter the list, and a fare he paid replaces the estimate',
        (tester) async {
      await applyCondition(tester, _normal);
      await tester.pumpWidget(appUnder(_normal, householdFavorites, tuesdayMorning));
      await settle(tester);
      final box = containerOf(tester);
      await box.read(habitsProvider.notifier).restore(sampleHabits(tuesdayMorning));
      box.read(shellTabProvider.notifier).state = 3;
      await settle(tester);
      final page = find.byType(HistoryPage);

      // Trips only: the parking and the meal leave the list, the tiles still count them.
      await tester.tap(find.descendant(of: page, matching: find.text(_s.historyTrips)));
      await settle(tester);
      final trips = find.descendant(of: page, matching: find.byType(PlaceRow));
      expect(trips, findsNWidgets(2));
      expect(find.descendant(of: page, matching: find.text(_s.historyMeals)), findsOneWidget);
      await expectAccessible(tester);

      // The morning trip has an estimated fare; he enters what the card was charged.
      final estimated = find.descendant(
          of: page, matching: find.byWidgetPredicate((w) => w is PlaceRow && w.figureLabel == _s.historyEstimate));
      expect(estimated, findsOneWidget);
      await tester.ensureVisible(estimated);
      await tester.pump();
      await tester.tap(estimated);
      await settle(tester);
      await tester.enterText(find.byType(TextField), '2.19');
      await tester.tap(find.text(_s.save));
      await settle(tester);
      expect(find.descendant(of: page, matching: find.byWidgetPredicate((w) => w is PlaceRow && w.figureLabel == _s.historyEstimate)),
          findsNothing);
      expect(box.read(habitsProvider).trips.where((t) => t.costCents == 219), hasLength(2));
      expect(tester.takeException(), isNull);
    });
  });

  /// Opens the app afresh at [now], as on the next look at the phone, [at] a position.
  Future<ProviderContainer> open(WidgetTester tester, Favorites fav, DateTime now,
      {({double lat, double lng})? at, bool nightTimes = false, FakeApi? api, BundleRepository? bundles}) async {
    await applyCondition(tester, _normal);
    if (at != null) GeolocatorPlatform.instance = FakeGeolocator(_normal.location, at: at);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(appUnder(_normal, fav, now, api: api, bundles: bundles ?? (nightTimes ? NightBundles() : null)));
    await settle(tester);
    return containerOf(tester);
  }

  /// Picks [option] in "Where are you today?".
  Future<void> plan(WidgetTester tester, String option) async {
    await tester.ensureVisible(find.byType(DayPlanRow));
    await tester.pump();
    await tester.tap(find.byType(DayPlanRow));
    await settle(tester);
    await tester.tap(find.descendant(of: find.byType(DayPlanSheet), matching: find.text(option)));
    await settle(tester);
    expect(find.byType(DayPlanSheet), findsNothing);
  }

  /// The ends of the trip Today shows.
  (PlaceKind, PlaceKind) tripOf(WidgetTester tester) {
    final t = tester.widget<TripSection>(find.byType(TripSection));
    return (t.from.kind, t.to.kind);
  }

  group('Night-shift worker', () {
    // Monday to Friday nights at the household's office, 20:00 to 08:00.
    final night = householdFavorites.copyWith(places: {
      PlaceKind.home: _home,
      PlaceKind.work: householdFavorites.places[PlaceKind.work]!
          .copyWith(go: const TimeOfDayHM(20, 0), back: const TimeOfDayHM(8, 0)),
    });
    final atHome = (lat: _home.lat, lng: _home.lng);
    final atWork = (lat: night.places[PlaceKind.work]!.lat, lng: night.places[PlaceKind.work]!.lng);
    const toWork = (PlaceKind.home, PlaceKind.work), toHome = (PlaceKind.work, PlaceKind.home);

    testWidgets('To work in the evening, at work through the night, home in the morning, also after the last shift',
        (tester) async {
      await open(tester, night, tuesdayEvening);
      expect(tripOf(tester), toWork);
      expect(find.text(_s.dayPlanRow('Work')), findsOneWidget);
      // Midway through the night, at the office: a greeting, not a bus to catch.
      await open(tester, night, DateTime(2026, 10, 21, 3), at: atWork);
      expect(find.byType(AtPlaceCard), findsOneWidget);
      expect(find.byType(TripSection), findsNothing);
      await open(tester, night, DateTime(2026, 10, 21, 8), at: atWork);
      expect(tripOf(tester), toHome);
      // Friday's shift ends on Saturday morning; by the afternoon it is the weekend.
      await open(tester, night, DateTime(2026, 10, 24, 8), at: atWork);
      expect(tripOf(tester), toHome);
      await open(tester, night, DateTime(2026, 10, 24, 15), at: atHome);
      expect(find.byType(TripSection), findsNothing);
      expect(find.text(_s.dayPlanRow(_s.dayPlanDayOff)), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Late shift: the last way home; early shift: the first bus and train', (tester) async {
      Favorites shift(int go, int back) => night.copyWith(places: {
            ...night.places,
            PlaceKind.work: night.places[PlaceKind.work]!.copyWith(go: TimeOfDayHM(go, 0), back: TimeOfDayHM(back, 0)),
          });
      Future<LastRideCard> card(Favorites fav, DateTime now, {required ({double lat, double lng}) at, FakeApi? api}) async {
        await open(tester, fav, now, nightTimes: true, api: api, at: at);
        await tester.scrollUntilVisible(find.byType(LastRideCard), 200, scrollable: find.byType(Scrollable).first);
        return tester.widget<LastRideCard>(find.byType(LastRideCard));
      }

      final late = await card(shift(14, 23), DateTime(2026, 10, 20, 23, 5), at: atWork);
      expect(tripOf(tester), toHome);
      expect(find.text(_s.lastWayHomeTonight), findsOneWidget);
      expect(late.bus!.last!.at, DateTime(2026, 10, 20, 23, 52));
      // From home at 4:40 am: nothing runs yet.
      final early = await card(shift(5, 13), DateTime(2026, 10, 21, 4, 40), at: atHome, api: NoBusesApi());
      expect(tripOf(tester), toWork);
      expect(find.text(_s.firstRides(bus: true, train: true)), findsOneWidget);
      expect(early.bus!.next!.at, DateTime(2026, 10, 21, 5, 35));
      expect(early.train!.next!.at, DateTime(2026, 10, 21, 5, 33));
      expect(tester.takeException(), isNull);
    });

    testWidgets('Stays home for one shift: no trip home from work the next morning, and the next shift is back',
        (tester) async {
      final box = await open(tester, night, DateTime(2026, 10, 20, 15));
      await tester.tap(find.byType(DayPlanRow));
      await settle(tester);
      expect(find.text(_s.dayPlanSubNight), findsOneWidget);
      await tester.tap(find.descendant(of: find.byType(DayPlanSheet), matching: find.text(_s.dayPlanHome)));
      await settle(tester);
      expect(find.byType(WfhCard), findsOneWidget);
      final fav = box.read(favoritesProvider);
      await open(tester, fav, DateTime(2026, 10, 21, 8), at: atHome);
      expect(find.byType(WfhCard), findsOneWidget);
      expect(find.byType(TripSection), findsNothing);
      await open(tester, fav, DateTime(2026, 10, 21, 19));
      expect(tripOf(tester), toWork);
      expect(tester.takeException(), isNull);
    });
  });

  group('Sales person', () {
    testWidgets('First customer from Today, parking at the second, and home from there in the evening',
        (tester) async {
      const first = Place(kind: PlaceKind.other, name: 'Customer A', address: 'x', addrLat: 1.325011, addrLng: 103.95232);
      const second = Place(kind: PlaceKind.other, name: 'Customer B', address: 'y', addrLat: 1.3917, addrLng: 103.8480);
      var box = await open(tester, householdFavorites.copyWith(extraPlaces: const [first, second]), tuesdayMorning);
      await plan(tester, 'Customer A');
      expect(tester.widget<TripSection>(find.byType(TripSection)).to.name, 'Customer A');

      // From the first customer to the second by car: the car parks near the second, with their lots.
      final nav = Navigator.of(tester.element(find.byType(TodayPage)));
      nav.push(MaterialPageRoute<void>(builder: (_) => const TripPlannerPage()));
      await settle(tester);
      box.read(goPicksProvider.notifier).state++;
      box.read(goFromKeyProvider.notifier).state = 'extra:0';
      box.read(goKeyProvider.notifier).state = 'extra:1';
      await settle(tester);
      final car = find.byTooltip('Car');
      await Scrollable.ensureVisible(tester.element(car), alignment: 0.5);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(car);
      await settle(tester);
      final parking = find.text(_s.parkingNearPlace('Customer B'), skipOffstage: false);
      expect(parking, findsOneWidget);
      expect(find.text('car lots', skipOffstage: false), findsWidgets);

      // The evening, still at the second customer: the way home starts there, not at the first.
      box = await open(tester, box.read(favoritesProvider), tuesdayEvening, at: (lat: second.lat, lng: second.lng));
      final trip = tester.widget<TripSection>(find.byType(TripSection));
      expect((trip.startsHere, trip.from.lat, trip.to.kind), (true, second.lat, PlaceKind.home));
      expect(find.text(_s.homeFromHereWhy('Customer A')), findsOneWidget);
      // Tomorrow is the office again.
      await open(tester, box.read(favoritesProvider), DateTime(2026, 10, 21, 7));
      expect(tripOf(tester), (PlaceKind.home, PlaceKind.work));
      expect(tester.takeException(), isNull);
    });
  });

  group('Sales person, a claim', () {
    testWidgets('Exports the trips and parking of the month; meals only when picked', (tester) async {
      await applyCondition(tester, _normal);
      final shared = <(String, String)>[];
      var fails = false;
      await tester.pumpWidget(ProviderScope(
        retry: noRetry,
        overrides: [
          ...overridesFor(_normal, householdFavorites, tuesdayMorning),
          shareCsvProvider.overrideWithValue((name, csv) async {
            if (fails) throw StateError('no space');
            shared.add((name, csv));
          }),
        ],
        child: const DailyLahApp(),
      ));
      await settle(tester);
      final box = containerOf(tester);
      box.read(shellTabProvider.notifier).state = 3;
      await settle(tester);
      expect(find.text(_s.exportTitle), findsNothing, reason: 'nothing logged yet');
      await box.read(habitsProvider.notifier).restore(sampleHabits(tuesdayMorning));
      await settle(tester);

      Future<void> open() async {
        final button = find.widgetWithText(TextButton, _s.exportTitle);
        await tester.ensureVisible(button);
        await tester.pump();
        await tester.tap(button);
        await settle(tester);
      }

      Future<void> share(int n) async {
        await tester.ensureVisible(find.text(_s.exportShare(n)));
        await tester.pump();
        await tester.tap(find.text(_s.exportShare(n)));
        await settle(tester);
      }

      await open();
      expect(find.text(_s.exportEstimates), findsOneWidget);
      await expectAccessible(tester);
      await share(4);
      expect(find.byType(ExportSheet), findsNothing);
      expect(shared.single.$1, 'dailylah-costs-2026-10-20.csv');
      expect(shared.single.$2, contains('Tampines Mall Car Park With A Very Long Name'));
      expect(shared.single.$2, isNot(contains(_s.exportMeal)));

      await open();
      await tester.tap(find.widgetWithText(CheckboxListTile, _s.historyMeals));
      await settle(tester);
      await share(5);
      expect(shared.last.$2, contains(_s.exportMeal));

      // The file could not be made: said, nothing lost.
      fails = true;
      await open();
      await share(4);
      expect(find.text(_s.exportFailed), findsOneWidget);
      expect(box.read(habitsProvider).trips, hasLength(3));
      expect(tester.takeException(), isNull);
    });
  });

  group('Sales person, several customers', () {
    const a = Place(kind: PlaceKind.other, name: 'Customer A', address: 'x', addrLat: 1.325011, addrLng: 103.95232);
    const b = Place(kind: PlaceKind.other, name: 'Customer B', address: 'y', addrLat: 1.3917, addrLng: 103.8480);
    final fav = householdFavorites.copyWith(extraPlaces: const [a, b]);

    Future<void> tapOn(WidgetTester tester, Finder f) async {
      await tester.ensureVisible(f);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(f);
      await settle(tester);
    }

    (String?, String?) leg(WidgetTester tester) {
      final t = tester.widget<TripSection>(find.byType(TripSection));
      return (t.from.name ?? t.from.kind.name, t.to.name ?? t.to.kind.name);
    }

    testWidgets('Lists two customers and the office, reorders them, and goes from one to the next until home',
        (tester) async {
      final box = await open(tester, fav, tuesdayMorning);
      await tapOn(tester, find.byType(DayPlanRow));
      await tapOn(tester, find.descendant(of: find.byType(DayPlanSheet), matching: find.text(_s.stopsTitle)));
      final page = find.byType(StopsPage);
      expect(find.text(_s.stopsEmpty), findsOneWidget);
      for (final name in ['Customer B', 'Customer A', 'Work']) {
        final add = find.descendant(of: page, matching: find.widgetWithText(ListTile, name));
        await tester.scrollUntilVisible(add, 200, scrollable: find.descendant(of: page, matching: find.byType(Scrollable)).first);
        await tapOn(tester, add);
      }
      List<String?> names() => [for (final p in box.read(favoritesProvider).dayPlans.single.stops) p.name ?? p.kind.name];
      expect(names(), ['Customer B', 'Customer A', 'work']);
      final up = find.byTooltip(_s.stopUp('Customer A'), skipOffstage: false);
      await tester.scrollUntilVisible(up, -200, scrollable: find.descendant(of: page, matching: find.byType(Scrollable)).first);
      await tapOn(tester, up);
      expect(names(), ['Customer A', 'Customer B', 'work']);
      await tester.pageBack();
      await settle(tester);

      expect(find.text(_s.dayPlanRow(_s.stopsCount(3))), findsOneWidget);
      expect(leg(tester), ('home', 'Customer A'));
      // By car: the car stays picked for the next customer.
      box.read(modeOverrideProvider.notifier).state = {
        plannedModeKey(fav.places[PlaceKind.home]!, a): TravelMode.car,
      };
      // Timed on the way, and never ended by hand: the tap that finishes the stop ends it.
      await box.read(habitsProvider.notifier).startTrip('home>Customer A', DateTime.now(), to: a);
      await settle(tester);
      await tapOn(tester, find.text(_s.stopDone('Customer A')));
      expect(box.read(habitsProvider).tripStart, isNull);
      expect(leg(tester), ('Customer A', 'Customer B'));
      expect(box.read(modeOverrideProvider)[plannedModeKey(a, b)], TravelMode.car);
      // One tap too many: back one stop.
      await tapOn(tester, find.text(_s.stopDone('Customer B')));
      expect(leg(tester), ('Customer B', 'work'));
      await tapOn(tester, find.text(_s.stopBack));
      expect(leg(tester), ('Customer A', 'Customer B'));

      // The app killed and opened at the second customer: it says so, and waits for the tap.
      final again = await open(tester, box.read(favoritesProvider), tuesdayMorning.add(const Duration(hours: 4)),
          at: (lat: b.lat, lng: b.lng));
      expect(find.text(_s.stopHere), findsOneWidget);
      expect(find.byType(TripSection), findsNothing);
      expect(again.read(favoritesProvider).dayPlans.single.done, 1);
      await tapOn(tester, find.text(_s.stopDone('Customer B')));
      expect(leg(tester), ('Customer B', 'work'));
      await tapOn(tester, find.text(_s.stopDone('Work')));
      expect(find.text(_s.stopsAllDone), findsOneWidget);
      expect(tester.widget<TripSection>(find.byType(TripSection)).to.kind, PlaceKind.home);

      // Tomorrow is the office again.
      await open(tester, again.read(favoritesProvider), DateTime(2026, 10, 21, 7));
      expect(tripOf(tester), (PlaceKind.home, PlaceKind.work));
      expect(find.byType(StopsCard), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Sets when to be at a customer, takes the shorter order, and Today says when to leave', (tester) async {
      final work = householdFavorites.places[PlaceKind.work]!;
      final day = DayPlan(day: dateOnly(tuesdayMorning), kind: DayPlanKind.stops, stops: [work, a, b]);
      final box = await open(tester, fav.copyWith(dayPlan: day), tuesdayMorning);
      List<Place> stops() => box.read(favoritesProvider).dayPlans.single.stops;
      final nav = Navigator.of(tester.element(find.byType(TodayPage)));
      nav.push(MaterialPageRoute<void>(builder: (_) => StopsPage(day: day.day)));
      await settle(tester);

      // Customer A at 10 (the picker's first time).
      await tapOn(tester, find.widgetWithText(TextButton, _s.visitAdd).at(1));
      expect(find.byType(TimePickerDialog), findsOneWidget);
      await tester.tap(find.text('OK'));
      await settle(tester);
      expect(stops()[1].visitAt?.format(), '10.00');
      expect(find.text(_s.visitAt('10.00')), findsOneWidget);
      await expectAccessible(tester);

      // Office, Tampines, Yio Chu Kang crosses the island twice: looked at first, then taken.
      final suggest = find.text(_s.orderSuggest);
      await tapOn(tester, suggest);
      expect(find.byType(StopOrderSheet), findsOneWidget);
      expect(find.text('1. Customer A · 10.00'), findsOneWidget);
      expect(stops().first.kind, PlaceKind.work, reason: 'nothing changes before the tap');
      await tester.tap(find.text(_s.orderUse));
      await settle(tester);
      expect([for (final p in stops()) p.name ?? p.kind.name], ['Customer A', 'work', 'Customer B']);
      expect(stops().first.visitAt?.format(), '10.00');
      await tapOn(tester, suggest);
      expect(find.text(_s.orderFine), findsOneWidget);
      nav.pop();
      await settle(tester);

      final card = find.byType(StopsCard);
      expect(find.descendant(of: card, matching: find.text('1. Customer A · 10.00')), findsOneWidget);
      expect(find.descendant(of: card, matching: find.textContaining(RegExp(r'^Leave by 09\.\d\d \(about \d+ min\)\.$'))),
          findsOneWidget);

      // The time taken away again.
      nav.push(MaterialPageRoute<void>(builder: (_) => StopsPage(day: day.day)));
      await settle(tester);
      await tapOn(tester, find.byTooltip(_s.visitClear('Customer A')));
      expect(stops().first.visitAt, isNull);
      expect(tester.takeException(), isNull);
    });

    testWidgets('A customer in the afternoon, looked up at night: the cards are about that trip, live from an hour before',
        (tester) async {
      const bea = Place(
          kind: PlaceKind.other, name: '60 Robinson Road', address: '60 Robinson Road',
          addrLat: 1.2779, addrLng: 103.8482, visitAt: TimeOfDayHM(14, 0));
      final plans = fav.copyWith(dayPlan: DayPlan(day: DateTime(2026, 10, 21), kind: DayPlanKind.place, place: bea));
      Finder says(String text) => find.text(text, skipOffstage: false);
      Finder part(String text) => find.textContaining(text, skipOffstage: false);

      for (final now in [DateTime(2026, 10, 21, 1, 30), DateTime(2026, 10, 21, 8)]) {
        // At home: out at 1:30 am Today would still be about the way home.
        await open(tester, plans, now, at: (lat: fav.places[PlaceKind.home]!.lat, lng: fav.places[PlaceKind.home]!.lng));
        final section = find.byType(TripSection, skipOffstage: false);
        final trip = tester.widget<TripSection>(section);
        final leave = trip.leavesAt!;
        expect(leave.hour, 13);
        final at = visitClock(leave), from = visitClock(liveFrom(leave));
        expect(says(_s.visitEstimateLater(from)), findsOneWidget);
        expect(says(_s.visitEstimateToday), findsNothing);
        expect(says(_s.plannedTrip(at, from)), findsWidgets, reason: 'the bus card says which trip it is for');
        // Nothing that is only true at this hour.
        for (final text in [_s.busesResting, _s.noBusesNow, _s.trainsResting, _s.mrtResting, _s.mrtRunning]) {
          expect(find.descendant(of: section, matching: says(text)), findsNothing, reason: '$now: $text');
        }
        expect(find.descendant(of: section, matching: find.byType(TripBusCard, skipOffstage: false)), findsWidgets);
        expect(find.descendant(of: section, matching: says(_s.mrtDoorNote)), findsOneWidget);
        expect(find.descendant(of: section, matching: find.byType(BusBoard, skipOffstage: false)), findsNothing);
        // The weather is for the next two hours, and the place has its name.
        expect(says(_s.rainLater(at)), findsOneWidget);
        expect(says(_s.noRain), findsNothing);
        expect(says(_s.bringUmbrella), findsNothing);
        expect(part('60 Robinson Road  '), findsOneWidget);
        expect(part('Place  '), findsNothing);
        await expectAccessible(tester);
        expect(tester.takeException(), isNull);
      }

      // Within the hour before leaving: live again.
      await open(tester, plans, DateTime(2026, 10, 21, 13));
      expect(tester.widget<TripSection>(find.byType(TripSection, skipOffstage: false)).leavesAt, isNull);
      expect(part('Live times from'), findsNothing);
      expect(says(_s.visitEstimateToday), findsOneWidget);
    });

    testWidgets('A customer tomorrow at a set time: the sheet says when to leave home and the way, Today repeats it',
        (tester) async {
      const bea = Place(kind: PlaceKind.other, name: 'BEA Building', address: '60 Robinson Road', addrLat: 1.2779, addrLng: 103.8482);
      final tomorrow = DateTime(2026, 10, 21);
      final box = await open(tester, fav.copyWith(extraPlaces: [bea]), tuesdayMorning);
      Place? planned() => pickedOn(box.read(favoritesProvider), tomorrow)?.place;
      final sheet = find.byType(DayPlanSheet);
      await tapOn(tester, find.byType(DayPlanRow));
      await tapOn(tester, find.descendant(of: sheet, matching: find.widgetWithText(ChoiceChip, _s.dayShort[2])));
      await tapOn(tester, find.descendant(of: sheet, matching: find.text('BEA Building')));
      expect(sheet, findsOneWidget, reason: 'another day keeps the sheet open');

      // The place takes a time (the picker opens at 10).
      await tapOn(tester, find.text(_s.visitAdd));
      await tester.tap(find.text('OK'));
      await settle(tester);
      expect(planned()?.visitAt?.format(), '10.00');
      final leave = find.descendant(of: sheet, matching: find.textContaining(RegExp(r'^Leave home by \d\d\.\d\d$')));
      expect(leave, findsOneWidget);
      expect(find.descendant(of: sheet, matching: find.byType(OptionLegs)), findsOneWidget);
      expect(find.text(_s.visitEstimate('Wednesday')), findsOneWidget);
      await expectAccessible(tester);
      final by = tester.widget<Text>(leave).data!.split(' ').last;
      // A second tap on the place is no reason to lose the time.
      await tapOn(tester, find.descendant(of: sheet, matching: find.text('BEA Building')));
      expect(planned()?.visitAt?.format(), '10.00');
      Navigator.of(tester.element(sheet)).pop();
      await settle(tester);
      expect(find.text(_s.dayPlanTomorrow(_s.visitPlannedLeave('BEA Building', '10.00', by))), findsOneWidget);

      // The day itself: the time to leave above the live trip.
      final day = await open(tester, box.read(favoritesProvider), DateTime(2026, 10, 21, 7));
      expect(find.text('BEA Building · 10.00'), findsOneWidget);
      expect(find.text(_s.visitLeaveHome(by)), findsOneWidget);
      expect(tester.widget<TripSection>(find.byType(TripSection)).to.name, 'BEA Building');
      // On the way there is nothing left to say about leaving.
      final to = tester.widget<TripSection>(find.byType(TripSection)).to;
      await day.read(habitsProvider.notifier).startTrip('home>BEA Building', DateTime.now(), to: to);
      await settle(tester);
      expect(find.text(_s.visitLeaveHome(by)), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Got off at City Hall: the steps to the archives, what to do next, and an arrow without them', (tester) async {
      const archives = Place(kind: PlaceKind.other, name: 'National Archives', addrLat: 1.2942, addrLng: 103.8494);
      const from = (name: 'City Hall', exit: 'B', lat: 1.29314, lng: 103.85248);
      final api = FakeApi();
      Future<void> show(({double lat, double lng}) at, {FakeApi? using}) async {
        await applyCondition(tester, _normal);
        GeolocatorPlatform.instance = FakeGeolocator(_normal.location, at: at);
        await tester.pumpWidget(const SizedBox());
        await tester.pumpWidget(ProviderScope(
          retry: noRetry,
          overrides: [apiProvider.overrideWithValue(using ?? api), initialFavoritesProvider.overrideWithValue(fav)],
          child: MaterialApp(theme: buildTheme(Brightness.light), home: const WalkGuidePage(from: from, to: archives)),
        ));
        await settle(tester);
      }

      // Along Stamford Road: the turn that comes next.
      await show((lat: 1.29342, lng: 103.85191));
      expect(find.textContaining(RegExp(r'^Go straight on Canning Rise in \d+ m$')), findsOneWidget);
      expect(find.textContaining(RegExp(r'^Then \d+ m to National Archives$')), findsOneWidget);
      expect(find.textContaining(RegExp(r'^\d min left$')), findsOneWidget);
      expect(find.text('Exit B'), findsOneWidget);
      expect(find.text(_s.oneMapCredit), findsOneWidget);
      // The streets asked for are those of the route: the same wherever the phone is.
      Set<String> tiles() => {
            for (final i in tester.widgetList<Image>(find.byType(Image)))
              if (i.image case final NetworkImage n when n.url.contains('/maps/tiles/')) n.url,
          };
      final asked = tiles();
      expect(asked, isNotEmpty);
      await expectAccessible(tester);
      // At the door.
      await show((lat: 1.2941, lng: 103.8495));
      expect(find.text(_s.walkGuideThere('National Archives')), findsOneWidget);
      // On another road: the straight line. Still on the bus: the plan.
      await show((lat: 1.2915, lng: 103.8510));
      expect(find.text(_s.walkGuideOff), findsOneWidget);
      await show((lat: 1.3521, lng: 103.9448));
      expect(find.text(_s.walkMin(5)), findsOneWidget);
      expect(find.text(_s.walkGuideFrom('395 m', 'City Hall, Exit B')), findsOneWidget);
      expect(tiles(), asked);
      // Wherever the phone was, only the exit and the place were sent, rounded.
      expect(api.walks.toSet(), {(1.2931, 103.8525, 1.2942, 103.8494)});
      // Nothing from the server: the arrow, with what is known on the phone.
      await show((lat: 1.29314, lng: 103.85248), using: OfflineApi());
      expect(find.text(_s.walkGuideOffline), findsOneWidget);
      expect(find.textContaining(RegExp(r'^\d+ m to the (north-)?west$')), findsOneWidget);
      expect(find.text(_s.retry), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
    });

    testWidgets('A full list takes no more stops, and removing the last one brings the usual day back', (tester) async {
      final full = DayPlan(day: dateOnly(tuesdayMorning), kind: DayPlanKind.stops, stops: const [a, b, a, b, a, b, a, b]);
      final box = await open(tester, fav.copyWith(dayPlan: full), tuesdayMorning);
      final nav = Navigator.of(tester.element(find.byType(TodayPage)));
      nav.push(MaterialPageRoute<void>(builder: (_) => StopsPage(day: dateOnly(tuesdayMorning))));
      await settle(tester);
      await tester.scrollUntilVisible(find.text(_s.stopsFull(DayPlan.maxStops)), 300,
          scrollable: find.descendant(of: find.byType(StopsPage), matching: find.byType(Scrollable)).first);
      expect(find.text(_s.dayPlanSearch), findsNothing);
      await box.read(favoritesProvider.notifier).setDayPlan(
          DayPlan(day: dateOnly(tuesdayMorning), kind: DayPlanKind.stops, stops: const [a]));
      await settle(tester);
      await tapOn(tester, find.byTooltip(_s.stopRemove('Customer A')));
      expect(box.read(favoritesProvider).dayPlans, isEmpty);
      nav.pop();
      await settle(tester);
      expect(tripOf(tester), (PlaceKind.home, PlaceKind.work));
      expect(tester.takeException(), isNull);
    });
  });

  group('Flexible worker', () {
    testWidgets('Office on Monday, Wednesday and Friday: home on Tuesday, then the library after all', (tester) async {
      const library = Place(kind: PlaceKind.other, name: 'Library', address: 'x', addrLat: 1.3533, addrLng: 103.9402);
      final flexible = householdFavorites.copyWith(
        places: {
          PlaceKind.home: _home,
          PlaceKind.work: householdFavorites.places[PlaceKind.work]!.copyWith(days: const {1, 3, 5}),
        },
        extraPlaces: const [library],
      );
      final box = await open(tester, flexible, tuesdayMorning);
      expect(find.byType(TripSection), findsNothing);
      expect(find.text(_s.dayPlanRow(_s.dayPlanDayOff)), findsOneWidget);
      await plan(tester, _s.dayPlanHome);
      expect(find.byType(WfhCard), findsOneWidget);
      // A change of mind: the trip to the library, and back from it in the evening.
      await plan(tester, 'Library');
      expect(find.byType(WfhCard), findsNothing);
      expect(tester.widget<TripSection>(find.byType(TripSection)).to.name, 'Library');
      final fav = box.read(favoritesProvider);
      await open(tester, fav, tuesdayEvening, at: (lat: library.lat, lng: library.lng));
      final back = tester.widget<TripSection>(find.byType(TripSection));
      expect((back.from.name, back.to.kind), ('Library', PlaceKind.home));
      // Wednesday is an office day, with nothing to set.
      await open(tester, fav, DateTime(2026, 10, 21, 7));
      expect(tripOf(tester), (PlaceKind.home, PlaceKind.work));
      expect(tester.takeException(), isNull);
    });
  });

  group('Flexible worker, the week ahead', () {
    Finder inSheet(Finder f) => find.descendant(of: find.byType(DayPlanSheet), matching: f);
    Future<void> tapIn(WidgetTester tester, String text) async {
      await tester.ensureVisible(inSheet(find.text(text)));
      await tester.pump();
      await tester.tap(inSheet(find.text(text)));
      await settle(tester);
    }

    testWidgets('Tuesday: home tomorrow and stops on Thursday in one go; each day then follows its plan', (tester) async {
      final box = await open(tester, householdFavorites, tuesdayMorning);
      await tester.tap(find.byType(DayPlanRow));
      await settle(tester);
      await tapIn(tester, 'Wed');
      expect(inSheet(find.text(_s.dayPlanTitleOn('Wednesday'))), findsOneWidget);
      await tapIn(tester, _s.dayPlanHome);
      // The sheet stays, for the next day.
      await tapIn(tester, 'Thu');
      await tapIn(tester, _s.stopsTitle);
      expect(find.text(_s.stopsTitleOn('Thursday')), findsOneWidget);
      final add = find.descendant(of: find.byType(ListTile), matching: find.text('Work'));
      await tester.ensureVisible(add);
      await tester.tap(add);
      await settle(tester);
      await tester.pageBack();
      await settle(tester);
      expect(inSheet(find.text('${_s.stopsTitle} · 1')), findsOneWidget);
      expect(find.bySemanticsLabel(_s.dayPlanChanged('Wed')), findsOneWidget);
      Navigator.of(tester.element(find.byType(DayPlanSheet))).pop();
      await settle(tester);

      // Today is as it was, with a line for tomorrow.
      expect(find.text(_s.dayPlanRow('Work')), findsOneWidget);
      expect(find.text(_s.dayPlanTomorrow(_s.dayPlanHome)), findsOneWidget);
      expect(tripOf(tester), (PlaceKind.home, PlaceKind.work));
      expect(find.byType(StopsCard), findsNothing);

      final fav = box.read(favoritesProvider);
      expect([for (final p in fav.dayPlans) (p.day.day, p.kind)], [(21, DayPlanKind.home), (22, DayPlanKind.stops)]);
      await open(tester, fav, DateTime(2026, 10, 21, 7));
      expect(find.byType(WfhCard), findsOneWidget);
      expect(find.text(_s.dayPlanTomorrow(_s.stopsCount(1))), findsOneWidget);
      final thursday = await open(tester, fav, DateTime(2026, 10, 22, 7));
      expect(find.byType(StopsCard), findsOneWidget);
      // "Done" counts for the day that is on, and leaves the others alone.
      await thursday.read(favoritesProvider.notifier).setStopsDone(1);
      expect(thursday.read(favoritesProvider).dayPlans.single.done, 1);
      expect(tester.takeException(), isNull);
    });

    testWidgets('A day goes back to the usual one, and picking for today closes the sheet', (tester) async {
      final fav = householdFavorites.copyWith(dayPlans: [
        DayPlan(day: DateTime(2026, 10, 21), kind: DayPlanKind.home),
        DayPlan(day: DateTime(2026, 10, 23), kind: DayPlanKind.home),
      ]);
      final box = await open(tester, fav, tuesdayMorning);
      await tester.tap(find.byType(DayPlanRow));
      await settle(tester);
      await tapIn(tester, 'Wed');
      await tapIn(tester, _s.dayPlanUsual);
      expect(box.read(favoritesProvider).dayPlans.single.day.day, 23);
      await tapIn(tester, _s.dayPlanToday);
      await tapIn(tester, _s.dayPlanHome);
      expect(find.byType(DayPlanSheet), findsNothing);
      expect([for (final p in box.read(favoritesProvider).dayPlans) p.day.day], [20, 23]);
      expect(find.byType(WfhCard), findsOneWidget);
    });

    testWidgets('During a night shift "Today" is the shift, and the day that has begun goes by its name', (tester) async {
      final night = householdFavorites.copyWith(places: {
        PlaceKind.home: _home,
        PlaceKind.work: householdFavorites.places[PlaceKind.work]!
            .copyWith(go: const TimeOfDayHM(20, 0), back: const TimeOfDayHM(8, 0)),
      }, dayPlan: DayPlan(day: DateTime(2026, 10, 21), kind: DayPlanKind.home));
      final work = night.places[PlaceKind.work]!;
      final box = await open(tester, night, DateTime(2026, 10, 21, 8), at: (lat: work.lat, lng: work.lng));
      expect(tripOf(tester), (PlaceKind.work, PlaceKind.home));
      expect(find.text(_s.dayPlanOn('Wednesday', _s.dayPlanHome)), findsOneWidget);
      await tester.tap(find.byType(DayPlanRow));
      await settle(tester);
      expect(inSheet(find.text(_s.dayPlanSubNight)), findsOneWidget);
      await tapIn(tester, 'Thu');
      expect(inSheet(find.text(_s.dayPlanSubNightAhead('Thursday'))), findsOneWidget);
      await tapIn(tester, _s.dayPlanToday);
      await tapIn(tester, _s.dayPlanHome);
      // The pick is for the shift that still counts, so it holds at once.
      expect(find.text(_s.dayPlanRow(_s.dayPlanHome)), findsOneWidget);
      expect([for (final p in box.read(favoritesProvider).dayPlans) p.day.day], [20, 21]);
    });
  });

  group('Nurse on rotating shifts', () {
    final sheet = find.byType(DayPlanSheet);
    Future<void> tapText(WidgetTester tester, Finder within, String text) async {
      final f = find.descendant(of: within, matching: find.text(text));
      await tester.ensureVisible(f);
      await tester.pump();
      await tester.tap(f);
      await settle(tester);
    }

    testWidgets('Saves two shifts in Setup, changes one, and removes one', (tester) async {
      await applyCondition(tester, _normal);
      await tester.pumpWidget(pageUnder(_normal, householdFavorites, tuesdayMorning, const SetupPage()));
      await settle(tester);
      final box = containerOf(tester);
      List<(String, String)> shifts() =>
          [for (final x in box.read(favoritesProvider).shifts) (x.name, _s.shiftTimes(x.go.format(), x.back.format()))];
      Future<void> tapPage(String text) async {
        await tester.scrollUntilVisible(find.text(text), 200, scrollable: find.byType(Scrollable).first);
        await tapText(tester, find.byType(SetupPage), text);
      }

      await tapPage(_s.shiftsStart);
      await tapText(tester, find.byType(ShiftSheet), _s.save);
      await tapPage(_s.shiftAdd);
      expect(find.text(_s.shiftNextDay), findsNothing);
      await tester.enterText(find.byType(TextField), '  ');
      await tester.pump();
      expect(tester.widget<FilledButton>(find.descendant(of: find.byType(ShiftSheet), matching: find.byType(FilledButton))).onPressed,
          isNull);
      await tester.enterText(find.byType(TextField), 'PM');
      await tester.pump();
      await tapText(tester, find.byType(ShiftSheet), _s.save);
      expect(shifts(), [('Morning', '06.15 → 15.30'), ('PM', '13.15 → 22.30')]);
      await tapPage('PM');
      await tester.enterText(find.byType(TextField), 'Late');
      await tester.pump();
      await tapText(tester, find.byType(ShiftSheet), _s.save);
      expect(shifts().map((x) => x.$1), ['Morning', 'Late']);
      await tapPage('Morning');
      await tapText(tester, find.byType(ShiftSheet), _s.shiftRemove);
      expect(shifts().map((x) => x.$1), ['Late']);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Saves a pattern once; Today and the planner follow it, and one day is swapped', (tester) async {
      await applyCondition(tester, _normal);
      final nurse = householdFavorites.copyWith(shifts: const [
        Shift(id: 1, name: 'Morning', go: TimeOfDayHM(6, 15), back: TimeOfDayHM(15, 30)),
        Shift(id: 2, name: 'Night', go: TimeOfDayHM(20, 15), back: TimeOfDayHM(8, 0)),
      ]);
      await tester.pumpWidget(pageUnder(_normal, nurse, tuesdayMorning, const SetupPage()));
      await settle(tester);
      final box = containerOf(tester);
      final form = find.byType(PatternSheet);
      Future<void> openPattern(String text) async {
        await tester.scrollUntilVisible(find.text(text), 200, scrollable: find.byType(Scrollable).first);
        await tapText(tester, find.byType(SetupPage), text);
      }

      Finder field(String label) => find.descendant(
          of: form,
          matching: find.byWidgetPredicate((w) => w is DropdownButtonFormField<int> && w.decoration.labelText == label));
      Future<void> choose(String label, String value) async {
        await tester.ensureVisible(field(label));
        await tester.pump();
        await tester.tap(field(label));
        await settle(tester);
        await tester.tap(find.text(value).last);
        await settle(tester);
      }

      await openPattern(_s.patternStart);
      await tapText(tester, form, _s.patternAdd);
      await choose(_s.patternDay(2), 'Night');
      await tapText(tester, form, _s.patternAdd);
      await choose(_s.patternDay(3), _s.dayPlanDayOff);
      await tapText(tester, form, _s.patternAdd);
      await choose(_s.patternToday, _s.patternDay(3));
      // The third day goes: today keeps its day.
      await tester.ensureVisible(find.byTooltip(_s.patternRemoveDay(1)));
      await tester.pump();
      await tester.tap(find.byTooltip(_s.patternRemoveDay(1)));
      await settle(tester);
      await choose(_s.patternToday, _s.patternDay(1));
      await tapText(tester, form, _s.save);
      expect(box.read(favoritesProvider).pattern.days, [2, 0, 0]);
      expect(find.text(_s.patternSub(3, 1)), findsOneWidget);
      // Opened again it shows what was saved; the shift says that it is in use before it goes.
      await openPattern(_s.patternTitle);
      await choose(_s.patternDay(2), 'Morning');
      await tapText(tester, form, _s.save);
      expect(box.read(favoritesProvider).pattern.days, [2, 1, 0]);

      final fav = box.read(favoritesProvider);
      final day = await open(tester, fav, tuesdayMorning);
      expect(find.text(_s.dayPlanRow(_s.shiftAt('Work', 'Night'))), findsOneWidget);
      expect(find.text(_s.dayPlanTomorrow(_s.shiftAt('Work', 'Morning'))), findsOneWidget);
      await tester.tap(find.byType(DayPlanRow));
      await settle(tester);
      expect(find.descendant(of: sheet, matching: find.text(_s.dayPlanUsual)), findsNothing);
      await tapText(tester, sheet, 'Wed');
      await tapText(tester, sheet, _s.dayPlanDayOff);
      expect(planOn(day.read(favoritesProvider), DateTime(2026, 10, 21))?.kind, DayPlanKind.off);
      await tapText(tester, sheet, _s.dayPlanUsual);
      expect(shiftOn(day.read(favoritesProvider), DateTime(2026, 10, 21))?.name, 'Morning');

      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(pageUnder(_normal, fav, tuesdayMorning, const SetupPage()));
      await settle(tester);
      final setup = containerOf(tester);
      await openPattern('Night');
      expect(find.text(_s.shiftInPattern), findsOneWidget);
      await tapText(tester, find.byType(ShiftSheet), _s.shiftRemove);
      expect(setup.read(favoritesProvider).pattern.days, [ShiftPattern.usual, 1, 0]);
      await openPattern('Morning');
      await tapText(tester, find.byType(ShiftSheet), _s.shiftRemove);
      expect(setup.read(favoritesProvider).pattern.days, isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('The quiet switch after a night shift is there only for who has one', (tester) async {
      await applyCondition(tester, _normal);
      Future<ProviderContainer> more(Favorites fav) async {
        await tester.pumpWidget(const SizedBox());
        await tester.pumpWidget(pageUnder(_normal, fav, tuesdayMorning, const AlertsPage()));
        await settle(tester);
        return containerOf(tester);
      }

      await more(householdFavorites);
      expect(find.text(_s.alertRest, skipOffstage: false), findsNothing);
      final box = await more(householdFavorites.copyWith(
          shifts: const [Shift(id: 1, name: 'Night', go: TimeOfDayHM(20, 15), back: TimeOfDayHM(8, 0))]));
      await tester.scrollUntilVisible(find.text(_s.alertRest), 200, scrollable: find.byType(Scrollable).first);
      await tapText(tester, find.byType(AlertsPage), _s.alertRest);
      expect(box.read(favoritesProvider).restQuiet, isFalse);
      expect(Favorites.fromJson(box.read(favoritesProvider).toJson()).restQuiet, isFalse);
    });

    testWidgets('Picks a night for tomorrow and a day off after it; each day follows', (tester) async {
      final nurse = householdFavorites.copyWith(shifts: const [
        Shift(id: 1, name: 'Morning', go: TimeOfDayHM(6, 15), back: TimeOfDayHM(15, 30)),
        Shift(id: 2, name: 'Night', go: TimeOfDayHM(20, 15), back: TimeOfDayHM(8, 0)),
      ]);
      final box = await open(tester, nurse, tuesdayMorning);
      await tester.tap(find.byType(DayPlanRow));
      await settle(tester);
      expect(find.descendant(of: sheet, matching: find.text('Work')), findsNothing, reason: 'a shift instead');
      await tapText(tester, sheet, 'Wed');
      await tapText(tester, sheet, _s.shiftAt('Work', 'Night'));
      expect(find.text(_s.dayPlanSubNightAhead('Wednesday')), findsOneWidget);
      await tapText(tester, sheet, 'Thu');
      await tapText(tester, sheet, _s.dayPlanDayOff);
      await tapText(tester, sheet, _s.dayPlanToday);
      await tapText(tester, sheet, _s.shiftAt('Work', 'Morning'));
      expect(find.text(_s.dayPlanRow(_s.shiftAt('Work', 'Morning'))), findsOneWidget);
      expect(find.text(_s.dayPlanTomorrow(_s.shiftAt('Work', 'Night'))), findsOneWidget);

      final fav = box.read(favoritesProvider);
      final work = fav.places[PlaceKind.work]!;
      await open(tester, fav, DateTime(2026, 10, 21, 19));
      expect(tripOf(tester), (PlaceKind.home, PlaceKind.work));
      await open(tester, fav, DateTime(2026, 10, 22, 7, 45), at: (lat: work.lat, lng: work.lng));
      expect(tripOf(tester), (PlaceKind.work, PlaceKind.home));
      expect(find.text(_s.dayPlanRow(_s.shiftAt('Work', 'Night'))), findsOneWidget);
      expect(find.text(_s.dayPlanOn('Thursday', _s.dayPlanDayOff)), findsOneWidget);
      await open(tester, fav, DateTime(2026, 10, 22, 14), at: (lat: _home.lat, lng: _home.lng));
      expect(find.text(_s.dayPlanRow(_s.dayPlanDayOff)), findsOneWidget);
      expect(find.byType(TripSection), findsNothing);
      expect(find.byType(WfhCard), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('Student', () {
    testWidgets('School is the trip on a school day; on an MOE school holiday a banner replaces it', (tester) async {
      await applyCondition(tester, _normal);
      // Tuesday 10 Nov 2026: a school day.
      await tester.pumpWidget(appUnder(_normal, _student, DateTime(2026, 11, 10, 6, 30)));
      await settle(tester);
      expect(find.byType(TripSection), findsOneWidget);
      expect(find.textContaining('no school today'), findsNothing);

      // Tuesday 24 Nov 2026: Year-end holidays in web/data/school_holidays.json.
      await tester.pumpWidget(
          KeyedSubtree(key: UniqueKey(), child: appUnder(_normal, _student, DateTime(2026, 11, 24, 6, 30))));
      await settle(tester);
      expect(find.textContaining(_s.schoolHolidayToday('Year-end holidays')), findsOneWidget);
      expect(find.byType(TripSection), findsNothing);
      await scrollThrough(tester);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Picks the student card in More: the fares in History are for it', (tester) async {
      await applyCondition(tester, _normal);
      await tester.pumpWidget(appUnder(_normal, _student, tuesdayMorning));
      await settle(tester);
      await _pickFareCard(tester, FareCard.student, before: 182, after: 78);
    });

    testWidgets('A code from a parent: only what is ticked is taken, a wrong code says so', (tester) async {
      await applyCondition(tester, _normal);
      await tester.pumpWidget(pageUnder(_normal, _student, tuesdayMorning, const FamilySharePage()));
      await settle(tester);
      final box = containerOf(tester);
      final field = find.byType(TextField);
      final import = find.widgetWithText(FilledButton, _s.importCode);

      await tester.ensureVisible(field);
      await tester.enterText(field, 'not a code');
      await tester.ensureVisible(import);
      await tester.pump();
      await tester.tap(import);
      await settle(tester);
      expect(find.text(_s.importInvalid), findsOneWidget);
      expect(box.read(favoritesProvider).places.keys, {PlaceKind.home, PlaceKind.school});
      await tester.pump(const Duration(seconds: 5)); // the message goes away
      await settle(tester);

      // The parent shares home, work and school; the student has no work place yet.
      final code = encodeShareCode(
          householdFavorites, const ShareChoice(places: {PlaceKind.home, PlaceKind.work, PlaceKind.school}));
      await tester.ensureVisible(field);
      await tester.enterText(field, code);
      await tester.ensureVisible(import);
      await tester.pump();
      await tester.tap(import);
      await settle(tester);
      expect(find.text(_s.importWhat), findsOneWidget);
      await expectAccessible(tester);
      await tester.tap(find.text(_s.importSelected));
      await settle(tester);
      final places = box.read(favoritesProvider).places;
      expect(places[PlaceKind.work]?.address, '1 RAFFLES PLACE');
      expect(places[PlaceKind.school]?.address, _school.address);
      expect(find.text(_s.importDone), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('Family', () {
    testWidgets('A parent picks what to share; the child keeps their own home unless they tick it', (tester) async {
      // What Copy code puts on the clipboard.
      final copied = <String>[];
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied.add('${(call.arguments as Map)['text']}');
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));

      // The parent's phone: home and school are offered first, work only when picked.
      await applyCondition(tester, _normal);
      await tester.pumpWidget(pageUnder(_normal, householdFavorites, tuesdayMorning, const FamilySharePage()));
      await settle(tester);
      final copy = find.text(_s.copyCode);
      await tester.ensureVisible(copy);
      await tester.pump();
      await tester.tap(copy);
      await settle(tester);
      expect(find.text(_s.codeCopied), findsOneWidget);
      expect(readShareCode(copied.single)!.places.keys.toSet(), {PlaceKind.home, PlaceKind.school});

      final work = find.widgetWithText(FilterChip, _s.placeLabel(PlaceKind.work.name));
      await tester.ensureVisible(work);
      await tester.pump();
      await tester.tap(work);
      await settle(tester);
      await tester.ensureVisible(copy);
      await tester.pump();
      await tester.tap(copy);
      await settle(tester);
      expect(readShareCode(copied.last)!.places.keys.toSet(), {PlaceKind.home, PlaceKind.school, PlaceKind.work});
      // Nothing left to share: no code, and the page says what to do.
      for (final label in [
        _s.placeLabel(PlaceKind.home.name),
        _s.placeLabel(PlaceKind.school.name),
        _s.placeLabel(PlaceKind.work.name),
        _s.shareLinesTimes,
      ]) {
        final chip = find.widgetWithText(FilterChip, label);
        await tester.ensureVisible(chip);
        await tester.pump();
        await tester.tap(chip);
        await settle(tester);
      }
      expect(find.text(_s.shareNothing), findsOneWidget);
      expect(find.text(_s.copyCode), findsNothing);

      // The child's phone: its own home, no school yet. The code offers both.
      const ownHome = Place(
          kind: PlaceKind.home, address: '201 ANG MO KIO AVE 3', postal: '560201', addrLat: 1.36881, addrLng: 103.84457);
      final child = Favorites(places: {PlaceKind.home: ownHome}, onboarded: true);
      await tester.pumpWidget(
          KeyedSubtree(key: UniqueKey(), child: pageUnder(_normal, child, tuesdayMorning, const FamilySharePage())));
      await settle(tester);
      final box = containerOf(tester);
      final field = find.byType(TextField);
      final import = find.widgetWithText(FilledButton, _s.importCode);

      Future<void> openImport() async {
        await tester.ensureVisible(field);
        await tester.enterText(field, copied.first);
        await tester.ensureVisible(import);
        await tester.pump();
        await tester.tap(import);
        await settle(tester);
        expect(find.text(_s.importWhat), findsOneWidget);
      }

      // The home it would replace is said so and is not ticked: importing as offered keeps it.
      await openImport();
      expect(find.textContaining(_s.replacesYours(_s.placeLabel(PlaceKind.home.name).toLowerCase())), findsOneWidget);
      await tester.tap(find.text(_s.importSelected));
      await settle(tester);
      expect(box.read(favoritesProvider).places[PlaceKind.home]?.postal, '560201');
      expect(box.read(favoritesProvider).places[PlaceKind.school]?.address, _school.address);

      // Ticked, the parent's home replaces it.
      await tester.pump(const Duration(seconds: 5)); // the message goes away
      await settle(tester);
      await openImport();
      await tester.tap(find.widgetWithText(CheckboxListTile, _s.placeLabel(PlaceKind.home.name)));
      await settle(tester);
      await tester.tap(find.text(_s.importSelected));
      await settle(tester);
      expect(box.read(favoritesProvider).places[PlaceKind.home]?.postal, '521156');
      expect(tester.takeException(), isNull);
    });
  });

  group('University student', () {
    testWidgets('A server slow to wake up: Today is there at once and fills in when it answers', (tester) async {
      await applyCondition(tester, _normal);
      await tester.pumpWidget(ProviderScope(
        retry: noRetry,
        overrides: [
          toiletsProvider.overrideWith((ref) async => harnessToilets),
          initialFavoritesProvider.overrideWithValue(householdFavorites),
          apiProvider.overrideWithValue(_SlowApi(const Duration(seconds: 50))),
          bundleRepoProvider.overrideWithValue(FileBundles()),
          clockProvider.overrideWith((ref) => Stream.value(tuesdayMorning)),
        ],
        child: const DailyLahApp(),
      ));
      await settle(tester);
      // Nothing has answered yet: the page, the trip and the tabs are usable all the same.
      expect(find.byType(TodayPage), findsOneWidget);
      expect(find.byType(TripSection), findsOneWidget);
      expect(find.textContaining('Thundery', findRichText: true), findsNothing);
      await scrollThrough(tester);
      expect(tester.takeException(), isNull);
      for (var tab = 1; tab < _tabs.length; tab++) {
        containerOf(tester).read(shellTabProvider.notifier).state = tab;
        await settle(tester);
        expect(tester.takeException(), isNull, reason: '${_tabs[tab]} while the server is waking up');
      }

      containerOf(tester).read(shellTabProvider.notifier).state = 0;
      await tester.pump(const Duration(seconds: 55));
      await settle(tester);
      // Back at the top of Today, the forecast for home has arrived.
      for (var i = 0; i < 4; i++) {
        await tester.drag(find.byType(Scrollable).hitTestable().first, const Offset(0, 2000), warnIfMissed: false);
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(find.textContaining('Thundery', findRichText: true), findsWidgets);
      await scrollThrough(tester, times: 2);
      expect(tester.takeException(), isNull);
      // Let the calls still on their way finish before the test ends.
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 60));
    });
  });

  group('Homemaker', () {
    for (final c in const [
      _normal,
      Condition('phone 360x640dp, text 130%', textScale: 1.3, size: Size(360, 640)),
      Condition('foldable landscape 880dp', size: Size(880, 600)),
    ]) {
      testWidgets('Only a home saved, ${c.name}: no commute, Plan a trip, every tab and section opens',
          (tester) async {
        await applyCondition(tester, c);
        await tester.pumpWidget(appUnder(c, _homeOnly, tuesdayMorning));
        await settle(tester);
        final box = containerOf(tester);
        expect(find.byType(TodayPage), findsOneWidget);
        expect(find.byType(TripSection), findsNothing);
        await tester.scrollUntilVisible(find.byType(PlanTripCard), 200,
            scrollable: find.byType(Scrollable).hitTestable().first);
        await expectAccessible(tester);

        for (final section in _nearbySections) {
          box.read(shellTabProvider.notifier).state = 1;
          box.read(nearbySectionProvider.notifier).state = section;
          await settle(tester);
          await scrollThrough(tester, times: 3);
          expect(tester.takeException(), isNull, reason: 'Nearby: $section');
        }
        for (final section in HomePage.sections) {
          box.read(shellTabProvider.notifier).state = 2;
          box.read(homeSectionProvider.notifier).state = section;
          await settle(tester);
          await scrollThrough(tester, times: 3);
          expect(tester.takeException(), isNull, reason: 'Home: $section');
        }
        for (final tab in [3, 4]) {
          box.read(shellTabProvider.notifier).state = tab;
          await settle(tester);
          await expectAccessible(tester);
          await scrollThrough(tester);
          expect(tester.takeException(), isNull, reason: _tabs[tab]);
        }
      });
    }
  });

  group('Homemaker, a day out', () {
    testWidgets('Plans a bus trip on a Saturday, leaves, and checks her bus from Today without the planner',
        (tester) async {
      // Service 10 along Marine Parade Road (web/data/bus_routes.json), six stops.
      const from = Place(kind: PlaceKind.other, name: 'Siglap Sth CC', addrLat: 1.313904, addrLng: 103.931711);
      const to = Place(kind: PlaceKind.other, name: "St. Patrick's Green", addrLat: 1.309281, addrLng: 103.914345);
      await applyCondition(tester, _normal);
      await tester.pumpWidget(appUnder(_normal, householdFavorites, saturdayMorning));
      await settle(tester);
      final box = containerOf(tester);
      final nav = Navigator.of(tester.element(find.byType(TodayPage)));
      nav.push(MaterialPageRoute<void>(builder: (_) => const TripPlannerPage()));
      await settle(tester);
      box.read(goPicksProvider.notifier).state++;
      box.read(goAdhocFromProvider.notifier).state = from;
      box.read(goAdhocDestProvider.notifier).state = to;
      box.read(goFromKeyProvider.notifier).state = 'adhoc';
      box.read(goKeyProvider.notifier).state = 'adhoc';
      await settle(tester);
      final leaving = find.text(_s.imLeaving);
      await Scrollable.ensureVisible(tester.element(leaving), alignment: 0.5);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(leaving);
      await settle(tester);
      expect(box.read(busWatchProvider)?.service, '10', reason: 'her bus is watched from I\'m leaving');

      // Back on Today: the bus is in the trip bar and its board is under the weather.
      nav.pop();
      await settle(tester);
      final bar = find.byType(TripBanner);
      expect(find.descendant(of: bar, matching: find.textContaining(RegExp(r'^10 (in \d+ min|arriving)'))),
          findsOneWidget);
      expect(find.byType(TripBusCard, skipOffstage: false), findsOneWidget);

      // One tap on the bar: the buses again, with no From and To to scroll past.
      await tester.tap(find.descendant(of: bar, matching: find.textContaining("St. Patrick's Green")));
      await settle(tester);
      expect(find.byType(RunningTripPage), findsOneWidget);
      expect(find.byTooltip(_s.busAlertStop), findsOneWidget);
      expect(find.text(_s.swapEnds), findsNothing);

      // Stop timing ends the watch with the trip, and the page closes.
      await tester.tap(find.byTooltip(_s.tripCancel).first);
      await settle(tester);
      expect(box.read(busWatchProvider), isNull);
      expect(find.byType(RunningTripPage), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('Homemaker, a day out from Today', () {
    testWidgets('Taps a saved place on Plan a trip: the planner opens going there, and By MRT draws the route',
        (tester) async {
      await applyCondition(tester, _normal);
      await tester.pumpWidget(appUnder(_normal, householdFavorites, saturdayMorning));
      await settle(tester);
      final box = containerOf(tester);
      final keys = planChipKeys(householdFavorites, saturdayMorning);
      expect(keys, contains('work'));
      final card = find.byType(PlanTripCard);
      await tester.scrollUntilVisible(find.text(_s.whereTo), 300, scrollable: find.byType(Scrollable).first);
      await settle(tester);
      await tester.tap(find.descendant(of: card, matching: find.text('Work')));
      await settle(tester);
      expect(find.byType(TripPlannerPage), findsOneWidget);
      expect(box.read(goKeyProvider), 'work');
      // Bus/MRT is the trip's mode: the train card answers with the pill and the drawn route.
      final mrt = find.text(_s.mrtOption, skipOffstage: false);
      await tester.scrollUntilVisible(mrt, 300, scrollable: find.byType(Scrollable).last);
      await settle(tester);
      expect(find.text(_s.mrtDoorNote, skipOffstage: false), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('Office worker, special days', () {
    testWidgets("New Year's Eve: the closures before leaving, then out past the usual last bus", (tester) async {
      final work = householdFavorites.places[PlaceKind.work]!;
      final atWork = (lat: work.lat, lng: work.lng);
      final box = await open(tester, householdFavorites, DateTime(2026, 12, 31, 18, 5), at: atWork, bundles: SpecialBundles());
      expect(find.text("New Year's Eve"), findsOneWidget);
      expect(find.text('Roads closed 6 PM to 2 AM'), findsOneWidget);
      await tester.ensureVisible(find.text(_s.specialMoreClosures));
      await tester.pump();
      await tester.tap(find.text(_s.specialMoreClosures));
      await settle(tester);
      expect(find.text('Bayfront, Stadium'), findsOneWidget);
      Navigator.of(tester.element(find.byType(SpecialDaySheet))).pop();
      await settle(tester);
      await tester.ensureVisible(find.byTooltip(_s.specialHide));
      await tester.pump();
      await tester.tap(find.byTooltip(_s.specialHide));
      await settle(tester);
      expect(find.byType(SpecialDayCard), findsNothing);

      // 12:20 am, card hidden: the last bus was at 11:52 pm on a usual day, and is not said to be gone.
      await open(tester, box.read(favoritesProvider), DateTime(2027, 1, 1, 0, 20),
          at: atWork, bundles: SpecialBundles(), api: NoBusesApi());
      expect(find.byType(SpecialDayCard), findsNothing);
      expect(find.text(_s.mayRunLaterTonight), findsOneWidget);
      expect(find.textContaining('Gone'), findsNothing);
      await tester.ensureVisible(find.text(_s.specialLateLink("New Year's Eve")));
      await tester.pump();
      await tester.tap(find.text(_s.specialLateLink("New Year's Eve")));
      await settle(tester);
      expect(find.byType(SpecialDaySheet), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('A week with Hari Raya Puasa: the card the day before, on the day, and gone after it', (tester) async {
      await open(tester, householdFavorites, DateTime(2027, 3, 9, 7), bundles: SpecialBundles());
      expect(find.text('Tomorrow: Hari Raya Puasa'), findsOneWidget);
      expect(find.byType(TripSection), findsOneWidget);
      await open(tester, householdFavorites, DateTime(2027, 3, 10, 7), bundles: SpecialBundles());
      expect(find.text('Hari Raya Puasa'), findsOneWidget);
      expect(find.textContaining(_s.holidayNoTrip), findsOneWidget);
      expect(find.byType(TripSection), findsNothing);
      await open(tester, householdFavorites, DateTime(2027, 3, 11, 7), bundles: SpecialBundles());
      expect(find.byType(SpecialDayCard), findsNothing);
    });
  });

  group('Homemaker, at home', () {
    testWidgets('Errands on a day without a commute: the market, the clinic, then home', (tester) async {
      const market = Place(kind: PlaceKind.other, name: 'Market', address: 'x', addrLat: 1.325011, addrLng: 103.95232);
      const clinic = Place(kind: PlaceKind.other, name: 'Clinic', address: 'y', addrLat: 1.3533, addrLng: 103.9402);
      final box = await open(tester,
          _homeOnly.copyWith(dayPlan: DayPlan(
              day: dateOnly(tuesdayMorning), kind: DayPlanKind.stops, stops: const [market, clinic])),
          tuesdayMorning);
      TripSection trip() => tester.widget<TripSection>(find.byType(TripSection));
      expect((trip().from.kind, trip().to.name), (PlaceKind.home, 'Market'));
      for (final done in [_s.stopDone('Market'), _s.stopDone('Clinic')]) {
        await tester.ensureVisible(find.text(done));
        await tester.pump();
        await tester.tap(find.text(done));
        await settle(tester);
      }
      expect(box.read(favoritesProvider).dayPlans.single.done, 2);
      // The phone is not at the clinic any more: the way home starts where it is.
      expect((trip().startsHere, trip().to.kind), (true, PlaceKind.home));
      box.read(phoneHereProvider.notifier).state = (lat: clinic.lat, lng: clinic.lng);
      await settle(tester);
      expect((trip().from.name, trip().to.kind), ('Clinic', PlaceKind.home));
      await expectAccessible(tester);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Looks up where to take old electronics: My home > Recycling, a drop-off and its sheet',
        (tester) async {
      await applyCondition(tester, _normal);
      await tester.pumpWidget(appUnder(_normal, _homeOnly, tuesdayMorning));
      await settle(tester);
      containerOf(tester).read(shellTabProvider.notifier).state = 2;
      await settle(tester);

      // Recycling is no longer a section: it is a row on My home that opens its own page.
      final row = find.widgetWithText(PlaceRow, _s.homeTopic('recycling'));
      await tester.scrollUntilVisible(row, 200, scrollable: find.byType(Scrollable).hitTestable().first);
      await tester.ensureVisible(row);
      await tester.pump();
      await tester.tap(row);
      await settle(tester);
      expect(find.byType(HomeTopicPage), findsOneWidget);
      expect(find.text(_s.ewastePoints), findsOneWidget);
      await expectAccessible(tester);

      // Each drop-off says how far it is and opens its sheet.
      final first = find.descendant(of: find.byType(HomeTopicPage), matching: find.byType(PlaceRow)).first;
      expect(tester.widget<PlaceRow>(first).figureLabel, anyOf('m', 'km'));
      await tester.tap(first);
      await settle(tester);
      expect(find.text(_s.wayWalk), findsWidgets);
      expect(tester.takeException(), isNull);
    });
  });

  group('Homemaker, meals', () {
    testWidgets('Forgot to log lunch: Ate here > Another day puts the meal on the day it was eaten', (tester) async {
      await applyCondition(tester, _normal);
      await tester.pumpWidget(appUnder(_normal, householdFavorites, tuesdayMorning));
      await settle(tester);
      final box = containerOf(tester);
      box.read(shellTabProvider.notifier).state = 1;
      box.read(nearbySectionProvider.notifier).state = 'eat';
      await settle(tester);
      final place = find.byWidgetPredicate((w) => w is PlaceRow && halalIcons.contains(w.icon)).first;
      await tester.ensureVisible(place);
      await tester.pump();
      final name = tester.widget<PlaceRow>(place).title;
      await tester.tap(place);
      await settle(tester);

      // Another day: yesterday, typed (the calendar grid depends on today's date), then the time.
      // The pickers use the phone's clock, as the app does.
      final yesterday = dateOnly(DateTime.now()).subtract(const Duration(days: 1));
      final another = find.text(_s.mealAnotherDay);
      await tester.ensureVisible(another);
      await tester.pump();
      await tester.tap(another);
      await settle(tester);
      expect(find.byType(DatePickerDialog), findsOneWidget);
      await tester.tap(find.byIcon(Icons.edit_outlined));
      await settle(tester);
      String two(int n) => n.toString().padLeft(2, '0');
      await tester.enterText(
          find.descendant(of: find.byType(DatePickerDialog), matching: find.byType(TextField)),
          '${two(yesterday.month)}/${two(yesterday.day)}/${yesterday.year}');
      await tester.tap(find.text('OK'));
      await settle(tester);
      expect(find.byType(TimePickerDialog), findsOneWidget);
      await tester.tap(find.text('OK'));
      await settle(tester);

      final ate = find.text(_s.ateHere);
      await tester.ensureVisible(ate);
      await tester.pump();
      await tester.tap(ate);
      await settle(tester);
      final meal = box.read(habitsProvider).meals.single;
      expect(meal.name, name);
      expect(dateOnly(meal.at), yesterday);
      expect(meal.at.isBefore(DateTime.now()), isTrue);

      box.read(shellTabProvider.notifier).state = 3;
      await settle(tester);
      expect(find.text(name), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('Homemaker, tidying up', () {
    testWidgets('Stops learning habits in More, then deletes what was logged at the end of History', (tester) async {
      await applyCondition(tester, _normal);
      await tester.pumpWidget(appUnder(_normal, householdFavorites, tuesdayMorning));
      await settle(tester);
      final box = containerOf(tester);
      await box.read(habitsProvider.notifier).restore(sampleHabits(tuesdayMorning));
      box.read(shellTabProvider.notifier).state = 4;
      await settle(tester);

      // More > Extras: switching it off deletes nothing by itself.
      await openSettings(tester, 'Extras');
      final habits = await settingRow(tester, _s.learnHabits);
      await tester.tap(habits);
      await settle(tester);
      expect(box.read(favoritesProvider).learnHabits, isFalse);
      expect(box.read(habitsProvider).trips, isNotEmpty);
      await tester.pageBack();
      await settle(tester);
      expect(find.descendant(of: find.byType(MorePage), matching: find.text(_s.deleteHistory), skipOffstage: false), findsNothing);

      // History still lists it, with the way to delete it all at the end.
      box.read(shellTabProvider.notifier).state = 3;
      await settle(tester);
      final link = find.descendant(of: find.byType(HistoryPage), matching: find.text(_s.deleteHistory));
      await tester.scrollUntilVisible(link, 300,
          scrollable: find.descendant(of: find.byType(HistoryPage), matching: find.byType(Scrollable)).first);
      await Scrollable.ensureVisible(tester.element(link), alignment: 0.4);
      await settle(tester);
      await expectAccessible(tester);
      await tester.tap(link);
      await settle(tester);
      await tester.tap(find.text(_s.delete));
      await settle(tester);
      final after = box.read(habitsProvider);
      expect(after.trips, isEmpty);
      expect(after.parkings, isEmpty);
      expect(after.meals, isEmpty);
      expect(tester.takeException(), isNull);
    });
  });

  group('Senior', () {
    const senior = Condition('text 200%, location denied',
        textScale: 2.0, size: Size(360, 640), location: LocationPermission.deniedForever);

    testWidgets('Largest text and no location: every tab can be read and tapped, Plan a trip opens', (tester) async {
      await applyCondition(tester, senior);
      await tester.pumpWidget(appUnder(senior, householdFavorites, tuesdayMorning));
      await settle(tester);
      final box = containerOf(tester);
      for (var tab = 0; tab < _tabs.length; tab++) {
        box.read(shellTabProvider.notifier).state = tab;
        await settle(tester);
        await expectAccessible(tester);
        await scrollThrough(tester);
        await expectAccessible(tester);
        expect(tester.takeException(), isNull, reason: _tabs[tab]);
      }

      box.read(shellTabProvider.notifier).state = 0;
      await settle(tester);
      final plan = find.byType(PlanTripCard);
      await tester.scrollUntilVisible(plan, 200, scrollable: find.byType(Scrollable).hitTestable().first);
      // Clear of the tab bar, which floats over the end of the list.
      await tester.drag(find.byType(Scrollable).hitTestable().first, const Offset(0, -200));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(plan);
      await settle(tester);
      expect(find.byType(TripPlannerPage), findsOneWidget);
      await expectAccessible(tester);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Picks the senior card in More with the largest text: the fares in History are for it',
        (tester) async {
      await applyCondition(tester, senior);
      await tester.pumpWidget(appUnder(senior, householdFavorites, tuesdayMorning));
      await settle(tester);
      await _pickFareCard(tester, FareCard.senior, before: 182, after: 107);
    });

    testWidgets('A lift is out where she gets off: the trip says it, and Today opens the whole list', (tester) async {
      await applyCondition(tester, senior);
      await tester.pumpWidget(appUnder(senior, householdFavorites, tuesdayMorning, liftsOut: sampleLiftsOut));
      await settle(tester);
      final onTrip = find.text(_s.liftOut('Exit B Street level - Concourse'), skipOffstage: false);
      await tester.scrollUntilVisible(onTrip, 300, scrollable: find.byType(Scrollable).first);
      expect(onTrip, findsOneWidget, reason: 'once, though LTA lists it under both lines');

      final row = find.text(_s.liftsOutTitle);
      await tester.scrollUntilVisible(row, 300, scrollable: find.byType(Scrollable).first);
      // Mid-screen, clear of the tab bar that floats over the end of the list.
      await Scrollable.ensureVisible(tester.element(row), alignment: 0.5);
      await tester.pump();
      expect(find.text(_s.liftsOutStations(2)), findsOneWidget);
      await tester.tap(row);
      await settle(tester);
      final sheet = find.byType(LiftsSheet);
      expect(find.descendant(of: sheet, matching: find.text('Ang Mo Kio')), findsOneWidget);
      expect(find.descendant(of: sheet, matching: find.text(_s.liftWhereUnknown)), findsOneWidget);
      await expectAccessible(tester);
      expect(tester.takeException(), isNull);
    });

    testWidgets('A way with changes: the lift is said under the train leg, with its station', (tester) async {
      await applyCondition(tester, senior);
      const ends = (1.35, 103.94, 1.28, 103.85);
      const option = TransitOption([
        TransitLeg(
            kind: LegKind.mrt,
            from: 'mrt:Tampines',
            to: 'mrt:Raffles Place',
            fromName: 'Tampines',
            toName: 'Raffles Place',
            minutes: 24,
            service: 'EWL',
            stops: 12),
      ]);
      await tester.pumpWidget(ProviderScope(
        retry: noRetry,
        overrides: overridesFor(senior, householdFavorites, tuesdayMorning, liftsOut: sampleLiftsOut),
        child: MaterialApp(
          theme: buildTheme(Brightness.light),
          home: Scaffold(
            body: ListView(children: const [TransitOptionsCard(ends: ends, options: [option])]),
          ),
        ),
      ));
      await settle(tester);
      expect(find.text(_s.liftOutAt('Raffles Place', 'Exit B Street level - Concourse'), skipOffstage: false),
          findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Says she needs lifts: Today tells her which station and that ways around it come first', (tester) async {
      await applyCondition(tester, senior);
      await tester.pumpWidget(appUnder(senior, householdFavorites, tuesdayMorning, liftsOut: sampleLiftsOut));
      await settle(tester);
      final banner = find.text(_s.liftBanner(['Raffles Place'], other: true), skipOffstage: false);
      expect(banner, findsNothing);
      final box = containerOf(tester);
      box.read(shellTabProvider.notifier).state = _tabs.indexOf('More');
      await settle(tester);
      await openSettings(tester, 'Extras');
      final tile = await settingRow(tester, _s.needsLifts);
      await expectAccessible(tester);
      await tester.tap(tile);
      await settle(tester);
      expect(box.read(favoritesProvider).needsLifts, isTrue);
      await tester.pageBack();
      await settle(tester);
      box.read(shellTabProvider.notifier).state = _tabs.indexOf('Today');
      await settle(tester);
      await tester.scrollUntilVisible(banner, 300, scrollable: find.byType(Scrollable).hitTestable().first);
      expect(banner, findsOneWidget);
      await expectAccessible(tester);
      expect(tester.takeException(), isNull);
    });

    testWidgets('No lift out: Today and the trip say nothing about lifts', (tester) async {
      await applyCondition(tester, _normal);
      await tester.pumpWidget(appUnder(_normal, householdFavorites, tuesdayMorning));
      await settle(tester);
      expect(containerOf(tester).read(liftsProvider), isEmpty);
      expect(find.text(_s.liftsOutTitle, skipOffstage: false), findsNothing);
      expect(find.byType(LiftOutLine, skipOffstage: false), findsNothing);
    });
  });

  // Findings of the first persona pass, fixed in 2.11.1 (docs/QA.md "Open findings"): kept so they
  // stay fixed. A new finding that cannot be fixed at once goes here with `skip: true` and its ID.
  group('Fixed findings', () {
    testWidgets('QA-01: the tab buttons are at least 48 dp tall and wide', (tester) async {
      const small = Condition('small screen 320dp', size: Size(320, 568));
      await applyCondition(tester, small);
      await tester.pumpWidget(appUnder(small, householdFavorites, tuesdayMorning));
      await settle(tester);
      for (final tab in _tabs) {
        final size = tester.getSize(find.byTooltip(tab));
        expect(size.height, greaterThanOrEqualTo(48), reason: tab);
        expect(size.width, greaterThanOrEqualTo(48), reason: tab);
      }
    });

    testWidgets('QA-02: TalkBack says the name of the selected tab once', (tester) async {
      await applyCondition(tester, _normal);
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(appUnder(_normal, householdFavorites, tuesdayMorning));
      await settle(tester);
      expect(find.bySemanticsLabel('Today\nToday'), findsNothing, reason: 'the selected tab is named twice');
      expect(find.bySemanticsLabel('Today'), findsOneWidget);
      handle.dispose();
    });
  });
}
