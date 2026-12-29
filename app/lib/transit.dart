// Bus, MRT and walking options between two places, worked out on the phone from the bundles
// (bus stops, bus routes, MRT stations). Pure Dart: no Flutter, no I/O, nothing sent anywhere.
import 'data.dart';
import 'logic.dart';
import 'models.dart';

/// Longest walk between two stops or stations for a change.
const transferWalkMetres = 250.0;

enum LegKind { walk, bus, mrt }

/// Services that run only at peak hours or at night (express "e", City Direct 640-699,
/// NightRider, Nite): the routes bundle has no hours, so options never rely on them.
bool peakOnlyService(String service) => RegExp(r'^(6[4-9]\d[A-Z]?|\d+e|NR\d+|\d+N)$').hasMatch(service);

/// The direct [rides] for a trip that leaves later, without live times: the quickest first, those of
/// [peakOnlyService] last, at most six; [only] one service when given.
List<DirectRide> plannedRides(Map<String, DirectRide> rides, {String? only}) => ([
      for (final r in rides.values)
        if (only == null || r.service == only) r,
    ]..sort((a, b) {
        final pa = peakOnlyService(a.service) ? 1 : 0, pb = peakOnlyService(b.service) ? 1 : 0;
        if (pa != pb) return pa - pb;
        return a.minutes != b.minutes ? a.minutes.compareTo(b.minutes) : a.service.compareTo(b.service);
      }))
        .take(6)
        .toList();

/// One part of an option: a walk, a bus ride or an MRT ride.
class TransitLeg {
  const TransitLeg({
    required this.kind,
    required this.from,
    required this.to,
    required this.fromName,
    required this.toName,
    required this.minutes,
    this.service,
    this.stops = 0,
    this.metres = 0,
    this.routeKey = '',
  });
  final LegKind kind;

  /// Node ids: a bus stop code, `mrt:<station name>`, or '' for the trip's own start or end.
  final String from;
  final String to;
  final String fromName;
  final String toName;

  /// Bus number, or the MRT line ("TEL"); null for a walk.
  final String? service;
  final int stops;
  final int minutes;

  /// Walking distance (walk legs only).
  final double metres;

  /// `<service>|<direction>` of the bus route, or `<code prefix>|<direction>` for MRT.
  final String routeKey;

  bool get isRide => kind != LegKind.walk;
}

/// A door-to-door option: walk, rides with changes, walk.
class TransitOption {
  const TransitOption(this.legs);
  final List<TransitLeg> legs;

  int get minutes => legs.fold(0, (sum, l) => sum + l.minutes);
  List<TransitLeg> get rides => [for (final l in legs) if (l.isRide) l];
  int get changes => rides.length - 1;
  double get walkMetres => legs.fold(0.0, (sum, l) => sum + l.metres);

  /// Rough minutes from the start until leg [index] begins (the legs before it).
  int minutesBefore(int index) => legs.take(index).fold(0, (sum, l) => sum + l.minutes);

  /// The rides' services in order ("55>854"): two options with the same one are the same option.
  String get signature => rides.map((r) => r.service).join('>');
}

class _Pattern {
  _Pattern(this.kind, this.service, this.routeKey, this.nodes, [List<int>? at])
      : at = at ?? [for (var i = 0; i < nodes.length; i++) i * rideMinutesPerStop];
  final LegKind kind;
  final String service;
  final String routeKey;
  final List<int> nodes;

  /// Minutes from the first node to each node.
  final List<int> at;
}

/// The network the search runs on: bus stops and MRT stations as nodes, bus routes and MRT
/// lines as patterns (ordered nodes), and short walks between nodes.
class TransitNet {
  TransitNet._(this._ids, this._names, this._lats, this._lngs, this._index, this._patterns, this._at, this._walks);

  final List<String> _ids;
  final List<String> _names;
  final List<double> _lats;
  final List<double> _lngs;
  final Map<String, int> _index;
  final List<_Pattern> _patterns;

  /// Per node: (pattern, position in it); a loop route can hold a node twice.
  final List<List<(int, int)>> _at;
  final List<List<(int, double)>> _walks;

  int get nodeCount => _ids.length;
  bool get isEmpty => _patterns.isEmpty;
  bool hasNode(String id) => _index.containsKey(id);

