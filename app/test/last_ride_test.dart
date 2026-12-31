// The last and first bus and train (lib/last_ride.dart): the day of service, holidays, changes of train, and
// silence when a time is not known.
import 'package:dailylah/data.dart';
import 'package:dailylah/last_ride.dart';
import 'package:dailylah/logic.dart';
import 'package:dailylah/models.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/harness.dart';

DateTime oct(int day, int hour, [int minute = 0]) => DateTime(2026, 10, day, hour, minute);

void main() {
  const none = DaysOff();

  test('Today stays on the evening before for a rider who is still out', () {
    final fav = householdFavorites;
    final home = fav.places[PlaceKind.home]!, work = fav.places[PlaceKind.work]!;
    final eve = oct(20, 23, 59);
    DateTime moment(DateTime now, {PlaceKind? at, Place? here, Favorites? of}) =>
        todayMoment(of ?? fav, now, at: at, here: here == null ? null : (lat: here.lat, lng: here.lng));
    expect(moment(oct(21, 0, 1), at: PlaceKind.work, here: work), eve);
    expect(moment(oct(21, 3, 59), here: work), eve);
    expect(moment(oct(21, 4), here: work), oct(21, 4));
    expect(moment(oct(20, 23, 30), here: work), oct(20, 23, 30));
    // Home already: the next day.
    expect(moment(oct(21, 0, 1), at: PlaceKind.home, here: home), oct(21, 0, 1));
    expect(moment(oct(21, 0, 1), here: home), oct(21, 0, 1));
    Place away(double lat, double lng) => Place(kind: PlaceKind.other, addrLat: lat, addrLng: lng);
    expect(moment(oct(21, 0, 1), here: away(home.lat + 0.004, home.lng)), oct(21, 0, 1), reason: '440 m from home');
    expect(moment(oct(21, 0, 1), here: away(home.lat + 0.005, home.lng)), eve);
    expect(moment(oct(21, 0, 1), here: away(3.1390, 101.6869)), oct(21, 0, 1), reason: 'in Kuala Lumpur');
    // Without a position: an hour, and only after a day with a trip.
    expect(moment(oct(21, 0, 59)), eve);
    expect(moment(oct(21, 1)), oct(21, 1));
    expect(moment(oct(26, 0, 30)), oct(26, 0, 30), reason: 'Sunday had no trip');
    // An early shift: not in the hour and a half before leaving for it.
    Favorites shift(int go, int back) => fav.copyWith(places: {
          ...fav.places,
          PlaceKind.work: work.copyWith(go: TimeOfDayHM(go, 0), back: TimeOfDayHM(back, 0)),
        });
    expect(moment(oct(21, 2, 29), here: work, of: shift(4, 12)), eve);
    expect(moment(oct(21, 2, 30), here: work, of: shift(4, 12)), oct(21, 2, 30));
    // A shift over midnight keeps its own hours.
    expect(moment(oct(21, 1), at: PlaceKind.work, here: work, of: shift(20, 8)), oct(21, 1));
    expect(moment(oct(21, 1), of: const Favorites()), oct(21, 1));
  });

  test('the day of service runs until 4 am', () {
    expect(serviceClock(oct(21, 0, 12)), (day: oct(20, 0), minutes: 24 * 60 + 12));
    expect(serviceClock(oct(21, 3, 59)).day, oct(20, 0));
    expect(serviceClock(oct(21, 4)), (day: oct(21, 0), minutes: 240));
    expect(serviceClock(DateTime(2027, 1, 1, 1)).day, DateTime(2026, 12, 31));
  });

  group('buses', () {
    const times = BusTimes({
      '10|1': [
        ['A', 330, 1432, 340, 1452, null, null],
        ['B', 335, 1440],
        ['bad'],
        ['A', 400, 1500],
      ],
      '11|1': 'x',
    });

    test('weekday, Saturday, Sunday and a public holiday', () {
      RideEnds at(DateTime t, [DaysOff off = none]) => times.ends('10|1', 'A', t, off)!;
      expect(at(oct(20, 23)).last, oct(20, 23, 52));
      expect(at(oct(24, 23)).last, oct(25, 0, 12), reason: "Saturday's last bus goes on Sunday");
      expect(at(oct(25, 0, 5)).running(oct(25, 0, 5)), isTrue);
      expect(at(oct(25, 0, 13)).gone(oct(25, 0, 13)), isTrue);
      expect(at(oct(25, 0, 13)).next, isNull, reason: 'none on Sunday');
      expect(at(oct(25, 12)).last, isNull);
      expect(at(oct(25, 12)).next, oct(26, 5, 30));
      final holiday = DaysOff(holidays: [Holiday(oct(20, 0), 'Deepavali')]);
      expect(at(oct(20, 23), holiday).last, isNull);
      expect(at(oct(19, 23, 55), holiday).next, isNull);
      // A stop that is the same every day, written once.
      expect(times.ends('10|1', 'B', oct(25, 12), none)!.last, oct(26, 0));
    });

    test('before the first bus of the day', () {
      final e = times.ends('10|1', 'A', oct(20, 4, 40), none)!;
      expect(e.next, oct(20, 5, 30));
      expect(e.running(oct(20, 4, 40)), isFalse);
      expect(e.gone(oct(20, 4, 40)), isFalse);
    });

    test('unknown is null, and one bus without times leaves the whole answer out', () {
      expect(times.ends('10|1', 'C', oct(20, 23), none), isNull);
      expect(times.ends('10|1', 'bad', oct(20, 23), none), isNull);
      expect(times.ends('11|1', 'A', oct(20, 23), none), isNull);
      const a = BusStop(code: 'A', name: 'A', road: '', lat: 1.3, lng: 103.8);
      NightWay? way(Map<String, String> services) =>
          busNightWay(times, [(stop: a, walk: 5, services: services)], oct(20, 23), none);
      expect(way({'10': '10|1'})!.leaveBy, oct(20, 23, 46));
      expect(way({'10': '10|1', '11': '11|1'}), isNull);
      expect(busNightWay(times, const [], oct(20, 23), none), isNull);
    });

    test('of two stops the one that lets you leave latest', () {
      const a = BusStop(code: 'A', name: 'A', road: '', lat: 1.3, lng: 103.8);
      const b = BusStop(code: 'B', name: 'B', road: '', lat: 1.3, lng: 103.8);
      String? stop(int walkB) => busNightWay(times, [
            (stop: a, walk: 2, services: {'10': '10|1'}),
            (stop: b, walk: walkB, services: {'10': '10|1'}),
          ], oct(20, 23), none)!
              .last!
              .from;
      expect(stop(5), 'B');
      expect(stop(15), 'A');
    });
  });

  group('trains', () {
    MrtStation st(String name, List<String> codes) => MrtStation(name: name, codes: codes, lat: 1.3, lng: 103.8);
    final a = st('A', ['EW1']), b = st('B', ['EW2']), c = st('C', ['EW3', 'NS5']), d = st('D', ['NS6']);
    final change = MrtRide(stations: [a, b, c, d], lines: const {'EWL', 'NSL'}, changes: const [2], legLines: const ['EWL', 'NSL']);
    TrainTimes times(List<List<Object>> runs) =>
        TrainTimes.fromBundle({'dates': {'2026-10-20': 0, '2026-10-21': 0}, 'runs': runs});

    test('the last train is the one that still makes the change', () {
      final t = times([
        [0, 'EWL', ['EW1', 'EW2', 'EW3'], [0, 2, 4], [330, 1400, 1410, 1430]],
        [0, 'NSL', ['NS5', 'NS6'], [0, 2], [331, 345, 1420]],
      ]);
      final e = t.ends(change, oct(20, 23))!;
      // 23:40 at C with 5 minutes to change: the 23:30 (at C 23:34) makes it, the 23:50 does not.
      expect(e.last, oct(20, 23, 30));
      expect(e.first, oct(20, 5, 30));
      expect(e.next, oct(21, 5, 30));
      expect(t.ends(change, oct(21, 0, 30))!.gone(oct(21, 0, 30)), isTrue);
    });

    test('round the Circle Line the train goes on where the timetable cuts it', () {
      final x = st('Marina Bay', ['CC33']), y = st('Promenade', ['CC4']), z = st('Nicoll Highway', ['CC5']);
      final ride = MrtRide(stations: [x, st('Bayfront', ['CC34']), y, z], lines: const {'CCL'}, legLines: const ['CCL']);
      final t = times([
        [0, 'CCL', ['CC32', 'CC33', 'CC34', 'CC4'], [0, 2, 4, 6], [330, 1400, 1420, 1440]],
        // Goes on at 5:36 am, 11:26 pm and 11:46 pm; the 12:06 am train ends at Promenade.
        [0, 'CCL', ['CC4', 'CC5', 'CC6'], [0, 2, 4], [336, 1406, 1426, 1450]],
        // The other way round.
        [0, 'CCL', ['CC4', 'CC34', 'CC5'], [0, 2, 4], [1446]],
      ]);
      final e = t.ends(ride, oct(20, 23))!;
      expect(e.first, oct(20, 5, 32));
      expect(e.last, oct(20, 23, 42));
    });

    test('trains after midnight on the eve of a holiday', () {
      final t = times([
        [0, 'EWL', ['EW1', 'EW2'], [0, 2], [330, 1560]],
      ]);
      expect(t.lateNight(oct(21, 1, 30)), isTrue);
      expect(t.lateNight(oct(21, 2, 3)), isFalse);
      expect(t.lateNight(oct(20, 22)), isFalse, reason: 'not night yet');
      expect(t.lateNight(oct(24, 1)), isFalse, reason: 'a day the timetable does not list');
    });

    test('a train that ends before the station does not count, nor the long way round a loop', () {
      final ride = MrtRide(stations: [a, b, c], lines: const {'EWL'}, legLines: const ['EWL']);
      final t = times([
        [0, 'EWL', ['EW1', 'EW2', 'EW3'], [0, 2, 4], [330, 1410]],
        [0, 'EWL', ['EW1', 'EW2'], [0, 2], [1440]],
        [0, 'EWL', ['EW1', 'EW9', 'EW3'], [0, 30, 60], [1450]],
        [0, 'NSL', ['EW1', 'EW3'], [0, 4], [1455]],
      ]);
      expect(t.ends(ride, oct(20, 23))!.last, oct(20, 23, 30));
    });

    test('a day, a line or an evening the timetable does not have is not known', () {
      final t = times([
        [0, 'EWL', ['EW1', 'EW2', 'EW3'], [0, 2, 4], [330, 1410]],
      ]);
      expect(t.ends(change, oct(20, 23)), isNull);
      final ride = MrtRide(stations: [a, b, c], lines: const {'EWL'}, legLines: const ['EWL']);
      expect(t.ends(ride, oct(25, 23)), isNull);
      expect(t.ends(ride, oct(21, 23, 45))!.next, isNull);
      expect(times([[0, 'EWL', ['EW1', 'EW3'], [0, 4], [330]]]).ends(ride, oct(20, 23)), isNull);
      expect(TrainTimes.fromBundle(const {'dates': 'x', 'runs': [1, [0], [0, 'EWL', ['EW1'], [], []]]}).runs, isEmpty);
    });
  });

  group('what the card says', () {
    NightWay way(DateTime last, DateTime next, DateTime now) => NightWay(
          running: !now.isAfter(last) && now.isBefore(next),
          last: (name: '10', from: 'A', walk: 5, at: last),
          next: (name: '10', from: 'A', walk: 5, at: next),
        );
    NightState? state(DateTime now, {bool home = true, bool complete = true, bool train = true}) => nightState(now,
        bus: way(oct(20, 23, 52), oct(21, 5, 30), now),
        train: train ? way(oct(20, 23, 38), oct(21, 5, 41), now) : null,
        home: home,
        complete: complete);

    test('from 10 pm on the way home, until both have gone', () {
      expect(state(oct(20, 21, 50)), isNull);
      expect(state(oct(20, 22)), NightState.last);
      expect(state(oct(20, 23, 45)), NightState.last);
      expect(state(oct(20, 23, 53)), NightState.gone);
      expect(state(oct(21, 2)), NightState.gone);
      expect(state(oct(20, 22), home: false), isNull);
      expect(state(oct(20, 23, 53), home: false), isNull);
      expect(nightState(oct(20, 23), home: true, complete: false), isNull);
    });

    test('a line that stops early is said earlier, only when every way is known', () {
      NightState? early({required bool complete}) => nightState(oct(20, 20),
          bus: way(oct(20, 21), oct(21, 5, 30), oct(20, 20)), home: true, complete: complete);
      expect(early(complete: true), NightState.last);
      expect(early(complete: false), isNull);
    });

    test('a live bus on a day without service says nothing', () {
      final way = busNightWay(const BusTimes({'10|1': [['A', null, null, 330, 1400]]}), [
        (stop: const BusStop(code: 'A', name: 'A', road: '', lat: 1.3, lng: 103.8), walk: 5, services: {'10': '10|1'}),
      ], oct(23, 22, 30), none, coming: true);
      expect(way!.running, isTrue);
      expect(nightState(oct(23, 22, 30), bus: way, home: true, complete: true), isNull);
    });

    test('before the first ones, for any trip; not half a day ahead', () {
      NightWay next(DateTime at) => NightWay(running: false, next: (name: '10', from: 'A', walk: 5, at: at));
      expect(nightState(oct(21, 4, 40), bus: next(oct(21, 5, 30)), home: false, complete: true), NightState.notYet);
      expect(nightState(oct(25, 8), bus: next(oct(26, 5, 30)), home: false, complete: true), isNull);
      expect(nightState(oct(25, 13), bus: next(oct(26, 5, 30)), home: true, complete: true), isNull);
    });
  });
  test('the harness has night times', () async {
    expect(TrainTimes.fromBundle((await NightBundles().load('train_times'))! as Map<String, dynamic>).runs, hasLength(2));
  });
}
