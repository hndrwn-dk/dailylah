// The MRT & LRT card on Today (`_MrtCard` in ui/today.dart): one status pill, the starred lines as
// tiles, the other lines as plates, and each disrupted line in its own red box.
import 'package:dailylah/l10n.dart';
import 'package:dailylah/models.dart';
import 'package:dailylah/providers.dart';
import 'package:dailylah/ui/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/harness.dart';

const s = S();

Finder _card() => find.ancestor(of: find.text(s.mrtLinesAll).first, matching: find.byType(Panel)).first;

Finder _inCard(Finder f) => find.descendant(of: _card(), matching: f);

Future<void> _open(WidgetTester tester, {Favorites fav = householdFavorites, String? down, DateTime? at, FakeApi? api}) async {
  const c = Condition('phone');
  await applyCondition(tester, c);
  await tester.pumpWidget(appUnder(c, fav, at ?? tuesdayMorning, disruptedLine: down, api: api));
  await settle(tester);
  await tester.scrollUntilVisible(find.text(s.mrtLinesAll), 300, scrollable: find.byType(Scrollable).first);
  await settle(tester);
}

void main() {
  testWidgets('all running: one pill, no "Running normally" per line, starred lines as tiles', (tester) async {
    await _open(tester);
    expect(_inCard(find.text(s.mrtAllRunning(trainLines.length))), findsOneWidget);
    expect(_inCard(find.text(s.mrtNormal)), findsNothing);
    // householdFavorites stars DTL and EWL: two tiles with their names, the rest as plates.
    expect(_inCard(find.bySemanticsLabel(RegExp('^${trainLines['DTL']}, starred'))), findsOneWidget);
    // A screen reader can unstar it too: the tile's button has its own tap action.
    final tile = tester.getSemantics(_inCard(find.bySemanticsLabel(RegExp('^${trainLines['DTL']}, starred'))));
    expect(tile.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
    expect(_inCard(find.bySemanticsLabel(RegExp('^${trainLines['EWL']}, starred'))), findsOneWidget);
    expect(_inCard(find.byTooltip('${trainLines['NSL']} · ${s.starLine}')), findsOneWidget);
    expect(_inCard(find.text(s.starHint)), findsOneWidget);
  });

  testWidgets('tapping a tile unstars the line; tapping a plate stars it; a fourth star is refused', (tester) async {
    await _open(tester);
    final container = containerOf(tester);
    await tester.tap(_inCard(find.bySemanticsLabel(RegExp('^${trainLines['DTL']}, starred'))));
    await settle(tester);
    expect(container.read(favoritesProvider).lines, {'EWL'});
    await tester.tap(_inCard(find.byTooltip('${trainLines['NSL']} · ${s.starLine}')));
    await settle(tester);
    await tester.tap(_inCard(find.byTooltip('${trainLines['CCL']} · ${s.starLine}')));
    await settle(tester);
    expect(container.read(favoritesProvider).lines, {'EWL', 'NSL', 'CCL'});
    await tester.tap(_inCard(find.byTooltip('${trainLines['TEL']} · ${s.starLine}')));
    await tester.pump();
    expect(find.text(s.maxStarredLines), findsOneWidget);
    expect(container.read(favoritesProvider).lines, {'EWL', 'NSL', 'CCL'});
  });

  testWidgets('a minor delay: amber, with the message and its time, not "all running"', (tester) async {
    await _open(tester, api: FakeApi()..trainBody = trainNotice([delayMessage]));
    expect(_inCard(find.text(s.mrtLinesDelayed(1))), findsOneWidget);
    expect(_inCard(find.text(s.mrtAllRunning(trainLines.length))), findsNothing);
    expect(_inCard(find.text('East-West · ${s.mrtDelay}')), findsOneWidget);
    expect(_inCard(find.textContaining('Additional travelling time of 15 minutes')), findsOneWidget);
    expect(_inCard(find.text('Posted 6:40 AM')), findsOneWidget);
    expect(_inCard(find.bySemanticsLabel(RegExp('^${trainLines['EWL']}, starred.*${s.mrtDelay}'))), findsOneWidget);
    expect(find.text(s.mrtAlert('EWL')), findsNothing, reason: 'a delay is no disruption alert');
  });

  testWidgets('the Sengkang LRT down, as LTA names it, with station names', (tester) async {
    await _open(tester, api: FakeApi()..trainBody = trainNotice(const [], segments: [
      {'Line': 'STL', 'Direction': 'Both', 'Stations': 'SW1,SW2,SW3,SW4', 'FreePublicBus': 'SW1,SW2,SW3,SW4', 'FreeMRTShuttle': ''},
    ]));
    expect(_inCard(find.text(s.mrtLinesDown(1))), findsOneWidget);
    expect(_inCard(find.text('Affected: Cheng Lim to Thanggam, both ways')), findsOneWidget);
    expect(_inCard(find.text(s.freeBusesThere)), findsOneWidget);
  });

  group('the crowd ahead on the way home', () {
    Future<void> evening(WidgetTester tester, Map<String, String> levels, {String? down, DateTime? at}) async {
      const c = Condition('phone');
      await applyCondition(tester, c);
      final now = at ?? tuesdayEvening;
      final api = FakeApi(disruptedLine: down)..crowdForecast = crowdForecastFor(now, ['EW14', 'NS26'], levels);
      await tester.pumpWidget(appUnder(c, householdFavorites, now, api: api));
      await settle(tester);
      containerOf(tester).read(usePlannedTripProvider.notifier).state = true; // from work, not from the phone
      await settle(tester);
      await tester.scrollUntilVisible(find.text(s.mrtLinesAll), 300, scrollable: find.byType(Scrollable).first);
      await settle(tester);
    }

    testWidgets('quieter later: from when, at which station, a bar per half-hour', (tester) async {
      await evening(tester, {'19:00': 'm', '19:30': 'h', '20:00': 'h'});
      expect(_inCard(find.text(s.quieterFrom('8:30 PM'))), findsOneWidget);
      expect(_inCard(find.text(s.crowdForecastAt('Raffles Place'))), findsOneWidget);
      expect(_inCard(find.text(s.crowdNowSlot)), findsOneWidget);
      expect(_inCard(find.text(s.crowdHigh)), findsNWidgets(2));
    });

    testWidgets('busier later is said too', (tester) async {
      await evening(tester, {'20:00': 'm'});
      expect(_inCard(find.text(s.busierFrom('8:00 PM'))), findsOneWidget);
    });

    testWidgets('nothing changes, a disruption, or the morning: no strip', (tester) async {
      await evening(tester, const {});
      expect(find.textContaining('· forecast'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await evening(tester, {'19:00': 'h'}, down: 'EWL');
      expect(find.textContaining('· forecast'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await evening(tester, {'07:00': 'h'}, at: tuesdayMorning);
      expect(find.textContaining('· forecast'), findsNothing);
    });
  });

  testWidgets('a disruption: red pill, its own box with what LTA says, the starred tile says Disrupted',
      (tester) async {
    await _open(tester, down: 'EWL');
    expect(_inCard(find.text(s.mrtLinesDown(1))), findsOneWidget);
    expect(_inCard(find.text('${trainLines['EWL']} · ${s.mrtDisrupted}')), findsOneWidget);
    expect(_inCard(find.bySemanticsLabel(RegExp('^${trainLines['EWL']}, starred, ${s.mrtDisrupted}'))), findsOneWidget);
    expect(_inCard(find.text(s.mrtAllRunning(trainLines.length))), findsNothing);
  });

  testWidgets('a disrupted line that is not starred keeps its plate, so it can be starred for alerts',
      (tester) async {
    await _open(tester, down: 'NSL');
    expect(_inCard(find.text('${trainLines['NSL']} · ${s.mrtDisrupted}')), findsOneWidget);
    await tester.tap(_inCard(find.byTooltip('${trainLines['NSL']} · ${s.starLine}')));
    await settle(tester);
    expect(containerOf(tester).read(favoritesProvider).lines, {'DTL', 'EWL', 'NSL'});
  });

  testWidgets('evening: a tile is read once, as one button that includes the crowd word', (tester) async {
    await _open(tester, at: tuesdayEvening);
    final name = trainLines['EWL']!;
    final words = [s.crowdLow, s.crowdMid, s.crowdHigh, '–', '…'];
    final labels = [for (final w in words) s.starredLineLabel(name, w)];
    final tile = _inCard(find.bySemanticsLabel(RegExp('^$name, starred')));
    expect(tile, findsOneWidget);
    expect(labels, contains(tester.getSemantics(tile).label));
    // The name and the state inside the tile are not read a second time.
    expect(_inCard(find.bySemanticsLabel(name)), findsNothing);
  });

  testWidgets('no starred lines: no tiles, every line a plate, and the hint about alerts for any line', (tester) async {
    await _open(tester, fav: householdFavorites.copyWith(lines: const {}));
    expect(_inCard(find.bySemanticsLabel(RegExp(', starred'))), findsNothing);
    expect(_inCard(find.byTooltip('${trainLines['EWL']} · ${s.starLine}')), findsOneWidget);
    expect(_inCard(find.text(s.starHintNone)), findsOneWidget);
  });

  testWidgets('at 200% text the tiles stack, one a row, and nothing overflows', (tester) async {
    const c = Condition('big', textScale: 2);
    await applyCondition(tester, c);
    await tester.pumpWidget(appUnder(c, householdFavorites, tuesdayEvening));
    await settle(tester);
    await tester.scrollUntilVisible(find.text(s.mrtLinesAll), 300, scrollable: find.byType(Scrollable).first);
    await settle(tester);
    final a = tester.getRect(_inCard(find.bySemanticsLabel(RegExp('^${trainLines['EWL']}, starred'))));
    final b = tester.getRect(_inCard(find.bySemanticsLabel(RegExp('^${trainLines['DTL']}, starred'))));
    expect(a.left, b.left);
    expect(a.top, isNot(b.top));
    expect(tester.takeException(), isNull);
  });
}
