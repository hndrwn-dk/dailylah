import 'dart:async';

import 'package:dio/dio.dart' show DioException, DioExceptionType;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'data.dart';
import 'export.dart';
import 'l10n.dart';
import 'last_ride.dart';
import 'logic.dart';
import 'models.dart';
import 'notices.dart';
import 'special_day.dart';
import 'store.dart';
import 'transit.dart';
import 'walk.dart';

/// Riverpod 3 retries failed providers on its own (up to 10 times). The app keeps its own retry
/// rules instead (`_live`: once at once, then every `liveRetryEvery`), so every ProviderScope and
/// ProviderContainer is created with `retry: noRetry`.
Duration? noRetry(int retryCount, Object error) => null;

final apiProvider = Provider((ref) => DailyLahApi());
final oneMapProvider = Provider((ref) => OneMapApi());
final placesProvider = Provider((ref) => PlacesApi());
final mapsLinksProvider = Provider((ref) => MapsLinks());
final bundleRepoProvider = Provider((ref) => BundleRepository());
final busStopRepoProvider = Provider((ref) => BusStopRepository.fromBundles(ref.watch(bundleRepoProvider)));
final favoritesStoreProvider = Provider((ref) => FavoritesStore());

/// Loaded once in main() and injected with overrideWithValue.
final initialFavoritesProvider = Provider<Favorites>((ref) => const Favorites());

class FavoritesNotifier extends Notifier<Favorites> {
  @override
  Favorites build() => ref.watch(initialFavoritesProvider);

  Future<void> update(Favorites Function(Favorites) change) async {
    // A plan for an earlier day goes with the next save: it is kept only until its day is over.
    state = withoutStalePlan(change(state), ref.read(clockProvider).value ?? DateTime.now());
    await ref.read(favoritesStoreProvider).save(state);
  }

  /// Switches off the kinds of alert the rider ended with "Don't show this again" on a notification.
  Future<void> takeAlertsOff() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final marks = AlertsOff(prefs);
    final off = marks.read();
    if (off.isEmpty) return;
    await update((f) => withAlertsOff(f, off));
    await marks.clear(off);
  }

  Future<void> setPlace(Place place) =>
      update((f) => f.copyWith(places: {...f.places, place.kind: place}));

  Future<void> removePlace(PlaceKind kind) =>
      update((f) => f.copyWith(places: {...f.places}..remove(kind)));

  /// The plan for its day, picked on Today.
  Future<void> setDayPlan(DayPlan plan) => update((f) => f.copyWith(dayPlan: plan));

  /// Adds [shift], or takes the place of the one with its id.
  Future<void> setShift(Shift shift) => update((f) {
        final known = f.shifts.any((x) => x.id == shift.id);
        if (!known && f.shifts.length >= Favorites.maxShifts) return f;
        return f.copyWith(
            shifts: known ? [for (final x in f.shifts) x.id == shift.id ? shift : x] : [...f.shifts, shift]);
      });

  /// Days planned for it, or that are its in the pattern, go back to the usual day.
  Future<void> removeShift(int id) => update((f) => f.copyWith(
        shifts: [for (final x in f.shifts) if (x.id != id) x],
        dayPlans: [for (final p in f.dayPlans) if (p.shift != id) p],
        pattern: f.shifts.any((x) => x.id != id) ? f.pattern.without(id) : const ShiftPattern(),
      ));

  /// The round of shifts that repeats; one without days takes it away.
  Future<void> setPattern(ShiftPattern pattern) => update((f) => f.copyWith(pattern: pattern));

  /// Back to the usual [day] (a date).
  Future<void> clearDayPlan(DateTime day) =>
      update((f) => f.copyWith(dayPlans: [for (final p in f.dayPlans) if (p.day != day) p]));

  /// [done] of today's stops are finished ("Done at ...", or back one). The number is given, not
  /// added, so a double tap never skips a stop.
  Future<void> setStopsDone(int done) =>
      update((f) => switch (dayStops(f, ref.read(clockProvider).value ?? DateTime.now())) {
            final p? => f.copyWith(dayPlan: p.withDone(done)),
            null => f,
          });

  /// Remembers the line picked for a trip; null goes back to the usual route.
  Future<void> setMrtLine(String routeKey, String? line) => update((f) {
        final m = {...f.mrtLines}..remove(routeKey);
        if (line != null) {
          while (m.length >= Favorites.maxMrtLines) {
            m.remove(m.keys.first);
          }
          m[routeKey] = line;
        }
        return f.copyWith(mrtLines: m);
      });

  Future<void> toggleLine(String line) => update((f) {
        final lines = {...f.lines};
        if (!lines.remove(line)) lines.add(line);
        return f.copyWith(lines: lines);
      });

  Future<void> toggleHawker(String id) => update((f) {
        final s = {...f.hawkers};
        if (!s.remove(id)) s.add(id);
        return f.copyWith(hawkers: s);
      });

  Future<void> toggleHalal(String id) => update((f) {
        final s = {...f.halalPlaces};
        // Drop an older position-only id for this spot (it starred every place there).
        final legacy = id.split('|').first;
        if (legacy != id) s.remove(legacy);
        if (!s.remove(id)) s.add(id);
        return f.copyWith(halalPlaces: s);
      });

  Future<void> toggleCarpark(String id) => update((f) {
        final s = {...f.carparks};
        if (!s.remove(id)) s.add(id);
        return f.copyWith(carparks: s);
      });

  /// Starts watching with the current transaction count so only new sales notify.
  Future<void> toggleWatch(String key, int currentCount) => update((f) {
        final m = {...f.watchedBlocks};
        if (m.remove(key) == null) m[key] = currentCount;
        return f.copyWith(watchedBlocks: m);
      });

  Future<void> addExtra(Place p) => update((f) => f.extraPlaces.length >= Favorites.maxExtraPlaces
      ? f
      : f.copyWith(extraPlaces: [...f.extraPlaces, p]));

  Future<void> setExtra(int i, Place p) => update((f) => f.copyWith(
        extraPlaces: [for (var j = 0; j < f.extraPlaces.length; j++) j == i ? p : f.extraPlaces[j]],
      ));

  Future<void> removeExtra(int i) =>
      update((f) => f.copyWith(extraPlaces: [...f.extraPlaces]..removeAt(i)));

  /// Replace one stop of a place (by trip key: "home", "work", "school" or "extra:<i>").
  Future<void> replaceStop(String key, String oldCode, BusStop stop) => update((f) {
        List<BusStop> swap(List<BusStop> stops) => [
              for (final x in stops)
                if (x.code == oldCode) stop else x,
            ];
        if (key.startsWith('extra:')) {
          final i = int.parse(key.substring(6));
          final list = [...f.extraPlaces];
          list[i] = list[i].copyWith(stops: swap(list[i].stops));
          return f.copyWith(extraPlaces: list);
        }
        final kind = PlaceKind.values.byName(key);
        final p = f.places[kind];
        if (p == null) return f;
        return f.copyWith(places: {...f.places, kind: p.copyWith(stops: swap(p.stops))});
      });

  /// Saves a suggested stop as the first stop of a place (keeps up to 3).
  Future<void> useStop(String key, BusStop stop) => update((f) {
        List<BusStop> put(List<BusStop> stops) => [stop, ...stops.where((x) => x.code != stop.code)].take(3).toList();
        if (key.startsWith('extra:')) {
          final i = int.parse(key.substring(6));
          final list = [...f.extraPlaces];
          list[i] = list[i].copyWith(stops: put(list[i].stops));
          return f.copyWith(extraPlaces: list);
        }
        final kind = PlaceKind.values.byName(key);
        final p = f.places[kind];
        if (p == null) return f;
        return f.copyWith(places: {...f.places, kind: p.copyWith(stops: put(p.stops))});
      });

  Future<void> toggleCompare(String key) => update((f) {
        final l = [...f.compareBlocks];
        if (!l.remove(key)) {
          l.add(key);
          if (l.length > maxCompareBlocks) l.removeAt(0);
        }
        return f.copyWith(compareBlocks: l);
      });

  /// Adds [key] to the comparison when there is room and it is not in it yet.
  Future<void> addCompare(String key) => update((f) => f.compareBlocks.contains(key) ||
          f.compareBlocks.length >= maxCompareBlocks
      ? f
      : f.copyWith(compareBlocks: [...f.compareBlocks, key]));

  /// A block page was opened: it goes first in the recently viewed blocks.
  Future<void> sawBlock(String key) => update((f) => f.recentBlocks.isNotEmpty && f.recentBlocks.first == key
      ? f
      : f.copyWith(recentBlocks: withRecentBlock(f.recentBlocks, key, max: Favorites.maxRecentBlocks)));
}

