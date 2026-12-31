import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../background.dart';
import '../data.dart';
import '../l10n.dart';
import '../last_ride.dart' show TrainTimes;
import '../logic.dart';
import '../models.dart';
import '../notices.dart';
import '../providers.dart';
import 'bus_sheet.dart';
import 'day_plan.dart';
import 'live_age.dart';
import 'place_sheet.dart';
import 'special_day.dart';
import 'stop_picker.dart';
import 'theme.dart';
import 'visit_plan.dart';
import 'trip.dart';
import 'widgets.dart';

/// Today: morning card before 14:00, evening card after.
/// Opens Nearby on Eat (for where the phone is, as Nearby starts on Here).
void openNearbyEat(WidgetRef ref) {
  ref.read(nearbySectionProvider.notifier).state = 'eat';
  ref.read(shellTabProvider.notifier).state = 1;
}

/// Today at lunch time on a work or school day, away from the office: one line and a way to Nearby > Eat.
class LunchCard extends ConsumerWidget {
  const LunchCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(stringsProvider);
    final t = Theme.of(context).textTheme;
    return Panel(
      child: ListTile(
        leading: const Icon(Icons.restaurant_outlined),
        title: Text(s.lunchCardTitle, style: t.titleSmall),
        subtitle: Text(s.lunchCardSub),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => openNearbyEat(ref),
      ),
    );
  }
}

/// Today's card when the phone is at the office, the school or back home ([restingAt]): a
/// greeting in place of the trip, with a way to see the trip anyway.
class AtPlaceCard extends ConsumerWidget {
  const AtPlaceCard({super.key, required this.kind, required this.leaveAt, this.lunch, this.name});
  final PlaceKind kind;

  /// The name of today's planned place when it is not Home, Work or School.
  final String? name;

  /// The usual time to leave work or school.
  final TimeOfDayHM leaveAt;

