/// LTA's train and bus notices: the free text that comes with the train alerts ("0710hrs: NSL - Additional
/// travelling time of 15 minutes ...", "Bus services 170 and 170X have been diverted ..."). Pure functions, no
/// Flutter, no I/O. A message whose line or service cannot be told is not shown: better silent than wrong.
library;

import 'data.dart';

/// One message of the train alerts, or one line's part of it ([serviceMessages]).
class ServiceMessage {
  const ServiceMessage(this.text, this.at, {this.of = 0});
  final String text;

  /// Which of LTA's messages it is from.
  final int of;

  /// When LTA posted it; null when it did not say.
  final DateTime? at;
}

/// A line that runs slower than usual while LTA still calls its service normal.
class MrtDelay {
  const MrtDelay({required this.line, required this.text, this.at});
  final String line;
  final String text;
  final DateTime? at;
}

/// A bus diversion: the services, and the stops they skip as far as the message lists them.
class BusNotice {
  const BusNotice({required this.services, required this.text, this.at, this.skipped = const {}, this.allListed = false});

  /// Upper case, so "10e" and "10E" are the same bus.
  final Set<String> services;
  final String text;
  final DateTime? at;
  final Set<String> skipped;

  /// The message lists every stop skipped, so a stop that is not in [skipped] is served.
  final bool allListed;
}

/// The code the app uses for a line. The train alerts call the LRTs of Sengkang and Punggol STL and PTL,
/// the crowd levels SLRT and PLRT; the two short extensions belong to their line.
String lineFromLta(String code) => switch (code.trim().toUpperCase()) {
      'STL' || 'SKLRT' || 'SLRT' => 'SLRT',
      'PTL' || 'PGLRT' || 'PLRT' => 'PLRT',
      'BPLRT' || 'BPL' => 'BPL',
      'CGL' => 'EWL',
      'CEL' => 'CCL',
      final other => other,
    };

const _lineNames = <String, String>{
  r'north[- ]south line': 'NSL',
  r'east[- ]west line': 'EWL',
  r'north[- ]east line': 'NEL',
  r'circle line': 'CCL',
  r'downtown line': 'DTL',
  r'thomson[- ]east coast line': 'TEL',
  r'bukit panjang lrt': 'BPL',
  r'sengkang lrt': 'SLRT',
  r'punggol lrt': 'PLRT',
  r'sengkang[- ]punggol lrt': 'SLRT PLRT',
};

final _code = RegExp(r'\b(NSL|EWL|NEL|CCL|DTL|TEL|BPLRT|BPL|SKLRT|SLRT|STL|PGLRT|PLRT|PTL|CGL|CEL)\b');
final _stamp = RegExp(r'^\s*(?:\d{1,2}/\d{1,2}/\d{4}\s+)?(?:\d{1,2}:\d{2}|\d{3,4}\s?hrs)\s*[-–—:]?\s*', caseSensitive: false);
final _headEnd = RegExp(r'\s[-–—]\s|:\s|\]\s?');

/// The message without the time LTA puts in front of it.
String withoutStamp(String text) => text.replaceFirst(_stamp, '').trim();

/// The lines a message is about, from its head ("NSL - ...", "[EWL]: ...") or a line named in full near the
/// start, and the message without that head.
({Set<String> lines, String body}) messageLines(String text) {
  final plain = withoutStamp(text);
  final end = _headEnd.firstMatch(plain);
  if (end != null && end.start <= 40) {
    final head = {for (final m in _code.allMatches(plain.substring(0, end.end))) lineFromLta(m[1]!)};
    if (head.isNotEmpty) return (lines: head, body: plain.substring(end.end).replaceFirst(RegExp(r'^[\s:\-–—]+'), ''));
  }
  final start = plain.length > 80 ? plain.substring(0, 80) : plain;
  return (
    lines: {
      for (final m in _code.allMatches(start)) lineFromLta(m[1]!),
      for (final e in _lineNames.entries)
        if (RegExp(e.key, caseSensitive: false).hasMatch(start)) ...e.value.split(' '),
    },
    body: plain,
  );
}

