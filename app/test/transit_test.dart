import 'dart:convert';
import 'dart:io';

import 'package:dailylah/data.dart';
import 'package:dailylah/logic.dart';
import 'package:dailylah/models.dart';
import 'package:dailylah/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:dailylah/transit.dart';
import 'package:flutter_test/flutter_test.dart' hide within;

import 'support/harness.dart' show FakeApi;

dynamic _bundle(String name) => jsonDecode(File('../web/data/$name').readAsStringSync());

void main() {
  final stops = [for (final j in _bundle('bus_stops.json') as List) BusStop.fromBundle(j as Map<String, dynamic>)];
  final routes = BusRoutes.fromBundle(_bundle('bus_routes.json') as Map<String, dynamic>);
  final stations = [
    for (final j in _bundle('mrt_stations.json') as List) MrtStation.fromBundle(j as Map<String, dynamic>),
  ];
  final net = TransitNet.build(stops, routes, stations);

  group('transit net', () {
    test('the net has every bus stop that a route uses and one node per MRT station', () {
      expect(net.nodeCount, greaterThan(5000));
      expect(net.hasNode('92271'), isTrue);
      expect(net.hasNode('mrt:Marine Parade'), isTrue);
      expect(net.isEmpty, isFalse);
    });

    test('MRT neighbours are on the same prefix', () {
      expect(net.mrtNext('mrt:Marine Parade', 'TE'), containsAll(['mrt:Marine Terrace', 'mrt:Tanjong Katong']));
      final dtStations = {
        for (final s in stations)
          if (s.codes.any((c) => c.startsWith('DT'))) 'mrt:${s.name}',
      };
      // Bukit Panjang is on both BP and DT: its BP neighbours are LRT stations only.
      final bp = net.mrtNext('mrt:Bukit Panjang', 'BP');
      expect(bp, isNotEmpty);
      expect(bp.where((n) => dtStations.contains(n) && n != 'mrt:Bukit Panjang'), isEmpty);
    });

    test('walk links stay within 250 m', () {
      final links = net.walkLinks('92271');
      expect(links.every((l) => l.$2 <= transferWalkMetres), isTrue);
      expect(links.map((l) => l.$1), contains('92279'));
    });

    test('empty bundles give an empty net', () {
      expect(TransitNet.build(const [], BusRoutes.empty, const []).isEmpty, isTrue);
    });
  });

  group('transit options', () {
    const marineParade = Place(kind: PlaceKind.other, addrLat: 1.3050, addrLng: 103.9085);
    const stEngineeringHub = Place(kind: PlaceKind.other, addrLat: 1.3917, addrLng: 103.8480);
    final options = transitOptions(net, marineParade, stEngineeringHub);

    test('Marine Parade to ST Engineering Hub has a bus option with a change and an MRT option', () {
      expect(options, hasLength(3));
      expect(options.any((o) => o.changes >= 1 && o.rides.every((r) => r.kind == LegKind.bus)), isTrue);
      expect(options.any((o) => o.rides.any((r) => r.kind == LegKind.mrt && r.service == 'TEL')), isTrue);
      expect(options.map((o) => o.signature).toSet(), hasLength(3));
      for (var i = 1; i < options.length; i++) {
        expect(options[i].minutes, greaterThanOrEqualTo(options[i - 1].minutes));
      }
    });

    test('a trip with a direct bus puts a one-ride option first or second', () {
      const dEcosia = Place(kind: PlaceKind.other, addrLat: 1.306338, addrLng: 103.909649);
      const bendemeer = Place(kind: PlaceKind.other, addrLat: 1.326856, addrLng: 103.86951);
      final top = transitOptions(net, dEcosia, bendemeer).take(2);
      expect(top.any((o) => o.rides.length == 1 && o.rides.single.service == '966'), isTrue);
    });

    test('peak-hour and night services are left out', () {
      expect(peakOnlyService('196e'), isTrue);
      expect(peakOnlyService('670'), isTrue);
      expect(peakOnlyService('NR6'), isTrue);
      // City Direct starts below 650 (646 Tampines to Robinson Road), and has letters too.
      expect(peakOnlyService('646'), isTrue);
      expect(peakOnlyService('660M'), isTrue);
      expect(peakOnlyService('63M'), isFalse);
      expect(peakOnlyService('966'), isFalse);
      expect(peakOnlyService('857B'), isFalse);
      expect(peakOnlyService('70M'), isFalse);
      for (final o in options) {
        expect(o.rides.where((r) => peakOnlyService(r.service!)), isEmpty, reason: o.signature);
      }
    });

    test('a long hop on the expressway takes the time of its distance, not of one stop', () {
      BusStop stop(String code, double lng) => BusStop(code: code, name: code, road: '', lat: 1.35, lng: lng);
      const routes = BusRoutes({
        '161|1': [('A', 0), ('B', 0.4), ('C', 16.4), ('D', 16.8)],
      });
      final tiny = TransitNet.build([stop('A', 103.70), stop('B', 103.7036), stop('C', 103.84), stop('D', 103.8436)], routes, const []);
      const from = Place(kind: PlaceKind.other, addrLat: 1.35, addrLng: 103.70);
      const to = Place(kind: PlaceKind.other, addrLat: 1.35, addrLng: 103.8436);
      final ride = transitOptions(tiny, from, to).single.rides.single;
      expect(ride.stops, 3);
      expect(ride.minutes, firstBusWaitMinutes + 2 + 24 + 2);
    });

    test('no option rides back to where the start could walk to', () {
      for (final o in options) {
        expect(o.rides.skip(1).any((r) => r.from == 'mrt:Marine Parade' || r.from.startsWith('920')), isFalse,
            reason: o.signature);
      }
    });

    test('a station over 1 km away can be reached by a feeder bus', () {
      const gulCircle = Place(kind: PlaceKind.other, addrLat: 1.31796, addrLng: 103.676608); // 1.1 km from the station
      const rafflesPlace = Place(kind: PlaceKind.other, addrLat: 1.2837, addrLng: 103.8515);
      final found = transitOptions(net, gulCircle, rafflesPlace);
      expect(
        found.any((o) => o.rides.first.kind == LegKind.bus && o.rides.skip(1).any((r) => r.kind == LegKind.mrt)),
        isTrue,
        reason: found.map((o) => o.signature).join(', '),
      );
    });

    test('the same place gives no options', () {
      expect(transitOptions(net, marineParade, marineParade), isEmpty);
    });

    test('an empty net gives no options', () {
      final empty = TransitNet.build(const [], BusRoutes.empty, const []);
      expect(transitOptions(empty, marineParade, stEngineeringHub), isEmpty);
    });

    test('a ride never goes backwards on a loop', () {
      for (final o in options) {
        for (final r in o.rides.where((r) => r.kind == LegKind.bus)) {
          final codes = [for (final (c, _) in routes.routes[r.routeKey]!) c];
          final i = codes.indexOf(r.from);
          expect(i, isNonNegative);
          expect(codes.indexOf(r.to, i + 1), greaterThan(i), reason: '${r.service} ${r.from}>${r.to}');
          expect(r.stops, greaterThan(0));
        }
      }
    });

    test('legs add up and run from door to door', () {
      for (final o in options) {
        expect(o.minutes, o.legs.fold<int>(0, (s, l) => s + l.minutes));
        expect(o.legs.first.from, '');
        expect(o.legs.last.to, '');
        for (var i = 1; i < o.legs.length; i++) {
          expect(o.legs[i].from, o.legs[i - 1].to);
          expect(o.legs[i].kind == LegKind.walk && o.legs[i - 1].kind == LegKind.walk, isFalse);
        }
      }
    });

    test('fast enough', () {
      final watch = Stopwatch()..start();
      transitOptions(net, marineParade, stEngineeringHub);
      expect(watch.elapsedMilliseconds, lessThan(1500));
    });
  });

  test('direct buses for later: the quickest first, those of some hours only last, at most six', () {
    DirectRide ride(String s, int m) => DirectRide(service: s, alightAt: 'B', stops: 3, km: 2, minutes: m);
    final rides = {for (final r in [ride('NR1', 2), ride('36', 20), ride('14', 12), ride('16', 12)]) r.service: r};
    expect([for (final r in plannedRides(rides)) r.service], ['14', '16', '36', 'NR1']);
    expect([for (final r in plannedRides(rides, only: '36')) r.service], ['36']);
    expect(plannedRides({for (var i = 1; i < 9; i++) '$i': ride('$i', i)}), hasLength(6));
  });

  group('a lift is out', () {
    // Next to Potong Pasir station, and Raffles Place: one line and one change at Dhoby Ghaut.
    const potongPasir = Place(kind: PlaceKind.other, addrLat: 1.3315, addrLng: 103.8690);
    const raffles = Place(kind: PlaceKind.other, addrLat: 1.2841, addrLng: 103.8514);
    LiftTrip? trip(Set<String> out, {Place to = raffles, String? line}) =>
        liftTrip(potongPasir, to, out: out, stations: stations, stops: stops, routes: routes, line: line);

    test('no way boards, changes or gets off at an avoided station, and trains still pass it', () {
      expect(transitOptions(net, potongPasir, raffles).any((o) => stationsUsed(o, {'Potong Pasir'}).isNotEmpty), isTrue);
      const avoid = {'Potong Pasir', 'Dhoby Ghaut'};
      final ways = transitOptions(net, potongPasir, raffles, avoid: avoid);
      expect(ways, isNotEmpty);
      expect(ways.every((o) => stationsUsed(o, avoid).isEmpty), isTrue);
      // Woodleigh to Raffles Place still rides through Potong Pasir.
      const woodleigh = Place(kind: PlaceKind.other, addrLat: 1.3392, addrLng: 103.8708);
      final through = transitOptions(net, woodleigh, raffles, avoid: const {'Potong Pasir'});
      expect(through.any((o) => o.rides.any((r) => r.service == 'NEL' && r.fromName == 'Woodleigh')), isTrue);
    });

    test('where he gets on, changes or gets off counts; another station does not', () {
      for (final st in ['Potong Pasir', 'Dhoby Ghaut', 'Raffles Place']) {
        final hit = trip({st, 'Marsiling'})!;
        expect(hit.stations, [st]);
        expect(stationsUsed(hit.way!, {st, 'Marsiling'}), isEmpty);
        expect(hit.extra, isNotNull);
      }
      expect(trip({'Boon Keng'}), isNull, reason: 'only passed');
      expect(trip({}), isNull);
    });

    test('the line he picked for the trip decides; a walk needs no train', () {
      // From Tampines on the Downtown Line, the East West Line station's end is still Raffles Place's.
      const tampines = Place(kind: PlaceKind.other, addrLat: 1.35159, addrLng: 103.94503);
      final usual = pickedMrtChoice(stations, potongPasir, raffles, null)!;
      expect(usual.plan.board.name, 'Potong Pasir');
      final onDtl = [
        for (final c in mrtChoices(stations, tampines, raffles, routes: routes, stops: stops))
          if (c.line != null) c,
      ].first;
      expect(pickedMrtChoice(stations, tampines, raffles, onDtl.line, routes: routes, stops: stops)!.plan.board.codes,
          onDtl.plan.board.codes);
      expect(pickedMrtChoice(stations, tampines, raffles, 'no such line')!.line, isNull);
      expect(trip({'Potong Pasir'}, to: const Place(kind: PlaceKind.other, addrLat: 1.3330, addrLng: 103.8700)), isNull);
    });

    test('a disrupted line is no way around', () async {
      final alerts = await FakeApi(disruptedLine: 'EWL').trainAlerts();
      final hit = liftTrip(potongPasir, raffles,
          out: const {'Potong Pasir'}, stations: stations, stops: stops, routes: routes, alerts: alerts)!;
      expect(trip({'Potong Pasir'})!.way!.rides.map((r) => r.service), contains('EWL'));
      expect(hit.way!.rides.map((r) => r.service), isNot(contains('EWL')));
    });

    test('without buses or any way round, the lift is still told', () {
      final hit = liftTrip(potongPasir, raffles,
          out: {for (final st in stations) st.name}, stations: stations, stops: const [], routes: BusRoutes.empty)!;
      expect(hit.stations, ['Potong Pasir', 'Dhoby Ghaut', 'Raffles Place']);
      expect((hit.way, hit.extra), (null, null));
    });

    test('ways without the station come first, then the usual one, each once', () {
      TransitOption way(String service, String from) => TransitOption([
            TransitLeg(
                kind: LegKind.mrt, from: 'mrt:$from', to: 'mrt:B', fromName: from, toName: 'B', minutes: 9, service: service, stops: 2),
          ]);
      final ways = liftFirst([way('NEL', 'Near'), way('EWL', 'C')], [way('NEL', 'Out'), way('CCL', 'Out'), way('DTL', 'Out')]);
      expect(ways.map((o) => o.signature), ['NEL', 'EWL', 'CCL']);
      final usual = [way('NEL', 'Out'), way('CCL', 'Out')];
      expect(liftFirst(const [], usual), usual, reason: 'no way without: nothing is dropped');
    });

    test('the list of a trip changes only for a rider who needs lifts', () async {
      const ends = (1.3315, 103.8690, 1.2841, 103.8514);
      Future<List<TransitOption>> ways(bool needs) async {
        final box = ProviderContainer(retry: noRetry, overrides: [
          initialFavoritesProvider.overrideWithValue(Favorites(needsLifts: needs)),
          busStopsProvider.overrideWith((ref) async => stops),
          busRoutesProvider.overrideWith((ref) async => routes),
          mrtStationsProvider.overrideWith((ref) async => stations),
          liftsProvider.overrideWithValue(const [LiftNotice(code: 'NE10', station: 'Potong Pasir')]),
          trainAlertsProvider.overrideWith((ref) => const Stream.empty()),
        ]);
        addTearDown(box.dispose);
        final sub = box.listen(tripWaysProvider(ends), (_, __) {});
        await box.read(transitNetProvider.future);
        await box.pump();
        return sub.read();
      }

      final usual = await ways(false), lifts = await ways(true);
      expect(stationsUsed(usual.first, {'Potong Pasir'}), isNotEmpty);
      expect(stationsUsed(lifts.first, {'Potong Pasir'}), isEmpty);
      expect(lifts.length, inInclusiveRange(2, 4));
    });
  });

  test('the options provider finds the Marine Parade trip once the net is built', () async {
    final box = ProviderContainer(retry: noRetry, overrides: [
      busStopsProvider.overrideWith((ref) async => stops),
      busRoutesProvider.overrideWith((ref) async => routes),
      mrtStationsProvider.overrideWith((ref) async => stations),
    ]);
    addTearDown(box.dispose);
    const ends = (1.3050, 103.9085, 1.3917, 103.8480);
    final sub = box.listen(transitOptionsProvider(ends), (_, __) {});
    expect(sub.read(), isEmpty);
    await box.read(transitNetProvider.future);
    expect(box.read(transitOptionsProvider(ends)), hasLength(3));
    sub.close();
  });
}
