/// Background checks (every ~15 min via WorkManager): MRT, rain, hawker closures,
/// dengue, heat/lightning and watched HDB blocks, plus refreshing the home screen widget. Runs in its own isolate, so it only uses
/// plain Dart, SharedPreferences and plugins — no Riverpod.
library;

import 'dart:io';

import 'package:dailylah_notify/dailylah_notify.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:home_widget/home_widget.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmanager/workmanager.dart';

import 'api.dart';
import 'data.dart';
import 'l10n.dart';
import 'logic.dart';
import 'models.dart';
import 'notices.dart';
import 'store.dart';
import 'transit.dart';

const backgroundTask = 'dailylah-check';
const androidWidgetName = 'DailyLahWidgetProvider';

/// The same widget on the Galaxy Z Flip cover screen (Flex Window).
const androidCoverWidgetName = 'DailyLahCoverWidgetProvider';

final notifications = FlutterLocalNotificationsPlugin();

AndroidNotificationDetails _channel(S s, {StyleInformation? styleInformation}) => AndroidNotificationDetails(
      'dailylah_alerts',
      s.channelName,
      channelDescription: s.channelDesc,
      importance: Importance.high,
      priority: Priority.high,
      styleInformation: styleInformation,
    );

Future<void> initNotifications() async {
  const settings = InitializationSettings(
    android: AndroidInitializationSettings('@mipmap/ic_launcher'),
  );
  await notifications.initialize(settings: settings);
}

/// Shows an alert with its pills and picture (the dailylah_notify layout). When that cannot
/// be posted (another platform, a phone that refuses it) the same title and body go out as
/// a plain notification, so the alert is never lost.
/// Nothing for a kind of alert just ended with "Don't show this again". The plain one has no such button:
/// it is only the way out when the layout fails, and More > Alerts still switches it off.
Future<void> showNote(RichNote n, {S s = const S(), bool example = false}) async {
  final kind = n.kind;
  if (kind != null && !example) {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    if (AlertsOff(prefs).read().contains(kind)) return;
  }
  final off = kind == null
      ? null
      : AlertOff(
          key: example ? null : '${AlertsOff.prefix}${kind.name}',
          label: s.alertOffButton,
          done: example ? s.alertOffExample(s.alertName(kind)) : s.alertOffDone(s.alertName(kind)),
        );
  if (await DailylahNotify.show(n.toMap(), channelName: s.channelName, channelDescription: s.channelDesc, off: off)) {
    return;
  }
  await notifications.show(
    id: n.id,
    title: n.title,
    body: n.body,
    notificationDetails: NotificationDetails(
      android: _channel(s, styleInformation: BigTextStyleInformation(n.body)),
    ),
  );
}

/// Puts [n] (`wakeWatchNote`, `rideWatchNote`) on the location service's ongoing notification.
/// False when that notification is not showing (no ride, or not yet), which is fine: the
/// plugin's own plain one stays.
Future<bool> showOngoingNote(RichNote n) => DailylahNotify.showOngoing(
      n.toMap(),
      serviceNotificationId: locationServiceNoteId,
      serviceChannelId: locationServiceChannel,
    );

/// More > Alerts > Show me an example: posts every alert with sample values, each under
/// its own id (the alert's + 100). Asks for the notification permission first; false (and nothing
/// posted) when it is refused. Never touches `AlertLog`, so the real alerts still fire.
Future<bool> showExampleAlerts(S s) async {
  await initNotifications();
  await requestNotificationPermission();
  final android = notifications.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
  if (await android?.areNotificationsEnabled() == false) return false;
  for (final n in sampleNotes(s)) {
    await showNote(n, s: s, example: true);
  }
  return true;
}

Future<void> requestNotificationPermission() async {
  await notifications
      .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
      ?.requestNotificationsPermission();
}

Future<void> registerBackgroundWork() async {
  await Workmanager().initialize(callbackDispatcher);
  await Workmanager().registerPeriodicTask(
    backgroundTask,
    backgroundTask,
    frequency: const Duration(minutes: 15),
    constraints: Constraints(networkType: NetworkType.connected),
    existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
  );
}

@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    WidgetsFlutterBinding.ensureInitialized();
    try {
      await runChecks(DailyLahApi(), DateTime.now());
      // Marker for the release smoke test (scripts/emulator_release.sh).
      debugPrint('background check done');
    } on Object catch (e) {
      debugPrint('background check failed: $e');
    }
    return true; // never ask WorkManager to retry aggressively
  });
}

