// Regression matrix: every screen under every condition in docs/QA.md section 4
// (offline, permission denied, 200% text, dark mode, small screen).
//
// A test fails when a screen throws, overflows (yellow/black stripes), or shows nothing.
// Flutter reports layout overflow as a test failure on its own, so most checks here are
// "render it, scroll through it, expect no exception".
import 'package:dailylah/data.dart';
import 'package:dailylah/l10n.dart';
import 'package:dailylah/logic.dart';
import 'package:dailylah/main.dart';
import 'package:dailylah/models.dart';
import 'package:dailylah/mrt_ride.dart';
import 'package:dailylah/providers.dart';
import 'package:dailylah/trip_nav.dart';
import 'package:dailylah/transit.dart';
import 'package:dailylah/wake_session.dart';
import 'package:dailylah/ui/about.dart';
import 'package:dailylah/ui/address_picker.dart';
import 'package:dailylah/ui/bus_sheet.dart';
import 'package:dailylah/ui/bus_notice.dart';
import 'package:dailylah/ui/history.dart';
import 'package:dailylah/ui/home.dart';
import 'package:dailylah/ui/homes.dart';
import 'package:dailylah/ui/last_ride.dart';
import 'package:dailylah/ui/more.dart';
import 'package:dailylah/ui/more_settings.dart';
import 'package:dailylah/ui/mrt_ride.dart';
import 'package:dailylah/ui/setup.dart';
import 'package:dailylah/ui/special_day.dart';
import 'package:dailylah/ui/stop_picker.dart';
import 'package:dailylah/ui/today.dart';
import 'package:dailylah/ui/toilets.dart';
import 'package:dailylah/ui/day_plan.dart';
import 'package:dailylah/ui/trip.dart';
import 'package:dailylah/ui/wake.dart';
import 'package:dailylah/ui/walk_guide.dart';
import 'package:dailylah/walk.dart';
import 'package:dailylah/ui/theme.dart' show buildTheme;
import 'package:dailylah/ui/widgets.dart' show AlertBanner, MrtStatusPill;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart' show GeolocatorPlatform;
import 'package:flutter_test/flutter_test.dart';

import 'support/harness.dart';

/// Tabs by index in the shell: Today, Nearby, Home, More.
const _tabs = {'Today': 0, 'Nearby': 1, 'Home': 2, 'History': 3, 'More': 4};

const _nearbySections = ['bus', 'eat', 'green', 'park', 'taxi', 'toilet', 'prayer', 'help'];

const _block156 = HdbBlock(
  block: '156',
  street: 'TAMPINES ST 12',
  town: 'TAMPINES',
  yearCompleted: 1983,
  floors: 11,
  lat: 1.35159,
  lng: 103.94503,
  postal: '521156',
);

const _blockWoodlands = HdbBlock(
  block: '1',
  street: 'MARSILING DR',
  town: 'WOODLANDS',
  yearCompleted: 1973,
  floors: 11,
  lat: 1.44062,
  lng: 103.77573,
  postal: '730001',
);

const _archives = Place(kind: PlaceKind.other, name: 'National Archives of Singapore', addrLat: 1.2942, addrLng: 103.8494);
const WalkStart _capitol = (name: 'City Hall', exit: 'B', lat: 1.29314, lng: 103.85248);