final favoritesProvider = NotifierProvider<FavoritesNotifier, Favorites>(FavoritesNotifier.new);

/// Parked car, logged trips and meals. On this phone only (SharedPreferences).
class HabitsNotifier extends Notifier<Habits> {
  final _store = HabitsStore();

  @override
  Habits build() {
    Future(() async {
      final h = await _store.load();
      state = h;
    });
    return Habits.empty;
  }

  Future<void> _set(Habits h) async {
    state = h;
    await _store.save(h);
  }

  Future<void> park(ParkedCar p) => _set(state.copyWith(parked: p));

  /// Car picked up: the parking goes to History (when it lasted a few minutes or more).
  Future<void> clearParked([DateTime? now]) {
    final p = state.parked;
    final end = now ?? DateTime.now();
    final m = p == null ? null : parkMinutes(p.at, end);
    final parkings = [
      ...state.parkings,
      if (p != null && m != null) ParkLog(name: p.name, start: p.at, minutes: m, hdb: p.hdb, central: p.central),
    ];
    return _set(state.copyWith(
      clearParked: true,
      parkings: parkings.length > Habits.maxParkings ? parkings.sublist(parkings.length - Habits.maxParkings) : parkings,
    ));
  }

  /// [to], [stop] and [bus]: where a bus trip goes, the stop it starts at and the bus watched
  /// there, kept until the trip ends so its board can be shown again (never the phone's position).
  Future<void> startTrip(
    String route,
    DateTime now, {
    bool rainy = false,
    String? mode,
    double? km,
    Place? to,
    String? stop,
    String? bus,
    bool train = false,
    EarlyFare? early,
    List<TripStep> steps = const [],
  }) =>
      // A trip started over another one must not keep the earlier trip's destination or bus.
      _set(state.copyWith(clearTrip: true).copyWith(
          tripRoute: route,
          tripStart: now,
          tripRainy: rainy,
          tripMode: mode,
          tripKm: km,
          tripTo: to,
          tripStop: stop,
          tripTrain: train,
          tripEarly: early,
          tripSteps: steps,
          tripStepIndex: 0,
          tripStepAt: steps.isEmpty ? null : now,
          tripBus: bus == null || bus.isEmpty ? null : bus));

  /// "I'm on the train" on a trip already running: the early fare its train gets.
  Future<void> setTripEarly(EarlyFare early) async {
    if (state.tripStart != null) await _set(state.copyWith(tripEarly: early));
  }

  /// The rest of the running trip goes another way: [steps] from its first step, since [at].
  Future<void> replaceTripSteps(List<TripStep> steps, int index, DateTime at) async {
    if (state.tripStart == null || steps.isEmpty) return;
    await _set(state.copyWith(tripSteps: steps, tripStepIndex: index.clamp(0, steps.length - 1), tripStepAt: at,
        // Another way may not start with the train the early fare was for.
        clearTripEarly: steps.where((x) => x.isRide).firstOrNull?.kind != StepKind.mrt));
  }

  /// The rider is on step [i] of the running trip since [at].
  Future<void> setTripStep(int i, DateTime at) async {
    if (state.tripStart == null || i < 0 || i >= state.tripSteps.length) return;
    await _set(state.copyWith(tripStepIndex: i, tripStepAt: at));
  }

  /// The bus watched on the running trip changed ([bus] null: none is watched now).
  Future<void> setTripBus(String stop, String? bus) async {
    if (state.tripStart == null) return;
    await _set(bus == null || bus.isEmpty
        ? state.copyWith(tripStop: stop, clearTripBus: true)
        : state.copyWith(tripStop: stop, tripBus: bus));
  }