/// One background pass. Public for testing.
Future<void> runChecks(DailyLahApi api, DateTime now, {BundleRepository? bundles}) async {
  final store = FavoritesStore();
  var fav = await store.load();
  if (!fav.isSetUp) return;
  // A plan for an earlier day is dropped from the phone, also when the app is never opened.
  if (!identical(withoutStalePlan(fav, now), fav)) {
    fav = withoutStalePlan(fav, now);
    await store.save(fav);
  }
  await initNotifications();
  const s = S();
  final log = AlertLog(await SharedPreferences.getInstance());
  final day = dayKey(now);
  // Shows [n], or not (false) when it counts for the daily limit and the limit is reached. Then it is not
  // marked as sent: what still holds tomorrow (a new dengue cluster) is told tomorrow.
  Future<bool> alert(RichNote n, {bool? counted}) async {
    final counts = counted ?? n.kind?.counted ?? false;
    if (counts && !underAlertLimit(fav, log.shownOn(day))) return false;
    await showNote(n, s: s);
    if (counts) await log.countShown(day);
    return true;
  }

  final kind = cardFor(now, fav);
  final repo = bundles ?? BundleRepository();
  // Public and school holidays, loaded once for every check below.
  var off = const DaysOff();
  try {
    off = DaysOff(
      holidays: Holiday.fromBundle(await repo.load('holidays')),
      school: SchoolHoliday.fromBundle(await repo.load('school_holidays')),
    );
  } on Object catch (e) {
    debugPrint('holidays not loaded: $e');
  }

  // Each block runs on its own so one failing endpoint does not stop the rest.
  Future<void> guard(Future<void> Function() f) async {
    try {
      await f();
    } on Object catch (e) {
      debugPrint('background step failed: $e');
    }
  }

  final live = LiveCache();
  // The trip whose usual time is about now. In quiet hours the only thing to alert about; near
  // midnight it may belong to the day before or after, so the trip alerts read the card and the day
  // at [tripAt], and log under the day it leaves on (one alert, not one on each side of midnight).
  final due = dueTrip(fav, now, off);
  // Asleep after a night at work: quiet too, but not about to leave.
  final resting = fav.restQuiet && due == null && restsAfterShift(fav, now, off);
  final quiet = isQuietHour(now) || resting;
  final tripAt = due?.at ?? now;
  final tripKind = due?.kind ?? kind;
  final trip = dayEnds(tripKind, fav, tripAt, off);

  // What the home screen widget shows, gathered by the checks below.
  Map<String, dynamic>? forecastBody, trainBody, wbgtBody, lightningBody, psiBody, pm25Body;
  AreaForecast? here;
  List<LineStatus>? lineList;
  LeaveBy? bus;

  // MRT: one notification per distinct disruption text.
  await guard(() async {
    final train = await api.trainAlerts();
    await live.write('train-alerts', train);
    trainBody = train;
    lineList = lineStatuses(train, watchedLines(fav));
    final bad = lineList!.where((x) => x.disrupted).toList();
    if (!fav.mrtAlerts || bad.isEmpty || (due == null && (resting || isMrtQuietHour(now)))) return;
    // Once a day, and at night once a trip: one that leaves on the other side of midnight is not told twice,
    // and does not use up the alert of the next day.
    final text = '${bad.map((x) => '${x.line}${x.detail}').join('|').hashCode}';
    final id = 'mrt:$day:$text';
    final tripId = due == null || !quiet ? null : 'mrt:trip:${dayKey(due.leave)}:${due.kind.name}:$text';
    if (tripId != null && await log.alreadySent(tripId)) return;
    if (await log.alreadySent(id)) {
      if (tripId != null) await log.markSent(tripId);
      return;
    }
    // Plan B: a direct bus, when the disrupted line is on today's trip. Bundles only.
    ({String line, String bus})? planB;
    try {
      planB = await _planBBus(repo, fav, tripKind, tripAt, off, train, [for (final x in bad) x.line]);
    } on Object catch (e) {
      debugPrint('plan B bus not found: $e');
    }
    var names = const <String, String>{};
    try {
      final stations = await repo.load('mrt_stations');
      if (stations is List) {
        names = stationNames([for (final r in stations) MrtStation.fromBundle(r as Map<String, dynamic>)]);
      }
    } on Object catch (e) {
      debugPrint('station names not loaded: $e');
    }
    await showNote(mrtNote(s, bad, planB: planB, names: names), s: s);
    await log.markSent(id);
    if (tripId != null) await log.markSent(tripId);
  });

  // A lift out on the MRT way of a trip that starts within the hour, once a trip and only for a rider
  // who needs lifts. The whole list is asked for, so nothing about the trip is sent.
  await guard(() async {
    final near = liftTripsDue(fav, now, due, off);
    if (near.isEmpty) return;
    // On the way already ("I'm leaving"): the trip on the screen says it.
    final habits = await HabitsStore().load(fresh: true);
    bool left(Place from, Place to, DateTime leave) =>
        alreadyLeft(habits, now, TimeOfDayHM(leave.hour, leave.minute), route: dayRouteKey(s, from, to));
    final trips = [
      for (final t in near)
        if (!left(t.from, t.to, t.leave) && !await log.alreadySent(t.id)) t,
    ];
    if (trips.isEmpty) return;
    final body = await api.lifts();
    await live.write('lifts', body);
    final lifts = parseLifts(body) ?? const <LiftNotice>[];
    if (lifts.isEmpty) return;
    final stationsRaw = await repo.load('mrt_stations');
    if (stationsRaw is! List) return;
    final stations = [for (final r in stationsRaw) MrtStation.fromBundle(r as Map<String, dynamic>)];
    final routesRaw = await repo.load('bus_routes');
    final stopsRaw = await repo.load('bus_stops');
    final routes = routesRaw is Map<String, dynamic> ? BusRoutes.fromBundle(routesRaw) : BusRoutes.empty;
    final stops = [if (stopsRaw is List) for (final r in stopsRaw) BusStop.fromBundle(r as Map<String, dynamic>)];
    final out = liftStations(lifts, stations);
    for (final t in trips) {
      final hit = liftTrip(t.from, t.to,
          out: out,
          stations: stations,
          stops: stops,
          routes: routes,
          line: fav.mrtLines[mrtRouteKey(s, t.from, t.to)],
          alerts: trainBody);
      if (hit == null) continue;
      final at = [
        for (final st in stations)
          if (st.name == hit.stations.first) ...liftsAt(lifts, st.codes),
      ];
      final rides = hit.way?.rides ?? const <TransitLeg>[];
      await showNote(
          liftNote(s,
              stations: hit.stations,
              where: at.firstOrNull?.where ?? '',
              rides: [for (final r in rides) r.service!],
              start: rides.firstOrNull?.fromName ?? '',
              extra: hit.extra,
              searched: stops.isNotEmpty && routes.routes.isNotEmpty),
          s: s);
      await log.markSent(t.id);
      break; // One note at a time: the next trip is told on the next pass.
    }
  });

  // Rain: only in the hour before the usual departure, once per window.
  // Today's trip ends follow the plan for today (the office, another place, or none at home).
  final widgetFrom = dayEnds(kind, fav, now, off).from;
  await guard(() async {
    final body = await api.forecast();
    // Warm the app's cache, so opening the app shows this right away.
    await live.write('forecast', body);
    forecastBody = body;
    if (widgetFrom != null) here = forecastNear(body, widgetFrom.lat, widgetFrom.lng);
    if (!fav.rainAlerts || (quiet && due == null)) return;
    final (goAt, backAt) = commuteTimes(fav, tripAt);
    final leave = tripKind == CardKind.morning ? goAt : backAt;
    // No destination on a public holiday or day off: only the forecast at home counts.
    final checkPlaces = [trip.from, trip.to].nonNulls;
    final leaveDay = dayKey(nearestTime(now, leave));
    if (!inRainWindow(now, leave)) return;
    for (final p in checkPlaces) {
      final f = forecastNear(body, p.lat, p.lng);
      if (f == null || !f.isRainy) continue;
      final id = '$leaveDay:rain:${tripKind.name}';
      if (await log.alreadySent(id)) break;
      if (!await alert(rainNote(s, placeKind: p.kind.name, f: f))) return;
      await log.markSent(id);
      break;
    }
  });

  // Leave by: one reminder near the usual departure, for the first bus worth leaving for.
  // On a public holiday it is replaced by one holiday notification (weather, events nearby).
  await guard(() async {
    final origin = trip.from, to = trip.to;
    if (tripKind != CardKind.morning || origin == null) return;
    // The usual time to go is for the first of several stops, not for the ones after it.
    if ((dayStops(fav, tripAt)?.done ?? 0) > 0) return;
    final (goAt, _) = commuteTimes(fav, tripAt);
    if (!inLeaveWindow(now, goAt)) return;
    final id = 'leave:${dayKey(nearestTime(now, goAt))}';
    // A day the rider planned away from home (a customer visit on a holiday) keeps its leave-by;
    // working from home on a holiday is still a holiday.
    if (off.publicOn(now) != null && to == null) {
      if (!fav.leaveAlerts || quiet || await log.alreadySent('holiday:$day')) return;
      final eventsRaw = await repo.load('events');
      final note = holidayNote(s, fav, now, off,
          homeWeather: here,
          events: [
            if (eventsRaw is List)
              for (final r in eventsRaw)
                if (r is Map<String, dynamic>)
                  if (PublicEvent.fromBundle(r) case final e?) e,
          ]);
      if (note == null) return;
      // Not a reminder to leave, so it counts.
      if (!await alert(holidayRichNote(s, note.$1, note.$2), counted: true)) return;
      await log.markSent('holiday:$day');
      return;
    }
    final stops = usableStops(origin);
    if (to == null || stops.isEmpty) return;
    final route = dayRouteKey(s, origin, to);
    // No "leave now" for a rider who already tapped "I'm leaving" for this trip.
    // A failed read only loses this check (as before), never the widget's bus below.
    Future<bool> left() async {
      try {
        return alreadyLeft(await HabitsStore().load(fresh: true), now, goAt, route: route);
      } on Object {
        return false;
      }
    }

    // A place or first stop with a time has its own reminder (below), for that time.
    final timed = dayStops(fav, tripAt)?.stops.first.visitAt != null || dayVisit(fav, tripAt) != null;
    final remind = fav.leaveAlerts && !timed && !await log.alreadySent(id) && !await left();
    final routesRaw = await repo.load('bus_routes');
    final stopsRaw = await repo.load('bus_stops');
    if (routesRaw is! Map<String, dynamic> || stopsRaw is! List) return;
    final routes = BusRoutes.fromBundle(routesRaw);
    final all = [for (final r in stopsRaw) BusStop.fromBundle(r as Map<String, dynamic>)];
    final destStops = destinationStops(to, all);
    for (final st in stops) {
      final services = tripRides(routes, st, to, destStops).keys.toSet();
      if (services.isEmpty) continue;
      final etas = groupEtas(parseBusArrival(await api.busArrival(st.code), now));
      final walk = walkMinutesTo(distanceMeters(origin.lat, origin.lng, st.lat, st.lng));
      final lb = leaveBy(etas, services, walk);
      if (lb == null) continue;
      // The widget shows the first bus worth leaving for (stops are nearest first).
      if (tripAt == now) bus ??= lb;
      if (!remind || lb.leaveIn > 10) continue;
      // "Usually 38 min": the learned door-to-door time of this trip, when there is one.
      int? usual;
      if (fav.learnHabits) {
        usual = tripStats((await HabitsStore().load()).trips, route).usual;
      }
      // Read again: "I'm leaving" may have been tapped while the bus times were fetched.
      if (await left()) return;
      await showNote(leaveNote(s, lb, usualMinutes: usual), s: s);
      await log.markSent(id);
      return;
    }
  });

  // Leave for home: one note near the usual time to leave, from today's place (the office, or the
  // place picked on Today), for the first bus worth leaving for. Never from a position, never
  // from a school (it may be a child's), none when working from home or once the rider has
  // tapped "I'm leaving". None on a day with several stops: when the last one ends is not known.
  await guard(() async {
    if (dayStops(fav, tripAt) != null) return;
    final from = trip.from, to = trip.to;
    if (tripKind != CardKind.evening || from == null || to == null || !noteFromPlace(trip.spent)) return;
    final backAt = commuteTimes(fav, tripAt).$2;
    if (!fav.leaveAlerts || !inLeaveWindow(now, backAt)) return;
    final id = 'home:${dayKey(nearestTime(now, backAt))}';
    if (await log.alreadySent(id)) return;
    final route = dayRouteKey(s, from, to);
    Future<bool> left() async {
      try {
        return alreadyLeft(await HabitsStore().load(fresh: true), now, backAt, route: route);
      } on Object {
        return false;
      }
    }

    if (await left()) return;
    final routesRaw = await repo.load('bus_routes');
    final stopsRaw = await repo.load('bus_stops');
    if (routesRaw is! Map<String, dynamic> || stopsRaw is! List) return;
    final routes = BusRoutes.fromBundle(routesRaw);
    final all = [for (final r in stopsRaw) BusStop.fromBundle(r as Map<String, dynamic>)];
    final destStops = destinationStops(to, all);
    // The saved stops with a direct bus home, else nearby ones that have one (a searched place
    // has no stops of its own; a saved stop may be on the wrong side of the road).
    final stops = tripStops(usableStops(from), all, routes, from, to).stops;
    for (final st in stops) {
      final services = tripRides(routes, st, to, destStops).keys.toSet();
      if (services.isEmpty) continue;
      final etas = groupEtas(parseBusArrival(await api.busArrival(st.code), now));
      final walk = walkMinutesTo(distanceMeters(from.lat, from.lng, st.lat, st.lng));
      final lb = leaveBy(etas, services, walk);
      if (lb == null || lb.leaveIn > 10) continue;
      // Read again: "I'm leaving" may have been tapped while the bus times were fetched.
      if (await left()) return;
      await showNote(homeNote(s, lb, placeName: placeShortName(s, from)), s: s);
      await log.markSent(id);
      return;
    }
  });

  // Time to leave for a planned place or stop with a time, once for each time, from home or the stop
  // before it and never from a position. Also at night: the rider set the time. Tomorrow's plan too, for
  // one just after midnight.
  await guard(() async {
    if (!fav.leaveAlerts) return;
    final today = planDay(fav, now);
    final plans = [todayPlan(fav, now), planOn(fav, DateTime(today.year, today.month, today.day + 1))];
    // Only worth the work when one is near.
    final near = plans.expand((p) => visitsOf(s, fav, p)).any((v) =>
        now.isBefore(v.at) && now.isAfter(v.leave.subtract(const Duration(hours: 2))));
    if (!near) return;
    Habits habits;
    try {
      habits = await HabitsStore().load(fresh: true);
    } on Object {
      habits = Habits.empty;
    }
    final way = await wayMinutesFor(api, repo, fav, trainBody);
    final logs = fav.learnHabits ? habits.trips : const <TripLog>[];
    for (final v in plans.expand((p) => visitsOf(s, fav, p, logs: logs, way: way))) {
      if (!visitDue(v, now)) continue;
      final id = 'visit:${dayKey(v.at)}:${v.to.visitAt}';
      if (await log.alreadySent(id)) continue;
      if (alreadyLeft(habits, now, TimeOfDayHM(v.leave.hour, v.leave.minute), route: dayRouteKey(s, v.from, v.to))) continue;
      await showNote(visitNote(s, v, now), s: s);
      await log.markSent(id);
      return; // One note at a time: the next is told on the next pass.
    }
  });

  // Parking time is up (set with "I parked here"): once per parking.
  await guard(() async {
    final p = (await HabitsStore().load()).parked;
    if (p == null || !parkReminderDue(p, now)) return;
    final id = 'park:${p.at.toIso8601String()}';
    if (await log.alreadySent(id)) return;
    await showNote(parkNote(s, p.name), s: s);
    await log.markSent(id);
  });

  // Weekly digest: Sunday evening, once a week, only when there is something to say.
  await guard(() async {
    if (!fav.digestAlerts || resting || !inDigestWindow(now) || await log.alreadySent('digest:$day')) return;
    final hawkersRaw = await repo.load('hawkers');
    final dengueRaw = await repo.load('dengue');
    final aroundRaw = await repo.load('around');
    final habits = fav.learnHabits ? await HabitsStore().load() : null;
    final lines = weeklyDigest(
      s: s,
      fav: fav,
      now: now,
      hawkers: [if (hawkersRaw is List) for (final r in hawkersRaw) Hawker.fromBundle(r as Map<String, dynamic>)],
      dengue: [
        if (dengueRaw is Map && dengueRaw['clusters'] is List)
          for (final c in dengueRaw['clusters'] as List) DengueCluster.fromBundle(c as Map<String, dynamic>),
      ],
      projects: aroundRaw is Map<String, dynamic> ? AroundSet.fromBundle(aroundRaw).projects : const [],
      holidays: Holiday.fromBundle(await repo.load('holidays')),
    );
    if (lines.isEmpty) return;
    final week = habits == null ? null : weekHabits(habits, now, fav.fareCard);
    if (!await alert(digestNote(s, lines, weekCents: week?.cents, tripsPerDay: week?.tripsPerDay ?? const []))) return;
    await log.markSent('digest:$day');
  });

  // Leave by for custom places with a usual time (e.g. school pick-up): once per place a day.
  await guard(() async {
    if (!fav.leaveAlerts) return; // also at night: the rider set the time
    final home = fav.places[PlaceKind.home];
    final due = extrasDueNow(fav, now);
    if (home == null || due.isEmpty) return;
    final routesRaw = await repo.load('bus_routes');
    final stopsRaw = await repo.load('bus_stops');
    if (routesRaw is! Map<String, dynamic> || stopsRaw is! List) return;
    final routes = BusRoutes.fromBundle(routesRaw);
    final all = [for (final r in stopsRaw) BusStop.fromBundle(r as Map<String, dynamic>)];
    for (final i in due) {
      final to = fav.extraPlaces[i];
      final id = 'leave:${dayKey(nearestTime(now, to.go!))}:extra:$i';
      if (await log.alreadySent(id)) continue;
      final destStops = destinationStops(to, all);
      for (final st in usableStops(home)) {
        final services = tripRides(routes, st, to, destStops).keys.toSet();
        if (services.isEmpty) continue;
        final lb = leaveBy(groupEtas(parseBusArrival(await api.busArrival(st.code), now)), services,
            walkMinutesTo(distanceMeters(home.lat, home.lng, st.lat, st.lng)));
        if (lb == null || lb.leaveIn > 10) continue;
        await showNote(leaveNote(s, lb, id: 13 + i, placeName: to.name ?? ''), s: s);
        await log.markSent(id);
        break;
      }
    }
  });

  // Favourite hawker closed tomorrow: in the evening, once per hawker per day.
  await guard(() async {
    if (!fav.hawkerAlerts || fav.hawkers.isEmpty || now.hour < 18 || now.hour >= 22 || resting) return;
    final raw = await repo.load('hawkers');
    if (raw is! List) return;
    final tomorrow = dateOnly(now).add(const Duration(days: 1));
    final all = [for (final r in raw) Hawker.fromBundle(r as Map<String, dynamic>)];
    for (final h in all) {
      if (!fav.hawkers.contains(h.id) || h.closureOn(tomorrow) == null) continue;
      final id = 'hawker:$day:${h.id}';
      if (await log.alreadySent(id)) continue;
      final alt = openAlternatives(all, h, tomorrow, limit: 1);
      final note = hawkerNote(s, h.name,
          altName: alt.isEmpty ? null : alt.first.$1.name, altMetres: alt.isEmpty ? null : alt.first.$2);
      if (!await alert(note)) return;
      await log.markSent(id);
    }
  });

  // Lunch on a work or school day: once, at the time set, with an open hawker centre near there.
  // By the calendar, not by where the phone is: the app does not read the position in the background.
  await guard(() async {
    final place = lunchPlace(fav, now, off);
    if (place == null || !inLunchWindow(now, fav.lunchAt) || await log.alreadySent('lunch:$day')) return;
    final raw = await repo.load('hawkers');
    final all = [if (raw is List) for (final r in raw) Hawker.fromBundle(r as Map<String, dynamic>)];
    final f = forecastBody == null ? null : forecastNear(forecastBody!, place.lat, place.lng);
    final note = lunchNote(s,
        place: placeShortName(s, place),
        pick: lunchPick(all, fav.hawkers, place.lat, place.lng, dateOnly(now)),
        rainy: f != null && f.isRainy);
    if (!await alert(note)) return;
    await log.markSent('lunch:$day');
  });

  // New dengue cluster within 1 km of home or school: once per cluster.
  await guard(() async {
    if (!fav.dengueAlerts || quiet) return;
    final raw = await repo.load('dengue');
    final list = raw is Map ? raw['clusters'] : null;
    if (list is! List) return;
    final clusters = [for (final c in list) DengueCluster.fromBundle(c as Map<String, dynamic>)];
    for (final kindToCheck in [PlaceKind.home, if (isSchoolDay(fav, now, off)) PlaceKind.school]) {
      final p = fav.places[kindToCheck];
      if (p == null) continue;
      for (final (c, _) in dengueNear(clusters, p.lat, p.lng, km: 1)) {
        final id = 'dengue:${c.locality.hashCode}';
        if (await log.alreadySent(id)) continue;
        if (!await alert(dengueNote(s, locality: c.locality, cases: c.cases, placeKind: kindToCheck.name))) return;
        await log.markSent(id);
      }
    }
  });

  // High heat stress, haze or lightning near school (or home) during the day. Read while the rider rests
  // after a night shift too: no alert then, but the home screen widget still shows it.
  await guard(() async {
    if (!fav.heatAlerts || now.hour < 7 || now.hour >= 19) return;
    // School while there is class; otherwise home (weekends, school holidays).
    final schoolDay = isSchoolDay(fav, now, off);
    final p = (schoolDay ? fav.places[PlaceKind.school] : null) ?? fav.places[PlaceKind.home];
    if (p == null) return;
    final place = s.placeLabel(p.kind.name);
    wbgtBody = await api.weather('wbgt');
    final heat = heatStressNear(wbgtBody!, p.lat, p.lng);
    if (!resting &&
        isHighHeat(heat) &&
        underAlertLimit(fav, log.shownOn(day)) &&
        !await log.alreadySent('heat:$day')) {
      // UV for the second pill: one more public reading, only now that the alert shows.
      int? uv;
      try {
        uv = uvIndex(await api.weather('uv'));
      } on Object catch (e) {
        debugPrint('uv not loaded: $e');
      }
      if (await alert(heatNote(s, place: place, level: heat!, uv: uv))) await log.markSent('heat:$day');
    }
    psiBody = await api.weather('psi');
    pm25Body = await api.weather('pm25');
    final air = airNear(psiBody, pm25Body, p.lat, p.lng);
    if (!resting && air != null && air.level.index >= AirLevel.unhealthy.index) {
      final id = 'haze:$day:${air.level.name}';
      if (!await log.alreadySent(id) && await alert(hazeNote(s, air))) await log.markSent(id);
    }
    lightningBody = await api.weather('lightning');
    if (!resting && lightningNear(lightningBody!, p.lat, p.lng)) {
      final id = 'lightning:$day:${now.hour}';
      if (!await log.alreadySent(id) && await alert(lightningNote(s, place: place))) await log.markSent(id);
    }
  });

  // New resale transactions at watched blocks, checked once a day after 09:00.
  await guard(() async {
    if (!fav.homesAlerts || fav.watchedBlocks.isEmpty || now.hour < 9 || quiet) return;
    if (await log.alreadySent('homes:$day')) return;
    final raw = await repo.load('hdb_resale');
    if (raw is! Map<String, dynamic>) return;
    final resale = ResaleData.fromBundle(raw);
    final updated = {...fav.watchedBlocks};
    for (final e in fav.watchedBlocks.entries) {
      final n = resale.countFor(e.key);
      // Held back by the daily limit: the old count stays, so these sales are told tomorrow.
      if (n > e.value && !await alert(homesNote(s, block: e.key.replaceAll('|', ' '), count: n - e.value))) continue;
      updated[e.key] = n;
    }
    fav = fav.copyWith(watchedBlocks: updated);
    await store.save(fav);
    await log.markSent('homes:$day');
  });

  // Home screen widget: weather, MRT, today's trip, the first bus and the top alert.
  await guard(() async {
    List<T> rows<T>(Object? raw, T Function(Map<String, dynamic>) f) =>
        [if (raw is List) for (final r in raw) f(r as Map<String, dynamic>)];
    final dengueRaw = await repo.load('dengue');
    final alerts = todayAlerts(
      fav: fav,
      now: now,
      s: s,
      forecast: forecastBody,
      trainAlerts: trainBody,
      hawkers: rows(await repo.load('hawkers'), Hawker.fromBundle),
      dengue: rows(dengueRaw is Map ? dengueRaw['clusters'] : null, DengueCluster.fromBundle),
      wbgt: wbgtBody,
      lightning: lightningBody,
      psi: psiBody,
      pm25: pm25Body,
      off: off,
    );
    await updateWidget(widgetData(
      s: s,
      fav: fav,
      now: now,
      here: here,
      lines: lineList,
      alerts: alerts,
      bus: bus,
      busChecked: true,
      off: off,
    ));
  });
}

