// The street map of the last walk: OneMap's map tiles with the route, the rider and the place drawn over them.
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../logic.dart';
import '../walk.dart';
import 'place_sheet.dart';
import 'theme.dart';

/// Where the rider is, and the way they walk in degrees (null while not known).
typedef WalkMe = ({double lat, double lng, double? course});

const _maxZoom = 19;
const _tile = 256.0;

/// A OneMap map tile. Which tiles are asked for follows from the route alone ([walkFrame]), never from where
/// the rider is: the position is only drawn on the phone.
String oneMapTile(int z, int x, int y, {required bool dark}) =>
    'https://www.onemap.gov.sg/maps/tiles/${dark ? 'Night_HD' : 'Default_HD'}/$z/$x/$y.png';

/// A point on the world map at [zoom], in pixels.
Offset worldPixels(double lat, double lng, num zoom) {
  final size = _tile * math.pow(2, zoom);
  final r = lat * math.pi / 180;
  return Offset((lng + 180) / 360 * size, (1 - math.log(math.tan(r) + 1 / math.cos(r)) / math.pi) / 2 * size);
}

/// The part of the map to show: tiles of zoom [z] drawn [scale] times their size, with the world point
/// [origin] (pixels at [z]) in the top left corner.
typedef MapFrame = ({int z, double scale, Offset origin});

/// Fits [line] into [size], [pad] free on each side.
MapFrame walkFrame(List<(double, double)> line, Size size, EdgeInsets pad) {
  Rect? box;
  for (final p in line) {
    final o = worldPixels(p.$1, p.$2, 0);
    box = box?.expandToInclude(Rect.fromPoints(o, o)) ?? Rect.fromPoints(o, o);
  }
  final room = Size(math.max(40, size.width - pad.horizontal), math.max(40, size.height - pad.vertical));
  // At most 18.5: a walk of 50 m still shows the streets around it.
  final most = math.pow(2, 18.5).toDouble();
  final fit = math.min(most, math.min(room.width / math.max(box!.width, 1e-9), room.height / math.max(box.height, 1e-9)));
  final zoom = math.log(fit) / math.ln2;
  // Tiles at 0.5 to just over their size: sharp, and close enough that OneMap names the buildings.
  final z = (zoom - 0.1).ceil().clamp(1, _maxZoom);
  final whole = math.pow(2, z).toDouble(), scale = fit / whole;
  final middle = Offset(pad.left + room.width / 2, pad.top + room.height / 2);
  return (z: z, scale: scale, origin: box.center * whole - middle / scale);
}

class WalkMap extends StatelessWidget {
  const WalkMap(
      {super.key, required this.route, required this.label, required this.start, required this.me, required this.done, required this.next, required this.overlap});
  final WalkRoute route;

  /// For TalkBack.
  final String label;

  /// The name at the start ("Exit 6").
  final String start;
  final WalkMe? me;

  /// Metres already walked, drawn grey.
  final double done;

  /// The step whose turn comes next.
  final int next;

  /// How much of the lower end is covered by the sheet.
  final double overlap;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Stack(
      fit: StackFit.expand,
      children: [
        Semantics(
          label: label,
          image: true,
          excludeSemantics: true,
          child: LayoutBuilder(builder: (context, box) {
            final size = box.biggest;
            // Room for the pin above the place, and for the credit and the sheet below the start.
            final frame = walkFrame(route.line, size, EdgeInsets.fromLTRB(36, 52, 36, overlap + 40));
            Offset at(double lat, double lng) => (worldPixels(lat, lng, frame.z) - frame.origin) * frame.scale;
            final side = _tile * frame.scale;
            final first = frame.origin / _tile, last = (frame.origin + Offset(size.width, size.height) / frame.scale) / _tile;
            final from = at(route.line.first.$1, route.line.first.$2);
            // The name beside the start, on the side with more room.
            final right = from.dx < size.width / 2;
            return ClipRect(
              child: ColoredBox(
                color: dark ? DL.nightSurface : DL.paper,
                child: Stack(
                  children: [
                    for (var x = first.dx.floor(); x <= last.dx.floor(); x++)
                      for (var y = first.dy.floor(); y <= last.dy.floor(); y++)
                        Positioned(
                          left: (x * _tile - frame.origin.dx) * frame.scale,
                          top: (y * _tile - frame.origin.dy) * frame.scale,
                          // A hair more, so no line shows between two tiles.
                          width: side + 0.5,
                          height: side + 0.5,
                          child: Image.network(
                            oneMapTile(frame.z, x, y, dark: dark),
                            fit: BoxFit.fill,
                            filterQuality: FilterQuality.medium,
                            gaplessPlayback: true,
                            errorBuilder: (context, error, stack) => const SizedBox.shrink(),
                          ),
                        ),
                    Positioned.fill(
                      child: CustomPaint(
                        painter: _WalkPainter(route: route, frame: frame, me: me, done: done, next: next, dark: dark),
                      ),
                    ),
                    Positioned(
                      left: right ? from.dx + 14 : null,
                      right: right ? null : size.width - from.dx + 14,
                      top: from.dy - 11,
                      child: Container(
                        constraints: BoxConstraints(maxWidth: math.max(60, (right ? size.width - from.dx : from.dx) - 22)),
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                        decoration: BoxDecoration(
                          color: DL.card,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: DL.ink, width: 2),
                        ),
                        child: Text(start,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3),
                            style: Theme.of(context).textTheme.labelMedium?.copyWith(color: DL.ink, fontWeight: FontWeight.w700)),
                      ),
                    ),
                  ],
                ),
              ),
            );
          }),
        ),
        Positioned(left: 0, bottom: overlap, child: const OneMapCredit()),
      ],
    );
  }
}

