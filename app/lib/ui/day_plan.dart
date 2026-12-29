// The plan for today and the next six days on the Today tab: a row that says where the day is spent, and
// the sheet that changes it for the day picked (the office, working from home, a saved place, a place found by search, or several
// stops: their card on Today and the page that edits them).
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n.dart';
import '../logic.dart';
import '../models.dart';
import '../providers.dart';
import 'address_picker.dart';
import 'theme.dart';
import 'visit_plan.dart';
import 'widgets.dart';

/// "Today: Office" with a down arrow; a tap opens [DayPlanSheet].
class DayPlanRow extends ConsumerWidget {
  const DayPlanRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(stringsProvider);
    final t = Theme.of(context).textTheme;
    final fav = ref.watch(favoritesProvider);
    final now = ref.watch(clockProvider).value ?? DateTime.now();
    final spent = dayPlace(fav, now, ref.watch(daysOffProvider));
    final stops = dayStops(fav, now);
    String name(DayPlan p) => _planName(s, fav, p, watchVisits(ref, p).firstOrNull);
    final what = workingFromHome(fav, now)
        ? s.dayPlanHome
        : spent == null
            ? s.dayPlanDayOff
            : stops != null
                ? s.stopsCount(stops.stops.length)
                : dayVisit(fav, now) != null
                    ? s.stopWithTime(placeTitle(s.placeLabel, spent), spent.visitAt!.format())
                    : _officeName(s, placeTitle(s.placeLabel, spent), shiftOf(fav, todayPlan(fav, now)?.shift));
    final row = s.dayPlanRow(what);
    final day = planDay(fav, now);
    // A day the pattern fills in is a usual one.
    final plan = todayPlan(fav, now);
    final picked = plan != null && pickedOn(fav, plan.day) != null;
    final nextDay = DateTime(day.year, day.month, day.day + 1);
    final next = planOn(fav, nextDay);
    // During a shift over midnight the next day has already begun: it goes by its own name.
    final tomorrow = switch (next) {
      null => null,
      final p when nextDay == dateOnly(now) => s.dayPlanOn(s.dayLong[nextDay.weekday - 1], name(p)),
      final p => s.dayPlanTomorrow(name(p)),
    };
    final label = [row, if (tomorrow != null) tomorrow].join('. ');
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Semantics(
        button: true,
        label: label,
        excludeSemantics: true,
        onTap: () => showDayPlanSheet(context),
        child: Material(
          color: picked ? DL.amber : Theme.of(context).colorScheme.surfaceContainerLowest,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(DL.radius),
            side: BorderSide(color: DL.edge(context), width: DL.stroke),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => showDayPlanSheet(context),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: kMinInteractiveDimension),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                child: Row(
                  children: [
                    Icon(Icons.event_available_outlined, size: 20, color: picked ? DL.ink : null),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(row, style: t.titleSmall?.copyWith(color: picked ? DL.ink : null)),
                          if (tomorrow != null)
                            Text(tomorrow, style: t.bodySmall?.copyWith(color: picked ? DL.ink : DL.muted(context))),
                        ],
                      ),
                    ),
                    Icon(Icons.expand_more, color: picked ? DL.ink : DL.muted(context)),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// What a plan says in a few words: "Working from home", "4 stops", or its place, with the time to be there and to
/// leave ([visit]) when it has one.
String _planName(S s, Favorites fav, DayPlan p, [Visit? visit]) => switch (p.kind) {
      DayPlanKind.home => s.dayPlanHome,
      DayPlanKind.stops => s.stopsCount(p.stops.length),
      DayPlanKind.place when p.place!.visitAt != null => visit == null
          ? s.stopWithTime(placeTitle(s.placeLabel, p.place!), p.place!.visitAt!.format())
          : s.visitPlannedLeave(placeTitle(s.placeLabel, p.place!), p.place!.visitAt!.format(), visitClock(visit.leave)),
      DayPlanKind.place => placeTitle(s.placeLabel, p.place!),
      DayPlanKind.office => _officeName(
          s, placeTitle(s.placeLabel, (fav.places[PlaceKind.work] ?? fav.places[PlaceKind.school])!), shiftOf(fav, p.shift)),
      DayPlanKind.off => s.dayPlanDayOff,
    };

/// "Work", or "Work · Night" with a shift.
String _officeName(S s, String place, Shift? shift) => shift == null ? place : s.shiftAt(place, shift.name);

Future<void> showDayPlanSheet(BuildContext context) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => const DayPlanSheet(),
    );