/// Minutes by the best way with bus and MRT, worked out on the phone the way Today does it (`tripWaysProvider`):
/// null for a walk, or without the bundles. Only a rider who needs lifts has them asked for.
Future<WayMinutes?> wayMinutesFor(DailyLahApi api, BundleRepository repo, Favorites fav, Map<String, dynamic>? trains) async {
  try {
    final stopsRaw = await repo.load('bus_stops');
    final routesRaw = await repo.load('bus_routes');
    final stationsRaw = await repo.load('mrt_stations');
    if (stopsRaw is! List || routesRaw is! Map<String, dynamic> || stationsRaw is! List) return null;
    final stations = [for (final r in stationsRaw) MrtStation.fromBundle(r as Map<String, dynamic>)];
    final net = TransitNet.build(
        [for (final r in stopsRaw) BusStop.fromBundle(r as Map<String, dynamic>)], BusRoutes.fromBundle(routesRaw), stations);
    var out = const <String>{};
    if (fav.needsLifts) {
      try {
        out = liftStations(parseLifts(await api.lifts()) ?? const [], stations);
      } on Object catch (e) {
        debugPrint('lifts not loaded: $e');
      }
    }
    return (from, to) {
      if (distanceMeters(from.lat, from.lng, to.lat, to.lng) < walkInsteadMetres) return null;
      final ways = waysFor(transitOptions(net, from, to), out, () => transitOptions(net, from, to, avoid: out));
      return withoutDisrupted(ways, trains).firstOrNull?.minutes;
    };
  } on Object catch (e) {
    debugPrint('ways not worked out: $e');
    return null;
  }
}

