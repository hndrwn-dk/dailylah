import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../last_ride.dart';
import '../models.dart';
import '../providers.dart';
import '../special_day.dart';
import 'special_day.dart';
import 'today.dart' show openTaxis;
import 'widgets.dart';

/// "Last way home tonight": when the last bus and the last train of the trip go and when to leave for them; after
/// the last one, when the first ones start and a taxi instead.
class LastRideCard extends ConsumerWidget {
  const LastRideCard({super.key, required this.state, required this.from, required this.now, this.bus, this.train, this.planned = false});
  final NightState state;
  final Place from;
  final DateTime now;
  final NightWay? bus, train;

  /// For a trip planned for later: "Leave by" also when that is past now.
  final bool planned;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(stringsProvider);
    final t = Theme.of(context).textTheme;
    Widget row(Widget chip, String title, String sub) => MergeSemantics(
          child: Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Row(
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: 62, maxWidth: 96),
                  child: Align(alignment: Alignment.centerLeft, widthFactor: 1, child: chip),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: t.bodyLarge?.copyWith(fontWeight: FontWeight.w700)),
                      Text(sub, style: t.bodySmall),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
    Widget? rowOf(NightWay? way, {required bool isBus}) {
      final ride = state == NightState.last ? way?.last : way?.next;
      if (way == null || ride == null) return null;
      final chip = isBus ? BusPlate(ride.name) : LineChip(ride.name);
      final time = s.clock12(ride.at);
      if (state != NightState.last) return row(chip, isBus ? s.firstBusAt(time) : s.firstTrainAt(time), ride.from);
      if (way.later && !way.coming && now.isAfter(ride.at)) {
        return row(chip, s.mayRunLaterTonight, s.usualLast(bus: isBus, time: time, from: ride.from));
      }
      final sub = now.isAfter(ride.at)
          ? (way.running ? s.lastRideLate(ride.from) : s.lastRideGone(ride.from))
          : planned || !now.isAfter(way.leaveBy!)
              ? s.leaveByFrom(s.clock12(way.leaveBy!), ride.from)
              : s.lastRideIn(ride.at.difference(now).inMinutes, ride.from);
      return row(chip, way.later && !now.isAfter(ride.at) ? s.timeMayRunLater(time) : time, sub);
    }

    final rows = [
      if (rowOf(bus, isBus: true) case final r?) r,
      if (rowOf(train, isBus: false) case final r?) r,
    ];
    final late = LateRides.on(ref.watch(specialDaysProvider).value ?? const [], now);
    final special = !late.anyBus || state != NightState.last
        ? null
        : ref.watch(specialCardsProvider).where((c) => c.extras.any(late.entries.contains)).firstOrNull;
    final (hasBus, hasTrain) = (bus != null, train != null);
    return Panel(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.nights_stay_outlined),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    switch (state) {
                      NightState.last => planned ? s.lastWayHome : s.lastWayHomeTonight,
                      NightState.gone => s.lastRidesGone(bus: hasBus, train: hasTrain),
                      NightState.notYet => s.firstRides(bus: hasBus, train: hasTrain),
                    },
                    style: t.titleMedium,
                  ),
                ),
              ],
            ),
            ...rows,
            if (special != null && hasBus) ...[
              const SizedBox(height: 10),
              Text(s.busesLaterNote(sure: late.certain), style: t.bodySmall),
            ],
            if (special != null)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  style: TextButton.styleFrom(padding: EdgeInsets.zero, minimumSize: const Size(48, 48)),
                  onPressed: () => showSpecialDaySheet(context, special),
                  child: Text(s.specialLateLink(special.name)),
                ),
              ),
            if (state != NightState.last) ...[
              const SizedBox(height: 12),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                icon: const Icon(Icons.local_taxi_outlined),
                label: Text(s.taxiInstead),
                onPressed: () => openTaxis(context, from),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
