/// Pure functions behind the cards and alerts. No Flutter, no I/O: easy to test and
/// safe to call from the background isolate.
library;

import 'dart:convert';
import 'dart:math' as math;

import 'data.dart';
import 'l10n.dart';
import 'models.dart';
import 'notices.dart';

// ---------------------------------------------------------------- geo

double distanceMeters(double lat1, double lng1, double lat2, double lng2) {
  const r = 6371000.0;
  double rad(double d) => d * math.pi / 180;
  final dLat = rad(lat2 - lat1);
  final dLng = rad(lng2 - lng1);
  final a = math.pow(math.sin(dLat / 2), 2) +
      math.cos(rad(lat1)) * math.cos(rad(lat2)) * math.pow(math.sin(dLng / 2), 2);
  return 2 * r * math.asin(math.sqrt(a));
}

List<BusStop> nearestStops(List<BusStop> all, double lat, double lng, {int limit = 5}) {
  final sorted = [...all]
    ..sort((a, b) => distanceMeters(lat, lng, a.lat, a.lng)
        .compareTo(distanceMeters(lat, lng, b.lat, b.lng)));
  return sorted.take(limit).toList();
}

List<BusStop> searchStops(List<BusStop> all, String query, {int limit = 30}) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return const [];
  final out = <BusStop>[];
  for (final s in all) {
    if (s.code.startsWith(q) ||
        s.name.toLowerCase().contains(q) ||
        s.road.toLowerCase().contains(q)) {
      out.add(s);
      if (out.length >= limit) break;
    }
  }
  return out;
}

// ---------------------------------------------------------------- weather

/// Reads our API's wrapped data.gov.sg two-hr-forecast:
/// {"data": {"data": {"area_metadata": [...], "items": [{"forecasts": [...]}]}}}
class AreaForecast {
  const AreaForecast({required this.area, required this.forecast, this.validText});
  final String area;
  final String forecast;
  final String? validText;

  bool get isRainy => isRainyForecast(forecast);
}

AreaForecast? forecastNear(Map<String, dynamic> apiBody, double lat, double lng) {
  final upstream = apiBody['data'];
  if (upstream is! Map) return null;
  final data = upstream['data'];
  if (data is! Map) return null;
  final meta = data['area_metadata'];
  final items = data['items'];
  if (meta is! List || items is! List || items.isEmpty) return null;

  String? bestArea;
  var bestDist = double.infinity;
  for (final m in meta) {
    final loc = (m as Map)['label_location'] as Map?;
    if (loc == null) continue;
    final d = distanceMeters(
      lat,
      lng,
      (loc['latitude'] as num).toDouble(),
      (loc['longitude'] as num).toDouble(),
    );
    if (d < bestDist) {
      bestDist = d;
      bestArea = m['name'] as String?;
    }
  }
  if (bestArea == null) return null;

  final latest = items.last as Map;
  for (final f in (latest['forecasts'] as List? ?? const [])) {
    final fm = f as Map;
    if (fm['area'] == bestArea) {
      final valid = latest['valid_period'];
      return AreaForecast(
        area: bestArea,
        forecast: '${fm['forecast']}',
        validText: valid is Map ? valid['text'] as String? : null,
      );
    }
  }
  return null;
}

bool isRainyForecast(String forecast) {
  final f = forecast.toLowerCase();
  return f.contains('rain') || f.contains('shower') || f.contains('thunder');
}

// ---------------------------------------------------------------- bus

/// While a live endpoint keeps failing (server asleep, no signal), try again this often.
const liveRetryEvery = Duration(seconds: 20);

/// Coming back to the app after this long refreshes every live reading.
const liveRefreshAfter = Duration(minutes: 2);

/// How old UV, heat stress and air quality may be: the server reads some of them only every half hour
/// (`NEA_DATASETS` in the backend), and the air stations report by the hour.
const readingsStaleAfter = Duration(minutes: 75);

/// When a live answer is older than [after] (shown from the phone's cache while the
/// server wakes up): its time, for an "Updated 07:12" note. Null when recent or unknown.
DateTime? liveStaleSince(Map<String, dynamic>? body, DateTime now, {Duration after = const Duration(minutes: 20)}) {
  final at = fetchedAt(body);
  if (at == null) return null;
  return now.difference(at) > after ? at : null;
}

/// Why a reading may no longer hold: an old one shown while the server is asked again, a phone with no
/// connection, or a server that does not answer.
enum LiveGap { waiting, noConnection, noAnswer }

/// When a reading on screen was made, and why it was not replaced.
typedef LiveAge = ({DateTime at, LiveGap why});

const _gapKey = 'live_gap';
const _gapAtKey = 'live_gap_at';

/// [body] marked as a saved answer (from [savedAt]) that a failed call left on screen; read by [liveAge].
Map<String, dynamic> withLiveGap(Map<String, dynamic> body, LiveGap why, DateTime savedAt) =>
    {...body, _gapKey: why.name, _gapAtKey: savedAt.millisecondsSinceEpoch};

/// When the server read an answer's data from its source (`fetched_at`), null when it does not say.
DateTime? fetchedAt(Map<String, dynamic>? body) {
  final t = body?['fetched_at'];
  return t is num && t > 0 ? DateTime.fromMillisecondsSinceEpoch((t * 1000).round()) : null;
}

/// How old a live answer is, when the rider should know: always once it cannot be refreshed, else only when
/// it is older than [after] ([liveStaleSince]). Null for a fresh one.
LiveAge? liveAge(Map<String, dynamic>? body, DateTime now, {Duration after = const Duration(minutes: 20)}) {
  final why = LiveGap.values.asNameMap()['${body?[_gapKey]}'];
  if (body != null && why != null) {
    final saved = DateTime.fromMillisecondsSinceEpoch((body[_gapAtKey] as num).toInt());
    return (at: fetchedAt(body) ?? saved, why: why);
  }
  final stale = liveStaleSince(body, now, after: after);
  return stale == null ? null : (at: stale, why: LiveGap.waiting);
}

/// The oldest of several readings shown together.
LiveAge? oldestLiveAge(Iterable<LiveAge?> ages) =>
    ages.nonNulls.fold(null, (a, b) => a == null || b.at.isBefore(a.at) ? b : a);

/// How often live bus arrivals refresh while on screen (the API caches them for 20 s).
const busRefreshEvery = Duration(seconds: 30);

/// Within this distance of the destination the trip is done: say "You're here".
const arrivedMetres = 150.0;

/// From and To closer than this are the same place: a planned trip says "You're already there".
const samePlaceMetres = 50.0;

/// What a "Wake me" position update means for the rider.
enum WakeEvent { none, wake, passed }

/// [d] metres to the alight stop now, [closest] the closest so far before this update.
/// Wake inside [radius]. If the rider came near (within radius + 400 m) but never inside,
/// e.g. a GPS gap, and is now 300 m further away again, say the stop may have passed.
WakeEvent wakeEvent(double d, double radius, double? closest) {
  if (d <= radius) return WakeEvent.wake;
  if (closest != null && closest <= radius + 400 && d >= closest + 300) return WakeEvent.passed;
  return WakeEvent.none;
}

/// Parses our API's wrapped LTA BusArrival v3 response into the next buses per service.
List<BusEta> parseBusArrival(Map<String, dynamic> apiBody, DateTime now, {int perService = 2}) {
  final upstream = apiBody['data'];
  if (upstream is! Map) return const [];
  final services = upstream['Services'];
  if (services is! List) return const [];
  final out = <BusEta>[];
  for (final s in services) {
    final sm = s as Map;
    final no = '${sm['ServiceNo']}';
    var taken = 0;
    for (final key in const ['NextBus', 'NextBus2', 'NextBus3']) {
      if (taken >= perService) break;
      final nb = sm[key];
      if (nb is! Map) continue;
      final eta = DateTime.tryParse('${nb['EstimatedArrival'] ?? ''}');
      if (eta == null) continue;
      final mins = eta.difference(now).inSeconds / 60;
      // LTA sends "0.0" when it has no position for the bus.
      final lat = double.tryParse('${nb['Latitude'] ?? ''}');
      final lng = double.tryParse('${nb['Longitude'] ?? ''}');
      final hasPos = lat != null && lng != null && lat != 0 && lng != 0;
      out.add(BusEta(
        service: no,
        minutes: mins < 0 ? 0 : mins.floor(),
        load: '${nb['Load']}',
        wheelchair: '${nb['Feature'] ?? ''}' == 'WAB',
        deck: '${nb['Type'] ?? ''}',
        lat: hasPos ? lat : null,
        lng: hasPos ? lng : null,
        monitored: '${nb['Monitored'] ?? 1}' != '0',
      ));
      taken++;
    }
  }
  out.sort((a, b) => a.minutes.compareTo(b.minutes));
  return out;
}


// ---------------------------------------------------------------- MRT

class LineStatus {
  const LineStatus({required this.line, required this.disrupted, this.detail, this.freeBus = false, this.segments = const []});
  final String line;
  final bool disrupted;

  /// Short text with station codes; [mrtAffected] says it with their names.
  final String? detail;

  /// LTA says free public buses (bridging buses) run along the affected stretch.
  final bool freeBus;
  final List<MrtSegment> segments;
}

/// Reads our API's wrapped LTA TrainServiceAlerts. Status 1 = normal or a minor delay ([mrtDelays]), 2 = disrupted.
List<LineStatus> lineStatuses(Map<String, dynamic> apiBody, Set<String> lines, {S s = const S()}) {
  final value = (apiBody['data'] is Map) ? (apiBody['data'] as Map)['value'] : null;
  final affected = <String, String>{};
  final segments = <String, List<MrtSegment>>{};
  if (value is Map && '${value['Status']}' == '2') {
    // A line without a stretch whose trains run again, listed for its free buses while another line is down.
    final back = linesWithoutStretch(apiBody).intersection(resumedLines(apiBody));
    for (final seg in (value['AffectedSegments'] as List? ?? const [])) {
      final m = seg as Map;
      final line = lineFromLta('${m['Line']}');
      if (back.contains(line)) continue;
      (segments[line] ??= []).add(MrtSegment.fromLta(m));
      final parts = [
        if ((m['Stations'] ?? '').toString().isNotEmpty) s.mrtStations('${m['Stations']}'),
        if ((m['FreePublicBus'] ?? '').toString().isNotEmpty) s.freeBusAvailable,
        if ((m['FreeMRTShuttle'] ?? '').toString().isNotEmpty) s.shuttleAvailable,
      ].join(' · ');
      // A line can come twice, once for each direction.
      affected[line] = [affected[line] ?? '', parts].where((x) => x.isNotEmpty).toSet().join(' · ');
    }
    // Disruption without segment detail: the lines its message names, or else all chosen lines, as possibly affected.
    final messages = [for (final m in serviceMessages(apiBody)) if (!isBusNotice(m.text)) m];
    if (messages.isNotEmpty && affected.isEmpty) {
      final named = linesInLastMessage(messages);
      final (lines: last, :body) = messageLines(messages.last.text);
      // It names lines and says all of them are back: nothing is down.
      final back = named.isEmpty && last.isNotEmpty && isResumed(body);
      if (!back) affected.addAll(named.isNotEmpty ? named : {for (final l in lines) l: body});
    }
  }
  final sorted = lines.toList()..sort();
  return [
    for (final l in sorted)
      LineStatus(
        line: l,
        disrupted: affected.containsKey(l),
        detail: affected[l],
        freeBus: (segments[l] ?? const []).any((x) => x.freeBusEverywhere || x.freeBus.isNotEmpty),
        segments: segments[l] ?? const [],
      ),
  ];
}

/// What a disruption means, one line of text each: where it is, the free buses, the free shuttle. [names] gives
/// station names by code ([stationNames]); a code without a name stays a code.
List<String> mrtAffected(S s, LineStatus st, Map<String, String> names) {
  List<String> named(List<String> codes) => {for (final c in codes) names[c] ?? c}.toList();
  final out = <String>[];
  for (final seg in st.segments) {
    final where = named(seg.stations);
    if (where.isNotEmpty) {
      out.add(s.mrtAffectedAt(
        isRun(seg.stations, known: names.keys.toSet()) ? s.mrtFromTo(where.first, where.last) : s.nameList(where),
        seg.direction,
      ));
    }
    if (seg.freeBusEverywhere) {
      out.add(s.freeBusesEverywhere);
    } else if (seg.freeBus.isNotEmpty) {
      out.add(seg.freeBus.join() == seg.stations.join() && seg.freeBus.length > 1
          ? s.freeBusesThere
          : s.freeBusesAt(s.nameList(named(seg.freeBus))));
    }
    if (seg.shuttleAreas.isNotEmpty) {
      // One long list of stations says little: each area by its ends.
      out.add(s.freeShuttleAreas([
        for (final a in seg.shuttleAreas)
          if (named(a) case final n) n.length == 1 ? n.single : s.mrtFromTo(n.first, n.last),
      ]));
    } else if (seg.shuttle.isNotEmpty) {
      out.add(s.freeShuttleAt(s.nameList(named(seg.shuttle))));
    }
  }
  if (out.isEmpty && st.detail?.isNotEmpty == true) return [st.detail!];
  return out.toSet().toList();
}

/// Share of stations at high crowd level ('h') in a PCDRealTime response, or null.
double? highCrowdShare(Map<String, dynamic> apiBody) {
  final value = (apiBody['data'] is Map) ? (apiBody['data'] as Map)['value'] : null;
  if (value is! List || value.isEmpty) return null;
  final known = value.where((s) => '${(s as Map)['CrowdLevel']}' != 'NA').toList();
  if (known.isEmpty) return null;
  final high = known.where((s) => '${(s as Map)['CrowdLevel']}' == 'h').length;
  return high / known.length;
}

// ---------------------------------------------------------------- cards & alerts

enum CardKind { morning, evening }

/// The usual (go, back) times of the shift at [p] that starts on [day]: those of the [Shift] planned
/// for that day, else the place's own.
(TimeOfDayHM, TimeOfDayHM) timesOn(Favorites fav, Place p, DateTime day) {
  if (p.kind == PlaceKind.work) {
    if (shiftOn(fav, day) case final x?) return (x.go, x.back);
  }
  return (p.go ?? fav.leaveHome, p.back ?? fav.leaveWork);
}

/// The [Shift] planned for [day] (a date), or null.
Shift? shiftOn(Favorites fav, DateTime day) => shiftOf(fav, planOn(fav, day)?.shift);

Shift? shiftOf(Favorites fav, int? id) => id == null ? null : fav.shifts.where((x) => x.id == id).firstOrNull;

/// A new shift to adjust, with an id no other has: the first of [names] (morning, afternoon, night)
/// not used yet with its common times, else one without a name.
Shift nextShift(List<Shift> shifts, List<String> names) {
  const times = [
    (TimeOfDayHM(6, 15), TimeOfDayHM(15, 30)),
    (TimeOfDayHM(13, 15), TimeOfDayHM(22, 30)),
    (TimeOfDayHM(20, 15), TimeOfDayHM(8, 0)),
  ];
  final used = {for (final x in shifts) x.name};
  final i = names.indexWhere((n) => !used.contains(n));
  final (go, back) = times[i < 0 ? 0 : i];
  final id = shifts.fold(0, (m, x) => math.max(m, x.id)) + 1;
  return Shift(id: id, name: i < 0 ? '' : names[i], go: go, back: back);
}

/// The shift at [p] that starts on [day] runs over midnight: its time back is earlier in the day than
/// its time to go.
bool isOvernight(Favorites fav, Place p, DateTime day) {
  final (go, back) = timesOn(fav, p, day);
  return back.minutes < go.minutes;
}

/// The date the shift at [p] that counts [now] starts on: today, or for a shift over midnight
/// ([isOvernight]) yesterday until it gives way to the next one ([_handover]). Its days and
/// holidays are those of this date, so Friday night's shift still has its trip home on Saturday.
DateTime shiftDay(Favorites fav, Place p, DateTime now) {
  final today = dateOnly(now), yesterday = DateTime(now.year, now.month, now.day - 1);
  return isOvernight(fav, p, yesterday) && now.hour * 60 + now.minute < _handover(fav, p, yesterday, today)
      ? yesterday
      : today;
}

/// Minutes into [today] when the shift over midnight of [yesterday] gives way: halfway between coming
/// back and going again. The rider's plan for today moves it to [shiftHomeMinutes] after coming back,
/// so the trip home comes first; to an hour before a planned shift when that is earlier (a usual
/// night that was not worked must not hide it); and to midnight when yesterday had no shift at all.
int _handover(Favorites fav, Place p, DateTime yesterday, DateTime today) {
  final back = timesOn(fav, p, yesterday).$2.minutes, go = timesOn(fav, p, today).$1.minutes;
  final halfway = go > back ? (back + go) ~/ 2 : back;
  if (p.kind != _office(fav)?.kind) return halfway;
  final before = planOn(fav, yesterday), plan = planOn(fav, today);
  if (plan == null) return before?.shift == null ? halfway : math.max(halfway, back + shiftHomeMinutes);
  if (!_goesOut(fav, p, yesterday)) return 0;
  final home = back + shiftHomeMinutes;
  return plan.kind == DayPlanKind.office ? math.max(0, math.min(home, go - 60)) : home;
}

/// The rider leaves home on [day] (a date): by its plan, else because [p] has it as a usual day.
bool _goesOut(Favorites fav, Place p, DateTime day, [DaysOff off = const DaysOff()]) => switch (planOn(fav, day)?.kind) {
      null => p.days.contains(day.weekday) && !off.isOff(p, day),
      DayPlanKind.off || DayPlanKind.home => false,
      _ => true,
    };

/// The rider sleeps after a shift at work over midnight: from [restAfter] minutes after leaving work,
/// for [restMinutes], or until an hour before today's next trip out when that is earlier. The night
/// itself is [isQuietHour].
bool restsAfterShift(Favorites fav, DateTime now, [DaysOff off = const DaysOff()]) {
  final p = fav.places[PlaceKind.work];
  final today = dateOnly(now), yesterday = DateTime(now.year, now.month, now.day - 1);
  if (p == null || !isOvernight(fav, p, yesterday) || !_goesOut(fav, p, yesterday, off)) return false;
  final back = timesOn(fav, p, yesterday).$2.minutes;
  var until = back + restAfter + restMinutes;
  if (_goesOut(fav, p, today, off)) {
    final go = timesOn(fav, p, today).$1.minutes;
    if (go > back) {
      until = math.min(until, go - 60);
    } else if (planOn(fav, today)?.kind == DayPlanKind.office) {
      return false; // Today's shift started before that night would be over: it was not worked.
    }
  }
  final m = now.hour * 60 + now.minute;
  return m >= back + restAfter && m < until;
}

const restAfter = 60, restMinutes = 8 * 60;

/// Work has a shift over midnight, usual or saved: the rider may need [restsAfterShift].
bool hasNightShift(Favorites fav) {
  final p = fav.places[PlaceKind.work];
  if (p == null) return false;
  return (p.back ?? fav.leaveWork).minutes < (p.go ?? fav.leaveHome).minutes ||
      fav.shifts.any((x) => x.back.minutes < x.go.minutes);
}

/// Work or school place in use today: work if today ([shiftDay]) is one of its days, else school.
/// A place that is [off] today (public holiday, or the school's holiday) is skipped.
Place? commutePlace(Favorites fav, DateTime now, [DaysOff off = const DaysOff()]) {
  for (final k in const [PlaceKind.work, PlaceKind.school]) {
    final p = fav.places[k];
    if (p == null) continue;
    final day = shiftDay(fav, p, now);
    if (p.days.contains(day.weekday) && !off.isOff(p, day)) return p;
  }
  return null;
}

/// The place whose usual times hold today: the office when it is today's plan, else [commutePlace],
/// else work, else school.
Place? _timesPlace(Favorites fav, DateTime now) => todayPlan(fav, now)?.kind == DayPlanKind.office
    ? _office(fav)
    : commutePlace(fav, now) ?? _office(fav);

/// The usual times of the shift over midnight that counts [now], or null: a day shift, no shift
/// that day, or an errand planned for a day after the shift ([DayPlanKind.place] or stops).
(TimeOfDayHM, TimeOfDayHM)? _nightShift(Favorites fav, DateTime now) {
  final p = _timesPlace(fav, now);
  if (p == null) return null;
  final day = shiftDay(fav, p, now);
  if (!isOvernight(fav, p, day)) return null;
  final plan = todayPlan(fav, now);
  final planned = plan != null && dateOnly(plan.day) == day && plan.kind == DayPlanKind.office;
  if (!planned) {
    if (commutePlace(fav, now) == null) return null;
    if ((plan?.kind == DayPlanKind.place || plan?.kind == DayPlanKind.stops) && dateOnly(plan!.day) != day) return null;
  }
  return timesOn(fav, p, day);
}

/// The plan for [day] (a date), or null for a usual day: the rider's pick ([pickedOn]), else what
/// [Favorites.pattern] says.
DayPlan? planOn(Favorites fav, DateTime day) => pickedOn(fav, day) ?? _patternOn(fav, day);

/// The plan the round of shifts makes for [day]. Needs Work.
DayPlan? _patternOn(Favorites fav, DateTime day) {
  if (fav.pattern.days.isEmpty || fav.places[PlaceKind.work] == null) return null;
  final id = fav.pattern.days[fav.pattern.indexOn(day)];
  if (id == ShiftPattern.off) return DayPlan(day: dateOnly(day), kind: DayPlanKind.off);
  return shiftOf(fav, id) == null ? null : DayPlan(day: dateOnly(day), kind: DayPlanKind.office, shift: id);
}

/// The plan picked for [day] (a date), or null. An office plan needs a Work or School place, and one
/// for a [Shift] needs Work and that shift.
DayPlan? pickedOn(Favorites fav, DateTime day) {
  for (final p in fav.dayPlans) {
    if (dateOnly(p.day) != dateOnly(day)) continue;
    if (p.kind != DayPlanKind.office) return p;
    if (p.shift != null && shiftOf(fav, p.shift) == null) return null;
    return (p.shift == null ? _office(fav) : fav.places[PlaceKind.work]) == null ? null : p;
  }
  return null;
}

Place? _office(Favorites fav) => fav.places[PlaceKind.work] ?? fav.places[PlaceKind.school];

/// After a shift over midnight, the plan of the new day waits this long: the trip home comes first.
const shiftHomeMinutes = 120;

/// The day a shift over midnight that still counts [now] started on (yesterday), or null: no such
/// shift, no work that day, or it gave way to the next one ([shiftDay]). A plan for that day makes it
/// count when the day is a usual one, or when the plan is the office.
DateTime? _shiftFromYesterday(Favorites fav, DateTime now) {
  final office = _office(fav);
  if (office == null) return null;
  final day = shiftDay(fav, office, now);
  if (day == dateOnly(now)) return null;
  return office.days.contains(day.weekday) || planOn(fav, day)?.kind == DayPlanKind.office ? day : null;
}

/// The date "today" means [now] for a plan: the calendar's, or for a shift over midnight the day it
/// started on until [shiftHomeMinutes] after it ends.
DateTime planDay(Favorites fav, DateTime now) {
  final shift = _shiftFromYesterday(fav, now);
  if (shift == null) return dateOnly(now);
  final back = timesOn(fav, _office(fav)!, shift).$2.minutes;
  return now.hour * 60 + now.minute < back + shiftHomeMinutes ? shift : dateOnly(now);
}

/// The plan that counts now, or null: today's, or yesterday's while its shift over midnight has not
/// given way to the next ([shiftDay]).
DayPlan? todayPlan(Favorites fav, DateTime now) => planOn(fav, _shiftFromYesterday(fav, now) ?? now);

/// [fav] without the plans that no longer hold (the same object when there is none to drop): one is
/// kept on the phone only until its day is over. Yesterday's stays while its shift counts
/// ([todayPlan]), or while the usual shift it took the place of would (a night off must not turn back
/// into a night at work), while the rider sleeps after either ([restsAfterShift]), and for the first
/// hour of the day, when a trip home may still be due ([dueTrip]).
Favorites withoutStalePlan(Favorites fav, DateTime now) {
  final today = dateOnly(now);
  final current = todayPlan(fav, now);
  final yesterday = DateTime(now.year, now.month, now.day - 1);
  final usual = fav.copyWith(dayPlans: [for (final p in fav.dayPlans) if (p.day != yesterday) p]);
  final first = now.hour == 0 ||
          _shiftFromYesterday(usual, now) != null ||
          restsAfterShift(fav, now) ||
          restsAfterShift(usual, now)
      ? yesterday
      : today;
  final last = DateTime(now.year, now.month, now.day + DayPlan.daysAhead);
  final keep = [
    for (final p in fav.dayPlans)
      if (identical(p, current) || (!p.day.isBefore(first) && !p.day.isAfter(last) && pickedOn(fav, p.day) != null)) p,
  ];
  return keep.length == fav.dayPlans.length ? fav : fav.copyWith(dayPlans: keep);
}

/// Today's plan says the day is spent at home.
bool workingFromHome(Favorites fav, DateTime now) => todayPlan(fav, now)?.kind == DayPlanKind.home;

/// Today's plan when it is several stops, else null.
DayPlan? dayStops(Favorites fav, DateTime now) {
  final p = todayPlan(fav, now);
  return p?.kind == DayPlanKind.stops && p!.stops.isNotEmpty ? p : null;
}

/// Where today is spent, away from home: the place of today's plan (the office also on a day
/// [off], when the rider picked it; with several stops the next one, or the last once all are done),
/// else the usual work or school place ([commutePlace]). Null
/// when working from home, on a day planned off, or on a day off without a plan.
Place? dayPlace(Favorites fav, DateTime now, [DaysOff off = const DaysOff()]) {
  final plan = todayPlan(fav, now);
  return switch (plan?.kind) {
    DayPlanKind.place => plan!.place,
    DayPlanKind.office => fav.places[PlaceKind.work] ?? fav.places[PlaceKind.school],
    DayPlanKind.stops => plan!.stops.isEmpty ? null : plan.stops[plan.done.clamp(0, plan.stops.length - 1)],
    DayPlanKind.home || DayPlanKind.off => null,
    null => commutePlace(fav, now, off),
  };
}

/// The day's trip: [from] and [to] for the card, and where the day is [spent]. Morning: home to
/// that place. Evening: that place to home. With several stops ([dayStops]): from the last finished
/// stop (home before the first) to the next one, then home, whatever the time. Without a place: [from] is home and there is no trip.
typedef DayEnds = ({Place? from, Place? to, Place? spent});

DayEnds dayEnds(CardKind kind, Favorites fav, DateTime now, [DaysOff off = const DaysOff()]) {
  final spent = dayPlace(fav, now, off);
  final home = fav.places[PlaceKind.home];
  if (spent == null) return (from: home, to: null, spent: null);
  if (dayStops(fav, now) case final p?) {
    return (from: p.done == 0 ? home : p.stops[p.done - 1], to: p.done < p.stops.length ? p.stops[p.done] : home, spent: spent);
  }
  return kind == CardKind.morning ? (from: home, to: spent, spent: spent) : (from: spent, to: home, spent: spent);
}

/// Spare minutes in the time to leave for a place with a time: a wait or a slow walk is not a late arrival.
const visitSpareMinutes = 5;

/// The trip to a place of a day plan with a time: from the stop before it (home for the first, or for a
/// single place), to be there [at], leaving at [leave] with [minutes] on the way and [visitSpareMinutes].
typedef Visit = ({int stop, Place from, Place to, DateTime at, DateTime leave, int minutes});

/// Minutes by bus and MRT between two places, or null when no way is known (see `waysFor`).
typedef WayMinutes = int? Function(Place from, Place to);

/// Every place of [plan] still to come that has a time: a single place, or stops. The minutes on the way
/// are the usual ones of that trip ([logs]), else those of the best [way] by bus and MRT, else
/// rough ones from the distance.
List<Visit> visitsOf(S s, Favorites fav, DayPlan? plan, {List<TripLog> logs = const [], WayMinutes? way}) {
  final places = switch (plan?.kind) {
    DayPlanKind.stops => plan!.stops,
    DayPlanKind.place => [plan!.place!],
    _ => const <Place>[],
  };
  final out = <Visit>[];
  for (var i = plan?.done ?? 0; i < places.length; i++) {
    final to = places[i], from = i == 0 ? fav.places[PlaceKind.home] : places[i - 1];
    final time = to.visitAt;
    if (time == null || from == null || !from.hasPosition) continue;
    final at = _timeOn(plan!.day, time);
    final route = dayRouteKey(s, from, to);
    final minutes = arrivalUsualMinutes(logs, route) ??
        (to.mode == TravelMode.transit ? way?.call(from, to) : null) ??
        _roughMinutes(from, to);
    out.add((
      stop: i,
      from: from,
      to: to,
      at: at,
      leave: at.subtract(Duration(minutes: minutes + visitSpareMinutes)),
      minutes: minutes,
    ));
  }
  return out;
}

DateTime _timeOn(DateTime day, TimeOfDayHM t) => DateTime(day.year, day.month, day.day, t.hour, t.minute);

/// Minutes from the distance alone. A short trip is a walk, whatever the mode.
int _roughMinutes(Place from, Place to) {
  final d = distanceMeters(from.lat, from.lng, to.lat, to.lng);
  if (to.mode == TravelMode.transit && d < walkInsteadMetres) return walkMinutesTo(d);
  return arrivalUsualMinutes(const [], '', mode: to.mode.name, km: d / 1000) ?? 0;
}

/// [visitsOf] today's plan.
List<Visit> visitsToday(S s, Favorites fav, DateTime now, {List<TripLog> logs = const [], WayMinutes? way}) =>
    visitsOf(s, fav, todayPlan(fav, now), logs: logs, way: way);

/// After its time, the way to a planned place stays this long (the rider may be late); then Today shows the
/// way home.
const visitLateMinutes = 30;

/// When to leave for the trip to [to] that Today shows, while that is more than [leaveSoonMinutes] away: the
/// cards are then about a trip later in the day, so times of buses and trains now say nothing about it. Null
/// for a trip without a time, and from an hour before leaving.
DateTime? leavesLater(List<Visit> visits, Place to, DateTime now) {
  final leave = visits
      .where((v) => distanceMeters(v.to.lat, v.to.lng, to.lat, to.lng) < samePlaceMetres)
      .firstOrNull
      ?.leave;
  return leave != null && leave.difference(now).inMinutes >= leaveSoonMinutes ? leave : null;
}

/// From when the cards of a trip that leaves at [leave] show live times ([leavesLater]).
DateTime liveFrom(DateTime leave) => leave.subtract(const Duration(minutes: leaveSoonMinutes));

/// The single place planned for today with a time to be there, else null.
({Place place, DateTime at})? dayVisit(Favorites fav, DateTime now) {
  final plan = todayPlan(fav, now);
  final time = plan?.kind == DayPlanKind.place ? plan!.place!.visitAt : null;
  return time == null ? null : (place: plan!.place!, at: _timeOn(plan.day, time));
}

/// The reminder for [v] goes out from 15 minutes before it is time to leave (the background check runs
/// every 15 minutes or so) until the visit itself.
bool visitDue(Visit v, DateTime now) =>
    !now.isBefore(v.leave.subtract(const Duration(minutes: 15))) && now.isBefore(v.at);

/// Less than this is no reason to change an order the rider made.
const orderMinMetres = 300.0;

/// A shorter order for the stops still to come (from [done] on): their indexes in the new order, and the
/// metres saved in straight lines, from the last finished stop ([home] before the first) through all
/// of them to [home]. Stops with a visit time stay in the order of their times. Null when the order is
/// fine as it is. A round trip is as long backwards: of two orders as long, the one nearer to the
/// rider's own. Every order is tried: at most [DayPlan.maxStops] stops.
({List<int> order, double saved})? shorterOrder(Place? home, List<Place> stops, int done) {
  final n = stops.length - done;
  if (n < 2) return null;
  final start = done > 0 ? stops[done - 1] : home;
  double metres(Place? a, Place? b) => a == null || b == null ? 0 : distanceMeters(a.lat, a.lng, b.lat, b.lng);
  final between = [for (var i = 0; i < n; i++) [for (var j = 0; j < n; j++) metres(stops[done + i], stops[done + j])]];
  final first = [for (var i = 0; i < n; i++) metres(start, stops[done + i])];
  final last = [for (var i = 0; i < n; i++) metres(stops[done + i], home)];
  // The stops with a time, earliest first (as listed when the same).
  final timed = [for (var i = 0; i < n; i++) if (stops[done + i].visitAt != null) i]
    ..sort((a, b) {
      final c = stops[done + a].visitAt!.minutes.compareTo(stops[done + b].visitAt!.minutes);
      return c != 0 ? c : a.compareTo(b);
    });

  var now = first[0] + last[n - 1];
  for (var i = 1; i < n; i++) {
    now += between[i - 1][i];
  }
  var best = double.infinity;
  var order = <int>[];
  final path = <int>[];
  // How many pairs of stops [o] visits the other way round than the rider listed them.
  int swaps(List<int> o) {
    var k = 0;
    for (var i = 0; i < o.length; i++) {
      for (var j = i + 1; j < o.length; j++) {
        if (o[i] > o[j]) k++;
      }
    }
    return k;
  }

  void visit(double length, int timedDone) {
    if (length > best + 1) return;
    if (path.length == n) {
      final total = length + last[path.last];
      if (total < best - 1 || (total <= best + 1 && swaps(path) < swaps(order))) {
        best = total;
        order = [...path];
      }
      return;
    }
    for (var i = 0; i < n; i++) {
      if (path.contains(i)) continue;
      final isTimed = stops[done + i].visitAt != null;
      if (isTimed && timed[timedDone] != i) continue;
      final step = path.isEmpty ? first[i] : between[path.last][i];
      path.add(i);
      visit(length + step, timedDone + (isTimed ? 1 : 0));
      path.removeLast();
    }
  }

  visit(0, 0);
  final inTime = [for (var i = 0; i < n; i++) if (stops[done + i].visitAt != null) i].join() == timed.join();
  if (inTime && now - best < orderMinMetres) return null;
  return (order: [for (final i in order) done + i], saved: now - best);
}

/// The evening note may say "leave" with a place name: only for the work place or a place the rider picked.
/// A school place can be a child's school, so it never names where the rider is.
bool noteFromPlace(Place? spent) => spent != null && spent.kind != PlaceKind.school;

/// Usual (go, back) times for today's commute, falling back to the global defaults.
/// For a planned place with a time ([dayVisit]): roughly when to leave for it, and home no sooner than
/// an hour after it.
(TimeOfDayHM, TimeOfDayHM) commuteTimes(Favorites fav, DateTime now) {
  if (dayVisit(fav, now) case final v?) {
    final home = fav.places[PlaceKind.home], at = v.place.visitAt!.minutes;
    final way = home == null || !home.hasPosition ? 0 : _roughMinutes(home, v.place) + visitSpareMinutes;
    TimeOfDayHM hm(int m) => TimeOfDayHM(m.clamp(0, 24 * 60 - 1) ~/ 60, m.clamp(0, 24 * 60 - 1) % 60);
    return (hm(at - way), hm(math.max(fav.leaveWork.minutes, at + 60)));
  }
  final p = _timesPlace(fav, now);
  return p == null ? (fav.leaveHome, fav.leaveWork) : timesOn(fav, p, shiftDay(fav, p, now));
}