/// Where are you today, or on one of the next six days? The office, working from home, a saved place,
/// a searched place, several stops, a day off, or back to the usual day. With [Favorites.shifts], one of
/// them in place of the office. A pick is kept for its own day only
/// ([Favorites.dayPlans]). Picking for today closes the sheet; for another day it stays, to go on
/// with the week.
class DayPlanSheet extends ConsumerStatefulWidget {
  const DayPlanSheet({super.key});

  @override
  ConsumerState<DayPlanSheet> createState() => _DayPlanSheetState();
}

class _DayPlanSheetState extends ConsumerState<DayPlanSheet> {
  /// The day picked in the row of days; null is today.
  DateTime? _day;

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(stringsProvider);
    final t = Theme.of(context).textTheme;
    final fav = ref.watch(favoritesProvider);
    final now = ref.watch(clockProvider).value ?? DateTime.now();
    final today = planDay(fav, now);
    final days = [for (var i = 0; i <= DayPlan.daysAhead; i++) DateTime(today.year, today.month, today.day + i)];
    // A day that is over while the sheet is open gives way to today.
    final day = days.contains(_day) ? _day! : today;
    final ahead = day != today;
    final dayName = s.dayLong[day.weekday - 1];
    final plan = planOn(fav, day);
    final office = fav.places[PlaceKind.work] ?? fav.places[PlaceKind.school];
    final shift = plan?.kind == DayPlanKind.office
        ? office
        : ahead
        ? [fav.places[PlaceKind.work], fav.places[PlaceKind.school]]
            .nonNulls
            .where((p) => p.days.contains(day.weekday))
            .firstOrNull
        : commutePlace(fav, now);
    final nightWorker = shift != null && isOvernight(fav, shift, day);

    // For today the sheet closes at once and the save follows: a pop after a slow save could close
    // whatever page was opened meanwhile.
    Future<void> pick(DayPlan? p) async {
      final notifier = ref.read(favoritesProvider.notifier);
      if (!ahead) Navigator.of(context).pop();
      await (p == null ? notifier.clearDayPlan(day) : notifier.setDayPlan(p));
    }

    final shifts = fav.places[PlaceKind.work] == null ? const <Shift>[] : fav.shifts;

    Widget dayChip(DateTime d) {
      final name = d == today ? s.dayPlanToday : s.dayShort[d.weekday - 1];
      final changed = pickedOn(fav, d) != null;
      return ChoiceChip(
        label: Text(name, semanticsLabel: changed ? s.dayPlanChanged(name) : null),
        avatar: changed ? Icon(Icons.circle, size: 10, color: d == day ? DL.ink : null) : null,
        showCheckmark: false,
        selected: d == day,
        onSelected: (_) => setState(() => _day = d),
      );
    }

    Widget option(
            {required bool on,
            required IconData icon,
            required String title,
            String? sub,
            String? subSpoken,
            required VoidCallback onTap}) =>
        Panel(
          margin: const EdgeInsets.only(bottom: 12),
          color: on ? DL.mint : null,
          child: Semantics(
            button: true,
            selected: on,
            child: InkWell(
              onTap: onTap,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: kMinInteractiveDimension),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Row(
                    children: [
                      Icon(icon, color: on ? DL.ink : null),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(title, style: t.titleMedium?.copyWith(color: on ? DL.ink : null)),
                            if (sub != null)
                              Text(sub,
                                  semanticsLabel: subSpoken,
                                  style: t.bodyMedium?.copyWith(color: on ? DL.ink : DL.muted(context))),
                          ],
                        ),
                      ),
                      if (on) const Icon(Icons.check_circle, color: DL.ink),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );

    return SafeArea(
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        children: [
          Text(ahead ? s.dayPlanTitleOn(dayName) : s.dayPlanTitle, style: t.titleLarge),
          const SizedBox(height: 8),
          Wrap(spacing: 8, children: [for (final d in days) dayChip(d)]),
          const SizedBox(height: 4),
          Text(
            switch ((nightWorker, ahead)) {
              (true, true) => s.dayPlanSubNightAhead(dayName),
              (true, false) => s.dayPlanSubNight,
              (false, true) => s.dayPlanSubAhead,
              (false, false) => s.dayPlanSub,
            },
            style: t.bodyMedium?.copyWith(color: DL.muted(context)),
          ),
          const SizedBox(height: 14),
          if (shifts.isNotEmpty)
            for (final x in shifts)
              option(
                on: plan?.kind == DayPlanKind.office && plan?.shift == x.id,
                icon: Icons.work_outline,
                title: s.shiftAt(placeTitle(s.placeLabel, office!), x.name),
                sub: s.shiftTimes(x.go.format(), x.back.format()),
                subSpoken: s.shiftTimesSpoken(x.go.format(), x.back.format()),
                onTap: () => pick(DayPlan(day: day, kind: DayPlanKind.office, shift: x.id)),
              ),
          // With shifts, a day at the usual times is only listed while it is the pick.
          if (office != null && (shifts.isEmpty || (plan?.kind == DayPlanKind.office && plan?.shift == null)))
            option(
              on: plan?.kind == DayPlanKind.office,
              icon: office.kind == PlaceKind.school ? Icons.school_outlined : Icons.work_outline,
              title: placeTitle(s.placeLabel, office),
              onTap: () => pick(DayPlan(day: day, kind: DayPlanKind.office)),
            ),
          option(
            on: plan?.kind == DayPlanKind.off,
            icon: Icons.weekend_outlined,
            title: s.dayPlanDayOff,
            onTap: () => pick(DayPlan(day: day, kind: DayPlanKind.off)),
          ),
          option(
            on: plan?.kind == DayPlanKind.home,
            icon: Icons.home_work_outlined,
            title: s.dayPlanHome,
            onTap: () => pick(DayPlan(day: day, kind: DayPlanKind.home)),
          ),
          for (final p in fav.extraPlaces) ...[
            option(
              on: plan?.kind == DayPlanKind.place && _same(p, plan?.place),
              icon: Icons.star_outline,
              title: placeTitle(s.placeLabel, p),
              // Tapped again, the picked place keeps its time.
              onTap: () => pick(plan?.kind == DayPlanKind.place && _same(p, plan?.place)
                  ? plan
                  : DayPlan(day: day, kind: DayPlanKind.place, place: p)),
            ),
            if (plan?.kind == DayPlanKind.place && _same(p, plan?.place)) VisitPlanCard(plan: plan!),
          ],
          // A searched place that is the day's plan stays listed, so the sheet shows what is picked.
          if (plan?.kind == DayPlanKind.place && !fav.extraPlaces.any((p) => _same(p, plan?.place))) ...[
            option(on: true, icon: Icons.place_outlined, title: placeTitle(s.placeLabel, plan!.place!), onTap: () => pick(plan)),
            VisitPlanCard(plan: plan),
          ],
          option(
            on: plan?.kind == DayPlanKind.stops,
            icon: Icons.route_outlined,
            title: plan?.kind == DayPlanKind.stops
                ? '${s.stopsTitle} · ${plan!.stops.length}'
                : s.stopsTitle,
            onTap: () {
              final nav = Navigator.of(context);
              if (!ahead) nav.pop();
              nav.push(MaterialPageRoute<void>(builder: (_) => StopsPage(day: day)));
            },
          ),
          option(
            on: false,
            icon: Icons.search,
            title: s.dayPlanSearch,
            onTap: () async {
              final nav = Navigator.of(context);
              final notifier = ref.read(favoritesProvider.notifier);
              // This sheet's own route: only it is closed (for today), whatever else is open by then.
              final sheet = ModalRoute.of(context);
              final hit = await nav.push<AddressHit>(
                MaterialPageRoute(builder: (_) => AddressPickerPage(title: s.dayPlanSearch, places: true)),
              );
              // "Use my current location" is not a plan: a plan names a place, never a position.
              if (hit == null || hit.here) return;
              if (!ahead && sheet != null && sheet.isActive) nav.removeRoute(sheet);
              await notifier.setDayPlan(DayPlan(
                day: day,
                kind: DayPlanKind.place,
                place: _placeOf(hit),
              ));
            },
          ),
          if (pickedOn(fav, day) != null)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                icon: const Icon(Icons.undo),
                label: Text(s.dayPlanUsual),
                onPressed: () => pick(null),
              ),
            ),
        ],
      ),
    );
  }
}