/// Service is back: ends an earlier message about the same line or bus. "Will be resumed at 5 pm" does not, nor
/// does "resumes" next to a delay or a stretch still without trains.
bool isResumed(String text) {
  final t = text.toLowerCase();
  if (RegExp(r'\b(?:will|expected|until|till|once|when|before)\b[^.]{0,60}\b(?:resume|normal|restored)').hasMatch(t)) return false;
  if (RegExp(r'\bresumes\b').hasMatch(t)) {
    return !_isDelay(text) && !RegExp(r'\bno (?:train )?service\b|\bresumes (?:progressively|gradually|partially)').hasMatch(t);
  }
  return RegExp(r'\bresumed\b|\brestored\b|back to normal|running normally|\bnormal (?:train |bus )?service').hasMatch(t);
}

bool _isDelay(String text) =>
    RegExp(r'\bdelay|(?:additional|extra|longer|more)\s+(?:train\s+)?(?:travel|waiting)|slower|(?:travel|waiting)\w* time',
            caseSensitive: false)
        .hasMatch(text);

bool isBusNotice(String text) =>
    RegExp(r'\bdivert|\bdiversion|\bskip|\bply along|\bdetour', caseSensitive: false).hasMatch(text) &&
    _services(text).isNotEmpty;

/// Where another line's part starts inside a message: "... station. 1811hrs: NSL - No train service ...".
final _partStart = RegExp('\\s(?=(?:\\d{1,2}:\\d{2}|\\d{3,4}\\s?hrs)\\s*[-–—:]\\s*\\[?${_code.pattern})');

/// The messages in a train alerts answer, oldest first (those without a time keep their place at the front).
/// One message can be about several lines, each with a time and a head of its own: every part is one entry.
List<ServiceMessage> serviceMessages(Map<String, dynamic>? apiBody) {
  final data = apiBody?['data'];
  final value = data is Map ? data['value'] : null;
  final raw = value is Map ? value['Message'] : null;
  if (raw is! List) return const [];
  final out = [
    for (final (i, m) in raw.indexed)
      if (m is Map)
        for (final (k, part) in '${m['Content'] ?? ''}'.replaceAll(RegExp(r'\s+'), ' ').trim().split(_partStart).indexed)
          if (part.trim().isNotEmpty)
            (i * 100 + k, ServiceMessage(part.trim(), DateTime.tryParse('${m['CreatedDate'] ?? ''}'), of: i)),
  ];
  // Kept in LTA's order where the times are the same: List.sort is not stable.
  out.sort((a, b) {
    final (x, y) = (a.$2.at, b.$2.at);
    final c = x == null ? (y == null ? 0 : -1) : (y == null ? 1 : x.compareTo(y));
    return c != 0 ? c : a.$1.compareTo(b.$1);
  });
  return [for (final (_, m) in out) m];
}

/// Lines LTA lists without a stretch: their trains run again and only the free buses or the shuttle go on.
Set<String> linesWithoutStretch(Map<String, dynamic>? apiBody) {
  final data = apiBody?['data'];
  final value = data is Map ? data['value'] : null;
  final raw = value is Map ? value['AffectedSegments'] : null;
  if (raw is! List) return const {};
  final all = <String>{}, down = <String>{};
  for (final m in raw.whereType<Map<dynamic, dynamic>>()) {
    ('${m['Stations'] ?? ''}'.trim().isEmpty ? all : down).add(lineFromLta('${m['Line']}'));
  }
  return all.difference(down);
}

/// The newest word on each line is that its trains run again.
Set<String> resumedLines(Map<String, dynamic>? apiBody) {
  final out = <String>{};
  for (final m in serviceMessages(apiBody)) {
    if (isBusNotice(m.text)) continue;
    final (:lines, :body) = messageLines(m.text);
    isResumed(body) ? out.addAll(lines) : out.removeAll(lines);
  }
  return out;
}

