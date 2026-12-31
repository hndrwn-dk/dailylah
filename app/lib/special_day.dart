/// The special day card of Today: public holidays from `holidays.json` on their own, with what people wrote by hand
/// about a day in `special_days.json`. Pure functions, no Flutter, no I/O. A row of the file that does not read is
/// left out, never an error; an entry nobody has checked is not shown.
library;

import 'data.dart' show PublicEvent;
import 'l10n.dart';
import 'last_ride.dart' show serviceClock;
import 'logic.dart';
import 'models.dart' show trainLines;

/// The only sites a link of the file may open, with their subdomains. `backend/tests/test_special_days.py` reads
/// this list too.
const officialHosts = [
  'lta.gov.sg',
  'mom.gov.sg',
  'police.gov.sg',
  'ura.gov.sg',
  'nparks.gov.sg',
  'pa.gov.sg',
  'mccy.gov.sg',
  'mindef.gov.sg',
  'ndp.gov.sg',
  'smrt.com.sg',
  'sbstransit.com.sg',
  'towertransit.sg',
  'go-aheadsingapore.com',
  'visitsingapore.com',
  'gardensbythebay.com.sg',
  'singaporegp.sg',
];

/// [raw] as a link the app may open: https on one of [officialHosts], nothing else in the way. Null otherwise.
Uri? officialLink(Object? raw) {
  if (raw is! String) return null;
  final u = Uri.tryParse(raw);
  if (u == null || u.scheme != 'https' || u.userInfo.isNotEmpty || u.hasPort) return null;
  return officialHosts.any((h) => u.host == h || u.host.endsWith('.$h')) ? u : null;
}

typedef SpecialEvent = ({String name, String place, int? minutes, String note});
typedef SpecialRoad = ({String name, int? from, int? to});
typedef SpecialStation = ({String name, String note});
typedef SpecialRide = ({String name, List<String> lines});
typedef SpecialLink = ({String name, Uri url});

/// Longest texts and lists of an entry, as the backend test checks them.
const specialNameMax = 40, specialLineMax = 80, specialNoteMax = 120, specialRowsMax = 4;

/// Days an entry may show before it, and days it may last after its first one.
const specialShowMax = 7, specialSpanMax = 4;

final _dayText = RegExp(r'^\d{4}-\d{2}-\d{2}$');
final _timeText = RegExp(r'^([0-2]\d):([0-5]\d)$');

DateTime? _date(Object? v) {
  if (v is! String || !_dayText.hasMatch(v)) return null;
  final d = DateTime.tryParse(v);
  // "2027-02-30" reads as 2 March.
  return d != null && dayKey(d) == v ? d : null;
}

/// Minutes since the midnight of the day; "26:00" is 2 am of the night after it.
int? _minutes(Object? v) {
  final m = v is String ? _timeText.firstMatch(v) : null;
  final out = m == null ? null : int.parse(m[1]!) * 60 + int.parse(m[2]!);
  return out == null || out > 28 * 60 ? null : out;
}

String? _text(Object? v, int max) {
  if (v is! String) return null;
  final t = v.trim();
  return t.isEmpty || t.length > max ? null : t;
}

DateTime _plus(DateTime d, int days) => DateTime(d.year, d.month, d.day + days);

int _daysBetween(DateTime a, DateTime b) =>
    DateTime.utc(b.year, b.month, b.day).difference(DateTime.utc(a.year, a.month, a.day)).inDays;

/// Buses after their usual last one: [any] of them, or only the services in [only].
class LaterBuses {
  const LaterBuses({this.any = false, this.certain = false, this.only = const {}});
  final bool any;

  /// Some buses do run later, not only may.
  final bool certain;
  final Set<String> only;

  factory LaterBuses.of(Object? v) => switch (v) {
        'some' => const LaterBuses(any: true, certain: true),
        'unknown' => const LaterBuses(any: true),
        final List<dynamic> l => LaterBuses(only: {for (final x in l) if (x is String && x.isNotEmpty) x}, certain: true),
        _ => const LaterBuses(),
      };