  /// At lunch time, a hawker centre near here that is open (lunch suggestion switched on).
  final LunchPick? lunch;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(stringsProvider);
    final t = Theme.of(context).textTheme;
    return Panel(
      color: DL.mint,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(switch (kind) {
                  PlaceKind.home => Icons.weekend_outlined,
                  PlaceKind.school => Icons.school_outlined,
                  PlaceKind.other => Icons.place_outlined,
                  _ => Icons.work_outline,
                }, color: DL.ink),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(name == null ? s.atPlaceTitle(kind.name) : s.atPlaceNamed(name!),
                          style: t.titleMedium?.copyWith(color: DL.ink)),
                      const SizedBox(height: 2),
                      Text(s.atPlaceSub(name == null ? kind.name : 'work', leaveAt.format()),
                          style: t.bodyMedium?.copyWith(color: DL.ink)),
                      if (lunch case final l?) ...[
                        const SizedBox(height: 8),
                        Text(s.lunchNear(l.hawker.name, s.metres(l.metres)),
                            style: t.bodyMedium?.copyWith(color: DL.ink, fontWeight: FontWeight.w700)),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: Wrap(
                alignment: WrapAlignment.end,
                children: [
                  if (lunch != null)
                    TextButton(
                      style: TextButton.styleFrom(foregroundColor: DL.ink, minimumSize: const Size(48, 48)),
                      onPressed: () => openNearbyEat(ref),
                      child: Text(s.lunchWhereToEat),
                    ),
                  TextButton(
                    style: TextButton.styleFrom(foregroundColor: DL.ink, minimumSize: const Size(48, 48)),
                    onPressed: () => ref.read(showTripAnywayProvider.notifier).state = true,
                    child: Text(s.showTripAnyway),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Why Today shows the trip from the phone's position, with a way back to the planned trip.
class _FromHereLine extends ConsumerWidget {
  const _FromHereLine({required this.text, this.action});
  final String text;
  final String? action;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 4),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        children: [
          Text(text, style: t.bodyMedium?.copyWith(color: DL.muted(context))),
          if (action != null)
            TextButton(
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: () => ref.read(usePlannedTripProvider.notifier).state = true,
              child: Text(action!),
            ),
        ],
      ),
    );
  }
}

class TodayPage extends ConsumerWidget {
  const TodayPage({super.key, this.controller});

  /// Main list scroll, owned by the shell (tap the tab again to go to the top).
  final ScrollController? controller;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(stringsProvider);
    final fav = ref.watch(favoritesProvider);
    final kind = ref.watch(cardKindProvider);
    final clock = ref.watch(clockProvider).value ?? DateTime.now();
    // Out after midnight: still the evening before, until the rider is home.
    final now = ref.watch(todayMomentProvider);
    final lateOut = now.day != clock.day;
    // Public holidays switch off work and school trips; MOE school holidays only the school trip.
    final off = ref.watch(daysOffProvider);
    // The day's trip follows the plan for today (the office, another place, or none at home).
    final ends = dayEnds(kind, fav, now, off);
    final origin = ends.from;
    final spent = ends.spent;
    final wfh = workingFromHome(fav, now);
    final usual = commutePlace(fav, now);
    final publicHoliday = usual == null ? null : off.publicOn(now);
    final schoolHoliday =
        publicHoliday == null && usual?.kind == PlaceKind.school ? schoolHolidayOn(off.school, now) : null;
    final dest = ends.to;
    final commute = ends.to != null;
    // Already at the office (or today's place) or back home: a greeting instead of bus times and I'm leaving.
    final phoneAt = ref.watch(phoneAtProvider);
    final resting = ref.watch(showTripAnywayProvider)
        ? null
        : restingPlace(kind, fav, now, at: phoneAt, here: ref.watch(phoneHereProvider), off: off);
    // Several stops today: at the next one its card says so, instead of the greeting.
    final stops = dayStops(fav, now);
    final atStop = stops != null && stops.done < stops.stops.length && resting != null;
    // Lunch (switched on in More > Alerts): at the office, an open hawker centre near it inside the
    // greeting; elsewhere a card that opens Nearby > Eat, since Today does not know where that is.
    // In the evening, away from home and from today's place: the way home from where the phone is.
    final here = ref.watch(phoneHereProvider);
    final home = fav.places[PlaceKind.home];
    final fromHere = here != null &&
        home != null &&
        !ref.watch(usePlannedTripProvider) &&
        // A trip being timed keeps its own card and board: no new plan from a moving position.
        ref.watch(habitsProvider.select((h) => h.tripStart == null)) &&
        homeFromHere(kind, fav, now, at: phoneAt, here: here, off: off);
    final herePlace =
        fromHere ? Place(kind: PlaceKind.other, name: s.hereNow, addrLat: here.lat, addrLng: here.lng) : null;
    final lunchSpot = lunchCardDue(now, fav.lunchAt) ? lunchPlace(fav, now, off) : null;
    final lunchHere = lunchSpot == null || atStop || resting?.kind != lunchSpot.kind
        ? null
        : lunchPick(ref.watch(hawkersProvider).value ?? const [], fav.hawkers, lunchSpot.lat, lunchSpot.lng,
            dateOnly(now));
    final alerts = ref.watch(todayAlertsProvider);
    final t = Theme.of(context).textTheme;

    // Keep the home screen widget in sync with what the card shows.
    ref.listen(widgetDataProvider, (_, next) {
      if (next.isNotEmpty) updateWidget(next);
    });

    Future<void> refresh() async {
      ref.invalidate(forecastProvider);
      ref.invalidate(trainAlertsProvider);
      ref.invalidate(busArrivalBodyProvider);
      ref.invalidate(crowdShareProvider);
      ref.invalidate(wbgtProvider);
      ref.invalidate(lightningProvider);
      ref.invalidate(rainfallProvider);
      ref.invalidate(uvProvider);
      ref.invalidate(psiProvider);
      ref.invalidate(pm25Provider);
      ref.invalidate(carparkBodyProvider);
      ref.invalidate(taxiProvider);
      ref.invalidate(parkingLiveProvider);
      ref.invalidate(tripExtrasProvider);
      ref.invalidate(incidentsProvider);
      // Facts of a special day can change on the day itself: look for a new file.
      ref.read(bundleRepoProvider).refresh();
      ref.invalidate(specialDaysProvider);
      ref.invalidate(holidaysProvider);
      await ref.read(forecastProvider.future).catchError((_) => <String, dynamic>{});
    }

    // The trip's mode belongs to the end that is not home; a planned place has the planner's key.
    final savedTrip = stops == null && spent != null && spent.kind != PlaceKind.other;
    final modeKey = spent == null || origin == null || dest == null
        ? null
        : (savedTrip ? spent.kind.name : plannedModeKey(origin, dest));
    final tripMode = spent == null ? null : ref.watch(modeOverrideProvider)[modeKey] ?? spent.mode;

    // A trip with a time to be there, more than an hour before leaving: its cards are about then, not now.
    // Not once the rider has left for it.
    final leavesAt = dest == null || ref.watch(habitsProvider.select((h) => h.tripStart != null)) ? null : leavesLater(watchVisits(ref, todayPlan(fav, now)), dest, clock);

    // Under the weather: the board of a trip being timed (any day), or the planner card naming a
    // destination picked but not left for. The commute card is not shown twice.
    final habits = ref.watch(habitsProvider);
    final commuteCard = commute && origin != null && dest != null && resting == null;
    // A trip already left for is not offered again until a new pick in the planner.
    final plannedKey =
        ref.watch(goLeftForProvider) == ref.watch(goPicksProvider) ? null : ref.watch(goKeyProvider);
    final tripSlot = todayTripSlot(
      h: habits,
      commuteShown: commuteCard,
      commuteRoute: commuteCard ? dayRouteKey(s, origin, dest) : null,
      plannedKey: plannedKey,
    );
    final tripStop = ref.watch(busStopsByCodeProvider)[habits.tripStop];
    final planned = tripSlot != TodayTripSlot.planned
        ? null
        : plannerPlace(plannedKey, fav,
            here: ref.watch(goFromHereProvider), adhoc: ref.watch(goAdhocDestProvider));

    // The special day card; one that was closed stays closed, and the banner says its part again.
    final special = ref.watch(specialCardsProvider).firstOrNull;
    final showSpecial = special != null && !fav.hiddenDays.contains(special.id);
    final specialCard = !showSpecial
        ? null
        : FullWidth(
            child: SpecialDayCard(card: special, noTrip: publicHoliday != null && !commute && !lateOut, trip: commute));

    final dests = <Widget>[
      // What's new and the alerts span both columns on a wide window; the cards share them.
      if (whatsNewDue(fav, ref.watch(releaseVersionProvider))) const FullWidth(child: WhatsNewCard()),
      // Rain is the weather card's to say (it shows whenever there is an origin), so no banner repeats it.
      for (final a in alerts)
        if (a.kind != AlertKind.rain || origin == null)
          FullWidth(child: AlertBanner(icon: _alertIcon(a.kind), text: a.text)),
      const FullWidth(child: DayPlanRow()),
      if (stops != null) StopsCard(plan: stops, here: atStop),
      // Not once the rider has left for it: "Leave now" would be wrong on the way.
      if (dayVisit(fav, now) != null &&
          kind == CardKind.morning &&
          resting == null &&
          !(habits.tripStart != null && origin != null && dest != null && habits.tripRoute == dayRouteKey(s, origin, dest)))
        VisitPlanCard(plan: todayPlan(fav, now)!, onToday: true),
      // "No work or school trip today" only while there is none: a plan for today overrides the holiday.
      if (publicHoliday != null && !commute && !lateOut && !(showSpecial && special.holidays.isNotEmpty))
        FullWidth(
          child: AlertBanner(
              icon: Icons.celebration_outlined, tone: AlertTone.info, text: s.publicHolidayToday(publicHoliday.name)),
        ),
      if (schoolHoliday != null && !commute && !lateOut)
        FullWidth(
          child: AlertBanner(
              icon: Icons.beach_access_outlined, tone: AlertTone.info, text: s.schoolHolidayToday(schoolHoliday.name)),
        ),
      // After midnight the way home comes first.
      if (specialCard != null && !lateOut) specialCard,
      // The readings are for where the shown trip starts: the phone's position on the way home from here.
      if ((herePlace ?? origin) case final start?) _WeatherTiles(origin: start),
      if (tripSlot == TodayTripSlot.running && tripStop != null && habits.tripTo != null)
        TripBusCard(
          stop: tripStop,
          fromKey: null,
          to: habits.tripTo!,
          toLabel: placeTitle(s.placeLabel, habits.tripTo!),
          walkCard: false,
        ),
      if (planned != null) PlanTripCard(toName: placeTitle(s.placeLabel, planned)),
      if (lunchHere == null && lunchSpot != null && phoneAt != PlaceKind.home) const LunchCard(),
      if (herePlace != null)
        FullWidth(
          child: _FromHereLine(
            // A school may be a child's: it is never named as where the rider is (or is not).
            text: spent == null || spent.kind == PlaceKind.school
                ? s.homeFromHere
                : s.homeFromHereWhy(placeTitle(s.placeLabel, spent)),
            action: spent == null || spent.kind == PlaceKind.school
                ? null
                : s.usePlannedTrip(placeTitle(s.placeLabel, spent)),
          ),
        ),
      if (herePlace != null && home != null)
        FullWidth(
          child: TripSection(
            // The phone's position: never sent (startsHere), and not a saved place to edit.
            fromKey: null,
            from: herePlace,
            fromLabel: s.hereNow,
            startsHere: true,
            to: home,
            modeKey: plannedModeKey(herePlace, home),
            modePlace: home,
            weatherAbove: true,
          ),
        )
      else if (commute && origin != null && dest != null && resting != null && !atStop)
        AtPlaceCard(
          kind: resting.kind,
          name: resting.kind == PlaceKind.other ? placeTitle(s.placeLabel, resting) : null,
          leaveAt: commuteTimes(fav, now).$2,
          lunch: lunchHere,
        )
      else if (commute && origin != null && dest != null && !atStop)
        // Across both columns on a wide window: the trip splits its own cards (bus | MRT).
        FullWidth(
          child: TripSection(
          // The daily trip keeps its History key ("home>work"); a planned place is a planned trip.
          commute: savedTrip,
          fromKey: origin.kind == PlaceKind.other ? null : origin.kind.name,
          from: origin,
          to: dest,
          modeKey: modeKey!,
          modePlace: spent!,
          weatherAbove: true,
          leavesAt: leavesAt,
          ),
        )
      else if (wfh)
        const WfhCard(),
      if (specialCard != null && lateOut) specialCard,
      if (resting == null && (!commute || (tripMode ?? TravelMode.transit) == TravelMode.transit))
        _MrtCard(
          showCrowd: kind == CardKind.evening,
          trip: leavesAt != null
              ? null
              : herePlace != null && home != null
                  ? (herePlace, home)
                  : origin != null && dest != null
                      ? (origin, dest)
                      : null,
        ),
      if (!commute && fav.places[PlaceKind.home] != null) _WeekendCard(home: fav.places[PlaceKind.home]!),
      // One card like the others: on a wide window it fills the shorter column under the trip.
      if (planned == null) const PlanTripCard(),
      if (fav.carparks.isNotEmpty) const _SavedParking(),
      const FullWidth(child: SizedBox(height: 8)),
      FullWidth(child: Text(s.pullToRefresh, style: t.bodySmall, textAlign: TextAlign.center)),
    ];

    return Scaffold(
      body: RefreshIndicator(
        onRefresh: refresh,
        edgeOffset: 80,
        child: ListView(
          controller: controller,
          padding: EdgeInsets.only(bottom: navClearance(context)),
          children: [
            HeroHeader(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${!commute || dest == null ? s.todayLabel : kind == CardKind.morning ? s.headingTo(placeTitle(s.placeLabel, dest)) : s.headingHome} · ${_dateLabel(clock)}',
                          style: t.labelMedium?.copyWith(color: t.bodySmall?.color),
                        ),
                      ),
                      const SizedBox(width: 8),
                      StickerIconButton(
                        tooltip: s.checkBuses,
                        icon: Icons.search,
                        onPressed: () => _searchStop(context, s),
                      ),
                    ],
                  ),
                  Text(s.greeting(now.hour), style: t.displayLarge),
                  const SizedBox(height: 18),
                  if (herePlace != null && home != null)
                    // The way home from here: the weather where the phone is and at home.
                    _HeroWeather(
                      origin: herePlace,
                      dest: home,
                      kind: kind,
                      tripMode: ref.watch(modeOverrideProvider)[plannedModeKey(herePlace, home)] ?? home.mode,
                    )
                  else if (origin != null)
                    _HeroWeather(
                      origin: origin,
                      dest: dest,
                      kind: kind,
                      // The rain tip for the trip's mode, while the trip shows below.
                      tripMode: commute && dest != null && resting == null ? tripMode : null,
                      leavesAt: leavesAt,
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
              child: CardColumns(children: dests),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _searchStop(BuildContext context, S s) async {
    final stop = await Navigator.of(context).push<BusStop>(
      MaterialPageRoute(builder: (_) => StopPickerPage(title: s.checkBuses)),
    );
    if (stop != null && context.mounted) {
      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => StopArrivalsPage(stop: stop)));
    }
  }
}

String _dateLabel(DateTime d) {
  const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return '${days[d.weekday - 1]}, ${d.day} ${months[d.month - 1]}';
}

IconData _alertIcon(AlertKind k) => switch (k) {
      AlertKind.rain => Icons.umbrella,
      AlertKind.mrt => Icons.train_outlined,
      AlertKind.hawker => Icons.storefront_outlined,
      AlertKind.dengue => Icons.bug_report_outlined,
      AlertKind.heat => Icons.thermostat,
      AlertKind.lightning => Icons.bolt,
      AlertKind.haze => Icons.masks_outlined,
    };

/// Weather for the trip, set in large type inside the hero.
class _HeroWeather extends ConsumerWidget {
  const _HeroWeather({required this.origin, required this.kind, this.dest, this.tripMode, this.leavesAt});

  /// When the trip leaves, while that is later than this forecast is for ([leavesLater]).
  final DateTime? leavesAt;
  final Place origin;

  /// Where the shown trip goes (null: no trip today).
  final Place? dest;
  final CardKind kind;

  /// The mode of the trip shown under the card, for its rain tip; null when no trip shows.
  final TravelMode? tripMode;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(stringsProvider);
    final destPlace = dest;
    final body = ref.watch(forecastProvider);
    final t = Theme.of(context).textTheme;
    final dim = t.bodyMedium;

    // Everything about rain is said here once: the forecast at both ends, what the gauge near
    // the start reads now, and the tip for the trip's mode.
    final gauge = ref.watch(rainfallProvider).value;
    final mm = gauge == null ? 0.0 : (rainfallNear(gauge, origin.lat, origin.lng)?.$2 ?? 0.0);
    String? tipFor(bool rainy) => !rainy || tripMode == null || leavesAt != null
        ? null
        : tripAdvice(mode: tripMode!, rainy: true).map(s.rainTip).nonNulls.firstOrNull;
    // The gauge is its own reading: with no forecast to show (loading, failed, none for this
    // place) rain that is falling is still said, with the tip, above what the forecast says.
    Widget withRainNow(Widget fallback) => mm <= 0
        ? fallback
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Panel(
                margin: const EdgeInsets.only(bottom: 10),
                color: DL.amber,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(s.rainingNow(mm), style: t.titleLarge?.copyWith(color: DL.ink)),
                      if (tipFor(true) case final tip?) ...[
                        const SizedBox(height: 4),
                        Text(tip, style: t.bodyMedium?.copyWith(color: DL.ink)),
                      ],
                    ],
                  ),
                ),
              ),
              fallback,
            ],
          );

    return body.when(
      loading: () => withRainNow(Text(s.loading, style: dim)),
      error: (_, __) => withRainNow(Row(
        children: [
          Expanded(child: Text(s.serverWaking, style: dim)),
          TextButton(onPressed: () => ref.invalidate(forecastProvider), child: Text(s.retry)),
        ],
      )),
      data: (json) {
        final age = liveAge(json, ref.watch(clockProvider).value ?? DateTime.now());
        final here = forecastNear(json, origin.lat, origin.lng);
        final there = destPlace == null ? null : forecastNear(json, destPlace.lat, destPlace.lng);
        if (here == null) return withRainNow(Text(s.notAvailable, style: dim));
        final rainy = here.isRainy || (there?.isRainy ?? false) || mm > 0;
        final tip = tipFor(rainy);
        // Sky panel when dry, amber when rain is expected or falling.
        return Panel(
          margin: EdgeInsets.zero,
          color: rainy ? DL.amber : DL.sky,
          child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: DL.card,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: DL.ink, width: 2),
                ),
                child: Icon(rainy ? Icons.umbrella : Icons.wb_sunny_outlined, size: 28, color: DL.ink),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                        leavesAt == null
                            ? (rainy ? s.bringUmbrella : s.noRain)
                            : (rainy ? s.rainSoon : s.noRainSoon),
                        style: t.titleLarge?.copyWith(color: DL.ink)),
                    const SizedBox(height: 6),
                    _ForecastLine(label: placeTitle(s.placeLabel, origin), f: here),
                    if (there != null && destPlace != null)
                      _ForecastLine(label: placeTitle(s.placeLabel, destPlace), f: there),
                    if (mm > 0) ...[
                      const SizedBox(height: 4),
                      Text(s.rainingNow(mm), style: t.labelLarge?.copyWith(color: DL.ink)),
                    ],
                    if (tip != null) ...[
                      const SizedBox(height: 4),
                      Text(tip, style: t.bodyMedium?.copyWith(color: DL.ink)),
                    ],
                    if (leavesAt case final at?) ...[
                      const SizedBox(height: 4),
                      Text(s.rainLater(visitClock(at)), style: t.bodyMedium?.copyWith(color: DL.ink)),
                    ],
                    if (here.validText != null) ...[
                      const SizedBox(height: 4),
                      Text('${s.weather2h} · ${s.validUntil(here.validText!)}',
                          style: t.bodySmall?.copyWith(color: DL.ink.withValues(alpha: 0.7))),
                    ],
                    LiveAgeLine(age, ink: true, padding: const EdgeInsets.only(top: 4)),
                  ],
                ),
              ),
            ],
          ),
          ),
        );
      },
    );
  }
}