/// Morning card until halfway between the usual go and back times (14:00 without
/// settings), evening card after. For a shift over midnight "morning" is the way there and
/// "evening" the way home, whatever the clock says; it turns halfway through the shift. With several
/// stops it is "evening" once all are done; with a place to be at by a time, once that is well past.
CardKind cardFor(DateTime now, [Favorites? fav]) {
  final m = now.hour * 60 + now.minute;
  if (fav == null) return m < 14 * 60 ? CardKind.morning : CardKind.evening;
  if (dayStops(fav, now) case final p?) return p.done < p.stops.length ? CardKind.morning : CardKind.evening;
  if (dayVisit(fav, now) case final v?) {
    return now.isBefore(v.at.add(const Duration(minutes: visitLateMinutes))) ? CardKind.morning : CardKind.evening;
  }
  if (_nightShift(fav, now) case (final go, final back)?) {
    // Minutes since the date the shift starts on.
    final since = shiftDay(fav, _timesPlace(fav, now)!, now) == dateOnly(now) ? m : m + 24 * 60;
    return since < (go.minutes + back.minutes + 24 * 60) ~/ 2 ? CardKind.morning : CardKind.evening;
  }
  final (go, back) = commuteTimes(fav, now);
  if (back.minutes <= go.minutes) return m < 14 * 60 ? CardKind.morning : CardKind.evening;
  return m < (go.minutes + back.minutes) ~/ 2 ? CardKind.morning : CardKind.evening;
}

/// The moment Today is about: [now], or the end of the evening before while the rider is still out after
/// midnight, so the way home stays until they are home. Until 4 am, when the day of service ends, with the
/// phone's position (the saved place it is [at], or [here]); without one only for the first hour, after a day
/// with a trip. Not around a shift over midnight, which has its own hours, nor from [leaveSoonNight] minutes
/// before today's trip out.
DateTime todayMoment(Favorites fav, DateTime now,
    {required PlaceKind? at, required ({double lat, double lng})? here, DaysOff off = const DaysOff()}) {
  final m = now.hour * 60 + now.minute;
  if (m >= 4 * 60) return now;
  final home = fav.places[PlaceKind.home];
  if (home == null || at == PlaceKind.home) return now;
  // A home saved with stops only has no address to compare the position with.
  final fromHome = here == null || !home.hasAddress ? null : distanceMeters(here.lat, here.lng, home.lat, home.lng);
  final located = fromHome != null || at != null;
  if (!located && m >= 60) return now;
  // Home, or a short walk from it (a rough position too), or abroad: no way home to look up.
  if (fromHome != null && (fromHome <= nearHomeMetres || fromHome > homeFromHereMaxMetres)) return now;
  final evening = DateTime(now.year, now.month, now.day - 1, 23, 59);
  if (_nightShift(fav, now) != null || _nightShift(fav, evening) != null) return now;
  if (dayPlace(fav, now, off) != null && commuteTimes(fav, now).$1.minutes - leaveSoonNight <= m) return now;
  if (!located && dayPlace(fav, evening, off) == null) return now;
  return evening;
}

const leaveSoonNight = 90;

/// After midnight a rider this close to home is as good as home.
const nearHomeMetres = 500.0;

/// Today starts from the top again when its content has moved on: the app was away for
/// 30 minutes or more, or the card switched (morning to evening). Other tabs keep their place.
bool todayBackToTop({
  required DateTime awaySince,
  required DateTime now,
  required CardKind cardBefore,
  required CardKind cardNow,
}) =>
    cardBefore != cardNow || now.difference(awaySince) >= const Duration(minutes: 30);

/// True when today is a work or school day for one of those places (and not a day [off]).
bool isCommuteDay(Favorites fav, DateTime now, [DaysOff off = const DaysOff()]) =>
    commutePlace(fav, now, off) != null;

/// MRT lines to watch for alerts: the starred ones, or every line when none is starred.
Set<String> watchedLines(Favorites fav) => fav.lines.isEmpty ? trainLines.keys.toSet() : fav.lines;

/// The saved places "Plan a trip" on Today offers as destinations, as the planner's keys: Home,
/// Work, School, then the custom places for today ([extrasForToday]); not the one the phone is [at].
List<String> planChipKeys(Favorites fav, DateTime now, {PlaceKind? at}) => [
      for (final k in [PlaceKind.home, PlaceKind.work, PlaceKind.school])
        if (fav.places[k] != null && k != at) k.name,
      for (final i in extrasForToday(fav, now)) 'extra:$i',
    ];

/// A destination picked from Today's chips: the planner's start stays, unless it is that same
/// place, then the trip starts from the phone's position ("here").
({String from, String to}) pickDestination(String from, String key) => (from: from == key ? 'here' : from, to: key);

/// Custom places that fit today (weekday or weekend).
List<int> extrasForToday(Favorites fav, DateTime now) {
  final weekend = now.weekday >= 6;
  return [
    for (var i = 0; i < fav.extraPlaces.length; i++)
      if (fav.extraPlaces[i].when == PlaceWhen.anytime ||
          (weekend ? fav.extraPlaces[i].when == PlaceWhen.weekends : fav.extraPlaces[i].when == PlaceWhen.weekdays))
        i,
  ];
}

/// The place whose stops/weather the card should show: the work/school place on a
/// commute evening, otherwise home (also on days off).
PlaceKind originFor(CardKind kind, Favorites fav, [DateTime? now, DaysOff off = const DaysOff()]) {
  if (kind == CardKind.evening) {
    final p = commutePlace(fav, now ?? DateTime.now(), off);
    if (p != null) return p.kind;
  }
  return PlaceKind.home;
}

/// The place the user is heading to (used for rain at destination), or null on a day off.
PlaceKind? destinationFor(CardKind kind, Favorites fav, [DateTime? now, DaysOff off = const DaysOff()]) {
  final p = commutePlace(fav, now ?? DateTime.now(), off);
  if (p == null) return null;
  return kind == CardKind.morning ? p.kind : PlaceKind.home;
}

/// The saved Home, Work or School the phone is at: the nearest one within [arrivedMetres] of its
/// address, null when none (a place saved with stops only has no address to compare).
PlaceKind? savedPlaceAt(Favorites fav, double lat, double lng) {
  PlaceKind? best;
  var bestD = arrivedMetres;
  for (final k in const [PlaceKind.home, PlaceKind.work, PlaceKind.school]) {
    final p = fav.places[k];
    if (p == null || !p.hasAddress) continue;
    final d = distanceMeters(lat, lng, p.addrLat!, p.addrLng!);
    if (d < bestD) {
      bestD = d;
      best = k;
    }
  }
  return best;
}

/// At work or school, the trip home comes back this long before the usual time to leave.
const leaveSoonMinutes = 60;

/// It is more than [leaveSoonMinutes] before the usual time to leave for home.
bool _longBeforeHome(Favorites fav, DateTime now) {
  final m = now.hour * 60 + now.minute;
  final back = commuteTimes(fav, now).$2.minutes;
  // The evening half of a shift over midnight: the time to leave is tomorrow's.
  final tomorrow = _nightShift(fav, now) != null && m >= commuteTimes(fav, now).$1.minutes;
  return m < back + (tomorrow ? 24 * 60 : 0) - leaveSoonMinutes;
}

/// The place Today greets instead of showing the commute trip, when the phone is [at] a saved
/// place: the trip's destination (arrived at work, or back home), or still at work or school on
/// the evening card more than [leaveSoonMinutes] before the usual time to leave. Null shows the trip.
PlaceKind? restingAt(CardKind kind, Favorites fav, DateTime now, PlaceKind? at, [DaysOff off = const DaysOff()]) {
  final ends = dayEnds(kind, fav, now, off);
  final place = ends.spent;
  if (at == null || place == null || ends.to == null) return null;
  if (ends.to!.kind != PlaceKind.other && at == ends.to!.kind) return at;
  // A finished stop is left now, not at the usual time.
  if (kind == CardKind.evening && place.kind != PlaceKind.other && at == place.kind && dayStops(fav, now) == null) {
    if (_longBeforeHome(fav, now)) return at;
  }
  return null;
}

/// The place Today greets ([restingAt]), as a place: also today's planned place when it is not a
/// saved Home, Work or School and the phone ([here], this open's position) is within
/// [arrivedMetres] of it, on the morning card or until [leaveSoonMinutes] before the time to leave.
Place? restingPlace(CardKind kind, Favorites fav, DateTime now,
    {required PlaceKind? at, required ({double lat, double lng})? here, DaysOff off = const DaysOff()}) {
  if (restingAt(kind, fav, now, at, off) case final k?) return fav.places[k];
  final spent = dayPlace(fav, now, off);
  if (spent == null || spent.kind != PlaceKind.other || here == null) return null;
  if (distanceMeters(here.lat, here.lng, spent.lat, spent.lng) > arrivedMetres) return null;
  if (kind == CardKind.morning) return spent;
  return dayStops(fav, now) == null && _longBeforeHome(fav, now) ? spent : null;
}

/// Further from home than this, the phone is not in Singapore (the island is about 50 km across):
/// [homeFromHere] offers nothing from there.
const homeFromHereMaxMetres = 60000.0;

/// Today's evening trip starts where the phone is ([here], this open's position) instead of at
/// today's place: the phone is away from home (more than [arrivedMetres], and not [at] it) and
/// away from today's place, on any day. Never in the morning, and never without a position.
bool homeFromHere(CardKind kind, Favorites fav, DateTime now,
    {required PlaceKind? at, required ({double lat, double lng})? here, DaysOff off = const DaysOff()}) {
  final home = fav.places[PlaceKind.home];
  if (kind != CardKind.evening || here == null || home == null || !home.hasAddress || at == PlaceKind.home) return false;
  bool near(Place p) => distanceMeters(here.lat, here.lng, p.lat, p.lng) <= arrivedMetres;
  if (near(home)) return false;
  // Out of reach of the bus and MRT data (abroad): there is no way home to show from there.
  if (distanceMeters(here.lat, here.lng, home.lat, home.lng) > homeFromHereMaxMetres) return false;
  final spent = dayPlace(fav, now, off);
  if (spent == null) return true;
  // A place saved with stops only has no address to compare: the phone may well be there.
  if (!spent.hasAddress) return false;
  return !(at == spent.kind && spent.kind != PlaceKind.other) && !near(spent);
}

/// Minutes to log for a running trip that ends because the phone was found at its destination, or
/// null to drop it: the app may have been opened long after arriving, so the time only counts when
/// it is no more than 15 min over the [usual] time of that trip (unknown: never).
int? arrivalLogMinutes(DateTime start, DateTime now, int? usual) {
  final m = tripMinutes(start, now);
  return m == null || usual == null || m > usual + 15 ? null : m;
}

/// What became of a trip that was finished: [kept] in History, with its [minutes] when timed.
typedef TripEnd = ({bool kept, int? minutes});

/// The line said when Arrived ends a trip.
String tripEndNote(S s, TripEnd end) => end.minutes != null
    ? s.tripLogged(end.minutes!)
    : end.kept
        ? s.tripLoggedUntimed
        : s.tripTooShort;

/// The running trip's destination ([Habits.tripTo]) is where the phone is: within [arrivedMetres].
/// Worked out on the phone; the position is not kept.
bool atTripEnd(Place? to, double lat, double lng) =>
    to != null && distanceMeters(lat, lng, to.lat, to.lng) <= arrivedMetres;

/// Rough door-to-door bus/MRT speed for a trip with no usual time yet, in km/h of route, plus
/// the walk to the stop and the wait there.
const transitKmh = 20.0;
const transitStartMinutes = 10;

/// The time [arrivalLogMinutes] compares a trip ended by being there with: the usual time of
/// [route], else of the same trip the other way (the way back takes about as long as the way
/// there), else a rough time from the straight [km] and [mode] the trip was timed with. Null
/// when none is known. Without it the way back of a planned trip (there by Arrived, back found
/// at home) was dropped, never logged.
int? arrivalUsualMinutes(List<TripLog> logs, String route, {String? mode, double? km}) {
  final usual = tripStats(logs, route).usual;
  if (usual != null) return usual;
  if (tripRouteEnds(route) case (final from, final to)) {
    final back = tripStats(logs, tripRouteKey(to, from)).usual;
    if (back != null) return back;
  }
  if (km == null || km <= 0) return null;
  final m = TravelMode.values.where((x) => x.name == mode).firstOrNull ?? TravelMode.transit;
  return modeMinutes(m, km * 1000) ?? transitStartMinutes + (routeMetres(km * 1000) / 1000 / transitKmh * 60).round();
}

/// The night: no alerts, except the ones about the rider's own trip around then ([dueTrip]).
bool isQuietHour(DateTime now) => now.hour >= 22 || now.hour < 6;

/// Quiet for MRT disruptions: up to 5 am. From then on a rider with an early start hears of one on any
/// of their lines, not only around the usual trip.
bool isMrtQuietHour(DateTime now) => now.hour >= 22 || now.hour < 5;

/// The time [t] nearest to [now]: today's, or yesterday's or tomorrow's across midnight.
DateTime nearestTime(DateTime now, TimeOfDayHM t) {
  DateTime on(int plus) => DateTime(now.year, now.month, now.day + plus, t.hour, t.minute);
  final d = on(0).difference(now);
  return d > const Duration(hours: 12) ? on(-1) : d < const Duration(hours: -12) ? on(1) : on(0);
}

/// Whole minutes from [t] ([nearestTime]) to [now]: negative before it.
int _minutesPast(DateTime now, TimeOfDayHM t) {
  final n = DateTime(now.year, now.month, now.day, now.hour, now.minute);
  return n.difference(nearestTime(n, t)).inMinutes;
}

/// The day's trip whose usual time is about now, from an hour before until [dueTripAfter] minutes
/// after it: the only one alerts may be about in quiet hours ([isQuietHour]). [at] is the moment whose
/// card and day it belongs to: [now], or the other side of midnight for a trip that leaves there.
typedef DueTrip = ({CardKind kind, DateTime leave, DateTime at});

const dueTripAfter = 30;

/// Null when no trip is due: another time of the day, a day off or at home, or with several stops
/// once the first is done (the trips after it have no usual time).
DueTrip? dueTrip(Favorites fav, DateTime now, [DaysOff off = const DaysOff()]) {
  final moments = [
    now,
    if (now.hour == 23) DateTime(now.year, now.month, now.day + 1),
    if (now.hour == 0) DateTime(now.year, now.month, now.day - 1, 23, 59),
  ];
  for (final at in moments) {
    final kind = cardFor(at, fav);
    final ends = dayEnds(kind, fav, at, off);
    if (ends.from == null || ends.to == null || (dayStops(fav, at)?.done ?? 0) > 0) continue;
    final (go, back) = commuteTimes(fav, at);
    final time = kind == CardKind.morning ? go : back;
    final past = _minutesPast(now, time);
    if (past < -60 || past > dueTripAfter) continue;
    final leave = nearestTime(now, time);
    if (at != now && dateOnly(leave) != dateOnly(at)) continue;
    return (kind: kind, leave: leave, at: at);
  }
  return null;
}

/// True when now is within [leave - 60 min, leave], also across midnight.
bool inRainWindow(DateTime now, TimeOfDayHM leave) {
  final past = _minutesPast(now, leave);
  return past >= -60 && past <= 0;
}

String dayKey(DateTime now) =>
    '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';

// ================================================================ Phase 2, 3 and Homes
// Everything below works on the static bundles (lib/data.dart) and live endpoints.

/// Items within [radius] metres of a point, nearest first, with their distance.
List<(T, double)> within<T>(
  Iterable<T> items,
  double lat,
  double lng,
  double radius, {
  required double Function(T) latOf,
  required double Function(T) lngOf,
  int? limit,
}) {
  final out = <(T, double)>[];
  for (final it in items) {
    final d = distanceMeters(lat, lng, latOf(it), lngOf(it));
    if (d <= radius) out.add((it, d));
  }
  out.sort((a, b) => a.$2.compareTo(b.$2));
  return limit == null ? out : out.take(limit).toList();
}

/// Nearest item and its distance, or null when the list is empty.
(T, double)? nearest<T>(
  Iterable<T> items,
  double lat,
  double lng, {
  required double Function(T) latOf,
  required double Function(T) lngOf,
}) {
  (T, double)? best;
  for (final it in items) {
    final d = distanceMeters(lat, lng, latOf(it), lngOf(it));
    if (best == null || d < best.$2) best = (it, d);
  }
  return best;
}

DateTime dateOnly(DateTime t) => DateTime(t.year, t.month, t.day);

String shortDate(DateTime d) => '${d.day}/${d.month}';

/// "S$612,000" → compact "S$612k", "S$1.05M".
String sgd(int amount, {bool compact = false}) {
  if (compact) {
    if (amount >= 1000000) return 'S\$${(amount / 1000000).toStringAsFixed(2)}M';
    if (amount >= 1000) return 'S\$${(amount / 1000).round()}k';
  }
  final s = amount.toString();
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return 'S\$$b';
}

/// "2026-08" → "Aug 2026".
String monthLabel(String ym) {
  const m = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  final p = ym.split('-');
  if (p.length < 2) return ym;
  final i = int.tryParse(p[1]) ?? 0;
  return i < 1 || i > 12 ? ym : '${m[i - 1]} ${p[0]}';
}

// ---------------------------------------------------------------- dengue

/// Clusters whose area comes within [km] of a point (distance minus cluster radius).
List<(DengueCluster, double)> dengueNear(List<DengueCluster> all, double lat, double lng, {double km = 1}) {
  final out = <(DengueCluster, double)>[];
  for (final c in all) {
    final d = distanceMeters(lat, lng, c.lat, c.lng) - c.radius;
    if (d <= km * 1000) out.add((c, d < 0 ? 0 : d));
  }
  out.sort((a, b) => a.$2.compareTo(b.$2));
  return out;
}

// ---------------------------------------------------------------- taxis and parking

/// Counts taxi coordinates ([[lat, lng], ...] from /v1/taxi) within [radius] metres.
int taxisWithin(Map<String, dynamic> apiBody, double lat, double lng, {double radius = 500}) {
  final pts = apiBody['data'];
  if (pts is! List) return 0;
  var n = 0;
  for (final p in pts) {
    if (p is List && p.length >= 2) {
      if (distanceMeters(lat, lng, (p[0] as num).toDouble(), (p[1] as num).toDouble()) <= radius) n++;
    }
  }
  return n;
}

/// Available car lots per car park id from /v1/carpark: {"data": {"ACB": [total, available]}}.
Map<String, (int, int)> carparkLots(Map<String, dynamic> apiBody) {
  final d = apiBody['data'];
  if (d is! Map) return const {};
  return {
    for (final e in d.entries)
      if (e.value is List && (e.value as List).length >= 2)
        '${e.key}': (((e.value as List)[0] as num).toInt(), ((e.value as List)[1] as num).toInt()),
  };
}

// ---------------------------------------------------------------- heat and lightning

/// Heat stress category from /v1/weather/wbgt for the station nearest a point,
/// e.g. "Low", "Moderate", "High". Null when unavailable.
String? heatStressNear(Map<String, dynamic> apiBody, double lat, double lng) {
  final readings = _wbgtReadings(apiBody);
  (String, double)? best;
  for (final r in readings) {
    final d = distanceMeters(lat, lng, r.$1, r.$2);
    if (best == null || d < best.$2) best = (r.$3, d);
  }
  return best?.$1;
}

bool isHighHeat(String? category) {
  final c = (category ?? '').toLowerCase();
  return c.contains('high') || c.contains('extreme');
}

/// (lat, lng, heatStress) from data.gov.sg v2 weather?api=wbgt.
List<(double, double, String)> _wbgtReadings(Map<String, dynamic> apiBody) {
  final out = <(double, double, String)>[];
  final data = (apiBody['data'] is Map) ? (apiBody['data'] as Map)['data'] : null;
  final records = data is Map ? data['records'] : null;
  if (records is! List || records.isEmpty) return out;
  final item = (records.last as Map)['item'];
  final readings = item is Map ? item['readings'] : null;
  if (readings is! List) return out;
  for (final r in readings) {
    if (r is! Map) continue;
    final loc = (r['location'] ?? r['station']) as Map?;
    final la = loc?['latitude'] ?? (loc?['location'] as Map?)?['latitude'];
    final lo = loc?['longitude'] ?? (loc?['location'] as Map?)?['longitude'];
    final hs = r['heatStress'] ?? r['heat_stress'];
    if (la == null || lo == null || hs == null) continue;
    out.add((double.parse('$la'), double.parse('$lo'), '$hs'));
  }
  return out;
}

/// True when a lightning strike was observed within [km] of a point in the latest
/// /v1/weather/lightning reading.
bool lightningNear(Map<String, dynamic> apiBody, double lat, double lng, {double km = 5}) {
  final data = (apiBody['data'] is Map) ? (apiBody['data'] as Map)['data'] : null;
  final records = data is Map ? data['records'] : null;
  if (records is! List || records.isEmpty) return false;
  final item = (records.last as Map)['item'];
  final readings = item is Map ? item['readings'] : null;
  if (readings is! List) return false;
  for (final r in readings) {
    if (r is! Map) continue;
    final loc = r['location'] as Map?;
    final la = loc?['latitude'];
    final lo = loc?['longitude'] ?? loc?['longtitude'];
    if (la == null || lo == null) continue;
    final pla = double.tryParse('$la');
    final plo = double.tryParse('$lo');
    if (pla == null || plo == null) continue;
    if (distanceMeters(lat, lng, pla, plo) <= km * 1000) return true;
  }
  return false;
}

// ---------------------------------------------------------------- weekend and prayer

/// Indoor ideas when rain is expected at home, outdoor otherwise.
bool preferIndoor(AreaForecast? homeForecast) => homeForecast?.isRainy ?? false;

/// Index (0..5) of the next prayer after [now], or null when all have passed.
int? nextPrayerIndex(List<String> times, DateTime now) {
  final m = now.hour * 60 + now.minute;
  for (var i = 0; i < times.length; i++) {
    final p = times[i].split(':');
    if (p.length < 2) continue;
    final h = int.tryParse(p[0].trim());
    final mi = int.tryParse(p[1].trim());
    if (h == null || mi == null) continue;
    final t = h * 60 + mi;
    if (t > m) return i;
  }
  return null;
}

// ---------------------------------------------------------------- homes

class BlockScore {
  const BlockScore({
    required this.nearestMrt,
    required this.busStops400,
    required this.hawkers1km,
    required this.primary1km,
    required this.primary2km,
    required this.parks1km,
    required this.dengue1km,
  });

  final (Poi, double)? nearestMrt;
  final int busStops400;
  final int hawkers1km;
  final int primary1km;
  final int primary2km;
  final int parks1km;
  final int dengue1km;
}

BlockScore scoreBlock(
  HdbBlock b, {
  required PoiSet pois,
  required List<BusStop> stops,
  required List<Hawker> hawkers,
  required List<DengueCluster> dengue,
}) {
  double pLat(Poi p) => p.lat;
  double pLng(Poi p) => p.lng;
  final primary = pois.of(PoiKind.primarySchool);
  return BlockScore(
    nearestMrt: nearest(pois.of(PoiKind.mrt), b.lat, b.lng, latOf: pLat, lngOf: pLng),
    busStops400: within(stops, b.lat, b.lng, 400, latOf: (s) => s.lat, lngOf: (s) => s.lng).length,
    hawkers1km: within(hawkers, b.lat, b.lng, 1000, latOf: (h) => h.lat, lngOf: (h) => h.lng).length,
    primary1km: within(primary, b.lat, b.lng, 1000, latOf: pLat, lngOf: pLng).length,
    primary2km: within(primary, b.lat, b.lng, 2000, latOf: pLat, lngOf: pLng).length,
    parks1km: within(pois.of(PoiKind.park), b.lat, b.lng, 1000, latOf: pLat, lngOf: pLng).length,
    dengue1km: dengueNear(dengue, b.lat, b.lng, km: 1).length,
  );
}

/// Matches blocks by "block street" words, e.g. "123 bedok nth" or "bedok north 123".
List<HdbBlock> searchBlocks(List<HdbBlock> all, String query, {int limit = 30}) {
  final q = query.trim();
  if (isPostalCode(q)) return [for (final b in all) if (b.postal == q) b];
  final words = query
      .toUpperCase()
      .replaceAll('NORTH', 'NTH')
      .replaceAll('SOUTH', 'STH')
      .replaceAll('AVENUE', 'AVE')
      .replaceAll('STREET', 'ST')
      .replaceAll('ROAD', 'RD')
      .split(RegExp(r'\s+'))
      .where((w) => w.isNotEmpty)
      .toList();
  if (words.isEmpty) return const [];
  final out = <HdbBlock>[];
  for (final b in all) {
    final hay = '${b.block} ${b.street} ${b.town}';
    if (words.every((w) => b.block == w || hay.contains(w))) {
      out.add(b);
      if (out.length >= limit) break;
    }
  }
  return out;
}

// ---------------------------------------------------------------- family share

const _sharePrefix = 'DL1:';

/// What goes into a family share code. Default: home and school (work is usually personal).
class ShareChoice {
  const ShareChoice({
    this.places = const {PlaceKind.home, PlaceKind.school},
    this.lines = true,
    this.hawkers = false,
  });
  final Set<PlaceKind> places;

  /// Starred MRT lines and the default leave times.
  final bool lines;
  final bool hawkers;

  ShareChoice copyWith({Set<PlaceKind>? places, bool? lines, bool? hawkers}) => ShareChoice(
        places: places ?? this.places,
        lines: lines ?? this.lines,
        hawkers: hawkers ?? this.hawkers,
      );
}

/// Compact share code with the chosen places, lines and times, and hawkers. No account or server.
String encodeShareCode(Favorites fav, [ShareChoice choice = const ShareChoice(places: {
  PlaceKind.home,
  PlaceKind.work,
  PlaceKind.school,
})]) {
  final payload = {
    'p': [
      for (final p in fav.places.values)
        if (choice.places.contains(p.kind)) p.toJson(),
    ],
    if (choice.lines) ...{
      'l': fav.lines.toList()..sort(),
      'h': fav.leaveHome.toString(),
      'w': fav.leaveWork.toString(),
    },
    if (choice.hawkers && fav.hawkers.isNotEmpty) 'k': fav.hawkers.toList()..sort(),
  };
  return _sharePrefix + base64Url.encode(utf8.encode(jsonEncode(payload)));
}

/// What a share code holds, before the receiver decides what to take.
class ShareImport {
  const ShareImport({this.places = const {}, this.lines, this.leaveHome, this.leaveWork, this.hawkers = const {}});
  final Map<PlaceKind, Place> places;

  /// Null when the code did not include lines and times.
  final Set<String>? lines;
  final TimeOfDayHM? leaveHome;
  final TimeOfDayHM? leaveWork;
  final Set<String> hawkers;

  bool get isEmpty => places.isEmpty && lines == null && hawkers.isEmpty;
}

/// Reads a share code, or null when it is not one (or holds nothing).
ShareImport? readShareCode(String code) {
  final c = code.trim();
  if (!c.startsWith(_sharePrefix)) return null;
  try {
    final j = jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(c.substring(_sharePrefix.length)))))
        as Map<String, dynamic>;
    final places = <PlaceKind, Place>{};
    for (final p in (j['p'] as List? ?? const [])) {
      final place = Place.fromJson(p as Map<String, dynamic>);
      // A place with no position cannot be shown or routed to: left out, the rest still counts.
      if (place.hasPosition) places[place.kind] = place;
    }
    final hasLines = j.containsKey('l');
    final imp = ShareImport(
      places: places,
      lines: hasLines ? {for (final l in (j['l'] as List? ?? const [])) '$l'} : null,
      leaveHome: hasLines ? TimeOfDayHM.parse('${j['h'] ?? '7:30'}') : null,
      leaveWork: hasLines ? TimeOfDayHM.parse('${j['w'] ?? '18:0'}') : null,
      hawkers: {for (final h in (j['k'] as List? ?? const [])) '$h'},
    );
    return imp.isEmpty ? null : imp;
  } on Object {
    return null;
  }
}

/// Places in [imp] that would replace a different place the receiver already saved.
Set<PlaceKind> shareConflicts(ShareImport imp, Favorites current) => {
      for (final e in imp.places.entries)
        if (current.places[e.key] case final mine?
            when !mine.hasPosition ||
                !e.value.hasPosition ||
                distanceMeters(mine.lat, mine.lng, e.value.lat, e.value.lng) > 50)
          e.key,
    };

/// Applies the parts of [imp] the receiver picked. Places in [take] are added or replaced;
/// the rest of the receiver's places and settings stay. Hawkers are added, not replaced.
/// Starred lines are only replaced when the code has some; leave times always come along.
Favorites applyShare(Favorites current, ShareImport imp, {required Set<PlaceKind> take, bool lines = true, bool hawkers = true}) =>
    current.copyWith(
      places: {
        ...current.places,
        for (final e in imp.places.entries)
          if (take.contains(e.key)) e.key: e.value,
      },
      // An empty set from the sender means "no starred lines", not "clear mine": keep the receiver's.
      lines: lines && imp.lines != null && imp.lines!.isNotEmpty ? imp.lines : null,
      leaveHome: lines ? imp.leaveHome : null,
      leaveWork: lines ? imp.leaveWork : null,
      hawkers: hawkers && imp.hawkers.isNotEmpty ? {...current.hawkers, ...imp.hawkers} : null,
    );

/// Old behaviour, kept for callers that take everything: applies [code] on top of [current].
Favorites? decodeShareCode(String code, Favorites current) {
  final imp = readShareCode(code);
  if (imp == null) return null;
  return applyShare(current, imp, take: imp.places.keys.toSet());
}

// ---------------------------------------------------------------- today alerts

enum AlertKind { rain, mrt, hawker, dengue, heat, lightning, haze }

class TodayAlert {
  const TodayAlert(this.kind, this.text);
  final AlertKind kind;
  final String text;
}

/// The short list of things worth knowing right now, most urgent first.
/// Every input is optional so the list fills in as data arrives.
List<TodayAlert> todayAlerts({
  required Favorites fav,
  required DateTime now,
  required S s,
  Map<String, dynamic>? forecast,
  Map<String, dynamic>? trainAlerts,
  List<Hawker> hawkers = const [],
  List<DengueCluster> dengue = const [],
  Map<String, dynamic>? wbgt,
  Map<String, dynamic>? lightning,
  Map<String, dynamic>? psi,
  Map<String, dynamic>? pm25,
  DaysOff off = const DaysOff(),
}) {
  final out = <TodayAlert>[];
  final kind = cardFor(now, fav);

  final homePlace = fav.places[PlaceKind.home];
  if (homePlace != null && (psi != null || pm25 != null)) {
    final air = airNear(psi, pm25, homePlace.lat, homePlace.lng);
    if (air != null && air.level.index >= AirLevel.unhealthy.index) {
      out.add(TodayAlert(AlertKind.haze, s.airAdviceShort(air.level)));
    }
  }

  if (trainAlerts != null) {
    final bad = lineStatuses(trainAlerts, watchedLines(fav)).where((l) => l.disrupted).map((l) => l.line).toList();
    if (bad.isNotEmpty) out.add(TodayAlert(AlertKind.mrt, s.mrtAlert(bad.join(', '))));
  }

  // School alerts only on days with class; at weekends and in the holidays the school is empty.
  final school = isSchoolDay(fav, now, off) ? fav.places[PlaceKind.school] : null;
  final home = fav.places[PlaceKind.home];
  if (lightning != null) {
    final spots = <Place>[if (home != null) home, if (school != null) school];
    if (spots.any((p) => lightningNear(lightning, p.lat, p.lng))) {
      out.add(TodayAlert(AlertKind.lightning, s.lightningNear));
    }
  }

  if (forecast != null) {
    final ends = dayEnds(kind, fav, now, off);
    final candidates = [ends.from, if (ends.to != null) ends.to];
    for (final p in candidates) {
      if (p == null) continue;
      final f = forecastNear(forecast, p.lat, p.lng);
      if (f != null && f.isRainy) {
        out.add(TodayAlert(AlertKind.rain, s.rainAt(placeShortName(s, p))));
        break;
      }
    }
  }

  if (wbgt != null && school != null) {
    final level = heatStressNear(wbgt, school.lat, school.lng);
    if (isHighHeat(level)) {
      out.add(TodayAlert(AlertKind.heat, s.heatAt(s.placeLabel('school'), level!.toLowerCase())));
    }
  }

  final today = dateOnly(now);
  for (final h in hawkers.where((h) => fav.hawkers.contains(h.id))) {
    final tomorrow = today.add(const Duration(days: 1));
    final day = h.closureOn(today) != null ? today : (h.closureOn(tomorrow) != null ? tomorrow : null);
    if (day == null) continue;
    final alt = openAlternatives(hawkers, h, day, limit: 1);
    final base = day == today ? s.hawkerClosedToday(h.name) : s.hawkerClosedTomorrow(h.name);
    out.add(TodayAlert(
      AlertKind.hawker,
      alt.isEmpty ? base : '$base. ${s.tryInstead(alt.first.$1.name, s.metres(alt.first.$2))}',
    ));
  }

  for (final p in <Place>[if (home != null) home, if (school != null) school]) {
    final n = dengueNear(dengue, p.lat, p.lng, km: 1).length;
    if (n > 0) out.add(TodayAlert(AlertKind.dengue, s.dengueNear(s.placeLabel(p.kind.name), n)));
  }
  return out;
}


// ---------------------------------------------------------------- addresses (OneMap)

String _titleCase(String s) => s.split(' ').map(capitalizeWord).join(' ');

/// Results of https://www.onemap.gov.sg/api/common/elastic/search, de-duplicated by postal code.
List<AddressHit> parseOneMap(Map<String, dynamic> body) {
  final out = <AddressHit>[];
  final seen = <String>{};
  for (final r in (body['results'] as List? ?? const [])) {
    if (r is! Map) continue;
    final lat = double.tryParse('${r['LATITUDE']}');
    final lng = double.tryParse('${r['LONGITUDE']}');
    if (lat == null || lng == null) continue;
    String clean(Object? v) => v == null || '$v' == 'NIL' ? '' : '$v'.trim();
    final block = clean(r['BLK_NO']);
    final road = clean(r['ROAD_NAME']);
    final building = clean(r['BUILDING']);
    final postal = clean(r['POSTAL']);
    if (!seen.add(postal.isEmpty ? '$lat,$lng' : postal)) continue;
    final street = _titleCase([block, road].where((x) => x.isNotEmpty).join(' '));
    final label = building.isNotEmpty && !building.contains('HDB-') && building != road
        ? '$street (${_titleCase(building)})'
        : street;
    out.add(AddressHit(
      label: label.isEmpty ? clean(r['SEARCHVAL']) : label,
      block: block,
      road: road,
      building: building,
      postal: postal,
      lat: lat,
      lng: lng,
    ));
  }
  return out;
}

/// Plan a trip: a query that starts with a number ("560201", "201 Ang Mo Kio") or "Blk"/"Block"
/// and a number is an address for OneMap; anything else is a place name for place search.
bool looksLikeAddress(String q) => RegExp(r'^\s*(\d|(blk|block)\s*\d)', caseSensitive: false).hasMatch(q);

/// Results of /v1/places (Geoapify, cut down on our server), de-duplicated by label and postal code
/// (or position): two outlets of a chain on one street stay apart. The label is the
/// name and the street ("Putra Minang, 51 Bencoolen Street"); the postal code is shown apart,
/// so "Singapore" and "Singapore 189630" are left out of the street.
List<AddressHit> parsePlaces(Map<String, dynamic> body) {
  final out = <AddressHit>[];
  final seen = <String>{};
  final rows = body['data'];
  for (final r in rows is List ? rows : const []) {
    if (r is! Map) continue;
    final lat = r['lat'], lng = r['lng'];
    final name = '${r['name'] ?? ''}'.trim();
    if (lat is! num || lng is! num || name.isEmpty) continue;
    final road = '${r['address'] ?? ''}'
        .split(',')
        .map((p) => p.trim())
        .where((p) => p.isNotEmpty && !RegExp(r'^Singapore( \d{6})?$', caseSensitive: false).hasMatch(p))
        .join(', ');
    final label = road.isEmpty || road.toLowerCase() == name.toLowerCase() ? name : '$name, $road';
    final postal = '${r['postal'] ?? ''}'.trim();
    if (!seen.add('$label|${postal.isEmpty ? '$lat,$lng' : postal}')) continue;
    out.add(AddressHit(
      label: label,
      block: '',
      road: road,
      building: name,
      postal: postal,
      lat: lat.toDouble(),
      lng: lng.toDouble(),
      name: name,
    ));
  }
  return out;
}