  static TransitNet build(List<BusStop> stops, BusRoutes routes, List<MrtStation> stations) {
    final ids = <String>[], names = <String>[], lats = <double>[], lngs = <double>[];
    final index = <String, int>{};
    void add(String id, String name, double lat, double lng) {
      if (index.containsKey(id)) return;
      index[id] = ids.length;
      ids.add(id);
      names.add(name);
      lats.add(lat);
      lngs.add(lng);
    }

    for (final s in stops) {
      add(s.code, s.name, s.lat, s.lng);
    }
    for (final s in stations) {
      add('mrt:${s.name}', s.name, s.lat, s.lng);
    }

    final patterns = <_Pattern>[];
    routes.routes.forEach((key, list) {
      final service = key.split('|').first;
      if (peakOnlyService(service)) return;
      final nodes = <int>[], at = <int>[];
      var lastKm = 0.0;
      for (final (code, km) in list) {
        final i = index[code];
        if (i == null) continue;
        at.add(nodes.isEmpty ? 0 : at.last + busHopMinutes(km - lastKm));
        nodes.add(i);
        lastKm = km;
      }
      if (nodes.length >= 2) patterns.add(_Pattern(LegKind.bus, service, key, nodes, at));
    });
    for (final (prefix, line) in _mrtLines(stations)) {
      final nodes = [for (final s in line) index['mrt:${s.name}']!];
      final service = lineOfCode(prefix) ?? prefix;
      patterns.add(_Pattern(LegKind.mrt, service, '$prefix|1', nodes));
      patterns.add(_Pattern(LegKind.mrt, service, '$prefix|2', nodes.reversed.toList()));
    }

    final at = [for (var i = 0; i < ids.length; i++) <(int, int)>[]];
    for (var p = 0; p < patterns.length; p++) {
      final nodes = patterns[p].nodes;
      for (var k = 0; k < nodes.length; k++) {
        at[nodes[k]].add((p, k));
      }
    }

    // Walk links: grid cells about as wide as the longest walk, then the 3x3 cells around.
    const cell = 0.00225; // ~250 m of latitude
    final grid = <(int, int), List<int>>{};
    (int, int) key(int i) => ((lats[i] / cell).floor(), (lngs[i] / cell).floor());
    for (var i = 0; i < ids.length; i++) {
      grid.putIfAbsent(key(i), () => []).add(i);
    }
    final walks = [for (var i = 0; i < ids.length; i++) <(int, double)>[]];
    for (var i = 0; i < ids.length; i++) {
      final (r, c) = key(i);
      for (var dr = -1; dr <= 1; dr++) {
        for (var dc = -1; dc <= 1; dc++) {
          for (final j in grid[(r + dr, c + dc)] ?? const <int>[]) {
            if (j == i) continue;
            final d = distanceMeters(lats[i], lngs[i], lats[j], lngs[j]);
            if (d <= transferWalkMetres) walks[i].add((j, d));
          }
        }
      }
    }
    return TransitNet._(ids, names, lats, lngs, index, patterns, at, walks);
  }

  /// The stations next to [node] on lines with code [prefix] ("TE"), both directions.
  List<String> mrtNext(String node, String prefix) {
    final i = _index[node];
    if (i == null) return const [];
    return [
      for (final (p, k) in _at[i])
        if (_patterns[p].kind == LegKind.mrt &&
            _patterns[p].routeKey.split('|').first == prefix &&
            k + 1 < _patterns[p].nodes.length)
          _ids[_patterns[p].nodes[k + 1]],
    ];
  }

  /// Nodes within [transferWalkMetres] of [node], with the distance.
  List<(String, double)> walkLinks(String node) {
    final i = _index[node];
    if (i == null) return const [];
    return [for (final (j, d) in _walks[i]) (_ids[j], d)];
  }
}

