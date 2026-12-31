// "Be there at 14.00" on a place planned for a day: when to leave home, and the way by bus and MRT.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../logic.dart';
import '../models.dart';
import '../providers.dart';
import '../special_day.dart';
import '../transit.dart';
import 'theme.dart';
import 'trip.dart';
import 'widgets.dart';

/// The time of day the rider has to be at a place; null when the picker is closed without one.
Future<TimeOfDayHM?> pickVisitTime(BuildContext context, String help, TimeOfDayHM? current) async {
  final cur = current ?? const TimeOfDayHM(10, 0);
  final t = await showTimePicker(
      context: context, initialTime: TimeOfDay(hour: cur.hour, minute: cur.minute), helpText: help);
  return t == null ? null : TimeOfDayHM(t.hour, t.minute);
}

/// The places of [plan] that have a time, with when to leave for each: the same times on Today, in the day
/// plan, on the stops page and (from the background check) in the reminder.
List<Visit> watchVisits(WidgetRef ref, DayPlan? plan) {
  final fav = ref.watch(favoritesProvider);
  final now = ref.watch(clockProvider).value ?? DateTime.now();
  return visitsOf(
    ref.watch(stringsProvider),
    fav,
    plan,
    logs: fav.learnHabits ? ref.watch(habitsProvider.select((h) => h.trips)) : const [],
    way: wayMinutesWith(ref.watch, today: plan?.day == planDay(fav, now)),
  );
}

String visitClock(DateTime t) => TimeOfDayHM(t.hour, t.minute).format();

/// Under the place picked for a day ([DayPlanKind.place]): its time, when to leave home, and the way.
/// On Today ([onToday]) without the way, which the trip below shows with live times.
class VisitPlanCard extends ConsumerWidget {
  const VisitPlanCard({super.key, required this.plan, this.onToday = false});
  final DayPlan plan;
  final bool onToday;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(stringsProvider);
    final t = Theme.of(context).textTheme;
    final fav = ref.watch(favoritesProvider);
    final now = ref.watch(clockProvider).value ?? DateTime.now();
    final place = plan.place!, time = place.visitAt;
    final title = placeTitle(s.placeLabel, place);
    final visit = watchVisits(ref, plan).firstOrNull;
    final today = plan.day == planDay(fav, now);
    final home = fav.places[PlaceKind.home];

    Future<void> save(TimeOfDayHM? at) async {
      // The plan may have changed behind the picker: only the place it was opened for.
      final cur = pickedOn(ref.read(favoritesProvider), plan.day);
      if (cur?.kind != DayPlanKind.place || !identical(cur!.place, place)) return;
      await ref.read(favoritesProvider.notifier)
          .setDayPlan(DayPlan(day: plan.day, kind: DayPlanKind.place, place: place.withVisit(at)));
    }

    // The ways the minutes come from; none when the usual time of this trip is known or it is no bus trip.
    final ends = visit == null ? null : (visit.from.lat, visit.from.lng, place.lat, place.lng);
    final ride = ends != null &&
        place.mode == TravelMode.transit &&
        distanceMeters(ends.$1, ends.$2, ends.$3, ends.$4) >= walkInsteadMetres;
    final way = !ride ? null : ref.watch(today ? tripWaysProvider(ends) : plannedWaysProvider(ends)).firstOrNull;
    final working = ride && way == null && ref.watch(transitNetProvider).isLoading;
    final late = visit != null && now.isAfter(visit.leave) && now.isBefore(visit.at.add(const Duration(minutes: visitLateMinutes)));

    return Panel(
      margin: EdgeInsets.only(bottom: onToday ? 16 : 12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (onToday && time != null) Text(s.stopWithTime(title, time.format()), style: t.titleMedium),
            if (visit != null && working)
              Text(s.visitWorking, style: t.bodyLarge)
            else if (visit != null) ...[
              Text(
                late
                    ? s.visitLate(visitClock(now.add(Duration(minutes: visit.minutes))))
                    : s.visitLeaveHome(visitClock(visit.leave)),
                style: t.titleLarge,
              ),
              if (!late) Text(s.visitTakes(visit.minutes, visitSpareMinutes), style: t.bodyMedium),
              if (place.mode == TravelMode.transit && ridesResting(visit.leave, visit.at))
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                      LateRides.on(ref.watch(specialDaysProvider).value ?? const [], visit.leave).anyBus
                          ? s.visitRestingLate
                          : s.visitResting, style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w700)),
                ),
              if (!onToday && way != null) ...[const SizedBox(height: 10), OptionLegs(option: way, live: false)],
              Text(
                  !today
                      ? s.visitEstimate(s.dayLong[plan.day.weekday - 1])
                      : leavesLater([visit], place, now) != null
                          ? s.visitEstimateLater(visitClock(liveFrom(visit.leave)))
                          : onToday
                              ? s.visitEstimateToday
                              : s.visitEstimateOnToday,
                  style: t.bodySmall?.copyWith(color: DL.muted(context))),
            ] else if (time != null && (home == null || !home.hasPosition))
              Text(s.visitNoHome, style: t.bodyMedium),
            Row(
              children: [
                Flexible(
                  child: TextButton.icon(
                    style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                    icon: const Icon(Icons.schedule),
                    label: Text(time == null ? s.visitAdd : s.visitAt(time.format())),
                    onPressed: () async {
                      final at = await pickVisitTime(context, s.visitPick, time);
                      if (at != null) await save(at);
                    },
                  ),
                ),
                if (time != null)
                  IconButton(tooltip: s.visitClear(title), icon: const Icon(Icons.close), onPressed: () => save(null)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
