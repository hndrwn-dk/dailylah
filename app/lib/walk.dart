// The walk after getting off: OneMap's walking route from the bus stop or station exit to the place,
// and where the phone is along it. Pure Dart: no Flutter, no I/O. The phone's position is only used
// here, on the phone.
import 'dart:math' as math;

import 'data.dart';
import 'logic.dart';
import 'models.dart';

/// Shorter than this in a straight line there is nothing to explain, longer is not a last walk
/// (the server refuses it too).
const walkGuideMinMetres = 40.0;
const walkGuideMaxMetres = 3000.0;

/// Further from the line than this, the rider is on another road.
const walkOffMetres = 60.0;

/// Further than this, the rider is not on the walk yet (on the bus, say).
const walkFarMetres = 500.0;

/// This close to the place, it is there.
const walkThereMetres = 40.0;

/// Wiggles of the line up to this far to the side are no turns (a kerb, the corner of a building).
const walkWiggleMetres = 12.0;

/// A piece shorter than this between two turns is part of one turn (crossing a road, say).
const walkShortMetres = 30.0;

/// A bend this far from any turn of OneMap's is the path itself bending: nothing to choose there.
const walkBendMetres = 35.0;

/// Two positions at least this far apart say which way the rider walks.
const walkCourseMetres = 12.0;

/// Where the walk starts: a bus stop, or an [exit] of a station (null: the station itself, for one
/// whose exits are not known). Never the phone's position.
typedef WalkStart = ({String name, String? exit, double lat, double lng});

WalkStart walkFromStop(BusStop stop) => (name: stop.name, exit: null, lat: stop.lat, lng: stop.lng);

/// The exit of [st] nearest to [to] in a straight line.
WalkStart walkFromStation(MrtStation st, Place to) {
  StationExit? best;
  var bestD = double.infinity;
  for (final e in st.exits) {
    final d = distanceMeters(e.lat, e.lng, to.lat, to.lng);
    if (d < bestD) {
      bestD = d;
      best = e;
    }
  }
  return (name: st.name, exit: best?.label, lat: best?.lat ?? st.lat, lng: best?.lng ?? st.lng);
}

/// The start of the walk after the ride that ends at node [id] of the bus and MRT network: a stop code,
/// or `mrt:<station name>`. Null when it is not known.
WalkStart? walkFromNode(String id, Place to, Map<String, BusStop> stops, List<MrtStation> stations) {
  if (id.startsWith('mrt:')) {
    final name = id.substring(4);
    final st = stations.where((x) => x.name == name).firstOrNull;
    return st == null ? null : walkFromStation(st, to);
  }
  final stop = stops[id];
  return stop == null ? null : walkFromStop(stop);
}

/// Whether to offer the way: to a place the rider picked for the day or searched. Home, work and school are
/// known ways (and their address is not sent for this).
bool walkGuideFor(WalkStart from, Place to) {
  if (to.kind != PlaceKind.other || !to.hasPosition) return false;
  final d = distanceMeters(from.lat, from.lng, to.lat, to.lng);
  return d >= walkGuideMinMetres && d <= walkGuideMaxMetres;
}

/// What to do at the start of a step.
enum WalkTurn { start, straight, slightLeft, left, slightRight, right, back, stairs }

/// One step: the [turn], the [road] it is on ('' when it has no name), and how far until the next one.
class WalkStep {
  const WalkStep(
      {required this.turn, required this.road, required this.metres, required this.lat, required this.lng, this.heading});
  final WalkTurn turn;
  final String road;
  final double metres;
  final double lat;
  final double lng;

  /// The way it goes, 0 to 7 from north clockwise (`compass8`); null when not known.
  final int? heading;
}

class WalkRoute {
  const WalkRoute({required this.metres, required this.line, required this.steps});
  final double metres;
  final List<(double, double)> line;
  final List<WalkStep> steps;

  int get minutes => math.max(1, (metres / 80).round());
}