  /// The phone was found at the saved place [at]: a running trip that ends there is over.
  Future<void> arrivedAt(PlaceKind at, DateTime now) async {
    final route = state.tripRoute;
    if (state.tripStart == null || route == null || tripRouteEnds(route)?.$2 != at.name) return;
    await _endAtDestination(now);
  }

  /// The phone was found at the running trip's destination ([Habits.tripTo]: a place picked in
  /// the planner too, not only Home, Work or School): Arrived was forgotten, the trip is over.
  Future<void> arrivedNear(double lat, double lng, DateTime now) async {
    if (state.tripStart == null || !atTripEnd(state.tripTo, lat, lng)) return;
    await _endAtDestination(now);
  }

  /// Ends a trip found over at its destination: with its time when that can be trusted
  /// ([arrivalLogMinutes]); otherwise the app was opened long after arriving, so it is kept
  /// without a time ([TripLog.timed]).
  Future<void> _endAtDestination(DateTime now) async {
    final start = state.tripStart!;
    final usual = arrivalUsualMinutes(state.trips, state.tripRoute!, mode: state.tripMode, km: state.tripKm);
    if (arrivalLogMinutes(start, now, usual) == null) {
      await finishTrip(now, timed: false);
    } else {
      await finishTrip(now);
    }
  }

  /// Stops timing the running trip without logging it.
  Future<void> cancelTrip() => _set(state.copyWith(clearTrip: true));

  /// Puts History back as it was (Undo after a delete).
  Future<void> restore(Habits h) => _set(h);

  /// Sets (or clears, with null) the cost of a trip or parking on History.
  Future<void> setCost(HistoryEntry e, int? cents) => _set(switch (e.source) {
        final TripLog t => state.copyWith(trips: [for (final x in state.trips) identical(x, t) ? t.withCost(cents) : x]),
        final ParkLog p =>
          state.copyWith(parkings: [for (final x in state.parkings) identical(x, p) ? p.withCost(cents) : x]),
        _ => state,
      });

  /// Puts [edited] in place of the logged meal [m] (History: when it was eaten, what it cost).
  Future<void> editMeal(MealLog m, MealLog edited) =>
      _set(state.copyWith(meals: [for (final x in state.meals) identical(x, m) ? edited : x]));

  /// Removes several History entries at once (e.g. all meals shown).
  Future<void> forgetAll(Iterable<HistoryEntry> entries) {
    final drop = {for (final e in entries) e.source};
    return _set(state.copyWith(
      trips: [for (final t in state.trips) if (!drop.contains(t)) t],
      parkings: [for (final p in state.parkings) if (!drop.contains(p)) p],
      meals: [for (final m in state.meals) if (!drop.contains(m)) m],
    ));
  }

  /// Removes one History entry the user deleted.
  Future<void> forget(HistoryEntry e) => _set(switch (e.kind) {
        HistoryKind.trip => state.copyWith(trips: [...state.trips]..remove(e.source)),
        HistoryKind.parking => state.copyWith(parkings: [...state.parkings]..remove(e.source)),
        HistoryKind.meal => state.copyWith(meals: [...state.meals]..remove(e.source)),
      });

  /// Finishes the running trip and says what became of it ([TripEnd]). A trip of under 3 minutes
  /// is not kept (a test tap). One that ran over [tripMinutes]' limit, or ended with [timed]
  /// false, is kept without a time: Arrived was forgotten.
  Future<TripEnd> finishTrip(DateTime now, {bool timed = true}) async {
    final start = state.tripStart;
    final route = state.tripRoute;
    if (start == null || route == null) return (kept: false, minutes: null);
    final m = timed ? tripMinutes(start, now) : null;
    final keep = m != null || now.difference(start).inMinutes >= 3;
    final trips = [
      ...state.trips,
      if (keep)
        TripLog(
          route: route,
          start: start,
          minutes: m ?? 0,
          timed: m != null,
          rainy: state.tripRainy,
          mode: state.tripMode,
          km: state.tripKm,
          early: state.tripEarly,
        ),
    ];
    await _set(state.copyWith(
      trips: trips.length > Habits.maxTrips ? trips.sublist(trips.length - Habits.maxTrips) : trips,
      clearTrip: true,
    ));
    return (kept: keep, minutes: m);
  }

  /// Logs a meal at a hawker centre ([hawkerId]) or, with [name], at another food place, with
  /// what it cost when the user picked a price. A meal logged now replaces one tapped at the
  /// same place in the last 30 minutes (`addMeal`); a [backdated] one, with a day and time the user picked, is
  /// only added, so it never removes another meal of that day.
  Future<void> ateAt(String hawkerId, DateTime now, {String? name, int? priceCents, bool backdated = false}) {
    final m = MealLog(hawkerId: hawkerId, at: now, name: name, priceCents: priceCents);
    final meals = backdated ? [...state.meals, m] : addMeal(state.meals, m);
    return _set(state.copyWith(meals: meals.length > Habits.maxMeals ? meals.sublist(meals.length - Habits.maxMeals) : meals));
  }

  /// Deletes everything in [Habits] from memory and from the phone's storage: logged trips,
  /// parkings and meals with their costs, the parked car and a trip being timed.
  Future<void> clearAll() async {
    state = Habits.empty;
    await _store.clear();
    await clearExports();
  }
}

final habitsProvider = NotifierProvider<HabitsNotifier, Habits>(HabitsNotifier.new);

final eventsProvider = FutureProvider<List<PublicEvent>>((ref) async {
  final raw = await ref.watch(bundleRepoProvider).load('events');
  return [
    if (raw is List)
      for (final r in raw)
        if (r is Map<String, dynamic>)
          if (PublicEvent.fromBundle(r) case final e?) e,
  ];
});

final schoolHolidaysProvider = FutureProvider<List<SchoolHoliday>>((ref) async =>
    SchoolHoliday.fromBundle(await ref.watch(bundleRepoProvider).load('school_holidays')));

/// MOM public holidays (holidays.json bundle, observed days included).
final holidaysProvider = FutureProvider<List<Holiday>>((ref) async =>
    Holiday.fromBundle(await ref.watch(bundleRepoProvider).load('holidays')));