class _ForecastLine extends StatelessWidget {
  const _ForecastLine({required this.label, required this.f});
  final String label;
  final AreaForecast f;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Text.rich(TextSpan(children: [
        TextSpan(text: '$label  ', style: t.bodySmall?.copyWith(color: DL.ink.withValues(alpha: 0.7))),
        TextSpan(text: f.forecast, style: t.labelLarge?.copyWith(color: DL.ink)),
      ])),
    );
  }
}

/// All MRT/LRT lines at a glance. Disruptions float to the top; up to three starred lines
/// get a full row (with crowd levels in the evening) and alerts.
class _MrtCard extends ConsumerWidget {
  const _MrtCard({required this.showCrowd, this.trip});
  final bool showCrowd;

  /// The trip shown on Today when it leaves now, for the crowd ahead where it boards.
  final (Place, Place)? trip;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(stringsProvider);
    final starred = ref.watch(favoritesProvider.select((f) => f.lines));
    final alerts = ref.watch(trainAlertsProvider);
    final t = Theme.of(context).textTheme;
    final now = ref.watch(clockProvider).value ?? DateTime.now();
    // On the eve of a big holiday trains run past the usual hours.
    final resting = transitResting(now) && !(ref.watch(trainTimesProvider).value ?? TrainTimes.empty).lateNight(now);

    void toggle(String line) {
      if (!starred.contains(line) && starred.length >= 3) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s.maxStarredLines)));
        return;
      }
      ref.read(favoritesProvider.notifier).toggleLine(line);
    }

    return Panel(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
        child: alerts.when(
          loading: () => Text(s.loading),
          error: (_, __) => Row(
            children: [
              Expanded(child: Text(s.serverWaking)),
              TextButton(onPressed: () => ref.invalidate(trainAlertsProvider), child: Text(s.retry)),
            ],
          ),
          data: (json) {
            final all = lineStatuses(json, trainLines.keys.toSet());
            final down = all.where((x) => x.disrupted).toList();
            final delays = {...mrtDelays(json, now)}..removeWhere((l, _) => resting || !trainLines.containsKey(l) || down.any((x) => x.line == l));
            final age = resting ? null : liveAge(json, now);
            final mine = [
              for (final st in all)
                if (starred.contains(st.line)) st,
            ];
            // Disrupted lines keep their plate too, so they can be starred for alerts.
            final rest = all.where((x) => !starred.contains(x.line)).toList();
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // The answer first: one pill instead of "running normally" on every line.
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    Text(s.mrtLinesAll, style: t.titleMedium),
                    MrtStatusPill(
                      text: down.isNotEmpty
                          ? s.mrtLinesDown(down.length)
                          : resting
                              ? s.mrtResting
                              : delays.isNotEmpty
                                  ? s.mrtLinesDelayed(delays.length)
                                  : s.mrtAllRunning(all.length),
                      bad: down.isNotEmpty,
                      slow: down.isEmpty && delays.isNotEmpty,
                      old: age != null,
                    ),
                  ],
                ),
                LiveAgeLine(age),
                if (resting && down.isEmpty) ...[
                  const SizedBox(height: 6),
                  Text(s.trainsResting, style: t.bodySmall),
                ],
                for (final st in down) MrtDisruptionBox(status: st, s: s, names: ref.watch(stationNamesProvider)),
                for (final d in delays.values) MrtDelayBox(delay: d, s: s, now: now),
                const _LiftsRow(),
                if (mine.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  _StarredLineTiles(
                    lines: mine,
                    delayed: delays.keys.toSet(),
                    resting: resting,
                    old: age != null,
                    showCrowd: showCrowd,
                    onTap: toggle,
                  ),
                ],
                if (showCrowd && !resting && trip != null) _CrowdAhead(from: trip!.$1, to: trip!.$2),
                if (rest.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  const Divider(height: 1),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 2,
                    children: [
                      for (final st in rest)
                        Tooltip(
                          message: '${trainLines[st.line]} · ${s.starLine}',
                          child: InkWell(
                            borderRadius: BorderRadius.circular(8),
                            onTap: () => toggle(st.line),
                            // 48 dp tap target around the small plate.
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(
                                  minWidth: kMinInteractiveDimension, minHeight: kMinInteractiveDimension),
                              child: Center(widthFactor: 1, child: LineChip(st.line, dense: true)),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 4),
                Text(starred.isEmpty ? s.starHintNone : s.starHint, style: t.bodySmall),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// "Lifts under maintenance, at 3 stations": opens the list. Nothing while no lift is out or the
/// list is not known.
class _LiftsRow extends ConsumerWidget {
  const _LiftsRow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lifts = ref.watch(liftsProvider);
    if (lifts == null || lifts.isEmpty) return const SizedBox.shrink();
    final s = ref.watch(stringsProvider);
    final t = Theme.of(context).textTheme;
    final n = liftsByStation(lifts, ref.watch(mrtStationsProvider).value ?? const []).length;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: MergeSemantics(
        child: Semantics(
          button: true,
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => showLiftsSheet(context),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: kMinInteractiveDimension),
              child: Row(
                children: [
                  const Icon(Icons.elevator_outlined),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(s.liftsOutTitle, style: t.labelLarge),
                        Text(s.liftsOutStations(n), style: t.bodySmall),
                      ],
                    ),
                  ),
                  Icon(Icons.chevron_right, color: DL.muted(context)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> showLiftsSheet(BuildContext context) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => const LiftsSheet(),
    );

/// Every lift under maintenance now, by station.
class LiftsSheet extends ConsumerWidget {
  const LiftsSheet({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(stringsProvider);
    final t = Theme.of(context).textTheme;
    final body = ref.watch(liftsBodyProvider).value;
    final at = body == null ? null : fetchedAt(body);
    final groups = liftsByStation(
        ref.watch(liftsProvider) ?? const [], ref.watch(mrtStationsProvider).value ?? const []);
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.6,
      maxChildSize: 0.95,
      builder: (context, controller) => ListView(
        controller: controller,
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: [
          Text(s.liftsOutTitle, style: t.titleLarge),
          if (at != null) Text(s.liftsAsOf(clockLabel(at)), style: t.bodySmall),
          for (final g in groups) ...[
            const SizedBox(height: 16),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(g.name, style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                for (final c in g.codes) StationChip(c),
              ],
            ),
            for (final l in g.lifts) LiftOutLine(l.where.isEmpty ? s.liftWhereUnknown : l.where),
          ],
          const SizedBox(height: 18),
          Text(s.liftsNote, style: t.bodySmall),
        ],
      ),
    );
  }
}

/// The starred lines as tiles with a star badge: the plate, the name and only what differs
/// (crowd in the evening, the night, a disruption). As many in a row as fit, at least 96 dp
/// each at the text scale, so large text gives two or one a row. A tap unstars the line.
class _StarredLineTiles extends ConsumerWidget {
  const _StarredLineTiles(
      {required this.lines, required this.delayed, required this.resting, required this.old, required this.showCrowd, required this.onTap});
  final List<LineStatus> lines;

  /// The lines among them with a delay.
  final Set<String> delayed;
  final bool resting;
  final bool old;
  final bool showCrowd;
  final void Function(String line) onTap;

  static const double gap = 10;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(stringsProvider);
    final scale = MediaQuery.textScalerOf(context).scale(1);
    return LayoutBuilder(
      builder: (context, box) {
        final fit = ((box.maxWidth + gap) / (96 * scale + gap)).floor().clamp(1, 3);
        final cols = fit < lines.length ? fit : lines.length;
        final rows = <List<LineStatus>>[
          for (var i = 0; i < lines.length; i += cols) lines.sublist(i, i + cols > lines.length ? lines.length : i + cols),
        ];
        return Column(
          children: [
            for (final (r, row) in rows.indexed)
              Padding(
                // Room above each row for the star badges.
                padding: EdgeInsets.only(top: r == 0 ? 8 : 14),
                child: IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var c = 0; c < cols; c++) ...[
                        if (c > 0) const SizedBox(width: gap),
                        Expanded(
                          child: c < row.length
                              ? _LineTile(
                                  status: row[c],
                                  delayed: delayed.contains(row[c].line),
                                  resting: resting,
                                  old: old,
                                  showCrowd: showCrowd,
                                  s: s,
                                  onTap: () => onTap(row[c].line),
                                )
                              : const SizedBox.shrink(),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _LineTile extends ConsumerWidget {
  const _LineTile(
      {required this.status,
      required this.delayed,
      required this.resting,
      required this.old,
      required this.showCrowd,
      required this.s,
      required this.onTap});
  final LineStatus status;
  final bool delayed;
  final bool resting;

  /// A saved reading that may no longer hold: no green dot.
  final bool old;
  final bool showCrowd;
  final S s;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context).textTheme;
    final name = trainLines[status.line] ?? status.line;
    final down = status.disrupted;
    final red = DL.stopText(context);
    final r = BorderRadius.circular(12);
    final Widget state;
    final String stateText;
    if (down) {
      stateText = s.mrtDisrupted;
      state = Text(stateText, style: t.bodySmall?.copyWith(color: red, fontWeight: FontWeight.w700), textAlign: TextAlign.center);
    } else if (resting) {
      stateText = s.mrtResting;
      state = Text(stateText, style: t.bodySmall, textAlign: TextAlign.center);
    } else if (delayed) {
      stateText = s.mrtDelay;
      state = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.circle, size: 8, color: DL.amber),
          const SizedBox(width: 5),
          Flexible(child: Text(stateText, style: t.bodySmall?.copyWith(fontWeight: FontWeight.w700))),
        ],
      );
    } else if (showCrowd) {
      final share = ref.watch(crowdShareProvider(status.line));
      stateText = _crowdWord(s, share);
      state = _CrowdBadge(level: _crowdBars(share), text: stateText);
    } else {
      stateText = s.mrtNormalShort;
      state = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.circle, size: 8, color: old ? DL.muted(context) : const Color(0xFF2E9E5B)),
          const SizedBox(width: 5),
          Flexible(child: Text(stateText, style: t.bodySmall)),
        ],
      );
    }
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(
          child: Semantics(
            button: true,
            selected: true,
            label: s.starredLineLabel(name, stateText),
            hint: s.unstarLine,
            // The InkWell below is excluded with the rest, so the button keeps its own tap for TalkBack.
            onTap: onTap,
            excludeSemantics: true,
            child: Material(
              color: down ? DL.stopDeep.withValues(alpha: 0.12) : Theme.of(context).colorScheme.surfaceContainerLowest,
              shape: RoundedRectangleBorder(
                borderRadius: r,
                side: BorderSide(color: down ? red : DL.edge(context), width: 2),
              ),
              child: InkWell(borderRadius: r, onTap: onTap),
            ),
          ),
        ),
        // The button above reads the name and state; this is only the picture of it.
        ExcludeSemantics(
          child: IgnorePointer(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(6, 12, 6, 10),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(child: LineChip(status.line)),
                  const SizedBox(height: 6),
                  Text(name, style: t.labelLarge, textAlign: TextAlign.center),
                  const SizedBox(height: 2),
                  Center(child: state),
                ],
              ),
            ),
          ),
        ),
        Positioned(
          top: -9,
          right: -9,
          child: ExcludeSemantics(
            child: Container(
              width: 22,
              height: 22,
              decoration: BoxDecoration(
                color: DL.amber,
                shape: BoxShape.circle,
                border: Border.all(color: DL.edge(context), width: 2),
              ),
              child: const Icon(Icons.star, size: 13, color: DL.ink),
            ),
          ),
        ),
      ],
    );
  }
}

