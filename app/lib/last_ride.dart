/// The last bus and the last train of the night, and the first ones after it. Pure functions, no Flutter, no I/O.
/// A time that is not known is not guessed: no card, no "gone".
library;

import 'dart:math' as math;

import 'logic.dart';
import 'models.dart';

/// Before this hour the day of service is still yesterday's.
const _dayStart = 4 * 60;

/// From here on the evening is late enough to say when the last ones go.
const lastRidesFrom = 22 * 60;

/// Minutes to spare at the stop, and from the gates to the platform.
const lastBusSpare = 1, lastTrainSpare = 4;

/// The day of service [now] belongs to, and the minutes since its midnight (0:30 am is 24:30 of the day before).
({DateTime day, int minutes}) serviceClock(DateTime now) {
  final m = now.hour * 60 + now.minute;
  final d = DateTime(now.year, now.month, now.day - (m < _dayStart ? 1 : 0));
  return (day: d, minutes: m < _dayStart ? m + 24 * 60 : m);
}

DateTime _at(DateTime day, int minutes) => DateTime(day.year, day.month, day.day, 0, minutes);

/// When a ride goes for the last time on this day of service, and when it goes first.
class RideEnds {
  const RideEnds({this.first, this.last, this.next});

  /// The first and the last one of this day of service; null when it does not run that day.
  final DateTime? first, last;

  /// The first one still to come after a pause: this day's, or the next day's.
  final DateTime? next;

  bool running(DateTime now) => first != null && last != null && !now.isBefore(first!) && !now.isAfter(last!);

  /// The last one of this day of service has left.
  bool gone(DateTime now) => last != null && now.isAfter(last!);
}

/// First and last bus per service and stop (`bus_times`), in minutes from the start of the day of service.
class BusTimes {
  const BusTimes(this._routes);
  final Map<String, dynamic> _routes;
  static const empty = BusTimes({});

  /// The service [routeKey] ("10|1") at [stop]; null when the times are not known.
  RideEnds? ends(String routeKey, String stop, DateTime now, DaysOff off) {
    final rows = _routes[routeKey];
    if (rows is! List) return null;
    // A loop calls twice at its first stop: the earlier call counts.
    final row = rows.whereType<List<dynamic>>().where((r) => r.length >= 3 && '${r[0]}' == stop).firstOrNull;
    if (row == null) return null;
    final clock = serviceClock(now);
    (int, int)? on(DateTime day) {
      final kind = day.weekday == DateTime.sunday || off.publicOn(day) != null ? 2 : (day.weekday == DateTime.saturday ? 1 : 0);
      // Days left out at the end are as the day before them.
      final i = math.min(1 + kind * 2, row.length - 2);
      final (a, b) = (row[i], row[i + 1]);
      return a is int && b is int ? (a, b) : null;
    }

    final tomorrow = DateTime(clock.day.year, clock.day.month, clock.day.day + 1);
    final today = on(clock.day), then = on(tomorrow);
    return RideEnds(
      first: today == null ? null : _at(clock.day, today.$1),
      last: today == null ? null : _at(clock.day, today.$2),
      next: today != null && today.$1 > clock.minutes
          ? _at(clock.day, today.$1)
          : then == null
              ? null
              : _at(tomorrow, then.$1),
    );
  }
}

/// One pattern of late or early trains: its stations, the minutes from the first, and when it starts.
typedef TrainRun = ({int set, String line, List<String> stops, List<int> offsets, List<int> starts});

/// The late and early trains of the next days (`train_times`).
class TrainTimes {
  const TrainTimes(this.dates, this.runs);

  /// Which set of trains runs on a day of service ("2026-12-30").
  final Map<String, int> dates;
  final List<TrainRun> runs;
  static const empty = TrainTimes({}, []);

  factory TrainTimes.fromBundle(Map<String, dynamic> j) {
    List<int> ints(Object? v) => v is List ? v.whereType<int>().toList() : const [];
    return TrainTimes(
      {
        if (j['dates'] case final Map<dynamic, dynamic> d)
          for (final e in d.entries)
            if (e.value is int) '${e.key}': e.value as int,
      },
      [
        if (j['runs'] case final List<dynamic> runs)
          for (final r in runs)
            if (r is List && r.length >= 5 && r[0] is int && r[2] is List)
              if ((
                set: r[0] as int,
                line: '${r[1]}',
                stops: [for (final c in r[2] as List) '$c'],
                offsets: ints(r[3]),
                starts: ints(r[4]),
              )
                  case final run when run.stops.length == run.offsets.length)
                run,
      ],
    );
  }

  int? _setOn(DateTime day) =>
      dates['${day.year}-${'${day.month}'.padLeft(2, '0')}-${'${day.day}'.padLeft(2, '0')}'];