WalkTurn _turn(String t, {required bool first}) {
  final x = t.toLowerCase().replaceAll(RegExp(r'[^a-z]'), '');
  if (x.contains('stair') || x.contains('elevator') || x.contains('lift')) return WalkTurn.stairs;
  if (x.contains('uturn')) return WalkTurn.back;
  // On the first step the rider's own direction is not known, so "left" would mean nothing.
  if (first) return WalkTurn.start;
  if (x.contains('slight') && x.contains('left')) return WalkTurn.slightLeft;
  if (x.contains('slight') && x.contains('right')) return WalkTurn.slightRight;
  if (x.contains('left')) return WalkTurn.left;
  if (x.contains('right')) return WalkTurn.right;
  return WalkTurn.straight;
}

/// "STAMFORD ROAD" as "Stamford Road"; '' for a path without a name.
String _road(String r) {
  final t = r.trim();
  if (t.isEmpty || RegExp(r'^(null|nan|unnamed.*|path|footway|sidewalk|steps)$', caseSensitive: false).hasMatch(t)) return '';
  return t == t.toUpperCase() ? titleCase(t) : t;
}

/// The answer of /v1/walk; null when OneMap knows no route. Throws a [FormatException] for one that
/// cannot be read.
WalkRoute? parseWalk(Map<String, dynamic> body) {
  if (body.containsKey('data') && body['data'] == null) return null;
  final data = body['data'];
  if (data is! Map || data['line'] is! String || data['steps'] is! List || data['metres'] is! num) {
    throw const FormatException('walk');
  }
  final line = decodePolyline(data['line'] as String);
  final steps = <WalkStep>[];
  for (final s in data['steps'] as List) {
    if (s is! Map || s['la'] is! num || s['lo'] is! num || s['m'] is! num) throw const FormatException('walk step');
    steps.add(WalkStep(
      turn: _turn('${s['t'] ?? ''}', first: steps.isEmpty),
      road: _road('${s['r'] ?? ''}'),
      metres: (s['m'] as num).toDouble(),
      lat: (s['la'] as num).toDouble(),
      lng: (s['lo'] as num).toDouble(),
    ));
  }
  if (line.length < 2 || steps.isEmpty) throw const FormatException('walk line');
  return WalkRoute(metres: (data['metres'] as num).toDouble(), line: line, steps: walkSteps(line, steps));
}