/// What people wrote about special days (special_days.json); empty while the file is not there or does not read.
final specialDaysProvider = FutureProvider<List<SpecialDay>>((ref) async =>
    SpecialDay.fromBundle(await ref.watch(bundleRepoProvider).load('special_days')));

/// The special day cards of now, the one to show first.
final specialCardsProvider = Provider<List<SpecialCard>>((ref) => specialCards(
      ref.watch(holidaysProvider).value ?? const [],
      ref.watch(specialDaysProvider).value ?? const [],
      ref.watch(clockProvider).value ?? DateTime.now(),
    ));

/// Public and school holidays together: which work and school trips are off today.
final daysOffProvider = Provider<DaysOff>((ref) => DaysOff(
      holidays: ref.watch(holidaysProvider).value ?? const [],
      school: ref.watch(schoolHolidaysProvider).value ?? const [],
    ));


final stringsProvider = Provider<S>((ref) => const S());

/// Version of a release build (--dart-define=APP_VERSION, set by CI and the build scripts), or ''
/// for `flutter run` and tests, which therefore never show the "What's new" card unless a test
/// overrides this.
final releaseVersionProvider = Provider<String>((ref) => const String.fromEnvironment('APP_VERSION'));

// ---------------------------------------------------------------- static bundles

Future<List<T>> _list<T>(Ref ref, String name, T Function(Map<String, dynamic>) parse) async {
  final raw = await ref.watch(bundleRepoProvider).load(name);
  if (raw is! List) return const [];
  return [for (final r in raw) parse(r as Map<String, dynamic>)];
}

Future<Map<String, dynamic>?> _map(Ref ref, String name) async {
  final raw = await ref.watch(bundleRepoProvider).load(name);
  return raw is Map<String, dynamic> ? raw : null;
}

final busStopsProvider = FutureProvider<List<BusStop>>(
  (ref) => ref.watch(busStopRepoProvider).load(),
);

/// Bus stops by code (for placing a live bus on its route), empty until loaded.
final busStopsByCodeProvider = Provider<Map<String, BusStop>>((ref) => {
      for (final s in ref.watch(busStopsProvider).value ?? const <BusStop>[]) s.code: s,
    });

final hawkersProvider = FutureProvider<List<Hawker>>((ref) => _list(ref, 'hawkers', Hawker.fromBundle));

final dengueProvider = FutureProvider<List<DengueCluster>>((ref) async {
  final m = await _map(ref, 'dengue');
  final rows = m?['clusters'];
  if (rows is! List) return const [];
  return [for (final r in rows) DengueCluster.fromBundle(r as Map<String, dynamic>)];
});

final poisProvider = FutureProvider<PoiSet>((ref) async {
  final m = await _map(ref, 'poi');
  return m == null ? PoiSet.empty : PoiSet.fromBundle(m);
});

final carparkInfoProvider = FutureProvider<List<Carpark>>((ref) => _list(ref, 'carparks', Carpark.fromBundle));

final hdbBlocksProvider = FutureProvider<List<HdbBlock>>((ref) => _list(ref, 'hdb_blocks', HdbBlock.fromBundle));

final resaleProvider = FutureProvider<ResaleData>((ref) async {
  final m = await _map(ref, 'hdb_resale');
  return m == null ? ResaleData.empty : ResaleData.fromBundle(m);
});

final rentProvider = FutureProvider<RentData>((ref) async {
  final m = await _map(ref, 'hdb_rent');
  return m == null ? RentData.empty : RentData.fromBundle(m);
});

/// HDB towns by commute and price (the where-to-live bundle, also used by dailylah.sg/where-to-live).
final whereToLiveProvider = FutureProvider<WhereToLive>((ref) async {
  final m = await _map(ref, 'where-to-live');
  return m == null ? WhereToLive.empty : WhereToLive.fromBundle(m);
});

final busRoutesProvider = FutureProvider<BusRoutes>((ref) async {
  final m = await _map(ref, 'bus_routes');
  return m == null ? BusRoutes.empty : BusRoutes.fromBundle(m);
});

/// First and last bus per service and stop; empty until loaded.
final busTimesProvider = FutureProvider<BusTimes>((ref) async {
  final m = await _map(ref, 'bus_times');
  return m == null ? BusTimes.empty : BusTimes(m);
});

/// The late and early trains of the next days; empty until loaded.
final trainTimesProvider = FutureProvider<TrainTimes>((ref) async {
  final m = await _map(ref, 'train_times');
  return m == null ? TrainTimes.empty : TrainTimes.fromBundle(m);
});

/// The bus, MRT and walk network for options with changes, built once from the three bundles
/// (about 40 ms on a desktop, once per app run, and only when a Bus/MRT trip asks for options).
final transitNetProvider = FutureProvider<TransitNet>((ref) async {
  final stops = await ref.watch(busStopsProvider.future);
  final routes = await ref.watch(busRoutesProvider.future);
  final stations = await ref.watch(mrtStationsProvider.future);
  return TransitNet.build(stops, routes, stations);
});

/// Up to 3 bus, MRT and walk options between two points (from lat, lng, to lat, lng), worked
/// out on the phone; empty while the network loads.
final transitOptionsProvider =
    Provider.autoDispose.family<List<TransitOption>, (double, double, double, double)>((ref, ends) {
  final net = ref.watch(transitNetProvider).value;
  if (net == null) return const [];
  final (fromLat, fromLng, toLat, toLng) = ends;
  return transitOptions(net, Place(kind: PlaceKind.other, addrLat: fromLat, addrLng: fromLng),
      Place(kind: PlaceKind.other, addrLat: toLat, addrLng: toLng));
});

/// The ways with changes shown for a trip: [transitOptionsProvider] without those over an MRT line
/// that is disrupted now. The card and I'm leaving read the same list.
///
/// For a rider who needs lifts, with a lift out on one of them: the ways without such a station first.
final tripWaysProvider =
    Provider.autoDispose.family<List<TransitOption>, (double, double, double, double)>((ref, ends) {
  return withoutDisrupted(ref.watch(plannedWaysProvider(ends)), ref.watch(trainAlertsProvider).value);
});