  /// After midnight, a train of the evening before is still on its way.
  bool lateNight(DateTime now) {
    final clock = serviceClock(now), set = _setOn(clock.day);
    return set != null &&
        clock.minutes >= 24 * 60 &&
        runs.any((r) => r.set == set && r.offsets.isNotEmpty && r.starts.any((x) => x + r.offsets.last >= clock.minutes));
  }

  /// Trains of [leg] in [set] as (leaves, arrives).
  Iterable<(int, int)> _trains(int set, ({String? line, Set<String> from, Set<String> to, int minutes}) leg) sync* {
    for (final r in runs) {
      if (r.set != set || (r.line.isNotEmpty && leg.line != null && r.line != leg.line)) continue;
      int? on;
      for (final (i, code) in r.stops.indexed) {
        if (leg.from.contains(code)) {
          on = i;
        } else if (on != null && leg.to.contains(code)) {
          final ride = r.offsets[i] - r.offsets[on];
          // Not the long way round a loop.
          if (ride >= 0 && ride <= _longest(leg.minutes)) {
            for (final start in r.starts) {
              yield (start + r.offsets[on], start + r.offsets[i]);
            }
          }
          on = null;
        }
      }
      if (on != null && r.line == 'CCL') yield* _goesOn(r, on, leg.to, _longest(leg.minutes));
    }
  }

  static int _longest(int minutes) => minutes * 2 + 10;

  /// The timetable cuts each trip round the Circle Line in two where it starts again (Promenade one way, Prince
  /// Edward Road the other): the same train goes on in the run that starts there the minute [r] ends, the same way
  /// round. Boarded at stop [on] of [r], to one of [to] within [longest] minutes.
  Iterable<(int, int)> _goesOn(TrainRun r, int on, Set<String> to, int longest) sync* {
    if (r.stops.length < 2 || on == r.stops.length - 1) return;
    for (final n in runs) {
      if (n.set != r.set || n.line != r.line || n.stops.length < 2) continue;
      if (n.stops.first != r.stops.last || n.stops[1] == r.stops[r.stops.length - 2]) continue;
      final i = n.stops.indexWhere(to.contains);
      if (i < 1) continue;
      final before = r.offsets.last - r.offsets[on], after = n.offsets[i] - n.offsets.first;
      if (before + after > longest) continue;
      final starts = n.starts.toSet();
      for (final start in r.starts) {
        final end = start + r.offsets.last;
        if (starts.contains(end - n.offsets.first)) yield (start + r.offsets[on], end + after);
      }
    }
  }

  /// The last train of [ride] that still makes every change, and the first one; null when the timetable does not say.
  RideEnds? ends(MrtRide ride, DateTime now) {
    final legs = [
      for (final l in mrtRideLegs(ride))
        (
          line: l.line,
          from: ride.stations[l.from].codes.toSet(),
          to: ride.stations[l.to].codes.toSet(),
          minutes: l.minutes,
        ),
    ];
    if (legs.isEmpty) return null;
    int? lastOn(int set) {
      int? by;
      for (final leg in legs.reversed) {
        int? best;
        for (final (leaves, arrives) in _trains(set, leg)) {
          if ((by == null || arrives <= by) && (best == null || leaves > best)) best = leaves;
        }
        if (best == null) return null;
        by = best - rideTransferMinutes;
      }
      final last = by! + rideTransferMinutes;
      // The bundle has no trains of the day: an early one is no last train.
      return last >= 21 * 60 ? last : null;
    }

    int? firstOn(int set) {
      int? out;
      var from = 0;
      for (final leg in legs) {
        (int, int)? best;
        for (final t in _trains(set, leg)) {
          if (t.$1 >= from && (best == null || t.$2 < best.$2)) best = t;
        }
        if (best == null) return null;
        out ??= best.$1;
        from = best.$2 + rideTransferMinutes;
      }
      return out! <= 9 * 60 ? out : null;
    }

    final clock = serviceClock(now);
    final tomorrow = DateTime(clock.day.year, clock.day.month, clock.day.day + 1);
    final today = _setOn(clock.day), then = _setOn(tomorrow);
    if (today == null) return null;
    final first = firstOn(today), last = lastOn(today), after = then == null ? null : firstOn(then);
    if (first == null || last == null) return null;
    return RideEnds(
      first: _at(clock.day, first),
      last: _at(clock.day, last),
      next: first > clock.minutes ? _at(clock.day, first) : (after == null ? null : _at(tomorrow, after)),
    );
  }
}

/// Whether the last one at [last] is worth a line now: late in the evening, or not long before it goes.
bool lastRideSoon(DateTime last, DateTime now) =>
    !now.isAfter(last) &&
    (serviceClock(now).minutes >= lastRidesFrom || last.difference(now) <= const Duration(minutes: 90));

