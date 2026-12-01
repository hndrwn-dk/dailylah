// Live arrivals for one stop: one fetch, parsed for the boards (two buses a service) and for the legs
// of a way with changes (all three), and a 30 s refetch that keeps the last list on screen.
import 'dart:async';

import 'package:dailylah/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/harness.dart';

/// Three 857s at the stop; counts the fetches, and can hold the next one open.
class _CountingApi extends FakeApi {
  int calls = 0;
  Completer<void>? hold;

  @override
  Future<Map<String, dynamic>> busArrival(String stopCode) async {
    calls++;
    if (hold case final h?) await h.future;
    String at(int min) => DateTime.now().add(Duration(minutes: min, seconds: 20)).toIso8601String();
    return {
      'data': {
        'Services': [
          {
            'ServiceNo': '857',
            'NextBus': {'EstimatedArrival': at(1), 'Load': 'SEA'},
            'NextBus2': {'EstimatedArrival': at(9), 'Load': 'SEA'},
            'NextBus3': {'EstimatedArrival': at(20), 'Load': 'SEA'},
          },
        ],
      },
    };
  }
}

void main() {
  test('one fetch: two buses a service for the boards, three for the legs', () async {
    final api = _CountingApi();
    final c = ProviderContainer(retry: noRetry, overrides: [apiProvider.overrideWithValue(api)]);
    addTearDown(c.dispose);
    c.listen(busArrivalProvider('60089'), (_, __) {});
    c.listen(legArrivalsProvider('60089'), (_, __) {});
    await c.read(busArrivalBodyProvider('60089').future);
    expect(c.read(busArrivalProvider('60089')).value!.map((e) => e.minutes), [1, 9]);
    expect(c.read(legArrivalsProvider('60089')).value!.map((e) => e.minutes), [1, 9, 20]);
    expect(api.calls, 1);
  });

  test('the 30 s refetch is a refresh: the last list stays while the new one comes', () async {
    final api = _CountingApi();
    final c = ProviderContainer(retry: noRetry, overrides: [apiProvider.overrideWithValue(api)]);
    addTearDown(c.dispose);
    c.listen(busArrivalProvider('60089'), (_, __) {});
    await c.read(busArrivalBodyProvider('60089').future);
    api.hold = Completer<void>();
    c.invalidate(busArrivalBodyProvider('60089')); // what the refetch timer does
    await Future<void>.delayed(Duration.zero);
    final during = c.read(busArrivalProvider('60089'));
    expect(during.isLoading, isTrue);
    expect(during.isRefreshing, isTrue, reason: 'a board keeps its rows (skipLoadingOnRefresh)');
    expect(during.isReloading, isFalse, reason: 'a reload would show the spinner instead of the rows');
    expect(during.value!.map((e) => e.minutes), [1, 9]);
    api.hold!.complete();
    await c.read(busArrivalBodyProvider('60089').future);
    expect(c.read(busArrivalProvider('60089')).isLoading, isFalse);
    expect(api.calls, 2);
  });
}