  bool get none => !any && only.isEmpty;
  bool runs(String service) => any || only.contains(service);
}

/// One entry of `special_days.json`.
class SpecialDay {
  const SpecialDay({
    required this.id,
    required this.name,
    required this.day,
    required this.until,
    required this.show,
    required this.checked,
    this.events = const [],
    this.roads = const [],
    this.stations = const [],
    this.rides = const [],
    this.buses = const LaterBuses(),
    this.lines = const {},
    this.links = const [],
  });
  final String id, name;

  /// Its first and its last day, and the day its card first shows.
  final DateTime day, until, show;

  /// When someone last read the official notices.
  final DateTime checked;
  final List<SpecialEvent> events;
  final List<SpecialRoad> roads;
  final List<SpecialStation> stations;
  final List<SpecialRide> rides;
  final LaterBuses buses;

  /// Lines that may run later than LTA's timetable says.
  final Set<String> lines;
  final List<SpecialLink> links;

  /// Null when it does not read, or nobody has checked it yet.
  static SpecialDay? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = _text(j['id'], specialNameMax), name = _text(j['name'], specialNameMax);
    final day = _date(j['day']), checked = _date(j['checked']);
    if (id == null || name == null || day == null || checked == null) return null;
    final until = j['until'] == null ? day : _date(j['until']);
    final show = j['show'] == null ? _plus(day, -1) : _date(j['show']);
    if (until == null || show == null) return null;
    final span = _daysBetween(day, until), before = _daysBetween(show, day);
    if (span < 0 || span > specialSpanMax || before < 0 || before > specialShowMax) return null;
    List<T> rows<T extends Object>(String key, T? Function(Map<dynamic, dynamic> r) read) => [
          if (j[key] case final List<dynamic> l)
            for (final r in l)
              if (r is Map)
                if (read(r) case final x?) x,
        ].take(specialRowsMax).toList();
    Set<String> lines(Object? v) => {if (v is List) for (final l in v) if (l is String && trainLines.containsKey(l)) l};
    final later = j['later'];
    return SpecialDay(
      id: id,
      name: name,
      day: day,
      until: until,
      show: show,
      checked: checked,
      events: rows('events', (r) {
        final n = _text(r['n'], specialLineMax);
        return n == null
            ? null
            : (
                name: n,
                place: _text(r['p'], specialLineMax) ?? '',
                minutes: _minutes(r['t']),
                note: _text(r['note'], specialNoteMax) ?? '',
              );
      }),
      roads: rows('roads', (r) {
        final n = _text(r['n'], specialLineMax);
        return n == null ? null : (name: n, from: _minutes(r['from']), to: _minutes(r['to']));
      }),
      stations: rows('stations', (r) {
        final n = _text(r['n'], specialLineMax);
        return n == null ? null : (name: n, note: _text(r['note'], specialNoteMax) ?? '');
      }),
      rides: rows('rides', (r) {
        final n = _text(r['n'], specialLineMax);
        return n == null ? null : (name: n, lines: lines(r['lines']).toList());
      }),
      buses: later is Map ? LaterBuses.of(later['buses']) : const LaterBuses(),
      lines: later is Map ? lines(later['lines']) : const {},
      links: rows('links', (r) {
        final n = _text(r['n'], specialLineMax);
        final u = officialLink(r['u']);
        return n == null || u == null ? null : (name: n, url: u);
      }),
    );
  }

  static List<SpecialDay> fromBundle(Object? raw) => [
        if (raw is List)
          for (final r in raw)
            if (fromJson(r) case final d?) d,
      ];

  bool covers(DateTime date) => !date.isBefore(day) && !date.isAfter(until);
}

/// What the checked entries say about late rides in the night of [now] (until 4 am it is the night before).
class LateRides {
  const LateRides(this.entries);
  final List<SpecialDay> entries;

  factory LateRides.on(List<SpecialDay> days, DateTime now) {
    final night = serviceClock(now).day;
    return LateRides([for (final d in days) if (d.covers(night) && (!d.buses.none || d.lines.isNotEmpty)) d]);
  }

