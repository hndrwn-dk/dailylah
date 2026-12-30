// LTA's train and bus notices (lib/notices.dart): which line or bus a message is about, what it means for the
// rider, and silence when it cannot be told.
import 'package:dailylah/data.dart';
import 'package:dailylah/l10n.dart';
import 'package:dailylah/logic.dart';
import 'package:dailylah/models.dart';
import 'package:dailylah/notices.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/harness.dart';

const s = S();
final now = DateTime(2026, 10, 20, 7);

/// As sent by LTA on 30 December 2026.
const woodlands = '30/12/2026 08:40-Bus services 170 and 170X have been diverted from Woodlands Road to ply along '
    'Woodlands Avenue 3 and Woodlands Centre Road in the Woodlands Direction, due to heavy traffic entering Woodlands '
    'Checkpoint. 4 bus stops skipped: BS 46021, BS 46031, BS 46041 & BS 46051.';

Map<String, String> seg(String line, String stations, {String bus = '', String shuttle = '', String dir = 'Both'}) => {
      'Line': line, 'Direction': dir, 'Stations': stations, 'FreePublicBus': bus, 'FreeMRTShuttle': shuttle, 'MRTShuttleDirection': '', //
    };

List<String> down(Map<String, dynamic> body) =>
    [for (final x in lineStatuses(body, trainLines.keys.toSet())) if (x.disrupted) x.line];

