// Links of public events (events.json) open only when they are https; an event without such a link is listed all the
// same, on the weekend card, on Home > Weekend and in the sheet of a special day.
import 'package:dailylah/data.dart';
import 'package:dailylah/l10n.dart';
import 'package:dailylah/providers.dart';
import 'package:dailylah/ui/home.dart';
import 'package:dailylah/ui/special_day.dart';
import 'package:dailylah/ui/today.dart';
import 'package:dailylah/ui/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/harness.dart';

const _s = S();
const _tall = Condition('tall', size: Size(390, 1500));
const _good = 'https://www.eventfinda.sg/2026/good';
const _bad = [
  'http://www.eventfinda.sg/2026/x',
  'javascript:alert(1)',
  'www.eventfinda.sg/2026/x',
  '//www.eventfinda.sg/2026/x',
  'https://[broken',
  'https://',
  'https:///2026/x',
  'intent://www.eventfinda.sg/2026/x',
  '',
];

Map<String, Object?> _row(String name, Object? url, String day) => {
      'n': name, 'u': url, 's': '$day 09:00', 'e': '$day 22:00', 'w': '', 'p': 'Hub', 'la': 1.3521, 'lo': 103.9448, 'src': 'Eventfinda',
    };

/// Two events near home on [day]: one with [bad] as its link, one with a good link.
class _Events extends SpecialBundles {
  _Events(this.bad, this.day);
  final String bad, day;

  @override
  Future<Object?> load(String name) async =>
      name == 'events' ? [_row('Bad link', bad, day), _row('Good link', _good, day)] : await super.load(name);
}

/// Every URL handed to url_launcher, instead of leaving the app.
List<String> _catchLaunches(WidgetTester tester) {
  final urls = <String>[];
  const channel = MethodChannel('plugins.flutter.io/url_launcher');
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
    if (call.method == 'launch') urls.add((call.arguments as Map)['url'] as String);
    return true;
  });
  addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
  return urls;
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await Scrollable.ensureVisible(tester.element(target), alignment: 0.5);
  await settle(tester);
  await tester.tap(target);
  await settle(tester);
}

void main() {
  test('only https with a host is a link', () {
    Uri? link(Object? url) => PublicEvent.fromBundle(_row('x', url, '2026-10-24'))!.link;
    expect(link(_good), Uri.parse(_good));
    expect(link('HTTPS://www.eventfinda.sg/x')?.host, 'www.eventfinda.sg');
    for (final bad in [..._bad, null, 4]) {
      expect(link(bad), isNull, reason: '$bad');
    }
  });

  test('every event of the published file keeps its link', () async {
    final rows = (await FileBundles().load('events'))! as List;
    expect(rows, isNotEmpty);
    for (final r in rows) {
      expect(PublicEvent.fromBundle((r as Map).cast<String, dynamic>())!.link, isNotNull, reason: '${r['u']}');
    }
  });

  testWidgets('weekend card: both events listed, only the https one opens', (tester) async {
    final opened = _catchLaunches(tester);
    await applyCondition(tester, _tall);
    for (final bad in _bad) {
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(appUnder(_tall, householdFavorites, saturdayMorning, bundles: _Events(bad, '2026-10-24')));
      await settle(tester);
      final card = find.ancestor(of: find.text(_s.weekendCard), matching: find.byType(Panel));
      Finder tile(String name) => find.descendant(of: card, matching: find.widgetWithText(ListTile, name));
      expect(tester.widget<ListTile>(tile('Bad link')).onTap, isNull, reason: bad);
      expect(find.descendant(of: tile('Bad link'), matching: find.byIcon(Icons.open_in_new)), findsNothing);
      await _tap(tester, tile('Bad link'));
      expect(opened, isEmpty, reason: bad);
      await _tap(tester, tile('Good link'));
      expect(opened, [_good]);
      expect(tester.takeException(), isNull, reason: bad);
      opened.clear();
    }
    expect(find.byType(TodayPage), findsOneWidget);
  });

  testWidgets('sheet of a special day: both events listed, only the https one opens', (tester) async {
    final opened = _catchLaunches(tester);
    await applyCondition(tester, _tall);
    for (final bad in _bad) {
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
          appUnder(_tall, householdFavorites, DateTime(2026, 12, 31, 18, 5), bundles: _Events(bad, '2027-01-01')));
      await settle(tester);
      final card = tester.widget<SpecialDayCard>(find.byType(SpecialDayCard)).card;
      showSpecialDaySheet(tester.element(find.byType(SpecialDayCard)), card);
      await settle(tester);
      final sheet = find.byType(SpecialDaySheet);
      Finder row(String name) => find.descendant(of: sheet, matching: find.text(name));
      await tester.scrollUntilVisible(row('Good link'), 200,
          scrollable: find.descendant(of: sheet, matching: find.byType(Scrollable)).first);
      expect(find.ancestor(of: row('Bad link'), matching: find.byType(InkWell)), findsNothing, reason: bad);
      await _tap(tester, row('Bad link'));
      expect(opened, isEmpty, reason: bad);
      await _tap(tester, row('Good link'));
      expect(opened, [_good]);
      expect(tester.takeException(), isNull, reason: bad);
      opened.clear();
    }
  });

  testWidgets('Home > Weekend: the place sheet has the event button only with an https link', (tester) async {
    final opened = _catchLaunches(tester);
    await applyCondition(tester, _tall);
    for (final bad in _bad) {
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(appUnder(_tall, householdFavorites, saturdayMorning, bundles: _Events(bad, '2026-10-24')));
      await settle(tester);
      final box = containerOf(tester);
      box.read(shellTabProvider.notifier).state = 2;
      box.read(homeSectionProvider.notifier).state = 'weekend';
      await settle(tester);
      for (final (name, button) in [('Bad link', findsNothing), ('Good link', findsOneWidget)]) {
        final row = find.descendant(of: find.byType(HomePage), matching: find.widgetWithText(PlaceRow, name));
        tester.widget<PlaceRow>(row).onTap();
        await settle(tester);
        expect(find.byType(BottomSheet), findsOneWidget);
        expect(find.text(_s.eventDetails), button, reason: '$name $bad');
        if (name == 'Good link') {
          await _tap(tester, find.text(_s.eventDetails));
          expect(opened, [_good]);
        }
        Navigator.of(tester.element(find.byType(BottomSheet))).pop();
        await settle(tester);
      }
      expect(tester.takeException(), isNull, reason: bad);
      opened.clear();
    }
  });
}
