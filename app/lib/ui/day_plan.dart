// The plan for today on the Today tab: a row that says where the day is spent, and the sheet that
// changes it (the office, working from home, a saved place, a place found by search, or several
// stops: their card on Today and the page that edits them).
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../logic.dart';
import '../models.dart';
import '../providers.dart';
import 'address_picker.dart';
import 'theme.dart';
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
    final what = workingFromHome(fav, now)
        ? s.dayPlanHome
        : spent == null
            ? s.dayPlanDayOff
            : stops != null
                ? s.stopsCount(stops.stops.length)
                : placeTitle(s.placeLabel, spent);
    final picked = todayPlan(fav, now) != null;
    final label = s.dayPlanRow(what);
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
                    Expanded(child: Text(label, style: t.titleSmall?.copyWith(color: picked ? DL.ink : null))),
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

Future<void> showDayPlanSheet(BuildContext context) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => const DayPlanSheet(),
    );

/// Where are you today? The office, working from home, a saved place, a searched place, or back
/// to the usual day. The pick is kept for today only ([Favorites.dayPlan]).
class DayPlanSheet extends ConsumerWidget {
  const DayPlanSheet({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(stringsProvider);
    final t = Theme.of(context).textTheme;
    final fav = ref.watch(favoritesProvider);
    final now = ref.watch(clockProvider).value ?? DateTime.now();
    final plan = todayPlan(fav, now);
    final shift = commutePlace(fav, now);
    final nightWorker = shift != null && isOvernight(fav, shift);
    final office = fav.places[PlaceKind.work] ?? fav.places[PlaceKind.school];
    final today = dateOnly(now);

    // The sheet closes at once and the save follows: a pop after a slow save could close
    // whatever page was opened meanwhile.
    Future<void> pick(DayPlan? p) async {
      final notifier = ref.read(favoritesProvider.notifier);
      Navigator.of(context).pop();
      await notifier.setDayPlan(p);
    }

    Widget option({required bool on, required IconData icon, required String title, required VoidCallback onTap}) =>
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
                      Expanded(child: Text(title, style: t.titleMedium?.copyWith(color: on ? DL.ink : null))),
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
          Text(s.dayPlanTitle, style: t.titleLarge),
          const SizedBox(height: 4),
          Text(nightWorker ? s.dayPlanSubNight : s.dayPlanSub, style: t.bodyMedium?.copyWith(color: DL.muted(context))),
          const SizedBox(height: 14),
          if (office != null)
            option(
              on: plan?.kind == DayPlanKind.office,
              icon: office.kind == PlaceKind.school ? Icons.school_outlined : Icons.work_outline,
              title: placeTitle(s.placeLabel, office),
              onTap: () => pick(DayPlan(day: today, kind: DayPlanKind.office)),
            ),
          option(
            on: plan?.kind == DayPlanKind.home,
            icon: Icons.home_work_outlined,
            title: s.dayPlanHome,
            onTap: () => pick(DayPlan(day: today, kind: DayPlanKind.home)),
          ),
          for (final p in fav.extraPlaces)
            option(
              on: plan?.kind == DayPlanKind.place && _same(p, plan?.place),
              icon: Icons.star_outline,
              title: placeTitle(s.placeLabel, p),
              onTap: () => pick(DayPlan(day: today, kind: DayPlanKind.place, place: p)),
            ),
          // A searched place that is today's plan stays listed, so the sheet shows what is picked.
          if (plan?.kind == DayPlanKind.place && !fav.extraPlaces.any((p) => _same(p, plan?.place)))
            option(on: true, icon: Icons.place_outlined, title: placeTitle(s.placeLabel, plan!.place!), onTap: () => pick(plan)),
          option(
            on: plan?.kind == DayPlanKind.stops,
            icon: Icons.route_outlined,
            title: plan?.kind == DayPlanKind.stops
                ? '${s.stopsTitle} · ${plan!.stops.length}'
                : s.stopsTitle,
            onTap: () {
              final nav = Navigator.of(context)..pop();
              nav.push(MaterialPageRoute<void>(builder: (_) => const StopsPage()));
            },
          ),
          option(
            on: false,
            icon: Icons.search,
            title: s.dayPlanSearch,
            onTap: () async {
              final nav = Navigator.of(context);
              final notifier = ref.read(favoritesProvider.notifier);
              // This sheet's own route: only it is closed, whatever else is open by then.
              final sheet = ModalRoute.of(context);
              final hit = await nav.push<AddressHit>(
                MaterialPageRoute(builder: (_) => AddressPickerPage(title: s.dayPlanSearch, places: true)),
              );
              // "Use my current location" is not a plan: a plan names a place, never a position.
              if (hit == null || hit.here) return;
              if (sheet != null && sheet.isActive) nav.removeRoute(sheet);
              await notifier.setDayPlan(DayPlan(
                day: today,
                kind: DayPlanKind.place,
                place: _placeOf(hit),
              ));
            },
          ),
          if (plan != null)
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
      final name = i < n ? '${i + 1}. ${placeTitle(s.placeLabel, p)}' : placeTitle(s.placeLabel, p);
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
                  onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const StopsPage())),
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

/// Edits today's stops: add a saved or searched place, move or remove one. Each change is saved at
/// once; finished stops stay as they are. Without any stop left the day is the usual one again.
class StopsPage extends ConsumerWidget {
  const StopsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(stringsProvider);
    final t = Theme.of(context).textTheme;
    final fav = ref.watch(favoritesProvider);
    final now = ref.watch(clockProvider).value ?? DateTime.now();

    // A single place already planned for today is the first stop.
    (List<Place>, int, DateTime) current() {
      final plan = todayPlan(ref.read(favoritesProvider), now);
      return switch (plan?.kind) {
        DayPlanKind.stops => (plan!.stops, plan.done, plan.day),
        DayPlanKind.place => ([plan!.place!], 0, plan.day),
        _ => (const [], 0, dateOnly(now)),
      };
    }

    final (stops, done, _) = current();
    final full = stops.length >= DayPlan.maxStops;

    Future<void> save(List<Place> next) {
      final (_, done, day) = current();
      return ref.read(favoritesProvider.notifier).setDayPlan(
          next.isEmpty ? null : DayPlan(day: day, kind: DayPlanKind.stops, stops: next).withDone(done));
    }

    void add(Place p) {
      final (stops, done, _) = current();
      // The same place twice in a row is a double tap, not a trip. A finished stop can come again.
      if (stops.length >= DayPlan.maxStops || (stops.length > done && _same(p, stops.last))) return;
      save([...stops, p]);
    }

    void move(int i, int to) {
      final next = [...current().$1];
      next.insert(to, next.removeAt(i));
      save(next);
    }

    final saved = [
      for (final k in const [PlaceKind.work, PlaceKind.school])
        if (fav.places[k] case final p? when p.hasPosition) p,
      ...fav.extraPlaces.where((p) => p.hasPosition),
    ];

    return Scaffold(
      appBar: AppBar(title: Text(s.stopsTitle)),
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
                      else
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
                  ),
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