/// OneMap knows no way: the arrow.
class _NoRoute extends StatelessWidget {
  const _NoRoute({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      ProviderScope(overrides: [walkRouteProvider.overrideWith((ref, _) async => null)], child: child);
}

/// Woodlands is the office area itself: "In this area", no fare estimate, no best in its lines.
const _shifts = [
  Shift(id: 1, name: 'Morning', go: TimeOfDayHM(6, 15), back: TimeOfDayHM(15, 30)),
  Shift(id: 2, name: 'Night, long weekend', go: TimeOfDayHM(20, 15), back: TimeOfDayHM(8, 0)),
];

final _stops = DayPlan(
  day: dateOnly(tuesdayMorning),
  kind: DayPlanKind.stops,
  done: 1,
  stops: [
    householdFavorites.places[PlaceKind.work]!,
    const Place(kind: PlaceKind.other, name: "Bukit Timah Community Club and Children's Learning Centre", addrLat: 1.33, addrLng: 103.78, visitAt: TimeOfDayHM(10, 30)),
    const Place(kind: PlaceKind.other, name: 'NTUC', addrLat: 1.35, addrLng: 103.94),
  ],
);

final _officeTown = householdFavorites.copyWith(
  wtlArea: 'woodlands',
  compareBlocks: ['1|MARSILING DR', '156|TAMPINES ST 12', '101|ANG MO KIO AVE 3'],
);

/// Pages opened with Navigator.push from the tabs.
final Map<String, Widget Function()> _pages = {
  'Setup (first run, empty)': () => const SetupPage(firstRun: true),
  'Setup (edit, filled)': () => const SetupPage(),
  'Stop picker': () => const StopPickerPage(title: 'Pick a stop near Home'),
  'Stop arrivals': () => const StopArrivalsPage(stop: tampinesInt),
  'Plan a trip': () => const TripPlannerPage(),
  'Plan a trip (Home → Work by bus)': () => const _PlannerWith(from: 'home', to: 'work'),
  'Plan a trip (searched address → Gym)': () => const _PlannerWith(from: 'adhoc', to: 'extra:0'),
  'Plan a trip (no direct bus: ways with changes)': () => const _PlannerWith(
      from: 'adhoc',
      to: 'adhoc',
      dest: Place(
          kind: PlaceKind.other, name: 'ST Engineering Hub', address: 'ST Engineering Hub', addrLat: 1.3917, addrLng: 103.8480)),
  'Address search (shared, no address)': () =>
      AddressPickerPage(title: 'Search', note: const S().sharedNoAddress('Putra Minang Restaurant Bencoolen')),
  'Wake me': () => const WakeMePage(service: '10', alight: fullertonSq),
  'Running trip': () => const _RunningTrip(),
  'Running trip (a faster way offered)': () => const _RunningTrip(
      better: TransitOption([
        TransitLeg(kind: LegKind.walk, from: '', to: '75009', fromName: '', toName: 'Tampines Int', minutes: 1),
        TransitLeg(
            kind: LegKind.bus, from: '75009', to: '03011', fromName: 'Tampines Int', toName: 'Fullerton Sq', service: '12e', minutes: 30),
        TransitLeg(kind: LegKind.walk, from: '03011', to: '', fromName: 'Fullerton Sq', toName: '', minutes: 3),
      ]),
      steps: [
        TripStep(kind: StepKind.walk, from: '', to: '75009', fromName: '', toName: 'Tampines Int', minutes: 4),
        TripStep(
            kind: StepKind.bus,
            from: '75009',
            to: '03011',
            fromName: 'Tampines Int',
            toName: 'Fullerton Sq',
            service: '10',
            stops: 30,
            minutes: 48,
            routeKey: '10|1'),
        TripStep(kind: StepKind.walk, from: '03011', to: '', fromName: 'Fullerton Sq', toName: '', minutes: 3),
      ]),
  'Running trip (step by step)': () => const _RunningTrip(steps: [
        TripStep(kind: StepKind.walk, from: '', to: '75009', fromName: '', toName: 'Tampines Int', minutes: 4),
        TripStep(
            kind: StepKind.bus,
            from: '75009',
            to: '03011',
            fromName: 'Tampines Int',
            toName: 'Fullerton Sq',
            service: '10',
            stops: 30,
            minutes: 48,
            routeKey: '10|1'),
        TripStep(kind: StepKind.walk, from: '03011', to: '', fromName: 'Fullerton Sq', toName: '', minutes: 3),
      ]),
  'Need a toilet? (bus)': () => const _ToiletSheetOnBus(),
  'Block search': () => const BlockSearchPage(),
  'Block page': () => const BlockPage(block: _block156),
  'Compare blocks': () => const ComparePage(),
  'Compare blocks (one block, add another)': () => const ComparePage(),
  'Add a block to compare': () => BlockSearchPage(onPick: (_) {}),
  'Block page (office area in its town)': () => const BlockPage(block: _blockWoodlands),
  'Compare blocks (one in the office area)': () => const ComparePage(),
  'Agent check': () => const AgentCheckPage(),
  'Family share': () => const FamilySharePage(),
  'About': () => const AboutDailyLahPage(),
  'On the train': () => const _OnTheTrain(),
  'Need a toilet? (train)': () => const _OnTheTrain(toilets: true),
  'Taxi': () => TaxiPage(origin: householdFavorites.places[PlaceKind.home]!),
  "Where's my bus": () => const Scaffold(body: WhereBusSheet(stop: tampinesInt, service: '10')),
  'Today: at the office (greeting instead of the trip)': () => const Scaffold(
        body: SingleChildScrollView(child: AtPlaceCard(kind: PlaceKind.work, leaveAt: TimeOfDayHM(18, 0))),
      ),
  'Today: at the office at lunch time': () => const Scaffold(
        body: SingleChildScrollView(
          child: Column(children: [
            AtPlaceCard(
              kind: PlaceKind.work,
              leaveAt: TimeOfDayHM(18, 0),
              lunch: LunchPick(
                  Hawker(id: 'x', name: 'Tampines Round Market & Food Centre', address: '', lat: 1.35, lng: 103.94), 250),
            ),
            LunchCard(),
          ]),
        ),
      ),
  'Change line': () => Scaffold(
        body: MrtLineSheet(
          from: householdFavorites.places[PlaceKind.home]!,
          to: householdFavorites.places[PlaceKind.work]!,
        ),
      ),
  'Day plan': () => const Scaffold(body: DayPlanSheet()),
  'Day plan (be there by a time)': () => const Scaffold(body: DayPlanSheet()),
  'Walk guide': () => const WalkGuidePage(from: _capitol, to: _archives),
  'Walk guide (no route)': () => const _NoRoute(child: WalkGuidePage(from: _capitol, to: _archives)),
  'Day plan (shifts)': () => const Scaffold(body: DayPlanSheet()),
  'Setup (shifts)': () => const SetupPage(),
  'Pattern (shifts)': () => const Scaffold(body: PatternSheet()),
  'Alerts (shifts)': () => const AlertsPage(),
  'Alerts': () => const AlertsPage(),
  'Extras': () => const ExtrasPage(),
  'Shift (shifts)': () => Scaffold(body: ShiftSheet(shift: _shifts.last)),
  'Several stops': () => StopsPage(day: dateOnly(tuesdayMorning)),
  'Several stops: a shorter order': () => Scaffold(body: StopOrderSheet(stops: _stops.stops, order: const [2, 1], saved: 4200)),
  'Several stops (empty)': () => StopsPage(day: dateOnly(tuesdayMorning)),
  'Today: several stops': () => Scaffold(
        body: SingleChildScrollView(
          child: Column(children: [
            const DayPlanRow(),
            StopsCard(plan: _stops, here: true),
            StopsCard(plan: _stops.withDone(3)),
          ]),
        ),
      ),
  'Working from home': () => const Scaffold(body: Column(children: [DayPlanRow(), WfhCard()])),
  // Opp D'Ecosia to Icon@Changi: several nearby stops with a direct bus.
  'Change stop': () => const Scaffold(
        body: StopChoiceSheet(
          from: Place(kind: PlaceKind.other, name: 'Current location', addrLat: 1.30611, addrLng: 103.909529),
          to: Place(kind: PlaceKind.other, name: 'Icon@Changi', addrLat: 1.31724, addrLng: 103.90469),
          toLabel: 'Icon@Changi',
        ),
      ),
};

/// "Need a toilet?" on bus 10 from Tampines Int (toilets from the harness).
class _ToiletSheetOnBus extends ConsumerStatefulWidget {
  const _ToiletSheetOnBus();

  @override
  ConsumerState<_ToiletSheetOnBus> createState() => _ToiletSheetOnBusState();
}

class _ToiletSheetOnBusState extends ConsumerState<_ToiletSheetOnBus> {
  static const _alight = BusStop(code: '96109', name: 'Opp Blk 3012', road: 'Simei St 1', lat: 1.337371, lng: 103.950673);

  @override
  void initState() {
    super.initState();
    Future.microtask(() => ref.read(wakeProvider.notifier).start('10', _alight, null, from: tampinesInt));
  }

  @override
  Widget build(BuildContext context) => const Scaffold(body: ToiletSheet(ride: ToiletRide.bus));
}

/// The board of a trip being timed from Tampines Int to Fullerton, one tap from the trip bar.
class _RunningTrip extends ConsumerStatefulWidget {
  const _RunningTrip({this.steps = const [], this.better});

  /// A faster way offered while waiting.
  final TransitOption? better;

  /// A trip with changes shows its steps.
  final List<TripStep> steps;

  @override
  ConsumerState<_RunningTrip> createState() => _RunningTripState();
}

class _RunningTripState extends ConsumerState<_RunningTrip> {
  @override
  void initState() {
    super.initState();
    Future.microtask(() => ref.read(habitsProvider.notifier).startTrip(
          'Home>Fullerton',
          tuesdayMorning.subtract(const Duration(minutes: 9)),
          to: const Place(kind: PlaceKind.other, name: 'Fullerton', addrLat: 1.285618, addrLng: 103.853422),
          stop: widget.steps.isEmpty ? tampinesInt.code : null,
          steps: widget.steps,
        ).then((_) {
          if (widget.better != null) ref.read(betterWayProvider.notifier).state = widget.better;
        }));
  }

  @override
  Widget build(BuildContext context) => const RunningTripPage();
}

/// "I'm on the train" from Tampines to Raffles Place: the ride page, or its "Need a toilet?" sheet.
class _OnTheTrain extends ConsumerStatefulWidget {
  const _OnTheTrain({this.toilets = false});
  final bool toilets;

  @override
  ConsumerState<_OnTheTrain> createState() => _OnTheTrainState();
}

class _OnTheTrainState extends ConsumerState<_OnTheTrain> {
  @override
  void initState() {
    super.initState();
    Future.microtask(() async {
      final stations = await ref.read(mrtStationsProvider.future);
      final fav = householdFavorites.places;
      final plan = mrtPlan(stations, fav[PlaceKind.home]!, fav[PlaceKind.work]!);
      final ride = plan == null ? null : mrtRide(stations, plan);
      if (ride != null && mounted) await ref.read(rideProvider.notifier).start(ride);
    });
  }

  @override
  Widget build(BuildContext context) =>
      widget.toilets ? const Scaffold(body: ToiletSheet(ride: ToiletRide.train)) : const MrtRidePage();
}

/// The trip planner with both ends already picked, as after a few taps.
class _PlannerWith extends ConsumerStatefulWidget {
  const _PlannerWith({required this.from, required this.to, this.dest});
  final String from;
  final String to;

  /// The searched destination when [to] is 'adhoc'.
  final Place? dest;

  @override
  ConsumerState<_PlannerWith> createState() => _PlannerWithState();
}

class _PlannerWithState extends ConsumerState<_PlannerWith> {
  @override
  void initState() {
    super.initState();
    // After the planner's own start (Here, once the location comes in).
    Future<void>.delayed(const Duration(milliseconds: 600), () {
      if (!mounted) return;
      ref.read(goAdhocFromProvider.notifier).state = const Place(
        kind: PlaceKind.other,
        name: 'Marine Parade Central Hawker Centre And Market',
        address: '84 MARINE PARADE CENTRAL',
        addrLat: 1.3025,
        addrLng: 103.9071,
      );
      if (widget.dest != null) ref.read(goAdhocDestProvider.notifier).state = widget.dest;
      ref.read(goFromKeyProvider.notifier).state = widget.from;
      ref.read(goKeyProvider.notifier).state = widget.to;
    });
  }

  @override
  Widget build(BuildContext context) => const TripPlannerPage();
}

/// Screens with an open finding (docs/QA.md "Open findings"): skipped under the conditions where
/// they fail today, so the finding stays visible in the test run. Remove the entry in the pull
/// request that fixes it.
final Map<String, bool Function(Condition)> _knownIssues = {};

bool _knownIssue(String test, Condition c) => _knownIssues[test]?.call(c) ?? false;

void main() {
  for (final c in conditions) {
    group('[${c.name}]', () {
      // ---------------------------------------------------------------- Today
      for (final (label, now) in [
        ('morning card', tuesdayMorning),
        ('evening card', tuesdayEvening),
        ('weekend card', saturdayMorning),
      ]) {
        testWidgets('Today: $label', (tester) async {
          await applyCondition(tester, c);
          await tester.pumpWidget(appUnder(c, householdFavorites, now));
          await settle(tester);
          expect(find.byType(TodayPage), findsOneWidget);
          await expectAccessible(tester);
          await scrollThrough(tester, accessible: true);
          await expectAccessible(tester);
          expect(tester.takeException(), isNull);
        });
      }

      testWidgets("Today: What's new after an update", (tester) async {
        await applyCondition(tester, c);
        await tester.pumpWidget(ProviderScope(retry: noRetry,
          overrides: [
            ...overridesFor(c, householdFavorites, tuesdayMorning),
            releaseVersionProvider.overrideWithValue('1.6.0'),
          ],
          child: const DailyLahApp(),
        ));
        await settle(tester);
        // At 200% text the hero pushes the card below the first screen, so scroll to it.
        await tester.scrollUntilVisible(find.byType(WhatsNewCard), 200,
            scrollable: find.byType(Scrollable).hitTestable().first);
        expect(find.byType(WhatsNewCard), findsOneWidget);
        await expectAccessible(tester);
        await scrollThrough(tester, accessible: true);
        await expectAccessible(tester);
        expect(tester.takeException(), isNull);
      });

      testWidgets('Today: MRT disruption with Plan B', (tester) async {
        await applyCondition(tester, c);
        await tester.pumpWidget(appUnder(c, householdFavorites, tuesdayMorning, disruptedLine: 'EWL'));
        await settle(tester);
        await expectAccessible(tester);
        await scrollThrough(tester, accessible: true);
        await expectAccessible(tester);
        expect(tester.takeException(), isNull);
      });

      testWidgets('Today: the last way home, and after it has gone', skip: c.offline || !c.cachedBundles, (tester) async {
        await applyCondition(tester, c);
        final work = householdFavorites.places[PlaceKind.work]!;
        GeolocatorPlatform.instance = FakeGeolocator(c.location, at: (lat: work.lat, lng: work.lng));
        for (final (at, api) in [
          (DateTime(2026, 10, 20, 22, 50), FakeApi()),
          (DateTime(2026, 10, 20, 23, 56), NoBusesApi()),
        ]) {
          await tester.pumpWidget(const SizedBox());
          await tester.pumpWidget(appUnder(c, householdFavorites, at, api: api, bundles: NightBundles()));
          await settle(tester);
          await tester.scrollUntilVisible(find.byType(LastRideCard), 200,
              scrollable: find.byType(Scrollable).hitTestable().first);
          await Scrollable.ensureVisible(tester.element(find.byType(LastRideCard)), alignment: 0.5);
          await tester.pump();
          await expectAccessible(tester);
          await scrollThrough(tester, accessible: true);
          expect(tester.takeException(), isNull);
        }
      });

      testWidgets('Today: the special day card and its sheet', skip: c.offline || !c.cachedBundles, (tester) async {
        await applyCondition(tester, c);
        for (final now in [DateTime(2026, 12, 31, 18, 5), DateTime(2027, 2, 5, 19)]) {
          await tester.pumpWidget(const SizedBox());
          await tester.pumpWidget(appUnder(c, householdFavorites, now, bundles: SpecialBundles()));
          await settle(tester);
          final card = find.byType(SpecialDayCard);
          await tester.scrollUntilVisible(card, 200, scrollable: find.byType(Scrollable).hitTestable().first);
          await expectAccessible(tester);
          final more = find.descendant(of: card, matching: find.byType(TextButton));
          await Scrollable.ensureVisible(tester.element(more), alignment: 0.5);
          await tester.pump();
          await expectAccessible(tester);
          await tester.tap(more);
          await settle(tester);
          expect(find.byType(SpecialDaySheet), findsOneWidget);
          await expectAccessible(tester);
          await scrollThrough(tester, times: 4, accessible: true);
          expect(tester.takeException(), isNull);
        }
      });

      testWidgets('Today: a train delay and a diverted bus', skip: c.offline || !c.cachedBundles, (tester) async {
        await applyCondition(tester, c);
        final api = FakeApi()..trainBody = trainNotice([delayMessage, diversionMessage]);
        await tester.pumpWidget(appUnder(c, householdFavorites, tuesdayMorning, api: api));
        await settle(tester);
        final notice = find.text(const S().busSkipsOther(['10'], 2));
        await tester.scrollUntilVisible(notice, 200, scrollable: find.byType(Scrollable).hitTestable().first);
        await Scrollable.ensureVisible(tester.element(notice), alignment: 0.5);
        await tester.pump();
        await expectAccessible(tester);
        await tester.tap(notice);
        await settle(tester);
        expect(find.byType(BusNoticeSheet), findsOneWidget);
        await expectAccessible(tester);
        Navigator.of(tester.element(find.byType(BusNoticeSheet))).pop();
        await settle(tester);
        await scrollThrough(tester, accessible: true);
        expect(tester.takeException(), isNull);
      });

      // ---------------------------------------------------------------- Nearby
      for (final section in _nearbySections) {
        testWidgets('Nearby: $section', (tester) async {
          await applyCondition(tester, c);
          await tester.pumpWidget(appUnder(c, householdFavorites, tuesdayMorning));
          await settle(tester);
          final box = containerOf(tester);
          box.read(shellTabProvider.notifier).state = _tabs['Nearby']!;
          box.read(nearbySectionProvider.notifier).state = section;
          await settle(tester);
          await expectAccessible(tester);
          await scrollThrough(tester, accessible: true);
          await expectAccessible(tester);
          expect(tester.takeException(), isNull);
        });
      }

      // What My home links to on a page of its own.
      for (final topic in HomePage.topics) {
        testWidgets('Home: $topic page', (tester) async {
          await applyCondition(tester, c);
          await tester.pumpWidget(pageUnder(c, householdFavorites, tuesdayMorning, HomeTopicPage(topic: topic)));
          await settle(tester);
          await expectAccessible(tester);
          await scrollThrough(tester, accessible: true);
          expect(tester.takeException(), isNull);
        });
      }

      testWidgets('Nearby: the list of places', (tester) async {
        await applyCondition(tester, c);
        await tester.pumpWidget(appUnder(c, householdFavorites, tuesdayMorning));
        await settle(tester);
        containerOf(tester).read(shellTabProvider.notifier).state = _tabs['Nearby']!;
        await settle(tester);
        await tester.tap(find.byTooltip(const S().nearbyChangePlace));
        await settle(tester);
        expect(find.text(const S().nearbyWhere), findsOneWidget);
        await expectAccessible(tester);
        expect(tester.takeException(), isNull);
      });

      // ---------------------------------------------------------------- Home
      for (final section in HomePage.sections) {
        testWidgets('Home: $section', (tester) async {
          await applyCondition(tester, c);
          await tester.pumpWidget(appUnder(c, householdFavorites, tuesdayMorning));
          await settle(tester);
          final box = containerOf(tester);
          box.read(shellTabProvider.notifier).state = _tabs['Home']!;
          box.read(homeSectionProvider.notifier).state = section;
          await settle(tester);
          await expectAccessible(tester);
          await scrollThrough(tester, accessible: true);
          await expectAccessible(tester);
          expect(tester.takeException(), isNull);
        });
      }

      // ---------------------------------------------------------------- History
      testWidgets('History: export costs', (tester) async {
        await applyCondition(tester, c);
        await tester.pumpWidget(pageUnder(c, householdFavorites, tuesdayMorning, const Scaffold(body: ExportSheet())));
        await settle(tester);
        await expectAccessible(tester);
        await containerOf(tester).read(habitsProvider.notifier).restore(sampleHabits(tuesdayMorning));
        await settle(tester);
        await expectAccessible(tester);
        await scrollThrough(tester, accessible: true);
        expect(tester.takeException(), isNull);
      });

      testWidgets('History', (tester) async {
        await applyCondition(tester, c);
        await tester.pumpWidget(appUnder(c, householdFavorites, tuesdayMorning));
        await settle(tester);
        final box = containerOf(tester);
        await box.read(habitsProvider.notifier).restore(sampleHabits(tuesdayMorning));
        box.read(shellTabProvider.notifier).state = _tabs['History']!;
        await settle(tester);
        expect(find.byType(HistoryPage), findsOneWidget);
        await expectAccessible(tester);
        await scrollThrough(tester, accessible: true);
        await expectAccessible(tester);
        expect(tester.takeException(), isNull);
      });

      testWidgets('History: meal sheet (price, day and time)', (tester) async {
        await applyCondition(tester, c);
        await tester.pumpWidget(appUnder(c, householdFavorites, tuesdayMorning));
        await settle(tester);
        final box = containerOf(tester);
        await box.read(habitsProvider.notifier).restore(Habits(
          meals: [MealLog(hawkerId: 'p:1.35000,103.94000', at: DateTime(2026, 10, 20, 6, 30), name: 'Test Kitchen')],
        ));
        box.read(shellTabProvider.notifier).state = _tabs['History']!;
        await settle(tester);
        // Bring the row clear of the floating tab bar, then open its sheet.
        final row = find.text('Test Kitchen');
        final list = find.byType(Scrollable).hitTestable().first;
        await tester.scrollUntilVisible(row, 150, scrollable: list);
        await Scrollable.ensureVisible(tester.element(row), alignment: 0.4);
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(row);
        await settle(tester);
        expect(find.text(const S().mealChangeTime), findsOneWidget);
        await expectAccessible(tester);
        await scrollThrough(tester, times: 3, accessible: true);
        expect(tester.takeException(), isNull);
      });

      // ---------------------------------------------------------------- More
      testWidgets('More', (tester) async {
        await applyCondition(tester, c);
        await tester.pumpWidget(appUnder(c, householdFavorites, tuesdayMorning));
        await settle(tester);
        containerOf(tester).read(shellTabProvider.notifier).state = _tabs['More']!;
        await settle(tester);
        expect(find.byType(MorePage), findsOneWidget);
        await expectAccessible(tester);
        await scrollThrough(tester, accessible: true);
        await expectAccessible(tester);
        expect(tester.takeException(), isNull);
      });

      testWidgets('Today: the lifts sheet', skip: c.offline || !c.cachedBundles, (tester) async {
        await applyCondition(tester, c);
        await tester.pumpWidget(appUnder(c, householdFavorites, tuesdayMorning, liftsOut: sampleLiftsOut));
        await settle(tester);
        final row = find.text(const S().liftsOutTitle);
        await tester.scrollUntilVisible(row, 200, scrollable: find.byType(Scrollable).hitTestable().first);
        await tester.ensureVisible(row);
        await tester.pump();
        await expectAccessible(tester);
        await tester.tap(row);
        await settle(tester);
        expect(find.byType(LiftsSheet), findsOneWidget);
        await expectAccessible(tester);
        await scrollThrough(tester, times: 2, accessible: true);
        expect(tester.takeException(), isNull);
      });

      testWidgets('A trip with a lift out, for a rider who needs lifts', skip: c.offline || !c.cachedBundles, (tester) async {
        TransitOption way(String service, String from) => TransitOption([
              TransitLeg(
                  kind: LegKind.mrt,
                  from: 'mrt:$from',
                  to: 'mrt:City Hall',
                  fromName: from,
                  toName: 'City Hall',
                  minutes: 24,
                  service: service,
                  stops: 9),
            ]);
        await applyCondition(tester, c);
        await tester.pumpWidget(ProviderScope(
          retry: noRetry,
          overrides:
              overridesFor(c, householdFavorites.copyWith(needsLifts: true), tuesdayMorning, liftsOut: sampleLiftsOut),
          child: MaterialApp(
            theme: buildTheme(Brightness.light),
            darkTheme: buildTheme(Brightness.dark),
            home: Scaffold(
              body: ListView(children: [
                AlertBanner(
                    icon: Icons.elevator_outlined,
                    text: const S().liftBanner(const ['Ang Mo Kio', 'Raffles Place'], other: false)),
                TransitOptionsCard(
                    ends: const (1.35, 103.94, 1.28, 103.85),
                    options: [way('EWL', 'Tampines'), way('NSL', 'Ang Mo Kio')]),
              ]),
            ),
          ),
        ));
        await settle(tester);
        await expectAccessible(tester);
        expect(find.text(const S().liftNoneOut, skipOffstage: false), findsOneWidget);
        expect(find.text(const S().liftNoteTitle(['Ang Mo Kio']), skipOffstage: false), findsOneWidget);
        await scrollThrough(tester, times: 2, accessible: true);
        expect(tester.takeException(), isNull);
      });

      testWidgets('More: the fare card sheet', (tester) async {
        await applyCondition(tester, c);
        await tester.pumpWidget(appUnder(c, householdFavorites, tuesdayMorning));
        await settle(tester);
        containerOf(tester).read(shellTabProvider.notifier).state = _tabs['More']!;
        await settle(tester);
        await openSettings(tester, 'Extras');
        final tile = await settingRow(tester, const S().fareCardTitle);
        await tester.tap(tile);
        await settle(tester);
        expect(find.text(const S().fareCardAsk), findsOneWidget);
        await expectAccessible(tester);
        expect(tester.takeException(), isNull);
      });

      testWidgets('Extras with the longest values, and More with its longest lines', (tester) async {
        await applyCondition(tester, c);
        final fav = householdFavorites.copyWith(fareCard: FareCard.senior, evPlug: 'CHAdeMO', alertLimit: 0);
        for (final page in const <Widget>[ExtrasPage(), AlertsPage(), MorePage()]) {
          await tester.pumpWidget(const SizedBox());
          await tester.pumpWidget(pageUnder(c, fav, tuesdayMorning, page));
          await settle(tester);
          await scrollThrough(tester, times: 3, accessible: true);
          expect(tester.takeException(), isNull, reason: '$page');
        }
      });

      testWidgets('More: the daily limit sheet', (tester) async {
        await applyCondition(tester, c);
        await tester.pumpWidget(appUnder(c, householdFavorites, tuesdayMorning));
        await settle(tester);
        containerOf(tester).read(shellTabProvider.notifier).state = _tabs['More']!;
        await settle(tester);
        await openSettings(tester, 'Alerts');
        final tile = await settingRow(tester, const S().alertLimitTitle);
        await tester.tap(tile);
        await settle(tester);
        expect(find.text(const S().alertLimitAsk), findsOneWidget);
        await expectAccessible(tester);
        expect(tester.takeException(), isNull);
      });

      // ---------------------------------------------------------------- pushed pages
      for (final entry in _pages.entries) {
        testWidgets('Page: ${entry.key}', skip: _knownIssue('Page: ${entry.key}', c), (tester) async {
          await applyCondition(tester, c);
          final fav = entry.key.contains('empty')
              ? const Favorites()
              : entry.key.contains('(shifts)')
                  ? householdFavorites.copyWith(
                      shifts: _shifts,
                      pattern: const ShiftPattern(days: [1, 1, 2, 2, 0, -1]),
                      dayPlan: DayPlan(day: dateOnly(tuesdayMorning), kind: DayPlanKind.office, shift: 2))
              : entry.key == 'Day plan'
                  ? householdFavorites.copyWith(dayPlans: [
                      for (var d = 20; d <= 26; d++) DayPlan(day: DateTime(2026, 10, d), kind: DayPlanKind.home),
                    ])
              : entry.key == 'Day plan (be there by a time)'
                  ? householdFavorites.copyWith(
                      dayPlan: DayPlan(
                          day: dateOnly(tuesdayMorning),
                          kind: DayPlanKind.place,
                          place: _archives.withVisit(const TimeOfDayHM(14, 0))))
              : entry.key == 'Several stops'
                  ? householdFavorites.copyWith(dayPlan: _stops)
                  : entry.key.contains('office area')
                  ? _officeTown
                  : entry.key.contains('one block')
                      ? householdFavorites.copyWith(compareBlocks: ['156|TAMPINES ST 12'], recentBlocks: ['101|ANG MO KIO AVE 3'])
                      : householdFavorites;
          await tester.pumpWidget(pageUnder(c, fav, tuesdayMorning, entry.value()));
          await settle(tester);
          // The block page runs long (commute and the town board): scroll to its end.
          await expectAccessible(tester);
          // A ride must be running, or these two pages are empty and prove nothing.
          if (entry.key.contains('train') && c.cachedBundles) {
            expect(containerOf(tester).read(rideProvider), isNotNull, reason: 'no ride was started');
          }
          await scrollThrough(tester, times: entry.key.startsWith('Block page') ? 30 : 8, accessible: true);
          await expectAccessible(tester);
          expect(tester.takeException(), isNull);
        });
      }
    });
  }

  // ------------------------------------------------------------------ no connection
  for (final c in const [
    Condition('offline', offline: true),
    Condition('offline, dark', offline: true, dark: true),
    Condition('offline, text 200%', offline: true, textScale: 2, size: Size(320, 640)),
  ]) {
    testWidgets('${c.name}: live data on Today is labelled with when it was last updated', (tester) async {
      await applyCondition(tester, c);
      await seedLiveCache(DateTime(2026, 10, 20, 6, 48));
      await tester.pumpWidget(appUnder(c, householdFavorites, tuesdayMorning));
      await settle(tester);
      const label = 'No connection · updated 6:48 AM';
      expect(find.text(label), findsWidgets);
      await expectAccessible(tester);
      final list = find.byType(Scrollable).hitTestable().first;
      final pill = find.text(const S().mrtAllRunning(trainLines.length));
      await tester.scrollUntilVisible(pill, 250, scrollable: list);
      expect(tester.widget<MrtStatusPill>(find.ancestor(of: pill, matching: find.byType(MrtStatusPill))).old, isTrue);
      expect(find.text(label), findsWidgets);
      await scrollThrough(tester, accessible: true);
      expect(tester.takeException(), isNull);
    });
  }

  for (final c in const [
    Condition('dark', dark: true),
    Condition('text 200%', textScale: 2, size: Size(320, 640)),
  ]) {
    testWidgets('${c.name}: the crowd ahead on the way home', (tester) async {
      await applyCondition(tester, c);
      final api = FakeApi()
        ..crowdForecast = crowdForecastFor(tuesdayEvening, ['EW14', 'NS26'], {'19:00': 'm', '19:30': 'h'});
      await tester.pumpWidget(appUnder(c, householdFavorites, tuesdayEvening, api: api));
      await settle(tester);
      containerOf(tester).read(usePlannedTripProvider.notifier).state = true;
      await settle(tester);
      await tester.scrollUntilVisible(find.text(const S().quieterFrom('8:00 PM')), 250,
          scrollable: find.byType(Scrollable).hitTestable().first);
      await expectAccessible(tester);
      expect(tester.takeException(), isNull);
    });
  }
}