/// The HDB block matching a OneMap hit: same block number, closest within 250 m.
HdbBlock? blockForAddress(List<HdbBlock> blocks, AddressHit hit) {
  HdbBlock? best;
  var bestD = 250.0;
  for (final b in blocks) {
    if (b.block.toUpperCase() != hit.block.toUpperCase()) continue;
    final d = distanceMeters(hit.lat, hit.lng, b.lat, b.lng);
    if (d < bestD) {
      best = b;
      bestD = d;
    }
  }
  return best;
}

bool isPostalCode(String q) => RegExp(r'^\d{6}$').hasMatch(q.trim());

// ---------------------------------------------------------------- weather details

/// Rainfall (mm in the last 5 minutes) at the station nearest a point, from
/// /v1/weather/rainfall: (station name, mm, distance in metres).
(String, double, double)? rainfallNear(Map<String, dynamic> apiBody, double lat, double lng) {
  final data = (apiBody['data'] is Map) ? (apiBody['data'] as Map)['data'] : null;
  if (data is! Map) return null;
  final stations = <String, (String, double, double)>{};
  for (final s in (data['stations'] as List? ?? const [])) {
    if (s is! Map) continue;
    final loc = s['location'] as Map?;
    final la = double.tryParse('${loc?['latitude']}');
    final lo = double.tryParse('${loc?['longitude']}');
    if (la == null || lo == null) continue;
    stations['${s['id']}'] = ('${s['name'] ?? s['id']}', la, lo);
  }
  final readings = data['readings'] as List?;
  if (readings == null || readings.isEmpty) return null;
  final latest = readings.first as Map;
  (String, double, double)? best;
  for (final r in (latest['data'] as List? ?? const [])) {
    if (r is! Map) continue;
    final st = stations['${r['stationId']}'];
    final v = double.tryParse('${r['value']}');
    if (st == null || v == null) continue;
    final d = distanceMeters(lat, lng, st.$2, st.$3);
    if (best == null || d < best.$3) best = (st.$1, v, d);
  }
  return best;
}

/// Latest UV index from /v1/weather/uv, or null.
int? uvIndex(Map<String, dynamic> apiBody) {
  final data = (apiBody['data'] is Map) ? (apiBody['data'] as Map)['data'] : null;
  final records = data is Map ? data['records'] : null;
  if (records is! List || records.isEmpty) return null;
  final index = (records.first as Map)['index'];
  if (index is! List || index.isEmpty) return null;
  Map? latest;
  for (final i in index) {
    if (i is! Map) continue;
    if (latest == null || '${i['hour']}'.compareTo('${latest['hour']}') > 0) latest = i;
  }
  return int.tryParse('${latest?['value']}') ?? (latest?['value'] as num?)?.round();
}

/// WBGT in °C at the station nearest a point, with its heat stress category.
(double, String)? wbgtNear(Map<String, dynamic> apiBody, double lat, double lng) {
  final data = (apiBody['data'] is Map) ? (apiBody['data'] as Map)['data'] : null;
  final records = data is Map ? data['records'] : null;
  if (records is! List || records.isEmpty) return null;
  final item = (records.last as Map)['item'];
  final readings = item is Map ? item['readings'] : null;
  if (readings is! List) return null;
  (double, String, double)? best;
  for (final r in readings) {
    if (r is! Map) continue;
    final loc = r['location'] as Map?;
    final la = double.tryParse('${loc?['latitude']}');
    final lo = double.tryParse('${loc?['longitude']}');
    final w = double.tryParse('${r['wbgt']}');
    if (la == null || lo == null || w == null) continue;
    final d = distanceMeters(lat, lng, la, lo);
    if (best == null || d < best.$3) best = (w, '${r['heatStress'] ?? ''}', d);
  }
  return best == null ? null : (best.$1, best.$2);
}

// ---------------------------------------------------------------- hawker alternatives

/// Hawker centres open on [day] near a closed one, nearest first.
List<(Hawker, double)> openAlternatives(List<Hawker> all, Hawker closed, DateTime day,
    {double radius = 2500, int limit = 2}) {
  return within(all, closed.lat, closed.lng, radius, latOf: (h) => h.lat, lngOf: (h) => h.lng)
      .where((e) => e.$1.id != closed.id && e.$1.closureOn(day) == null)
      .take(limit)
      .toList();
}

// ---------------------------------------------------------------- schools

/// Schools of one kind within 1 km and between 1 and 2 km of a point (straight line).
(List<(Poi, double)>, List<(Poi, double)>) schoolsByBand(List<Poi> schools, double lat, double lng) {
  final all = within(schools, lat, lng, 2000, latOf: (p) => p.lat, lngOf: (p) => p.lng);
  return (all.where((e) => e.$2 <= 1000).toList(), all.where((e) => e.$2 > 1000).toList());
}


// ---------------------------------------------------------------- air quality (haze)

class AirQuality {
  const AirQuality({required this.region, this.psi24, this.pm25, required this.level});
  final String region; // north, south, east, west, central
  final int? psi24;
  final int? pm25; // 1-hour PM2.5 concentration, µg/m³
  final AirLevel level;
}

AirLevel psiLevel(int psi) => psi > 300
    ? AirLevel.hazardous
    : psi > 200
        ? AirLevel.veryUnhealthy
        : psi > 100
            ? AirLevel.unhealthy
            : psi > 50
                ? AirLevel.moderate
                : AirLevel.good;

/// NEA 1-hour PM2.5 bands: I 0–55, II 56–150, III 151–250, IV 251+.
AirLevel pm25Level(int v) => v > 250
    ? AirLevel.hazardous
    : v > 150
        ? AirLevel.veryUnhealthy
        : v > 55
            ? AirLevel.unhealthy
            : AirLevel.good;

/// Air quality for the NEA region nearest a point, from /v1/weather/psi and /pm25.
/// The level is the worse of the 24-hour PSI band and the 1-hour PM2.5 band.
AirQuality? airNear(Map<String, dynamic>? psiBody, Map<String, dynamic>? pm25Body, double lat, double lng) {
  Map? inner(Map<String, dynamic>? b) => (b?['data'] is Map) ? (b!['data'] as Map)['data'] as Map? : null;
  final psi = inner(psiBody);
  final pm = inner(pm25Body);
  final meta = (psi?['regionMetadata'] ?? pm?['regionMetadata']) as List?;
  if (meta == null) return null;
  String? region;
  var best = double.infinity;
  for (final r in meta) {
    if (r is! Map || r['name'] == 'national') continue;
    final loc = r['labelLocation'] as Map?;
    final la = double.tryParse('${loc?['latitude']}');
    final lo = double.tryParse('${loc?['longitude']}');
    if (la == null || lo == null) continue;
    final d = distanceMeters(lat, lng, la, lo);
    if (d < best) {
      best = d;
      region = '${r['name']}';
    }
  }
  if (region == null) return null;
  int? reading(Map? data, String key) {
    final items = data?['items'] as List?;
    if (items == null || items.isEmpty) return null;
    final readings = (items.last as Map)['readings'] as Map?;
    final v = (readings?[key] as Map?)?[region];
    return v is num ? v.round() : int.tryParse('$v');
  }

  final psi24 = reading(psi, 'psi_twenty_four_hourly');
  final pm25 = reading(pm, 'pm25_one_hourly');
  if (psi24 == null && pm25 == null) return null;
  final a = psi24 == null ? AirLevel.good : psiLevel(psi24);
  final b = pm25 == null ? AirLevel.good : pm25Level(pm25);
  return AirQuality(region: region, psi24: psi24, pm25: pm25, level: a.index >= b.index ? a : b);
}

// ---------------------------------------------------------------- emergency

/// Nearest points of one emergency layer.
/// Places marked "Temporarily Closed" are left out.
List<(EPoint, double)> nearestPoints(List<EPoint> all, double lat, double lng, {int limit = 3, double radius = 30000}) =>
    within(all.where((p) => !isTemporarilyClosed(p.name)), lat, lng, radius,
        latOf: (p) => p.lat, lngOf: (p) => p.lng, limit: limit);


// ---------------------------------------------------------------- taxis (detail)

/// Taxi positions from /v1/taxi as (lat, lng).
List<(double, double)> taxiPoints(Map<String, dynamic> apiBody) {
  final pts = apiBody['data'];
  if (pts is! List) return const [];
  return [
    for (final p in pts)
      if (p is List && p.length >= 2) ((p[0] as num).toDouble(), (p[1] as num).toDouble()),
  ];
}

/// Taxis within 200 m, 500 m and 1 km of a point.
(int, int, int) taxiBands(List<(double, double)> pts, double lat, double lng) {
  var a = 0, b = 0, c = 0;
  for (final (la, lo) in pts) {
    final d = distanceMeters(lat, lng, la, lo);
    if (d <= 200) a++;
    if (d <= 500) b++;
    if (d <= 1000) c++;
  }
  return (a, b, c);
}

/// How easy a free taxi is right now, from the counts within 500 m and 1 km: 0 (none
/// within 1 km), 1 hard, 2 might take a while, 3 easy, 4 very easy.
int taxiEase(int within500, int within1k) {
  if (within1k == 0) return 0;
  if (within500 >= 5 || within1k >= 15) return 4;
  if (within500 >= 2 || within1k >= 8) return 3;
  if (within1k >= 3) return 2;
  return 1;
}

/// Free taxis within [radius] metres of a point (e.g. around a taxi stand).
int taxisAround(List<(double, double)> pts, double lat, double lng, {double radius = 200}) =>
    pts.where((p) => distanceMeters(lat, lng, p.$1, p.$2) <= radius).length;

/// 8-point compass direction of an offset in metres: 0 north, 1 north-east ... 7 north-west.
int compass8(double east, double north) {
  final deg = (math.atan2(east, north) * 180 / math.pi + 360) % 360;
  return ((deg + 22.5) ~/ 45) % 8;
}

/// Offset in metres (east, north) of a point from an origin; good enough within a few km.
(double, double) offsetMetres(double lat0, double lng0, double lat, double lng) =>
    ((lng - lng0) * 111320 * math.cos(lat0 * math.pi / 180), (lat - lat0) * 110540);


// ---------------------------------------------------------------- trips: buses that go there

/// LTA bus routes bundle: `"<service>|<direction>"` -> stops in order with km from start.
class BusRoutes {
  const BusRoutes(this.routes);
  final Map<String, List<(String, double)>> routes;
  static const empty = BusRoutes({});

  factory BusRoutes.fromBundle(Map<String, dynamic> j) => BusRoutes({
        for (final e in j.entries)
          if (e.value is List)
            e.key: [
              for (final r in e.value as List)
                if (r is List && r.length >= 2) ('${r[0]}', (r[1] as num).toDouble()),
            ],
      });
}

/// How a service gets from the origin stop to the destination.
class DirectRide {
  const DirectRide({required this.service, required this.alightAt, required this.stops, required this.km, required this.minutes, this.routeKey = ''});
  final String service;

  /// Key into [BusRoutes.routes] ("service|direction"), for the stop before [alightAt].
  final String routeKey;
  final String alightAt; // bus stop code to get off
  final int stops;
  final double km;

  /// Rough minutes on the bus ([routeMinutes]).
  final int minutes;
}

/// Services that run only at peak hours or at night (express "e", City Direct 640-699,
/// NightRider, Nite): the routes bundle has no hours, so options never rely on them.
bool peakOnlyService(String service) => RegExp(r'^(6[4-9]\d[A-Z]?|\d+e|NR\d+|\d+N)$').hasMatch(service);

/// Services whose route has the stop [code], in the order of the routes.
List<String> servicesAt(BusRoutes routes, String code) => {
      for (final e in routes.routes.entries)
        if (e.value.any((x) => x.$1 == code)) e.key.split('|').first,
    }.toList();

/// Services that stop at [origin] and later at one of [destStops], best option per service.
Map<String, DirectRide> directRides(BusRoutes routes, String origin, Set<String> destStops) {
  final out = <String, DirectRide>{};
  routes.routes.forEach((key, stops) {
    final service = key.split('|').first;
    final i = stops.indexWhere((s) => s.$1 == origin);
    if (i < 0) return;
    for (var j = i + 1; j < stops.length; j++) {
      if (!destStops.contains(stops[j].$1)) continue;
      final ride = DirectRide(
          service: service,
          alightAt: stops[j].$1,
          stops: j - i,
          km: stops[j].$2 - stops[i].$2,
          minutes: routeMinutes(stops, i, j),
          routeKey: key);
      final best = out[service];
      if (best == null || ride.km < best.km) out[service] = ride;
      break;
    }
  });
  return out;
}

/// Finds [e]'s bus on its route towards [stopCode]: looks at up to 40 stops before it (in
/// every direction and loop pass that serves the stop) and takes the route stop nearest
/// the bus, within 400 m. Null when LTA sent no position.
BusWhere? busWhere(BusEta e, String stopCode, BusRoutes routes, Map<String, BusStop> stops) {
  final lat = e.lat, lng = e.lng;
  if (lat == null || lng == null) return null;
  final here = stops[stopCode];
  final metres = here == null ? 0.0 : distanceMeters(lat, lng, here.lat, here.lng);
  final m = _busOnRoute(e, stopCode, routes, stops);
  if (m == null && here == null) return null;
  return BusWhere(near: m == null ? null : stops[m.list[m.j].$1], stopsAway: m == null ? null : m.i - m.j, metres: metres);
}

/// Route stops this close to the nearest one are as likely to be where the bus is (GPS, and a
/// road that passes the same street twice, such as a loop down and back up Orchard Road).
const busPassTieMetres = 150.0;

/// Where a coming bus is on its route to [stopCode]: the route ([list]), the rider's stop in it
/// ([i]) and the stop the bus is at ([j], within 400 m and at most 40 stops back). When stops of
/// both passes of a loop are about as near ([busPassTieMetres]), the one whose distance in stops
/// fits the arrival time ([routeMinutes]) wins, then the nearer. Null without a
/// position or a stop near it.
({List<(String, double)> list, int i, int j})? _busOnRoute(
    BusEta e, String stopCode, BusRoutes routes, Map<String, BusStop> stops) {
  final lat = e.lat, lng = e.lng;
  if (lat == null || lng == null) return null;
  final prefix = '${e.service}|';
  final found = <({List<(String, double)> list, int i, int j, double d})>[];
  for (final entry in routes.routes.entries) {
    if (!entry.key.startsWith(prefix)) continue;
    final list = entry.value;
    for (var i = 0; i < list.length; i++) {
      if (list[i].$1 != stopCode) continue;
      for (var j = math.max(0, i - 40); j <= i; j++) {
        final st = stops[list[j].$1];
        if (st == null) continue;
        final d = distanceMeters(lat, lng, st.lat, st.lng);
        if (d < 400) found.add((list: list, i: i, j: j, d: d));
      }
    }
  }
  if (found.isEmpty) return null;
  final nearest = found.map((f) => f.d).reduce(math.min);
  int misfit(({List<(String, double)> list, int i, int j, double d}) f) =>
      (routeMinutes(f.list, f.j, f.i) - e.minutes).abs();
  final close = found.where((f) => f.d <= nearest + busPassTieMetres).toList()
    ..sort((a, b) {
      final c = misfit(a).compareTo(misfit(b));
      return c != 0 ? c : a.d.compareTo(b.d);
    });
  final best = close.first;
  return (list: best.list, i: best.i, j: best.j);
}

/// The stops a coming bus still has to pass to reach the rider's stop, for "Where's my bus?".
/// [stops] ends with the rider's stop; [busAt] is the index of the stop the bus is at (found as in
/// [busWhere], one stop already passed is kept above it), null when the position is unknown:
/// then the last 5 stops before the rider's stop are shown without a bus. With [between] the bus
/// is at no stop (a long stretch, such as an expressway): it has left `stops[busAt]` and is on
/// its way to the next one, [metres] in a straight line from the rider's stop.
class BusStrip {
  const BusStrip(this.stops, {this.busAt, this.between = false, this.metres = 0});
  final List<BusStop> stops;
  final int? busAt;
  final bool between;
  final double metres;
}

/// The arrival to show first in "Where's my bus?" when the rider tapped the one due in [minutes]:
/// its place among [buses] (one service's arrivals at the stop), the nearest time when the
/// arrivals were refreshed since. 0 when [minutes] is null.
int busPick(List<BusEta> buses, int? minutes) {
  if (minutes == null) return 0;
  var best = 0;
  for (var i = 1; i < buses.length; i++) {
    if ((buses[i].minutes - minutes).abs() < (buses[best].minutes - minutes).abs()) best = i;
  }
  return best;
}

BusStrip? busStrip(BusEta e, String stopCode, BusRoutes routes, Map<String, BusStop> stops) {
  final prefix = '${e.service}|';
  final lat = e.lat, lng = e.lng;
  List<(String, double)>? best, any, seg;
  var bestI = 0, bestJ = 0, anyI = 0, segI = 0, segJ = 0;
  // Between two stops: the pair the bus is most nearly in line with. On the road from a to b the
  // two straight distances never add up to more than the road itself (400 m of GPS slack).
  var segExtra = double.infinity;
  for (final entry in routes.routes.entries) {
    if (!entry.key.startsWith(prefix)) continue;
    final list = entry.value;
    for (var i = 0; i < list.length; i++) {
      if (list[i].$1 != stopCode) continue;
      if (any == null) {
        any = list;
        anyI = i;
      }
      if (lat == null || lng == null) continue;
      for (var j = math.max(0, i - 40); j <= i; j++) {
        final st = stops[list[j].$1];
        if (st == null) continue;
        final d = distanceMeters(lat, lng, st.lat, st.lng);
        final next = j < i ? stops[list[j + 1].$1] : null;
        if (next == null) continue;
        final via = d + distanceMeters(lat, lng, next.lat, next.lng);
        final extra = via - distanceMeters(st.lat, st.lng, next.lat, next.lng);
        if (via <= (list[j + 1].$2 - list[j].$2) * 1000 + 400 && extra < segExtra) {
          segExtra = extra;
          seg = list;
          segI = i;
          segJ = j;
        }
      }
    }
  }
  // The stop the bus is at: the same choice as [busWhere], so the sheet and the board agree.
  if (_busOnRoute(e, stopCode, routes, stops) case final m?) {
    best = m.list;
    bestI = m.i;
    bestJ = m.j;
  }
  List<BusStop> take(List<(String, double)> list, int from, int to) => [
        for (var k = from; k <= to; k++)
          if (stops[list[k].$1] case final s?) s,
      ];
  if (best != null) {
    final from = math.max(0, bestJ - 1);
    final strip = take(best, from, bestI);
    final at = strip.indexWhere((s) => s.code == best![bestJ].$1);
    return BusStrip(strip, busAt: at < 0 ? null : at);
  }
  if (seg != null) {
    final mine = stops[stopCode]!;
    return BusStrip(take(seg, segJ, segI),
        busAt: 0, between: true, metres: distanceMeters(lat!, lng!, mine.lat, mine.lng));
  }
  if (any != null) return BusStrip(take(any, math.max(0, anyI - 5), anyI));
  return null;
}

/// Direct rides from [stop] to [to] without long detours: a loop service that goes the
/// long way round (more than 3x the straight distance + 2 km) is left out.
Map<String, DirectRide> tripRides(BusRoutes routes, BusStop stop, Place to, Set<String> destStops) {
  final straightKm = distanceMeters(stop.lat, stop.lng, to.lat, to.lng) / 1000;
  return {
    for (final e in directRides(routes, stop.code, destStops).entries)
      if (e.value.km <= straightKm * 3 + 2) e.key: e.value,
  };
}

/// Saved stops that still belong to a place: within [radius] m of its address.
/// Stops picked for an earlier address (the user moved) are ignored.
List<BusStop> usableStops(Place p, {double radius = 800}) => !p.hasAddress
    ? p.stops
    : [for (final s in p.stops) if (distanceMeters(p.addrLat!, p.addrLng!, s.lat, s.lng) <= radius) s];

/// Stops to keep when a place gets a new address: the saved ones near it, else the
/// two nearest within 600 m of the new address. The flag says the stops were picked for the user.
(List<BusStop>, bool) stopsForNewAddress(List<BusStop> saved, List<BusStop> all, double lat, double lng) {
  final keep = [for (final s in saved) if (distanceMeters(lat, lng, s.lat, s.lng) <= 800) s];
  if (keep.isNotEmpty) return (keep, false);
  final picked = [
    for (final s in nearestStops(all, lat, lng, limit: 2))
      if (distanceMeters(lat, lng, s.lat, s.lng) <= 600) s,
  ];
  return (picked, picked.isNotEmpty);
}

/// Stops to look for at the destination: the place's own stops plus any within [radius] m.
Set<String> destinationStops(Place dest, List<BusStop> all, {double radius = 400}) => {
      for (final s in usableStops(dest)) s.code,
      for (final (s, _) in within(all, dest.lat, dest.lng, radius, latOf: (s) => s.lat, lngOf: (s) => s.lng)) s.code,
    };

// ---------------------------------------------------------------- trips: driving and cycling

/// One car park with live lots: from /v1/parking.
class ParkingLot {
  const ParkingLot({
    required this.id,
    required this.agency,
    required this.lat,
    required this.lng,
    required this.lotType,
    required this.available,
    required this.name,
  });
  final String id;
  final String agency;
  final double lat;
  final double lng;
  final String lotType; // C car, Y motorcycle
  final int available;
  final String name;
}

List<ParkingLot> parseParking(Map<String, dynamic> apiBody) {
  final rows = apiBody['data'];
  if (rows is! List) return const [];
  return [
    for (final r in rows)
      if (r is List && r.length >= 7)
        ParkingLot(
          id: '${r[0]}',
          agency: '${r[1]}',
          lat: (r[2] as num).toDouble(),
          lng: (r[3] as num).toDouble(),
          lotType: '${r[4]}',
          available: (r[5] as num).toInt(),
          name: '${r[6]}',
        ),
  ];
}

/// Car parks with [lotType] lots near a point, nearest first.
List<(ParkingLot, double)> parkingNear(List<ParkingLot> all, double lat, double lng, String lotType,
        {double radius = 600, int limit = 5}) =>
    within(all.where((p) => p.lotType == lotType), lat, lng, radius,
        latOf: (p) => p.lat, lngOf: (p) => p.lng, limit: limit);

// ---------------------------------------------------------------- live LTA details per mode

/// One place on a mode card: a car park with its free lots, or bicycle parking.
class ExtraSpot {
  const ExtraSpot({
    required this.name,
    required this.lat,
    required this.lng,
    required this.metres,
    this.lots,
    this.agency = '',
    this.rackType = '',
    this.racks,
    this.sheltered,
  });
  final String name;
  final double lat;
  final double lng;

  /// Distance from the trip's destination.
  final double metres;

  /// Car parks: free lots and who runs it (HDB, URA, LTA).
  final int? lots;
  final String agency;

  /// Bicycle parking: LTA's rack type, the number of racks and whether it is sheltered
  /// (null when not known).
  final String rackType;
  final int? racks;
  final bool? sheltered;
}

/// What LTA knows for one mode near a point of the trip: [spots] (car parks, bicycle parking)
/// or [taxis] (free taxis within [radius] m), read at [asOf].
class TripExtras {
  const TripExtras({required this.mode, this.spots = const [], this.taxis, this.radius = 0, this.asOf});
  final TravelMode mode;
  final List<ExtraSpot> spots;
  final int? taxis;
  final int radius;
  final DateTime? asOf;
}

/// The modes with live LTA details on their card.
const extrasModes = {TravelMode.bicycle, TravelMode.car, TravelMode.motorcycle, TravelMode.taxi};

/// Radius and number of places when the phone works the details out itself (the trip's end is
/// the phone's own position, which is never sent): the same as the server's.
const extrasParkingMetres = 1000.0;
const extrasBicycleMetres = 500.0;
const extrasTaxiMetres = 500;
const extrasMax = 3;

/// A point as /v1/trip-extras takes it: 4 decimals, about 11 m.
double extrasCoord(double v) => (v * 10000).round() / 10000;

/// The answer of /v1/trip-extras for [mode]; null when it is not one.
TripExtras? parseTripExtras(Map<String, dynamic> body, TravelMode mode) {
  final data = body['data'];
  if (data is! Map || data['mode'] != mode.name) return null;
  final radius = data['radius'] is num ? (data['radius'] as num).toInt() : 0;
  final asOf = fetchedAt(body);
  if (mode == TravelMode.taxi) {
    final n = data['count'];
    return n is num ? TripExtras(mode: mode, taxis: n.toInt(), radius: radius, asOf: asOf) : null;
  }
  final items = data['items'];
  if (items is! List) return null;
  return TripExtras(
    mode: mode,
    radius: radius,
    asOf: asOf,
    spots: [
      for (final i in items)
        if (i is Map && i['la'] is num && i['lo'] is num)
          ExtraSpot(
            name: '${i['name'] ?? ''}',
            lat: (i['la'] as num).toDouble(),
            lng: (i['lo'] as num).toDouble(),
            metres: i['m'] is num ? (i['m'] as num).toDouble() : 0,
            lots: i['lots'] is num ? (i['lots'] as num).toInt() : null,
            agency: '${i['agency'] ?? ''}',
            rackType: '${i['type'] ?? ''}',
            racks: i['racks'] is num ? (i['racks'] as num).toInt() : null,
            sheltered: i['sheltered'] is bool ? i['sheltered'] as bool : null,
          ),
    ],
  );
}

/// The same details worked out on the phone, for a trip end that is the phone's own position:
/// car parks from the /v1/parking answer, taxis from /v1/taxi, bicycle racks from the bundle.
TripExtras localTripExtras(
  TravelMode mode,
  double lat,
  double lng, {
  Map<String, dynamic>? parking,
  Map<String, dynamic>? taxis,
  List<EPoint> racks = const [],
}) {
  switch (mode) {
    case TravelMode.taxi:
      final body = taxis ?? const <String, dynamic>{};
      return TripExtras(
          mode: mode, taxis: taxiBands(taxiPoints(body), lat, lng).$2, radius: extrasTaxiMetres, asOf: fetchedAt(body));
    case TravelMode.bicycle:
      return TripExtras(mode: mode, radius: extrasBicycleMetres.round(), spots: [
        for (final (p, d) in within(racks, lat, lng, extrasBicycleMetres,
            latOf: (p) => p.lat, lngOf: (p) => p.lng, limit: extrasMax))
          ExtraSpot(name: p.name, lat: p.lat, lng: p.lng, metres: d),
      ]);
    default:
      final body = parking ?? const <String, dynamic>{};
      return TripExtras(mode: mode, radius: extrasParkingMetres.round(), asOf: fetchedAt(body), spots: [
        for (final (p, d) in parkingNear(parseParking(body), lat, lng, mode == TravelMode.motorcycle ? 'Y' : 'C',
            radius: extrasParkingMetres, limit: extrasMax))
          ExtraSpot(
              name: p.name.isEmpty ? p.id : p.name, lat: p.lat, lng: p.lng, metres: d, lots: p.available, agency: p.agency),
      ]);
  }
}

/// Distance in metres from a point to the straight segment a–b (good enough in Singapore).
double distanceToSegment(double lat, double lng, double aLat, double aLng, double bLat, double bLng) {
  final (px, py) = offsetMetres(aLat, aLng, lat, lng);
  final (bx, by) = offsetMetres(aLat, aLng, bLat, bLng);
  final len2 = bx * bx + by * by;
  final t = len2 == 0 ? 0.0 : ((px * bx + py * by) / len2).clamp(0.0, 1.0);
  final dx = px - t * bx, dy = py - t * by;
  return math.sqrt(dx * dx + dy * dy);
}

/// Traffic incidents ([[type, lat, lng, message]]) within [corridor] m of the trip line.
List<(String, String)> incidentsOnTrip(Map<String, dynamic>? apiBody, Place from, Place to, {double corridor = 2500}) {
  final rows = apiBody?['data'];
  if (rows is! List) return const [];
  return [
    for (final r in rows)
      if (r is List &&
          r.length >= 4 &&
          distanceToSegment((r[1] as num).toDouble(), (r[2] as num).toDouble(), from.lat, from.lng, to.lat, to.lng) <=
              corridor)
        ('${r[0]}', '${r[3]}'),
  ];
}


// ---------------------------------------------------------------- trips with changes: steps

/// The step after [i], or the last one when [i] is already the last.
int stepAfter(List<TripStep> steps, int i) => steps.isEmpty ? 0 : math.min(i + 1, steps.length - 1);

/// Estimated minutes from the start of step [i] to the end of the trip.
int remainingMinutes(List<TripStep> steps, int i) =>
    steps.skip(math.max(0, i)).fold(0, (sum, s) => sum + s.minutes);

/// The first bus or MRT step at or after [i], or null when only a walk is left.
int? nextRideIndex(List<TripStep> steps, int i) {
  for (var j = math.max(0, i); j < steps.length; j++) {
    if (steps[j].isRide) return j;
  }
  return null;
}

/// What the trip navigator runs on a step: Bus arriving while walking to a bus, Wake me on a
/// bus, the train ride on MRT, nothing on a walk to a station or to the end.
enum NavTool { none, watchBus, wake, ride }

/// The tool for step [i] and the step it is about (the bus being walked to, or [i] itself).
({NavTool tool, int at}) navToolFor(List<TripStep> steps, int i) {
  if (i < 0 || i >= steps.length) return (tool: NavTool.none, at: i);
  final step = steps[i];
  switch (step.kind) {
    case StepKind.bus:
      return (tool: NavTool.wake, at: i);
    case StepKind.mrt:
      return (tool: NavTool.ride, at: i);
    case StepKind.walk:
      final j = nextRideIndex(steps, i);
      if (j != null && j == i + 1 && steps[j].kind == StepKind.bus) return (tool: NavTool.watchBus, at: j);
      return (tool: NavTool.none, at: i);
  }
}

/// The last of the MRT steps that follow on from [i] (one ride, changes of line included).
int mrtRunEnd(List<TripStep> steps, int i) {
  var j = i;
  while (j + 1 < steps.length && steps[j + 1].kind == StepKind.mrt) {
    j++;
  }
  return j;
}

/// Without location, the get-off alert on a bus step: one stop before the bus is due at the stop
/// to get off, by the step's estimate from when it began ([at]).
bool navGetOffDue(TripStep bus, DateTime at, DateTime now) =>
    bus.minutes > feederMinutesPerStop && now.difference(at).inMinutes >= bus.minutes - feederMinutesPerStop;

/// The train run from step [i] is over by its estimate (from when it began, [at]).
bool navRideOver(List<TripStep> steps, int i, DateTime at, DateTime now) {
  var minutes = 0;
  for (var j = i; j <= mrtRunEnd(steps, i); j++) {
    minutes += steps[j].minutes;
  }
  return now.difference(at).inMinutes >= minutes;
}

/// The button the trip page shows on a step: on the bus or the train when walking to it, got off
/// while riding, none on the last walk.
enum StepAction { none, onBus, onTrain, gotOff }

StepAction stepAction(List<TripStep> steps, int i) {
  if (i < 0 || i >= steps.length) return StepAction.none;
  switch (steps[i].kind) {
    case StepKind.bus || StepKind.mrt:
      return StepAction.gotOff;
    case StepKind.walk:
      if (i + 1 >= steps.length) return StepAction.none;
      return steps[i + 1].kind == StepKind.mrt ? StepAction.onTrain : StepAction.onBus;
  }
}

/// What a step is, in words ("Bus 966 to Opp St. Andrew's Village").
String stepLabel(S s, TripStep step) => switch (step.kind) {
      StepKind.walk => step.to.isEmpty
          ? s.stepWalkEnd
          : step.isChange
              ? s.stepChangeAt(step.toName)
              : s.stepWalkTo(step.toName),
      StepKind.bus => s.stepBus(step.service ?? '', step.toName),
      StepKind.mrt => s.stepTrain(step.service ?? '', step.toName),
    };

/// Start stops for a trip and whether they were suggested instead of the saved ones.
class TripStops {
  const TripStops(this.stops, {this.suggested = false, this.picked = false});
  final List<BusStop> stops;

  /// True when no saved stop has a direct bus and these are nearby stops that do.
  final bool suggested;

  /// True when the rider picked this stop on the card ([stopChoices]).
  final bool picked;
}

/// A nearby stop with a direct bus to the destination, as offered by Change stop.
class StopChoice {
  const StopChoice({required this.stop, required this.metres, required this.rides, required this.minutes});
  final BusStop stop;

  /// Straight-line metres from the start to the stop.
  final double metres;

  /// The direct buses ([tripRides]), best ride per service.
  final Map<String, DirectRide> rides;

  /// Rough minutes door to door without the wait ([choiceMinutes]), to put the stops in order.
  final int minutes;

  /// The ride with the fewest stops.
  DirectRide get best => rides.values.reduce((a, b) => b.stops < a.stops ? b : a);
}

/// Rough minutes door to door by [ride] from a stop [metres] from the start, without the wait:
/// the walk to the stop, the ride ([DirectRide.minutes]) and the walk from the alighting stop
/// ([alight], none when unknown) to [to]. A stop a little further away with a much shorter ride
/// comes first, so a GPS fix that is a block off does not hide the stop with the good bus.
int choiceMinutes(double metres, DirectRide ride, BusStop? alight, Place to) =>
    walkMinutesTo(metres) +
    busDoorToDoor(
        walkToStop: 0,
        busIn: 0,
        ride: ride.minutes,
        alightMetres: alight == null ? 0 : distanceMeters(alight.lat, alight.lng, to.lat, to.lng));

/// Stops within [radius] m of [from] (the nearest 12) with a direct bus to [to], best first:
/// fewest minutes door to door ([choiceMinutes]), then nearest.
List<StopChoice> stopChoices(List<BusStop> all, BusRoutes routes, Place from, Place to, {double radius = 500}) {
  final destStops = destinationStops(to, all);
  if (routes.routes.isEmpty || destStops.isEmpty) return const [];
  final byCode = {for (final x in all) x.code: x};
  final out = <StopChoice>[];
  for (final (st, m) in within(all, from.lat, from.lng, radius, latOf: (x) => x.lat, lngOf: (x) => x.lng, limit: 12)) {
    final rides = tripRides(routes, st, to, destStops);
    if (rides.isEmpty) continue;
    final minutes = rides.values.map((r) => choiceMinutes(m, r, byCode[r.alightAt], to)).reduce(math.min);
    out.add(StopChoice(stop: st, metres: m, rides: rides, minutes: minutes));
  }
  out.sort((a, b) {
    final c = a.minutes.compareTo(b.minutes);
    return c != 0 ? c : a.metres.compareTo(b.metres);
  });
  return out;
}

/// Start stops for a trip: the [saved] ones with a direct bus to [to] (the right side of
/// the road). When none has one, nearby stops within [radius] m of [from] that do, best
/// first ([stopChoices]: fewest minutes door to door, so a stop a little further away with a
/// much shorter ride wins over the nearest). Without route data (or nothing direct anywhere
/// near), the saved stops (or the two nearest when nothing is saved). A stop the rider
/// [picked] on the card (Change stop) is the only one while it still has a direct bus.
TripStops tripStops(List<BusStop> saved, List<BusStop> all, BusRoutes routes, Place from, Place to,
    {double radius = 500, String? picked}) {
  final nearest = [
    for (final (st, _) in within(all, from.lat, from.lng, radius, latOf: (x) => x.lat, lngOf: (x) => x.lng, limit: 12)) st,
  ];
  final fallback = saved.isNotEmpty ? saved : nearest.take(2).toList();
  final destStops = destinationStops(to, all);
  if (routes.routes.isEmpty || destStops.isEmpty) return TripStops(fallback);
  bool ok(BusStop st) => tripRides(routes, st, to, destStops).isNotEmpty;
  if (picked != null) {
    final mine = [...saved, ...nearest].where((st) => st.code == picked && ok(st)).firstOrNull;
    if (mine != null) return TripStops([mine], picked: true);
  }
  final good = [for (final st in saved) if (ok(st)) st];
  if (good.isNotEmpty) return TripStops(good);
  final near = [
    for (final c in stopChoices(all, routes, from, to, radius: radius))
      if (!saved.any((x) => x.code == c.stop.code)) c.stop,
  ];
  if (near.isNotEmpty) return TripStops(near.take(2).toList(), suggested: saved.isNotEmpty);
  return TripStops(fallback.take(saved.isNotEmpty ? 1 : 2).toList());
}