/// The first direct bus of today's trip when a disrupted line is on its MRT route
/// (`planBBus`), from the bundles; null when there is no trip today.
Future<({String line, String bus})?> _planBBus(BundleRepository repo, Favorites fav, CardKind kind, DateTime now,
    DaysOff off, Map<String, dynamic> trainAlerts, List<String> disruptedLines) async {
  final (:from, :to, spent: _) = dayEnds(kind, fav, now, off);
  if (from == null || to == null) return null;
  final stationsRaw = await repo.load('mrt_stations');
  final routesRaw = await repo.load('bus_routes');
  final stopsRaw = await repo.load('bus_stops');
  if (stationsRaw is! List || routesRaw is! Map<String, dynamic> || stopsRaw is! List) return null;
  final plan = mrtPlan([for (final r in stationsRaw) MrtStation.fromBundle(r as Map<String, dynamic>)], from, to);
  final routes = BusRoutes.fromBundle(routesRaw);
  final destStops = destinationStops(to, [for (final r in stopsRaw) BusStop.fromBundle(r as Map<String, dynamic>)]);
  return planBBus(
    plan: plan,
    alerts: trainAlerts,
    directServices: [for (final st in usableStops(from)) ...tripRides(routes, st, to, destStops).keys],
    disruptedLines: disruptedLines,
  );
}