  bool get anyBus => entries.any((d) => !d.buses.none);

  /// Some buses do run later, not only may.
  bool get certain => entries.any((d) => d.buses.certain);
  bool bus(String service) => entries.any((d) => d.buses.runs(service));
  Set<String> get lines => {for (final d in entries) ...d.lines};
}

/// One special day card: public holidays in a row, the entries that belong to them, or one entry on its own.
class SpecialCard {
  const SpecialCard({required this.id, required this.clock, this.holidays = const [], this.extras = const [], this.longBreak});

  /// What the X remembers.
  final String id;
  final DateTime clock;

  /// Holidays on days in a row; empty when they are over or there are none.
  final List<Holiday> holidays;
  final List<SpecialDay> extras;

  /// First and last day off in a row, with the weekend, when that makes 3 or more.
  final (DateTime, DateTime)? longBreak;

  DateTime get today => dateOnly(clock);
  DateTime get night => serviceClock(clock).day;

  /// The entry the card is named after: one before the holiday, or one without any.
  SpecialDay? get _lead {
    for (final d in extras) {
      if (holidays.isEmpty || d.day.isBefore(holidays.first.date)) return d;
    }
    return null;
  }

  /// Named after a day before the holidays ("New Year's Eve").
  bool get beforeHoliday => holidays.isNotEmpty && _lead != null;

  String get name => _lead?.name ?? holidayName;

  String get holidayName {
    final names = <String>{for (final h in holidays) h.name.replaceAll(RegExp(r'\s*\(Observed\)$', caseSensitive: false), '')};
    return names.join(' and ');
  }

  /// Days until the first day of [name]; 0 from that day on.
  int get daysAway {
    final d = _lead;
    if (d != null && d.covers(night)) return 0;
    final n = _daysBetween(today, d?.day ?? holidays.first.date);
    return n < 0 ? 0 : n;
  }
}

/// Public holidays of [all] in runs of days in a row.
List<List<Holiday>> holidayRuns(List<Holiday> all) {
  final sorted = [...all]..sort((a, b) => a.date.compareTo(b.date));
  final out = <List<Holiday>>[];
  for (final h in sorted) {
    final gap = out.isEmpty ? null : _daysBetween(out.last.last.date, h.date);
    if (gap == 0) continue;
    gap == 1 ? out.last.add(h) : out.add([h]);
  }
  return out;
}

(DateTime, DateTime)? _longBreak(List<Holiday> run, List<Holiday> all) {
  final free = {for (final h in all) dayKey(h.date)};
  bool off(DateTime d) => d.weekday >= DateTime.saturday || free.contains(dayKey(d));
  var (from, to) = (dateOnly(run.first.date), dateOnly(run.last.date));
  while (off(_plus(from, -1))) {
    from = _plus(from, -1);
  }
  while (off(_plus(to, 1))) {
    to = _plus(to, 1);
  }
  return _daysBetween(from, to) >= 2 ? (from, to) : null;
}

/// The cards of [clock], the one to show first. A holiday counts from 4 am the day before until it ends at midnight;
/// an entry from 4 am on its `show` day until 4 am after its last night. An entry on a holiday or the day before
/// belongs to the holiday's card.
List<SpecialCard> specialCards(List<Holiday> holidays, List<SpecialDay> days, DateTime clock) {
  final today = dateOnly(clock), night = serviceClock(clock).day;
  final open = [
    for (final d in days)
      if (!night.isBefore(d.show) && !night.isAfter(d.until)) d,
  ]..sort((a, b) => a.day.compareTo(b.day));
  final joined = <SpecialDay>{};
  final out = <SpecialCard>[];
  for (final run in holidayRuns(holidays)) {
    final eve = _plus(run.first.date, -1), last = dateOnly(run.last.date);
    final mine = [
      for (final d in open)
        if (!joined.contains(d) && !d.until.isBefore(eve) && !d.day.isAfter(last)) d,
    ];
    final over = today.isAfter(last);
    if (mine.isEmpty && (over || night.isBefore(eve))) continue;
    joined.addAll(mine);
    out.add(SpecialCard(
      id: 'holiday-${dayKey(run.first.date)}',
      clock: clock,
      holidays: over ? const [] : run,
      extras: mine,
      longBreak: over ? null : _longBreak(run, holidays),
    ));
  }
  for (final d in open) {
    if (!joined.contains(d)) out.add(SpecialCard(id: d.id, clock: clock, extras: [d]));
  }
  // The nearest one first; of two on the same day the holiday.
  final order = {for (final (i, c) in out.indexed) c: i};
  return out..sort((a, b) {
      final n = a.daysAway.compareTo(b.daysAway);
      return n != 0 ? n : order[a]!.compareTo(order[b]!);
    });
}