class _WalkPainter extends CustomPainter {
  _WalkPainter({required this.route, required this.frame, required this.me, required this.done, required this.next, required this.dark});
  final WalkRoute route;
  final MapFrame frame;
  final WalkMe? me;
  final double done;
  final int next;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    Offset at(double lat, double lng) => (worldPixels(lat, lng, frame.z) - frame.origin) * frame.scale;
    final points = [for (final p in route.line) at(p.$1, p.$2)];
    Paint stroke(Color c, double w) => Paint()
      ..color = c
      ..style = PaintingStyle.stroke
      ..strokeWidth = w
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final path = Path()..addPolygon(points, false);
    final way = dark ? DL.tealLight : DL.teal;
    canvas
      ..drawPath(path, stroke(dark ? DL.night : Colors.white, 12))
      ..drawPath(path, stroke(way, 7));
    if (done > 0) {
      final behind = [points.first];
      var m = 0.0;
      for (var i = 1; i < points.length; i++) {
        final a = route.line[i - 1], b = route.line[i];
        final len = distanceMeters(a.$1, a.$2, b.$1, b.$2);
        if (m + len >= done) {
          if (len > 0) behind.add(Offset.lerp(points[i - 1], points[i], (done - m) / len)!);
          break;
        }
        behind.add(points[i]);
        m += len;
      }
      canvas.drawPath(Path()..addPolygon(behind, false), stroke(DL.shield, 7));
    }
    void dot(Offset p, double r, Color fill) => canvas
      ..drawCircle(p, r, Paint()..color = DL.ink)
      ..drawCircle(p, r - 2.5, Paint()..color = fill);
    for (final (i, x) in route.steps.indexed) {
      if (i >= next) dot(at(x.lat, x.lng), i == next ? 8 : 6, i == next ? DL.amber : DL.card);
    }
    dot(points.first, 8, DL.card);

    // The place: a pin whose tip is on it.
    final end = points.last;
    final pin = Path()
      ..moveTo(end.dx, end.dy)
      ..cubicTo(end.dx - 5, end.dy - 10, end.dx - 13, end.dy - 14, end.dx - 13, end.dy - 23)
      ..arcToPoint(Offset(end.dx + 13, end.dy - 23), radius: const Radius.circular(13))
      ..cubicTo(end.dx + 13, end.dy - 14, end.dx + 5, end.dy - 10, end.dx, end.dy)
      ..close();
    canvas
      ..drawPath(pin, Paint()..color = DL.stop)
      ..drawPath(pin, stroke(DL.ink, 2.5))
      ..drawCircle(end.translate(0, -23), 4.5, Paint()..color = DL.card);

    if (me case final m?) {
      // Beyond the edge the mark stays at the edge.
      final raw = at(m.lat, m.lng);
      final p = Offset(raw.dx.clamp(14, size.width - 14), raw.dy.clamp(14, size.height - 34));
      canvas.drawCircle(p, 20, Paint()..color = way.withValues(alpha: 0.25));
      final course = m.course;
      if (course == null) {
        canvas
          ..drawCircle(p, 10, Paint()..color = Colors.white)
          ..drawCircle(p, 7, Paint()..color = DL.teal);
      } else {
        final arrow = Path()
          ..moveTo(0, -13)
          ..lineTo(9, 10)
          ..lineTo(0, 5)
          ..lineTo(-9, 10)
          ..close();
        canvas
          ..save()
          ..translate(p.dx, p.dy)
          ..rotate(course * math.pi / 180)
          ..drawPath(arrow, stroke(Colors.white, 5))
          ..drawPath(arrow, Paint()..color = DL.teal)
          ..restore();
      }
    }
  }

  @override
  bool shouldRepaint(_WalkPainter old) =>
      old.route != route || old.frame != frame || old.me != me || old.done != done || old.next != next || old.dark != dark;
}