/// The same ways for another day: a disruption now says nothing about then.
final plannedWaysProvider =
    Provider.autoDispose.family<List<TransitOption>, (double, double, double, double)>((ref, ends) => waysFor(
        ref.watch(transitOptionsProvider(ends)),
        ref.watch(liftStationsProvider),
        () => ref.watch(liftFreeWaysProvider(ends))));

/// Minutes on the way by the best of the ways shown for a trip, for `visitsOf`; [today]: without the lines
/// disrupted now. Null for a short trip (a walk), and while the bus and MRT data loads. The ways are
/// watched with [watch], so what asks is built again when they change.
WayMinutes wayMinutesWith(T Function<T>(ProviderListenable<T>) watch, {required bool today}) => (from, to) {
      if (distanceMeters(from.lat, from.lng, to.lat, to.lng) < walkInsteadMetres) return null;
      final ends = (from.lat, from.lng, to.lat, to.lng);
      return watch(today ? tripWaysProvider(ends) : plannedWaysProvider(ends)).firstOrNull?.minutes;
    };

/// OneMap's walking route between two points ([WalkStart] to the place), null when it knows none. Asked
/// only while the walk guide is open; both points are rounded, and neither is the phone's position.
final walkRouteProvider =
    FutureProvider.autoDispose.family<WalkRoute?, (double, double, double, double)>((ref, ends) async {
  final (fromLat, fromLng, toLat, toLng) = ends;
  return parseWalk(await ref.watch(apiProvider)
      .walk(extrasCoord(fromLat), extrasCoord(fromLng), extrasCoord(toLat), extrasCoord(toLng)));
});

/// The stations (names) with a lift out, for a rider who needs lifts; empty for others, and while the
/// lifts are not known.
final liftStationsProvider = Provider.autoDispose<Set<String>>((ref) {
  if (!ref.watch(favoritesProvider.select((f) => f.needsLifts))) return const {};
  return liftStations(
      ref.watch(liftsProvider) ?? const [], ref.watch(mrtStationsProvider).value ?? const []);
});

/// [transitOptionsProvider] without the stations that have a lift out.
final liftFreeWaysProvider =
    Provider.autoDispose.family<List<TransitOption>, (double, double, double, double)>((ref, ends) {
  final net = ref.watch(transitNetProvider).value;
  if (net == null) return const [];
  final (fromLat, fromLng, toLat, toLng) = ends;
  return transitOptions(net, Place(kind: PlaceKind.other, addrLat: fromLat, addrLng: fromLng),
      Place(kind: PlaceKind.other, addrLat: toLat, addrLng: toLng),
      avoid: ref.watch(liftStationsProvider));
});

/// Which way with changes is open on a trip's card (by its two ends), kept by the way's
/// signature ("966>857") so I'm leaving follows it even when the list changed meanwhile; null:
/// the first way.
final openWayProvider = StateProvider.family<String?, (double, double, double, double)>((ref, ends) => null);

/// The start stop picked with Change stop on a trip's card (by its two ends), a stop code; null:
/// the stops [tripStops] picks. Memory only: a new position (other ends) starts afresh.
final tripStopPickProvider = StateProvider.family<String?, (double, double, double, double)>((ref, ends) => null);

/// The way that is open among [ways]: the one with [signature], else the first.
int openWayIndex(List<TransitOption> ways, String? signature) {
  final i = signature == null ? -1 : ways.indexWhere((o) => o.signature == signature);
  return i < 0 ? 0 : i;
}

/// Private homes (URA transactions and rentals).
final privateHomesProvider =
    FutureProvider<List<PrivateProject>>((ref) => _list(ref, 'private_homes', PrivateProject.fromBundle));

/// Section shown on the Home tab ("home", "works", "schools" ...).
final homeSectionProvider = StateProvider<String>((ref) => 'home');

/// Which Nearby section is shown: bus, eat, park, taxi, prayer or help.
final nearbySectionProvider = StateProvider<String>((ref) => 'bus');

/// Halal places listed on Muslim.sg (opt-in feature).
final halalProvider = FutureProvider<List<EPoint>>((ref) => _list(ref, 'halal', EPoint.fromBundle));

/// EV charging locations (ev.json, daily from LTA).
/// Public toilets for "Need a toilet?" (the `toilets` bundle); empty until the data run makes it.
final toiletsProvider = FutureProvider<List<Toilet>>((ref) => _list(ref, 'toilets', Toilet.fromBundle));

/// The best toilets near a point (Nearby > Toilets), computed on the phone.
final toiletsNearProvider = Provider.autoDispose.family<List<(Toilet, double)>?, (double, double)>((ref, at) {
  final all = ref.watch(toiletsProvider).value;
  return all == null ? null : toiletsNear(all, at.$1, at.$2, limit: 12);
});

final evSitesProvider = FutureProvider<List<EvSite>>((ref) => _list(ref, 'ev', EvSite.fromBundle));

/// Live EV chargers at one postal code, asked only while a list showing it is on screen.
final evLiveProvider = FutureProvider.autoDispose.family<List<EvLive>, String>(
  (ref, postal) async => EvLive.fromApi(await ref.watch(apiProvider).ev(postal)),
);

final aroundProvider = FutureProvider<AroundSet>((ref) async {
  final raw = await _map(ref, 'around');
  return raw == null ? AroundSet.empty : AroundSet.fromBundle(raw);
});

final mrtStationsProvider =
    FutureProvider<List<MrtStation>>((ref) => _list(ref, 'mrt_stations', MrtStation.fromBundle));

/// Station names by code, for the train notices.
final stationNamesProvider =
    Provider<Map<String, String>>((ref) => stationNames(ref.watch(mrtStationsProvider).value ?? const []));

/// Bus diversions in force, from the train alerts' messages (`busNotices`).
final busNoticesProvider = Provider.autoDispose<List<BusNotice>>((ref) => busNotices(ref.watch(trainAlertsProvider).value));

/// One-off destination for "Go somewhere" (a searched address), memory only.
final goAdhocDestProvider = StateProvider<Place?>((ref) => null);

/// One-off start for "Go somewhere" (a searched address), memory only.
final goAdhocFromProvider = StateProvider<Place?>((ref) => null);