/// MRT and LRT lines as station lists in travel order, one per code prefix. Stations are sorted
/// by the number in their code; short extensions join their trunk station (CE from Promenade,
/// CG from Tanah Merah), loops close on their hub (BP back to Bukit Panjang, the Sengkang and
/// Punggol LRT loops start and end at their hub).
List<(String, List<MrtStation>)> _mrtLines(List<MrtStation> stations) {
  final byCode = <String, MrtStation>{};
  final byPrefix = <String, List<(int, MrtStation)>>{};
  for (final s in stations) {
    for (final c in s.codes) {
      byCode[c] = s;
      final m = RegExp(r'^([A-Z]+)(\d+)').firstMatch(c);
      if (m == null) continue;
      byPrefix.putIfAbsent(m.group(1)!, () => []).add((int.parse(m.group(2)!), s));
    }
  }
  const joinAtStart = {'CE': 'CC4', 'CG': 'EW4', 'SE': 'STC', 'SW': 'STC', 'PE': 'PTC', 'PW': 'PTC'};
  const joinAtEnd = {'BP': 'BP6', 'SE': 'STC', 'SW': 'STC', 'PE': 'PTC', 'PW': 'PTC'};
  final out = <(String, List<MrtStation>)>[];
  byPrefix.forEach((prefix, list) {
    list.sort((a, b) => a.$1.compareTo(b.$1));
    final line = [for (final (_, s) in list) s];
    if (byCode[joinAtStart[prefix]] case final s?) line.insert(0, s);
    if (byCode[joinAtEnd[prefix]] case final s?) line.add(s);
    if (line.length >= 2) out.add((prefix, line));
  });
  return out;
}

// ---------------------------------------------------------------- the search

/// Waits before a ride, in minutes: the first bus (until live arrivals replace it), a later
/// bus after a change ([mrtWaitMinutes] for an MRT train). A change between MRT lines at one station costs
/// [rideTransferMinutes] instead.
const firstBusWaitMinutes = 5;
const busChangeWaitMinutes = 6;

/// Most rides in one option (two changes).
const transitMaxRides = 3;

/// An option this much slower than the fastest one is left out.
const transitSlackMinutes = 40;

const _startBusMetres = 500.0, _endBusMetres = 400.0, _stationMetres = 1200.0;
const _never = 1 << 30;

/// Up to [max] door-to-door options from [from] to [to], fastest first, each with a different
/// sequence of services. Empty when the two are the same place or the bundles are missing. No
/// option boards, changes or gets off at a station named in [avoid]; a train may pass it.
List<TransitOption> transitOptions(TransitNet net, Place from, Place to,
        {int max = 3, Set<String> avoid = const {}}) =>
    net._options(from, to, max, {
      for (final name in avoid)
        if (net._index['mrt:$name'] case final x?) x,
    });

extension on TransitNet {
  bool _isStation(int n) => _ids[n].startsWith('mrt:');

  List<TransitOption> _options(Place from, Place to, int max, Set<int> avoid) {
    if (isEmpty || distanceMeters(from.lat, from.lng, to.lat, to.lng) <= samePlaceMetres) return const [];
    // Three searches, so the answers differ: everything, buses only, and starting by train.
    final all = [
      ..._search(from, to, max * 4, avoid),
      ..._search(from, to, max * 4, avoid, mrt: false),
      ..._search(from, to, max * 4, avoid, startByTrain: true),
    ]..sort((a, b) {
        final m = a.minutes.compareTo(b.minutes);
        if (m != 0) return m;
        final c = a.changes.compareTo(b.changes);
        return c != 0 ? c : a.walkMetres.compareTo(b.walkMetres);
      });
    // Keep options that start with a different ride: what to board first is the choice.
    final out = <TransitOption>[];
    final firsts = <String>{};
    for (final o in all) {
      if (out.isNotEmpty && o.minutes > out.first.minutes + transitSlackMinutes) break;
      if (_roundabout(o, from, to)) continue;
      if (!firsts.add('${o.rides.first.kind.name}:${o.rides.first.service}')) continue;
      out.add(o);
      if (out.length == max) break;
    }
    return out;
  }

  /// True when a later ride boards where walking from the start would get to no later, or an
  /// earlier ride gets off where walking to the end would arrive no later: such an option goes
  /// the long way round. A feeder bus to a station 1 km away is quicker than the walk, so it stays.
  bool _roundabout(TransitOption o, Place from, Place to) {
    int? walkFrom(String id, Place p, double busMetres) {
      final x = _index[id];
      if (x == null) return null;
      final d = distanceMeters(p.lat, p.lng, _lats[x], _lngs[x]);
      return d <= (_isStation(x) ? _stationMetres : busMetres) ? walkMinutesTo(d) : null;
    }

    final legs = o.legs;
    var before = 0;
    var rideIndex = 0;
    final last = o.rides.length - 1;
    for (var i = 0; i < legs.length; i++) {
      final leg = legs[i];
      if (leg.isRide) {
        if (rideIndex > 0) {
          final walk = walkFrom(leg.from, from, _startBusMetres);
          if (walk != null && walk <= before) return true;
        }
        if (rideIndex < last) {
          final after = legs.skip(i + 1).fold(0, (sum, l) => sum + l.minutes);
          final walk = walkFrom(leg.to, to, _endBusMetres);
          if (walk != null && walk <= after) return true;
        }
        rideIndex++;
      }
      before += leg.minutes;
    }
    return false;
  }

