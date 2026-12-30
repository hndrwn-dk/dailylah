// The "By MRT" card of a trip (`_MrtOption` in ui/trip.dart): the same status pill as the MRT &
// LRT card, the door to door minutes, the route drawn as a line, and each disrupted line of the
// trip in its own red box.
import 'package:dailylah/l10n.dart';
import 'package:dailylah/models.dart';
import 'package:dailylah/providers.dart';
import 'package:dailylah/ui/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/harness.dart';

const s = S();

Finder _card() => find.ancestor(of: find.text(s.mrtOption).first, matching: find.byType(Panel)).first;

Finder _inCard(Finder f) => find.descendant(of: _card(), matching: f);

Future<void> _open(WidgetTester tester,
    {String? down, Condition c = const Condition('phone'), Favorites favorites = householdFavorites}) async {
  await applyCondition(tester, c);
  await tester.pumpWidget(appUnder(c, favorites, tuesdayMorning, disruptedLine: down));
  await settle(tester);
  await tester.scrollUntilVisible(find.text(s.mrtOption), 300, scrollable: find.byType(Scrollable).first);
  await settle(tester);
}

/// Home beside Fernvale (Sengkang LRT), work beside Orchard: LRT, North East Line, then a third train.
final _twoChanges = householdFavorites.copyWith(places: {
  PlaceKind.home: const Place(kind: PlaceKind.home, addrLat: 1.3922, addrLng: 103.8763),
  PlaceKind.work: const Place(
      kind: PlaceKind.work, addrLat: 1.3040, addrLng: 103.8320, go: TimeOfDayHM(8, 0), back: TimeOfDayHM(18, 0)),
});

void main() {
  testWidgets('running: one pill, the minutes door to door, the route from Home to Work', (tester) async {
    await _open(tester);
    expect(_inCard(find.text(s.mrtRunning)), findsOneWidget);
    expect(_inCard(find.textContaining('running normally')), findsNothing);
    expect(_inCard(find.text(s.mrtDoorNote)), findsOneWidget);
    expect(_inCard(find.textContaining(RegExp(r'^~\d+ min · \d+ stops$'))), findsOneWidget);
    // Both ends of the trip are on the line, with a walk at each end.
    expect(_inCard(find.text('Home')), findsOneWidget);
    expect(_inCard(find.text('Work')), findsOneWidget);
    expect(_inCard(find.textContaining(RegExp(r'^Walk .* min$'))), findsNWidgets(2));
    expect(_inCard(find.text(s.imOnTrain)), findsOneWidget);
    expect(_inCard(find.text(s.changeLine)), findsOneWidget);
    expect(_inCard(find.text(s.mrtRouteInMaps)), findsOneWidget);
  });

  testWidgets('before the peak: when to leave for the early fare, gone once the trip has started', (tester) async {
    await _open(tester);
    final tip = _inCard(find.textContaining(RegExp(r'^Leave by 07\.\d\d and tap in before 07\.45: 50¢ off the train\.$')));
    expect(tip, findsOneWidget);
    await expectAccessible(tester);
    await tester.runAsync(() => containerOf(tester).read(habitsProvider.notifier).startTrip('home>work', tuesdayMorning));
    await settle(tester);
    expect(find.textContaining('tap in before'), findsNothing);
  });

  testWidgets('a disruption on the trip\'s line: red pill and its own box', (tester) async {
    await _open(tester, down: 'EWL');
    expect(_inCard(find.text(s.mrtLinesDown(1))), findsOneWidget);
    expect(_inCard(find.byType(MrtDisruptionBox)), findsOneWidget);
    expect(_inCard(find.text(s.mrtRunning)), findsNothing);
  });

  for (final c in const [Condition('big', textScale: 2), Condition('small', size: Size(320, 640))]) {
    testWidgets('${c.name}: the route still fits', (tester) async {
      await _open(tester, c: c);
      expect(_inCard(find.text(s.mrtDoorNote)), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  for (final c in const [Condition('phone'), Condition('big', textScale: 2, size: Size(320, 640))]) {
    testWidgets('${c.name}: from the LRT with two changes, both are on the route', (tester) async {
      await _open(tester, c: c, favorites: _twoChanges);
      expect(_inCard(find.textContaining(RegExp(r'^~\d+ min · \d+ stops$'))), findsOneWidget);
      expect(_inCard(find.text(s.changeAt('Sengkang'))), findsOneWidget);
      expect(_inCard(find.textContaining(RegExp('^Change trains at '))), findsNWidgets(2));
      expect(_inCard(find.text(s.imOnTrain)), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