/// On the way home: when the station the trip boards at gets quieter or busier within `crowdAheadWindow`, with
/// a bar per half-hour. Nothing when it stays the same, the forecast is not known or the line is disrupted.
class _CrowdAhead extends ConsumerWidget {
  const _CrowdAhead({required this.from, required this.to});
  final Place from;
  final Place to;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    const none = SizedBox.shrink();
    final s = ref.watch(stringsProvider);
    final stations = ref.watch(mrtStationsProvider).value ?? const <MrtStation>[];
    // The line picked under By MRT counts, as on that card.
    final picked = ref.watch(favoritesProvider.select((f) => f.mrtLines[mrtRouteKey(s, from, to)]));
    final choice = picked == null
        ? null
        : lineMrtChoice(stations, from, to, picked,
            routes: ref.watch(busRoutesProvider).value ?? BusRoutes.empty,
            stops: ref.watch(busStopsProvider).value ?? const <BusStop>[]);
    final plan = choice?.plan ?? mrtPlan(stations, from, to);
    if (plan == null) return none;
    final boarding = mrtBoarding(plan, choice?.ride ?? mrtRide(stations, plan));
    if (boarding == null) return none;
    final (line, code) = boarding;
    final alerts = ref.watch(trainAlertsProvider).value;
    if (alerts != null && lineStatuses(alerts, {line}).any((x) => x.disrupted)) return none;
    final slots =
        crowdAhead(ref.watch(crowdForecastProvider(line)).value, code, ref.watch(clockProvider).value ?? DateTime.now());
    final change = crowdChange(slots);
    if (change == null) return none;

    final t = Theme.of(context).textTheme;
    final at = s.clock12(change.from);
    Color bar(String level) => switch (level) {
          'h' => DL.amber,
          'm' => DL.amber.withValues(alpha: 0.45),
          _ => DL.muted(context).withValues(alpha: 0.25),
        };
    return Padding(
      padding: const EdgeInsets.only(top: 16, bottom: 4),
      child: MergeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(change.quieter ? s.quieterFrom(at) : s.busierFrom(at), style: t.titleMedium),
            Text(s.crowdForecastAt(plan.board.name), style: t.bodySmall),
            const SizedBox(height: 10),
            LayoutBuilder(builder: (context, box) {
              const gap = 6.0;
              final scale = MediaQuery.textScalerOf(context).scale(1);
              // At large text a second row, instead of words cut in half.
              final cols = ((box.maxWidth + gap) / (52 * scale + gap)).floor().clamp(1, slots.length);
              final width = (box.maxWidth - gap * (cols - 1)) / cols;
              return Wrap(
                spacing: gap,
                runSpacing: 8,
                children: [
                  for (final (i, slot) in slots.indexed)
                    SizedBox(
                      width: width,
                      child: Column(
                        children: [
                          Container(
                            height: 10,
                            decoration: BoxDecoration(color: bar(slot.level), borderRadius: BorderRadius.circular(5)),
                          ),
                          const SizedBox(height: 5),
                          Text(i == 0 ? s.crowdNowSlot : s.clock12(slot.start, half: false), style: t.labelMedium),
                          Text(s.crowdLevelWord(slot.level), style: t.bodySmall),
                        ],
                      ),
                    ),
                ],
              );
            }),
          ],
        ),
      ),
    );
  }
}

/// Bars for the crowd now: 0 while loading or without data, else 1 to 3 (`crowdLevel`).
int _crowdBars(AsyncValue<double?> share) =>
    share.maybeWhen(data: (v) => v == null ? 0 : crowdLevel(v), orElse: () => 0);

/// The crowd word: Quiet, Busy, Packed; '–' without data, '…' while loading.
String _crowdWord(S s, AsyncValue<double?> share) => share.maybeWhen(
      data: (v) => v == null ? '–' : [s.crowdLow, s.crowdMid, s.crowdHigh][crowdLevel(v) - 1],
      orElse: () => '…',
    );

/// Evening crowd on a starred line now: three bars and a word (Quiet, Busy, Packed).
class _CrowdBadge extends StatelessWidget {
  const _CrowdBadge({required this.level, required this.text});
  final int level;
  final String text;

  @override
  Widget build(BuildContext context) {
    final on = Theme.of(context).colorScheme.onSurface;
    final off = DL.muted(context).withValues(alpha: 0.35);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ExcludeSemantics(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (var i = 1; i <= 3; i++)
                Container(
                  width: 4,
                  height: 3.0 + 3 * i,
                  margin: const EdgeInsets.only(right: 2),
                  decoration: BoxDecoration(color: i <= level ? on : off, borderRadius: BorderRadius.circular(1)),
                ),
            ],
          ),
        ),
        const SizedBox(width: 4),
        Flexible(child: Text(text, style: Theme.of(context).textTheme.bodySmall)),
      ],
    );
  }
}