// ---------------------------------------------------------------- what the card and its sheet say

enum SpecialIcon { event, road, train, bus, holiday }

/// One row: what, and under it where and when.
typedef SpecialLine = ({SpecialIcon icon, String title, String sub, List<String> lines});

SpecialLine _line(SpecialIcon icon, String title, String sub, [List<String> lines = const []]) =>
    (icon: icon, title: title, sub: sub, lines: lines);

/// "Tomorrow: Hari Raya Puasa".
String specialTitle(S s, SpecialCard c) => s.specialTitle(c.name, c.daysAway);

/// "Public holiday on Wed 10 Mar", or the days of an entry without one. [noTrip]: today would have had a trip to
/// work or school.
String specialWhen(S s, SpecialCard c, {bool noTrip = false}) {
  if (c.holidays.isEmpty) {
    final d = c.extras.first;
    return s.dayRange(d.day, d.until);
  }
  final (first, last) = (dateOnly(c.holidays.first.date), dateOnly(c.holidays.last.date));
  final started = !c.today.isBefore(first);
  final when = !started
      ? (first == last ? s.holidayOn(s.dayDate(first)) : s.holidayFromTo(s.dayRange(first, last)))
      : (c.today == last ? s.holidayTodayOnly : s.holidayUntil(s.dayDate(last)));
  if (started && noTrip) return '$when. ${s.holidayNoTrip}';
  return c.beforeHoliday ? s.holidayNamed(c.holidayName, when) : when;
}

String _time(S s, int minutes) {
  final t = DateTime(2000, 1, 1, 0, minutes);
  return t.minute == 0 ? s.hour12(t) : s.clock12(t);
}

SpecialLine _event(S s, SpecialEvent e, {String date = ''}) {
  final time = e.minutes == null ? (e.note.isEmpty ? s.timeToCome : '') : _time(s, e.minutes!);
  // "Fireworks from 10:30 PM" says it already.
  final when = e.note.contains(time) ? '' : time;
  return _line(SpecialIcon.event, e.name, [e.place, date, when, e.note].where((x) => x.isNotEmpty).join(' · '));
}

SpecialLine _road(S s, SpecialRoad r) => _line(
    SpecialIcon.road, s.roadsClosed(r.from == null ? null : _time(s, r.from!), r.to == null ? null : _time(s, r.to!)), r.name);

/// "Trains and some buses run later"; null when the entries say nothing about it.
SpecialLine? _later(S s, List<SpecialDay> days) {
  final rides = [for (final d in days) ...d.rides];
  final buses = days.any((d) => !d.buses.none), sure = days.any((d) => d.buses.certain);
  final stations = [for (final d in days) ...d.stations].firstOrNull;
  final at = stations == null ? '' : [stations.name, stations.note].where((x) => x.isNotEmpty).join(': ');
  if (rides.isEmpty && !buses) return stations == null ? null : _line(SpecialIcon.train, stations.name, stations.note);
  return _line(rides.isEmpty ? SpecialIcon.bus : SpecialIcon.train,
      rides.isNotEmpty && !buses ? rides.first.name : s.ridesLater(trains: rides.isNotEmpty, sure: sure),
      at.isEmpty ? s.checkOperator : at);
}

