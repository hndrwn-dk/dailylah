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

  test('turns: the first says no side, straight on along the same road is one step', () {
    expect(route.steps.first.turn, WalkTurn.start);
    final r = parseWalk(body([
      step('Left', '', 5, 1.29314, 103.85248),
      step('Slight Right', 'HILL STREET', 40, 1.2932, 103.8522),
      step('Straight', 'HILL STREET', 60, 1.2935, 103.8517),
      step('Sharp Left', 'null', 10, 1.2938, 103.8512),
      step('Uturn', 'Fort Canning Tunnel', 10, 1.294, 103.8508),
      step('Stairs', '', 10, 1.2941, 103.8501),
      step('Something new', 'COLEMAN STREET', 10, 1.2942, 103.8495),
    ]))!;
    expect([for (final x in r.steps) (x.turn, x.road, x.metres)], [
      (WalkTurn.start, '', 5),
      (WalkTurn.slightRight, 'Hill Street', 100),
      (WalkTurn.left, '', 10),
      (WalkTurn.back, 'Fort Canning Tunnel', 10),
      (WalkTurn.stairs, '', 10),
      (WalkTurn.straight, 'Coleman Street', 10),
    ]);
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