/// Next buses at one stop, as signage plates with minutes and load.
class BusStopCard extends ConsumerWidget {
  const BusStopCard({super.key, required this.stop, required this.title});
  final BusStop stop;
  final String title;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(stringsProvider);
    final etas = ref.watch(busArrivalProvider(stop.code));
    final routes = ref.watch(busRoutesProvider).value ?? BusRoutes.empty;
    final byCode = ref.watch(busStopsByCodeProvider);
    final t = Theme.of(context).textTheme;
    return Panel(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: t.titleMedium),
            Text('${stop.name} · ${stop.code}', style: t.bodySmall),
            const SizedBox(height: 8),
            etas.when(
              loading: () => const Padding(padding: EdgeInsets.all(12), child: LinearProgressIndicator()),
              error: (_, __) => EmptyNote(s.busesUnavailable),
              data: (list) => list.isEmpty
                  ? EmptyNote(noBusesText(ref))
                  : Column(children: [
                      for (final (i, (e, next)) in groupEtas(list).take(8).indexed)
                        BusRow(
                          eta: e,
                          next: next,
                          pulse: i == 0 && e.minutes == 0,
                          live: s.busLive(e, busWhere(e, stop.code, routes, byCode)),
                          onTap: () => showWhereBus(context, stop: stop, service: e.service, minutes: e.minutes),
                        ),
                    ]),
            ),
          ],
        ),
      ),
    );
  }
}

class BusRow extends ConsumerWidget {
  const BusRow({super.key, required this.eta, this.pulse = true, this.note, this.next, this.live, this.onTap});
  final BusEta eta;

  /// Opens "Where's my bus?"; the row shows a chevron when set.
  final VoidCallback? onTap;

  /// Where the bus is now, or that its time is only the timetable.
  final String? live;

  /// Minutes until the following bus of the same service, if known.
  final int? next;

  /// Blink "Arr"; only the first arriving bus in a list blinks to keep it calm.
  final bool pulse;

  /// Optional line under the row, e.g. where to get off.
  final String? note;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(stringsProvider);
    final t = Theme.of(context).textTheme;
    final arriving = eta.minutes == 0;
    // No blinking when the phone asks for less motion.
    final blink = pulse && !MediaQuery.of(context).disableAnimations;
    final arr = Container(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      decoration: BoxDecoration(
        color: DL.amber,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: DL.edge(context), width: 2),
      ),
      child: Text(s.minutesAway(0), style: t.displaySmall?.copyWith(color: DL.ink, fontSize: 26)),
    );
    final eta0 = arriving
        ? (blink ? Pulse(child: arr) : arr)
        : Text.rich(
            TextSpan(children: [
              TextSpan(text: s.minutesAway(eta.minutes), style: t.displaySmall),
              TextSpan(text: ' ${s.min}', style: t.bodyMedium),
            ]),
          );
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      // A row that can be tapped is at least 48 dp tall.
      child: ConstrainedBox(
      constraints: BoxConstraints(minHeight: onTap == null ? 0 : 48),
      child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          BusPlate(eta.service),
          const SizedBox(width: 12),
          // Wraps under large text instead of overflowing.
          Expanded(
            child: Wrap(
              spacing: 10,
              runSpacing: 2,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                eta0,
                if (next != null) Text(s.thenIn(next!), style: t.bodyMedium),
                LoadMeter(eta.load, label: s.loadLabel(eta.load)),
                if (eta.wheelchair) Text(s.wheelchairBus, style: t.bodySmall),
                if (live != null)
                  SizedBox(
                    width: double.infinity,
                    child: Text.rich(
                      TextSpan(children: [
                        const WidgetSpan(
                          alignment: PlaceholderAlignment.middle,
                          child: Padding(padding: EdgeInsets.only(right: 4), child: Icon(Icons.my_location, size: 14)),
                        ),
                        TextSpan(text: live),
                      ]),
                      style: t.bodySmall,
                    ),
                  ),
                if (note != null) SizedBox(width: double.infinity, child: Text(note!, style: t.bodySmall)),
              ],
            ),
          ),
          if (onTap != null) const Icon(Icons.chevron_right),
        ],
      ),
      ),
      ),
    );
  }
}

/// Live readings near the origin: air as a card that opens its sheet, then UV and heat stress as
/// a flat strip (they open nothing). Rain now is in the weather card, with the rest about rain.
class _WeatherTiles extends ConsumerWidget {
  const _WeatherTiles({required this.origin});
  final Place origin;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(stringsProvider);
    final uv = ref.watch(uvProvider).value;
    final wbgt = ref.watch(wbgtProvider).value;
    final air = airNear(ref.watch(psiProvider).value, ref.watch(pm25Provider).value, origin.lat, origin.lng);
    final u = uv == null ? null : uvIndex(uv);
    final w = wbgt == null ? null : wbgtNear(wbgt, origin.lat, origin.lng);
    // One line for all of them: the oldest reading that shows.
    final now = ref.watch(clockProvider).value ?? DateTime.now();
    final age = oldestLiveAge([
      for (final body in [
        if (u != null) uv,
        if (w != null) wbgt,
        if (air != null) ...[ref.watch(psiProvider).value, ref.watch(pm25Provider).value],
      ])
        liveAge(body, now, after: readingsStaleAfter),
    ]);
    if (u == null && w == null && air == null) return const SizedBox.shrink();
    final readings = [
      if (u != null) _Reading(Icons.wb_sunny_outlined, '$u', '${s.uvLabel} · ${s.uvLevel(u)}', u >= 8),
      if (w != null)
        _Reading(Icons.thermostat, '${w.$1.toStringAsFixed(1)}°', '${s.heatLabel} · ${s.heatLevel(w.$2)}', isHighHeat(w.$2)),
    ];
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (air != null)
            _AirRow(
              value: air.psi24 != null ? '${air.psi24}' : '${air.pm25}',
              caption: '${s.airLabel} · ${air.level.index >= AirLevel.unhealthy.index ? s.maskNeeded : s.noMask}',
              warn: air.level.index >= AirLevel.unhealthy.index,
              onTap: () => _showAir(context, s, air),
            ),
          if (air != null && readings.isNotEmpty) const SizedBox(height: 12),
          if (readings.isNotEmpty) _ReadingStrip(readings),
          LiveAgeLine(age, padding: const EdgeInsets.fromLTRB(4, 8, 4, 0)),
        ],
      ),
    );
  }
}

/// The air reading: the one reading that opens a sheet, so the one with a chevron.
class _AirRow extends StatelessWidget {
  const _AirRow({required this.value, required this.caption, required this.warn, required this.onTap});
  final String value;
  final String caption;
  final bool warn;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final primary = Theme.of(context).colorScheme.primary;
    return Panel(
      margin: EdgeInsets.zero,
      color: warn ? DL.amber : null,
      child: Semantics(
        button: true,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: kMinInteractiveDimension),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(7),
                    decoration: BoxDecoration(
                      color: warn ? DL.card : primary.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: warn ? DL.ink : DL.edge(context), width: 2),
                    ),
                    child: Icon(Icons.masks_outlined, size: 18, color: warn ? DL.ink : primary),
                  ),
                  const SizedBox(width: 12),
                  Text(value, style: t.displaySmall?.copyWith(color: warn ? DL.ink : null)),
                  const SizedBox(width: 10),
                  Expanded(child: Text(caption, style: t.bodySmall?.copyWith(color: warn ? DL.ink : null))),
                  Icon(Icons.chevron_right, color: warn ? DL.ink : null),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One reading of the strip: (icon, value, caption, look now).
class _Reading {
  const _Reading(this.icon, this.value, this.caption, this.warn);
  final IconData icon;
  final String value;
  final String caption;
  final bool warn;
}

/// Readings that open nothing (UV, heat stress): one card with no chevron. Side by side, or one under the
/// other when a cell would be too narrow for its words (large text, small screens). A reading to
/// look at now turns only its small icon chip amber; every cell keeps the same surface.
class _ReadingStrip extends StatelessWidget {
  const _ReadingStrip(this.readings);
  final List<_Reading> readings;

  @override
  Widget build(BuildContext context) {
    final line = BorderSide(color: DL.edge(context), width: DL.stroke);
    return LayoutBuilder(builder: (context, box) {
      final scale = MediaQuery.textScalerOf(context).scale(1);
      final stacked = box.maxWidth / readings.length < 100 * scale;
      return DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(DL.radius),
          border: Border.all(color: line.color, width: line.width),
        ),
        child: stacked
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < readings.length; i++)
                    DecoratedBox(
                      decoration: BoxDecoration(border: i == 0 ? null : Border(top: line)),
                      child: _ReadingCell(readings[i]),
                    ),
                ],
              )
            : IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < readings.length; i++)
                      Expanded(
                        child: DecoratedBox(
                          decoration: BoxDecoration(border: i == 0 ? null : Border(left: line)),
                          child: _ReadingCell(readings[i]),
                        ),
                      ),
                  ],
                ),
              ),
      );
    });
  }
}

class _ReadingCell extends StatelessWidget {
  const _ReadingCell(this.reading);
  final _Reading reading;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final primary = Theme.of(context).colorScheme.primary;
    final value = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: reading.warn ? DL.amber : primary.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(8),
            border: reading.warn ? Border.all(color: DL.edge(context), width: 1.5) : null,
          ),
          child: Icon(reading.icon, size: 16, color: reading.warn ? DL.ink : primary),
        ),
        const SizedBox(width: 7),
        Flexible(
          child: Text(reading.value,
              style: t.displaySmall?.copyWith(fontSize: 24), maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      child: MergeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [value, const SizedBox(height: 4), Text(reading.caption, style: t.bodySmall)],
        ),
      ),
    );
  }
}