/// Start of a "Go somewhere" trip: "here", "home", "work", "school", "extra:<i>" or "adhoc"
/// (`pickTripEnd`).
final goFromKeyProvider = StateProvider<String>((ref) => 'home');

final bicycleRacksProvider =
    FutureProvider<List<EPoint>>((ref) => _list(ref, 'bicycle_racks', EPoint.fromBundle));

final parkingLiveProvider =
    FutureProvider.autoDispose<List<ParkingLot>>((ref) async => parseParking(await ref.watch(apiProvider).parking()));

/// One mode card's question: the mode, the point (the destination, or the start for taxis) and
/// whether that point is the phone's own position.
typedef ExtrasQuery = ({TravelMode mode, double lat, double lng, bool here});

/// Live LTA details for a mode card, asked only while that card is on screen (autoDispose, one
/// per mode and point). A saved or searched place is sent to /v1/trip-extras rounded to 4
/// decimals; the phone's own position ("Here") is never sent: for it the phone filters the
/// datasets every user gets (/v1/parking, /v1/taxi) and the bicycle racks bundle itself.
final tripExtrasProvider = FutureProvider.autoDispose.family<TripExtras, ExtrasQuery>((ref, q) async {
  final api = ref.watch(apiProvider);
  if (q.here) {
    return switch (q.mode) {
      TravelMode.taxi => localTripExtras(q.mode, q.lat, q.lng, taxis: await api.taxis()),
      TravelMode.bicycle =>
        localTripExtras(q.mode, q.lat, q.lng, racks: await ref.watch(bicycleRacksProvider.future)),
      _ => localTripExtras(q.mode, q.lat, q.lng, parking: await api.parking()),
    };
  }
  try {
    final extras = parseTripExtras(await api.tripExtras(q.mode.name, extrasCoord(q.lat), extrasCoord(q.lng)), q.mode);
    if (extras == null) throw const FormatException('trip extras');
    return extras;
  } on Object {
    // Bicycle racks are also in a bundle on the phone: offline, or with the server asleep,
    // the card still lists them (without rack type). The other modes have no offline source.
    if (q.mode != TravelMode.bicycle) rethrow;
    return localTripExtras(q.mode, q.lat, q.lng, racks: await ref.watch(bicycleRacksProvider.future));
  }
});

final incidentsProvider = FutureProvider.autoDispose((ref) => ref.watch(apiProvider).trafficIncidents());

/// The saved Home, Work or School the phone is at right now ([savedPlaceAt]), null when it is
/// elsewhere or location is not allowed. Set by the shell when the app opens; memory only.
final phoneAtProvider = StateProvider<PlaceKind?>((ref) => null);

/// Where the phone was when the app was opened or came back (read once, like [phoneAtProvider]).
/// Memory only: never stored, never sent. Null without location.
final phoneHereProvider = StateProvider<({double lat, double lng})?>((ref) => null);

/// "Show my trip anyway" on Today's "you're there" card, until the app is next opened.
final showTripAnywayProvider = StateProvider<bool>((ref) => false);

/// "Use (place)" on Today's way home from here: the planned trip again, until the app is next opened.
final usePlannedTripProvider = StateProvider<bool>((ref) => false);

/// Today's mode override per trip key (e.g. "work", "extra:0"); in memory only.
final modeOverrideProvider = StateProvider<Map<String, TravelMode>>((ref) => const {});

/// Destination picked in the "Go somewhere" card: the same keys as [goFromKeyProvider], or null.
final goKeyProvider = StateProvider<String?>((ref) => null);

/// Counts the planner picks made by the user (ends, swap, search), so the location arriving late
/// never undoes one (memory only).
final goPicksProvider = StateProvider<int>((ref) => 0);

/// [goPicksProvider] when I'm leaving was tapped on a planned trip: while no pick has been made
/// since, Today does not offer that trip as one to plan (memory only).
final goLeftForProvider = StateProvider<int?>((ref) => null);

/// The phone's location for a "Here" end of a "Go somewhere" trip, null until known (memory only).
final goFromHereProvider = StateProvider<Place?>((ref) => null);

final taxiStandsProvider =
    FutureProvider<List<EPoint>>((ref) => _list(ref, 'taxi_stands', EPoint.fromBundle));

final emergencyProvider = FutureProvider<EmergencySet>((ref) async {
  final m = await _map(ref, 'emergency');
  return m == null ? EmergencySet.empty : EmergencySet.fromBundle(m);
});

final prayerProvider = FutureProvider<PrayerTimes>((ref) async {
  final m = await _map(ref, 'prayer');
  return m == null ? PrayerTimes.empty : PrayerTimes.fromBundle(m);
});

// ---------------------------------------------------------------- live data

/// Ticks every 30 s so ETAs and the morning/evening switch stay current.
final clockProvider = StreamProvider<DateTime>(
  (ref) => Stream.periodic(const Duration(seconds: 30), (_) => DateTime.now()),
);

DateTime nowOf(Ref ref) => ref.watch(clockProvider).value ?? DateTime.now();

/// The moment Today is about: now, or still the evening before for a rider out after midnight ([todayMoment]).
final todayMomentProvider = Provider<DateTime>((ref) => todayMoment(
      ref.watch(favoritesProvider),
      nowOf(ref),
      at: ref.watch(phoneAtProvider),
      here: ref.watch(phoneHereProvider),
      off: ref.watch(daysOffProvider),
    ));

final cardKindProvider = Provider<CardKind>((ref) => cardFor(ref.watch(todayMomentProvider), ref.watch(favoritesProvider)));

final liveCacheProvider = Provider((ref) => LiveCache());

/// Why a live call failed: no connection, or a server that does not answer (asleep, or an error).
LiveGap liveGapOf(Object? e) =>
    e is DioException && e.type == DioExceptionType.connectionError ? LiveGap.noConnection : LiveGap.noAnswer;

/// [liveAge] of an answer that is not saved on the phone: the last one stays while a refresh fails.
LiveAge? asyncLiveAge(AsyncValue<Map<String, dynamic>> v, DateTime now) {
  final body = v.value;
  if (body == null) return null;
  return liveAge(v.hasError ? withLiveGap(body, liveGapOf(v.error), now) : body, now);
}