/// The turns a person makes on [line], in place of OneMap's own [raw] ones: those cut a walk into pieces of a
/// few metres at every kerb and crossing ("left, right, keep left, left, left" to cross one road). Read from the
/// shape of the line: wiggles up to [walkWiggleMetres] are straight on, and a piece under [walkShortMetres]
/// between two turns belongs to them. [raw] still says where the stairs are and what a road is called.
List<WalkStep> walkSteps(List<(double, double)> line, List<WalkStep> raw) {
  final (lat0, lng0) = line.first;
  final xy = [for (final p in line) offsetMetres(lat0, lng0, p.$1, p.$2)];
  double gap(int a, int b) => math.sqrt(math.pow(xy[b].$1 - xy[a].$1, 2) + math.pow(xy[b].$2 - xy[a].$2, 2));
  final along = [0.0];
  for (var i = 1; i < xy.length; i++) {
    along.add(along.last + gap(i - 1, i));
  }
  final total = along.last;
  if (total == 0) return raw;

  // The corners of the line without its wiggles (Douglas-Peucker).
  final keep = {0, xy.length - 1};
  void corners(int a, int b) {
    final (ax, ay) = xy[a];
    final dx = xy[b].$1 - ax, dy = xy[b].$2 - ay, len2 = dx * dx + dy * dy;
    var far = walkWiggleMetres, at = -1;
    for (var i = a + 1; i < b; i++) {
      final px = xy[i].$1 - ax, py = xy[i].$2 - ay;
      final f = len2 == 0 ? 0.0 : ((px * dx + py * dy) / len2).clamp(0.0, 1.0);
      final d = math.sqrt(math.pow(px - f * dx, 2) + math.pow(py - f * dy, 2));
      if (d > far) {
        far = d;
        at = i;
      }
    }
    if (at < 0) return;
    keep.add(at);
    corners(a, at);
    corners(at, b);
  }

  corners(0, xy.length - 1);
  final cuts = keep.toList()..sort();
  // The stretches between the corners, each with its own direction; the short ones go into their neighbours.
  final legs = [for (var i = 0; i + 1 < cuts.length; i++) (from: cuts[i], to: cuts[i + 1], way: _way(xy[cuts[i]], xy[cuts[i + 1]]))];
  double metres(({int from, int to, double way}) l) => along[l.to] - along[l.from];
  while (legs.length > 1) {
    var i = 0;
    for (var k = 1; k < legs.length; k++) {
      if (metres(legs[k]) < metres(legs[i])) i = k;
    }
    if (metres(legs[i]) >= walkShortMetres) break;
    if (i == 0) {
      legs[1] = (from: legs[0].from, to: legs[1].to, way: legs[1].way);
    } else {
      legs[i - 1] = (from: legs[i - 1].from, to: legs[i].to, way: legs[i - 1].way);
    }
    legs.removeAt(i);
  }

  final turns = [for (final s in raw) alongLine(line, s.lat, s.lng).along];
  final stairs = [
    for (final s in raw)
      if (s.turn == WalkTurn.stairs) alongLine(line, s.lat, s.lng).along
  ];
  // Every start of a step: metres along the line, what to do there, the direction after it.
  final starts = <({double at, WalkTurn turn, double way})>[];
  for (final (i, l) in legs.indexed) {
    final turn = i == 0 ? WalkTurn.start : _turnBy(l.way - legs[i - 1].way);
    final at = along[l.from];
    if (i > 0 && !turns.any((x) => (x - at).abs() <= walkBendMetres)) continue;
    if (turn == WalkTurn.straight && _roadOn(line, raw, at, along[l.to]) == _roadOn(line, raw, along[legs[i - 1].from], at)) continue;
    starts.add((at: at, turn: turn, way: l.way));
  }
  for (final at in stairs) {
    final way = legs.lastWhere((l) => along[l.from] <= at + 1, orElse: () => legs.first).way;
    // Stairs at a corner, or right at the start, take its place: they are what the rider has to find.
    starts
      ..removeWhere((x) => (x.at - at).abs() < walkShortMetres && (x.at > 0 || at < 1))
      ..add((at: at, turn: WalkTurn.stairs, way: way));
  }
  starts.sort((a, b) => a.at.compareTo(b.at));
  return [
    for (final (i, x) in starts.indexed)
      () {
        final end = i + 1 < starts.length ? starts[i + 1].at : total;
        final (lat, lng) = _pointAt(line, along, x.at);
        return WalkStep(
            turn: x.turn, road: _roadOn(line, raw, x.at, end), metres: end - x.at, lat: lat, lng: lng, heading: (x.way / 45).round() % 8);
      }(),
  ];
}

/// The direction from [a] to [b] (metres east, north) in degrees, 0 north, 90 east.
double _way((double, double) a, (double, double) b) => (math.atan2(b.$1 - a.$1, b.$2 - a.$2) * 180 / math.pi + 360) % 360;

/// The turn for a change of direction in degrees, clockwise.
WalkTurn _turnBy(double degrees) {
  final d = (degrees + 540) % 360 - 180;
  return switch (d.abs()) {
    < 30 => WalkTurn.straight,
    < 55 => d < 0 ? WalkTurn.slightLeft : WalkTurn.slightRight,
    < 155 => d < 0 ? WalkTurn.left : WalkTurn.right,
    _ => WalkTurn.back,
  };
}

/// The road that most of the walk from [a] to [b] metres is on; '' when most of it has no name.
String _roadOn(List<(double, double)> line, List<WalkStep> raw, double a, double b) {
  final on = <String, double>{};
  for (final (i, s) in raw.indexed) {
    final from = i == 0 ? 0.0 : alongLine(line, s.lat, s.lng).along;
    final to = i + 1 < raw.length ? alongLine(line, raw[i + 1].lat, raw[i + 1].lng).along : double.infinity;
    final m = math.min(b, to) - math.max(a, from);
    if (m > 0) on[s.road] = (on[s.road] ?? 0) + m;
  }
  return on.isEmpty ? '' : on.entries.reduce((x, y) => y.value > x.value ? y : x).key;
}

