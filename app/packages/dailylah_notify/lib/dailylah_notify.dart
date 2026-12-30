/// Posts DailyLah's alert notifications with the sticker layout: pills and a small picture
/// under the title and text. Android only; everywhere else [DailylahNotify.show] is false
/// and the caller shows the plain notification.
library;

import 'package:flutter/services.dart';

/// The button that ends a kind of alert, handled by Android without starting the app
/// (`AlertOffReceiver`): it sets the preference [key] (as shared_preferences reads it) to true,
/// removes the notification and says [done]. Without a [key] (an example) it only says [done].
class AlertOff {
  const AlertOff({this.key, required this.label, required this.done});
  final String? key;
  final String label;
  final String done;

  Map<String, Object?> toMap() => {'key': key, 'label': label, 'done': done};
}

class DailylahNotify {
  const DailylahNotify._();

  static const _channel = MethodChannel('dailylah/notify');

  /// Posts [note] (`RichNote.toMap()` in the app) on the app's alert channel, which is made
  /// with [channelName] and [channelDescription] when it does not exist yet.
  /// False on any error, when notifications are off, or when no plugin answers: never throws.
  static Future<bool> show(
    Map<String, Object?> note, {
    required String channelName,
    required String channelDescription,
    AlertOff? off,
  }) async {
    try {
      final ok = await _channel.invokeMethod<Object?>('show', {
        'note': note,
        'channelName': channelName,
        'channelDescription': channelDescription,
        if (off != null) 'off': off.toMap(),
      });
      return ok == true;
    } on Object {
      return false;
    }
  }

  /// Presses the [AlertOff] button of the notification [id] that is on screen, as a tap would. For the
  /// emulator test, which cannot reach the notification shade; false when there is no such button.
  static Future<bool> pressOff(int id) async {
    try {
      return await _channel.invokeMethod<Object?>('pressOff', {'id': id}) == true;
    } on Object {
      return false;
    }
  }

  /// Replaces the content of a foreground service's ongoing notification (the location
  /// plugin's "watching" one) with [note] in the pill layout, under that notification's own
  /// id and channel. Only while that notification is on screen, so it can never leave one of
  /// its own behind; false otherwise, on any error, or when no plugin answers.
  static Future<bool> showOngoing(
    Map<String, Object?> note, {
    required int serviceNotificationId,
    required String serviceChannelId,
  }) async {
    try {
      final ok = await _channel.invokeMethod<Object?>('showOngoing', {
        'note': note,
        'serviceNotificationId': serviceNotificationId,
        'serviceChannelId': serviceChannelId,
      });
      return ok == true;
    } on Object {
      return false;
    }
  }
}