bool _same(Place a, Place? b) => b != null && a.lat == b.lat && a.lng == b.lng && a.name == b.name;

/// The plan's own copy of a searched place.
Place _placeOf(AddressHit hit) => Place(
      kind: PlaceKind.other,
      name: hit.name ?? shortAddress(hit.label),
      address: hit.label,
      postal: hit.postal.isEmpty ? null : hit.postal,
      addrLat: hit.lat,
      addrLng: hit.lng,
    );

/// Today's stops in order, then home, with the next one marked, and "Done at (the next stop)". Only that tap moves
/// the list on: a position never does.
class StopsCard extends ConsumerWidget {
  const StopsCard({super.key, required this.plan, this.here = false});
  final DayPlan plan;

  /// The phone is at the next stop (this open's position): the trip there is hidden.
  final bool here;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(stringsProvider);
    final t = Theme.of(context).textTheme;
    final n = plan.stops.length;
    final muted = DL.muted(context);
    final home = ref.watch(favoritesProvider.select((f) => f.places[PlaceKind.home]));
    // When to leave for the next stop, when it has a time.
    final visit = here
        ? null
        : watchVisits(ref, plan).where((v) => v.stop == plan.done).firstOrNull;

    Future<void> go(int done) async {
      final now = DateTime.now();
      // A mode picked for this trip (the car, say) holds for the next one. Not Walk: it may be far.
      final fav = ref.read(favoritesProvider);
      final clock = ref.read(clockProvider).value ?? now;
      final before = dayEnds(cardFor(clock, fav), fav, clock);
      final habits = ref.read(habitsProvider.notifier);
      final modes = ref.read(modeOverrideProvider.notifier);
      ref.read(showTripAnywayProvider.notifier).state = false;
      final saved = ref.read(favoritesProvider.notifier).setStopsDone(done);
      final next = ref.read(favoritesProvider);
      final after = dayEnds(cardFor(clock, next), next, clock);
      if ((before.from, before.to, after.from, after.to) case (final a?, final b?, final c?, final d?)) {
        final mode = modes.state[plannedModeKey(a, b)];
        final key = plannedModeKey(c, d);
        if (done > plan.done && mode != null && mode != TravelMode.walk && !modes.state.containsKey(key)) {
          modes.state = {...modes.state, key: mode};
        }
      }
      await saved;
      // A trip still being timed to the stop just finished is over.
      if (done > plan.done) {
        final at = plan.stops[plan.done];
        await habits.arrivedNear(at.lat, at.lng, now);
      }
    }