/// A live answer kept in memory only. While it cannot be had, it is asked for again every [liveRetryEvery].
Future<Map<String, dynamic>> _retrying(Ref ref, Future<Map<String, dynamic>> Function(DailyLahApi api) fetch) async {
  Timer? retry;
  var disposed = false;
  ref.onDispose(() {
    disposed = true;
    retry?.cancel();
  });
  try {
    return await fetch(ref.watch(apiProvider));
  } on Object {
    if (!disposed) retry = Timer(liveRetryEvery, ref.invalidateSelf);
    rethrow;
  }
}

/// One live endpoint, cache first: the last good answer (if younger than [maxAge]) shows at
/// once, then the server's answer replaces it. A failed call is tried once more (the first
/// call wakes a sleeping Render instance), and while it keeps failing it retries every
/// [liveRetryEvery]; with nothing cached the error shows ("server may be waking up").
Stream<Map<String, dynamic>> _live(
  Ref ref,
  String name,
  Duration maxAge,
  Future<Map<String, dynamic>> Function(DailyLahApi api) fetch,
) {
  final api = ref.watch(apiProvider);
  final cache = ref.watch(liveCacheProvider);
  Timer? retry;
  var disposed = false;
  ref.onDispose(() {
    disposed = true;
    retry?.cancel();
  });
  Future<Map<String, dynamic>> attempt() async {
    try {
      return await fetch(api);
    } on Object {
      return fetch(api);
    }
  }

  // Cache and server are read side by side, so a slow (or missing) cache never holds back
  // the live answer, and the cache only shows while the server has not answered yet.
  final out = StreamController<Map<String, dynamic>>();
  ref.onDispose(out.close);
  var live = false;
  var showedCache = false;
  final cacheRead = cache.read(name, reload: true).then((c) {
    if (live || out.isClosed || c == null || DateTime.now().difference(c.$2) > maxAge) return;
    showedCache = true;
    final gap = cache.gaps[name];
    out.add(gap == null ? c.$1 : withLiveGap(c.$1, gap, c.$2));
  }, onError: (Object _) {});
  attempt().then((body) {
    live = true;
    cache.gaps.remove(name);
    if (!out.isClosed) {
      out.add(body);
      out.close();
    }
    cache.write(name, body);
  }, onError: (Object e, StackTrace st) async {
    if (!disposed) retry = Timer(liveRetryEvery, ref.invalidateSelf);
    final gap = cache.gaps[name] = liveGapOf(e);
    await cacheRead;
    if (out.isClosed) return;
    if (showedCache) {
      // Still the saved answer, now said to be one.
      final c = await cache.read(name);
      if (out.isClosed) return;
      if (c != null) out.add(withLiveGap(c.$1, gap, c.$2));
    } else {
      out.addError(e, st);
    }
    await out.close();
  });
  return out.stream;
}

final forecastProvider = StreamProvider.autoDispose(
    (ref) => _live(ref, 'forecast', const Duration(hours: 2), (api) => api.forecast()));

final trainAlertsProvider = StreamProvider.autoDispose(
    (ref) => _live(ref, 'train-alerts', const Duration(minutes: 30), (api) => api.trainAlerts()));

/// Lifts under maintenance at MRT stations: the whole list, matched to stations on the phone.
final liftsBodyProvider = StreamProvider.autoDispose(
    (ref) => _live(ref, 'lifts', const Duration(hours: 1), (api) => api.lifts()));

/// The lifts out now; null while it is not known.
final liftsProvider = Provider.autoDispose<List<LiftNotice>?>((ref) {
  final body = ref.watch(liftsBodyProvider).value;
  return body == null ? null : parseLifts(body);
});

StreamProvider<Map<String, dynamic>> _weather(String kind) => StreamProvider.autoDispose(
    (ref) => _live(ref, 'weather-$kind', const Duration(hours: 1), (api) => api.weather(kind)));

final wbgtProvider = _weather('wbgt');

final rainfallProvider = _weather('rainfall');

final psiProvider = _weather('psi');

final pm25Provider = _weather('pm25');

final uvProvider = _weather('uv');

final lightningProvider = _weather('lightning');

/// Every live (server) provider, refreshed when the app comes back after a while.
final liveProviders = <ProviderOrFamily>[
  forecastProvider,
  trainAlertsProvider,
  liftsBodyProvider,
  wbgtProvider,
  rainfallProvider,
  psiProvider,
  pm25Provider,
  uvProvider,
  lightningProvider,
  busArrivalBodyProvider,
  crowdShareProvider,
  crowdForecastProvider,
  carparkBodyProvider,
  taxiProvider,
  parkingLiveProvider,
  tripExtrasProvider,
  incidentsProvider,
];

/// Good time for a park near a point? Null until at least one weather reading has loaded.
final parkTimeProvider = Provider.autoDispose.family<ParkTime?, (double, double)>((ref, at) {
  final (lat, lng) = at;
  final lightning = ref.watch(lightningProvider).value;
  final rain = ref.watch(rainfallProvider).value;
  final wbgt = ref.watch(wbgtProvider).value;
  final uv = ref.watch(uvProvider).value;
  final forecast = ref.watch(forecastProvider).value;
  final air = airNear(ref.watch(psiProvider).value, ref.watch(pm25Provider).value, lat, lng);
  if (lightning == null && rain == null && wbgt == null && uv == null && air == null) return null;
  return parkTime(
    now: nowOf(ref),
    lightning: lightning != null && lightningNear(lightning, lat, lng),
    rainMm: rain == null ? null : rainfallNear(rain, lat, lng)?.$2,
    air: air?.level,
    heat: wbgt == null ? null : heatStressNear(wbgt, lat, lng),
    uv: uv == null ? null : uvIndex(uv),
    showersForecast: forecast != null && preferIndoor(forecastNear(forecast, lat, lng)),
  );
});

/// The live HDB lots answer: the one to invalidate, and the one that knows how old it is ([asyncLiveAge]).
final carparkBodyProvider = FutureProvider.autoDispose((ref) => _retrying(ref, (api) => api.carparks()));