  List<TransitOption> _search(Place from, Place to, int max, Set<int> avoid,
      {bool mrt = true, bool startByTrain = false}) {
    final n = nodeCount;
    // arr[k][x]: best minutes at x after k rides (a walk after the last ride allowed);
    // ride[k][x]: the same, ending on the ride itself.
    final arr = [for (var k = 0; k <= transitMaxRides; k++) List.filled(n, _never)];
    final ride = [for (var k = 0; k <= transitMaxRides; k++) List.filled(n, _never)];
    final rideFrom = [for (var k = 0; k <= transitMaxRides; k++) <int, (int, int, int)>{}]; // x -> (pattern, board, alight)
    final walkFrom = [for (var k = 0; k <= transitMaxRides; k++) <int, (int, double)>{}]; // x -> (node, metres)
    final access = <int, double>{};
    final egress = <int, double>{};
    for (var x = 0; x < n; x++) {
      final station = _isStation(x);
      final dFrom = distanceMeters(from.lat, from.lng, _lats[x], _lngs[x]);
      if (dFrom <= (station ? _stationMetres : _startBusMetres) && (station ? mrt : !startByTrain)) {
        access[x] = dFrom;
        arr[0][x] = walkMinutesTo(dFrom);
      }
      final dTo = distanceMeters(to.lat, to.lng, _lats[x], _lngs[x]);
      if (dTo <= (station ? _stationMetres : _endBusMetres)) egress[x] = dTo;
    }
    if (access.isEmpty || egress.isEmpty) return const [];

    for (var k = 1; k <= transitMaxRides; k++) {
      final prev = arr[k - 1];
      final touched = <int>{
        for (var x = 0; x < n; x++)
          if (prev[x] < _never)
            for (final (p, _) in _at[x])
              if (mrt || _patterns[p].kind == LegKind.bus) p,
      };
      int wait(int p, int x) {
        final pat = _patterns[p];
        if (pat.kind == LegKind.bus) return k == 1 ? firstBusWaitMinutes : busChangeWaitMinutes;
        final came = k > 1 && !walkFrom[k - 1].containsKey(x) ? rideFrom[k - 1][x] : null;
        return came != null && _patterns[came.$1].kind == LegKind.mrt ? rideTransferMinutes : mrtWaitMinutes;
      }

      for (final p in touched) {
        final pat = _patterns[p];
        int? board;
        var boardAt = 0;
        for (var j = 0; j < pat.nodes.length; j++) {
          final x = pat.nodes[j];
          if (avoid.contains(x)) continue;
          if (board != null) {
            final t = boardAt + pat.at[j] - pat.at[board];
            if (t < ride[k][x]) {
              ride[k][x] = t;
              rideFrom[k][x] = (p, board, j);
            }
          }
          if (prev[x] < _never) {
            final t = prev[x] + wait(p, x);
            if (board == null || t <= boardAt + pat.at[j] - pat.at[board]) {
              board = j;
              boardAt = t;
            }
          }
        }
      }
      for (var x = 0; x < n; x++) {
        if (ride[k][x] < arr[k][x]) arr[k][x] = ride[k][x];
      }
      for (var x = 0; x < n; x++) {
        if (ride[k][x] == _never) continue;
        for (final (y, d) in _walks[x]) {
          final t = ride[k][x] + walkMinutesTo(d);
          if (t < arr[k][y]) {
            arr[k][y] = t;
            walkFrom[k][y] = (x, d);
          }
        }
      }
    }

    final candidates = <(int, int, int)>[]; // (minutes, rides, end node)
    for (var k = 1; k <= transitMaxRides; k++) {
      egress.forEach((x, d) {
        if (ride[k][x] < _never) candidates.add((ride[k][x] + walkMinutesTo(d), k, x));
      });
    }
    candidates.sort((a, b) => a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2.compareTo(b.$2));
    final built = <TransitOption>[];
    final seen = <String>{};
    for (final (minutes, k, x) in candidates) {
      if (built.isNotEmpty && minutes > built.first.minutes + transitSlackMinutes) break;
      final option = _rebuild(k, x, egress[x]!, access, rideFrom, walkFrom, ride, arr);
      if (option == null || !seen.add(option.signature)) continue;
      built.add(option);
      if (built.length >= max) break;
    }
    return built;
  }