/// A GPS fix this close (its accuracy, in metres) is good enough for picking the start stop;
/// after a rougher first fix up to [fixRetries] more are asked for, within [fixWait] in all.
const goodFixMetres = 30.0;
const fixWait = Duration(seconds: 5);
const fixRetries = 2;

/// The fix is good enough to use at once. An accuracy of 0 or less means the phone did not
/// say: it is used as it is.
bool fixGoodEnough(double accuracy) => accuracy <= goodFixMetres;

/// Group arrivals per service in arrival order: (first, next minutes or null).
List<(BusEta, int?)> groupEtas(List<BusEta> list) {
  final out = <String, (BusEta, int?)>{};
  for (final e in list) {
    final have = out[e.service];
    if (have == null) {
      out[e.service] = (e, null);
    } else if (have.$2 == null) {
      out[e.service] = (have.$1, e.minutes);
    }
  }
  return out.values.toList();
}

/// A line of details without web addresses, for a list row: "accepted at https://go.gov.sg/x"
/// reads "accepted", and a part that is only a link goes ("632 m · https://… · 1 Walk" keeps
/// two parts). The whole link goes, whatever is in it; sentence punctuation right after it
/// stays ("at https://x, large appliances" reads ", large appliances" joined to what came
/// before), brackets left empty go, and so does a part left with no letter or digit.
String withoutWebAddress(String detail) => detail
    .split(' · ')
    .map(_withoutLinks)
    .where((part) => RegExp(r'[A-Za-z0-9]').hasMatch(part))
    .join(' · ');

String _withoutLinks(String part) => part
    .replaceAllMapped(RegExp(r'\s*(\bat\s+)?https?://\S*', caseSensitive: false), (m) {
      final tail = RegExp(r'[).,;]*$').stringMatch(m[0]!) ?? '';
      // A closing bracket is kept only when the link sat inside brackets.
      final before = part.substring(0, m.start);
      return before.lastIndexOf('(') > before.lastIndexOf(')') ? tail : tail.replaceAll(')', '');
    })
    .replaceAll(RegExp(r'\s*\(\s*\)'), '')
    .trim();

/// Short name for a long NEA label: "Tampines St 11 Blk 137 (Tampines Round Market)"
/// becomes "Tampines Round Market".
String shortPlaceName(String name) {
  final m = RegExp(r'\(([^)]+)\)\s*$').firstMatch(name);
  return m == null ? name : m.group(1)!;
}

/// Walking is the better answer under this straight-line distance.
const walkInsteadMetres = 1000.0;

// ---------------------------------------------------------------- short trips and rough times

/// A trip whose walking route is at most this long, or takes at most this many minutes, is
/// walked: Walk is the mode picked for it until the user picks another ([walkIsDefault]).
const walkDefaultMaxMetres = 1000.0;
const walkDefaultMaxMinutes = 12;

/// Roads and paths are longer than the straight line: the same 1.3 as [walkMinutesTo] and the
/// fare estimate.
const routeDetour = 1.3;

/// Rough speeds for the time on a mode card, in km/h: an easy ride, and a car, motorbike or
/// taxi in town with its stops at lights.
const cycleKmh = 15.0;
const driveKmh = 30.0;

/// The route's length estimated from the straight line between the two ends.
double routeMetres(double straightMetres) => straightMetres * routeDetour;

/// Walk is picked by itself for this trip: the walking route is short enough, by distance or
/// by time.
bool walkIsDefault(double straightMetres) =>
    routeMetres(straightMetres) <= walkDefaultMaxMetres || walkMinutesTo(straightMetres) <= walkDefaultMaxMinutes;

/// The mode a trip opens on: Walk for a short planned trip, else the place's first mode. The
/// daily commute keeps the mode saved in Setup.
TravelMode defaultTripMode(TravelMode saved, double straightMetres, {bool commute = false}) =>
    !commute && walkIsDefault(straightMetres) ? TravelMode.walk : saved;

/// Where the planner keeps a mode picked by hand: this trip's two ends, so the pick neither
/// follows a later trip to another place nor changes the daily commute (whose key is the place).
String plannedModeKey(Place from, Place to) =>
    'plan:${from.lat.toStringAsFixed(4)},${from.lng.toStringAsFixed(4)}>${to.lat.toStringAsFixed(4)},${to.lng.toStringAsFixed(4)}';

/// The mode chips of a trip: Walk first, then the place's own modes in their order, then the rest.
List<TravelMode> tripModes(List<TravelMode> saved) => [
      TravelMode.walk,
      ...saved.where((m) => m != TravelMode.walk),
      ...TravelMode.values.where((m) => m != TravelMode.walk && !saved.contains(m)),
    ];

/// Rough minutes for the trip by [mode], from the straight-line distance: walking as
/// [walkMinutesTo], [cycleKmh] by bicycle, [driveKmh] by car, motorbike or taxi. Null for
/// bus/MRT, whose time comes from the live arrivals.
int? modeMinutes(TravelMode mode, double straightMetres) {
  int at(double kmh) => math.max(1, (routeMetres(straightMetres) / 1000 / kmh * 60).round());
  return switch (mode) {
    TravelMode.walk => walkMinutesTo(straightMetres),
    TravelMode.bicycle => at(cycleKmh),
    TravelMode.car || TravelMode.motorcycle || TravelMode.taxi => at(driveKmh),
    TravelMode.transit => null,
  };
}

/// Door to door by bus, in minutes: the walk to the stop and the wait there (together the
/// later of [walkToStop] and [busIn], the minutes until the bus comes), the ride
/// ([DirectRide.minutes]) and the walk from the alighting stop to the destination
/// ([alightMetres], none within [atStopMetres]).
int busDoorToDoor({required int walkToStop, required int busIn, required int ride, required double alightMetres}) =>
    math.max(walkToStop, busIn) +
    ride +
    (alightMetres < atStopMetres ? 0 : walkMinutesTo(alightMetres));

/// Live times for one bus leg of a way with changes, from the arrivals at its boarding stop.
class LegLive {
  const LegLive({required this.reach, required this.any, this.catchIn, this.next});

  /// Rough minutes until the rider is at the stop (the legs before it).
  final int reach;

  /// The service has any arrival at the stop now.
  final bool any;

  /// Minutes until the first bus of the service that comes once the rider is there, and the one
  /// after it; null when none of the live times (LTA gives up to three) reaches that far.
  final int? catchIn;
  final int? next;

  /// Minutes the rider waits at the stop for [catchIn].
  int? get wait => catchIn == null ? null : catchIn! - reach;
}

/// [service]'s live times at a stop the rider reaches in [reach] minutes ([etas]: every arrival
/// there): the first bus that comes then or later is the one to catch.
LegLive legLive(List<BusEta> etas, String service, int reach) {
  final mins = [for (final e in etas) if (e.service == service) e.minutes]..sort();
  final i = mins.indexWhere((m) => m >= reach);
  return LegLive(
    reach: reach,
    any: mins.isNotEmpty,
    catchIn: i < 0 ? null : mins[i],
    next: i >= 0 && i + 1 < mins.length ? mins[i + 1] : null,
  );
}

/// The bus is no help on this trip: it takes at least as long as walking all the way
/// ([straightMetres] from start to destination), or, on a trip short enough to walk
/// ([walkInsteadMetres]), it rides a single stop. The card then leads with walking and folds
/// the buses away.
bool busNotFaster({required int stops, required int doorToDoor, required double straightMetres}) =>
    doorToDoor >= walkMinutesTo(straightMetres) || (stops <= 1 && straightMetres < walkInsteadMetres);

// ---------------------------------------------------------------- trips: MRT

/// Line key (as in [trainLines]) for a station code like "TE26" or "CG1".
String? lineOfCode(String code) {
  final m = RegExp(r'^([A-Z]+)').firstMatch(code);
  return switch (m?.group(1)) {
    'NS' => 'NSL',
    'EW' || 'CG' => 'EWL',
    'CC' || 'CE' => 'CCL',
    'DT' => 'DTL',
    'NE' => 'NEL',
    'TE' => 'TEL',
    'BP' => 'BPL',
    'SE' || 'SW' || 'STC' => 'SLRT',
    'PE' || 'PW' || 'PTC' => 'PLRT',
    _ => null,
  };
}

/// The stations to board and get off at and, when they share a line, the rough number of stops.
class MrtPlan {
  const MrtPlan({
    required this.board,
    required this.walkToBoard,
    required this.alight,
    required this.walkFromAlight,
    this.line,
    this.stops,
    this.vias = const [],
    this.lines = const [],
  });

  /// Where to change trains, in order (e.g. Jurong East); empty without a change, or when the way is not known.
  final List<MrtStation> vias;

  /// The line of each ride, in order (e.g. "EWL", "NSL"); empty when the way is not known.
  final List<String> lines;
  final MrtStation board;
  final double walkToBoard;
  final MrtStation alight;
  final double walkFromAlight;

  /// Shared line (e.g. "TEL") when no change of train is needed.
  final String? line;
  final int? stops;
  bool get direct => line != null;
}

/// The MRT way of a trip: of the stations within [maxWalk] of each end, the pair that is quickest door to
/// door (walks, ride and at most [mrtMaxRides] - 1 changes, as the day plan counts them), then the one with
/// fewer changes, then with less walking. Null when an end has no station that near, or both have the same
/// nearest one.
MrtPlan? mrtPlan(List<MrtStation> stations, Place from, Place to, {double maxWalk = 1200}) {
  final a = _stationsNear(stations, from, maxWalk), b = _stationsNear(stations, to, maxWalk);
  if (a.isEmpty || b.isEmpty || a.first.$1.name == b.first.$1.name) return null;
  return _quickestPlan(stations, a, b) ??
      MrtPlan(board: a.first.$1, walkToBoard: a.first.$2, alight: b.first.$1, walkFromAlight: b.first.$2);
}

/// The stations within [maxWalk] metres of [p] with their distance, nearest first.
List<(MrtStation, double)> _stationsNear(List<MrtStation> stations, Place p, double maxWalk) => [
      for (final st in stations)
        if (distanceMeters(p.lat, p.lng, st.lat, st.lng) case final d when d <= maxWalk) (st, d),
    ]..sort((x, y) => x.$2.compareTo(y.$2));

/// Codes at which a line of another prefix also stops: short extensions start at their trunk station (CE at
/// Promenade, CG at Tanah Merah), and the LRT loops start and end at their hub.
const _mrtJoins = {
  'CC4': ['CE'],
  'EW4': ['CG'],
  'STC': ['SE', 'SW'],
  'PTC': ['PE', 'PW'],
};

/// The loops: their last station is followed by the station with this code again.
const _mrtLoops = {'BP': 'BP6', 'SE': 'STC', 'SW': 'STC', 'PE': 'PTC', 'PW': 'PTC'};

/// The Circle Line is a ring since July 2026: after Bayfront (CC34) its trains go on at Promenade (CC4). Its
/// track repeats these stations after the last one, half the ring, so the short way over Promenade is one ride.
/// Dhoby Ghaut to Esplanade (CC1 to CC3) stay a branch: their trains turn towards Nicoll Highway.
const _ccRingFrom = 4, _ccRingEnd = 34, _ccRingRepeat = 16;

/// The line prefixes ("EW") that stop at [st], those of its own codes first.
Set<String> _mrtPrefixes(MrtStation st) => {
      for (final c in st.codes)
        if (RegExp(r'^([A-Z]+)\d').firstMatch(c)?.group(1) case final p?) p,
      for (final c in st.codes) ...?_mrtJoins[c],
    };

/// MRT and LRT lines as station lists in travel order, one per code prefix, sorted by the number in the
/// codes, with extensions joined to their trunk station and loops closed on their hub (which is then in the
/// list twice). Worked out once per list of stations; By MRT and the ways with changes both ride on these.
Map<String, List<MrtStation>> mrtTracks(List<MrtStation> stations) => _mrtTracks[stations] ??= () {
      final byCode = <String, MrtStation>{};
      final byPrefix = <String, List<(int, MrtStation)>>{};
      for (final st in stations) {
        for (final c in st.codes) {
          byCode[c] = st;
          if (RegExp(r'^([A-Z]+)(\d+)').firstMatch(c) case final m?) {
            (byPrefix[m.group(1)!] ??= []).add((int.parse(m.group(2)!), st));
          }
        }
      }
      final startOf = {
        for (final e in _mrtJoins.entries)
          for (final p in e.value) p: e.key,
      };
      final out = <String, List<MrtStation>>{};
      byPrefix.forEach((prefix, list) {
        list.sort((a, b) => a.$1.compareTo(b.$1));
        final track = [
          if (byCode[startOf[prefix]] case final st?) st,
          for (final (_, st) in list) st,
          if (byCode[_mrtLoops[prefix]] case final st?) st,
          // Not with a list of stations from before the ring was closed.
          if (prefix == 'CC' && list.last.$1 == _ccRingEnd)
            for (final (n, st) in list)
              if (n >= _ccRingFrom && n < _ccRingFrom + _ccRingRepeat) st,
        ];
        if (track.length >= 2) out[prefix] = track;
      });
      return out;
    }();
final _mrtTracks = Expando<Map<String, List<MrtStation>>>();

/// Most trains on one way by MRT (two changes), as in the ways with changes.
const mrtMaxRides = 3;

/// The best way found so far to be at station [at] after some trains.
typedef _MrtReach = ({
  int minutes,
  MrtStation board,
  double walk,
  MrtStation at,
  List<MrtStation> vias,
  List<String> lines,
});

/// The quickest way from one of [boards] to one of [alights] (each with its walk) with at most [mrtMaxRides]
/// trains; null when none is known. A board station with only some of its codes starts on those lines.
MrtPlan? _quickestPlan(
    List<MrtStation> stations, List<(MrtStation, double)> boards, List<(MrtStation, double)> alights) {
  final tracks = mrtTracks(stations);
  final ends = {for (final b in alights) b.$1.name: b};
  // Per number of trains: the best way to each station so far, by minutes, then metres walked.
  var reached = <String, _MrtReach>{
    for (final (st, walk) in boards)
      st.name: (minutes: walkMinutesTo(walk), board: st, walk: walk, at: st, vias: const [], lines: const []),
  };
  MrtPlan? best;
  var bestCost = (0, 0, 0.0);
  for (var k = 1; k <= mrtMaxRides; k++) {
    final next = <String, _MrtReach>{};
    tracks.forEach((prefix, track) {
      final line = lineOfCode('${prefix}1') ?? prefix;
      for (final way in [track, track.reversed.toList()]) {
        _MrtReach? on;
        var onAt = 0;
        for (var i = 0; i < way.length; i++) {
          final st = way[i];
          if (on != null) {
            final minutes = on.minutes + (i - onAt) * rideMinutesPerStop;
            final old = next[st.name];
            if (st.name != on.board.name &&
                (old == null || minutes < old.minutes || (minutes == old.minutes && on.walk < old.walk))) {
              next[st.name] = (
                minutes: minutes,
                board: on.board,
                walk: on.walk,
                at: st,
                vias: [...on.vias, if (k > 1) on.at],
                lines: [...on.lines, line],
              );
            }
          }
          final here = reached[st.name];
          if (here == null || !_mrtPrefixes(here.at).contains(prefix)) continue;
          final from = here.minutes + (k > 1 ? rideTransferMinutes : 0);
          final riding = on == null ? null : on.minutes + (i - onAt) * rideMinutesPerStop;
          if (riding == null || from < riding || (from == riding && here.walk < on!.walk)) {
            on = (minutes: from, board: here.board, walk: here.walk, at: here.at, vias: here.vias, lines: here.lines);
            onAt = i;
          }
        }
      }
    });
    for (final r in next.values) {
      final end = ends[r.at.name];
      if (end == null) continue;
      final cost = (r.minutes + walkMinutesTo(end.$2), k, r.walk + end.$2);
      final better = cost.$1 != bestCost.$1
          ? cost.$1 < bestCost.$1
          : cost.$2 != bestCost.$2
              ? cost.$2 < bestCost.$2
              : cost.$3 < bestCost.$3;
      if (best != null && !better) continue;
      bestCost = cost;
      best = MrtPlan(
        board: r.board,
        walkToBoard: r.walk,
        alight: end.$1,
        walkFromAlight: end.$2,
        line: k == 1 ? r.lines.single : null,
        stops: k == 1 ? mrtLeg(stations, r.board, end.$1)!.length - 1 : null,
        vias: r.vias,
        lines: r.lines,
      );
    }
    reached = next;
  }
  return best;
}

/// The plan from [board] to [alight]: the quickest way between just these two.
MrtPlan mrtPlanBetween(
        List<MrtStation> stations, MrtStation board, double walkToBoard, MrtStation alight, double walkFromAlight) =>
    _quickestPlan(stations, [(board, walkToBoard)], [(alight, walkFromAlight)]) ??
    MrtPlan(board: board, walkToBoard: walkToBoard, alight: alight, walkFromAlight: walkFromAlight);

// ---------------------------------------------------------------- MRT ride ("I'm on the train")

/// Minutes a train takes per stop and to change lines, for the ride estimate (GPS does not
/// work in tunnels, so the position on the train is worked out from the time).
const rideMinutesPerStop = 2;
const rideTransferMinutes = 5;

/// The stations on one line from [a] to [b], both included, in travel order, the shorter way round a loop.
/// Null when no line stops at both.
List<MrtStation>? mrtLeg(List<MrtStation> all, MrtStation a, MrtStation b) {
  if (a.name == b.name) return null;
  final both = _mrtPrefixes(a).intersection(_mrtPrefixes(b));
  List<MrtStation>? best;
  for (final prefix in both) {
    final track = mrtTracks(all)[prefix] ?? const <MrtStation>[];
    final ends = [for (final (i, st) in track.indexed) if (st.name == a.name) i];
    for (final i in ends) {
      for (final (j, st) in track.indexed) {
        if (st.name != b.name || (best != null && (i - j).abs() + 1 >= best.length)) continue;
        final part = i < j ? track.sublist(i, j + 1) : track.sublist(j, i + 1).reversed.toList();
        best = [a, ...part.sublist(1, part.length - 1), b];
      }
    }
  }
  return best;
}

/// One MRT ride: every station from boarding to alighting, the change stations if any, and
/// the lines it uses (for the status checks).
class MrtRide {
  const MrtRide({required this.stations, required this.lines, this.changes = const [], this.legLines = const []});
  final List<MrtStation> stations;
  final Set<String> lines;

  /// Which of [stations] are for changing trains, in order.
  final List<int> changes;

  /// The line of each train, in order, when known (else [rideLineAt] reads it from the stations).
  final List<String> legLines;

  MrtStation get board => stations.first;
  MrtStation get alight => stations.last;
  int get stops => stations.length - 1;
}

/// The ride for a plan, or null when the stations in between are not known.
MrtRide? mrtRide(List<MrtStation> all, MrtPlan plan) {
  final stops = [plan.board, ...plan.vias, plan.alight];
  final stations = <MrtStation>[], changes = <int>[];
  for (var i = 0; i + 1 < stops.length; i++) {
    final leg = mrtLeg(all, stops[i], stops[i + 1]);
    if (leg == null) return null;
    if (i > 0) changes.add(stations.length - 1);
    stations.addAll(i == 0 ? leg : leg.skip(1));
  }
  return MrtRide(stations: stations, lines: mrtPlanLines(plan), changes: changes, legLines: plan.lines);
}

// ---------------------------------------------------------------- "Need a toilet?"

/// One answer to "Need a toilet?": get off at [at] in [rideMinutes] and walk to [toilet]
/// ([metres] away), or, near me, just the toilet ([at] is ''). [assumed]: an MRT station with no
/// toilet in the data nearby ("Stations usually have a toilet"), so [toilet] is null.
class ToiletStop {
  const ToiletStop({required this.at, required this.rideMinutes, this.toilet, this.metres = 0, this.assumed = false});
  final String at;
  final int rideMinutes;
  final Toilet? toilet;
  final double metres;
  final bool assumed;

  int get walkMinutes => toilet == null ? 0 : walkMinutesTo(metres);
  int get minutes => rideMinutes + walkMinutes;

  /// An assumed station toilet counts as a station.
  ToiletKind get kind => toilet?.kind ?? ToiletKind.station;
}

const _toiletKindOrder = [ToiletKind.mall, ToiletKind.hawker, ToiletKind.station, ToiletKind.park, ToiletKind.other];

/// Sort order for toilets: soonest there first; when as quick, malls, hawker centres and stations
/// (more cubicles), then the nearer one.
int toiletRank(ToiletStop a, ToiletStop b) {
  final m = a.minutes.compareTo(b.minutes);
  if (m != 0) return m;
  final k = _toiletKindOrder.indexOf(a.kind).compareTo(_toiletKindOrder.indexOf(b.kind));
  if (k != 0) return k;
  return a.metres.compareTo(b.metres);
}

/// The best toilet within [radius] metres of a point, or null.
(Toilet, double)? _toiletAt(List<Toilet> toilets, double lat, double lng, double radius) {
  ToiletStop? best;
  for (final t in toilets) {
    // Cheap box check first: ~2,000 toilets for each stop ahead.
    if ((t.lat - lat).abs() > radius / 100000 || (t.lng - lng).abs() > radius / 100000) continue;
    final d = distanceMeters(lat, lng, t.lat, t.lng);
    if (d > radius) continue;
    final c = ToiletStop(at: '', rideMinutes: 0, toilet: t, metres: d);
    if (best == null || toiletRank(c, best) < 0) best = c;
  }
  return best == null ? null : (best.toilet!, best.metres);
}

/// Toilets nearest to a point, best first ([toiletRank]): three wherever they are, and up to [limit] within
/// [radius] metres.
List<(Toilet, double)> toiletsNear(List<Toilet> all, double lat, double lng, {int limit = 3, double radius = 1500}) {
  final list = [
    for (final t in all) ToiletStop(at: '', rideMinutes: 0, toilet: t, metres: distanceMeters(lat, lng, t.lat, t.lng)),
  ]..sort(toiletRank);
  return [
    for (final (i, t) in list.take(limit).indexed)
      if (i < 3 || t.metres <= radius) (t.toilet!, t.metres),
  ];
}

/// On the bus ("Wake me at my stop"): the stops after [from] up to [alight] on [service]'s route
/// (`bus_routes`), each with its best toilet within [radius] m; stops without one are skipped. A
/// GPS fix ([lat], [lng]) within 500 m of the route moves the start to the nearest stop on it, or to
/// the stop before when the bus has not reached that one yet.
/// About [routeMinutes] on the bus, plus the walk ([walkMinutesTo]).
List<ToiletStop> toiletsAheadBus(
  BusRoutes routes,
  String service,
  BusStop from,
  BusStop alight,
  Map<String, BusStop> stops,
  List<Toilet> toilets, {
  double radius = 250,
  int limit = 3,
  double? lat,
  double? lng,
}) {
  List<(String, double)>? best;
  var bi = 0, bj = 0;
  routes.routes.forEach((key, list) {
    if (key.split('|').first != service) return;
    final i = list.indexWhere((s) => s.$1 == from.code);
    if (i < 0) return;
    final j = list.indexWhere((s) => s.$1 == alight.code, i + 1);
    if (j < 0 || (best != null && j - i >= bj - bi)) return;
    best = list;
    bi = i;
    bj = j;
  });
  final route = best;
  if (route == null) return const [];
  var cur = bi;
  if (lat != null && lng != null) {
    var bestD = 500.0;
    for (var k = bi; k <= bj; k++) {
      final st = stops[route[k].$1];
      if (st == null) continue;
      final d = distanceMeters(lat, lng, st.lat, st.lng);
      if (d < bestD) {
        bestD = d;
        cur = k;
      }
    }
    // Nearest is not passed: when the fix is still closer to the stop before than [cur] is, the
    // bus has not reached [cur] yet, so it stays ahead.
    if (cur > bi) {
      final st = stops[route[cur].$1], prev = stops[route[cur - 1].$1];
      if (st != null &&
          prev != null &&
          distanceMeters(lat, lng, prev.lat, prev.lng) < distanceMeters(st.lat, st.lng, prev.lat, prev.lng)) {
        cur--;
      }
    }
  }
  final out = <ToiletStop>[];
  for (var k = cur + 1; k <= bj; k++) {
    final st = stops[route[k].$1];
    if (st == null) continue;
    final hit = _toiletAt(toilets, st.lat, st.lng, radius);
    if (hit == null) continue;
    out.add(ToiletStop(at: st.name, rideMinutes: routeMinutes(route, cur, k), toilet: hit.$1, metres: hit.$2));
  }
  out.sort(toiletRank);
  return out.take(limit).toList();
}

/// On the train ("I'm on the train"): the stations after [here] (the ride's estimated position),
/// each with its best toilet within [radius] m of the station point; a station without one is
/// still listed as [ToiletStop.assumed]. Minutes from [rideMinutesTo].
List<ToiletStop> toiletsAheadMrt(MrtRide ride, int here, List<Toilet> toilets, {double radius = 250, int limit = 3}) {
  final out = <ToiletStop>[];
  for (var i = here + 1; i <= ride.stops; i++) {
    final st = ride.stations[i];
    final minutes = rideMinutesTo(ride, i) - rideMinutesTo(ride, here);
    final hit = _toiletAt(toilets, st.lat, st.lng, radius);
    out.add(hit == null
        ? ToiletStop(at: st.name, rideMinutes: minutes, assumed: true)
        : ToiletStop(at: st.name, rideMinutes: minutes, toilet: hit.$1, metres: hit.$2));
  }
  out.sort(toiletRank);
  return out.take(limit).toList();
}

// ---------------------------------------------------------------- MRT: pick a line today

/// Lines the rider can pick for a trip ("Green line today"), in [trainLines] keys.
const choiceLines = ['NSL', 'EWL', 'CCL', 'DTL', 'NEL', 'TEL'];

/// A station on a picked line can be this far from the start (walk, or a bus to it).
const lineChoiceMaxMetres = 3000.0;

/// Further than this from the start, a picked line's station needs a bus to get there.
const feederWalkMetres = 1000.0;

/// Bus stops within this of the start, or of the station, count for the bus to the station.
const feederStopMetres = 400.0;

/// Rough bus minutes: wait at the stop, then per stop.
const feederWaitMinutes = 5;
const feederMinutesPerStop = 2;

/// Minutes a kilometre between two bus stops far apart (an expressway, about 40 km/h).
const busMinutesPerKm = 1.5;

/// Minutes from one bus stop to the next, [km] further: [feederMinutesPerStop], or more on a long hop.
int busHopMinutes(double km) => math.max(feederMinutesPerStop, (km * busMinutesPerKm).round());

/// Rough minutes on the bus from stop [i] to stop [j] of a route ([BusRoutes.routes]).
int routeMinutes(List<(String, double)> route, int i, int j) {
  var minutes = 0;
  for (var k = i + 1; k <= j; k++) {
    minutes += busHopMinutes(route[k].$2 - route[k - 1].$2);
  }
  return minutes;
}

/// A bus from near the start to a station on the picked line.
class FeederBus {
  const FeederBus({required this.stop, required this.walk, required this.ride});
  final BusStop stop;

  /// Metres from the start to [stop].
  final double walk;
  final DirectRide ride;
}

/// One way to make the MRT part of a trip: the usual nearest-station route ([line] null),
/// or starting on a line the rider picked.
class MrtChoice {
  const MrtChoice({required this.plan, this.ride, this.minutes, this.line, this.feeder});
  final String? line;
  final MrtPlan plan;
  final MrtRide? ride;

  /// Bus to the boarding station when it is too far to walk.
  final FeederBus? feeder;

  /// Door to door estimate, null when the stations in between are not known.
  final int? minutes;
  int get changes => plan.direct ? 0 : math.max(1, plan.vias.length);
}

/// [st] with only its codes on [line] (Tampines EW2/DT32 → DT32 for the Downtown Line), so
/// the plan starts on that line.
MrtStation stationOnLine(MrtStation st, String line) => MrtStation(
      name: st.name,
      codes: [for (final c in st.codes) if (lineOfCode(c) == line) c],
      lat: st.lat,
      lng: st.lng,
    );

/// The best direct bus from a stop near [from] to a stop near [st], or null; never a [peakOnlyService], whose
/// hours are not known.
FeederBus? feederBus(BusRoutes routes, List<BusStop> stops, Place from, MrtStation st) {
  final dest = {
    for (final x in stops)
      if (distanceMeters(st.lat, st.lng, x.lat, x.lng) <= feederStopMetres) x.code,
  };
  if (dest.isEmpty) return null;
  FeederBus? best;
  var bestCost = double.infinity;
  for (final x in stops) {
    final walk = distanceMeters(from.lat, from.lng, x.lat, x.lng);
    if (walk > feederStopMetres || dest.contains(x.code)) continue;
    for (final r in directRides(routes, x.code, dest).values) {
      if (peakOnlyService(r.service)) continue;
      final cost = walkMinutesTo(walk) + r.minutes.toDouble();
      if (cost < bestCost) {
        bestCost = cost;
        best = FeederBus(stop: x, walk: walk, ride: r);
      }
    }
  }
  return best;
}

/// Minutes to wait for a train at the first station.
const mrtWaitMinutes = 3;

/// Door to door minutes by MRT: the walk (or the bus) to the boarding station, the wait there, the ride with
/// its change, and the walk from the last station; null when the stations in between are not known.
int? mrtDoorMinutes(MrtPlan plan, MrtRide? ride, FeederBus? feeder) {
  if (ride == null) return null;
  final start = feeder == null
      ? walkMinutesTo(plan.walkToBoard)
      : walkMinutesTo(feeder.walk) + feederWaitMinutes + feeder.ride.minutes;
  return start + mrtWaitMinutes + rideMinutesTo(ride, ride.stops) + walkMinutesTo(plan.walkFromAlight);
}

/// The usual route as a choice (the quickest one, [mrtPlan]), or null without one.
MrtChoice? usualMrtChoice(List<MrtStation> stations, Place from, Place to) {
  final plan = mrtPlan(stations, from, to);
  if (plan == null) return null;
  final ride = mrtRide(stations, plan);
  return MrtChoice(plan: plan, ride: ride, minutes: mrtDoorMinutes(plan, ride, null));
}

/// The trip starting on [line]: its nearest station to [from] (walked, or by a direct bus
/// when it is over [feederWalkMetres] away), to the station at the end that is quickest. Null when no
/// station on the line is near enough, it is the same ride as the usual one, it passes a station twice, or
/// the stations in between are not known.
MrtChoice? lineMrtChoice(List<MrtStation> stations, Place from, Place to, String line,
    {BusRoutes routes = BusRoutes.empty, List<BusStop> stops = const []}) {
  final usual = mrtPlan(stations, from, to);
  if (usual == null) return null;
  final on = [for (final st in stations) if (st.codes.any((c) => lineOfCode(c) == line)) st];
  final a = nearest(on, from.lat, from.lng, latOf: (x) => x.lat, lngOf: (x) => x.lng);
  if (a == null || a.$2 > lineChoiceMaxMetres || a.$1.name == usual.alight.name) return null;
  final board = stationOnLine(a.$1, line);
  // Each line gets off where it is quickest to the end, which need not be the usual station.
  final plan = _quickestPlan(stations, [(board, a.$2)], _stationsNear(stations, to, 1200));
  if (plan == null) return null;
  final ride = mrtRide(stations, plan);
  if (ride == null) return null;
  final usualRide = mrtRide(stations, usual);
  String names(MrtRide r) => [for (final st in r.stations) st.name].join('|');
  if (usualRide != null && names(usualRide) == names(ride)) return null;
  // Out and back through a station already passed (Raffles Place, City Hall, Raffles Place) is no way to go.
  if ({for (final st in ride.stations) st.name}.length < ride.stations.length) return null;
  FeederBus? feeder;
  if (a.$2 > feederWalkMetres) {
    feeder = feederBus(routes, stops, from, a.$1);
    if (feeder == null) return null;
  }
  return MrtChoice(plan: plan, ride: ride, line: line, feeder: feeder, minutes: mrtDoorMinutes(plan, ride, feeder));
}

/// The MRT way of a trip as its card shows it: on the [line] the rider picked for it, else the usual one.
MrtChoice? pickedMrtChoice(List<MrtStation> stations, Place from, Place to, String? line,
        {BusRoutes routes = BusRoutes.empty, List<BusStop> stops = const []}) =>
    (line == null ? null : lineMrtChoice(stations, from, to, line, routes: routes, stops: stops)) ??
    usualMrtChoice(stations, from, to);

/// Every way to make the trip by MRT: the usual route first, then one per line (quickest
/// first). Empty without a usual route.
List<MrtChoice> mrtChoices(List<MrtStation> stations, Place from, Place to,
    {BusRoutes routes = BusRoutes.empty, List<BusStop> stops = const []}) {
  final usual = usualMrtChoice(stations, from, to);
  if (usual == null) return const [];
  final others = [
    for (final l in choiceLines)
      if (lineMrtChoice(stations, from, to, l, routes: routes, stops: stops) case final c?) c,
  ]..sort((x, y) => (x.minutes ?? 999).compareTo(y.minutes ?? 999));
  return [usual, ...others];
}

/// Crowd level per station code ('l', 'm' or 'h') from an LTA PCDRealTime answer.
Map<String, String> stationCrowd(Map<String, dynamic> apiBody) {
  final value = (apiBody['data'] is Map) ? (apiBody['data'] as Map)['value'] : null;
  if (value is! List) return const {};
  return {
    for (final s in value)
      if (s is Map && const {'l', 'm', 'h'}.contains('${s['CrowdLevel']}')) '${s['Station']}': '${s['CrowdLevel']}',
  };
}

/// The line and the station code a train is boarded on for [plan] (`ride` when its stations are known); null
/// when the line is not known.
(String line, String code)? mrtBoarding(MrtPlan plan, MrtRide? ride) {
  final line = ride != null ? rideLineAt(ride, 0) : (plan.line ?? lineOfCode(plan.board.codes.firstOrNull ?? ''));
  final code = plan.board.codes.where((c) => lineOfCode(c) == line).firstOrNull;
  return line == null || code == null ? null : (line, code);
}

/// How far ahead the crowd at the boarding station is shown.
const crowdAheadWindow = Duration(hours: 2);

/// How busy a station will be: half-hours from the one we are in, with 'l', 'm' or 'h'.
typedef CrowdSlot = ({DateTime start, String level});

/// The half-hours of station [code] from [now] for [crowdAheadWindow], from LTA's crowd forecast
/// (`/v1/crowd/{line}?kind=forecast`). Its times are Singapore time and are read as the phone's clock, like
/// the usual times. Empty when a half-hour in between is not known, so that no gap is passed over.
List<CrowdSlot> crowdAhead(Map<String, dynamic>? body, String code, DateTime now) {
  final data = body?['data'];
  final days = data is Map ? data['value'] : null;
  if (days is! List) return const [];
  final end = now.add(crowdAheadWindow);
  final out = <CrowdSlot>[];
  for (final day in days.whereType<Map>()) {
    final stations = day['Stations'];
    if (stations is! List) continue;
    for (final st in stations.whereType<Map>()) {
      if ('${st['Station']}' != code || st['Interval'] is! List) continue;
      for (final slot in (st['Interval'] as List).whereType<Map>()) {
        final raw = '${slot['Start']}';
        final start = raw.length < 19 ? null : DateTime.tryParse(raw.substring(0, 19));
        if (start == null || start.isAfter(end) || !start.add(const Duration(minutes: 30)).isAfter(now)) continue;
        out.add((start: start, level: '${slot['CrowdLevel']}'));
      }
    }
  }
  out.sort((a, b) => a.start.compareTo(b.start));
  return out.every((x) => _crowdRank(x.level) > 0) ? out : const [];
}

