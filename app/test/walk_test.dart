import 'package:dailylah/data.dart';
import 'package:dailylah/models.dart';
import 'package:dailylah/walk.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> body(List<Map<String, Object>> steps, {String line = 'cq{F_uzxRw@pB{@nBy@fBUlCOnC'}) =>
    {'data': {'metres': 395, 'line': line, 'steps': steps}};

Map<String, Object> step(String t, String r, num m, double la, double lo) => {'t': t, 'r': r, 'm': m, 'la': la, 'lo': lo};

void main() {
  const place = Place(kind: PlaceKind.other, name: 'Archives', addrLat: 1.2942, addrLng: 103.8494);
  final route = parseWalk(body([
    step('Right', 'STAMFORD ROAD', 210, 1.29314, 103.85248),
    step('Left', 'CANNING RISE', 185, 1.29401, 103.85083),
  ]))!;

  test('the polyline example of the format', () {
    expect(decodePolyline('_p~iF~ps|U_ulLnnqC_mqNvxq`@'), [(38.5, -120.2), (40.7, -120.95), (43.252, -126.453)]);
    expect(() => decodePolyline('_p~iF~ps|'), throwsFormatException);
    expect(() => decodePolyline('abc\u0007'), throwsFormatException);
  });

  test('the turns a person makes, not every kerb: Shenton Way, Exit 6 to 60 Robinson Road', () {
    // OneMap's own answer: eight steps, five of them to cross one road.
    final r = parseWalk(body([
      step('Left', '', 195, 1.27814, 103.85015),
      step('Left', '', 41, 1.27964, 103.8509),
      step('Right', '', 14, 1.27982, 103.85063),
      step('Slight Left', '', 8, 1.27993, 103.85068),
      step('Left', '', 21, 1.27999, 103.8507),
      step('Left', '', 4, 1.28009, 103.85053),
      step('Slight Right', '', 103, 1.28008, 103.85051),
      step('Right', '', 12, 1.28056, 103.84974),
    ], line: r'ksxFmfzxROL}@c@y@c@]OECOIECUMGCCAECSKGCCCWOI@G@MVINBHG@E?OKMAQ`@@@A@eAzBAAABMVEBIIEC'))!;
    expect([for (final x in r.steps) (x.turn, x.heading)], [(WalkTurn.start, 1), (WalkTurn.left, 7)]);
    expect(r.steps.first.metres, closeTo(190, 5));
    expect(r.steps.last.metres, closeTo(206, 5));
  });

  group('steps read from the shape of the line', () {
    // Metres east and north of a point, as a line.
    (double, double) at(double e, double n) => (1.3 + n / 111320, 103.8 + e / 111290);
    WalkStep raw(WalkTurn t, double e, double n, [String road = '']) =>
        WalkStep(turn: t, road: road, metres: 1, lat: at(e, n).$1, lng: at(e, n).$2);
    List<(WalkTurn, String, int)> said(List<(double, double)> line, List<WalkStep> steps) =>
        [for (final x in walkSteps([for (final p in line) at(p.$1, p.$2)], steps)) (x.turn, x.road, (x.metres / 10).round() * 10)];

    test('left, right, slightly, around', () {
      expect(
          said([(0, 0), (0, 100), (-100, 100), (-100, 200), (-30, 270), (-100, 200)], [
            raw(WalkTurn.start, 0, 0),
            raw(WalkTurn.left, 0, 100),
            raw(WalkTurn.right, -100, 100),
            raw(WalkTurn.slightRight, -100, 200),
            raw(WalkTurn.back, -30, 270),
          ]).map((x) => x.$1),
          [WalkTurn.start, WalkTurn.left, WalkTurn.right, WalkTurn.slightRight, WalkTurn.back]);
    });

    test('a jog across a road is straight on; a bend of the path is no turn', () {
      expect(said([(0, 0), (0, 100), (20, 100), (20, 200)], [raw(WalkTurn.start, 0, 0), raw(WalkTurn.right, 0, 100), raw(WalkTurn.left, 20, 100)]),
          [(WalkTurn.start, '', 220)]);
      expect(said([(0, 0), (0, 100), (100, 200)], [raw(WalkTurn.start, 0, 0)]), [(WalkTurn.start, '', 240)]);
    });

    test('stairs are always said, and the walk may begin on them', () {
      expect(said([(0, 0), (0, 200)], [raw(WalkTurn.start, 0, 0), raw(WalkTurn.stairs, 0, 100)]),
          [(WalkTurn.start, '', 100), (WalkTurn.stairs, '', 100)]);
      expect(said([(0, 0), (0, 200)], [raw(WalkTurn.stairs, 0, 0)]), [(WalkTurn.stairs, '', 200)]);
    });

    test('straight on into another road is said, along the same one it is not', () {
      expect(
          said([(0, 0), (0, 100), (40, 200)],
              [raw(WalkTurn.start, 0, 0, 'Hill Street'), raw(WalkTurn.straight, 0, 100, 'Coleman Street')]),
          [(WalkTurn.start, 'Hill Street', 100), (WalkTurn.straight, 'Coleman Street', 110)]);
      expect(
          said([(0, 0), (0, 100), (40, 200)], [raw(WalkTurn.start, 0, 0, 'Hill Street'), raw(WalkTurn.straight, 0, 100, 'Hill Street')]),
          [(WalkTurn.start, 'Hill Street', 210)]);
    });

    test('a line of no length keeps the steps as they came', () {
      expect(said([(0, 0), (0, 0)], [raw(WalkTurn.start, 0, 0)]).single.$1, WalkTurn.start);
    });
  });

  test('no route is null; an answer that cannot be read is an error, never a wrong way', () {
    expect(parseWalk({'data': null}), isNull);
    expect(() => parseWalk({}), throwsFormatException);
    expect(() => parseWalk(body([])), throwsFormatException);
    expect(() => parseWalk({'data': {'metres': 1, 'line': '', 'steps': <Object>[]}}), throwsFormatException);
    expect(() => parseWalk(body([{'t': 'Left', 'r': 'X', 'm': 'far', 'la': 1, 'lo': 2}])), throwsFormatException);
  });

  test('where the rider is: the step, what is left of it, and off the route', () {
    final start = walkProgress(route, route.line.first.$1, route.line.first.$2);
    expect((start.step, start.onRoute), (0, true));
    expect(start.left, inInclusiveRange(150, 260));
    final turned = walkProgress(route, 1.2941, 103.8504);
    expect(turned.step, 1);
    expect(turned.left, lessThan(150));
    final end = walkProgress(route, route.line.last.$1, route.line.last.$2);
    expect((end.step, end.left.round()), (1, 0));
    final lost = walkProgress(route, 1.2931 - 0.0015, 103.8505);
    expect(lost.onRoute, isFalse);
    expect(lost.off, inInclusiveRange(walkOffMetres, walkFarMetres));
  });

  test('which way the rider walks: only from a move larger than the positions are rough', () {
    ({double lat, double lng, double accuracy}) at(double lat, double lng, [double a = 5]) => (lat: lat, lng: lng, accuracy: a);
    expect(walkCourse(null, at(1.3, 103.8)), isNull);
    expect(walkCourse(at(1.3, 103.8), at(1.30005, 103.8)), isNull, reason: '6 m');
    expect(walkCourse(at(1.3, 103.8), at(1.3002, 103.8)), closeTo(0, 1));
    expect(walkCourse(at(1.3, 103.8), at(1.3, 103.8002)), closeTo(90, 1));
    expect(walkCourse(at(1.3, 103.8), at(1.3002, 103.8, 28)), isNull, reason: '22 m, to 28 m');
  });

  test('the start: the exit nearest to the place, the station without exits, the bus stop', () {
    const exits = [(label: 'A', lat: 1.2935, lng: 103.8520), (label: 'B', lat: 1.2929, lng: 103.8525)];
    const hall = MrtStation(name: 'City Hall', codes: ['NS25', 'EW13'], lat: 1.2931, lng: 103.8522, exits: exits);
    expect(walkFromStation(hall, place).exit, 'A');
    const bare = MrtStation(name: 'City Hall', codes: ['NS25'], lat: 1.2931, lng: 103.8522);
    expect((walkFromStation(bare, place).exit, walkFromStation(bare, place).lat), (null, 1.2931));
    const stop = BusStop(code: '04111', name: 'Capitol Bldg', road: '', lat: 1.2932, lng: 103.8515);
    expect(walkFromNode('04111', place, const {'04111': stop}, const [hall])?.name, 'Capitol Bldg');
    expect(walkFromNode('mrt:City Hall', place, const {}, const [hall])?.exit, 'A');
    expect(walkFromNode('mrt:Nowhere', place, const {}, const [hall]), isNull);
    expect(walkFromNode('99999', place, const {}, const []), isNull);
    // The bundle's exits, and one made before they were in it.
    final read = MrtStation.fromBundle({
      'n': 'City Hall', 'c': ['NS25'], 'la': 1.2931, 'lo': 103.8522,
      'e': [['A', 1.2935, 103.852], ['B', null, 1], 'x'],
    });
    expect([for (final e in read.exits) e.label], ['A']);
    expect(MrtStation.fromBundle({'n': 'X', 'c': <String>[], 'la': 1.3, 'lo': 103.8}).exits, isEmpty);
  });

  test('offered to a place of the day only: not home or work, not next door, not across the island', () {
    const from = (name: 'Capitol Bldg', exit: null, lat: 1.2932, lng: 103.8515);
    expect(walkGuideFor(from, place), isTrue);
    for (final k in [PlaceKind.home, PlaceKind.work, PlaceKind.school]) {
      expect(walkGuideFor(from, Place(kind: k, addrLat: 1.2942, addrLng: 103.8494)), isFalse);
    }
    expect(walkGuideFor(from, const Place(kind: PlaceKind.other, addrLat: 1.2933, addrLng: 103.8516)), isFalse);
    expect(walkGuideFor(from, const Place(kind: PlaceKind.other, addrLat: 1.35, addrLng: 103.95)), isFalse);
    expect(walkGuideFor(from, const Place(kind: PlaceKind.other)), isFalse);
  });
}
