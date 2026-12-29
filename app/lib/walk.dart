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
  const WalkStep({required this.turn, required this.road, required this.metres, required this.lat, required this.lng});
  final WalkTurn turn;
  final String road;
  final double metres;
  final double lat;
  final double lng;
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
    final step = WalkStep(
      turn: _turn('${s['t'] ?? ''}', first: steps.isEmpty),
      road: _road('${s['r'] ?? ''}'),
      metres: (s['m'] as num).toDouble(),
      lat: (s['la'] as num).toDouble(),
      lng: (s['lo'] as num).toDouble(),
    );
    // Straight on along the same road, or a few metres of nothing, is no step of its own.
    final last = steps.lastOrNull;
    if (last != null && step.turn == WalkTurn.straight && (step.road == last.road || step.road.isEmpty)) {
      steps.last = WalkStep(turn: last.turn, road: last.road, metres: last.metres + step.metres, lat: last.lat, lng: last.lng);
    } else {
      steps.add(step);
    }
  }
  if (line.length < 2 || steps.isEmpty) throw const FormatException('walk line');
  return WalkRoute(metres: (data['metres'] as num).toDouble(), line: line, steps: steps);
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

/// Where the rider is on [route]: the [step] being walked, and the metres [left] of it. [onRoute] is
/// false on another road, [off] metres away ([walkOffMetres]).
({int step, double left, double off, bool onRoute}) walkProgress(WalkRoute route, double lat, double lng) {
  final me = alongLine(route.line, lat, lng);
  final starts = [for (final s in route.steps) alongLine(route.line, s.lat, s.lng).along];
  var step = 0;
  for (var i = 1; i < starts.length; i++) {
    // A turn counts as taken a few metres early: a position is seldom better than that.
    if (me.along >= starts[i] - 5) step = i;
  }
  final end = step + 1 < starts.length ? starts[step + 1] : alongLine(route.line, route.line.last.$1, route.line.last.$2).along;
  return (step: step, left: math.max(0, end - me.along), off: me.off, onRoute: me.off <= walkOffMetres);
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
