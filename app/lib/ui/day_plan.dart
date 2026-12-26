// The plan for today on the Today tab: a row that says where the day is spent, and the sheet that
// changes it (the office, working from home, a saved place or a place found by search).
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
    final what = workingFromHome(fav, now)
        ? s.dayPlanHome
        : spent == null
            ? s.dayPlanDayOff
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

    bool same(Place a, Place? b) => b != null && a.lat == b.lat && a.lng == b.lng && a.name == b.name;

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
              on: plan?.kind == DayPlanKind.place && same(p, plan?.place),
              icon: Icons.star_outline,
              title: placeTitle(s.placeLabel, p),
              onTap: () => pick(DayPlan(day: today, kind: DayPlanKind.place, place: p)),
            ),
          // A searched place that is today's plan stays listed, so the sheet shows what is picked.
          if (plan?.kind == DayPlanKind.place && !fav.extraPlaces.any((p) => same(p, plan?.place)))
            option(on: true, icon: Icons.place_outlined, title: placeTitle(s.placeLabel, plan!.place!), onTap: () => pick(plan)),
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
                place: Place(
                  kind: PlaceKind.other,
                  name: hit.name ?? shortAddress(hit.label),
                  address: hit.label,
                  postal: hit.postal.isEmpty ? null : hit.postal,
                  addrLat: hit.lat,
                  addrLng: hit.lng,
                ),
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