/// A bus from a stop, or the train from a station, at the end or the start of the day.
typedef NightRide = ({String name, String from, int walk, DateTime at});

/// One way of the trip: the ride to say as its last one, and the one it starts again with.
class NightWay {
  const NightWay({required this.running, this.last, this.next, this.spare = 0, this.coming = false, this.later = false});

  /// Goes now, or its last one is late and still on its way.
  final bool running;
  final NightRide? last, next;
  final int spare;

  /// One is on its way now, by the live arrivals.
  final bool coming;

  /// On a special night [last] may run after its usual time (`special_days.json`): never said to be gone.
  final bool later;

  DateTime? get leaveBy => last?.at.subtract(Duration(minutes: last!.walk + spare));
}

/// The direct buses of a trip: of the last ones the one that lets the rider leave latest, of the first ones the
/// earliest. [rides] holds each stop with the walk to it and its services by route key; [coming]: one of them is on
/// its way now. [late]: the services that may run after their usual last one tonight. Null when no time is known.
NightWay? busNightWay(
  BusTimes times,
  List<({BusStop stop, int walk, Map<String, String> services})> rides,
  DateTime now,
  DaysOff off, {
  bool coming = false,
  bool Function(String service)? late,
}) {
  NightRide? last, next, lateLast;
  var running = coming;
  for (final (:stop, :walk, :services) in rides) {
    for (final e in services.entries) {
      final ends = times.ends(e.value, stop.code, now, off);
      // One bus without times could go later than all others.
      if (ends == null) return null;
      running = running || ends.running(now);
      if (ends.last case final at?) {
        final ride = (name: e.key, from: stop.name, walk: walk, at: at);
        bool leavesAfter(NightRide? other) =>
            other == null ||
            at.subtract(Duration(minutes: walk)).isAfter(other.at.subtract(Duration(minutes: other.walk)));
        if (leavesAfter(last)) last = ride;
        // Past its usual time a service that may run later is the one to name.
        if (ends.gone(now) && (late?.call(e.key) ?? false) && leavesAfter(lateLast)) lateLast = ride;
      }
      if (ends.next case final at? when next == null || at.isBefore(next.at)) {
        next = (name: e.key, from: stop.name, walk: walk, at: at);
      }
    }
  }
  if (last == null && next == null) return null;
  if (lateLast != null && last != null && now.isAfter(last.at)) last = lateLast;
  return NightWay(
    running: running || lateLast != null,
    last: last,
    next: next,
    spare: lastBusSpare,
    coming: coming,
    later: last != null && (late?.call(last.name) ?? false),
  );
}

/// The train of a trip that is walked to; null when the timetable does not say. [late]: the lines that may run after
/// the timetable's last train tonight.
NightWay? trainNightWay(TrainTimes times, MrtChoice choice, DateTime now, {Set<String> late = const {}}) {
  final ride = choice.ride;
  final ends = ride == null ? null : times.ends(ride, now);
  final line = ride == null ? null : rideLineAt(ride, 0);
  if (ends == null || line == null) return null;
  NightRide at(DateTime t) =>
      (name: line, from: choice.plan.board.name, walk: walkMinutesTo(choice.plan.walkToBoard), at: t);
  final later = ends.last != null && ride!.lines.any(late.contains);
  return NightWay(
    running: ends.running(now) || (later && ends.gone(now)),
    last: ends.last == null ? null : at(ends.last!),
    next: ends.next == null ? null : at(ends.next!),
    spare: lastTrainSpare,
    later: later,
  );
}

/// What the card says: the last ways home, that they have gone, or when the first ones start.
enum NightState { last, gone, notYet }

/// The state of the ways [bus] and [train] at [now], or null when there is nothing to say. Only a trip [home] hears
/// about the last ones. [complete]: every way of the trip has its times.
NightState? nightState(DateTime now, {NightWay? bus, NightWay? train, required bool home, required bool complete}) {
  final ways = [if (bus != null) bus, if (train != null) train];
  if (ways.isEmpty) return null;
  final m = serviceClock(now).minutes;
  if (ways.any((w) => w.running)) {
    if (!home) return null;
    // A bus can be on its way on a day the timetable has none.
    final lasts = [for (final w in ways) if (w.last != null) w.last!.at];
    if (lasts.isEmpty) return null;
    final latest = lasts.reduce((a, b) => a.isAfter(b) ? a : b);
    return m >= lastRidesFrom || (complete && lastRideSoon(latest, now)) ? NightState.last : null;
  }
  // Nothing goes now: early in the morning the first ones are still to come, late in the evening the last have gone.
  if (m < 9 * 60) {
    return ways.any((w) => w.next != null && w.next!.at.difference(now) <= const Duration(hours: 3)) ? NightState.notYet : null;
  }
  return home && m >= 20 * 60 && ways.any((w) => w.last != null) ? NightState.gone : null;
}