  TransitOption? _rebuild(
    int rides,
    int end,
    double endMetres,
    Map<int, double> access,
    List<Map<int, (int, int, int)>> rideFrom,
    List<Map<int, (int, double)>> walkFrom,
    List<List<int>> ride,
    List<List<int>> arr,
  ) {
    final legs = <TransitLeg>[
      TransitLeg(
          kind: LegKind.walk,
          from: _ids[end],
          to: '',
          fromName: _names[end],
          toName: '',
          minutes: walkMinutesTo(endMetres),
          metres: endMetres),
    ];
    var x = end;
    var t = ride[rides][end];
    for (var k = rides; k >= 1; k--) {
      final r = rideFrom[k][x];
      if (r == null) return null;
      final (p, b, a) = r;
      final pat = _patterns[p];
      final boardNode = pat.nodes[b];
      final before = arr[k - 1][boardNode];
      legs.add(TransitLeg(
        kind: pat.kind,
        from: _ids[boardNode],
        to: _ids[x],
        fromName: _names[boardNode],
        toName: _names[x],
        service: pat.service,
        stops: a - b,
        minutes: t - before,
        routeKey: pat.routeKey,
      ));
      x = boardNode;
      t = before;
      if (k - 1 == 0) break;
      final w = walkFrom[k - 1][x];
      if (w != null) {
        final (y, d) = w;
        final atY = ride[k - 1][y];
        legs.add(TransitLeg(
            kind: LegKind.walk,
            from: _ids[y],
            to: _ids[x],
            fromName: _names[y],
            toName: _names[x],
            minutes: t - atY,
            metres: d));
        x = y;
        t = atY;
      }
    }
    final d = access[x];
    if (d == null) return null;
    legs.add(TransitLeg(
        kind: LegKind.walk, from: '', to: _ids[x], fromName: '', toName: _names[x], minutes: t, metres: d));
    return TransitOption(legs.reversed.toList());
  }
}

/// The steps of [o] to keep with the running trip: one per leg, in order.
List<TripStep> stepsOf(TransitOption o) => [
      for (final (i, l) in o.legs.indexed) ...[
        // Two buses at the same stop: a change step between them ([TripStep.isChange]).
        if (l.kind == LegKind.bus && i > 0 && o.legs[i - 1].kind == LegKind.bus)
          TripStep(kind: StepKind.walk, from: l.from, to: l.from, fromName: l.fromName, toName: l.fromName),
        TripStep(
          kind: switch (l.kind) {
            LegKind.walk => StepKind.walk,
            LegKind.bus => StepKind.bus,
            LegKind.mrt => StepKind.mrt,
          },
          from: l.from,
          to: l.to,
          fromName: l.fromName,
          toName: l.toName,
          service: l.service,
          stops: l.stops,
          minutes: l.minutes,
          metres: l.metres,
          routeKey: l.routeKey,
        ),
      ],
    ];

/// While walking to the first ride of what is left of a trip with changes, or waiting for it:
/// a way from [options] that ends at least [betterWayMinutes] sooner than the rest of the plan
/// (estimates) and rides something else. Null on a ride, on the last walk, or when none is.
/// [extraMinutes] is added to every option (the plan may wait longer at a change than an
/// option waits for its first ride; see [rideWaitMinutes]).
TransitOption? betterWay(List<TripStep> steps, int i, List<TransitOption> options, {int extraMinutes = 0}) {
  if (i < 0 || i >= steps.length || steps[i].kind != StepKind.walk) return null;
  if (nextRideIndex(steps, i) == null) return null;
  final left = remainingMinutes(steps, i);
  final mine = [for (final st in steps.skip(i)) if (st.isRide) st.service].join('>');
  for (final o in [...options]..sort((a, b) => a.minutes.compareTo(b.minutes))) {
    if (o.signature == mine) continue;
    if (o.minutes + extraMinutes <= left - betterWayMinutes) return o;
  }
  return null;
}

/// The wait counted before the ride at [steps][j]: a first bus or train, a bus after a change, or a
/// change of MRT line. An option's first ride counts [firstBusWaitMinutes] or [mrtWaitMinutes].
int rideWaitMinutes(List<TripStep> steps, int j) {
  final first = nextRideIndex(steps, 0) == j;
  final ride = steps[j];
  if (ride.kind == StepKind.mrt) {
    return !first && j > 0 && steps[j - 1].kind == StepKind.mrt ? rideTransferMinutes : mrtWaitMinutes;
  }
  return first ? firstBusWaitMinutes : busChangeWaitMinutes;
}