List<SpecialLine> _holiday(S s, SpecialCard c) {
  if (c.holidays.isEmpty) return const [];
  final left = [for (final h in c.holidays) if (!dateOnly(h.date).isBefore(c.today)) dateOnly(h.date)];
  return [
    if (c.longBreak case (final from, final to) when c.today.isBefore(to))
      _line(SpecialIcon.holiday, s.longWeekend(_daysBetween(from, to) + 1), s.dayRange(from, to)),
    if (left.any((d) => d.weekday != DateTime.sunday))
      _line(SpecialIcon.bus, s.busesOnSundayTimes, s.busesOnSundayTimesSub(s.dayRange(left.first, left.last))),
  ];
}

/// The most rows the card has.
const specialCardRows = 3;

/// The rows of the card: the hand-written ones first, then what holds for every public holiday, then [nearby], an
/// event near home.
List<SpecialLine> specialCardLines(S s, SpecialCard c, {(PublicEvent, double)? nearby}) => [
      for (final d in c.extras)
        for (final e in d.events)
          e.note.isNotEmpty && e.note.length <= specialNameMax
              ? _line(SpecialIcon.event, e.note, e.name)
              : _event(s, e),
    ].take(1).followedBy([
      if ([for (final d in c.extras) ...d.roads].firstOrNull case final r?) _road(s, r),
      if (_later(s, c.extras) case final l?) l,
      ..._holiday(s, c),
      if (nearby case (final e, final metres)?)
        _line(SpecialIcon.event, e.name, [if (e.place.isNotEmpty) e.place, s.metres(metres)].join(' · ')),
    ]).take(specialCardRows).toList();

/// Something in the sheet that the word "Closures" fits.
bool specialHasClosures(SpecialCard c) => c.extras.any((d) => d.roads.isNotEmpty || d.rides.isNotEmpty || !d.buses.none);

/// The sheet's sections: a heading and its rows.
List<(String, List<SpecialLine>)> specialSheet(S s, SpecialCard c) {
  final x = c.extras;
  final all = [
    (
      s.whatsOn,
      [for (final d in x) for (final e in d.events) _event(s, e, date: s.dayRange(d.day, d.until))],
    ),
    (s.roadsClosed(null, null), [for (final d in x) for (final r in d.roads) _road(s, r)]),
    (s.stationsHead, [for (final d in x) for (final r in d.stations) _line(SpecialIcon.train, r.name, r.note)]),
    (
      s.lastRidesHead,
      [
        for (final d in x)
          for (final r in d.rides) _line(SpecialIcon.train, r.name, '', r.lines),
        if (x.any((d) => !d.buses.none))
          _line(SpecialIcon.bus, s.ridesLater(trains: false, sure: x.any((d) => d.buses.certain)), s.notAllBuses),
      ],
    ),
    (
      s.holidayPill,
      [
        ..._holiday(s, c),
        if (c.holidays.isNotEmpty) _line(SpecialIcon.train, s.trainsOwnTimes, s.trainsOwnTimesSub),
      ],
    ),
  ];
  return [for (final (h, rows) in all) if (rows.isNotEmpty) (h, rows)];
}

/// The day whose public events the card and the sheet name: the first holiday still to come, or today.
DateTime? specialEventsDay(SpecialCard c) => c.holidays.isEmpty
    ? null
    : (c.today.isBefore(c.holidays.first.date) ? dateOnly(c.holidays.first.date) : c.today);

/// The oldest check of the card's entries, for "Checked on".
DateTime? specialChecked(SpecialCard c) =>
    c.extras.isEmpty ? null : c.extras.map((d) => d.checked).reduce((a, b) => a.isBefore(b) ? a : b);

/// The hidden cards to keep: the newest ones only.
List<String> withHiddenDay(List<String> hidden, String id) {
  final all = [...hidden.where((x) => x != id), id];
  return all.length > 10 ? all.sublist(all.length - 10) : all;
}