void main() {
  group('disruptions', () {
    test("LTA's STL and PTL are the Sengkang and Punggol LRT", () {
      expect(down(trainNotice(const [], segments: [seg('STL', 'SW1,SW2')])), ['SLRT']);
      expect(down(trainNotice(const [], segments: [seg('PTL', 'PE1,PE2')])), ['PLRT']);
    });

    test('says where, with station names, and the free buses and shuttle', () {
      const names = {'SW1': 'Cheng Lim', 'SW2': 'Farmway', 'SW3': 'Kupang', 'SW4': 'Thanggam'};
      LineStatus one(Map<String, String> x) =>
          lineStatuses(trainNotice(const [], segments: [x]), {'SLRT'}).single;
      expect(mrtAffected(s, one(seg('STL', 'SW1,SW2,SW3,SW4', bus: 'SW1,SW2,SW3,SW4', shuttle: 'SW1,SW4')), names), [
        'Affected: Cheng Lim to Thanggam, both ways',
        'Free buses at these stations',
        'Free shuttle at Cheng Lim and Thanggam',
      ]);
      expect(mrtAffected(s, one(seg('STL', 'SW1,SW4', dir: 'Sengkang', bus: 'Free bus service island wide')), names), [
        'Affected: Cheng Lim and Thanggam, towards Sengkang',
        'Free buses across the island',
      ]);
      // A code the phone does not know stays a code; an interchange is one station.
      expect(mrtAffected(s, one(seg('STL', 'SW1', shuttle: 'SW1|NE16,XX9;SW4')), names).last,
          'Free shuttle at Cheng Lim, XX9 and Thanggam');
    });

    test('one line down in two directions keeps both', () {
      final st = lineStatuses(
          trainNotice(const [], segments: [seg('EWL', 'EW1,EW2', dir: 'Pasir Ris'), seg('EWL', 'EW4,EW5', dir: 'Tuas Link')]),
          {'EWL'}).single;
      expect(mrtAffected(s, st, const {}), ['Affected: EW1 and EW2, towards Pasir Ris', 'Affected: EW4 and EW5, towards Tuas Link']);
    });

    test('without segments only the line in the message is down; every line when it names none', () {
      Map<String, dynamic> body(String m) {
        final b = trainNotice([m]);
        ((b['data'] as Map)['value'] as Map)['Status'] = 2;
        return b;
      }

      expect(down(body('1710hrs: NEL – No train service between HarbourFront and Dhoby Ghaut.')), ['NEL']);
      expect(down(body('Train services are affected.')), hasLength(trainLines.length));
      expect(down(body(woodlands)), isEmpty, reason: 'a bus notice is no MRT disruption');
    });
  });

  group('delays', () {
    Map<String, MrtDelay> delays(List<String> m, {DateTime? at, String posted = '2026-10-20 06:40:00'}) =>
        mrtDelays(trainNotice(m, at: posted), at ?? now);

    test('a delay LTA still calls normal service', () {
      final d = delays([delayMessage]).values.single;
      expect(d.line, 'EWL');
      expect(d.text, startsWith('Additional travelling time of 15 minutes'));
      expect(d.at, DateTime(2026, 10, 20, 6, 40));
      expect(lineStatuses(trainNotice([delayMessage]), {'EWL'}).single.disrupted, isFalse);
    });

    test('the head of the message in its usual forms', () {
      expect(delays(['[NSL]: Delay of 10 mins due to a signal fault.']).keys, ['NSL']);
      expect(delays(['NSL/EWL: Longer waiting time at Jurong East.']).keys, unorderedEquals(['NSL', 'EWL']));
      expect(delays(['Delay on the Thomson-East Coast Line this morning.']).keys, ['TEL']);
      expect(delays(['1015hrs: SKLRT - Slower train service.']).keys, ['SLRT']);
    });

    test('silent when the line is not named, the text is no delay, or it is about buses', () {
      expect(delays(['Expect delays this morning.']), isEmpty);
      expect(delays(['EWL: Station exit B is closed.']), isEmpty);
      expect(delays([woodlands]), isEmpty);
      expect(delays(const []), isEmpty);
      expect(mrtDelays(null, now), isEmpty);
      expect(mrtDelays({'data': {'value': {'Message': 'x'}}}, now), isEmpty);
    });

    test('ends with "resumed", and with the day of service', () {
      expect(delays([delayMessage, '0655hrs: EWL - Normal train service has resumed.']), isEmpty);
      expect(delays([delayMessage, '0655hrs: NSL - Normal train service has resumed.']).keys, ['EWL']);
      expect(delays([delayMessage, '0655hrs: EWL - Delay. Service will be resumed at 8 am.']).keys, ['EWL']);
      expect(delays([delayMessage], at: DateTime(2026, 10, 21, 0, 30)).keys, ['EWL']);
      expect(delays([delayMessage], at: DateTime(2026, 10, 21, 7)), isEmpty);
    });
  });

  group('bus diversions', () {
    List<BusNotice> read(List<String> m) => busNotices(trainNotice(m));

    test('a real notice: both services and the four stops', () {
      final n = read([woodlands]).single;
      expect(n.services, {'170', '170X'});
      expect(n.skipped, {'46021', '46031', '46041', '46051'});
      expect(n.allListed, isTrue);
      expect(n.text, startsWith('Bus services 170 and 170X'));
    });

    test('lists of services, letters and night buses', () {
      expect(read(['Bus services 10, 14e, 16 & 32 will be diverted.']).single.services, {'10', '14E', '16', '32'});
      expect(read(['Buses 7, 77 and NR8 are diverted.']).single.services, {'7', '77', 'NR8'});
      expect(read(['Service 5 skips 3 bus stops.']).single.services, {'5'});
    });

    test('a stop to board at instead is not a skipped stop, and a short list is not taken as whole', () {
      final n = read(['Bus service 10 diverted. 3 bus stops skipped: BS 75059. Please board at BS 75009 instead.']).single;
      expect(n.skipped, {'75059'});
      expect(n.allListed, isFalse);
    });

    test('no notice from other texts, and none after "resumed"', () {
      expect(read([delayMessage]), isEmpty);
      expect(read(['Some buses are diverted.']), isEmpty);
      expect(read(['Bus service 10 now has double deckers.']), isEmpty);
      expect(read([diversionMessage, 'Bus service 10 has resumed its normal route.']), isEmpty);
    });

    test('what it means at the stop', () {
      BusNoticeEffect at(String board, {String? off}) =>
          busNoticesFor(read([woodlands]), ['170', '961'], board: board, alight: {if (off != null) '170': off}).single.effect;
      expect(at('46021'), BusNoticeEffect.skipsBoard);
      expect(at('44009', off: '46051'), BusNoticeEffect.skipsAlight);
      expect(at('44009', off: '46009'), BusNoticeEffect.otherStops);
      expect(busNoticesFor(read([woodlands]), ['961'], board: '46021'), isEmpty);
      expect(busNoticesFor(read(['Bus service 170 is diverted.']), ['170'], board: '1').single.effect, BusNoticeEffect.unknown);
    });
  });

  test('neighbouring stations only are said as "first to last"', () {
    expect(isRun(['NE1', 'NE3', 'NE4']), isFalse);
    expect(isRun(['NE1', 'NE3', 'NE4'], known: {'NE1', 'NE3', 'NE4', 'NE5'}), isTrue, reason: 'there is no NE2');
    expect(isRun(['NE1', 'NE3', 'NE5'], known: {'NE1', 'NE3', 'NE4', 'NE5'}), isFalse);
    expect(isRun(['EW5', 'EW4', 'EW3']), isTrue);
    expect(isRun(['EW1', 'EW2']), isFalse);
    expect(isRun(['CG1', 'EW4', 'EW5']), isFalse);
    expect(stationNames(const [MrtStation(name: 'Tampines', codes: ['EW2', 'DT32'], lat: 0, lng: 0)]),
        {'EW2': 'Tampines', 'DT32': 'Tampines'});
  });

  test('the alert says the stations by name', () {
    final st = lineStatuses(trainNotice(const [], segments: [seg('EWL', 'EW1,EW2,EW3')]), {'EWL'}).single;
    expect(mrtNote(s, [st], names: const {'EW1': 'Pasir Ris', 'EW3': 'Simei'}).body, 'Affected: Pasir Ris to Simei, both ways');
  });
}