/// The lines the newest message calls down, each with its own part of the text; empty when it names no line.
Map<String, String> linesInLastMessage(List<ServiceMessage> messages) {
  final out = <String, String>{};
  for (final m in messages) {
    if (m.of != messages.last.of) continue;
    final (:lines, :body) = messageLines(m.text);
    for (final l in lines) {
      isResumed(body) ? out.remove(l) : out[l] = body;
    }
  }
  return out;
}

/// The day of service [t] belongs to: trains after midnight still run for the day before.
DateTime _serviceDay(DateTime t) {
  final d = t.subtract(const Duration(hours: 4));
  return DateTime(d.year, d.month, d.day);
}

/// Lines with a delay now, by line: the newest message about each, posted this service day and not followed by
/// "service has resumed".
Map<String, MrtDelay> mrtDelays(Map<String, dynamic>? apiBody, DateTime now) {
  final out = <String, MrtDelay>{};
  for (final m in serviceMessages(apiBody)) {
    final at = m.at;
    if (at == null || _serviceDay(at) != _serviceDay(now) || isBusNotice(m.text)) continue;
    final (:lines, :body) = messageLines(m.text);
    for (final line in lines) {
      if (isResumed(body)) {
        out.remove(line);
      } else if (_isDelay(body)) {
        out[line] = MrtDelay(line: line, text: body, at: at);
      }
    }
  }
  linesWithoutStretch(apiBody).forEach(out.remove);
  return out;
}

/// The service numbers after "bus service(s)": "170 and 170X", "10, 14 & 16".
Set<String> _services(String text) {
  final out = <String>{};
  final start = RegExp(r'\b(?:bus(?:es)? services?|buses|bus|services?)\s+(?:nos?\.?\s*)?(?=(?:NR)?\d)', caseSensitive: false);
  final next = RegExp(r'\s*(?:,\s*and\b|,|&|/|\band\b)?\s*((?:NR)?\d{1,3}[A-Za-z]?)\b(?!\s*(?:bus stops?|stops?|min))', caseSensitive: false);
  for (final m in start.allMatches(text)) {
    var at = m.end;
    for (var n = next.matchAsPrefix(text, at); n != null; n = next.matchAsPrefix(text, at)) {
      out.add(n[1]!.toUpperCase());
      at = n.end;
    }
  }
  return out;
}

/// The bus diversions in force. The newest message about a service counts; "resumed" ends it.
List<BusNotice> busNotices(Map<String, dynamic>? apiBody) {
  final byService = <String, BusNotice>{};
  for (final m in serviceMessages(apiBody)) {
    final services = _services(m.text);
    if (services.isEmpty) continue;
    if (isResumed(m.text)) {
      services.forEach(byService.remove);
      continue;
    }
    if (!isBusNotice(m.text)) continue;
    // Only the sentence that says "skip": another one may name a stop to board at instead.
    final skipped = <String>{};
    int? count;
    for (final part in m.text.split(RegExp(r'(?<=[.;!])\s+'))) {
      if (!RegExp(r'\bskip', caseSensitive: false).hasMatch(part)) continue;
      skipped.addAll([for (final c in RegExp(r'\b\d{5}\b').allMatches(part)) c[0]!]);
      count ??= int.tryParse(RegExp(r'\b(\d{1,2}) (?:bus )?stops?\b', caseSensitive: false).firstMatch(part)?[1] ?? '');
    }
    final notice = BusNotice(
      services: services,
      text: withoutStamp(m.text),
      at: m.at,
      skipped: skipped,
      allListed: skipped.isNotEmpty && (count == null || count == skipped.length),
    );
    for (final x in services) {
      byService[x] = notice;
    }
  }
  return byService.values.toSet().toList();
}