int _crowdRank(String level) => const {'l': 1, 'm': 2, 'h': 3}[level] ?? 0;

/// What changes in [slots]: the first half-hour from which it stays quieter than now, else the first busier
/// one. Null when nothing changes, so the MRT card stays short.
({bool quieter, DateTime from})? crowdChange(List<CrowdSlot> slots) {
  if (slots.length < 2) return null;
  final now = _crowdRank(slots.first.level);
  for (var i = 1; i < slots.length; i++) {
    if (slots.skip(i).every((x) => _crowdRank(x.level) < now)) return (quieter: true, from: slots[i].start);
  }
  final busier = slots.where((x) => _crowdRank(x.level) > now).firstOrNull;
  return busier == null ? null : (quieter: false, from: busier.start);
}

/// One lift under maintenance at an MRT station (LTA, as reported now; no end date is given).
class LiftNotice {
  const LiftNotice({required this.code, this.station = '', this.id = '', this.where = ''});

  /// Station code, e.g. "NE12"; an interchange has one per line.
  final String code;
  final String station;
  final String id;

  /// Where the lift runs, e.g. "Exit B Street level - Concourse" ('' when not said).
  final String where;
}

/// Reads /v1/lifts. Null when the body is not a list of lifts: not known, never "none".
List<LiftNotice>? parseLifts(Map<String, dynamic> apiBody) {
  final rows = apiBody['data'];
  if (rows is! List) return null;
  return [
    for (final r in rows)
      if (r is Map && '${r['c'] ?? ''}'.isNotEmpty)
        LiftNotice(code: '${r['c']}', station: '${r['n'] ?? ''}', id: '${r['id'] ?? ''}', where: '${r['d'] ?? ''}'),
  ];
}

/// The lifts out at the station with these [codes], each once (an interchange can list the same
/// lift under each of its lines).
List<LiftNotice> liftsAt(List<LiftNotice> lifts, Iterable<String> codes) {
  final seen = <(String, String)>{};
  return [
    for (final l in lifts)
      if ((codes.contains(l.code) || codes.contains(renamedStations[l.code])) && seen.add((l.id, l.where))) l,
  ];
}

/// The names of the [stations] with a lift out.
Set<String> liftStations(List<LiftNotice> lifts, List<MrtStation> stations) => {
      for (final st in stations)
        if (liftsAt(lifts, st.codes).isNotEmpty) st.name,
    };

/// Lifts out by station, by name. A code the app does not know keeps LTA's own station name.
List<({String name, List<String> codes, List<LiftNotice> lifts})> liftsByStation(
    List<LiftNotice> lifts, List<MrtStation> stations) {
  final byCode = {
    for (final st in stations)
      for (final c in st.codes) c: st,
  };
  final groups = <String, ({String name, List<String> codes})>{};
  for (final l in lifts) {
    final st = byCode[l.code];
    final name = st?.name ?? (l.station.isEmpty ? l.code : l.station);
    groups.putIfAbsent(st == null ? l.code : st.codes.join(), () => (name: name, codes: st?.codes ?? [l.code]));
  }
  return [
    for (final g in groups.values) (name: g.name, codes: g.codes, lifts: liftsAt(lifts, g.codes)),
  ]..sort((a, b) => a.name.compareTo(b.name));
}

/// Minutes from boarding to station [i] of the ride.
int rideMinutesTo(MrtRide r, int i) =>
    i * rideMinutesPerStop + r.changes.where((c) => c < i).length * rideTransferMinutes;

/// The station the rider is about at: from the time since boarding, or since the last GPS fix
/// near a station on the ride ([fixIndex] at [fixAt]) when there is one.
int rideIndexAt(MrtRide r, DateTime start, DateTime now, {int? fixIndex, DateTime? fixAt}) {
  final base = fixIndex != null && fixAt != null ? fixIndex : 0;
  final since = now.difference(fixIndex != null && fixAt != null ? fixAt : start).inSeconds / 60;
  final offset = rideMinutesTo(r, base);
  var i = base;
  while (i < r.stops && rideMinutesTo(r, i + 1) - offset <= since) {
    i++;
  }
  return i;
}

/// When the ride should reach its last station.
DateTime rideEta(MrtRide r, DateTime start, DateTime now, {int? fixIndex, DateTime? fixAt}) {
  if (fixIndex != null && fixAt != null) {
    return fixAt.add(Duration(minutes: rideMinutesTo(r, r.stops) - rideMinutesTo(r, fixIndex)));
  }
  return start.add(Duration(minutes: rideMinutesTo(r, r.stops)));
}

/// The station on the ride within [radius] metres of a GPS fix, if any (above-ground stretches).
int? rideFixIndex(MrtRide r, double lat, double lng, {double radius = 300}) {
  int? best;
  double? bestD;
  for (final (i, st) in r.stations.indexed) {
    final d = distanceMeters(lat, lng, st.lat, st.lng);
    if (d <= radius && (bestD == null || d < bestD)) (best, bestD) = (i, d);
  }
  return best;
}

/// One part of a ride on one line: from station [from] to station [to] of the ride.
typedef MrtRideLeg = ({String? line, int from, int to, int stops, int minutes});

/// The ride as one leg per train (two with a change, three with two), for the line drawn on the MRT card.
List<MrtRideLeg> mrtRideLegs(MrtRide r) {
  if (r.stops < 1) return const [];
  final at = [0, ...r.changes, r.stops];
  return [
    for (var i = 0; i + 1 < at.length; i++)
      (
        line: rideLineAt(r, at[i]),
        from: at[i],
        to: at[i + 1],
        stops: at[i + 1] - at[i],
        minutes: (at[i + 1] - at[i]) * rideMinutesPerStop,
      ),
  ];
}

/// The line (e.g. "EWL") between station [i] and the next (the previous for the last): the one that stops at
/// every station until the next change (two lines can share two stations in a row).
String? rideLineAt(MrtRide r, int i) {
  if (r.stations.length < 2) return null;
  final at = i == r.stops ? i - 1 : i;
  final leg = r.changes.where((c) => c <= at).length;
  if (leg < r.legLines.length) return r.legLines[leg];
  final from = r.changes.lastWhere((c) => c <= at, orElse: () => 0);
  final to = r.changes.firstWhere((c) => c > at, orElse: () => r.stops);
  final all = r.stations.sublist(from, to + 1).map(_mrtPrefixes).reduce((a, b) => a.intersection(b));
  final prefix = all.firstOrNull ?? _mrtPrefixes(r.stations[at]).intersection(_mrtPrefixes(r.stations[at + 1])).firstOrNull;
  return prefix == null ? null : lineOfCode('${prefix}1');
}

/// "Next stop is yours": the rider is about one stop before the end.
bool rideAlertDue(MrtRide r, int index) => r.stops >= 1 && index >= r.stops - 1;

// ---------------------------------------------------------------- home

/// The HDB block of a saved home: same postal code, else the nearest block within 40 m.
HdbBlock? homeBlock(List<HdbBlock> blocks, Place home) {
  final postal = home.postal?.trim() ?? '';
  if (postal.isNotEmpty) {
    for (final b in blocks) {
      if (b.postal == postal) return b;
    }
  }
  final n = nearest(blocks, home.lat, home.lng, latOf: (b) => b.lat, lngOf: (b) => b.lng);
  return n != null && n.$2 <= 40 ? n.$1 : null;
}

/// True when a project's estimated end ("3Q 2026", "2026-03") is already past.
bool projectEnded(String to, DateTime now) {
  final q = RegExp(r'^([1-4])Q (\d{4})$').firstMatch(to);
  if (q != null) {
    final y = int.parse(q.group(2)!), m = int.parse(q.group(1)!) * 3;
    return y < now.year || (y == now.year && m < now.month);
  }
  final ym = RegExp(r'^(\d{4})-(\d{2})$').firstMatch(to);
  if (ym != null) {
    final y = int.parse(ym.group(1)!), m = int.parse(ym.group(2)!);
    return y < now.year || (y == now.year && m < now.month);
  }
  return false;
}

/// Distance from a point to a work site: 0 inside a small site, else to its nearest part.
double distanceToProject(Project p, double lat, double lng) {
  final centre = distanceMeters(lat, lng, p.lat, p.lng);
  if (p.radius <= 300 && centre <= p.radius) return 0;
  if (p.points.isEmpty) return math.max(0.0, centre - p.radius);
  var best = double.infinity;
  for (final (la, lo) in p.points) {
    best = math.min(best, distanceMeters(lat, lng, la, lo));
  }
  return best;
}

/// Works within [radius] m of a point that are not finished yet, nearest first.
List<(Project, double)> projectsNear(List<Project> all, double lat, double lng,
    {double radius = 1000, DateTime? now}) {
  final today = now ?? DateTime.now();
  final out = <(Project, double)>[];
  for (final p in all) {
    if (projectEnded(p.to, today)) continue;
    final d = distanceToProject(p, lat, lng);
    if (d <= radius) out.add((p, d));
  }
  out.sort((a, b) => a.$2.compareTo(b.$2));
  return out;
}

/// Upgrading that covers the home itself (inside or right next to the site).
List<Project> upgradingAtHome(List<(Project, double)> near) =>
    [for (final (p, d) in near) if (p.isUpgrading && d <= 60) p];

/// Hawker centres within [radius] m that close for cleaning or works in the next [days].
List<(Hawker, Closure, double)> upcomingClosures(List<Hawker> all, double lat, double lng, DateTime now,
    {double radius = 1500, int days = 30}) {
  final today = DateTime(now.year, now.month, now.day);
  final until = today.add(Duration(days: days));
  final out = <(Hawker, Closure, double)>[];
  for (final (h, d) in within(all, lat, lng, radius, latOf: (h) => h.lat, lngOf: (h) => h.lng, limit: 30)) {
    for (final c in h.closures) {
      if (!c.to.isBefore(today) && !c.from.isAfter(until)) {
        out.add((h, c, d));
        break;
      }
    }
  }
  out.sort((a, b) => a.$2.from.compareTo(b.$2.from));
  return out;
}

/// What a food place mostly serves, read from its name, for the icon in a list (halal places).
enum FoodKind { coffee, bakery, dessert, drink, pizza, fastFood, rice, noodles, seafood, soup, grill, restaurant }

/// Name rules in order: the first that matches wins (brands first, so "Kentucky Fried Chicken"
/// is fast food and "chicken rice" is rice). Whole words only, any case.
final _foodRules = <(FoodKind, RegExp)>[
  (FoodKind.coffee, _words(r"coffee|cafe|café|kopi|kaffe|kopitiam|espresso|tim hortons|dunkin'?|ya kun|toast box|starbucks|flash coffee")),
  (FoodKind.pizza, _words(r"pizza|domino'?s|pezzo|pizzeria|eatpizza")),
  (FoodKind.rice, _words(r"chicken rice|rice|nasi|biryani|briyani|gyudon|donburi|yoshinoya|sukiya|bento|claypot|crave|nasi lemak")),
  (FoodKind.fastFood, _words(r"mcdonald'?s|burger|burgers|kfc|kentucky|popeyes|texas chicken|4fingers|jollibee|wingstop|a&w|subway|stuff'?d|long john silver'?s|tenderbest|chicken|wings|shawarma|kebabs?|wraps?|arnold'?s")),
  (FoodKind.bakery, _words(r"bakery|bake|bakes|bakeinc|bread|breads|baguette|delifrance|swee heng|old chang kee|polar puffs|dough|doughnuts?|donuts?|krispy kreme|croissants?|curry puffs?|famous amos|cookies?|tarts?|bakehouse|patisserie|boulangerie|primadeli|toast")),
  (FoodKind.dessert, _words(r"ice cream|gelato|swensen'?s|dessert|desserts|waffles?|pancakes?|cakes?|strudel|llao llao|yogurt|froyo|churros|gelare")),
  (FoodKind.drink, _words(r"mr bean|teh|teh tarik|tea|bubble tea|boba|juice|juices|smoothies?|soya|koi|liho|chicha|gong cha|playmade")),
  (FoodKind.noodles, _words(r"noodles?|ramen|mee|mian|laksa|lanzhou|pho|udon|soba|pasta|pastamania|pastago|spaghetti|wok|wok hey")),
  (FoodKind.grill, _words(r"steak|steaks|grill|grilled|bbq|barbecue|sear|satay|yakiniku|niku|pepper lunch")),
  (FoodKind.seafood, _words(r"sushi|seafood|fish|fish & chips|sashimi|poke")),
  (FoodKind.soup, _words(r"soup|yong tau foo|hot pot|hotpot|mala|steamboat|sup")),
];

RegExp _words(String alternatives) =>
    RegExp(r"(?<![\p{L}\p{N}])(?:" + alternatives + r")(?![\p{L}\p{N}])", caseSensitive: false, unicode: true);

/// The kind of food place [name] is ([FoodKind.restaurant] when nothing in it says more).
FoodKind foodKindOf(String name) {
  for (final (kind, rule) in _foodRules) {
    if (rule.hasMatch(name)) return kind;
  }
  return FoodKind.restaurant;
}

/// Halal places near a point, optionally matching every word of [query] in the name or
/// address ("nasi padang", "cafe tampines"). Wider radius when searching.
/// Halal places matching [query] near a point, nearest first. Favourites ([favs], by
/// [halalPlaceId]) come first wherever they are, so a far favourite still shows.
List<(EPoint, double)> halalNear(List<EPoint> all, double lat, double lng,
    {String query = '', int limit = 60, Set<String> favs = const {}}) {
  final words = query.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  final match = words.isEmpty
      ? all
      : [
          for (final p in all)
            if (words.every('${p.name} ${p.address}'.toLowerCase().contains)) p,
        ];
  final near = within(match, lat, lng, words.isEmpty ? 3000 : 15000, latOf: (p) => p.lat, lngOf: (p) => p.lng, limit: limit);
  if (favs.isEmpty) return near;
  bool isFav(EPoint p) => favs.contains(halalPlaceId(p));
  final starred = [
    for (final p in match)
      if (isFav(p)) (p, distanceMeters(lat, lng, p.lat, p.lng)),
  ]..sort((a, b) => a.$2.compareTo(b.$2));
  return [...starred, ...near.where((e) => !isFav(e.$1))].take(limit).toList();
}

/// "MARINE DR" -> "Marine Dr", "BT BATOK ST 11" -> "Bt Batok St 11".
String titleCase(String s) => s.split(' ').map(capitalizeWord).join(' ');

/// The private project at a saved home: the nearest one within [maxMetres] (URA gives one
/// point per project, so large estates need some slack).
PrivateProject? privateProjectFor(List<PrivateProject> all, Place home, {double maxMetres = 150}) {
  final n = nearest(all, home.lat, home.lng, latOf: (p) => p.lat, lngOf: (p) => p.lng);
  return n != null && n.$2 <= maxMetres ? n.$1 : null;
}

// ---------------------------------------------------------------- lunch

/// Where to eat near a place today: a hawker centre that is open, a starred one first.
class LunchPick {
  const LunchPick(this.hawker, this.metres, {this.starred = false});
  final Hawker hawker;
  final double metres;
  final bool starred;
}

/// How far a lunch suggestion may be from the place.
const lunchMaxMetres = 1000.0;

/// The hawker centre to suggest for lunch near ([lat], [lng]) on [day]: within [lunchMaxMetres]
/// and not closed that day; a starred one wins over a nearer one. Null when there is none.
LunchPick? lunchPick(List<Hawker> all, Set<String> starred, double lat, double lng, DateTime day) {
  final open = [
    for (final e in within(all, lat, lng, lunchMaxMetres, latOf: (h) => h.lat, lngOf: (h) => h.lng))
      if (e.$1.closureOn(day) == null) e,
  ];
  if (open.isEmpty) return null;
  for (final e in open) {
    if (starred.contains(e.$1.id)) return LunchPick(e.$1, e.$2, starred: true);
  }
  return LunchPick(open.first.$1, open.first.$2);
}

/// How many alerts are on (the "8 of 10 on" beside the title of More > Alerts).
int alertsOn(Favorites f) => NoteKind.values.where((k) => alertOn(f, k)).length;

bool alertOn(Favorites f, NoteKind kind) => switch (kind) {
      NoteKind.mrt => f.mrtAlerts,
      NoteKind.rain => f.rainAlerts,
      NoteKind.leave => f.leaveAlerts,
      NoteKind.heat => f.heatAlerts,
      NoteKind.dengue => f.dengueAlerts,
      NoteKind.homes => f.homesAlerts,
      NoteKind.hawker => f.hawkerAlerts,
      NoteKind.digest => f.digestAlerts,
      NoteKind.lunch => f.lunchAlerts,
      NoteKind.bus => f.busAlerts,
    };

/// [f] with the alerts of [kinds] switched [on] or off, the others as they are.
Favorites withAlerts(Favorites f, Set<NoteKind> kinds, {required bool on}) {
  bool? to(NoteKind k) => kinds.contains(k) ? on : null;
  return f.copyWith(
    mrtAlerts: to(NoteKind.mrt),
    rainAlerts: to(NoteKind.rain),
    leaveAlerts: to(NoteKind.leave),
    heatAlerts: to(NoteKind.heat),
    dengueAlerts: to(NoteKind.dengue),
    homesAlerts: to(NoteKind.homes),
    hawkerAlerts: to(NoteKind.hawker),
    digestAlerts: to(NoteKind.digest),
    lunchAlerts: to(NoteKind.lunch),
    busAlerts: to(NoteKind.bus),
  );
}

Favorites withAlertsOff(Favorites f, Set<NoteKind> kinds) => withAlerts(f, kinds, on: false);

/// Choices for the most alerts a day; 0 is no limit.
const alertLimits = [1, 2, 3, 5, 10, 0];

/// True when one more counted alert fits today, after [shown] of them.
bool underAlertLimit(Favorites f, int shown) => f.alertLimit <= 0 || shown < f.alertLimit;

/// The place to suggest lunch near today: where the day is spent ([dayPlace]: work or school on a
/// day the user goes there, or the place planned for today), null when working from home, on
/// other days, between two shifts over midnight (at home, asleep), before a planned shift, or while the suggestion is
/// switched off.
Place? lunchPlace(Favorites fav, DateTime now, [DaysOff off = const DaysOff()]) {
  if (!fav.lunchAlerts) return null;
  if (_nightShift(fav, now) case (final go, final back)?) {
    final m = now.hour * 60 + now.minute;
    if (m >= back.minutes && m < go.minutes) return null;
  }
  final spent = dayPlace(fav, now, off);
  // A shift that starts after lunch: still at home.
  final left = now.hour * 60 + now.minute >= commuteTimes(fav, now).$1.minutes;
  return spent != null && !left && todayPlan(fav, now)?.shift != null ? null : spent;
}

/// A place's short name for a note or the widget: its own name for a place that is not Home, Work
/// or School, else that label.
String placeShortName(S s, Place p) =>
    p.kind == PlaceKind.other && (p.name?.isNotEmpty ?? false) ? p.name! : s.placeLabel(p.kind.name);

/// The [tripRouteKey] of Today's trip between two places: "home>work" between Home, Work and
/// School, and the name shown for any other place, as the trip is logged.
String dayRouteKey(S s, Place from, Place to) {
  String end(Place p) => p.kind == PlaceKind.other ? placeShortName(s, p) : p.kind.name;
  return tripRouteKey(end(from), end(to));
}

/// The lunch notification goes out in the 45 minutes from the time set (the background check runs
/// every 15 minutes or so), once a day.
bool inLunchWindow(DateTime now, TimeOfDayHM at) {
  final m = now.hour * 60 + now.minute;
  return m >= at.minutes && m < at.minutes + 45;
}

/// Today shows the lunch line from half an hour before the time set until two hours after.
bool lunchCardDue(DateTime now, TimeOfDayHM at) {
  final m = now.hour * 60 + now.minute;
  return m >= at.minutes - 30 && m < at.minutes + 120;
}

// ---------------------------------------------------------------- nearby: order in

/// Suggest delivery when it is raining near the place (any rainfall in the last
/// reading), the air is unhealthy or worse, or the nearest hawker is closed today.
OrderInReason? orderInReason({double? rainMm, AirLevel? air, bool nearestHawkerClosed = false}) {
  if ((rainMm ?? 0) > 0) return OrderInReason.rain;
  if (air != null && air.index >= AirLevel.unhealthy.index) return OrderInReason.haze;
  if (nearestHawkerClosed) return OrderInReason.hawkerClosed;
  return null;
}

// ---------------------------------------------------------------- parks: good time to go?

/// Dark in Singapore: from 7.30 pm to 7 am (sunset and sunrise stay near 7 all year).
bool isParkNight(DateTime now) {
  final m = now.hour * 60 + now.minute;
  return m >= 19 * 60 + 30 || m < 7 * 60;
}

/// One line on whether to head to a park now, worst first: lightning within 5 km, rain
/// at the nearest gauge, unhealthy air, high heat stress (daytime only), very high UV (8+)
/// between 10 am and 4 pm, then showers in today's forecast. A clear night is
/// [ParkTime.goodNight], so the line says it is dark instead of a plain "good time".
ParkTime parkTime({
  required DateTime now,
  bool lightning = false,
  double? rainMm,
  AirLevel? air,
  String? heat,
  int? uv,
  bool showersForecast = false,
}) {
  if (lightning) return ParkTime.lightning;
  if ((rainMm ?? 0) > 0) return ParkTime.rain;
  if (air != null && air.index >= AirLevel.unhealthy.index) return ParkTime.haze;
  final night = isParkNight(now);
  if (!night && isHighHeat(heat)) return ParkTime.heat;
  if ((uv ?? 0) >= 8 && now.hour >= 10 && now.hour < 16) return ParkTime.uv;
  if (showersForecast) return ParkTime.showers;
  return night ? ParkTime.goodNight : ParkTime.good;
}

// ---------------------------------------------------------------- night: no trains

/// Overnight, when MRT/LRT and regular buses are not running: 1:00 to 5:30 am.
/// Last trains reach their ends around 12:30 to 1:00 am; first trains start
/// around 5:15 to 5:45 am. Night buses (NR services) still show when LTA has them.
bool transitResting(DateTime now) {
  final m = now.hour * 60 + now.minute;
  return m >= 60 && m < 330;
}

// ---------------------------------------------------------------- plan B: MRT disrupted

/// Lines an MRT plan rides, and any other line at the stations at both ends.
Set<String> mrtPlanLines(MrtPlan plan) => {
      ...plan.lines,
      for (final c in [...plan.board.codes, ...plan.alight.codes])
        if (lineOfCode(c) case final l?) l,
    };

/// Disrupted lines on this trip's MRT plan, and whether free bridging buses run.
({List<String> lines, bool freeBus}) planDisruption(MrtPlan? plan, Map<String, dynamic>? alerts) {
  if (plan == null || alerts == null) return (lines: const <String>[], freeBus: false);
  final bad = [for (final st in lineStatuses(alerts, mrtPlanLines(plan))) if (st.disrupted) st];
  return (lines: [for (final st in bad) st.line], freeBus: bad.any((st) => st.freeBus));
}

// ---------------------------------------------------------------- leave by

/// Within this distance of a stop the rider is at the stop: no walk before the bus.
const atStopMetres = 80.0;

/// Walking minutes for a straight-line distance (1.3 detour, 80 m a minute), at least 1.
int walkMinutesTo(double metres) => math.max(1, (metres * 1.3 / 80).round());

class LeaveBy {
  const LeaveBy(this.service, this.leaveIn, this.walk);
  final String service;

  /// Minutes until the user should leave (0 = now).
  final int leaveIn;
  final int walk;
}

/// The bus the user can still catch first, among [services] (all when null):
/// leave in (arrival - walk) minutes, using the following bus when the first is too soon.
LeaveBy? leaveBy(List<(BusEta, int?)> grouped, Set<String>? services, int walk) {
  LeaveBy? best;
  for (final (e, next) in grouped) {
    if (services != null && !services.contains(e.service)) continue;
    for (final m in [e.minutes, if (next != null) next]) {
      final l = m - walk;
      if (l < 0) continue;
      if (best == null || l < best.leaveIn) best = LeaveBy(e.service, l, walk);
      break;
    }
  }
  return best;
}

/// What one stop card of a trip works out from the live arrivals: the direct buses and the
/// rest, the walk to the stop in minutes (null when the start is 1.5 km or more away, 0 at the
/// stop), the bus to leave for with its ride and alighting stop, and whether that bus is no
/// quicker than walking all the way ([busNotFaster]).
typedef StopPlan = ({
  List<(BusEta, int?)> direct,
  List<(BusEta, int?)> others,
  int? walk,
  LeaveBy? lb,
  DirectRide? ride,
  BusStop? alight,
  bool slow,
});

StopPlan stopPlan({
  required BusStop stop,
  required Place? from,
  required Place to,
  required Map<String, DirectRide> rides,
  required List<BusEta> etas,
  required Map<String, BusStop> byCode,
}) {
  final grouped = groupEtas(etas);
  final direct = grouped.where((e) => rides.containsKey(e.$1.service)).toList();
  final others = grouped.where((e) => !rides.containsKey(e.$1.service)).toList();
  final walkM = from == null ? null : distanceMeters(from.lat, from.lng, stop.lat, stop.lng);
  // At the stop already (within atStopMetres): no walk, so the bus there now can be caught.
  final walk = walkM == null || walkM >= 1500 ? null : (walkM < atStopMetres ? 0 : walkMinutesTo(walkM));
  final lb = walk == null ? null : leaveBy(direct, null, walk);
  final ride = lb == null ? null : rides[lb.service];
  final alight = ride == null ? null : byCode[ride.alightAt];
  final slow = from != null &&
      lb != null &&
      ride != null &&
      alight != null &&
      busNotFaster(
        stops: ride.stops,
        doorToDoor: busDoorToDoor(
          walkToStop: lb.walk,
          busIn: lb.leaveIn + lb.walk,
          ride: ride.minutes,
          alightMetres: distanceMeters(alight.lat, alight.lng, to.lat, to.lng),
        ),
        straightMetres: distanceMeters(from.lat, from.lng, to.lat, to.lng),
      );
  return (direct: direct, others: others, walk: walk, lb: lb, ride: ride, alight: alight, slow: slow);
}

/// What I'm leaving remembers and watches for a bus trip: the trip's first stop card
/// ([stops], as shown), and the bus to leave for there with the minutes until it comes, when
/// there is one worth taking ([etas]: that stop's arrivals, null while they load). Null when the
/// trip has no bus stop card.
typedef TripLeave = ({BusStop stop, String? service, int? minutes, BusStop? alight});

TripLeave? tripLeave({
  required Place from,
  required Place to,
  required List<BusStop> stops,
  required BusRoutes routes,
  required List<BusStop> all,
  required List<BusEta>? etas,
}) {
  if (stops.isEmpty) return null;
  final stop = stops.first;
  if (etas == null || routes.routes.isEmpty) return (stop: stop, service: null, minutes: null, alight: null);
  final plan = stopPlan(
    stop: stop,
    from: from,
    to: to,
    rides: tripRides(routes, stop, to, destinationStops(to, all)),
    etas: etas,
    byCode: {for (final x in all) x.code: x},
  );
  final lb = plan.lb;
  if (lb == null || plan.slow) return (stop: stop, service: null, minutes: null, alight: null);
  return (stop: stop, service: lb.service, minutes: lb.leaveIn + lb.walk, alight: plan.alight);
}

/// What Today shows right under the weather: the running trip's bus board, the planner card
/// naming a destination picked but not left for, or nothing.
enum TodayTripSlot { none, running, planned }

/// [commuteShown] and [commuteRoute]: Today already shows that trip as its commute card;
/// [plannedKey]: the destination picked in the planner (memory only), null when none.
TodayTripSlot todayTripSlot({
  required Habits h,
  required bool commuteShown,
  required String? commuteRoute,
  required String? plannedKey,
}) {
  if (h.tripStart != null) {
    final board = h.tripStop != null && h.tripTo != null && !(commuteShown && h.tripRoute == commuteRoute);
    return board ? TodayTripSlot.running : TodayTripSlot.none;
  }
  return plannedKey == null ? TodayTripSlot.none : TodayTripSlot.planned;
}

/// The place behind a trip planner key ("here", "home", "work", "school", "extra:<i>", "adhoc"):
/// [here] is the phone's position when known, [adhoc] the searched address of that end.
Place? plannerPlace(String? key, Favorites fav, {Place? here, Place? adhoc}) {
  if (key == null) return null;
  if (key == 'here') return here;
  if (key == 'adhoc') return adhoc;
  if (key.startsWith('extra:')) {
    final i = int.tryParse(key.substring(6)) ?? -1;
    return i >= 0 && i < fav.extraPlaces.length ? fav.extraPlaces[i] : null;
  }
  return fav.places[PlaceKind.values.asNameMap()[key]];
}

// ---- Bus arriving: one bus of a running trip is watched at the boarding stop (bus_watch.dart).

/// The watched bus is this close: the first alert.
const busNearMinutes = 2;

/// An arrival is the watched bus while its expected time is within this of the last one known.
const busTrackToleranceMinutes = 4;

/// A reading older than this is not acted on (a failed poll keeps the last one).
const busStaleAfter = Duration(seconds: 90);

/// This far from the boarding stop after the bus was near: the rider is on the bus, or gave up.
const busLeftStopMetres = 300.0;

/// A wait never lasts this long; the watch ends so the location service cannot run on.
const busWatchLimit = Duration(minutes: 45);

/// What one look at the arrivals means for the watch.
enum BusWatchEvent { none, near, arriving, gone, left, stale }

/// The one arrival being followed. LTA does not name a vehicle, so a bus is followed by when
/// it is [due] at the stop; an earlier bus of the same service is then not mistaken for it.
class BusTrack {
  const BusTrack({
    required this.service,
    required this.due,
    this.ahead,
    this.misses = 0,
    this.nearSent = false,
    this.arrivingSent = false,
    this.wasAtStop = false,
  });
  final String service;
  final DateTime due;

  /// When the bus of the same service just ahead of the watched one is due, null when there is
  /// none (or it has left). It keeps the two apart when both times move.
  final DateTime? ahead;

  /// Looks in a row at which the watched bus was not among the arrivals.
  final int misses;

  /// The two alerts, each sent once for this bus.
  final bool nearSent;
  final bool arrivingSent;

  /// The rider has been within [atStopMetres] of the stop.
  final bool wasAtStop;

  BusTrack copyWith({
    DateTime? due,
    DateTime? ahead,
    bool clearAhead = false,
    int? misses,
    bool? nearSent,
    bool? arrivingSent,
    bool? wasAtStop,
  }) =>
      BusTrack(
        service: service,
        due: due ?? this.due,
        ahead: clearAhead ? null : (ahead ?? this.ahead),
        misses: misses ?? this.misses,
        nearSent: nearSent ?? this.nearSent,
        arrivingSent: arrivingSent ?? this.arrivingSent,
        wasAtStop: wasAtStop ?? this.wasAtStop,
      );
}

/// The track after a look, what to do about it, and the arrival followed (null when none).
typedef BusWatchResult = ({BusTrack track, BusWatchEvent event, BusEta? eta});

/// One look at the stop's arrivals ([etas]: every arrival, read at [fetchedAt]) and at how far
/// the rider is from the stop ([metresToStop], null without location). In order: the rider has
/// left the stop after the bus was near; the reading is too old to act on; the arrival of the
/// service nearest to the tracked time (behind the bus ahead, while that one is still coming) is
/// followed and alerts once at [busNearMinutes] and once on arriving; with none near that time
/// the bus is gone once it had been near and is missing twice in a row or well past its time,
/// and otherwise the next one of the service is followed. [eta] is null when the watched bus is
/// not among the arrivals.
BusWatchResult busWatchStep(
  BusTrack t,
  List<BusEta> etas,
  DateTime now, {
  required DateTime? fetchedAt,
  double? metresToStop,
}) {
  var track = t;
  if (metresToStop != null) {
    if (metresToStop < atStopMetres && !track.wasAtStop) track = track.copyWith(wasAtStop: true);
    if (track.wasAtStop && track.nearSent && metresToStop > busLeftStopMetres) {
      return (track: track, event: BusWatchEvent.left, eta: null);
    }
  }
  if (fetchedAt == null || now.difference(fetchedAt) > busStaleAfter) {
    return (track: track, event: BusWatchEvent.stale, eta: null);
  }
  DateTime dueOf(BusEta e) => fetchedAt.add(Duration(minutes: e.minutes));
  const tolerance = Duration(minutes: busTrackToleranceMinutes);
  final mine = [for (final e in etas) if (e.service == t.service) e]..sort((a, b) => a.minutes.compareTo(b.minutes));
  Duration off(BusEta e, DateTime at) => dueOf(e).difference(at).abs();

  // The bus just ahead, while it is still coming: the watched bus is then one after it, so the
  // two are not swapped when both times move. Once it is well past its time it has left.
  var from = 0;
  final ahead = t.ahead;
  if (ahead != null && !now.isAfter(ahead.add(const Duration(minutes: 1)))) {
    int? at;
    for (var i = 0; i < mine.length - 1; i++) {
      if (off(mine[i], ahead) > tolerance) continue;
      if (at == null || off(mine[i], ahead) < off(mine[at], ahead)) at = i;
    }
    // Only when a bus behind it can still be the watched one; else the first is the watched one.
    if (at != null && mine.skip(at + 1).any((e) => off(e, t.due) <= tolerance)) from = at + 1;
  }
  BusEta? found;
  var index = -1;
  for (var i = from; i < mine.length; i++) {
    if (off(mine[i], t.due) > tolerance) continue;
    if (found == null || off(mine[i], t.due) < off(found, t.due)) {
      found = mine[i];
      index = i;
    }
  }
  // Once it was arriving, a bus still minutes away is the next one, not this one.
  if (found != null && track.arrivingSent && found.minutes > busNearMinutes) found = null;
  if (found == null) {
    if (track.nearSent) {
      // It was near and is not in the list: gone when that is so twice in a row (LTA drops a
      // service for one reading now and then) or it is well past its time.
      final misses = track.misses + 1;
      final late = now.isAfter(t.due.add(const Duration(minutes: 1)));
      final gone = misses >= 2 || late;
      return (
        track: track.copyWith(misses: misses),
        event: gone ? BusWatchEvent.gone : BusWatchEvent.none,
        eta: null,
      );
    }
    // Not near yet: follow the next bus of the service after the time it was due.
    BusEta? next;
    for (final e in mine) {
      if (dueOf(e).isAfter(t.due)) {
        next = e;
        break;
      }
    }
    return (
      track: next == null ? track : track.copyWith(due: dueOf(next), clearAhead: true, misses: 0),
      event: BusWatchEvent.none,
      eta: next,
    );
  }
  track = index > 0
      ? track.copyWith(due: dueOf(found), ahead: dueOf(mine[index - 1]), misses: 0)
      : track.copyWith(due: dueOf(found), clearAhead: true, misses: 0);
  if (found.minutes <= 0 && !track.arrivingSent) {
    return (track: track.copyWith(nearSent: true, arrivingSent: true), event: BusWatchEvent.arriving, eta: found);
  }
  if (found.minutes <= busNearMinutes && !track.nearSent) {
    return (track: track.copyWith(nearSent: true), event: BusWatchEvent.near, eta: found);
  }
  return (track: track, event: BusWatchEvent.none, eta: found);
}

/// One direct bus on a trip card. [tooSoon]: it comes before the walk to the stop is done.
typedef TripBoardRow = ({BusEta eta, int? next, bool tooSoon});