/// The point [at] metres along [line], whose points are [along] metres from the start.
(double, double) _pointAt(List<(double, double)> line, List<double> along, double at) {
  for (var i = 1; i < line.length; i++) {
    if (along[i] < at) continue;
    final len = along[i] - along[i - 1], f = len == 0 ? 0.0 : (at - along[i - 1]) / len;
    return (line[i - 1].$1 + (line[i].$1 - line[i - 1].$1) * f, line[i - 1].$2 + (line[i].$2 - line[i - 1].$2) * f);
  }
  return line.last;
}

/// The points (lat, lng) of an encoded polyline (5 decimals).
List<(double, double)> decodePolyline(String text) {
  final out = <(double, double)>[];
  var i = 0, lat = 0, lng = 0;
  int next() {
    var shift = 0, value = 0;
    while (true) {
      if (i >= text.length || shift > 30) throw const FormatException('polyline');
      final b = text.codeUnitAt(i++) - 63;
      if (b < 0 || b > 63) throw const FormatException('polyline');
      value |= (b & 31) << shift;
      shift += 5;
      if (b < 32) break;
    }
    return value.isOdd ? ~(value >> 1) : value >> 1;
  }

  while (i < text.length) {
    lat += next();
    lng += next();
    out.add((lat / 1e5, lng / 1e5));
  }
  return out;
}

/// The point of [line] nearest to (lat, lng): metres along the line, and metres away from it.
({double along, double off}) alongLine(List<(double, double)> line, double lat, double lng) {
  var best = (along: 0.0, off: double.infinity);
  var done = 0.0;
  for (var i = 0; i + 1 < line.length; i++) {
    final (ax, ay) = offsetMetres(lat, lng, line[i].$1, line[i].$2);
    final (bx, by) = offsetMetres(lat, lng, line[i + 1].$1, line[i + 1].$2);
    final dx = bx - ax, dy = by - ay;
    final len2 = dx * dx + dy * dy;
    final len = math.sqrt(len2);
    final f = len2 == 0 ? 0.0 : (-(ax * dx + ay * dy) / len2).clamp(0.0, 1.0);
    final x = ax + f * dx, y = ay + f * dy;
    final off = math.sqrt(x * x + y * y);
    // Clearly nearer only: where the line passes the same spot twice, the earlier pass counts.
    if (off < best.off - 1) best = (along: done + f * len, off: off);
    done += len;
  }
  return best;
}

/// Where the rider is on [route]: the [step] being walked, the metres [left] of it and [done] since the start. [onRoute] is
/// false on another road, [off] metres away ([walkOffMetres]).
({int step, double left, double done, double off, bool onRoute}) walkProgress(WalkRoute route, double lat, double lng) {
  final me = alongLine(route.line, lat, lng);
  final starts = [for (final s in route.steps) alongLine(route.line, s.lat, s.lng).along];
  var step = 0;
  for (var i = 1; i < starts.length; i++) {
    // A turn counts as taken a few metres early: a position is seldom better than that.
    if (me.along >= starts[i] - 5) step = i;
  }
  final end = step + 1 < starts.length ? starts[step + 1] : alongLine(route.line, route.line.last.$1, route.line.last.$2).along;
  return (step: step, left: math.max(0, end - me.along), done: me.along, off: me.off, onRoute: me.off <= walkOffMetres);
}

/// The direction from one point to another in degrees, 0 north, 90 east.
double bearingTo(double lat, double lng, double toLat, double toLng) {
  final (x, y) = offsetMetres(lat, lng, toLat, toLng);
  return (math.atan2(x, y) * 180 / math.pi + 360) % 360;
}

/// Which way the rider walks, in degrees, from two positions; null while they stand still, or when the
/// step between them is no larger than the positions are rough.
double? walkCourse(({double lat, double lng, double accuracy})? before, ({double lat, double lng, double accuracy}) now) {
  if (before == null) return null;
  final d = distanceMeters(before.lat, before.lng, now.lat, now.lng);
  if (d < math.max(walkCourseMetres, math.min(now.accuracy, 30))) return null;
  return bearingTo(before.lat, before.lng, now.lat, now.lng);
}