/// What a diversion means for a rider at a stop.
enum BusNoticeEffect { skipsBoard, skipsAlight, otherStops, unknown }

/// The notices about [services] (as the app writes them) for a rider who boards at [board] and may get off at
/// [alight] (by service), each with those of [services] it is about.
List<({BusNotice notice, List<String> services, BusNoticeEffect effect})> busNoticesFor(
  List<BusNotice> notices,
  Iterable<String> services, {
  required String board,
  Map<String, String> alight = const {},
}) =>
    [
      for (final n in notices)
        if ([for (final x in services) if (n.services.contains(x.toUpperCase())) x] case final mine when mine.isNotEmpty)
          (
            notice: n,
            services: mine,
            effect: n.skipped.contains(board)
                ? BusNoticeEffect.skipsBoard
                : mine.any((x) => n.skipped.contains(alight[x]))
                    ? BusNoticeEffect.skipsAlight
                    : n.allListed
                        ? BusNoticeEffect.otherStops
                        : BusNoticeEffect.unknown,
          ),
    ];

/// Where a disruption is, on one line and in one direction: station codes as LTA lists them.
class MrtSegment {
  const MrtSegment({this.direction = '', this.stations = const [], this.freeBus = const [], this.freeBusEverywhere = false, this.shuttle = const [], this.shuttleAreas = const []});
  final String direction;
  final List<String> stations;
  final List<String> freeBus;

  /// "Free bus service island wide".
  final bool freeBusEverywhere;
  final List<String> shuttle;

  /// [shuttle] by area, when the shuttle runs in more than one.
  final List<List<String>> shuttleAreas;

  factory MrtSegment.fromLta(Map<dynamic, dynamic> m) {
    // "EW21|CC22,EW23;NS9": "|" joins the codes of one station, "," and ";" part stations and areas.
    List<String> codes(Object? v) => [
          for (final x in '${v ?? ''}'.split(RegExp(r'[,;]')))
            if (RegExp(r'^[A-Z]{2,3}\d*[A-Z]?$').firstMatch(x.split('|').first.trim()) case final c?) c[0]!,
        ];
    final areas = [
      for (final a in '${m['FreeMRTShuttle'] ?? ''}'.split(';'))
        if (codes(a) case final c when c.isNotEmpty) c,
    ];
    final bus = '${m['FreePublicBus'] ?? ''}';
    return MrtSegment(
      direction: '${m['Direction'] ?? ''}'.trim(),
      stations: codes(m['Stations']),
      freeBus: codes(bus),
      freeBusEverywhere: bus.toLowerCase().contains('island'),
      shuttle: codes(m['FreeMRTShuttle']),
      shuttleAreas: areas.length > 1 && areas.every((a) => a.length > 1) ? areas : const [],
    );
  }
}

/// Station names by code, for the notices.
Map<String, String> stationNames(Iterable<MrtStation> stations) => {
      for (final st in stations)
        for (final c in st.codes) c: st.name,
    };

/// Whether [codes] are neighbours on the line, in order, so "first to last" says it all. Numbers without a
/// station in [known] (NE2) may be missing.
bool isRun(List<String> codes, {Set<String> known = const {}}) {
  if (codes.length < 3) return false;
  final at = [for (final c in codes) RegExp(r'^([A-Z]+)(\d+)$').firstMatch(c)];
  if (at.any((m) => m == null || m[1] != at.first![1])) return false;
  final n = [for (final m in at) int.parse(m![2]!)];
  final up = n[1] > n[0];
  for (var i = 1; i < n.length; i++) {
    if (n[i] == n[i - 1] || (n[i] > n[i - 1]) != up) return false;
    final (low, high) = up ? (n[i - 1], n[i]) : (n[i], n[i - 1]);
    for (var x = low + 1; x < high; x++) {
      if (known.isEmpty || known.contains('${at.first![1]}$x')) return false;
    }
  }
  return true;
}