Map<String, String>? _lastWidget;
DateTime? _lastWidgetAt;

/// Saves [data] (keys from `widgetData`) for the home screen widget and redraws it.
/// The same content within 10 minutes is skipped, so the app can call this on every rebuild.
Future<void> updateWidget(Map<String, String> data) async {
  final content = {...data}..remove('dl_updated');
  final now = DateTime.now();
  if (_lastWidget != null &&
      _lastWidgetAt != null &&
      now.difference(_lastWidgetAt!) < const Duration(minutes: 10) &&
      _sameMap(_lastWidget!, content)) {
    return;
  }
  try {
    for (final e in data.entries) {
      await HomeWidget.saveWidgetData<String>(e.key, e.value);
    }
    await HomeWidget.updateWidget(androidName: androidWidgetName);
    await HomeWidget.updateWidget(androidName: androidCoverWidgetName);
    _lastWidget = content;
    _lastWidgetAt = now;
  } on Object catch (e) {
    // No widget support (tests, iOS without an extension): nothing to update.
    debugPrint('widget update skipped: $e');
  }
}

/// Forgets the last widget update, so the next one is always written (tests).
@visibleForTesting
void resetWidgetCache() {
  _lastWidget = null;
  _lastWidgetAt = null;
}

bool _sameMap(Map<String, String> a, Map<String, String> b) =>
    a.length == b.length && a.entries.every((e) => b[e.key] == e.value);

/// Taps on the home screen widget, as the tab to open (dailylah://today, nearby, home).
/// Nothing under `flutter test`, where no plugin answers the channel.
Stream<(int, String?)> widgetTabTaps() async* {
  if (Platform.environment.containsKey('FLUTTER_TEST')) return;
  (int, String?)? target(Uri? uri) => switch (tabForWidgetUri(uri)) {
        final int tab => (tab, nearbySectionForUri(uri)),
        null => null,
      };
  try {
    if (target(await HomeWidget.initiallyLaunchedFromHomeWidget()) case final t?) yield t;
  } on Object catch (e) {
    debugPrint('widget launch check skipped: $e');
  }
  yield* HomeWidget.widgetClicked.map(target).where((t) => t != null).cast<(int, String?)>();
}