    // Home, the end of the list, has no number and is never "done".
    Widget row(int i, Place p) {
      final title = placeTitle(s.placeLabel, p);
      final timed = i < n && p.visitAt != null ? s.stopWithTime(title, p.visitAt!.format()) : title;
      final name = i < n ? '${i + 1}. $timed' : title;
      final done = i < plan.done, next = i == plan.done;
      return Semantics(
        label: done ? s.stopRowDone(name) : next ? s.stopRowNext(name) : name,
        excludeSemantics: true,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(done ? Icons.check_circle : next ? Icons.arrow_circle_right : i < n ? Icons.circle_outlined : Icons.home_outlined,
                  size: 20, color: next ? DL.goText(context) : muted),
              const SizedBox(width: 10),
              Expanded(
                child: Text(name,
                    style: t.bodyMedium?.copyWith(
                        color: done ? muted : null, fontWeight: next ? FontWeight.w800 : null)),
              ),
              if (next) ...[
                const SizedBox(width: 8),
                Text(s.stopNextTag, style: t.labelMedium?.copyWith(color: DL.goText(context))),
              ],
            ],
          ),
        ),
      );
    }

    return Panel(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(plan.done < n ? s.stopOf(plan.done + 1, n) : s.stopsAllDone, style: t.titleMedium),
            if (here) Text(s.stopHere, style: t.bodyMedium),
            if (visit != null)
              Text(s.visitLeave(TimeOfDayHM(visit.leave.hour, visit.leave.minute).format(), visit.minutes), style: t.bodyMedium),
            const SizedBox(height: 6),
            for (final (i, p) in plan.stops.indexed) row(i, p),
            if (home != null) row(n, home),
            if (plan.done < n) ...[
              const SizedBox(height: 8),
              FilledButton.icon(
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                icon: const Icon(Icons.check),
                label: Text(s.stopDone(placeTitle(s.placeLabel, plan.stops[plan.done]))),
                onPressed: () => go(plan.done + 1),
              ),
            ],
            Wrap(
              children: [
                TextButton(
                  style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                  onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => StopsPage(day: plan.day))),
                  child: Text(s.stopsEdit),
                ),
                if (plan.done > 0)
                  TextButton(
                    style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                    onPressed: () => go(plan.done - 1),
                    child: Text(s.stopBack),
                  ),
                if (here)
                  TextButton(
                    style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                    onPressed: () => ref.read(showTripAnywayProvider.notifier).state = true,
                    child: Text(s.showTripAnyway),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Edits the stops of [day] (a date): add a saved or searched place, move or remove one. Each change is saved at
/// once; finished stops stay as they are. Without any stop left the day is the usual one again.
class StopsPage extends ConsumerWidget {
  const StopsPage({super.key, required this.day});
  final DateTime day;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(stringsProvider);
    final t = Theme.of(context).textTheme;
    final fav = ref.watch(favoritesProvider);
    final now = ref.watch(clockProvider).value ?? DateTime.now();

    // A single place already planned for the day is the first stop.
    (List<Place>, int) current() {
      final plan = planOn(ref.read(favoritesProvider), day);
      return switch (plan?.kind) {
        DayPlanKind.stops => (plan!.stops, plan.done),
        DayPlanKind.place => ([plan!.place!], 0),
        _ => (const [], 0),
      };
    }

    final (stops, done) = current();
    final full = stops.length >= DayPlan.maxStops;
    final visits = {
      for (final v in watchVisits(ref, planOn(fav, day))) v.stop: v,
    };

    Future<void> save(List<Place> next) {
      final (_, done) = current();
      final notifier = ref.read(favoritesProvider.notifier);
      return next.isEmpty
          ? notifier.clearDayPlan(day)
          : notifier.setDayPlan(DayPlan(day: day, kind: DayPlanKind.stops, stops: next).withDone(done));
    }

    void add(Place p) {
      final (stops, done) = current();
      // The same place twice in a row is a double tap, not a trip. A finished stop can come again.
      if (stops.length >= DayPlan.maxStops || (stops.length > done && _same(p, stops.last))) return;
      save([...stops, p]);
    }

    void move(int i, int to) {
      final next = [...current().$1];
      next.insert(to, next.removeAt(i));
      save(next);
    }

    Future<void> pickTime(int i) async {
      final p = current().$1[i];
      final picked = await pickVisitTime(context, s.visitPick, p.visitAt);
      if (picked == null) return;
      final next = [...current().$1];
      // The list may have changed behind the picker (midnight): only the stop it was opened for.
      if (i >= next.length || !identical(next[i], p)) return;
      next[i] = p.withVisit(picked);
      await save(next);
    }

    Future<void> suggest() async {
      final (stops, done) = current();
      final hit = shorterOrder(ref.read(favoritesProvider).places[PlaceKind.home], stops, done);
      if (hit == null) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(s.orderFine)));
        return;
      }
      final ok = await showModalBottomSheet<bool>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (_) => StopOrderSheet(stops: stops, order: hit.order, saved: hit.saved),
      );
      if (ok != true || !identical(current().$1, stops)) return;
      await save([...stops.take(done), for (final i in hit.order) stops[i]]);
    }

    final saved = [
      for (final k in const [PlaceKind.work, PlaceKind.school])
        if (fav.places[k] case final p? when p.hasPosition) p,
      ...fav.extraPlaces.where((p) => p.hasPosition),
    ];

    return Scaffold(
      appBar: AppBar(
          title: Text(day == planDay(fav, now) ? s.stopsTitle : s.stopsTitleOn(s.dayLong[day.weekday - 1]))),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
          children: [
            Text(s.stopsSub, style: t.bodyMedium?.copyWith(color: DL.muted(context))),
            const SizedBox(height: 14),
            if (stops.isEmpty) Text(s.stopsEmpty, style: t.bodyLarge),
            for (final (i, p) in stops.indexed)
              Panel(
                margin: const EdgeInsets.only(bottom: 12),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 6, 4, 6),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Text('${i + 1}. ${placeTitle(s.placeLabel, p)}', style: t.titleMedium),
                      ),
                      if (i < done)
                        Text(s.done, style: t.bodySmall)
                      else ...[
                        Row(
                          children: [
                            Flexible(
                              child: TextButton.icon(
                                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                                icon: const Icon(Icons.schedule),
                                label: Text(p.visitAt == null ? s.visitAdd : s.visitAt(p.visitAt!.format())),
                                onPressed: () => pickTime(i),
                              ),
                            ),
                            if (p.visitAt != null)
                              IconButton(
                                tooltip: s.visitClear(placeTitle(s.placeLabel, p)),
                                icon: const Icon(Icons.close),
                                onPressed: () => save([...current().$1]..[i] = p.withVisit(null)),
                              ),
                          ],
                        ),
                        if (visits[i] case final v?)
                          Text(s.visitLeave(visitClock(v.leave), v.minutes), style: t.bodyMedium),
                        Row(
                          children: [
                            IconButton(
                              tooltip: s.stopUp(placeTitle(s.placeLabel, p)),
                              icon: const Icon(Icons.arrow_upward),
                              onPressed: i > done ? () => move(i, i - 1) : null,
                            ),
                            IconButton(
                              tooltip: s.stopDown(placeTitle(s.placeLabel, p)),
                              icon: const Icon(Icons.arrow_downward),
                              onPressed: i < stops.length - 1 ? () => move(i, i + 1) : null,
                            ),
                            const Spacer(),
                            IconButton(
                              tooltip: s.stopRemove(placeTitle(s.placeLabel, p)),
                              icon: const Icon(Icons.delete_outline),
                              onPressed: () => save([...current().$1]..removeAt(i)),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            if (stops.length - done >= 2)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                  icon: const Icon(Icons.route_outlined),
                  label: Text(s.orderSuggest),
                  onPressed: suggest,
                ),
              ),
            const SizedBox(height: 8),
            if (full)
              Text(s.stopsFull(DayPlan.maxStops), style: t.bodyMedium)
            else ...[
              Text(s.stopsAdd, style: t.titleMedium),
              for (final p in saved)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.add_circle_outline),
                  title: Text(placeTitle(s.placeLabel, p)),
                  onTap: () => add(p),
                ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.search),
                title: Text(s.dayPlanSearch),
                onTap: () async {
                  final hit = await Navigator.of(context).push<AddressHit>(
                    MaterialPageRoute(builder: (_) => AddressPickerPage(title: s.dayPlanSearch, places: true)),
                  );
                  // A stop names a place, never the phone's position.
                  if (hit == null || hit.here || !context.mounted) return;
                  add(_placeOf(hit));
                },
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// A shorter order for the stops still to come ([shorterOrder]): shown first, used only on a tap (pops true).
class StopOrderSheet extends ConsumerWidget {
  const StopOrderSheet({super.key, required this.stops, required this.order, required this.saved});
  final List<Place> stops;
  final List<int> order;

  /// Metres less in straight lines; not positive when only the visit times ask for it.
  final double saved;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(stringsProvider);
    final t = Theme.of(context).textTheme;
    final done = stops.length - order.length;
    final shorter = saved >= orderMinMetres;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(shorter ? s.orderTitle : s.orderTimesTitle, style: t.titleMedium),
          const SizedBox(height: 4),
          Text(shorter ? s.orderSaves(s.metres(saved)) : s.orderTimesSub, style: t.bodyMedium),
          const SizedBox(height: 12),
          for (final (i, at) in order.indexed)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Text(() {
                final p = stops[at], title = placeTitle(s.placeLabel, p);
                return '${done + i + 1}. ${p.visitAt == null ? title : s.stopWithTime(title, p.visitAt!.format())}';
              }(), style: t.bodyLarge),
            ),
          const SizedBox(height: 12),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(s.orderUse),
          ),
        ],
      ),
    );
  }
}

/// Working from home today: a flat note in place of the commute (it opens nothing).
class WfhCard extends ConsumerWidget {
  const WfhCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(stringsProvider);
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerLowest,
          borderRadius: BorderRadius.circular(DL.radius),
          border: Border.all(color: DL.edge(context), width: DL.stroke),
        ),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(Icons.home_work_outlined),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(s.wfhCardTitle, style: t.titleMedium),
                    const SizedBox(height: 2),
                    Text(s.wfhCardSub, style: t.bodyMedium?.copyWith(color: DL.muted(context))),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