/// On days without a trip to work or school: a few weekend ideas near home, indoor ones
/// first when it rains or the air is unhealthy. One card like the others on Today, with its
/// heading and See all inside, so two columns on a foldable start level.
class _WeekendCard extends ConsumerWidget {
  const _WeekendCard({required this.home});
  final Place home;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(stringsProvider);
    final t = Theme.of(context).textTheme;
    final around = ref.watch(aroundProvider).value ?? AroundSet.empty;
    final pois = ref.watch(poisProvider).value ?? PoiSet.empty;
    final forecast = ref.watch(forecastProvider).value;
    final air = airNear(ref.watch(psiProvider).value, ref.watch(pm25Provider).value, home.lat, home.lng);
    final indoor = preferIndoor(forecast == null ? null : forecastNear(forecast, home.lat, home.lng)) ||
        (air != null && air.level.index >= AirLevel.unhealthy.index);
    EPoint fromPoi(Poi p) => EPoint(name: p.name, lat: p.lat, lng: p.lng, detail: p.detail);
    // Park facilities by name, for icons on the park picks.
    final facilities = {for (final p in pois.of(PoiKind.park)) if (p.facilities.isNotEmpty) p.name: p.facilities};
    final picks = weekendPicks({
      for (final k in const ['museum', 'activesg', 'attraction', 'bbq', 'pcn']) k: around.of(k),
      'park': [for (final p in pois.of(PoiKind.park)) fromPoi(p)],
      'library': [for (final p in pois.of(PoiKind.library)) fromPoi(p)],
    }, home.lat, home.lng, indoor: indoor);
    final now = ref.watch(clockProvider).value ?? DateTime.now();
    final events = eventsNear(ref.watch(eventsProvider).value ?? const <PublicEvent>[], home.lat, home.lng, now,
        days: daysToWeekendEnd(now));
    if (picks.isEmpty && events.isEmpty) return const SizedBox.shrink();
    const tilePadding = EdgeInsets.symmetric(horizontal: 4);
    return Panel(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(left: 4),
                    child: Text(s.weekendCard, style: t.titleMedium),
                  ),
                ),
                TextButton(
                  onPressed: () {
                    ref.read(homeSectionProvider.notifier).state = 'weekend';
                    ref.read(shellTabProvider.notifier).state = 2;
                  },
                  child: Text(s.seeAll),
                ),
              ],
            ),
            if (events.isNotEmpty) ...[
              Padding(padding: const EdgeInsets.fromLTRB(4, 4, 4, 0), child: Text(s.eventsNearby, style: t.titleSmall)),
              for (final (e, d) in events)
                ListTile(
                  contentPadding: tilePadding,
                  leading: const Icon(Icons.event_outlined),
                  title: Text(e.name),
                  subtitle: Text(
                    [
                      if (e.when.isNotEmpty) e.when,
                      if (e.place.isNotEmpty) e.place,
                      s.metres(d),
                      if (e.free) s.freeEvent,
                    ].join(' · '),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: e.link == null ? null : const Icon(Icons.open_in_new, size: 18),
                  onTap: switch (e.link) {
                    final link? => () => launchUrl(link, mode: LaunchMode.externalApplication),
                    null => null,
                  },
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                child: Text(s.eventsFrom({for (final (e, _) in events) e.source}.join(' and ')), style: t.bodySmall),
              ),
              if (picks.isNotEmpty) Divider(height: 1, color: DL.edge(context).withValues(alpha: 0.2)),
            ],
            if (indoor && picks.isNotEmpty)
              Padding(padding: const EdgeInsets.fromLTRB(4, 4, 4, 4), child: Text(s.weekendIndoor, style: t.bodySmall)),
            if (!indoor && picks.any((x) => x.$1 == 'park' || x.$1 == 'pcn' || x.$1 == 'bbq'))
              if (ref.watch(parkTimeProvider((home.lat, home.lng))) case final p?)
                ParkTimeBanner(time: p, text: s.parkTimeLine(p), margin: const EdgeInsets.symmetric(vertical: 6)),
            for (final (k, p, d) in picks)
              ListTile(
                contentPadding: tilePadding,
                leading: Icon(switch (k) {
                  'museum' => Icons.museum_outlined,
                  'library' => Icons.local_library_outlined,
                  'activesg' => Icons.sports_tennis,
                  'park' => Icons.park_outlined,
                  'bbq' => Icons.outdoor_grill_outlined,
                  'pcn' => Icons.directions_bike,
                  _ => Icons.attractions_outlined,
                }),
                title: Text(p.name),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('${s.weekendKind(k)} · ${s.metres(d)}'),
                    if (k == 'park')
                      if (facilities[p.name] case final f?) FacilityIcons(f),
                  ],
                ),
                onTap: () => showPlaceSheet(
                  context,
                  s: s,
                  title: p.name,
                  subtitle: p.detail,
                  lat: p.lat,
                  lng: p.lng,
                  distance: d,
                  extra: [
                    if (k == 'park')
                      if (facilities[p.name] case final f?) ...[
                        Text(s.facilities, style: t.titleSmall),
                        const SizedBox(height: 8),
                        InfoChips(f, icons: true),
                        const SizedBox(height: 12),
                      ],
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _SavedParking extends ConsumerWidget {
  const _SavedParking();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(stringsProvider);
    final fav = ref.watch(favoritesProvider);
    final info = ref.watch(carparkInfoProvider).value ?? const <Carpark>[];
    final lots = ref.watch(carparkLiveProvider);
    final saved = info.where((c) => fav.carparks.contains(c.id)).toList();
    if (saved.isEmpty) return const SizedBox.shrink();
    final t = Theme.of(context).textTheme;
    return Panel(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(s.parkingAt, style: t.titleMedium),
            for (final c in saved)
              ListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                leading: const Icon(Icons.local_parking),
                title: Text(c.address, maxLines: 1, overflow: TextOverflow.ellipsis),
                trailing: Text(lots[c.id] == null ? '–' : s.lotsFree(lots[c.id]!.$2), style: t.labelLarge),
              ),
            const LotsAgeLine(padding: EdgeInsets.only(bottom: 6)),
          ],
        ),
      ),
    );
  }
}

/// On-demand arrivals for any stop the user searched.
class StopArrivalsPage extends ConsumerWidget {
  const StopArrivalsPage({super.key, required this.stop});
  final BusStop stop;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(stringsProvider);
    return Scaffold(
      appBar: AppBar(title: Text(stop.name)),
      body: RefreshIndicator(
        onRefresh: () async => ref.invalidate(busArrivalBodyProvider(stop.code)),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [BusStopCard(stop: stop, title: '${s.stopCode(stop.code)} · ${stop.road}')],
        ),
      ),
    );
  }
}


Future<void> _showAir(BuildContext context, S s, AirQuality air) => showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        final t = Theme.of(ctx).textTheme;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${s.hazeTitle} · ${s.airLevel(air.level)}', style: t.titleLarge),
                const SizedBox(height: 6),
                Text(s.airDetail(air.region, air.psi24, air.pm25), style: t.bodySmall),
                const SizedBox(height: 14),
                AlertBanner(
                  icon: Icons.masks_outlined,
                  text: s.airAdviceShort(air.level),
                  tone: air.level.index >= AirLevel.unhealthy.index ? AlertTone.warning : AlertTone.info,
                ),
                TextButton.icon(
                  style: TextButton.styleFrom(padding: EdgeInsets.zero),
                  icon: const Icon(Icons.open_in_new, size: 18),
                  label: Text(s.moreAtHaze),
                  onPressed: () => launchUrl(Uri.parse('https://www.haze.gov.sg'), mode: LaunchMode.externalApplication),
                ),
              ],
            ),
          ),
        );
      },
    );

/// Ride-hailing apps in Singapore (Play Store package ids). market://launch opens
/// the app when installed, otherwise its store page.
const _rideApps = [
  ('Grab', 'com.grabtaxi.passenger', DL.mint),
  ('Gojek', 'com.gojek.app', DL.sky),
  ('CDG Zig', 'com.codigo.comfort', DL.sky),
  ('TADA', 'com.mvlchain.tada', DL.mint),
];

const _apps = MethodChannel('dailylah/apps');

/// Food delivery apps in Singapore (GrabFood lives inside the Grab app).
const foodApps = [
  ('GrabFood', 'com.grabtaxi.passenger', DL.mint),
  ('foodpanda', 'com.global.foodpanda.android', DL.sky),
];

/// Opens an app directly when installed; otherwise its Play Store page.
Future<void> openApp(String id) async {
  try {
    if (await _apps.invokeMethod<bool>('launch', {'package': id}) ?? false) return;
  } on Object {
    // No channel (tests, iOS): fall through to the store.
  }
  try {
    if (await launchUrl(Uri.parse('market://details?id=$id'), mode: LaunchMode.externalApplication)) return;
  } on Object {
    // No Play Store: open the web page below.
  }
  await launchUrl(Uri.parse('https://play.google.com/store/apps/details?id=$id'), mode: LaunchMode.externalApplication);
}

/// Opens [TaxiPage] around [origin].
Future<void> openTaxis(BuildContext context, Place origin) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => TaxiPage(origin: origin)));

/// Taxis on a page of their own: live counts, a small radar of free taxis and stands, nearest stands,
/// and shortcuts to booking apps.
class TaxiPage extends ConsumerWidget {
  const TaxiPage({super.key, required this.origin});
  final Place origin;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(stringsProvider);
    final t = Theme.of(context).textTheme;
    final taxis = ref.watch(taxiProvider);
    final body = taxis.value;
    final pts = body == null ? const <(double, double)>[] : taxiPoints(body);
    final (_, n500, n1k) = taxiBands(pts, origin.lat, origin.lng);
    final stands = ref.watch(taxiStandsProvider).value ?? const <EPoint>[];
    final nearStands = nearestPoints(stands, origin.lat, origin.lng, limit: 3, radius: 1500);
    final title = placeTitle(s.placeLabel, origin);
    final where = origin.address ?? title;
    final best = nearStands.isEmpty ? null : nearStands.first;