/// Order of the direct buses on a trip card: the bus to leave for ([lb]) first, then the others
/// that can still be caught, then the ones that come too soon ([walk] minutes to the stop; null
/// when the start is not near the stop, then nothing is too soon and the order stays). When the
/// bus to leave for is the next one of a service whose first bus is too soon, the two get a row
/// each: the next one on top (no load, position, wheelchair or deck: LTA sends those per bus, and
/// the grouped arrivals keep only the first bus's), the first one dimmed at the end.
List<TripBoardRow> tripBoard(List<(BusEta, int?)> direct, LeaveBy? lb, int? walk) {
  final rows = <TripBoardRow>[];
  for (final (e, next) in direct) {
    final soon = walk != null && e.minutes < walk;
    if (e.service == lb?.service && soon && next != null) {
      rows
        ..add((eta: BusEta(service: e.service, minutes: next, load: ''), next: null, tooSoon: false))
        ..add((eta: e, next: null, tooSoon: true));
    } else {
      rows.add((eta: e, next: next, tooSoon: soon));
    }
  }
  int rank(TripBoardRow r) => r.tooSoon ? 2 : (r.eta.service == lb?.service ? 0 : 1);
  // List.sort is not stable; the index keeps the arrival order within each group.
  final indexed = rows.indexed.toList()
    ..sort((a, b) {
      final c = rank(a.$2).compareTo(rank(b.$2));
      return c != 0 ? c : a.$1.compareTo(b.$1);
    });
  return [for (final (_, r) in indexed) r];
}

/// Keys of the trip planner's ends: "here", "home", "work", "school", "extra:<i>" or "adhoc"
/// (a searched address; each end has its own). Picking [key] for one end when the other end
/// already has it swaps the two, so a trip never goes from a place to itself; when the
/// destination was not picked yet, the start moves to [fallback] instead. Tapping the picked
/// destination again clears it, except "adhoc": a new search on the same end replaces it.
({String from, String? to}) pickTripEnd({
  required bool isFrom,
  required String key,
  required String from,
  required String? to,
  required String fallback,
}) {
  final clash = key != 'adhoc' && key == (isFrom ? to : from);
  if (isFrom) return (from: key, to: clash ? from : to);
  // Tapping the picked destination again clears it; a searched address is picked anew each time.
  if (to == key && key != 'adhoc') return (from: from, to: null);
  return (from: clash ? (to ?? fallback) : from, to: key);
}

/// Morning leave-by reminder window: from 25 minutes before the usual departure
/// until 5 minutes after it, also across midnight.
bool inLeaveWindow(DateTime now, TimeOfDayHM go) {
  final past = _minutesPast(now, go);
  return past >= -25 && past <= 5;
}

// ---------------------------------------------------------------- wake me at my stop

/// Code of the stop just before [alightAt] on the ride's route, or null.
String? stopBefore(BusRoutes routes, DirectRide ride) {
  final list = routes.routes[ride.routeKey];
  if (list == null) return null;
  final j = list.indexWhere((s) => s.$1 == ride.alightAt);
  return j > 0 ? list[j - 1].$1 : null;
}

/// Wake the rider when this close (metres) to the stop to get off: about when the bus
/// leaves the stop before it. Between 300 m and 1.2 km.
double wakeRadius(BusStop? before, BusStop alight) => before == null
    ? 500
    : (distanceMeters(before.lat, before.lng, alight.lat, alight.lng) + 100).clamp(300, 1200).toDouble();

// ---------------------------------------------------------------- know me (habits on the phone)

int _median(List<int> xs) {
  final s = [...xs]..sort();
  return s.isEmpty ? 0 : s[s.length ~/ 2];
}

/// Minutes of a finished trip, or null when it does not look like one (under 3 min or over 3 h).
/// Key of a logged trip: "home>work" between saved home/work/school, else the names shown
/// ("Near Bugis station>ION Orchard", see [hereName]) so History can say where a planned trip went.
String tripRouteKey(String from, String to) => '${_routeEnd(from)}>${_routeEnd(to)}';

/// Display name of a place: its own name for custom places, else the kind label.
String placeTitle(String Function(String) placeLabel, Place p) =>
    p.kind == PlaceKind.other && (p.name?.isNotEmpty ?? false) ? p.name! : placeLabel(p.kind.name);

/// The key a picked line is saved under ([Favorites.mrtLines]). An end at the phone's position
/// keeps the key "Here" it had before that chip was renamed, so saved picks still apply.
String mrtRouteKey(S s, Place from, Place to) {
  String end(Place p) => p.kind != PlaceKind.other
      ? p.kind.name
      : p.name == s.hereNow
          ? 'Here'
          : placeTitle(s.placeLabel, p);
  return tripRouteKey(end(from), end(to));
}
String _routeEnd(String s) => s.replaceAll('>', '›').trim();

/// The two ends of a trip key; home/work/school stay keys for [S.placeLabel].
(String, String)? tripRouteEnds(String route) {
  final parts = route.split('>');
  return parts.length == 2 ? (parts[0], parts[1]) : null;
}

/// A trip end at the phone's position takes the name of an MRT station or bus stop this near.
const hereNameMetres = 300.0;

/// What the phone's position is called in a logged trip, worked out on the phone: the saved
/// Home, Work or School it is at ([saved]), else the nearest MRT/LRT station ([station]), else
/// the nearest bus stop ([stop]), each within [hereNameMetres]. All null: nothing known nearby.
/// [otherEnd] is the saved place at the trip's other end, which this end is then not named after.
({PlaceKind? saved, String? station, String? stop}) hereName(
  double lat,
  double lng, {
  required Favorites fav,
  List<MrtStation> stations = const [],
  List<BusStop> stops = const [],
  PlaceKind? otherEnd,
}) {
  // Not the saved place the trip's other end is: "Work → Work" from across a large campus.
  final at = savedPlaceAt(fav, lat, lng);
  if (at != null && at != otherEnd) return (saved: at, station: null, stop: null);
  String? nearest<T>(List<T> all, double Function(T) dist, String Function(T) name) {
    T? best;
    var bestD = hereNameMetres;
    for (final x in all) {
      final d = dist(x);
      if (d < bestD) {
        bestD = d;
        best = x;
      }
    }
    return best == null ? null : name(best);
  }

  final station = nearest(stations, (m) => distanceMeters(lat, lng, m.lat, m.lng), (m) => m.name);
  if (station != null) return (saved: null, station: station, stop: null);
  final stop = nearest(stops, (b) => distanceMeters(lat, lng, b.lat, b.lng), (b) => b.name);
  return (saved: null, station: null, stop: stop);
}

/// The rider has left for the trip [route] ([dayRouteKey]) whose [usual] time to leave this is:
/// "I'm leaving" was tapped from 90 minutes before that time ([nearestTime]) on, for a trip to the same
/// place (from anywhere), whether it still runs or has ended (it is in History). A note to leave
/// now would come too late. An earlier start or a trip elsewhere (an errand) does not count. [now]
/// is the start of the background pass: a tap in the few minutes the pass may take still counts.
bool alreadyLeft(Habits h, DateTime now, TimeOfDayHM usual, {required String route}) {
  final to = tripRouteEnds(route)?.$2;
  final since = nearestTime(now, usual).subtract(const Duration(minutes: 90));
  bool counts(DateTime? start, String? r) =>
      start != null &&
      !start.isBefore(since) &&
      !start.isAfter(now.add(const Duration(minutes: 10))) &&
      to != null &&
      r != null &&
      tripRouteEnds(r)?.$2 == to;
  return counts(h.tripStart, h.tripRoute) || h.trips.any((t) => counts(t.start, t.route));
}

int? tripMinutes(DateTime start, DateTime end) {
  final m = end.difference(start).inMinutes;
  return m < 3 || m > 180 ? null : m;
}

/// Meal id for a food place that is not a hawker centre (halal restaurants): its position,
/// which stays the same across bundle rebuilds while list order does not.
String mealPlaceId(double lat, double lng) => 'p:${lat.toStringAsFixed(5)},${lng.toStringAsFixed(5)}';

/// Favourite id for a halal place. Position alone is not unique: a mall or food court puts
/// many places on the same point (Marine Cove: Coffee Bean, McDonald's, a briyani shop),
/// so the name is part of the id. Older saves used the bare `mealPlaceId`.
String halalPlaceId(EPoint p) => '${mealPlaceId(p.lat, p.lng)}|${p.name}';

/// A meal's corrected time: [hour]:[minute] on the day it was logged. Null when that is
/// later than [now] (a meal cannot be in the future).
DateTime? mealTimeOn(DateTime logged, int hour, int minute, DateTime now) {
  final t = DateTime(logged.year, logged.month, logged.day, hour, minute);
  return t.isAfter(now) ? null : t;
}

/// How far back a meal can be dated (History and "Ate here"): a year.
const mealBackDays = 365;

/// A meal moved to [day] (logged late, or on the wrong day): the same clock time there. On
/// today a time that has not come yet becomes [now], since a meal cannot be in the future.
DateTime mealOnDay(DateTime at, DateTime day, DateTime now) {
  final t = DateTime(day.year, day.month, day.day, at.hour, at.minute);
  return t.isAfter(now) ? DateTime(now.year, now.month, now.day, now.hour, now.minute) : t;
}

/// The first day the date picker offers for a meal eaten at [at]: [mealBackDays] back, or the
/// meal's own day when it is older.
DateTime mealFirstDay(DateTime at, DateTime now) {
  final back = DateTime(now.year, now.month, now.day - mealBackDays);
  return at.isBefore(back) ? dateOnly(at) : back;
}

/// "Ate here" twice at one place within 30 minutes is one meal: the newer tap replaces the older one.
/// Another place is always another meal (lunch, then a coffee next door).
List<MealLog> addMeal(List<MealLog> meals, MealLog m) => [
      for (final x in meals)
        if (!_sameMeal(x, m.hawkerId, m.name, m.at)) x,
      m,
    ];

/// Shops of one mall can share a position, and so an id: the [name] tells them apart.
bool _sameMeal(MealLog x, String placeId, String? name, DateTime at) =>
    x.hawkerId == placeId && x.name == name && at.difference(x.at).abs() < const Duration(minutes: 30);

/// The price "Ate here" starts with at [placeId]: the price of a meal logged there in the last 30
/// minutes, which this tap would replace, else the last price paid there ([lastMealPrice]). The
/// user sees it picked and can clear it.
int? mealPriceToOffer(List<MealLog> meals, String placeId, DateTime now, {String? name}) {
  MealLog? recent;
  for (final m in meals) {
    if (!_sameMeal(m, placeId, name, now)) continue;
    if (recent == null || !m.at.isBefore(recent.at)) recent = m;
  }
  return recent != null ? recent.priceCents : lastMealPrice(meals, placeId, name: name);
}

/// Quick price chips for "Ate here" and History, in cents (SGD).
const mealPriceChips = [400, 600, 800];

/// The most a meal price can be ($200): a typo guard for "Other".
const mealPriceMaxCents = 20000;

/// Cents from a meal price the user typed ("5.5", "\$12.80"): at most 2 decimals and $200,
/// or null when it is not one.
int? parseMealCents(String text) {
  final t = text.trim().replaceAll(r'$', '').replaceAll(',', '.').trim();
  if (!RegExp(r'^\d{1,3}(\.\d{0,2})?$').hasMatch(t)) return null;
  final c = parseCents(t);
  return c == null || c <= 0 || c > mealPriceMaxCents ? null : c;
}

/// The price of the last meal with a price at [placeId], to preselect next time; null when none.
/// For places other than hawker centres the id is only a position, which a food court shares
/// with its neighbours, so [name] must match as well.
int? lastMealPrice(List<MealLog> meals, String placeId, {String? name}) {
  MealLog? last;
  for (final m in meals) {
    if (m.hawkerId != placeId || m.priceCents == null) continue;
    if (name != null && m.name != name) continue;
    if (last == null || !m.at.isBefore(last.at)) last = m;
  }
  return last?.priceCents;
}

/// Minutes of a finished parking, or null when it is not one (under 5 min or over 3 days).
int? parkMinutes(DateTime start, DateTime end) {
  final m = end.difference(start).inMinutes;
  return m < 5 || m > 3 * 24 * 60 ? null : m;
}

// ---------------------------------------------------------------- history

// Costs. Estimates only: the user can always type the real amount.

/// Adult card fare (cents) for basic bus and MRT/LRT by journey distance, from the Public
/// Transport Council fare table. Bands: up to 3.2 km, then every 1 km up to 40.2 km, then over.
const _adultCardFares = [
  128, 138, 149, 159, 168, 175, 182, 186, 190, 194, 198, 202, 207, 211, 215, 220, 224, 227, 230, 233,
  236, 238, 240, 242, 243, 244, 245, 246, 247, 248, 249, 250, 251, 252, 253, 254, 255, 256, 257,
];

/// Fare change from 26 Dec 2026 (PTC, announced 29 Sep 2026): +12 c up to 3.2 km, +13 c beyond.
final _fareChange2026 = DateTime(2026, 12, 26);

/// Adult card fare in cents for a journey of [km] on [day].
int adultCardFare(double km, DateTime day) {
  final band = km <= 3.2 ? 0 : math.min(((km - 3.2) - 1e-9).ceil(), _adultCardFares.length - 1);
  final base = _adultCardFares[band];
  if (day.isBefore(_fareChange2026)) return base;
  return base + (band == 0 ? 12 : 13);
}

/// Student card and senior citizen card fares (cents) before 26 Dec 2026, in the same distance
/// bands as [_adultCardFares]; past the last one (7.2 km) the fare stays the same. Persons with
/// disabilities pay the senior fares. From the PTC tables on data.gov.sg.
const _studentCardFares = [52, 60, 66, 71, 74, 78];
const _seniorCardFares = [69, 79, 87, 94, 100, 107];

/// Fare in cents paid with [card] for a journey of [km] on [day]. Concession fares went up by
/// 5 c in every band on 26 Dec 2026. The full fare: what an early train saves is taken off in
/// [tripFareEstimate].
int cardFare(FareCard card, double km, DateTime day) {
  final fares = switch (card) {
    FareCard.adult => null,
    FareCard.student => _studentCardFares,
    FareCard.senior => _seniorCardFares,
  };
  if (fares == null) return adultCardFare(km, day);
  final band = km <= 3.2 ? 0 : math.min(((km - 3.2) - 1e-9).ceil(), fares.length - 1);
  return fares[band] + (day.isBefore(_fareChange2026) ? 0 : 5);
}

/// Bus/MRT fare estimate for a logged trip: the route is longer than the straight line, so
/// the straight-line km is scaled by 1.3, less what an early train saved ([TripLog.early]). Null
/// for other modes or trips without a distance.
int? tripFareEstimate(TripLog t, [FareCard card = FareCard.adult]) {
  if ((t.mode ?? TravelMode.transit.name) != TravelMode.transit.name || t.km == null) return null;
  final fare = cardFare(card, t.km! * 1.3, t.start);
  return switch (t.early) {
    null => fare,
    EarlyFare.discount => math.max(0, fare - earlyDiscountCents),
    EarlyFare.free => 0,
  };
}

/// Morning pre-peak fares (PTC, "Morning pre-peak fares", read December 2026): on a weekday that is
/// not a public holiday, a tap in at any MRT or LRT station before 7.45 am takes 50 cents off the
/// train part of the fare. In the north-east (Punggol Coast to Kovan and the Sengkang-Punggol LRT)
/// the first train ride is free before 7.30 am and from 9.00 to 9.45 am.
const earlyDiscountCents = 50;
const earlyDiscountBefore = TimeOfDayHM(7, 45);
const freeRideBefore = TimeOfDayHM(7, 30);
const freeRideFrom = TimeOfDayHM(9, 0);
const freeRideTo = TimeOfDayHM(9, 45);

/// Last day of the free rides as reported in the news in October 2026 (LTA gives no date on its page).
/// After it the app only counts the discount.
final freeRideLastDay = DateTime(2027, 12, 26);

/// NEL Kovan (NE13) to Punggol Coast (NE18), or any Sengkang-Punggol LRT station.
bool _freeRideStation(List<String> codes) =>
    codes.any((c) => RegExp(r'^(NE1[3-8]|S[EW]\d+|P[EW]\d+|STC|PTC)$').hasMatch(c));

bool _earlyFareDay(DateTime day, DaysOff off) =>
    // Holidays not loaded yet: not known to be a normal weekday, so nothing is promised.
    off.holidays.isNotEmpty && day.weekday <= DateTime.friday && off.publicOn(day) == null;

/// What a tap in at a station with [codes] at [tapIn] saves on the train, or null.
EarlyFare? earlyFare(List<String> codes, DateTime tapIn, DaysOff off) {
  if (!_earlyFareDay(tapIn, off)) return null;
  final m = tapIn.hour * 60 + tapIn.minute;
  final free = _freeRideStation(codes) && !dateOnly(tapIn).isAfter(freeRideLastDay);
  if (free && (m < freeRideBefore.minutes || (m >= freeRideFrom.minutes && m < freeRideTo.minutes))) return EarlyFare.free;
  return m < earlyDiscountBefore.minutes ? EarlyFare.discount : null;
}

/// The early fare of a trip with [steps] that starts at [start]: only when its first ride is a
/// train, at the time the walk to the station ends. After a bus only part of the train fare can be
/// saved, and how much is not known: null, so the estimate never promises too much. When a bus
/// follows a free train, that bus is still paid: the 50 cents off is the least it saves.
EarlyFare? stepsEarlyFare(List<TripStep> steps, DateTime start, List<MrtStation> stations, DaysOff off) {
  final i = steps.indexWhere((x) => x.isRide);
  if (i < 0 || steps[i].kind != StepKind.mrt) return null;
  final board = [for (final st in stations) if ('mrt:${st.name}' == steps[i].from) st].firstOrNull;
  if (board == null) return null;
  final tapIn = start.add(Duration(minutes: steps.take(i).fold(0, (m, x) => m + x.minutes)));
  final early = earlyFare(board.codes, tapIn, off);
  if (early != EarlyFare.free || !steps.any((x) => x.kind == StepKind.bus)) return early;
  return tapIn.hour * 60 + tapIn.minute < earlyDiscountBefore.minutes ? EarlyFare.discount : null;
}

/// The early fare the rider can still get on the train today: [leaveBy] with [walk] minutes to the
/// station, and a tap in [before] that time ([from]: not earlier than this, the free rides after the
/// peak). From 4 am, and null once it is too late.
typedef EarlyTip = ({EarlyFare fare, TimeOfDayHM leaveBy, TimeOfDayHM? from, TimeOfDayHM before});

EarlyTip? earlyFareTip(List<String> codes, int walk, DateTime now, DaysOff off) {
  final m = now.hour * 60 + now.minute;
  if (m < 4 * 60) return null;
  for (final (before, from) in const [(freeRideBefore, null), (earlyDiscountBefore, null), (freeRideTo, freeRideFrom)]) {
    // A minute to spare: "before 7.45" is 7.44 at the gate.
    final last = before.minutes - 1;
    final leave = last - walk;
    if (m > leave) continue;
    final fare = earlyFare(codes, DateTime(now.year, now.month, now.day, last ~/ 60, last % 60), off);
    if (fare == null || (fare == EarlyFare.discount && before != earlyDiscountBefore)) continue;
    return (fare: fare, leaveBy: TimeOfDayHM(leave ~/ 60, leave % 60), from: from, before: before);
  }
  return null;
}

/// HDB car parks in the Central Area ($1.20 per half hour, Mon–Sat 7 am–5 pm).
const hdbCentralCarparks = {
  'ACB', 'BBB', 'BRB1', 'CY', 'DUXM', 'HLM', 'KAB', 'KAM', 'KAS', 'PRM', 'SLS', 'SR1', 'SR2', 'TPM', 'UCS', 'WCB',
};

/// HDB short-term car parking (Electronic Parking System) in cents: per minute at $0.60 per
/// half hour ($1.20 in the Central Area, Mon–Sat 7 am–5 pm), free within 15 minutes, daytime
/// (7 am–10.30 pm) capped at $12 a day ($20 Central), and 10.30 pm–7 am capped at $5 a night.
int hdbParkingCost(DateTime start, int minutes, {bool central = false}) {
  if (minutes <= 15) return 0;
  final dayCents = <DateTime, double>{};
  final nightCents = <DateTime, double>{};
  for (var i = 0; i < minutes; i++) {
    final t = start.add(Duration(minutes: i));
    final m = t.hour * 60 + t.minute;
    final night = m >= 22 * 60 + 30 || m < 7 * 60;
    final centralHours = central && t.weekday != DateTime.sunday && m >= 7 * 60 && m < 17 * 60;
    final perMinute = (centralHours ? 120 : 60) / 30;
    if (night) {
      // A night belongs to the evening it started.
      final key = dateOnly(m < 7 * 60 ? t.subtract(const Duration(days: 1)) : t);
      nightCents[key] = (nightCents[key] ?? 0) + perMinute;
    } else {
      final key = dateOnly(t);
      dayCents[key] = (dayCents[key] ?? 0) + perMinute;
    }
  }
  final dayCap = central ? 2000 : 1200;
  var total = 0.0;
  for (final c in dayCents.values) {
    total += math.min(c, dayCap.toDouble());
  }
  for (final c in nightCents.values) {
    total += math.min(c, 500);
  }
  return total.round();
}

/// Parking estimate for a finished parking: only for HDB car parks, where the rate is known.
int? parkingEstimate(ParkLog p) => p.hdb ? hdbParkingCost(p.start, p.minutes, central: p.central) : null;


enum HistoryKind { trip, parking, meal }

/// One row on the History tab. [source] is the logged item (TripLog, ParkLog or MealLog).
class HistoryEntry {
  const HistoryEntry(this.kind, this.at, this.source, {this.minutes, this.costCents, this.estimated = false});
  final HistoryKind kind;
  final DateTime at;
  final Object source;
  final int? minutes;

  /// What it cost: the amount the user entered, else an estimate ([estimated]), else null.
  final int? costCents;
  final bool estimated;
}

/// Only entries of [kinds] (all when empty).
List<HistoryEntry> historyOfKinds(List<HistoryEntry> entries, Set<HistoryKind> kinds) =>
    kinds.isEmpty ? entries : [for (final e in entries) if (kinds.contains(e.kind)) e];

/// Cents from what the user typed ("2.19", "\$2", "2,19"), or null when it is not an amount.
int? parseCents(String text) {
  final t = text.trim().replaceAll(r'$', '').replaceAll(',', '.').trim();
  if (t.isEmpty) return null;
  final v = double.tryParse(t);
  if (v == null || v < 0 || v > 10000) return null;
  return (v * 100).round();
}

/// Periods to look back on History.
enum HistoryPeriod { week, month, all }

/// Start of [period] counted back from [now]: this week from Monday, this month from the 1st.
DateTime? historySince(HistoryPeriod period, DateTime now) {
  final day = dateOnly(now);
  return switch (period) {
    HistoryPeriod.week => day.subtract(Duration(days: day.weekday - 1)),
    HistoryPeriod.month => DateTime(day.year, day.month),
    HistoryPeriod.all => null,
  };
}

/// Every logged trip, parking and meal since [since] (all when null), newest first.
/// Trips without an entered cost are estimated for [card].
List<HistoryEntry> historyEntries(Habits h, {DateTime? since, FareCard card = FareCard.adult}) {
  final out = <HistoryEntry>[
    for (final t in h.trips)
      HistoryEntry(HistoryKind.trip, t.start, t,
          minutes: t.timed ? t.minutes : null, costCents: t.costCents ?? tripFareEstimate(t, card), estimated: t.costCents == null),
    for (final p in h.parkings)
      HistoryEntry(HistoryKind.parking, p.start, p,
          minutes: p.minutes, costCents: p.costCents ?? parkingEstimate(p), estimated: p.costCents == null),
    for (final m in h.meals) HistoryEntry(HistoryKind.meal, m.at, m, costCents: m.priceCents),
  ];
  return [
    for (final e in out)
      if (since == null || !e.at.isBefore(since)) e,
  ]..sort((a, b) => b.at.compareTo(a.at));
}

/// The time an export of History covers.
enum ExportRange { month, lastMonth, week, all }

/// What an export has: entries of [kinds] in [range], oldest first. Trips without an entered cost are
/// estimated for [card].
List<HistoryEntry> exportEntries(Habits h, ExportRange range, Set<HistoryKind> kinds, DateTime now,
    {FareCard card = FareCard.adult}) {
  final month = DateTime(now.year, now.month);
  final (DateTime? since, DateTime? before) = switch (range) {
    ExportRange.week => (historySince(HistoryPeriod.week, now), null),
    ExportRange.month => (month, null),
    ExportRange.lastMonth => (DateTime(now.year, now.month - 1), month),
    ExportRange.all => (null, null),
  };
  return [
    for (final e in historyEntries(h, since: since, card: card).reversed)
      if (kinds.contains(e.kind) && (before == null || e.at.isBefore(before))) e,
  ];
}

/// One field of a CSV file. Text that a spreadsheet would run as a formula (a place name that starts
/// with "=", "+", "-" or "@") gets an apostrophe in front, so it stays text.
String csvField(String text) {
  final t = RegExp(r'^\s*[=+\-@]|^[\t\r]').hasMatch(text) ? "'$text" : text;
  return RegExp(r'[",\r\n]').hasMatch(t) ? '"${t.replaceAll('"', '""')}"' : t;
}

/// [entries] as a CSV table: date, time, what, from (or where), to, minutes, amount in dollars and
/// whether that is an estimate or entered. [hawkers] names the hawker centres of meals by their id.
String historyCsv(S s, List<HistoryEntry> entries, {Map<String, String> hawkers = const {}}) {
  String two(int n) => n.toString().padLeft(2, '0');
  final rows = <List<String>>[
    s.exportHeader,
    for (final e in entries)
      () {
        final (what, from, to) = switch (e.source) {
          final TripLog t => switch (tripRouteEnds(t.route)) {
              (final a, final b) => (s.exportTrip(t.mode), s.routeEnd(a), s.routeEnd(b)),
              null => (s.exportTrip(t.mode), t.route, ''),
            },
          final ParkLog p => (s.historyParking, p.name, ''),
          final MealLog m => (s.exportMeal, hawkers[m.hawkerId] ?? m.name ?? '', ''),
          _ => ('', '', ''),
        };
        final cents = e.costCents;
        return [
          dayKey(e.at),
          '${two(e.at.hour)}:${two(e.at.minute)}',
          what,
          from,
          to,
          e.minutes == null ? '' : '${e.minutes}',
          cents == null ? '' : '${cents ~/ 100}.${two(cents % 100)}',
          cents == null ? '' : (e.estimated ? s.historyEstimate : s.exportEntered),
        ];
      }(),
  ];
  return [for (final r in rows) '${r.map(csvField).join(',')}\r\n'].join();
}

/// Totals for the History header.
class HistorySummary {
  const HistorySummary({
    this.trips = 0,
    this.tripMinutes = 0,
    this.parkings = 0,
    this.parkMinutes = 0,
    this.meals = 0,
    this.mealsPriced = 0,
    this.mealCents = 0,
    this.costCents = 0,
  });
  final int trips;
  final int tripMinutes;
  final int parkings;
  final int parkMinutes;
  final int meals;

  /// Meals with a price, and what they add up to. Meals without a price are not counted.
  final int mealsPriced;
  final int mealCents;

  /// Sum of the costs entered so far (trips, parkings and priced meals).
  final int costCents;
}

HistorySummary historySummary(List<HistoryEntry> entries) {
  var trips = 0, tripMin = 0, parks = 0, parkMin = 0, meals = 0, priced = 0, mealCents = 0, cost = 0;
  for (final e in entries) {
    cost += e.costCents ?? 0;
    switch (e.kind) {
      case HistoryKind.trip:
        trips++;
        tripMin += e.minutes ?? 0;
      case HistoryKind.parking:
        parks++;
        parkMin += e.minutes ?? 0;
      case HistoryKind.meal:
        meals++;
        if (e.costCents case final c?) {
          priced++;
          mealCents += c;
        }
    }
  }
  return HistorySummary(
    trips: trips,
    tripMinutes: tripMin,
    parkings: parks,
    parkMinutes: parkMin,
    meals: meals,
    mealsPriced: priced,
    mealCents: mealCents,
    costCents: cost,
  );
}

/// [entries] (newest first) grouped by calendar day, newest day first.
List<(DateTime, List<HistoryEntry>)> historyByDay(List<HistoryEntry> entries) {
  final out = <(DateTime, List<HistoryEntry>)>[];
  for (final e in entries) {
    final d = dateOnly(e.at);
    if (out.isEmpty || out.last.$1 != d) out.add((d, []));
    out.last.$2.add(e);
  }
  return out;
}

/// One bar of the History spending chart: what a day (or, for "all", a month starting at
/// [start]) cost, split by kind. Estimates count like entered amounts, as in the Spent total.
class SpendBar {
  const SpendBar(this.start, {this.tripCents = 0, this.parkingCents = 0, this.mealCents = 0});
  final DateTime start;
  final int tripCents;
  final int parkingCents;
  final int mealCents;
  int get cents => tripCents + parkingCents + mealCents;
}

/// The bars for [entries] of [period]: Monday to Sunday for the week, every day of the month,
/// and for "all" one bar per month from the first entry to now (the last 12 at most). Days
/// without spending are bars of 0, so the gaps show.
List<SpendBar> historySpendBars(List<HistoryEntry> entries, HistoryPeriod period, DateTime now) {
  final byMonth = period == HistoryPeriod.all;
  DateTime key(DateTime t) => byMonth ? DateTime(t.year, t.month) : dateOnly(t);
  final today = dateOnly(now);
  final List<DateTime> starts;
  switch (period) {
    case HistoryPeriod.week:
      final mon = historySince(period, now)!;
      starts = [for (var i = 0; i < 7; i++) DateTime(mon.year, mon.month, mon.day + i)];
    case HistoryPeriod.month:
      final days = DateTime(today.year, today.month + 1, 0).day;
      starts = [for (var d = 1; d <= days; d++) DateTime(today.year, today.month, d)];
    case HistoryPeriod.all:
      var first = DateTime(today.year, today.month);
      for (final e in entries) {
        if (e.at.isBefore(first)) first = key(e.at);
      }
      final oldest = DateTime(today.year, today.month - 11);
      if (first.isBefore(oldest)) first = oldest;
      starts = [
        for (var m = first; !m.isAfter(today); m = DateTime(m.year, m.month + 1)) m,
      ];
  }
  final sums = {for (final d in starts) d: [0, 0, 0]};
  for (final e in entries) {
    final c = e.costCents;
    final sum = sums[key(e.at)];
    if (c == null || sum == null) continue;
    sum[e.kind.index] += c;
  }
  return [
    for (final d in starts)
      SpendBar(d,
          tripCents: sums[d]![HistoryKind.trip.index],
          parkingCents: sums[d]![HistoryKind.parking.index],
          mealCents: sums[d]![HistoryKind.meal.index]),
  ];
}

/// What the spending chart says in words. [averageCents] is per day so far this week or month
/// (per month for "all"), [top] the bar that cost most when at least two have spending, and
/// [previousCents] what the same number of days cost last week or last month (null for "all").
class SpendInsight {
  const SpendInsight({required this.cents, required this.averageCents, this.top, this.previousCents});
  final int cents;
  final int averageCents;
  final SpendBar? top;
  final int? previousCents;
}

SpendInsight historySpendInsight(List<SpendBar> bars, HistoryPeriod period, DateTime now, {int? previousCents}) {
  final today = dateOnly(now);
  // Days still to come this week or month do not pull the average down.
  final sofar = period == HistoryPeriod.all ? bars.length : bars.where((b) => !b.start.isAfter(today)).length;
  var total = 0, spent = 0;
  SpendBar? top;
  for (final b in bars) {
    total += b.cents;
    if (b.cents == 0) continue;
    spent++;
    if (top == null || b.cents > top.cents) top = b;
  }
  return SpendInsight(
    cents: total,
    averageCents: sofar == 0 ? 0 : (total / sofar).round(),
    top: spent >= 2 ? top : null,
    previousCents: previousCents,
  );
}

/// What last week or last month cost up to the same point (this Thursday 9:00: last week's
/// Monday to Thursday 9:00), for [kinds] (all when empty). Null for "all", and when a full log
/// (`Habits.maxTrips` and so on) no longer reaches back to the start of that period, so the
/// sum would be only part of it.
int? historyPreviousCents(Habits h, HistoryPeriod period, DateTime now, Set<HistoryKind> kinds,
    {FareCard card = FareCard.adult}) {
  final start = historySince(period, now);
  if (start == null) return null;
  final days = dateOnly(now).difference(start).inDays + 1;
  final from = period == HistoryPeriod.week
      ? DateTime(start.year, start.month, start.day - 7)
      : DateTime(start.year, start.month - 1);
  var to = DateTime(from.year, from.month, from.day + days - 1, now.hour, now.minute);
  if (to.isAfter(start)) to = start;
  bool cut(HistoryKind kind, Iterable<DateTime> times, int max) =>
      (kinds.isEmpty || kinds.contains(kind)) && times.length >= max && times.every((t) => t.isAfter(from));
  if (cut(HistoryKind.trip, h.trips.map((t) => t.start), Habits.maxTrips) ||
      cut(HistoryKind.parking, h.parkings.map((p) => p.start), Habits.maxParkings) ||
      cut(HistoryKind.meal, h.meals.map((m) => m.at), Habits.maxMeals)) {
    return null;
  }
  var cents = 0;
  for (final e in historyOfKinds(historyEntries(h, since: from, card: card), kinds)) {
    if (!e.at.isAfter(to)) cents += e.costCents ?? 0;
  }
  return cents;
}

/// Usual door-to-door minutes on a route ("home>work") from logged trips: the median once
/// there are 3 trips, and the rainy-day median once there are 2 rainy ones.
({int? usual, int? rainy, int count}) tripStats(List<TripLog> logs, String route) {
  // A trip that was not timed says nothing about how long the trip takes.
  final mine = [for (final t in logs) if (t.route == route && t.timed) t];
  final wet = [for (final t in mine) if (t.rainy) t.minutes];
  return (
    usual: mine.length >= 3 ? _median([for (final t in mine) t.minutes]) : null,
    rainy: wet.length >= 2 ? _median(wet) : null,
    count: mine.length,
  );
}

class MealNudge {
  const MealNudge(this.usual, this.times, this.instead, this.distance);
  final Hawker usual;
  final int times;
  final Hawker instead;
  final double distance;
}

/// When one hawker centre had 3 or more "Ate here" taps in 30 days, suggest the nearest
/// other one (within 2 km of the place) that is open today and not tried in that time.
MealNudge? mealNudge(List<MealLog> meals, List<Hawker> all, DateTime now, double lat, double lng) {
  final since = now.subtract(const Duration(days: 30));
  final ids = {for (final h in all) h.id};
  final counts = <String, int>{};
  // Hawker centres only: meals at other places (halal restaurants) do not count here.
  for (final m in meals) {
    if (m.at.isAfter(since) && ids.contains(m.hawkerId)) counts[m.hawkerId] = (counts[m.hawkerId] ?? 0) + 1;
  }
  if (counts.isEmpty) return null;
  final top = counts.entries.reduce((a, b) => b.value > a.value ? b : a);
  if (top.value < 3) return null;
  final usual = all.where((h) => h.id == top.key).firstOrNull;
  if (usual == null) return null;
  final today = dateOnly(now);
  for (final (h, d) in within(all, lat, lng, 2000, latOf: (h) => h.lat, lngOf: (h) => h.lng)) {
    if (counts.containsKey(h.id) || h.closureOn(today) != null) continue;
    return MealNudge(usual, top.value, h, d);
  }
  return null;
}

/// True once the parking reminder time has passed.
bool parkReminderDue(ParkedCar p, DateTime now) =>
    p.remindMinutes != null && !now.isBefore(p.at.add(Duration(minutes: p.remindMinutes!)));