/// [ways] without those over an MRT line that LTA's [alerts] report as disrupted now.
List<TransitOption> withoutDisrupted(List<TransitOption> ways, Map<String, dynamic>? alerts) {
  if (alerts == null || ways.isEmpty) return ways;
  final down = {
    for (final st in lineStatuses(alerts, {
      for (final o in ways)
        for (final r in o.rides)
          if (r.kind == LegKind.mrt) r.service!,
    }))
      if (st.disrupted) st.line,
  };
  return [
    for (final o in ways)
      if (!o.rides.any((r) => r.kind == LegKind.mrt && down.contains(r.service))) o,
  ];
}

// ---------------------------------------------------------------- lifts ([Favorites.needsLifts])

/// The stations of [names] where [o] boards, changes or leaves a train.
Set<String> stationsUsed(TransitOption o, Set<String> names) => {
      for (final r in o.rides)
        if (r.kind == LegKind.mrt)
          for (final name in [r.fromName, r.toName])
            if (names.contains(name)) name,
    };

/// The ways for a rider who needs lifts: [free] (without the stations with a lift out) first, then
/// the best of the [usual] ones, which may need such a station. One way per signature. The usual ones
/// as they are when there is no way without.
List<TransitOption> liftFirst(List<TransitOption> free, List<TransitOption> usual) {
  if (free.isEmpty) return usual;
  final seen = {for (final o in free) o.signature};
  return [...free, ...usual.where((o) => !seen.contains(o.signature)).take(1)];
}

/// The ways to show: [usual], or with a lift [out] on one of them, those that need no such station first
/// ([free], only asked for then).
List<TransitOption> waysFor(List<TransitOption> usual, Set<String> out, List<TransitOption> Function() free) =>
    usual.any((o) => stationsUsed(o, out).isNotEmpty) ? liftFirst(free(), usual) : usual;

/// Whether some of the time from [leave] to [at] falls in the hours without buses and trains.
bool ridesResting(DateTime leave, DateTime at) {
  for (var t = leave; t.isBefore(at); t = t.add(const Duration(minutes: 10))) {
    if (transitResting(t)) return true;
  }
  return transitResting(at);
}

/// The stations with a lift out ([out], names) on the MRT way of a trip: its [plan], or without one
/// (no station near enough) the first of the [usual] ways.
List<String> liftsInTheWay(MrtPlan? plan, List<TransitOption> usual, Set<String> out) => plan != null
    ? [
        for (final st in {plan.board.name, if (plan.via case final via?) via.name, plan.alight.name})
          if (out.contains(st)) st,
      ]
    : usual.isEmpty
        ? const []
        : stationsUsed(usual.first, out).toList();

/// A lift out on a trip: the [stations], the quickest way without any station that has one ([way],
/// null when none is found), and how many minutes longer it takes ([extra], null when not known).
typedef LiftTrip = ({List<String> stations, TransitOption? way, int? extra});

/// Null when no lift is out on the way from [from] to [to], or the trip is short enough to walk.
/// [line]: the MRT line the rider picked for this trip, if any. [alerts]: a line LTA reports as
/// disrupted is no way around.
LiftTrip? liftTrip(Place from, Place to,
    {required Set<String> out,
    required List<MrtStation> stations,
    required List<BusStop> stops,
    required BusRoutes routes,
    String? line,
    Map<String, dynamic>? alerts}) {
  if (out.isEmpty || distanceMeters(from.lat, from.lng, to.lat, to.lng) < walkInsteadMetres) return null;
  final choice = pickedMrtChoice(stations, from, to, line, routes: routes, stops: stops);
  // The net takes a moment to build, so only when it is needed.
  if (choice != null && liftsInTheWay(choice.plan, const [], out).isEmpty) return null;
  final net = TransitNet.build(stops, routes, stations);
  final usual = choice != null ? const <TransitOption>[] : transitOptions(net, from, to);
  final names = liftsInTheWay(choice?.plan, usual, out);
  if (names.isEmpty) return null;
  final way = withoutDisrupted(transitOptions(net, from, to, avoid: out), alerts).firstOrNull;
  final minutes = choice == null ? usual.first.minutes : choice.minutes;
  return (stations: names, way: way, extra: way == null || minutes == null ? null : way.minutes - minutes);
}