/// Free lots per HDB car park, the last known ones while a refresh fails; empty when none are known.
final carparkLiveProvider = Provider.autoDispose<Map<String, (int, int)>>((ref) {
  final body = ref.watch(carparkBodyProvider).value;
  return body == null ? const {} : carparkLots(body);
});

final taxiProvider = FutureProvider.autoDispose((ref) => _retrying(ref, (api) => api.taxis()));

/// The live arrivals answer for one stop, as the API sends it. Refetched every 30 s while a screen
/// shows it, so the board keeps up when the user is waiting (the last list stays on screen during
/// a refetch). Invalidate this one to refetch: [busArrivalProvider] and [legArrivalsProvider] read it.
final busArrivalBodyProvider = FutureProvider.autoDispose.family<Map<String, dynamic>, String>((ref, code) async {
  final timer = Timer(busRefreshEvery, ref.invalidateSelf);
  ref.onDispose(timer.cancel);
  return ref.watch(apiProvider).busArrival(code);
});

/// Live arrivals for one stop: the next two buses of each service, for the boards. Mapped from
/// [busArrivalBodyProvider]'s state, so its 30 s refetch stays a refresh that keeps the last list
/// on screen (a provider awaiting it would reload, and a board would show its spinner instead).
final busArrivalProvider = Provider.autoDispose.family<AsyncValue<List<BusEta>>, String>((ref, code) =>
    ref.watch(busArrivalBodyProvider(code)).whenData((body) => parseBusArrival(body, DateTime.now())));

/// The same answer with all three buses LTA gives per service, for a bus after a change on a way
/// with changes: the one that fits when the rider gets there may be the third (`legLive`).
final legArrivalsProvider = Provider.autoDispose.family<AsyncValue<List<BusEta>>, String>((ref, code) =>
    ref.watch(busArrivalBodyProvider(code)).whenData((body) => parseBusArrival(body, DateTime.now(), perService: 3)));

/// Crowd level per station on one line right now ('l', 'm', 'h'), for the MRT card.
final stationCrowdProvider = FutureProvider.autoDispose.family<Map<String, String>, String>((ref, line) async {
  return stationCrowd(await ref.watch(apiProvider).crowd(line));
});

/// LTA's crowd forecast for the stations of one line today (`crowdAhead`).
final crowdForecastProvider = FutureProvider.autoDispose.family<Map<String, dynamic>, String>(
    (ref, line) => ref.watch(apiProvider).crowd(line, kind: 'forecast'));

final crowdShareProvider = FutureProvider.autoDispose.family<double?, String>((ref, line) async {
  return highCrowdShare(await ref.watch(apiProvider).crowd(line));
});

final agentProvider = FutureProvider.autoDispose.family<Map<String, dynamic>, String>(
  (ref, reg) => ref.watch(apiProvider).agent(reg),
);

// ---------------------------------------------------------------- derived

/// Which place the Nearby tab is about: "here" (until located), "work", "school",
/// "extra:<i>", "adhoc" (current location or a searched address) or "home".
final nearbyKeyProvider = StateProvider<String>((ref) => 'here');

/// A one-off place for Nearby: the phone's current location or a searched address.
/// Kept in memory only, never saved.
final adhocPlaceProvider = StateProvider<Place?>((ref) => null);

/// Alerts for the top of Today. Fills in as each source loads; failures are skipped.
final todayAlertsProvider = Provider.autoDispose<List<TodayAlert>>((ref) {
  return todayAlerts(
    fav: ref.watch(favoritesProvider),
    now: nowOf(ref),
    s: ref.watch(stringsProvider),
    forecast: ref.watch(forecastProvider).value,
    trainAlerts: ref.watch(trainAlertsProvider).value,
    hawkers: ref.watch(hawkersProvider).value ?? const [],
    dengue: ref.watch(dengueProvider).value ?? const [],
    wbgt: ref.watch(wbgtProvider).value,
    lightning: ref.watch(lightningProvider).value,
    psi: ref.watch(psiProvider).value,
    pm25: ref.watch(pm25Provider).value,
    off: ref.watch(daysOffProvider),
  );
});

/// What the home screen widget should show, from the data Today has loaded so far
/// (the background pass fills in the bus and refreshes it every 15 minutes).
final widgetDataProvider = Provider.autoDispose<Map<String, String>>((ref) {
  final fav = ref.watch(favoritesProvider);
  if (!fav.isSetUp) return const {};
  final now = nowOf(ref);
  final origin = dayEnds(cardFor(now, fav), fav, now, ref.watch(daysOffProvider)).from;
  final forecast = ref.watch(forecastProvider).value;
  final train = ref.watch(trainAlertsProvider).value;
  return widgetData(
    s: ref.watch(stringsProvider),
    fav: fav,
    now: now,
    here: forecast == null || origin == null ? null : forecastNear(forecast, origin.lat, origin.lng),
    lines: train == null ? null : lineStatuses(train, watchedLines(fav)),
    alerts: ref.watch(todayAlertsProvider),
    off: ref.watch(daysOffProvider),
  );
});

/// OneMap address search, cached per query while in use.
final addressSearchProvider = FutureProvider.autoDispose.family<List<AddressHit>, String>((ref, q) async {
  if (q.trim().length < 3) return const [];
  return parseOneMap(await ref.watch(oneMapProvider).search(q.trim()));
});

/// Plan a trip search (From and To): addresses (`looksLikeAddress`) on OneMap, place names on
/// Geoapify through /v1/places, and OneMap again when that finds nothing or fails.
final placeSearchProvider = FutureProvider.autoDispose.family<PlaceHits, String>((ref, q) async {
  final query = q.trim();
  if (query.length < 3) return const PlaceHits([]);
  final oneMap = ref.watch(oneMapProvider);
  final places = ref.watch(placesProvider);
  if (!looksLikeAddress(query)) {
    try {
      final hits = parsePlaces(await places.search(query));
      if (hits.isNotEmpty) return PlaceHits(hits, geoapify: true);
    } on Object {
      // Server asleep, no key on the server, Geoapify down: OneMap below.
    }
  }
  return PlaceHits(parseOneMap(await oneMap.search(query)));
});

/// Selected bottom tab: 0 Today, 1 Nearby, 2 Home, 3 History, 4 More.
final shellTabProvider = StateProvider<int>((ref) => 0);