// ---------------------------------------------------------------- weekly digest

/// A public holiday from the holidays.json bundle.
class Holiday {
  const Holiday(this.date, this.name);
  final DateTime date;
  final String name;

  static List<Holiday> fromBundle(Object? raw) => [
        if (raw is List)
          for (final r in raw)
            if (r is Map && DateTime.tryParse('${r['d']}') != null) Holiday(DateTime.parse('${r['d']}'), '${r['n']}'),
      ];
}

const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

/// Lines for the Sunday "This week around you" notification, covering the 7 days after
/// [now]: favourite hawker closures, works at the home block, dengue near home and public
/// holidays. Empty when there is nothing worth a notification.
List<String> weeklyDigest({
  required S s,
  required Favorites fav,
  required DateTime now,
  List<Hawker> hawkers = const [],
  List<Project> projects = const [],
  List<DengueCluster> dengue = const [],
  List<Holiday> holidays = const [],
}) {
  final today = dateOnly(now);
  final end = today.add(const Duration(days: 8));
  final out = <String>[];
  for (final h in hawkers) {
    if (!fav.hawkers.contains(h.id)) continue;
    for (final c in h.closures) {
      if (!c.to.isBefore(today) && c.from.isBefore(end)) {
        out.add(s.digestHawker(h.name, shortDate(c.from), shortDate(c.to)));
        break;
      }
    }
  }
  final home = fav.places[PlaceKind.home];
  if (home != null) {
    final works = upgradingAtHome(projectsNear(projects, home.lat, home.lng, radius: 200, now: now));
    if (works.isNotEmpty) out.add(s.digestWorks(works.first.name));
    final d = dengueNear(dengue, home.lat, home.lng, km: 1);
    if (d.isNotEmpty) out.add(s.digestDengue(d.length));
  }
  for (final h in holidays) {
    if (!h.date.isBefore(today) && h.date.isBefore(end)) {
      out.add(s.digestHoliday(h.name, '${_weekdays[h.date.weekday - 1]} ${shortDate(h.date)}'));
    }
  }
  return out;
}

/// Sunday from 18:00 to 21:59: when the weekly digest goes out.
bool inDigestWindow(DateTime now) => now.weekday == DateTime.sunday && now.hour >= 18 && now.hour < 22;

// ---------------------------------------------------------------- weather advice per travel mode

/// Up to two concrete tips for the chosen way of travelling, most urgent first.
List<TripAdvice> tripAdvice({
  required TravelMode mode,
  bool lightning = false,
  bool highHeat = false,
  AirLevel? air,
  bool rainy = false,
}) {
  final riding = mode == TravelMode.bicycle || mode == TravelMode.motorcycle;
  final onFoot = mode == TravelMode.transit || mode == TravelMode.walk;
  final out = <TripAdvice>[
    if (lightning && riding) TripAdvice.lightningRide,
    if (lightning && mode == TravelMode.transit) TripAdvice.lightningWalk,
    if (lightning && mode == TravelMode.walk) TripAdvice.lightningOnFoot,
    if (rainy && riding) TripAdvice.rainRide,
    if (rainy && mode == TravelMode.walk) TripAdvice.rainWalk,
    if (rainy && mode == TravelMode.car) TripAdvice.rainDrive,
    if (rainy && mode == TravelMode.taxi) TripAdvice.rainTaxi,
    if (highHeat && (riding || onFoot)) TripAdvice.heat,
    if (air != null && air.index >= AirLevel.unhealthy.index && mode != TravelMode.car && mode != TravelMode.taxi)
      TripAdvice.haze,
  ];
  return out.take(2).toList();
}

/// "8:05" style clock time.
String clockLabel(DateTime t) => '${t.hour}:${t.minute.toString().padLeft(2, '0')}';

/// Drops repeats: the same place listed twice (within 30 m, and one name starts like the
/// other, e.g. a name cut short in the source).
List<(T, double)> dedupePlaces<T>(List<(T, double)> list,
    {required String Function(T) nameOf, required double Function(T) latOf, required double Function(T) lngOf}) {
  final out = <(T, double)>[];
  String key(String n) => n.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
  for (final e in list) {
    final k = key(nameOf(e.$1));
    final dup = out.any((o) {
      final ko = key(nameOf(o.$1));
      final short = k.length < ko.length ? k : ko;
      final long = k.length < ko.length ? ko : k;
      return short.length >= 8 &&
          long.startsWith(short) &&
          distanceMeters(latOf(e.$1), lngOf(e.$1), latOf(o.$1), lngOf(o.$1)) < 30;
    });
    if (!dup) out.add(e);
  }
  return out;
}

/// "9:10", "yesterday 9:10" or "Wed 9:10" for a past time.
String sinceLabel(DateTime at, DateTime now) {
  final days = dateOnly(now).difference(dateOnly(at)).inDays;
  final clock = clockLabel(at);
  if (days <= 0) return clock;
  if (days == 1) return 'yesterday $clock';
  return '${const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'][at.weekday - 1]} $clock';
}

/// Services at [stop] that ride straight to each named place (its destination stops):
/// service -> place labels, e.g. {"47": ["Home"]}.
Map<String, List<String>> servicesToPlaces(BusRoutes routes, BusStop stop, Map<String, Set<String>> places) {
  final out = <String, List<String>>{};
  places.forEach((label, dest) {
    if (dest.contains(stop.code)) return; // already there
    for (final service in directRides(routes, stop.code, dest).keys) {
      (out[service] ??= []).add(label);
    }
  });
  return out;
}

// ---------------------------------------------------------------- MOE school holidays

/// A school holiday period from school_holidays.json (MOE, maintained by hand).
class SchoolHoliday {
  const SchoolHoliday(this.from, this.to, this.name);
  final DateTime from;
  final DateTime to;
  final String name;

  static List<SchoolHoliday> fromBundle(Object? raw) => [
        if (raw is List)
          for (final r in raw)
            if (r is Map && DateTime.tryParse('${r['f']}') != null && DateTime.tryParse('${r['t']}') != null)
              SchoolHoliday(DateTime.parse('${r['f']}'), DateTime.parse('${r['t']}'), '${r['n']}'),
      ];
}

/// The school holiday covering [now], or null on a school day.
SchoolHoliday? schoolHolidayOn(List<SchoolHoliday> all, DateTime now) {
  final d = dateOnly(now);
  for (final h in all) {
    if (!d.isBefore(h.from) && !d.isAfter(h.to)) return h;
  }
  return null;
}

/// Public (MOM) and school (MOE) holidays, to tell which trips are off today.
class DaysOff {
  const DaysOff({this.holidays = const [], this.school = const []});
  final List<Holiday> holidays;
  final List<SchoolHoliday> school;

  /// The public holiday on [now]'s date, or null.
  Holiday? publicOn(DateTime now) {
    final d = dateOnly(now);
    for (final h in holidays) {
      if (dateOnly(h.date) == d) return h;
    }
    return null;
  }

  /// True when [p] has no trip on [now]: a public holiday (work and school), or a school
  /// holiday (school only). Home and custom places are never off.
  bool isOff(Place p, DateTime now) {
    if (p.kind != PlaceKind.work && p.kind != PlaceKind.school) return false;
    if (publicOn(now) != null) return true;
    return p.kind == PlaceKind.school && schoolHolidayOn(school, now) != null;
  }
}

/// True when the saved school has class today: one of its days and not a school or public
/// holiday. School-only alerts (heat, lightning, dengue at school) are skipped otherwise.
bool isSchoolDay(Favorites fav, DateTime now, [DaysOff off = const DaysOff()]) {
  final p = fav.places[PlaceKind.school];
  return p != null && p.days.contains(now.weekday) && !off.isOff(p, now);
}

/// The public holiday notification that replaces the morning leave-by reminder:
/// (title, body), or null when [now] is not a public holiday or there would be no work or
/// school trip today anyway (Sunday, a day not set for those places), or the rider planned to go out. The body is the
/// forecast near home, then up to 2 events near home today; "Enjoy the day off." without both.
(String, String)? holidayNote(S s, Favorites fav, DateTime now, DaysOff off,
    {AreaForecast? homeWeather, List<PublicEvent> events = const []}) {
  final holiday = off.publicOn(now);
  if (holiday == null || commutePlace(fav, now) == null || dayPlace(fav, now, off) != null) return null;
  final home = fav.places[PlaceKind.home];
  final lines = <String>[
    if (homeWeather != null) '${homeWeather.area}: ${homeWeather.forecast}',
    if (home != null)
      for (final (e, d) in eventsNear(events, home.lat, home.lng, now, days: 1, limit: 2))
        s.eventNearby(e.name, s.metres(d)),
  ];
  return (s.holidayTitle(holiday.name), lines.isEmpty ? s.holidayEnjoy : lines.join('\n'));
}

/// The trips to tell a rider who needs lifts about: the day's trip ([due]) and those to custom places,
/// in the hour before their usual time, when they are made by bus or MRT. [id]: one alert a trip.
List<({Place from, Place to, DateTime leave, String id})> liftTripsDue(Favorites fav, DateTime now, DueTrip? due,
    [DaysOff off = const DaysOff()]) {
  if (!fav.needsLifts) return const [];
  final home = fav.places[PlaceKind.home];
  final out = <({Place from, Place to, DateTime leave, String id})>[];
  if (due != null && !now.isAfter(due.leave)) {
    final (:from, :to, spent: _) = dayEnds(due.kind, fav, due.at, off);
    if (from != null && to != null) {
      out.add((from: from, to: to, leave: due.leave, id: 'lift:${dayKey(due.leave)}:${due.kind.name}'));
    }
  }
  for (final (i, p) in fav.extraPlaces.indexed) {
    final go = p.go;
    if (home == null || go == null || !inRainWindow(now, go)) continue;
    final leave = nearestTime(now, go);
    if (!extrasForToday(fav, leave).contains(i)) continue;
    out.add((from: home, to: p, leave: leave, id: 'lift:${dayKey(leave)}:extra:$i'));
  }
  return [
    for (final t in out)
      if ((t.from.kind == PlaceKind.home ? t.to : t.from).mode == TravelMode.transit) t,
  ];
}

/// Custom places with a usual time that fits [now] (weekday/weekend) and whose leave window
/// (25 minutes before to 5 after) is now: their indexes. The day is the one of the usual time, also
/// when the window starts before midnight.
List<int> extrasDueNow(Favorites fav, DateTime now) => [
      for (var i = 0; i < fav.extraPlaces.length; i++)
        if (fav.extraPlaces[i].go case final go?
            when inLeaveWindow(now, go) && extrasForToday(fav, nearestTime(now, go)).contains(i))
          i,
    ];

/// An address label without the building name in brackets: "451 Marine Parade Road".
String shortAddress(String label) => label.replaceAll(RegExp(r'\s*\([^)]*\)\s*$'), '').trim();

/// Weekend ideas near a place: one nearest pick per kind within [radius] m, indoor kinds
/// first when it rains or the air is unhealthy. [kinds] maps a kind to its points.
List<(String, EPoint, double)> weekendPicks(Map<String, List<EPoint>> kinds, double lat, double lng,
    {required bool indoor, double radius = 5000, int limit = 4}) {
  const indoorKinds = ['museum', 'library', 'activesg', 'attraction'];
  const outdoorKinds = ['park', 'attraction', 'bbq', 'pcn', 'activesg'];
  final out = <(String, EPoint, double)>[];
  for (final k in indoor ? indoorKinds : outdoorKinds) {
    final hit = nearestPoints(kinds[k] ?? const [], lat, lng, limit: 1, radius: radius);
    if (hit.isNotEmpty) out.add((k, hit.first.$1, hit.first.$2));
    if (out.length >= limit) break;
  }
  return out;
}

// ---------------------------------------------------------------- events

/// Events near a place that run on one of the next [days] days (weekend card: up to Sunday),
/// soonest first, then nearest. Long-running shows rank after one-off events.
List<(PublicEvent, double)> eventsNear(List<PublicEvent> all, double lat, double lng, DateTime now,
    {double radius = 10000, int days = 3, int limit = 3}) {
  final today = dateOnly(now);
  final until = today.add(Duration(days: days));
  final out = <(PublicEvent, double)>[
    for (final e in all)
      if (!dateOnly(e.end).isBefore(today) && dateOnly(e.start).isBefore(until))
        if (distanceMeters(lat, lng, e.lat, e.lng) case final d when d <= radius) (e, d),
  ];
  int span(PublicEvent e) => e.end.difference(e.start).inDays > 2 ? 1 : 0;
  out.sort((a, b) {
    final s = span(a.$1).compareTo(span(b.$1));
    if (s != 0) return s;
    final t = a.$1.start.compareTo(b.$1.start);
    return t != 0 ? t : a.$2.compareTo(b.$2);
  });
  return out.take(limit).toList();
}

/// Days from [now] to the end of this weekend (Sunday), at least 1.
int daysToWeekendEnd(DateTime now) => math.max(1, DateTime.sunday - now.weekday + 1);

// ---------------------------------------------------------------- appearance and what's new

/// Appearance choices for Favorites.theme: '' follows the phone, then light and dark.
const appearanceChoices = ['', 'light', 'dark'];

/// True when Today should show the "What's new" card: the user finished setup on an
/// earlier version and has not closed the card for [version] yet. A fresh install marks
/// its version as seen at setup, so new users never get it.
bool whatsNewDue(Favorites f, String version) => f.onboarded && version.isNotEmpty && f.seenVersion != version;

// ---------------------------------------------------------------- EV charging

/// Plug choices for an electric car ('' in Favorites.evPlug = no electric car).
const evPlugChoices = ['any', 'Type 2', 'CCS2', 'CHAdeMO'];

/// True when an LTA plug type ("Type 2", "CCS 2", "CHAdeMO") fits the user's [wanted] plug.
bool evPlugMatches(String type, String wanted) {
  if (wanted.isEmpty || wanted == 'any') return true;
  String norm(String x) => x.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
  final t = norm(type), w = norm(wanted);
  if (w == 'ccs2') return t.startsWith('ccs');
  return t.contains(w);
}

/// EV charging locations within [radius] m that have the user's plug, nearest first.
List<(EvSite, double)> evNear(List<EvSite> sites, double lat, double lng, String plug,
        {double radius = 2000, int limit = 4}) =>
    [
      for (final (site, d) in within(sites, lat, lng, radius, latOf: (x) => x.lat, lngOf: (x) => x.lng))
        if (site.plugs.any((p) => evPlugMatches(p.type, plug))) (site, d),
    ].take(limit).toList();

/// The locations in a live answer (one postal code can have several) that are [site]: same
/// LTA location id, else the same name (the daily batch file has no ids), else the only one.
List<EvLive> evLiveFor(EvSite site, List<EvLive> live) {
  if (site.id.isNotEmpty) {
    final byId = [for (final l in live) if (l.id == site.id) l];
    if (byId.isNotEmpty) return byId;
  }
  String norm(String x) => x.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
  final byName = [for (final l in live) if (l.name.isNotEmpty && norm(l.name) == norm(site.name)) l];
  if (byName.isNotEmpty) return byName;
  return live.length == 1 ? live : const <EvLive>[];
}

/// Free and total chargers for [plug] at [site] from the live answer for its postal code;
/// null when the answer does not cover it.
(int, int)? evFree(EvSite site, List<EvLive> live, String plug) {
  final rows = evLiveFor(site, live);
  var free = 0, total = 0;
  for (final l in rows) {
    for (final p in l.plugs) {
      if (!evPlugMatches(p.type, plug)) continue;
      free += p.free ?? 0;
      total += p.total;
    }
  }
  return total == 0 ? null : (free, total);
}

// ---------------------------------------------------------------- home screen widget

/// Forecast text without NEA's "(Day)"/"(Night)" suffix, e.g. "Partly Cloudy".
String shortForecast(String forecast) =>
    forecast.replaceAll(RegExp(r'\s*\((day|night)\)\s*$', caseSensitive: false), '').trim();

/// Icon key for a two-hour forecast, read by the Android widget (DailyLahWidgetProvider.kt):
/// sun, moon, partly_day, partly_night, cloud, rain, thunder, haze, wind.
String weatherKind(String forecast, DateTime now) {
  final f = forecast.toLowerCase();
  final night = f.contains('(night)') || (!f.contains('(day)') && (now.hour >= 19 || now.hour < 7));
  if (f.contains('thunder')) return 'thunder';
  if (f.contains('rain') || f.contains('shower') || f.contains('drizzle')) return 'rain';
  if (f.contains('haz') || f.contains('mist') || f.contains('fog')) return 'haze';
  if (f.contains('wind')) return 'wind';
  if (f.contains('partly') || f.contains('fair & warm') || f.contains('fair and warm')) {
    return night ? 'partly_night' : 'partly_day';
  }
  if (f.contains('cloud') || f.contains('overcast')) return 'cloud';
  return night ? 'moon' : 'sun';
}

/// Today's usual trip for the widget ("To Work · usual 08.10"), or '' with no commute today
/// (day off, a public holiday, or the school's holiday).
String widgetTrip(S s, Favorites fav, DateTime now, {DaysOff off = const DaysOff()}) {
  final p = dayPlace(fav, now, off);
  if (p == null) return '';
  if (dayStops(fav, now) case final d?) {
    return d.done < d.stops.length ? s.widgetNextStop(placeShortName(s, p)) : s.headingHome;
  }
  if (dayVisit(fav, now) case final v?) {
    return cardFor(now, fav) == CardKind.morning
        ? s.visitNoteTitle(placeShortName(s, p), v.place.visitAt!.format())
        : s.headingHome;
  }
  final (go, back) = commuteTimes(fav, now);
  return cardFor(now, fav) == CardKind.morning
      ? s.widgetTripTo(placeShortName(s, p), go.format())
      : s.widgetTripHome(back.format());
}

/// What the Android home screen widget shows, as the string keys it reads
/// (DailyLahWidgetProvider.kt). Only what is known is written: the app and the background
/// pass each update their part without blanking the rest. [bus] is written (or cleared)
/// only when [busChecked], because only the background pass looks for it.
Map<String, String> widgetData({
  required S s,
  required Favorites fav,
  required DateTime now,
  AreaForecast? here,
  List<LineStatus>? lines,
  List<TodayAlert>? alerts,
  LeaveBy? bus,
  bool busChecked = false,
  DaysOff off = const DaysOff(),
}) {
  final kind = cardFor(now, fav);
  final stops = dayStops(fav, now);
  final out = <String, String>{
    'dl_v': '2',
    'dl_updated': '${now.millisecondsSinceEpoch}',
    'dl_card': stops != null
        ? (stops.done < stops.stops.length ? s.stopOf(stops.done + 1, stops.stops.length) : s.stopsAllDone)
        : (kind == CardKind.morning ? s.widgetMorning : s.widgetEvening),
    'dl_trip': widgetTrip(s, fav, now, off: off),
  };
  if (here != null) {
    out['dl_place'] = here.area;
    out['dl_wx'] = shortForecast(here.forecast);
    out['dl_wx_kind'] = weatherKind(here.forecast, now);
  }
  if (lines != null) {
    final bad = [for (final l in lines) if (l.disrupted) l.line];
    out['dl_mrt'] = bad.isEmpty ? s.widgetMrtOk : s.widgetMrtBad(bad.join(', '));
    out['dl_mrt_bad'] = bad.isEmpty ? '0' : '1';
  }
  if (alerts != null) {
    // Rain sits under the weather, MRT has its own row; the rest share one alert row.
    final rain = alerts.where((a) => a.kind == AlertKind.rain);
    out['dl_wx_note'] = rain.isEmpty ? '' : rain.first.text;
    final rest = [for (final a in alerts) if (a.kind != AlertKind.rain && a.kind != AlertKind.mrt) a];
    out['dl_alert'] = rest.isEmpty ? '' : rest.first.text;
    out['dl_alert_more'] = rest.length > 1 ? s.widgetMore(rest.length - 1) : '';
  }
  if (busChecked) {
    final at = bus == null ? null : now.add(Duration(minutes: bus.leaveIn));
    out['dl_bus'] = at == null ? '' : s.widgetLeaveBy(bus!.service, TimeOfDayHM(at.hour, at.minute).format());
    out['dl_bus_at'] = at == null ? '' : '${at.millisecondsSinceEpoch}';
  }
  return out;
}

/// Tab a widget tap opens (dailylah://today, nearby, home), or null for anything else.
int? tabForWidgetUri(Uri? uri) {
  if (uri == null || uri.scheme != 'dailylah') return null;
  return switch (uri.host) {
    'today' => 0,
    'nearby' => 1,
    'home' => 2,
    _ => null,
  };
}

/// The Nearby section a link asks for (`dailylah://nearby/eat`: the lunch suggestion), or null.
String? nearbySectionForUri(Uri? uri) =>
    tabForWidgetUri(uri) == 1 && uri!.pathSegments.length == 1 && uri.pathSegments.first == 'eat' ? 'eat' : null;

// ---------------------------------------------------------------- shared from another app

/// A place shared to DailyLah from another app (Google Maps' Share button sends text like
/// "Putra Minang Restaurant Bencoolen\n51 Bencoolen St, #01-05, Singapore 189630\nhttps://maps.app.goo.gl/...").
/// [name] is what the place is called (shown as the trip's destination), [postal] the 6-digit
/// postal code to look up on OneMap, or [lat]/[lng] when the text carries coordinates (a dropped pin).
/// A share of a route ("Shared route" and a short link) carries only [link], a Google Maps link the
/// phone opens to read the destination ([mapsLinkPlace]).
class SharedPlace {
  const SharedPlace({this.name, this.postal, this.lat, this.lng, this.link});
  final String? name;
  final String? postal;
  final double? lat;
  final double? lng;
  final String? link;

  bool get hasPoint => lat != null && lng != null;

  /// Only a link: the place has to be read from where it leads.
  bool get needsLink => link != null && postal == null && !hasPoint;

  /// Fills what this share lacks from [other] (what the link led to).
  SharedPlace merge(SharedPlace other) => SharedPlace(
        name: name ?? other.name,
        postal: postal ?? other.postal,
        lat: lat ?? other.lat,
        lng: lng ?? other.lng,
        link: link,
      );
}

/// Titles Google Maps puts on a share that are not the place's name.
const _sharedTitles = {'shared route', 'dropped pin', 'shared location', 'shared place', 'directions', 'google maps'};

final _urlPattern = RegExp(r'\S*(https?://|geo:)\S*', caseSensitive: false);

/// A Google Maps link the phone may open to read a shared place. Only Google's own hosts.
String? mapsLinkIn(String text) {
  for (final m in RegExp(r'https://[^\s<>"]+', caseSensitive: false).allMatches(text)) {
    final uri = Uri.tryParse(m.group(0)!);
    if (uri != null && isMapsLinkHost(uri)) return uri.toString();
  }
  return null;
}

bool isMapsLinkHost(Uri uri) {
  if (uri.scheme != 'https') return false;
  final h = uri.host.toLowerCase();
  if (const {'maps.app.goo.gl', 'goo.gl', 'g.co', 'share.google', 'maps.google.com'}.contains(h)) return true;
  // Google Maps, and Google Search's place results (shared from Chrome: share.google → /search?q=...).
  return RegExp(r'^(www\.)?google\.com(\.sg)?$').hasMatch(h) &&
      (uri.path.startsWith('/maps') || uri.path == '/search');
}

/// A point inside Singapore's box, from "lat,lng" anywhere in [s]. Null when none.
(double, double)? _sgPoint(String s) {
  for (final m in RegExp(r'(-?\d{1,2}\.\d{3,})\s*,\s*(-?\d{2,3}\.\d{3,})').allMatches(s)) {
    final a = double.parse(m.group(1)!), b = double.parse(m.group(2)!);
    if (_inSg(a, b)) return (a, b);
  }
  return null;
}

bool _inSg(double lat, double lng) => lat > 1.1 && lat < 1.5 && lng > 103.5 && lng < 104.1;

String? _postalIn(String plain) =>
    RegExp(r'singapore\s+(\d{6})\b', caseSensitive: false).firstMatch(plain)?.group(1) ??
    RegExp(r'(?<![\d#-])(\d{6})(?!\d)').firstMatch(plain)?.group(1);

String _shortName(String l) => l.length > 60 ? '${l.substring(0, 59).trimRight()}…' : l;

/// Reads a shared text. Null when it has nothing to go on (no name, postal code, point or maps link).
/// Postal codes inside links are ignored; one after "Singapore" wins over any other 6 digits.
SharedPlace? parseSharedPlace(String? text, {String? subject}) {
  if (text == null && subject == null) return null;
  final raw = [subject ?? '', text ?? ''].join('\n');
  final all = raw.length > 2000 ? raw.substring(0, 2000) : raw;
  final point = _sgPoint(all);
  final plain = all.replaceAll(_urlPattern, ' ');
  final postal = _postalIn(plain);

  String? name;
  for (final line in all.split(RegExp(r'[\r\n]+'))) {
    var l = line.replaceAll(_urlPattern, '').trim();
    if (l.isEmpty) continue;
    // "Name · address" on one line: keep the name part.
    l = l.split(RegExp(r'\s+[·•|]\s+')).first.trim();
    final looksLikeAddress = (postal != null && l.contains(postal)) ||
        RegExp(r'^(blk\s*)?\d+[a-z]?\s', caseSensitive: false).hasMatch(l);
    if (looksLikeAddress || _sharedTitles.contains(l.toLowerCase())) continue;
    name = _shortName(l);
    break;
  }
  final link = mapsLinkIn(all);
  if (name == null && postal == null && point == null && link == null) return null;
  return SharedPlace(name: name, postal: postal, lat: point?.$1, lng: point?.$2, link: link);
}

/// The destination a Google Maps link leads to (after its short link is opened): a place page
/// (`/maps/place/<name, address>/...`), directions (`/maps/dir/<from>/<to>/...`: the last stop), or
/// ?q= / ?daddr= / ?destination=. Its pin (`!3d<lat>!4d<lng>`, else the last `!1d<lng>!2d<lat>`) wins
/// over the map's centre (@lat,lng). Null when the link holds no place.
SharedPlace? mapsLinkPlace(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null || !isMapsLinkHost(uri)) return null;
  String dec(String s) {
    try {
      return Uri.decodeComponent(s.replaceAll('+', ' ')).trim();
    } on Object {
      return s.replaceAll('+', ' ').trim(); // a stray % in the link
    }
  }

  final segs = uri.pathSegments.map(dec).toList();
  String? dest;
  final q = uri.queryParameters;
  final fromQuery = q['destination'] ?? q['daddr'] ?? q['q'] ?? q['query'];
  if (fromQuery != null && fromQuery.trim().isNotEmpty) dest = fromQuery.trim();
  final at = segs.indexWhere((s) => s.startsWith('@') || s.startsWith('data='));
  final head = at < 0 ? segs : segs.sublist(0, at);
  if (dest == null && head.length >= 3 && head[0] == 'maps' && (head[1] == 'place' || head[1] == 'search')) {
    dest = head[2];
  } else if (dest == null && head.length >= 3 && head[0] == 'maps' && head[1] == 'dir') {
    final stops = head.sublist(2).where((s) => s.isNotEmpty).toList();
    if (stops.isNotEmpty) dest = stops.last;
  }

  // The destination's own pin, then a "lat,lng" destination, then the map centre.
  final whole = dec(uri.toString());
  (double, double)? point;
  final pin = RegExp(r'!3d(-?\d+\.\d+)!4d(-?\d+\.\d+)').allMatches(whole).lastOrNull;
  if (pin != null) {
    final a = double.parse(pin.group(1)!), b = double.parse(pin.group(2)!);
    if (_inSg(a, b)) point = (a, b);
  }
  if (point == null) {
    final pairs = RegExp(r'!1d(-?\d+\.\d+)!2d(-?\d+\.\d+)').allMatches(whole).toList();
    if (pairs.isNotEmpty) {
      final last = pairs.last;
      final lng = double.parse(last.group(1)!), lat = double.parse(last.group(2)!);
      if (_inSg(lat, lng)) point = (lat, lng);
    }
  }
  if (point == null && dest != null) point = _sgPoint(dest);
  if (point == null) {
    final centre = segs.where((s) => s.startsWith('@')).firstOrNull;
    if (centre != null && dest != null) point = _sgPoint(centre.substring(1));
  }

  String? name;
  String? postal;
  // A "lat,lng" destination is a point, never a name (also outside Singapore, where it is dropped).
  final isCoords = dest != null && RegExp(r'^\s*-?\d+(\.\d+)?\s*,\s*-?\d+(\.\d+)?\s*$').hasMatch(dest);
  if (dest != null && !isCoords) {
    postal = _postalIn(dest);
    final first = dest.split(',').first.trim();
    final isAddress = (postal != null && first.contains(postal)) || RegExp(r'^(blk\s*)?\d+[a-z]?\s', caseSensitive: false).hasMatch(first);
    if (first.isNotEmpty && !isAddress && !_sharedTitles.contains(first.toLowerCase())) name = _shortName(first);
  }
  if (name == null && postal == null && point == null) return null;
  return SharedPlace(name: name, postal: postal, lat: point?.$1, lng: point?.$2);
}

// ---------------------------------------------------------------- where to live
//
// Ported from web/where-to-live/logic.js, same rules, so the app and dailylah.sg/where-to-live
// rank and compare towns the same way. Everything runs on the phone from the where-to-live bundle;
// the user's own address only picks the nearest office area here and never leaves the phone.

enum WtlMode { rent, buy }

/// Working days in a month: the commute is there and back on each.
const wtlWorkdays = 22;

/// Towns side by side in the comparison, at most.
const wtlMaxCompare = 3;

/// Travel time limits offered, in minutes.
const wtlMaxMinutes = [30, 45, 60, 75, 90];

/// A saved work or school place further than this from every office area does not pick one.
const wtlNearestAreaMaxMeters = 5000.0;

const _wtlFlatOrder = ['1-ROOM', '2-ROOM', '3-ROOM', '4-ROOM', '5-ROOM', 'EXECUTIVE'];

/// The user's choices on the page.
class WtlChoice {
  const WtlChoice({
    required this.area,
    this.mode = WtlMode.rent,
    this.flat = '4-ROOM',
    this.budget,
    this.maxMinutes,
    this.compare = const [],
  });
  final String area;
  final WtlMode mode;
  final String flat;

  /// A monthly rent (rent) or a total price (buy), in dollars; null = any.
  final int? budget;
  final int? maxMinutes;
  final List<String> compare;

  WtlChoice copyWith({
    String? area,
    WtlMode? mode,
    String? flat,
    int? Function()? budget,
    int? Function()? maxMinutes,
    List<String>? compare,
  }) =>
      WtlChoice(
        area: area ?? this.area,
        mode: mode ?? this.mode,
        flat: flat ?? this.flat,
        budget: budget != null ? budget() : this.budget,
        maxMinutes: maxMinutes != null ? maxMinutes() : this.maxMinutes,
        compare: compare ?? this.compare,
      );
}

Map<String, QuarterMedian?> _wtlPrices(WtlTown t, WtlMode mode) => mode == WtlMode.buy ? t.resale : t.rent;

/// Flat types with at least one price for this mode, smallest first.
List<String> wtlFlatTypes(WhereToLive data, WtlMode mode) {
  final seen = <String>{
    for (final t in data.towns)
      for (final e in _wtlPrices(t, mode).entries)
        if (e.value != null) e.key,
  };
  int at(String f) => _wtlFlatOrder.contains(f) ? _wtlFlatOrder.indexOf(f) : _wtlFlatOrder.length;
  return seen.toList()..sort((a, b) => at(a).compareTo(at(b)));
}

/// Highest budget taken: a monthly rent, or a total price when buying (as readQuery on the site).
int wtlBudgetLimit(WtlMode mode) => mode == WtlMode.buy ? 10000000 : 100000;

/// [c] with every choice checked against the data: an unknown area, flat type, time limit or town
/// falls back to a default (as readQuery on the site). A budget is kept when positive and within
/// [wtlBudgetLimit].
WtlChoice wtlChecked(WhereToLive data, WtlChoice c) {
  final areas = data.areas.map((a) => a.id).toList();
  final area = areas.contains(c.area) ? c.area : (areas.contains('cbd') ? 'cbd' : (areas.isEmpty ? c.area : areas.first));
  final flats = wtlFlatTypes(data, c.mode);
  final flat = flats.contains(c.flat) ? c.flat : (flats.contains('4-ROOM') ? '4-ROOM' : (flats.isEmpty ? c.flat : flats.first));
  final budget = (c.budget ?? 0) > 0 && c.budget! <= wtlBudgetLimit(c.mode) ? c.budget : null;
  final max = wtlMaxMinutes.contains(c.maxMinutes) ? c.maxMinutes : null;
  return WtlChoice(area: area, mode: c.mode, flat: flat, budget: budget, maxMinutes: max, compare: wtlCompareIds(c.compare, data));
}

/// New choices after switching rent / buy (as changeChoices on the site): the budget is dropped,
/// since a monthly rent of 3500 must not become a resale budget of $3,500, and the flat type is
/// checked again for the new mode.
WtlChoice wtlChangeMode(WhereToLive data, WtlChoice c, WtlMode mode) {
  if (mode == c.mode) return c;
  return wtlChecked(data, c.copyWith(mode: mode, budget: () => null));
}

/// The office area nearest a point (the user's work or school), with its distance, or null when
/// every area is further than [wtlNearestAreaMaxMeters] (then the user picks one).
({WtlArea area, double meters})? wtlNearestArea(WhereToLive data, double lat, double lng) {
  ({WtlArea area, double meters})? best;
  for (final a in data.areas) {
    final m = distanceMeters(lat, lng, a.lat, a.lng);
    if (best == null || m < best.meters) best = (area: a, meters: m);
  }
  return best != null && best.meters <= wtlNearestAreaMaxMeters ? best : null;
}

/// The saved place to rank towns for: work, else school, when it has a position.
Place? wtlAnchorPlace(Map<PlaceKind, Place> places) {
  for (final k in const [PlaceKind.work, PlaceKind.school]) {
    final p = places[k];
    if (p != null && (p.hasAddress || p.stops.isNotEmpty)) return p;
  }
  return null;
}

enum WtlGroup { match, noPrice, other }

enum WtlReason { route, far, budget }

class WtlRow {
  const WtlRow({required this.town, this.commute, this.price, required this.group, this.reason});
  final WtlTown town;
  final TownCommute? commute;
  final QuarterMedian? price;
  final WtlGroup group;
  final WtlReason? reason;

  /// Minutes to the office area: 0 for its own town, null without a route.
  int? get minutes => commute == null ? null : (commute!.sameArea ? 0 : commute!.min);
}

/// Towns in three groups for the chosen office area, flat type and limits (as rank in logic.js):
/// match (travel time known and within the limit, price within the budget or no budget),
/// noPrice (a budget is set but the town has no price), other (no route, too far, over budget).
/// Each group is sorted by travel time (same area first), then price, then name.
Map<WtlGroup, List<WtlRow>> wtlRank(WhereToLive data, WtlChoice c) {
  final rows = <WtlRow>[];
  for (final town in data.towns) {
    final commute = town.commute[c.area];
    final price = _wtlPrices(town, c.mode)[c.flat];
    final minutes = commute == null ? null : (commute.sameArea ? 0 : commute.min);
    var group = WtlGroup.match;
    WtlReason? reason;
    if (commute == null || minutes == null) {
      group = WtlGroup.other;
      reason = WtlReason.route;
    } else if (c.maxMinutes != null && minutes > c.maxMinutes!) {
      group = WtlGroup.other;
      reason = WtlReason.far;
    } else if (c.budget != null && price == null) {
      group = WtlGroup.noPrice;
    } else if (c.budget != null && price!.median > c.budget!) {
      group = WtlGroup.other;
      reason = WtlReason.budget;
    }
    rows.add(WtlRow(town: town, commute: commute, price: price, group: group, reason: reason));
  }
  int cmp(WtlRow a, WtlRow b) {
    final t = (a.minutes ?? 1 << 30).compareTo(b.minutes ?? 1 << 30);
    if (t != 0) return t;
    final p = (a.price?.median ?? 1 << 30).compareTo(b.price?.median ?? 1 << 30);
    return p != 0 ? p : a.town.name.compareTo(b.town.name);
  }

  rows.sort(cmp);
  return {for (final g in WtlGroup.values) g: [for (final r in rows) if (r.group == g) r]};
}

