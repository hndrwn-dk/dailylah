import 'package:dailylah/api.dart';
import 'package:dailylah/logic.dart';
import 'package:dailylah/providers.dart';
import 'package:dailylah/store.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Forecast endpoint that is down until [up] is set (a Render instance still asleep).
class SleepyApi extends DailyLahApi {
  bool up = false;
  int calls = 0;

  @override
  Future<Map<String, dynamic>> forecast() async {
    calls++;
    if (!up) {
      throw DioException(requestOptions: RequestOptions(path: '/v1/weather/forecast'), type: DioExceptionType.receiveTimeout);
    }
    return {'fetched_at': 2000000000, 'data': {'live': true}};
  }
}

Future<AsyncValue<Map<String, dynamic>>> settle(ProviderContainer c) async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  return c.read(forecastProvider);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('cached forecast shows while the server is asleep, live answer replaces it', () async {
    await LiveCache().write('forecast', {'fetched_at': 1, 'data': {'cached': true}});
    final api = SleepyApi();
    final c = ProviderContainer(retry: noRetry, overrides: [apiProvider.overrideWithValue(api)]);
    addTearDown(c.dispose);
    final sub = c.listen(forecastProvider, (_, __) {});
    addTearDown(sub.close);

    var v = await settle(c);
    expect(v.value?['data'], {'cached': true});
    expect(api.calls, 2); // tried, then tried once more

    // Server is awake now; the app coming back to the foreground refetches.
    api.up = true;
    c.invalidate(forecastProvider);
    v = await settle(c);
    expect(v.value?['data'], {'live': true});
    expect((await LiveCache().read('forecast'))!.$1['data'], {'live': true});
  });

  test('no cache and server asleep: an error, then data once it answers', () async {
    final api = SleepyApi();
    final c = ProviderContainer(retry: noRetry, overrides: [apiProvider.overrideWithValue(api)]);
    addTearDown(c.dispose);
    final sub = c.listen(forecastProvider, (_, __) {});
    addTearDown(sub.close);

    expect((await settle(c)).hasError, isTrue);
    api.up = true;
    c.invalidate(forecastProvider);
    expect((await settle(c)).value?['data'], {'live': true});
  });

  test('an old cache is not shown', () async {
    await LiveCache().write('forecast', {'data': {'cached': true}}, DateTime.now().subtract(const Duration(hours: 9)));
    final c = ProviderContainer(retry: noRetry, overrides: [apiProvider.overrideWithValue(SleepyApi())]);
    addTearDown(c.dispose);
    final sub = c.listen(forecastProvider, (_, __) {});
    addTearDown(sub.close);
    expect((await settle(c)).hasError, isTrue);
  });

  test('a saved answer says it could not be refreshed, does not blink at a retry, and is fresh again after', () async {
    final saved = DateTime.now().subtract(const Duration(minutes: 7));
    await LiveCache().write('forecast', {'data': {'cached': true}}, saved);
    final api = SleepyApi();
    final c = ProviderContainer(retry: noRetry, overrides: [apiProvider.overrideWithValue(api)]);
    addTearDown(c.dispose);
    final seen = <LiveAge?>[];
    final sub = c.listen(forecastProvider, (_, v) {
      if (v.value != null) seen.add(liveAge(v.value, DateTime.now()));
    });
    addTearDown(sub.close);

    final age = liveAge((await settle(c)).value, DateTime.now())!;
    expect(age.why, LiveGap.noAnswer);
    expect(age.at.millisecondsSinceEpoch, saved.millisecondsSinceEpoch); // no fetched_at: when it was saved

    seen.clear();
    c.invalidate(forecastProvider);
    await settle(c);
    expect(seen, isNotEmpty);
    expect(seen.map((a) => a?.why), everyElement(LiveGap.noAnswer));

    api.up = true;
    c.invalidate(forecastProvider);
    expect(liveAge((await settle(c)).value, DateTime.now()), isNull);
    // The mark is for the screen only: it is never saved.
    expect((await LiveCache().read('forecast'))!.$1.keys, {'fetched_at', 'data'});
  });

  test('liveGapOf and the oldest of several readings', () {
    DioException e(DioExceptionType t) => DioException(requestOptions: RequestOptions(), type: t);
    expect(liveGapOf(e(DioExceptionType.connectionError)), LiveGap.noConnection);
    expect(liveGapOf(e(DioExceptionType.badResponse)), LiveGap.noAnswer);
    final a = (at: DateTime(2026, 1, 1, 7), why: LiveGap.waiting);
    final b = (at: DateTime(2026, 1, 1, 6), why: LiveGap.noConnection);
    expect(oldestLiveAge([null, a, b]), b);
    expect(oldestLiveAge([null]), isNull);
  });

  test('UV and air read half an hour ago are not old; the forecast is', () {
    final now = DateTime(2026, 10, 25, 7);
    final body = {'fetched_at': now.subtract(const Duration(minutes: 31)).millisecondsSinceEpoch ~/ 1000};
    expect(liveAge(body, now, after: readingsStaleAfter), isNull);
    expect(liveAge(body, now)?.why, LiveGap.waiting);
  });

  test('liveStaleSince', () {
    final now = DateTime(2026, 10, 25, 7);
    int unix(DateTime t) => t.millisecondsSinceEpoch ~/ 1000;
    expect(liveStaleSince({'fetched_at': unix(now.subtract(const Duration(minutes: 5)))}, now), isNull);
    expect(liveStaleSince({'fetched_at': unix(DateTime(2026, 10, 24, 22, 10))}, now), DateTime(2026, 10, 24, 22, 10));
    expect(liveStaleSince({'fetched_at': 0}, now), isNull);
    expect(liveStaleSince(null, now), isNull);
  });
}
