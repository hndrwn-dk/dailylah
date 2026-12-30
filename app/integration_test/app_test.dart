// On-device regression flows (docs/QA.md sections 1 and 3), run on Android emulators by
// .github/workflows/emulator.yml. These use the real plugins: SharedPreferences,
// notifications, location permission and the home screen widget storage.
//
// Live-data checks call the production API and bundles (dailylah.sg) on purpose: they are a
// smoke test of the release setup. They only assert that screens render without crashing.
//
// The workflow revokes location and grants notifications before this runs.
import 'dart:convert';

import 'package:dailylah/background.dart';
import 'package:dailylah/l10n.dart';
import 'package:dailylah/logic.dart' show AreaForecast, locationServiceNoteId, rainNote, sampleNotes, wakeWatchNote;
import 'package:dailylah/main.dart';
import 'package:dailylah/models.dart';
import 'package:dailylah/providers.dart';
import 'package:dailylah/store.dart';
import 'package:dailylah/ui/more.dart';
import 'package:dailylah/ui/nearby.dart';
import 'package:dailylah/ui/setup.dart';
import 'package:dailylah/ui/today.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:dailylah_notify/dailylah_notify.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:home_widget/home_widget.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test/support/harness.dart' show FakeApi, householdFavorites;

/// Starts the app the way main() does: load stored favourites, then show the app.
Future<void> launch(WidgetTester tester) async {
  final fav = await FavoritesStore().load();
  await tester.pumpWidget(ProviderScope(retry: noRetry,
    overrides: [initialFavoritesProvider.overrideWithValue(fav)],
    child: const DailyLahApp(),
  ));
}

