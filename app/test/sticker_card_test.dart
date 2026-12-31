// Cards are flat with one outline; the hard shadow is only there under a finger.
import 'dart:io';

import 'package:dailylah/ui/theme.dart';
import 'package:dailylah/ui/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

BoxDecoration _card(WidgetTester tester) => tester
    .widget<DecoratedBox>(find.descendant(of: find.byType(StickerCard), matching: find.byType(DecoratedBox)).first)
    .decoration as BoxDecoration;

void main() {
  testWidgets('a card is flat, raised while pressed, and flat again', (tester) async {
    var taps = 0;
    await tester.pumpWidget(MaterialApp(
      home: Material(child: Center(child: Panel(onTap: () => taps++, child: const SizedBox(width: 200, height: 60)))),
    ));
    expect(_card(tester).boxShadow, isNull);
    expect((_card(tester).border! as Border).top.width, DL.stroke);

    final finger = await tester.startGesture(tester.getCenter(find.byType(StickerCard)));
    await tester.pump(const Duration(milliseconds: 150));
    expect(_card(tester).boxShadow!.single.offset, const Offset(4, 4));
    await finger.up();
    await tester.pumpAndSettle();
    expect(_card(tester).boxShadow, isNull);
    expect(taps, 1);
  });

  testWidgets('a card that opens nothing stays flat under a finger', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Material(child: Center(child: Panel(child: SizedBox(width: 200, height: 60)))),
    ));
    final finger = await tester.startGesture(tester.getCenter(find.byType(StickerCard)));
    await tester.pump(const Duration(milliseconds: 150));
    expect(_card(tester).boxShadow, isNull);
    await finger.up();
  });

  testWidgets('themed buttons do the same', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(Brightness.light),
      home: Material(
        child: Center(child: OutlinedButton(onPressed: () {}, child: const Text('Go'))),
      ),
    ));
    double out() => (tester
            .widget<Material>(find.descendant(of: find.byType(OutlinedButton), matching: find.byType(Material)))
            .shape! as PressBorder)
        .out;
    expect(out(), 0);
    final finger = await tester.startGesture(tester.getCenter(find.text('Go')));
    await tester.pump(const Duration(milliseconds: 150));
    expect(out(), 3);
    await finger.up();
    await tester.pumpAndSettle();
    expect(out(), 0);
  });

  test('no screen draws a shadow at rest of its own', () {
    for (final f in Directory('lib/ui').listSync().whereType<File>()) {
      final uses = 'DL.hard('.allMatches(f.readAsStringSync()).length;
      expect(uses, f.path.endsWith('widgets.dart') ? 1 : 0, reason: '${f.path}: use StickerCard');
    }
  });
}