    Widget part(List<Widget> children) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children);

    return Scaffold(
      appBar: AppBar(title: Text(s.taxisNear(title))),
      body: RefreshIndicator(
        onRefresh: () async => ref.invalidate(taxiProvider),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(16, 4, 16, 24 + MediaQuery.paddingOf(context).bottom),
          children: [
            CardColumns(
              children: [
                // 1. The answer: is it easy to get a taxi here now?
                FullWidth(
                  child: part([
                    if (where != title)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
                        child: Text(where, style: t.bodySmall),
                      ),
                    if (body != null) ...[
                      TaxiEaseCard(level: taxiEase(n500, n1k), count: n1k),
                      LiveAgeLine(
                        asyncLiveAge(taxis, ref.watch(clockProvider).value ?? DateTime.now()),
                        padding: const EdgeInsets.only(left: 4, bottom: 8),
                      ),
                    ] else if (taxis.hasError)
                      _NoTaxiCount(stand: best != null, onRetry: () => ref.invalidate(taxiProvider))
                    else
                      const Padding(padding: EdgeInsets.symmetric(vertical: 16), child: LinearProgressIndicator()),
                  ]),
                ),
                // 2. The fastest way: the nearest stand and the taxis around it.
                if (best != null)
                  part([
                    _Tag(s.fastestWay),
                    Panel(
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                const _StandBadge(size: 40),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(s.taxiStandAt(best.$1.name), style: t.titleMedium),
                                      Text(
                                        body == null
                                            ? s.metres(best.$2)
                                            : s.standLine(best.$2, taxisAround(pts, best.$1.lat, best.$1.lng)),
                                        style: t.bodyMedium?.copyWith(color: DL.muted(context)),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            FilledButton.icon(
                              icon: const Icon(Icons.directions_walk),
                              label: Text(s.walkThere),
                              onPressed: () =>
                                  openDirections(best.$1.lat, best.$1.lng, distance: best.$2, mode: 'walking'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ]),
                // 3. Where the taxis are: a live radar, stands and taxis tappable.
                // Not without a count: an empty radar would say there are none.
                if (body != null)
                  part([
                    _Tag(s.taxisWhereNow),
                    TaxiRadar(
                      origin: origin,
                      taxis: pts,
                      stands: [
                        for (final (p, _) in nearestPoints(stands, origin.lat, origin.lng, limit: 30, radius: 1000)) p,
                      ],
                    ),
                  ]),
                // 4. Or book one.
                part([
                  _Tag(s.bookTaxi),
                  GridView.count(
                    crossAxisCount: 2,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    childAspectRatio: 2.6,
                    crossAxisSpacing: 12,
                    mainAxisSpacing: 0,
                    children: [
                      for (final (name, id, color) in _rideApps)
                        Panel(
                          color: color,
                          margin: const EdgeInsets.only(bottom: 12),
                          onTap: () => openApp(id),
                          child: Center(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(Icons.open_in_new, size: 18, color: DL.ink),
                                  const SizedBox(width: 8),
                                  Text(name, style: t.titleMedium?.copyWith(color: DL.ink)),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.call),
                    label: Text(s.callCdg),
                    onPressed: () => launchUrl(Uri(scheme: 'tel', path: '65521111')),
                  ),
                ]),
                if (nearStands.length > 1)
                  part([
                    _Tag(s.taxiStands),
                    Panel(
                      child: Column(
                        children: [
                          for (final (p, d) in nearStands)
                            ListTile(
                              leading: const _StandBadge(size: 32),
                              title: Text(p.name),
                              subtitle: Text('${s.metres(d)} · ${s.walkMinutes(d)}'),
                              trailing: IconButton(
                                tooltip: s.directions,
                                icon: const Icon(Icons.directions_walk),
                                onPressed: () => openDirections(p.lat, p.lng, distance: d, mode: 'walking'),
                              ),
                              onTap: () => _openStand(context, s, p, d, pts),
                            ),
                        ],
                      ),
                    ),
                  ]),
                FullWidth(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(4, 10, 4, 0),
                    child: Text('${s.taxiLive} ${s.bookTaxiNote}', style: t.bodySmall),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

void _openStand(BuildContext context, S s, EPoint p, double d, List<(double, double)> taxis) => showPlaceSheet(
      context,
      s: s,
      title: p.name,
      subtitle: [p.detail, s.standLine(d, taxisAround(taxis, p.lat, p.lng))].where((x) => x.isNotEmpty).join('\n'),
      lat: p.lat,
      lng: p.lng,
      distance: d,
    );

/// Small caps section label on the taxi page.
class _Tag extends StatelessWidget {
  const _Tag(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 18, 4, 8),
        child: Text(text.toUpperCase(),
            style: Theme.of(context).textTheme.labelMedium?.copyWith(color: DL.muted(context), letterSpacing: 0.8, fontWeight: FontWeight.w800)),
      );
}

/// Teal "T" square for a taxi stand.
class _StandBadge extends StatelessWidget {
  const _StandBadge({required this.size});
  final double size;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: DL.teal,
          borderRadius: BorderRadius.circular(size / 4),
          border: Border.all(color: DL.ink, width: 2),
        ),
        child: Text('T', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: size * 0.45)),
      );
}

/// The taxi count could not be loaded: says so and asks again, while the stands and booking below still work.
class _NoTaxiCount extends ConsumerWidget {
  const _NoTaxiCount({required this.stand, required this.onRetry});

  /// Whether a taxi stand shows below.
  final bool stand;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(stringsProvider);
    final t = Theme.of(context).textTheme;
    final retry = TextButton(onPressed: onRetry, child: Text(s.retryShort));
    // At large text the button goes under the words, instead of squeezing them.
    final beside = MediaQuery.textScalerOf(context).scale(1) < 1.4;
    return Panel(
      child: Padding(
        padding: EdgeInsets.fromLTRB(14, 14, 6, beside ? 14 : 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Row(
              children: [
                ExcludeSemantics(child: Icon(Icons.cloud_off_outlined, size: 28, color: DL.muted(context))),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(s.noTaxiCount, style: t.titleMedium),
                      Text(stand ? s.noTaxiCountStand : s.noTaxiCountHint, style: t.bodySmall),
                    ],
                  ),
                ),
                if (beside) retry,
              ],
            ),
            if (!beside) retry,
          ],
        ),
      ),
    );
  }
}

/// "Easy to get one now": teal when easy (go), amber when hard or none (look now), with a
/// four-step Hard–Easy gauge and the count within 1 km.
class TaxiEaseCard extends ConsumerWidget {
  const TaxiEaseCard({super.key, required this.level, required this.count});
  final int level;
  final int count;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(stringsProvider);
    final t = Theme.of(context).textTheme;
    final easy = level >= 3;
    final fg = easy ? Colors.white : DL.ink;
    return Panel(
      color: easy ? DL.teal : DL.amber,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    color: DL.card,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: DL.ink, width: 2.5),
                  ),
                  child: const Icon(Icons.local_taxi, color: DL.ink, size: 30),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(s.taxiEaseTitle(level),
                          style: t.headlineSmall
                              ?.copyWith(fontFamily: DL.display, fontWeight: FontWeight.w700, color: fg, height: 1.05)),
                      Text(s.taxiEaseSub(count), style: t.bodyMedium?.copyWith(color: fg)),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                for (var i = 1; i <= 4; i++) ...[
                  if (i > 1) const SizedBox(width: 5),
                  Expanded(
                    child: Container(
                      height: 10,
                      decoration: BoxDecoration(
                        color: i <= level ? fg : fg.withValues(alpha: 0.3),
                        borderRadius: BorderRadius.circular(5),
                      ),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                Text(s.easeHard, style: t.labelSmall?.copyWith(color: fg)),
                const Spacer(),
                Text(s.easeEasy, style: t.labelSmall?.copyWith(color: fg)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// 1 km radar on the dark board: rings labelled in walking minutes, free taxis as small cabs
/// with a glow, stands as tappable "T" pins (open the stand), and a tap near a taxi says how
/// far and which way it is. Counts per ring under it.
class TaxiRadar extends ConsumerStatefulWidget {
  const TaxiRadar({super.key, required this.origin, required this.taxis, required this.stands});
  final Place origin;
  final List<(double, double)> taxis;
  final List<EPoint> stands;

  static const range = 1000.0;
  static const rings = [200.0, 500.0, 1000.0];

  @override
  ConsumerState<TaxiRadar> createState() => _TaxiRadarState();
}

class _TaxiRadarState extends ConsumerState<TaxiRadar> {
  int? _picked;

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(stringsProvider);
    final t = Theme.of(context).textTheme;
    final o = widget.origin;
    final (n200, n500, n1k) = taxiBands(widget.taxis, o.lat, o.lng);
    final picked = _picked != null && _picked! < widget.taxis.length ? widget.taxis[_picked!] : null;
    String pickedText() {
      if (picked == null) return s.taxiTapHint;
      final (e, n) = offsetMetres(o.lat, o.lng, picked.$1, picked.$2);
      return s.freeTaxiAt(distanceMeters(o.lat, o.lng, picked.$1, picked.$2), compass8(e, n));
    }

    final light = t.bodySmall?.copyWith(color: DL.ledDim);

    Widget count(int n, double m) => Expanded(
          child: Column(
            children: [
              Text('$n', style: t.headlineSmall?.copyWith(fontFamily: DL.display, color: DL.led, fontWeight: FontWeight.w700)),
              Text(s.underWalk(m), style: light, textAlign: TextAlign.center),
            ],
          ),
        );

    return Panel(
      color: DL.board,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 12, 10, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AspectRatio(
              aspectRatio: 1,
              child: LayoutBuilder(builder: (context, box) {
                final c = box.biggest.center(Offset.zero);
                final r = box.biggest.shortestSide / 2 - 20;
                Offset at(double lat, double lng) {
                  final (e, n) = offsetMetres(o.lat, o.lng, lat, lng);
                  return c + Offset(e / TaxiRadar.range * r, -n / TaxiRadar.range * r);
                }

                final cabs = <(int, Offset)>[
                  for (final (i, (la, lo)) in widget.taxis.indexed)
                    if ((at(la, lo) - c).distance <= r) (i, at(la, lo)),
                ];
                // The taxi drawn within 28 px of [p] (radar coordinates), nearest first, closer than
                // [within] when given (a stand's centre, so a tap near both picks the nearer one).
                int? cabNear(Offset p, {double within = 28}) {
                  (int, double)? hit;
                  for (final (i, cab) in cabs) {
                    final dist = (cab - p).distance;
                    if (dist <= 28 && dist < within && (hit == null || dist < hit.$2)) hit = (i, dist);
                  }
                  return hit?.$1;
                }

                // TalkBack: the painted map gets a label, and its tap picks the nearest taxi
                // (the line under the map then says where it is).
                return Semantics(
                  container: true,
                  label: s.taxiRadarLabel(cabs.length),
                  onTap: cabs.isEmpty
                      ? null
                      : () => setState(() => _picked =
                          cabs.reduce((a, b) => (a.$2 - c).distance <= (b.$2 - c).distance ? a : b).$1),
                  // excludeFromSemantics: its own TalkBack tap would land on the centre (you) and
                  // clear the pick; the Semantics above handles TalkBack.
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    excludeFromSemantics: true,
                    onTapUp: (d) => setState(() => _picked = cabNear(d.localPosition)),
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: CustomPaint(
                            painter: _TaxiRadarPainter(
                              center: c,
                              radius: r,
                              cabs: [for (final (_, p) in cabs) p],
                              picked: picked == null ? null : at(picked.$1, picked.$2),
                              labels: [for (final m in TaxiRadar.rings) s.ringMin(m)],
                            ),
                          ),
                        ),
                        for (final p in widget.stands)
                          if ((at(p.lat, p.lng) - c).distance <= r)
                            Positioned(
                              left: at(p.lat, p.lng).dx - TaxiStandPin.size / 2,
                              top: at(p.lat, p.lng).dy - TaxiStandPin.size / 2,
                              // The 48 dp pin covers taxis queuing at the stand: a tap closer to a
                              // taxi than to the stand's centre picks the taxi.
                              child: TaxiStandPin(
                                stand: p,
                                onTapAt: (global) {
                                  final local = (context.findRenderObject()! as RenderBox).globalToLocal(global);
                                  final cab = cabNear(local, within: (local - at(p.lat, p.lng)).distance);
                                  if (cab != null) return setState(() => _picked = cab);
                                  _openStand(context, s, p, distanceMeters(o.lat, o.lng, p.lat, p.lng), widget.taxis);
                                },
                              ),
                            ),
                      ],
                    ),
                  ),
                );
              }),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
              // A live region, so TalkBack reads the picked taxi after a tap on the map.
              child: Semantics(
                liveRegion: true,
                child: Text(pickedText(),
                    style: picked == null ? light : t.bodyMedium?.copyWith(color: DL.led, fontWeight: FontWeight.w700),
                    textAlign: TextAlign.center),
              ),
            ),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [count(n200, 200), count(n500, 500), count(n1k, 1000)]),
            const Divider(color: DL.nightEdge, height: 22),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 16,
              runSpacing: 6,
              children: [
                for (final (color, label) in [(DL.led, s.legendTaxi), (DL.tealLight, s.legendStand), (DL.tealLight, s.legendYou)])
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(width: 12, height: 8, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(3))),
                      const SizedBox(width: 6),
                      // Wraps at the largest text on a narrow phone.
                      Flexible(child: Text(label, style: t.bodySmall?.copyWith(color: DL.card))),
                    ],
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// A taxi stand on the radar: a 48 dp tap target around the "T" square. [onTapAt] gets where it
/// was tapped (global), so the radar can give the tap to a taxi drawn next to the stand; a
/// TalkBack tap comes at the pin's centre and so opens the stand.
class TaxiStandPin extends StatelessWidget {
  const TaxiStandPin({super.key, required this.stand, required this.onTapAt});
  final EPoint stand;
  final ValueChanged<Offset> onTapAt;

  /// The tap target; the painted square stays 18 px.
  static const size = kMinInteractiveDimension;

  @override
  Widget build(BuildContext context) => Semantics(
        // Its own TalkBack node, also when the map around it has no tap action to keep it apart.
        container: true,
        button: true,
        label: stand.name,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (d) => onTapAt(d.globalPosition),
          child: Container(
            width: size,
            height: size,
            alignment: Alignment.center,
            child: Container(
              width: 18,
              height: 18,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: DL.teal,
                borderRadius: BorderRadius.circular(5),
                border: Border.all(color: DL.card, width: 2),
              ),
              child: const Text('T',
                  textScaler: TextScaler.noScaling,
                  style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w800, height: 1)),
            ),
          ),
        ),
      );
}

