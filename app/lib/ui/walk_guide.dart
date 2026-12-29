// The walk after getting off: from the bus stop or station exit to the place, as steps and a small drawn
// map. Without the route (offline, or none known) or off it: an arrow and the metres left.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';

import '../logic.dart';
import '../models.dart';
import '../providers.dart';
import '../walk.dart';
import 'place_sheet.dart';
import 'theme.dart';
import 'widgets.dart';

/// "Walk from City Hall, Exit B": opens [WalkGuidePage]. Nothing when there is no way to explain: a known
/// place (home, work, school), a few steps, or the phone's own position as the destination (never sent).
class WalkGuideButton extends ConsumerWidget {
  const WalkGuideButton({super.key, required this.from, required this.to, this.color});
  final WalkStart? from;
  final Place? to;
  final Color? color;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(stringsProvider);
    final from = this.from, to = this.to;
    if (from == null || to == null || !walkGuideFor(from, to)) return const SizedBox.shrink();
    if (to.name == s.hereNow || to.address == s.myLocation) return const SizedBox.shrink();
    return Align(
      alignment: Alignment.centerLeft,
      child: TextButton.icon(
        style: TextButton.styleFrom(
            minimumSize: const Size(48, 48), alignment: Alignment.centerLeft, foregroundColor: color),
        icon: const Icon(Icons.directions_walk),
        label: Text(s.walkGuideOpen(s.walkStart(from.name, from.exit))),
        onPressed: () => Navigator.of(context)
            .push(MaterialPageRoute<void>(builder: (_) => WalkGuidePage(from: from, to: to))),
      ),
    );
  }
}

typedef _Fix = ({double lat, double lng, double accuracy});

class WalkGuidePage extends ConsumerStatefulWidget {
  const WalkGuidePage({super.key, required this.from, required this.to});
  final WalkStart from;
  final Place to;

  /// Between two positions, while the page is open.
  static const every = Duration(seconds: 5);

  @override
  ConsumerState<WalkGuidePage> createState() => _WalkGuidePageState();
}

class _WalkGuidePageState extends ConsumerState<WalkGuidePage> with WidgetsBindingObserver {
  Timer? _timer;
  bool _asking = false, _allowed = false, _shown = true;