/// Estimated month: fares in dollars (adult card fare there and back on [wtlWorkdays] days, null
/// without a fare), hours on the road, and for rent the all-in total (rent + fares). The office
/// area's own town has no commute. null without a route.
({int? fares, int hours, int? total, bool same})? wtlMonthly(WtlChoice c, WtlRow row) {
  final cm = row.commute;
  if (cm == null) return null;
  final same = cm.sameArea;
  final fares = same ? 0 : (cm.fare == null ? null : (cm.fare! * 2 * wtlWorkdays / 100).round());
  final hours = same ? 0 : ((cm.min ?? 0) * 2 * wtlWorkdays / 60).round();
  final total = c.mode == WtlMode.rent && row.price != null && fares != null ? row.price!.median + fares : null;
  return (fares: fares, hours: hours, total: total, same: same);
}

/// Fastest (cheaper wins a tie) and best value (cheapest at or under the median travel time,
/// faster wins a tie) among the towns that fit and have a time and a price; null when none.
({WtlRow fastest, WtlRow value})? wtlHighlights(Map<WtlGroup, List<WtlRow>> groups) {
  final pool = [for (final r in groups[WtlGroup.match] ?? const <WtlRow>[]) if (r.commute != null && r.price != null) r];
  if (pool.isEmpty) return null;
  final fast = [...pool]..sort((a, b) {
      final t = a.minutes!.compareTo(b.minutes!);
      return t != 0 ? t : a.price!.median.compareTo(b.price!.median);
    });
  final mins = pool.map((r) => r.minutes!).toList()..sort();
  final mid = mins.length >> 1;
  final median = mins.length.isOdd ? mins[mid].toDouble() : (mins[mid - 1] + mins[mid]) / 2;
  final value = pool.where((r) => r.minutes! <= median).toList()
    ..sort((a, b) {
      final p = a.price!.median.compareTo(b.price!.median);
      return p != 0 ? p : a.minutes!.compareTo(b.minutes!);
    });
  return (fastest: fast.first, value: value.first);
}

/// Towns to compare: ids from the data only, each once, in order, at most [wtlMaxCompare].
List<String> wtlCompareIds(Iterable<String> ids, WhereToLive data) {
  final known = {for (final t in data.towns) t.id};
  final out = <String>[];
  for (final id in ids) {
    if (known.contains(id) && !out.contains(id) && out.length < wtlMaxCompare) out.add(id);
  }
  return out;
}

/// The compare list with a town added or removed; unchanged when adding to a full list.
List<String> wtlToggleCompare(List<String> list, String id) {
  if (list.contains(id)) return [for (final x in list) if (x != id) x];
  return list.length < wtlMaxCompare ? [...list, id] : list;
}

enum WtlLineKey { time, transfers, fare, price, allIn, faresMonth, hours }

/// What a comparison cell shows; the screen turns it into words (S).
enum WtlCellKind {
  /// [shown] is the number: minutes, transfers, fare in cents, price, dollars or hours.
  value,

  /// The office area's own town in a commute line.
  inArea,

  /// The office area's own town in the all-in line: [shown] is its rent, with no fare estimate.
  inAreaRent,

  /// No route to the office area ("No route data" in the time line, "–" elsewhere).
  noRoute,

  /// A route, but this number is not known (no fare, no price, no all-in).
  unknown,
}

class WtlCell {
  WtlCell(this.kind, [this.shown, this.score]);
  final WtlCellKind kind;

  /// The number to show (also for [WtlCellKind.inAreaRent]).
  final int? shown;

  /// The number compared for "best" (lower is better); null takes no part.
  final int? score;
  bool best = false;

  /// For prices: the quarter of the figure.
  String? quarter;
}

class WtlLine {
  const WtlLine(this.key, this.cells);
  final WtlLineKey key;
  final List<WtlCell> cells;
}

/// The comparison table for [c.compare] (as compareTable in logic.js): a column per town and per
/// line a cell per town. The lowest score of each line is "best", ties included, only when at least
/// two towns have one. The office area's own town is not a 0-minute trip: time, transfers, fare and
/// hours show "in this area" and leave it out of "best"; all-in shows its rent with no fare estimate;
/// and while it is compared, all-in (fares a month when buying) and hours mark no "best" at all.
({List<WtlTown> towns, List<WtlLine> lines}) wtlCompareTable(WhereToLive data, WtlChoice c) {
  final byId = {for (final t in data.towns) t.id: t};
  final towns = [for (final id in c.compare) if (byId[id] != null) byId[id]!];
  final rows = [
    for (final t in towns) WtlRow(town: t, commute: t.commute[c.area], price: _wtlPrices(t, c.mode)[c.flat], group: WtlGroup.match),
  ];
  WtlCell commute(WtlRow r, WtlCell Function(TownCommute cm) known) {
    final cm = r.commute;
    if (cm == null) return WtlCell(WtlCellKind.noRoute);
    if (cm.sameArea) return WtlCell(WtlCellKind.inArea);
    return known(cm);
  }

  WtlCell number(int? n) => n == null ? WtlCell(WtlCellKind.unknown) : WtlCell(WtlCellKind.value, n, n);
  final lines = <WtlLine>[
    WtlLine(WtlLineKey.time, [for (final r in rows) commute(r, (cm) => number(cm.min))]),
    WtlLine(WtlLineKey.transfers, [for (final r in rows) commute(r, (cm) => number(cm.transfers))]),
    WtlLine(WtlLineKey.fare, [for (final r in rows) commute(r, (cm) => number(cm.fare))]),
    WtlLine(WtlLineKey.price, [
      for (final r in rows)
        r.price == null ? WtlCell(WtlCellKind.unknown) : (WtlCell(WtlCellKind.value, r.price!.median, r.price!.median)..quarter = r.price!.quarter),
    ]),
    if (c.mode == WtlMode.buy)
      WtlLine(WtlLineKey.faresMonth, [for (final r in rows) commute(r, (_) => number(wtlMonthly(c, r)!.fares))])
    else
      WtlLine(WtlLineKey.allIn, [
        for (final r in rows)
          r.commute?.sameArea == true
              ? (r.price == null ? WtlCell(WtlCellKind.inArea) : WtlCell(WtlCellKind.inAreaRent, r.price!.median))
              : commute(r, (_) => number(wtlMonthly(c, r)!.total)),
      ]),
    WtlLine(WtlLineKey.hours, [for (final r in rows) commute(r, (_) => number(wtlMonthly(c, r)!.hours))]),
  ];
  final inArea = rows.any((r) => r.commute?.sameArea == true);
  const noBestInArea = {WtlLineKey.allIn, WtlLineKey.faresMonth, WtlLineKey.hours};
  for (final line in lines) {
    if (inArea && noBestInArea.contains(line.key)) continue;
    final known = [for (final cell in line.cells) if (cell.score != null) cell];
    if (known.length < 2) continue;
    final low = known.map((x) => x.score!).reduce(math.min);
    for (final cell in known) {
      cell.best = cell.score == low;
    }
  }
  return (towns: towns, lines: lines);
}

// ---------------------------------------------------------------- where to live on a block's page
//
// "Prices, rent and commute" (BlockPage) and the block comparison use the rules above for the
// block's own HDB town: the block takes its town's numbers, from the town's MRT station.

/// The where-to-live town of an HDB town name as the block bundles spell it ("KALLANG/WHAMPOA").
WtlTown? wtlTownFor(WhereToLive data, String hdbTown) {
  final want = hdbTown.trim().toUpperCase();
  for (final t in data.towns) {
    if (t.name.toUpperCase() == want) return t;
  }
  return null;
}

/// The user's choices from Favorites, checked against the data, with the office area nearest the
/// saved work or school place when none was picked by hand. [anchor] / [meters]: that place and its
/// distance, null when the area was picked by hand or no saved place is near one.
({WtlChoice choice, Place? anchor, double? meters}) wtlChoiceFor(WhereToLive data, Favorites fav) {
  final place = wtlAnchorPlace(fav.places);
  final near = place == null ? null : wtlNearestArea(data, place.lat, place.lng);
  final picked = data.areas.any((a) => a.id == fav.wtlArea);
  final area = picked ? fav.wtlArea : (near?.area.id ?? 'cbd');
  final choice = wtlChecked(
    data,
    WtlChoice(
      area: area,
      mode: fav.wtlMode == 'buy' ? WtlMode.buy : WtlMode.rent,
      flat: fav.wtlFlat.isEmpty ? '4-ROOM' : fav.wtlFlat,
    ),
  );
  return (choice: choice, anchor: picked || near == null ? null : place, meters: picked ? null : near?.meters);
}

/// One town rent: the median, and the quarter ("2026-Q3", [quarterly]) or the six-month period
/// ("2026-05 – 2026-10") it covers.
typedef TownRent = ({int median, String period, bool quarterly});

/// The rents shown for an HDB town, one source per town so a page never shows two different rents
/// for it: the quarterly medians of the where-to-live bundle (each with its quarter) when it has the
/// town, else the six-month medians of hdb_rent with their period. Flat types smallest first.
Map<String, TownRent> townRents(WhereToLive? wtl, RentData? rent, String hdbTown) {
  final town = wtl == null ? null : wtlTownFor(wtl, hdbTown);
  int at(String f) => _wtlFlatOrder.contains(f) ? _wtlFlatOrder.indexOf(f) : _wtlFlatOrder.length;
  final Map<String, TownRent> out;
  if (town != null) {
    out = {
      for (final e in town.rent.entries)
        if (e.value != null) e.key: (median: e.value!.median, period: e.value!.quarter, quarterly: true),
    };
  } else {
    out = {
      for (final e in (rent?.towns[hdbTown] ?? const <String, int>{}).entries)
        e.key: (median: e.value, period: rent!.period, quarterly: false),
    };
  }
  final keys = out.keys.toList()..sort((a, b) => at(a).compareTo(at(b)));
  return {for (final k in keys) k: out[k]!};
}

/// The rent to quote for a block: its most traded flat type when the town has a rent for it, else
/// the smallest flat type with one.
(String, TownRent)? townRentFor(Map<String, TownRent> rents, String? flatType) {
  if (rents.isEmpty) return null;
  final want = (flatType ?? '').toUpperCase().replaceAll(' ', '-');
  if (rents[want] != null) return (want, rents[want]!);
  final first = rents.entries.first;
  return (first.key, first.value);
}

enum WtlSort { time, price }

/// [rows] in the order picked: by travel time as [wtlRank] already sorts them, or by price (no
/// price last), then travel time, then name.
List<WtlRow> wtlSorted(List<WtlRow> rows, WtlSort sort) {
  if (sort == WtlSort.time) return rows;
  return [...rows]..sort((a, b) {
      final p = (a.price?.median ?? 1 << 30).compareTo(b.price?.median ?? 1 << 30);
      if (p != 0) return p;
      final t = (a.minutes ?? 1 << 30).compareTo(b.minutes ?? 1 << 30);
      return t != 0 ? t : a.town.name.compareTo(b.town.name);
    });
}

/// Commute lines for the block comparison: time, transfers, fare, all-in a month (fares a month
/// when buying) and hours a month, a cell per block from its town (as [wtlCompareTable], with the
/// same "in this area" and "best" rules over the towns compared). A block whose town is not in the
/// data gets unknown cells and takes no part in "best".
List<WtlLine> wtlBlockLines(WhereToLive data, WtlChoice c, List<String> hdbTowns) {
  final towns = [for (final name in hdbTowns) wtlTownFor(data, name)];
  final ids = <String>{
    for (final t in towns)
      if (t != null) t.id,
  }.toList();
  final table = wtlCompareTable(data, c.copyWith(compare: ids));
  final col = {for (var i = 0; i < table.towns.length; i++) table.towns[i].id: i};
  return [
    for (final line in table.lines)
      if (line.key != WtlLineKey.price)
        WtlLine(line.key, [
          for (final t in towns) t == null || col[t.id] == null ? WtlCell(WtlCellKind.unknown) : line.cells[col[t.id]!],
        ]),
  ];
}

// ---------------------------------------------------------------- compare blocks

/// Blocks a comparison can hold side by side.
const maxCompareBlocks = 3;

/// [key] first in the recently viewed blocks, without repeats, at most [max].
List<String> withRecentBlock(List<String> recent, String key, {int max = 6}) =>
    [key, ...recent.where((k) => k != key)].take(max).toList();

/// Blocks offered when adding one to the comparison: watched ones first, then the recently viewed,
/// without the ones already compared or repeats.
List<String> compareCandidates({
  required Iterable<String> watched,
  required List<String> recent,
  required List<String> compared,
}) {
  final out = <String>[];
  for (final k in [...watched, ...recent]) {
    if (!compared.contains(k) && !out.contains(k)) out.add(k);
  }
  return out;
}

// ---------------------------------------------------------------- alert notifications
// What each alert shows: wording, pills and the small picture. The rules for when an alert
// fires are in background.dart and above; a pill whose value is not known is left out.

/// How full a line's platforms are, from LTA's crowd share (the part of its stations reported
/// high): 1 quiet (under 10%), 2 busy (under 30%), 3 packed. The MRT card's bars and words read this.
int crowdLevel(double share) => share >= 0.3 ? 3 : share >= 0.1 ? 2 : 1;

/// Official MRT/LRT line colours, 0xRRGGBB (DL.lineColors in ui/theme.dart reads this).
const mrtLineColors = <String, int>{
  'NSL': 0xD42E12,
  'EWL': 0x009645,
  'CCL': 0xFA9E0D,
  'DTL': 0x005EC4,
  'NEL': 0x9900AA,
  'TEL': 0x9D5B25,
  'BPL': 0x748477,
  'SLRT': 0x748477,
  'PLRT': 0x748477,
};

const _todayLink = 'dailylah://today';

/// Rain near [placeKind] ('home', 'work', 'school') before the usual departure.
RichNote rainNote(S s, {required String placeKind, required AreaForecast f}) {
  final valid = f.validText?.trim() ?? '';
  return RichNote(
    id: 2,
    kind: NoteKind.rain,
    title: s.rainNoteTitle,
    body: s.rainNoteBody(s.placeNear(placeKind), f.area, f.forecast),
    pills: [
      NotePill(s.rainPill(s.placeLabel(placeKind)), PillTone.amber),
      if (valid.isNotEmpty) NotePill(s.forecastPill(valid), PillTone.sky),
    ],
    art: NoteArt.rain,
    link: _todayLink,
  );
}

/// Unhealthy air or worse. The pill names the reading that set the level.
RichNote hazeNote(S s, AirQuality air) {
  final psi = air.psi24;
  final pm = air.pm25;
  final byPm = pm != null && (psi == null || pm25Level(pm).index > psiLevel(psi).index);
  final level = s.airLevel(air.level);
  return RichNote(
    id: 8,
    kind: NoteKind.heat,
    title: s.hazeNoteTitle(level.toLowerCase()),
    body: s.airAdviceShort(air.level),
    pills: [
      if (byPm) NotePill(s.pm25Pill(pm, level), PillTone.red) else if (psi != null) NotePill(s.psiPill(psi, level), PillTone.red),
    ],
    art: psi == null ? NoteArt.none : NoteArt.psi,
    artValue: psi == null ? null : math.min(psi / 300, 1.0),
    link: _todayLink,
  );
}

/// The bus to leave for. [placeName] for a custom place with its own time (ids 13 and up).
RichNote leaveNote(S s, LeaveBy lb, {int id = 9, String? placeName, int? usualMinutes}) {
  final line = s.leaveIn(lb.service, lb.leaveIn, lb.walk);
  return RichNote(
    id: id,
    kind: NoteKind.leave,
    title: s.leaveTitle,
    body: placeName == null ? line : s.leaveForPlace(placeName, line),
    pills: [
      NotePill(lb.service, PillTone.board),
      NotePill(lb.leaveIn == 0 ? s.leaveNowPill : s.leaveInPill(lb.leaveIn), PillTone.teal),
      if (usualMinutes != null) NotePill(s.usuallyPill(usualMinutes), PillTone.sky),
    ],
    link: _todayLink,
  );
}

/// Time to leave for a planned place with a time ([visitsToday]).
RichNote visitNote(S s, Visit v, DateTime now) {
  final left = math.max(0, v.leave.difference(now).inMinutes);
  final place = placeShortName(s, v.to), at = v.to.visitAt!.format();
  return RichNote(
    id: 28,
    kind: NoteKind.leave,
    title: s.visitNoteTitle(place, at),
    body: s.visitNoteBody(placeShortName(s, v.from), v.minutes, TimeOfDayHM(v.leave.hour, v.leave.minute).format(), now: left == 0),
    pills: [NotePill(left == 0 ? s.leaveNowPill : s.leaveInPill(left), PillTone.teal)],
    link: _todayLink,
  );
}

/// The evening note: the bus to leave for from today's place ([placeName]) to go home.
RichNote homeNote(S s, LeaveBy lb, {required String placeName}) => RichNote(
      id: 26,
      kind: NoteKind.leave,
      title: s.homeNoteTitle(placeName, lb.leaveIn),
      body: s.homeNoteBody(s.leaveIn(lb.service, lb.leaveIn, lb.walk)),
      pills: [
        NotePill(lb.service, PillTone.board),
        NotePill(lb.leaveIn == 0 ? s.leaveNowPill : s.leaveInPill(lb.leaveIn), PillTone.teal),
      ],
      link: _todayLink,
    );

/// Disrupted lines ([bad], not empty). With a [planB] (from [planBBus]) the line pill and the
/// text are those of the trip's line the bus goes around; otherwise the first disrupted line.
RichNote mrtNote(S s, List<LineStatus> bad, {({String line, String bus})? planB, Map<String, String> names = const {}}) {
  final shown = planB == null ? bad.first : bad.firstWhere((x) => x.line == planB.line, orElse: () => bad.first);
  final about = mrtAffected(s, shown, names);
  return RichNote(
    id: 1,
    kind: NoteKind.mrt,
    title: s.mrtAlert([for (final x in bad) x.line].join(', ')),
    body: about.isEmpty ? s.checkAlternatives : about.join(' · '),
    pills: [
      NotePill(shown.line, PillTone.line, lineColor: mrtLineColors[shown.line]),
      NotePill(s.disruptedPill, PillTone.red),
      if (planB != null) NotePill(planB.bus, PillTone.board),
    ],
    link: _todayLink,
  );
}

/// The first direct bus of today's trip, with the line it goes around: a line on the trip's
/// MRT [plan] that is disrupted and is one of [disruptedLines] (the lines the alert is about,
/// so the pill never names a line the user does not watch). Null when there is none.
({String line, String bus})? planBBus({
  required MrtPlan? plan,
  required Map<String, dynamic>? alerts,
  required Iterable<String> directServices,
  required Iterable<String> disruptedLines,
}) {
  if (directServices.isEmpty) return null;
  final about = disruptedLines.toSet();
  for (final line in planDisruption(plan, alerts).lines) {
    if (about.contains(line)) return (line: line, bus: directServices.first);
  }
  return null;
}

/// Wake me at my stop: the stop is next, or may have been passed.
RichNote wakeNote(S s, WakeEvent ev, String stop) {
  final passed = ev == WakeEvent.passed;
  return RichNote(
    id: 10,
    title: s.wakeTitle,
    body: passed ? s.wakePassed(stop) : s.wakeNowAt(stop),
    pills: [passed ? NotePill(s.wakePassedPill, PillTone.red) : NotePill(s.wakeNextPill, PillTone.amber)],
    art: NoteArt.phone,
  );
}

/// A favourite hawker centre is closed tomorrow; [altName] is one that is open.
RichNote hawkerNote(S s, String name, {String? altName, double? altMetres}) {
  final dist = altMetres == null ? null : s.metres(altMetres);
  final closed = s.hawkerClosedTomorrow(name);
  return RichNote(
    id: 3,
    kind: NoteKind.hawker,
    title: s.hawkerTomorrowTitle,
    body: altName == null || dist == null ? closed : '$closed. ${s.tryInstead(altName, dist)}',
    pills: [
      NotePill(s.closedTomorrowPill, PillTone.red),
      if (altName != null && dist != null) NotePill(s.openPill(altName, dist), PillTone.mint),
    ],
    link: 'dailylah://nearby',
  );
}

/// Lunch time on a work or school day: an open hawker centre near [place] ("Work"), when there is
/// one. It never says where the user is: a tap opens Nearby > Eat for where the phone is then.
/// With no hawker centre to name it still has the picture and a "Where to eat" pill, so it never
/// looks like a plain notification.
RichNote lunchNote(S s, {required String place, LunchPick? pick, bool rainy = false}) => RichNote(
      id: 23,
      kind: NoteKind.lunch,
      title: s.lunchTitle,
      body: pick == null ? s.lunchBodyNone : s.lunchBody(place, pick.hawker.name, s.metres(pick.metres)),
      pills: [
        if (pick != null) NotePill(s.lunchPill(pick.hawker.name, s.metres(pick.metres)), PillTone.mint),
        if (pick != null && pick.starred) NotePill(s.lunchStarredPill, PillTone.sky),
        if (pick == null) NotePill(s.lunchWhereToEat, PillTone.teal),
        if (rainy) NotePill(s.lunchRainPill, PillTone.amber),
      ],
      art: NoteArt.lunch,
      link: 'dailylah://nearby/eat',
    );

/// High heat stress near [place] ("School"); [level] as NEA names it, [uv] the UV index.
RichNote heatNote(S s, {required String place, required String level, int? uv}) => RichNote(
      id: 5,
      kind: NoteKind.heat,
      title: s.heatNoteTitle,
      body: s.heatNoteBody(place),
      pills: [
        NotePill(s.heatPill(s.heatLevel(level)), PillTone.red),
        if (uv != null && uv > 0) NotePill(s.uvPill(uv), PillTone.amber),
      ],
      art: NoteArt.heat,
      artValue: 1,
      link: _todayLink,
    );

/// The Sunday digest. [tripsPerDay] are the last seven days, oldest first.
RichNote digestNote(S s, List<String> lines, {int? weekCents, List<int> tripsPerDay = const []}) {
  final most = tripsPerDay.fold(0, math.max);
  return RichNote(
    id: 12,
    kind: NoteKind.digest,
    title: s.digestTitle,
    body: lines.join('\n'),
    pills: [if (weekCents != null && weekCents > 0) NotePill(s.weekCostPill(s.money(weekCents)), PillTone.sky)],
    art: most > 0 ? NoteArt.week : NoteArt.none,
    bars: most > 0 ? [for (final n in tripsPerDay) n / most] : const [],
    link: _todayLink,
  );
}

/// The parking time set with "I parked here" is up.
RichNote parkNote(S s, String placeName) => RichNote(
      id: 11,
      title: s.parkTitle,
      body: s.parkReminder(placeName),
      pills: [
        NotePill(s.parkUpPill, PillTone.amber),
        if (placeName.trim().isNotEmpty) NotePill(placeName, PillTone.sky),
      ],
    );

/// A new dengue cluster within 1 km of [placeKind] ('home' or 'school').
RichNote dengueNote(S s, {required String locality, required int cases, required String placeKind}) => RichNote(
      id: 4,
      kind: NoteKind.dengue,
      title: s.dengueTitle,
      body: '$locality · ${s.dengueCases(cases)}',
      pills: [
        NotePill(s.dengueCases(cases), PillTone.red),
        NotePill(s.nearPill(s.placeLabel(placeKind)), PillTone.sky),
      ],
      link: 'dailylah://home',
    );

/// Lightning observed near [place] ("School").
RichNote lightningNote(S s, {required String place}) => RichNote(
      id: 6,
      kind: NoteKind.heat,
      title: s.lightningNoteTitle,
      body: s.lightningNoteBody(place),
      pills: [
        NotePill(s.lightningPill, PillTone.red),
        NotePill(s.stayIndoorsPill, PillTone.amber),
      ],
      link: _todayLink,
    );

/// New resale transactions at a watched block.
RichNote homesNote(S s, {required String block, required int count}) => RichNote(
      id: 7,
      kind: NoteKind.homes,
      title: s.homesTitle,
      body: s.newSales(block, count),
      pills: [
        NotePill(s.newSalesPill(count), PillTone.mint),
        NotePill(block, PillTone.sky),
      ],
      link: 'dailylah://home',
    );

/// The public holiday note that replaces "Time to go" ([title] and [body] from `holidayNote`).
RichNote holidayRichNote(S s, String title, String body) => RichNote(
      id: 20,
      kind: NoteKind.leave,
      title: title,
      body: body,
      // One pill only: a second would need a second row and cost the events two lines.
      pills: [NotePill(s.holidayPill, PillTone.mint)],
      link: _todayLink,
    );

/// "I'm on the train": one stop before [station]. Its own id (21), not the parking
/// reminder's.
RichNote rideNextNote(S s, String station) => RichNote(
      id: 21,
      title: s.rideTitle,
      body: s.rideNextStop(station),
      pills: [NotePill(s.wakeNextPill, PillTone.amber)],
      art: NoteArt.phone,
    );

/// "I'm on the train": a disruption on [line] (its code, "EWL"). Its own id (22), not the
/// Sunday digest's.
RichNote rideDisruptedNote(S s, String line) => RichNote(
      id: 22,
      title: s.rideTitle,
      body: s.rideDisrupted(s.lineName(line)),
      pills: [
        NotePill(line, PillTone.line, lineColor: mrtLineColors[line]),
        NotePill(s.disruptedPill, PillTone.red),
      ],
      link: _todayLink,
    );

// The ongoing notification while "Wake me at my stop" or "I'm on the train" watches the ride
// is posted by geolocator_android's foreground service, which takes only a title and a text.
// The app replaces its content with the pill layout by posting under the same id and channel
// (dailylah_notify `showOngoing`, only while that notification is on screen). Both are
// private constants of GeolocatorLocationService; test/logic_test.dart fails when the plugin
// version changes, so they are re-read on every upgrade.
const locationServiceNoteId = 75415;
const locationServiceChannel = 'geolocator_channel_01';
const locationServicePluginVersion = '5.3.0';

/// Metres to go, rounded so the ongoing notification is not rewritten at every fix: to 50 m
/// under 1 km (never under 50), to 0.1 km above.
String _roundedLeft(S s, double metres) =>
    s.metres(metres < 1000 ? math.max(50, (metres / 50).round() * 50).toDouble() : metres);

/// Ongoing, while Wake me at my stop watches: the bus and how far the stop is.
RichNote wakeWatchNote(S s, {required String service, required String stop, double? metresLeft}) => RichNote(
      id: locationServiceNoteId,
      title: s.wakeTitle,
      body: '${s.wakeRunning}: $stop',
      pills: [
        if (service.trim().isNotEmpty) NotePill(service, PillTone.board),
        if (metresLeft != null) NotePill(s.wakeLeft(_roundedLeft(s, metresLeft)), PillTone.amber),
      ],
    );

/// The id of the two bus alerts ([busNearNote], then [busArrivingNote], which replaces it).
const busAlertNoteId = 24;

/// A way at least this many minutes sooner is offered while waiting (trip navigation).
const betterWayMinutes = 5;

/// "Faster way" alert of trip navigation.
const betterWayNoteId = 25;

/// Trip navigation, at most once a step and only with the app in the background: a faster way
/// from where the rider waits ([rides] "70 > 854", its first bus or line [first]).
RichNote betterWayNote(S s, {required String first, required String rides, required int saved}) => RichNote(
      id: betterWayNoteId,
      title: s.betterWayTitle(rides),
      body: s.betterWayBody(saved),
      pills: [NotePill(first, PillTone.board), NotePill(s.betterWayPill(saved), PillTone.amber)],
      art: NoteArt.phone,
      link: _todayLink,
    );

/// "Lift out" alert before a trip, for a rider who needs lifts ([Favorites.needsLifts]).
const liftNoteId = 27;

/// A lift is out at [stations] (names, not empty) on the MRT way of a trip that is about to start.
/// [where]: what LTA says of it, for one station. [rides] "107 > NEL" from [start] is a way around,
/// [extra] minutes longer; without it, whether one was looked for ([searched]).
RichNote liftNote(S s,
        {required List<String> stations,
        String where = '',
        List<String> rides = const [],
        String start = '',
        int? extra,
        bool searched = true}) =>
    RichNote(
      id: liftNoteId,
      title: s.liftNoteTitle(stations),
      body: [
        if (stations.length == 1 && where.isNotEmpty) '$where.',
        rides.isNotEmpty
            ? s.liftNoteWay(rides.join(' > '), start, extra)
            : searched
                ? s.liftNoWay
                : s.liftAskStaff,
      ].join(' '),
      pills: [
        NotePill(s.liftPill, PillTone.red),
        if (rides.isNotEmpty) NotePill(rides.first, PillTone.board),
      ],
      link: _todayLink,
    );

/// Ongoing, while a bus of the running trip is watched: the bus, its minutes (or when the
/// reading is from, once it is old), and how many stops away it is; without the bus's position,
/// how far the rider is from the stop.
RichNote busWatchNote(
  S s, {
  required String service,
  required String stop,
  int? minutes,
  DateTime? staleSince,
  int? stopsAway,
  double? metresToStop,
}) =>
    RichNote(
      id: locationServiceNoteId,
      title: s.busAlertTitle,
      body: s.busAtStop(stop),
      pills: [
        NotePill(service, PillTone.board),
        if (staleSince != null)
          NotePill(s.busUpdatedPill(clockLabel(staleSince)), PillTone.amber)
        else if (minutes != null)
          NotePill(minutes <= 0 ? s.busArrivingPill : s.busMinPill(minutes), PillTone.teal)
        else
          NotePill(s.busNoTimePill, PillTone.amber),
        if (stopsAway != null)
          NotePill(s.busStopsAwayPill(stopsAway), PillTone.sky)
        else if (metresToStop != null)
          NotePill(
            metresToStop < atStopMetres ? s.busAtStopPill : s.busToStopPill(_roundedLeft(s, metresToStop)),
            PillTone.sky,
          ),
      ],
    );

/// The watched bus is [busNearMinutes] away. [load] is LTA's code ('' when not known).
RichNote busNearNote(
  S s, {
  required String service,
  required String stop,
  required String to,
  required int minutes,
  String load = '',
  bool monitored = true,
}) {
  final body = s.busAtStopTo(stop, to);
  final seats = s.loadLabel(load);
  return RichNote(
    id: busAlertNoteId,
    kind: NoteKind.bus,
    title: s.busInTitle(service, minutes),
    body: monitored ? body : s.busTimetableBody(body),
    pills: [
      NotePill(service, PillTone.board),
      NotePill(s.busMinPill(minutes), PillTone.amber),
      if (seats.isNotEmpty) NotePill(seats, PillTone.mint),
    ],
    art: NoteArt.phone,
    link: _todayLink,
  );
}

/// The watched bus is at the stop. [alight]: the stop to get off at, when known.
RichNote busArrivingNote(
  S s, {
  required String service,
  required String stop,
  required String to,
  String? alight,
  bool monitored = true,
}) {
  final body = s.busAtStopTo(stop, to);
  return RichNote(
    id: busAlertNoteId,
    kind: NoteKind.bus,
    title: s.busArrivingTitle(service),
    body: monitored ? body : s.busTimetableBody(body),
    pills: [
      NotePill(service, PillTone.board),
      NotePill(s.busArrivingPill, PillTone.amber),
      if (alight != null && alight.isNotEmpty) NotePill(s.busGetOffPill(alight), PillTone.sky),
    ],
    art: NoteArt.phone,
    link: _todayLink,
  );
}

/// Ongoing, while I'm on the train runs: the line being ridden and the stops to go.
RichNote rideWatchNote(S s, {required String station, required String? line, required int stopsLeft}) => RichNote(
      id: locationServiceNoteId,
      title: s.rideTitle,
      body: s.rideRunning(station),
      pills: [
        if (line != null) NotePill(line, PillTone.line, lineColor: mrtLineColors[line]),
        if (stopsLeft > 0) NotePill(s.stopsToGoPill(stopsLeft), PillTone.sky),
      ],
    );

/// For the digest: trips on each of the last seven days ending [now], oldest first, and what
/// those days cost (entered costs, else estimates, as History adds them up).
({int cents, List<int> tripsPerDay}) weekHabits(Habits h, DateTime now, [FareCard card = FareCard.adult]) {
  final first = dateOnly(now).subtract(const Duration(days: 6));
  final days = List<int>.filled(7, 0);
  for (final t in h.trips) {
    final i = dateOnly(t.start).difference(first).inHours ~/ 24;
    if (i >= 0 && i < 7) days[i]++;
  }
  return (cents: historySummary(historyEntries(h, since: first, card: card)).costCents, tripsPerDay: days);
}

/// Every alert with sample values (the first eight are the landing page's), for More > Alerts >
/// Show me an example.
/// Each title starts with "Example:" so a sample never reads like a real warning, and each has
/// its own id (the alert's + 100), so it never replaces a real alert still in the shade.
List<RichNote> sampleNotes(S s) => [
      for (final n in [
      rainNote(s, placeKind: 'work', f: const AreaForecast(area: 'Bishan', forecast: 'Showers', validText: '5 PM to 7 PM')),
      hazeNote(s, const AirQuality(region: 'central', psi24: 128, level: AirLevel.unhealthy)),
      leaveNote(s, const LeaveBy('36', 6, 2), usualMinutes: 38),
      mrtNote(s, [LineStatus(line: 'EWL', disrupted: true, detail: s.sampleMrtDetail)], planB: (line: 'EWL', bus: '858')),
      wakeNote(s, WakeEvent.wake, s.sampleStop),
      hawkerNote(s, s.sampleHawker, altName: s.sampleHawkerAlt, altMetres: 400),
      heatNote(s, place: s.placeLabel('school'), level: 'High', uv: 11),
      digestNote(s, s.sampleDigest, weekCents: 2460, tripsPerDay: const [3, 4, 3, 5, 4, 1, 1]),
        lightningNote(s, place: s.placeLabel('school')),
        dengueNote(s, locality: s.sampleDengue, cases: 12, placeKind: 'home'),
        parkNote(s, s.sampleBlock),
        homesNote(s, block: s.sampleBlock, count: 2),
        holidayRichNote(s, s.sampleHolidayTitle, s.sampleHolidayBody),
        rideNextNote(s, s.sampleStation),
        rideDisruptedNote(s, 'DTL'),
        lunchNote(s,
            place: s.placeLabel('work'),
            pick: LunchPick(Hawker(id: '', name: s.sampleHawkerAlt, address: '', lat: 0, lng: 0), 250, starred: true)),
        busNearNote(s, service: '197', stop: s.sampleStop, to: s.placeLabel('work'), minutes: 2, load: 'SEA'),
        betterWayNote(s, first: '70', rides: '70 > 854', saved: 8),
        homeNote(s, const LeaveBy('857', 6, 2), placeName: s.sampleCustomer),
        liftNote(s, stations: [s.sampleStation], where: s.sampleLift, rides: const ['197'], start: s.sampleStop, extra: 6),
        visitNote(
            s,
            (
              stop: 0,
              from: const Place(kind: PlaceKind.work),
              to: Place(kind: PlaceKind.other, name: s.sampleCustomer, visitAt: const TimeOfDayHM(10, 30)),
              at: DateTime(2026, 1, 5, 10, 30),
              leave: DateTime(2026, 1, 5, 9, 50),
              minutes: 40,
            ),
            DateTime(2026, 1, 5, 9, 42)),
      ])
        n.asSample(s.exampleTitle(n.title)),
    ];
