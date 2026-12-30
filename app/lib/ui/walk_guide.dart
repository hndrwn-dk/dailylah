// The walk after getting off: from the bus stop or station exit to the place, on OneMap's street map with the
// steps on a sheet below, and the next turn on top while walking. Without the route (offline, or none known) or off it: an arrow and the metres left.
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
import 'walk_map.dart';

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

    // The plan needs no banner: its total and steps are on the sheet.
    final Widget? now;
    if (there) {
      now = _Now(icon: Icons.flag, title: s.walkGuideThere(name), sub: s.walkGuideThereSub);
    } else if (answer.isLoading) {
      now = _Banner(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(s.walkGuideLoading, style: t.bodyLarge?.copyWith(color: DL.ink)),
            const SizedBox(height: 10),
            const LinearProgressIndicator(),
          ],
        ),
      );
    } else if (route != null && onRoute) {
      final next = step! + 1 < route.steps.length ? route.steps[step + 1] : null;
      now = _Now(
        icon: next == null ? Icons.flag : walkTurnIcon(next.turn),
        title: s.walkGuideIn(s.metres(_round(progress.left)), next == null ? name : s.walkTurn(next.turn, next.road)),
        sub: next == null ? null : s.walkGuideThen(s.metres(_round(next.metres)), step + 2 == route.steps.length ? name : null),
      );
    } else if (route != null && !near) {
      now = null;
    } else {
      // The arrow: no route, or the rider is on another road.
      final why = route != null ? s.walkGuideOff : answer.hasError ? s.walkGuideOffline : s.walkGuideNone;
      now = _Arrow(why: why, name: name, me: me, course: _course, to: to, from: from);
    }

    final showMe = _allowed
        ? null
        : OutlinedButton.icon(
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            icon: const Icon(Icons.my_location),
            label: Text(s.walkGuideShowMe),
            onPressed: () => _begin(ask: true),
          );
    final notes = [
      Text(route == null ? s.walkGuidePrivate : s.walkGuideNote, style: t.bodySmall),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
          icon: const Icon(Icons.map_outlined),
          label: Text(s.routeInMaps),
          onPressed: () => openDirections(to.lat, to.lng, mode: 'walking'),
        ),
      ),
    ];

    final Widget body;
    if (route == null) {
      body = Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (showMe != null) ...[showMe, const SizedBox(height: 14)],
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
            ...notes,
          ],
        ),
      );
    } else {
      final metresLeft = onRoute ? math.max(0.0, route.metres - progress.done) : route.metres;
      final minutes = math.max(1, (metresLeft / 80).round());
      body = _MapAndSheet(
        map: WalkMap(
          route: route,
          label: s.walkGuideMap(name),
          start: from.exit == null ? from.name : s.walkExit(from.exit!),
          me: near ? (lat: me!.lat, lng: me.lng, course: _course) : null,
          done: onRoute ? progress.done : 0,
          next: (step ?? 0) + 1,
          overlap: _sheetLap,
        ),
        sheet: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!there) ...[
              Text(onRoute ? s.walkGuideLeft(minutes) : s.walkMin(minutes), style: t.headlineSmall),
              Text(
                  onRoute ? s.metres(_round(metresLeft)) : s.walkGuideFrom(s.metres(route.metres), s.walkStart(from.name, from.exit)),
                  style: t.bodyMedium?.copyWith(color: DL.muted(context))),
              const SizedBox(height: 8),
            ],
            for (final (i, x) in route.steps.indexed)
              _Row(
                  icon: i == 0 && x.turn == WalkTurn.start ? Icons.straight : walkTurnIcon(x.turn),
                  text: s.walkTurn(x.turn, x.road, heading: x.heading),
                  sub: s.metres(_round(x.metres)),
                  // What comes next is marked, as in the banner; what is behind or under way fades.
                  on: !there && step != null && i == step + 1,
                  done: there || (step != null && i <= step)),
            _Row(icon: Icons.flag, text: name, on: there || step == route.steps.length - 1),
            const SizedBox(height: 10),
            if (showMe != null) ...[showMe, const SizedBox(height: 12)],
            ...notes,
          ],
        ),
      );
    }

    final banner = now == null ? null : Semantics(liveRegion: true, child: now);
    // The next turn stays in view while the steps scroll, unless it would take most of a small screen.
    final media = MediaQuery.of(context);
    final pinned = media.size.height >= 560 && media.textScaler.scale(1) <= 1.3;
    return Scaffold(
      appBar: AppBar(title: Text(s.stepWalkTo(name))),
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (banner != null && pinned) banner,
            Expanded(
              child: ListView(padding: EdgeInsets.zero, children: [if (banner != null && !pinned) banner, body]),
            ),
          ],
        ),
      ),
    );
  }
}

/// How far the sheet lies over the map.
const _sheetLap = 20.0;

/// The street map from edge to edge, and the sheet with the steps lying over its lower end.
class _MapAndSheet extends StatelessWidget {
  const _MapAndSheet({required this.map, required this.sheet});
  final Widget map;
  final Widget sheet;

  @override
  Widget build(BuildContext context) {
    final height = (MediaQuery.sizeOf(context).height * 0.48).clamp(220.0, 440.0);
    final edge = BorderSide(color: DL.edge(context), width: 2.5);
    const round = BorderRadius.vertical(top: Radius.circular(22));
    return Stack(
      children: [
        Positioned(top: 0, left: 0, right: 0, height: height, child: map),
        Container(
          margin: EdgeInsets.only(top: height - _sheetLap),
          decoration: ShapeDecoration(
            color: Theme.of(context).colorScheme.surfaceContainerLowest,
            shape: RoundedRectangleBorder(borderRadius: round, side: edge),
          ),
          padding: const EdgeInsets.fromLTRB(16, 18, 16, 24),
          child: sheet,
        ),
      ],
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

/// The strip on top of the page: what to do now.
class _Banner extends StatelessWidget {
  const _Banner({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final edge = BorderSide(color: DL.edge(context), width: 2.5);
    return Container(
      decoration: BoxDecoration(color: DL.mint, border: Border(top: edge, bottom: edge)),
      padding: const EdgeInsets.all(16),
      child: child,
    );
  }
}

/// What to do now, large.
class _Now extends StatelessWidget {
  const _Now({required this.icon, required this.title, this.sub});
  final IconData icon;
  final String title;
  final String? sub;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return _Banner(
      child: Row(
        children: [
          Icon(icon, size: 48, color: DL.ink),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: t.headlineSmall?.copyWith(color: DL.ink)),
                if (sub != null) Text(sub!, style: t.bodyMedium?.copyWith(color: DL.ink)),
              ],
            ),
          ),
        ],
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
    return _Banner(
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