  /// The last position, the one [_course] is measured from, and the way the rider walks in degrees.
  _Fix? _me, _mark;
  double? _course;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _begin(ask: false);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _shown = state == AppLifecycleState.resumed;
    _timer?.cancel();
    if (_shown) _begin(ask: false);
  }

  /// Starts showing where the rider is. The permission is only asked for by the button.
  Future<void> _begin({required bool ask}) async {
    final messenger = ask ? ScaffoldMessenger.of(context) : null;
    final s = ref.read(stringsProvider);
    var ok = false;
    try {
      var p = await Geolocator.checkPermission();
      if (ask && p == LocationPermission.denied) p = await Geolocator.requestPermission();
      ok = p == LocationPermission.always || p == LocationPermission.whileInUse;
    } on Object {
      ok = false;
    }
    if (!mounted) return;
    if (ok != _allowed) setState(() => _allowed = ok);
    if (!ok) {
      messenger?.showSnackBar(SnackBar(content: Text(s.walkGuideNoLocation)));
      return;
    }
    await _look();
  }

  /// One position, then the next in [WalkGuidePage.every]. One-off requests only: a stream opened here
  /// would be shared with Wake me and Bus arriving (see `freshFix`).
  Future<void> _look() async {
    _timer?.cancel();
    if (_asking) return;
    _asking = true;
    try {
      final p = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 15)));
      final me = (lat: p.latitude, lng: p.longitude, accuracy: p.accuracy);
      if (mounted) {
        setState(() {
          final course = walkCourse(_mark, me);
          if (course != null) _course = course;
          if (_mark == null || course != null) _mark = me;
          _me = me;
        });
      }
    } on Object {
      // No position this time: the steps stay, and the next try may have one.
    }
    _asking = false;
    if (mounted && _shown) _timer = Timer(WalkGuidePage.every, _look);
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(stringsProvider);
    final t = Theme.of(context).textTheme;
    final from = widget.from, to = widget.to;
    final name = placeTitle(s.placeLabel, to);
    final answer = ref.watch(walkRouteProvider((from.lat, from.lng, to.lat, to.lng)));
    final route = answer.value;
    final me = _me;
    final left = me == null ? null : distanceMeters(me.lat, me.lng, to.lat, to.lng);
    final there = left != null && left <= walkThereMetres;
    final progress = route == null || me == null ? null : walkProgress(route, me.lat, me.lng);
    // Far from the walk, the rider is still on the way to it: the steps as a plan, no position.
    final near = progress != null && progress.off <= walkFarMetres;
    final onRoute = near && progress.onRoute;
    final step = onRoute ? progress.step : null;

    final Widget now;
    if (there) {
      now = _Now(icon: Icons.flag, title: s.walkGuideThere(name), sub: s.walkGuideThereSub);
    } else if (answer.isLoading) {
      now = Panel(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [Text(s.walkGuideLoading, style: t.bodyLarge), const SizedBox(height: 10), const LinearProgressIndicator()],
          ),
        ),
      );
    } else if (route != null && onRoute) {
      final last = step! == route.steps.length - 1;
      final next = last ? null : route.steps[step + 1];
      now = _Now(
        icon: next == null ? Icons.flag : walkTurnIcon(next.turn),
        title: s.walkGuideIn(s.metres(_round(progress.left)), next == null ? name : s.walkTurn(next.turn, next.road)),
        sub: next == null ? null : s.walkGuideThen(s.metres(_round(next.metres))),
      );
    } else if (route != null && !near) {
      now = _Now(
          icon: Icons.directions_walk,
          title: s.walkGuideTotal(s.metres(route.metres), route.minutes),
          sub: s.walkGuideFrom(s.walkStart(from.name, from.exit)));
    } else {
      // The arrow: no route, or the rider is on another road.
      final why = route != null ? s.walkGuideOff : answer.hasError ? s.walkGuideOffline : s.walkGuideNone;
      now = _Arrow(why: why, name: name, me: me, course: _course, to: to, from: from);
    }

    return Scaffold(
      appBar: AppBar(title: Text(s.stepWalkTo(name))),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
          children: [
            Semantics(liveRegion: true, child: now),
            if (!_allowed) ...[
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                icon: const Icon(Icons.my_location),
                label: Text(s.walkGuideShowMe),
                onPressed: () => _begin(ask: true),
              ),
              const SizedBox(height: 14),
            ],
            if (answer.hasError)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                  icon: const Icon(Icons.refresh),
                  label: Text(s.retry),
                  onPressed: () => ref.invalidate(walkRouteProvider),
                ),
              ),
            if (route != null) ...[
              Panel(
                child: Semantics(
                  label: s.walkGuideMap(name),
                  image: true,
                  excludeSemantics: true,
                  child: AspectRatio(
                    aspectRatio: 1.5,
                    child: CustomPaint(
                      painter: WalkMapPainter(
                        route: route,
                        me: near ? (me!.lat, me.lng) : null,
                        step: step ?? 0,
                        ink: DL.edge(context),
                        muted: DL.muted(context),
                        line: DL.goText(context),
                        north: t.labelMedium!.copyWith(color: DL.muted(context)),
                      ),
                    ),
                  ),
                ),
              ),
              Panel(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(8, 10, 8, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _Row(icon: Icons.trip_origin, text: s.walkGuideStart(s.walkStart(from.name, from.exit))),
                      for (final (i, x) in route.steps.indexed)
                        _Row(
                            icon: walkTurnIcon(x.turn),
                            text: s.walkTurn(x.turn, x.road),
                            sub: s.metres(x.metres),
                            on: i == step,
                            done: step != null && i < step),
                      _Row(icon: Icons.flag, text: name, on: there),
                    ],
                  ),
                ),
              ),
            ],
            Text(route == null ? s.walkGuidePrivate : s.walkGuideNote, style: t.bodySmall),
            if (route != null) Text(s.oneMapCredit, style: t.bodySmall),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                icon: const Icon(Icons.map_outlined),
                label: Text(s.routeInMaps),
                onPressed: () => openDirections(to.lat, to.lng, mode: 'walking'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Metres as they are said while walking: to the next 10.
double _round(double m) => m < 10 ? 10 : (m / 10).round() * 10.0;

IconData walkTurnIcon(WalkTurn turn) => switch (turn) {
      WalkTurn.start => Icons.directions_walk,
      WalkTurn.straight => Icons.straight,
      WalkTurn.slightLeft => Icons.turn_slight_left,
      WalkTurn.left => Icons.turn_left,
      WalkTurn.slightRight => Icons.turn_slight_right,
      WalkTurn.right => Icons.turn_right,
      WalkTurn.back => Icons.u_turn_left,
      WalkTurn.stairs => Icons.stairs_outlined,
    };

/// What to do now, large.
class _Now extends StatelessWidget {
  const _Now({required this.icon, required this.title, this.sub});
  final IconData icon;
  final String title;
  final String? sub;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Panel(
      color: DL.mint,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Icon(icon, size: 44, color: DL.ink),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: t.titleLarge?.copyWith(color: DL.ink)),
                  if (sub != null) Text(sub!, style: t.bodyMedium?.copyWith(color: DL.ink)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The straight line to the place: the metres, and which way. The arrow turns with the way the rider
/// walks, worked out from two positions; standing still it is a compass direction in words.
class _Arrow extends ConsumerWidget {
  const _Arrow({required this.why, required this.name, required this.me, required this.course, required this.to, required this.from});
  final String why;
  final String name;
  final _Fix? me;
  final double? course;
  final Place to;
  final WalkStart from;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(stringsProvider);
    final t = Theme.of(context).textTheme;
    final lat = me?.lat ?? from.lat, lng = me?.lng ?? from.lng;
    final metres = s.metres(_round(distanceMeters(lat, lng, to.lat, to.lng)));
    final (east, north) = offsetMetres(lat, lng, to.lat, to.lng);
    final compass = s.compassNames[compass8(east, north)];
    final turn = me == null || course == null ? null : (bearingTo(lat, lng, to.lat, to.lng) - course!) * math.pi / 180;
    return Panel(
      color: DL.mint,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            ExcludeSemantics(
              child: turn == null
                  ? const Icon(Icons.explore_outlined, size: 56, color: DL.ink)
                  : Transform.rotate(angle: turn, child: const Icon(Icons.navigation, size: 56, color: DL.ink)),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(me == null ? s.walkGuideFromStart(metres, compass, s.walkStart(from.name, from.exit)) : s.walkGuideStraight(metres, compass),
                      style: t.titleLarge?.copyWith(color: DL.ink)),
                  const SizedBox(height: 2),
                  Text(why, style: t.bodyMedium?.copyWith(color: DL.ink)),
                  if (me != null)
                    Text(turn == null ? s.walkGuideMove : s.walkGuideArrow, style: t.bodyMedium?.copyWith(color: DL.ink)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.icon, required this.text, this.sub, this.on = false, this.done = false});
  final IconData icon;
  final String text;
  final String? sub;
  final bool on;
  final bool done;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final color = on ? DL.ink : done ? DL.muted(context) : null;
    return MergeSemantics(
      child: Semantics(
        selected: on,
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 2),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          decoration: BoxDecoration(
            color: on ? DL.amber : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: on ? DL.edge(context) : Colors.transparent, width: 2),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, color: color),
              const SizedBox(width: 12),
              Expanded(child: Text(text, style: (on ? t.titleSmall : t.bodyLarge)?.copyWith(color: color))),
              if (sub != null) ...[
                const SizedBox(width: 8),
                Text(sub!, style: t.bodyMedium?.copyWith(color: color ?? DL.muted(context))),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// The route drawn on its own, north up: the line, a dot at each turn (the next one filled), the start, the place
/// and the rider. No map tiles: nothing more is asked from anywhere.
class WalkMapPainter extends CustomPainter {
  WalkMapPainter({
    required this.route,
    required this.me,
    required this.step,
    required this.ink,
    required this.muted,
    required this.line,
    required this.north,
  });
  final WalkRoute route;
  final (double, double)? me;
  final int step;
  final Color ink, muted, line;
  final TextStyle north;

  @override
  void paint(Canvas canvas, Size size) {
    final (lat0, lng0) = route.line.first;
    Offset flat((double, double) p) {
      final (x, y) = offsetMetres(lat0, lng0, p.$1, p.$2);
      return Offset(x, -y);
    }

    final points = [for (final p in route.line) flat(p)];
    var box = Rect.fromPoints(points.first, points.first);
    for (final p in [...points, if (me case final m?) flat(m)]) {
      box = box.expandToInclude(Rect.fromPoints(p, p));
    }
    const pad = 28.0;
    // A straight walk has no width: at least 60 m, so it is not blown up.
    final scale = math.min((size.width - 2 * pad) / math.max(box.width, 60), (size.height - 2 * pad) / math.max(box.height, 60));
    Offset at(Offset p) => (p - box.center) * scale + size.center(Offset.zero);

    final path = Path()..addPolygon([for (final p in points) at(p)], false);
    Paint stroke(Color c, double w) => Paint()
      ..color = c
      ..style = PaintingStyle.stroke
      ..strokeWidth = w
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas
      ..drawPath(path, stroke(ink, 10))
      ..drawPath(path, stroke(line, 6));
    void dot(Offset p, double r, Color fill) => canvas
      ..drawCircle(p, r, Paint()..color = ink)
      ..drawCircle(p, r - 2.5, Paint()..color = fill);
    for (var i = 1; i < route.steps.length; i++) {
      dot(at(flat((route.steps[i].lat, route.steps[i].lng))), 7, i == step + 1 ? DL.amber : DL.card);
    }
    dot(at(points.first), 8, DL.card);
    final end = at(points.last);
    dot(end, 11, DL.stop);
    canvas.drawCircle(end, 3.5, Paint()..color = DL.card);
    if (me case final m?) {
      final p = at(flat(m));
      canvas.drawCircle(p, 16, Paint()..color = DL.sky.withValues(alpha: 0.7));
      dot(p, 9, DL.teal);
    }
    final n = TextPainter(text: TextSpan(text: 'N ↑', style: north), textDirection: TextDirection.ltr)..layout();
    n.paint(canvas, Offset(size.width - n.width - 10, 8));
    n.dispose();
  }

  @override
  bool shouldRepaint(WalkMapPainter old) =>
      old.route != route || old.me != me || old.step != step || old.ink != ink || old.line != line;
}
