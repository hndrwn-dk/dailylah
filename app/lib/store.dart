import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'logic.dart' show LiveGap, withAlertsOff;
import 'models.dart';

/// Favourites live only on the device (SharedPreferences). Readable from the
/// background isolate too.
class FavoritesStore {
  static const _key = 'favorites.v1';

  Future<Favorites> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null) return const Favorites();
    try {
      return withAlertsOff(Favorites.fromJson(jsonDecode(raw) as Map<String, dynamic>), AlertsOff(prefs).read());
    } on Object {
      return const Favorites();
    }
  }

  Future<void> save(Favorites fav) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, jsonEncode(fav.toJson()));
  }
}

/// Habits the user logged (parked car, trip times, meals). Only on this phone.
class HabitsStore {
  static const _key = 'habits.v1';

  /// The stored habits. [fresh] reads them again from disk first: the background pass runs in
  /// its own isolate and would not see a tap made in the app since it started.
  Future<Habits> load({bool fresh = false}) async {
    final prefs = await SharedPreferences.getInstance();
    if (fresh) await prefs.reload();
    final raw = prefs.getString(_key);
    if (raw == null) return Habits.empty;
    try {
      return Habits.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } on Object {
      return Habits.empty;
    }
  }

  Future<void> save(Habits h) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, jsonEncode(h.toJson()));
  }

  Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_key);
  }
}

/// "Don't show this again" on a notification. The button is handled by Android without starting the app
/// (`AlertOffReceiver` in packages/dailylah_notify), which leaves a mark here; [FavoritesStore.load]
/// counts it at once, and the app turns it into the switch in More > Alerts when it is next open
/// (`FavoritesNotifier.takeAlertsOff`).
class AlertsOff {
  AlertsOff(this._prefs);
  final SharedPreferences _prefs;

  /// Followed by the kind's name. Android writes it as "flutter.alerts.off.rain".
  static const prefix = 'alerts.off.';

  Set<NoteKind> read() => {
        for (final k in NoteKind.values)
          if (_prefs.get('$prefix${k.name}') == true) k,
      };

  Future<void> clear(Set<NoteKind> kinds) async {
    for (final k in kinds) {
      await _prefs.remove('$prefix${k.name}');
    }
  }
}

/// Remembers which alerts were already sent so one event gives one notification.
class AlertLog {
  AlertLog(this._prefs);
  final SharedPreferences _prefs;

  static const _sentKey = 'alerts.sent';

  Future<bool> alreadySent(String id) async {
    await _prefs.reload();
    return (_prefs.getStringList(_sentKey) ?? const []).contains(id);
  }

  Future<void> markSent(String id) async {
    final list = [...(_prefs.getStringList(_sentKey) ?? const <String>[]), id];
    // Keep the log small.
    await _prefs.setStringList(_sentKey, list.length > 50 ? list.sublist(list.length - 50) : list);
  }

  static const _countKey = 'alerts.count';

  /// Alerts shown on [day] that count for the daily limit ([Favorites.alertLimit]).
  int shownOn(String day) {
    final parts = (_prefs.getString(_countKey) ?? '').split(' ');
    return parts.length == 2 && parts.first == day ? int.tryParse(parts.last) ?? 0 : 0;
  }

  Future<void> countShown(String day) => _prefs.setString(_countKey, '$day ${shownOn(day) + 1}');
}


/// Last good answer of each live endpoint (forecast, train alerts, weather readings), so Today
/// opens with something right away while the server wakes up. Written by the app and by the
/// background check, so a morning open usually finds data from the last 15 minutes.
class LiveCache {
  static const _prefix = 'live.v1.';

  /// Endpoints whose last call failed, and why: their saved answer is marked from its first frame, so the
  /// mark does not blink at every retry. In memory only.
  final gaps = <String, LiveGap>{};

  /// The cached body and when it was saved, or null. [reload] picks up writes made by the
  /// background isolate since this isolate last read the preferences.
  Future<(Map<String, dynamic>, DateTime)?> read(String name, {bool reload = false}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (reload) await prefs.reload();
      final raw = prefs.getString('$_prefix$name');
      if (raw == null) return null;
      final j = jsonDecode(raw) as Map<String, dynamic>;
      return (j['b'] as Map<String, dynamic>, DateTime.fromMillisecondsSinceEpoch((j['t'] as num).toInt()));
    } on Object {
      return null;
    }
  }

  Future<void> write(String name, Map<String, dynamic> body, [DateTime? at]) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        '$_prefix$name',
        jsonEncode({'t': (at ?? DateTime.now()).millisecondsSinceEpoch, 'b': body}),
      );
    } on Object {
      // A cache that cannot be written is only a slower start.
    }
  }
}