/// Waits for live data (the free server may need up to a minute to wake up).
Future<void> waitFor(WidgetTester tester, Finder f, {Duration timeout = const Duration(seconds: 90)}) async {
  final end = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(end)) {
    await tester.pump(const Duration(milliseconds: 500));
    if (f.evaluate().isNotEmpty) return;
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.clear();
  });

  testWidgets('first launch opens Setup with no religion question', (tester) async {
    await launch(tester);
    await waitFor(tester, find.byType(SetupPage), timeout: const Duration(seconds: 10));
    expect(find.byType(SetupPage), findsOneWidget);
    expect(find.textContaining(RegExp('relig|muslim|prayer', caseSensitive: false)), findsNothing);
  });

  testWidgets('saved household survives a restart and opens on Today', (tester) async {
    await FavoritesStore().save(householdFavorites);
    // "Restart": a fresh widget tree reading only what is on disk.
    await launch(tester);
    await waitFor(tester, find.byType(TodayPage), timeout: const Duration(seconds: 10));
    expect(find.byType(TodayPage), findsOneWidget);
    final reloaded = await FavoritesStore().load();
    expect(reloaded.toJson(), householdFavorites.toJson());
  });

  testWidgets('Share with family: a code copied on one phone is imported on another and kept', (tester) async {
    const s = S();
    Widget page(Favorites fav) => ProviderScope(
          retry: noRetry,
          overrides: [initialFavoritesProvider.overrideWithValue(fav)],
          child: const MaterialApp(home: FamilySharePage()),
        );

    // The sender: the QR code draws, and Copy code puts a DailyLah code on the real clipboard.
    await tester.pumpWidget(page(householdFavorites));
    await waitFor(tester, find.text(s.copyCode), timeout: const Duration(seconds: 10));
    await tester.ensureVisible(find.text(s.copyCode));
    await tester.pump();
    // Android gives the clipboard only to the app whose window has focus, which can come late on a busy
    // emulator. A copy made before then may be lost, so the tap is repeated, for at most 30 seconds.
    var code = '';
    for (var i = 0; i < 30 && code.isEmpty; i++) {
      if (i % 5 == 0) await tester.tap(find.text(s.copyCode));
      await tester.pump(const Duration(seconds: 1));
      code = (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';
      if (code.isEmpty) debugPrint('clipboard empty after ${i + 1} s, app ${tester.binding.lifecycleState}');
    }
    expect(code, startsWith('DL1:'));

    // The receiver: a phone with only its own home takes the school from the code.
    const own = Favorites(
      places: {
        PlaceKind.home: Place(
            kind: PlaceKind.home, address: '201 ANG MO KIO AVE 3', postal: '560201', addrLat: 1.36881, addrLng: 103.84457),
      },
      onboarded: true,
    );
    await FavoritesStore().save(own);
    await tester.pumpWidget(KeyedSubtree(key: UniqueKey(), child: page(own)));
    await waitFor(tester, find.text(s.copyCode), timeout: const Duration(seconds: 10));
    // The field is at the end of a list longer than a small screen: it is built once scrolled to.
    final list = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(find.byType(TextField), 200, scrollable: list);
    await tester.enterText(find.byType(TextField), code);
    // The keyboard is up and covers the end of the list on a small screen. This test is about the
    // clipboard and what is stored, so the buttons are pressed directly; taps on this page are
    // followed by test/persona_test.dart and Maestro flow 15.
    final import = find.widgetWithText(FilledButton, s.importCode, skipOffstage: false);
    await tester.scrollUntilVisible(import, 200, scrollable: list);
    tester.widget<FilledButton>(import).onPressed!();
    final take = find.widgetWithText(FilledButton, s.importSelected, skipOffstage: false);
    await waitFor(tester, take, timeout: const Duration(seconds: 10));
    tester.widget<FilledButton>(take).onPressed!();
    await waitFor(tester, find.text(s.importDone), timeout: const Duration(seconds: 10));

    // Kept on disk: its own home (not ticked, so not replaced) and the shared school.
    final stored = await FavoritesStore().load();
    expect(stored.places[PlaceKind.home]?.postal, '560201');
    expect(stored.places[PlaceKind.school]?.address, householdFavorites.places[PlaceKind.school]!.address);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Today renders live data from production without crashing', (tester) async {
    await FavoritesStore().save(householdFavorites);
    await launch(tester);
    await waitFor(tester, find.byType(TodayPage), timeout: const Duration(seconds: 10));
    // Give live calls and bundle downloads time to land.
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(tester.takeException(), isNull);
    final list = find.byType(Scrollable).first;
    for (var i = 0; i < 6; i++) {
      await tester.drag(list, const Offset(0, -500), warnIfMissed: false);
      await tester.pump(const Duration(milliseconds: 300));
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('Nearby with location revoked shows the fallback, not a crash', (tester) async {
    await FavoritesStore().save(householdFavorites);
    await launch(tester);
    await waitFor(tester, find.byType(TodayPage), timeout: const Duration(seconds: 10));
    await tester.tap(find.byTooltip('Nearby'));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 500));
    }
    expect(find.byType(NearbyPage), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('background pass posts an MRT notification on the real system', (tester) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('favorites.v1', jsonEncode(householdFavorites.toJson()));
    await runChecks(FakeApi(disruptedLine: 'EWL'), DateTime(2026, 10, 20, 7, 20));
    final sent = prefs.getStringList('alerts.sent') ?? const [];
    expect(sent.any((id) => id.startsWith('mrt:')), isTrue);
    // Ask Android which notifications are on screen right now.
    final android = notifications.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()!;
    final active = await android.getActiveNotifications();
    expect(active.map((n) => n.title ?? ''), contains(startsWith('Disruption on')),
        reason: 'the MRT alert was not posted to the Android notification shade');
  });

  testWidgets('every sample alert posts with the custom layout on the real system', (tester) async {
    const s = S();
    final android = notifications.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()!;
    await initNotifications();
    await notifications.cancelAll();
    final notes = sampleNotes(s);
    for (final n in notes) {
      // The plugin itself, not showNote: a false here is the layout failing, which the plain
      // fallback would hide.
      expect(await DailylahNotify.show(n.toMap(), channelName: s.channelName, channelDescription: s.channelDesc),
          isTrue, reason: 'note ${n.id} (${n.title}) was not posted with the custom layout');
    }
    // A body far longer than the layout: still posted (the layout cuts it to the lines that fit above the pills).
    final long = RichNote(
      id: 99,
      title: s.digestTitle,
      body: [for (var i = 1; i <= 40; i++) 'Line $i of a very long digest that goes on and on'].join('\n'),
      pills: const [NotePill('≈ \$24.60 this week', PillTone.sky), NotePill('EWL', PillTone.line, lineColor: 0x009645)],
      art: NoteArt.week,
      bars: const [0.2, 0.4, 0.6, 0.8, 1, 0, 0],
    );
    expect(await DailylahNotify.show(long.toMap(), channelName: s.channelName, channelDescription: s.channelDesc),
        isTrue);
    // Android posts a notification a moment after notify() returns, so the last one may not
    // be listed yet: ask again for a few seconds before judging.
    final want = {for (final n in notes) n.id, 99};
    var active = await android.getActiveNotifications();
    for (var i = 0; i < 20 && !active.map((n) => n.id).toSet().containsAll(want); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
      active = await android.getActiveNotifications();
    }
    expect(active.map((n) => n.id), containsAll(want));
    expect(active.map((n) => n.title ?? ''), contains('Example: Rain before you leave.'));
    await notifications.cancelAll();
  });

  testWidgets("Don't show this again on a real notification ends that kind and removes it", (tester) async {
    const s = S();
    final android = notifications.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()!;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('alerts.off.rain');
    await initNotifications();
    await notifications.cancelAll();
    const f = AreaForecast(area: 'Bishan', forecast: 'Showers', validText: '5 PM to 7 PM');
    final note = rainNote(s, placeKind: 'work', f: f);

    Future<void> until(Future<bool> Function() ok) async {
      for (var i = 0; i < 40 && !await ok(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
    }

    Future<bool> showing(int id) async => (await android.getActiveNotifications()).any((n) => n.id == id);
    Future<bool> marked() async {
      await prefs.reload();
      return prefs.getBool('alerts.off.rain') ?? false;
    }

    // cancelAll returns before Android has cleared the shade: the samples of the test above, posted
    // without a button, must be gone first.
    await until(() async => (await android.getActiveNotifications()).isEmpty);
    expect(await android.getActiveNotifications(), isEmpty);

    // An example only says what the button does.
    await showNote(note.asSample('Example'), s: s, example: true);
    await until(() => showing(note.id + 100));
    expect(await DailylahNotify.pressOff(note.id + 100), isTrue);
    await until(() async => !await showing(note.id + 100));
    expect(await marked(), isFalse);

    await showNote(note, s: s);
    await until(() => showing(note.id));
    expect(await DailylahNotify.pressOff(note.id), isTrue);
    await until(marked);
    expect(await marked(), isTrue);
    await until(() async => !await showing(note.id));
    expect(await showing(note.id), isFalse);
    // It stays away.
    await showNote(note, s: s);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(await showing(note.id), isFalse);
    await prefs.remove('alerts.off.rain');
  });

  testWidgets('the ongoing layout is only put on a notification that is showing', (tester) async {
    const s = S();
    final android = notifications.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()!;
    // No ride runs here, so the location service shows nothing: the plugin must refuse, and
    // must not leave an ongoing notification of its own behind.
    final note = wakeWatchNote(s, service: '36', stop: 'Suntec Twr Three', metresLeft: 850);
    expect(await showOngoingNote(note), isFalse);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    final active = await android.getActiveNotifications();
    expect(active.map((n) => n.id), isNot(contains(locationServiceNoteId)));
  });

  testWidgets('home screen widget receives the card text', (tester) async {
    await updateWidget({'dl_card': 'Morning', 'dl_place': 'Tampines', 'dl_wx': 'Thundery Showers', 'dl_updated': '1'});
    expect(await HomeWidget.getWidgetData<String>('dl_card'), 'Morning');
    expect(await HomeWidget.getWidgetData<String>('dl_wx'), 'Thundery Showers');
  });

  testWidgets('first install with no saved data does not crash the background pass', (tester) async {
    await expectLater(runChecks(FakeApi(), DateTime(2026, 10, 20, 7, 20)), completes);
  });
}