class _TaxiRadarPainter extends CustomPainter {
  _TaxiRadarPainter({required this.center, required this.radius, required this.cabs, required this.picked, required this.labels});
  final Offset center;
  final double radius;
  final List<Offset> cabs;
  final Offset? picked;
  final List<String> labels;

  @override
  void paint(Canvas canvas, Size size) {
    final c = center, r = radius;
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..color = const Color(0xFF2B3B40);
    for (final m in TaxiRadar.rings) {
      canvas.drawCircle(c, r * m / TaxiRadar.range, ring);
    }
    // Soft glow under each taxi so busy areas read at a glance.
    final glow = Paint()
      ..color = DL.led.withValues(alpha: 0.16)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 10);
    for (final p in cabs) {
      canvas.drawCircle(p, 13, glow);
    }
    // Ring labels in walking minutes, at the bottom right of each ring.
    for (final (i, m) in TaxiRadar.rings.indexed) {
      final k = r * m / TaxiRadar.range * 0.707;
      final tp = TextPainter(
        text: TextSpan(text: labels[i], style: const TextStyle(color: DL.ledDim, fontSize: 10, fontWeight: FontWeight.w600)),
        textDirection: TextDirection.ltr,
      )..layout();
      final box = Rect.fromCenter(center: c + Offset(k, k), width: tp.width + 12, height: tp.height + 4);
      final rr = RRect.fromRectAndRadius(box, const Radius.circular(8));
      canvas.drawRRect(rr, Paint()..color = DL.board);
      canvas.drawRRect(rr, ring);
      tp.paint(canvas, box.topLeft + const Offset(6, 2));
    }
    final body = Paint()..color = DL.led;
    final edge = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..color = DL.ink;
    final roof = Paint()..color = DL.ink;
    for (final p in cabs) {
      final car = RRect.fromRectAndRadius(Rect.fromCenter(center: p, width: 14, height: 9), const Radius.circular(3));
      canvas.drawRRect(car, body);
      canvas.drawRRect(car, edge);
      canvas.drawRRect(
          RRect.fromRectAndRadius(Rect.fromCenter(center: p + const Offset(0, -5.5), width: 6, height: 3), const Radius.circular(1)),
          roof);
    }
    if (picked != null) {
      canvas.drawCircle(
          picked!,
          13,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.5
            ..color = DL.card);
    }
    // You are here.
    canvas.drawCircle(c, 15, Paint()..color = DL.teal.withValues(alpha: 0.3));
    canvas.drawCircle(c, 8, Paint()..color = DL.card);
    canvas.drawCircle(
        c,
        8,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4
          ..color = DL.teal);
    for (final (label, off) in [('N', Offset(0, -r - 11)), ('E', Offset(r + 11, 0)), ('S', Offset(0, r + 11)), ('W', Offset(-r - 11, 0))]) {
      final tp = TextPainter(
        text: TextSpan(text: label, style: const TextStyle(color: DL.card, fontSize: 12, fontWeight: FontWeight.w800)),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, c + off - Offset(tp.width / 2, tp.height / 2));
    }
  }

  @override
  bool shouldRepaint(_TaxiRadarPainter old) =>
      old.cabs != cabs || old.picked != picked || old.center != center || old.radius != radius;
}

/// Shown once after an update: the release notes of this version, until the user closes it.
class WhatsNewCard extends ConsumerWidget {
  const WhatsNewCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(stringsProvider);
    final version = ref.watch(releaseVersionProvider);
    final t = Theme.of(context).textTheme;
    return Panel(
      color: DL.mint,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 4, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.auto_awesome_outlined, color: DL.ink),
                const SizedBox(width: 10),
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(s.whatsNewTitle(version), style: t.titleMedium?.copyWith(color: DL.ink)),
                  ),
                ),
                IconButton(
                  tooltip: s.whatsNewClose,
                  color: DL.ink,
                  icon: const Icon(Icons.close),
                  onPressed: () =>
                      ref.read(favoritesProvider.notifier).update((f) => f.copyWith(seenVersion: version)),
                ),
              ],
            ),
            for (final line in s.whatsNewNotes)
              Padding(
                padding: const EdgeInsets.only(top: 4, right: 12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('•  ', style: t.bodyMedium?.copyWith(color: DL.ink)),
                    Expanded(child: Text(line, style: t.bodyMedium?.copyWith(color: DL.ink))),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
