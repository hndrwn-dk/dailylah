/// Plain data types. No Flutter imports so they are usable in background isolates.
library;

/// `other` is a custom favourite place with its own name (Favorites.extraPlaces).
enum PlaceKind { home, work, school, other }

extension PlaceKindLabel on PlaceKind {
  /// Indonesian label, kept for older call sites. Prefer S.placeLabel(kind.name).
  String get label => switch (this) {
        PlaceKind.home => 'Rumah',
        PlaceKind.work => 'Kantor',
        PlaceKind.school => 'Sekolah',
        PlaceKind.other => 'Tempat',
      };
}

class BusStop {
  const BusStop({
    required this.code,
    required this.name,
    required this.road,
    required this.lat,
    required this.lng,
  });

  final String code;
  final String name;
  final String road;
  final double lat;
  final double lng;

  /// Compact bundle format from web/data/bus_stops.json: {c, n, r, la, lo}.
  factory BusStop.fromBundle(Map<String, dynamic> j) => BusStop(
        code: j['c'] as String,
        name: j['n'] as String,
        road: (j['r'] ?? '') as String,
        lat: (j['la'] as num).toDouble(),
        lng: (j['lo'] as num).toDouble(),
      );

  Map<String, dynamic> toJson() => {'c': code, 'n': name, 'r': road, 'la': lat, 'lo': lng};
}

/// How someone usually travels to a place.
/// [walk] is offered on a trip (first chip, picked by itself for a short one, `walkIsDefault`); a
/// place's saved modes ([Place.modes], Setup) are the other five ([savedTravelModes]).
enum TravelMode { transit, car, motorcycle, bicycle, taxi, walk }

/// The modes a place can be saved with in Setup: every one but [TravelMode.walk].
const savedTravelModes = [
  TravelMode.transit,
  TravelMode.car,
  TravelMode.motorcycle,
  TravelMode.bicycle,
  TravelMode.taxi,
];

TravelMode travelModeFrom(String v) =>
    TravelMode.values.firstWhere((m) => m.name == v, orElse: () => TravelMode.transit);

/// When a custom place is usually visited.
enum PlaceWhen { anytime, weekdays, weekends }

/// One address search result (OneMap) or place search result (Geoapify, with [name]).
class AddressHit {
  const AddressHit({
    required this.label,
    required this.block,
    required this.road,
    required this.building,
    required this.postal,
    required this.lat,
    required this.lng,
    this.name,
    this.here = false,
  });

  /// The phone's own position ("Use my current location"), not a searched address. A trip end
  /// made from it is "Here": it is never sent to the server.
  final bool here;

  final String label;
  final String block;
  final String road;
  final String building;
  final String postal;
  final double lat;
  final double lng;

  /// The place's own name ("Putra Minang") for place search hits; null for OneMap addresses.
  final String? name;
}

/// Results of the Plan a trip search; [geoapify] when they came from place search, which
/// asks for an attribution line (Geoapify, OpenStreetMap).
class PlaceHits {
  const PlaceHits(this.hits, {this.geoapify = false});
  final List<AddressHit> hits;
  final bool geoapify;
}

/// A saved place: an address (from OneMap or the phone's location) and/or up to two
/// bus stops. Its location is the address when set, otherwise the first stop, so users
/// can set Work without being at the office. Stored only on the device.
class Place {
  const Place({
    required this.kind,
    this.stops = const [],
    this.address,
    this.postal,
    this.addrLat,
    this.addrLng,
    this.name,
    this.modes = const [TravelMode.transit],
    this.when = PlaceWhen.anytime,
    this.days = const {1, 2, 3, 4, 5},
    this.go,
    this.back,
    this.visitAt,
  });

  /// Only on a place of a day plan ([DayPlan.place], [DayPlan.stops]): when the rider has to be there.
  final TimeOfDayHM? visitAt;

  /// Work/school days for this place (1 = Monday … 7 = Sunday).
  final Set<int> days;

  /// Usual time to leave home for this place, and to leave it again.
  final TimeOfDayHM? go;
  final TimeOfDayHM? back;

  final PlaceKind kind;

  /// How the user usually gets here; the first one is the default for the trip card.
  final List<TravelMode> modes;
  TravelMode get mode => modes.isEmpty ? TravelMode.transit : modes.first;

  /// For custom places: when it is usually visited.
  final PlaceWhen when;

  /// User's own name for a custom place, e.g. "Mum's house".
  final String? name;
  final List<BusStop> stops;

  /// Short address label, e.g. "66 Marine Drive".
  final String? address;
  final String? postal;
  final double? addrLat;
  final double? addrLng;

  bool get hasAddress => addrLat != null && addrLng != null;

  /// Whether the place has a point: its address, or else its first bus stop. [lat] and [lng]
  /// throw without one, so a place read from outside (a share code, storage) is checked first.
  bool get hasPosition => hasAddress || stops.isNotEmpty;
  double get lat => addrLat ?? stops.first.lat;
  double get lng => addrLng ?? stops.first.lng;

  /// What to show for this place: the address, else the first stop's name.
  String get label => address ?? (stops.isEmpty ? '' : stops.first.name);

  /// The same place at a new address; routines (modes, days, times) are kept.
  Place withAddress({
    required String address,
    String? postal,
    required double lat,
    required double lng,
    required List<BusStop> stops,
  }) =>
      Place(
        kind: kind,
        stops: stops,
        address: address,
        postal: postal,
        addrLat: lat,
        addrLng: lng,
        name: name,
        modes: modes,
        when: when,
        days: days,
        go: go,
        back: back,
      );

  Place copyWith({
    List<BusStop>? stops,
    String? name,
    List<TravelMode>? modes,
    PlaceWhen? when,
    Set<int>? days,
    TimeOfDayHM? go,
    TimeOfDayHM? back,
    bool clearGo = false,
  }) =>
      Place(
        kind: kind,
        days: days ?? this.days,
        go: clearGo ? null : (go ?? this.go),
        back: back ?? this.back,
        name: name ?? this.name,
        modes: modes ?? this.modes,
        when: when ?? this.when,
        stops: stops ?? this.stops,
        address: address,
        postal: postal,
        addrLat: addrLat,
        addrLng: addrLng,
        visitAt: visitAt,
      );

  /// The same stop, to be there at [t]; null: no time.
  Place withVisit(TimeOfDayHM? t) => Place(
        kind: kind,
        days: days,
        go: go,
        back: back,
        name: name,
        modes: modes,
        when: when,
        stops: stops,
        address: address,
        postal: postal,
        addrLat: addrLat,
        addrLng: addrLng,
        visitAt: t,
      );

  Map<String, dynamic> toJson() => {
        'kind': kind.name,
        'stops': [for (final s in stops) s.toJson()],
        if (address != null) 'addr': address,
        if (postal != null) 'postal': postal,
        if (addrLat != null) 'la': addrLat,
        if (addrLng != null) 'lo': addrLng,
        if (name != null) 'name': name,
        'modes': [for (final m in modes) m.name],
        if (when != PlaceWhen.anytime) 'when': when.name,
        'days': days.toList()..sort(),
        if (go != null) 'go': go.toString(),
        if (back != null) 'back': back.toString(),
        if (visitAt != null) 'at': visitAt.toString(),
      };

  factory Place.fromJson(Map<String, dynamic> j) => Place(
        kind: PlaceKind.values.byName(j['kind'] as String),
        stops: [
          for (final s in (j['stops'] as List? ?? const [])) BusStop.fromBundle(s as Map<String, dynamic>),
        ],
        address: j['addr'] as String?,
        postal: j['postal'] as String?,
        addrLat: (j['la'] as num?)?.toDouble(),
        addrLng: (j['lo'] as num?)?.toDouble(),
        name: j['name'] as String?,
        modes: j['modes'] is List && (j['modes'] as List).isNotEmpty
            ? [for (final m in j['modes'] as List) travelModeFrom('$m')]
            : const [TravelMode.transit],
        when: PlaceWhen.values.firstWhere((w) => w.name == j['when'], orElse: () => PlaceWhen.anytime),
        days: j['days'] is List ? {for (final d in j['days'] as List) (d as num).toInt()} : const {1, 2, 3, 4, 5},
        go: j['go'] == null ? null : TimeOfDayHM.parse('${j['go']}'),
        back: j['back'] == null ? null : TimeOfDayHM.parse('${j['back']}'),
        visitAt: j['at'] == null ? null : TimeOfDayHM.parse('${j['at']}'),
      );
}

/// One of the rider's shifts at work: its name and usual times, saved in Setup ([Favorites.shifts]).
/// A plan names it by [id] ([DayPlan.shift]), so a change of times also holds for days already planned.
class Shift {
  const Shift({required this.id, required this.name, required this.go, required this.back});
  final int id;
  final String name;

  /// The time to leave home, and the time to leave work (earlier than [go]: the next day).
  final TimeOfDayHM go, back;

  static const maxNameLength = 20;

  Map<String, dynamic> toJson() => {'i': id, 'n': name, 'g': go.toString(), 'b': back.toString()};

  /// Null for anything that is not a whole shift.
  static Shift? fromJson(Object? j) {
    if (j case {'i': final int id, 'n': final String name, 'g': final String go, 'b': final String back} when id > 0) {
      try {
        return Shift(id: id, name: name, go: TimeOfDayHM.parse(go), back: TimeOfDayHM.parse(back));
      } on Object {
        return null;
      }
    }
    return null;
  }
}

/// A roster that repeats: the shifts of one round, a day each, saved in Setup ([Favorites.pattern]).
/// It plans every day the rider did not pick something for (`planOn`). No [days]: no pattern.
class ShiftPattern {
  const ShiftPattern({this.start = 0, this.days = const []});

  /// The [numberOf] a date the round starts on: its `days.first`.
  final int start;

  /// A [Shift.id] for each day of the round, [off], or [usual].
  final List<int> days;

  /// A day off, and a day at the usual times (its shift was removed).
  static const off = 0, usual = -1;
  static const maxDays = 28;

  /// The date of [t] as a whole number, one more each day.
  static int numberOf(DateTime t) => DateTime.utc(t.year, t.month, t.day).millisecondsSinceEpoch ~/ 86400000;

  /// Where [day] is in the round, from 0. Only with [days].
  int indexOn(DateTime day) => (numberOf(day) - start) % days.length;

  /// The round without the shift [id]: its days are [usual] ones.
  ShiftPattern without(int id) => ShiftPattern(start: start, days: [for (final d in days) d == id ? usual : d]);

  Map<String, dynamic> toJson() => {'d': start, 's': days};

  /// No pattern for anything that is not a whole one. A day that names no shift of [shifts] is a [usual] one.
  static ShiftPattern fromJson(Object? j, List<Shift> shifts) {
    if (j case {'d': final int start, 's': final List<Object?> days}
        when shifts.isNotEmpty && days.length <= maxDays && days.every((d) => d is int)) {
      final known = {off, for (final x in shifts) x.id};
      return ShiftPattern(start: start, days: [for (final d in days.cast<int>()) known.contains(d) ? d : usual]);
    }
    return const ShiftPattern();
  }
}

/// Where a day is spent, picked on Today: the office, home (working from home), another place,
/// several stops one after the other, or nowhere (a day off).
enum DayPlanKind { office, home, place, stops, off }

/// The plan for one day ([day], a date), up to [daysAhead] days ahead. Kept on the phone until that
/// day is over; only the one of the day that counts is used (`todayPlan`). [place] is the plan's own copy of the place for [DayPlanKind.place].
class DayPlan {
  const DayPlan({required this.day, required this.kind, this.place, this.stops = const [], this.done = 0, this.shift});
  final DateTime day;
  final DayPlanKind kind;
  final Place? place;

  /// The stops of [DayPlanKind.stops], in the order they are visited (the plan's own copies).
  final List<Place> stops;

  /// How many of [stops] are finished: the next one is `stops[done]`, and home once all are.
  final int done;

  /// The [Shift.id] worked that day ([DayPlanKind.office] only); null: the usual times.
  final int? shift;

  static const maxStops = 8;
  static const daysAhead = 6;

  DayPlan withDone(int n) => DayPlan(day: day, kind: kind, place: place, stops: stops, done: n.clamp(0, stops.length));

  static String _d(DateTime t) =>
      '${t.year.toString().padLeft(4, '0')}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';

  Map<String, dynamic> toJson() => {
        'd': _d(day),
        'k': kind.name,
        if (place != null) 'p': place!.toJson(),
        if (stops.isNotEmpty) 's': [for (final p in stops) p.toJson()],
        if (done > 0) 'n': done,
        if (shift != null) 'w': shift,
      };

  static Place? _place(Object? j) {
    if (j is! Map) return null;
    try {
      final p = Place.fromJson(j.cast<String, dynamic>());
      return p.hasPosition ? p : null;
    } on Object {
      return null;
    }
  }

  /// The saved plans, by day and one for each. [j] is a list, or the single plan of versions before
  /// 2.31.0; what cannot be read is left out.
  static List<DayPlan> listFromJson(Object? j) {
    final byDay = <DateTime, DayPlan>{
      for (final e in j is List ? j : [j])
        if (fromJson(e) case final p?) p.day: p,
    };
    return byDay.values.toList()..sort((a, b) => a.day.compareTo(b.day));
  }

  /// Null for anything that is not a whole plan (an unknown kind, no date, a place plan without one,
  /// stops that are missing or cannot be read).
  static DayPlan? fromJson(Object? j) {
    if (j is! Map) return null;
    final day = DateTime.tryParse('${j['d']}');
    final kind = DayPlanKind.values.asNameMap()['${j['k']}'];
    if (day == null || kind == null) return null;
    final date = DateTime(day.year, day.month, day.day);
    if (kind == DayPlanKind.stops) {
      final stops = [for (final p in j['s'] is List ? j['s'] as List : const <Object?>[]) _place(p)];
      if (stops.isEmpty || stops.contains(null)) return null;
      final done = j['n'];
      return DayPlan(day: date, kind: kind, stops: stops.nonNulls.toList()).withDone(done is num ? done.toInt() : 0);
    }
    final place = _place(j['p']);
    if (kind == DayPlanKind.place && place == null) return null;
    final shift = j['w'];
    return DayPlan(
      day: date,
      kind: kind,
      place: kind == DayPlanKind.place ? place : null,
      shift: kind == DayPlanKind.office && shift is int ? shift : null,
    );
  }
}

/// Simple HH:MM time of day.
class TimeOfDayHM {
  const TimeOfDayHM(this.hour, this.minute);
  final int hour;
  final int minute;

  int get minutes => hour * 60 + minute;

  String format() => '${hour.toString().padLeft(2, '0')}.${minute.toString().padLeft(2, '0')}';

  @override
  String toString() => '$hour:$minute';

  /// Always a time of the day: a number outside the clock becomes the nearest one on it. It does not
  /// throw, because an unreadable time would drop everything saved with it.
  static TimeOfDayHM parse(String s) {
    final p = s.split(':');
    return TimeOfDayHM(int.parse(p[0]).clamp(0, 23), int.parse(p[1]).clamp(0, 59));
  }
}

/// The card fares are estimated for: an adult card, a student's, or a senior citizen's (persons
/// with disabilities pay the same). Kept on the phone, never in the share code.
enum FareCard { adult, student, senior }

class Favorites {
  const Favorites({
    this.places = const {},
    this.lines = const {},
    this.leaveHome = const TimeOfDayHM(7, 30),
    this.leaveWork = const TimeOfDayHM(18, 0),
    this.mrtAlerts = true,
    this.rainAlerts = true,
    this.hawkerAlerts = true,
    this.dengueAlerts = true,
    this.heatAlerts = true,
    this.alertLimit = 3,
    this.homesAlerts = true,
    this.lunchAlerts = false,
    this.busAlerts = true,
    this.lunchAt = const TimeOfDayHM(12, 0),
    this.learnHabits = true,
    this.digestAlerts = true,
    this.leaveAlerts = true,
    this.onboarded = false,
    this.showPrayer = false,
    this.showHalal = false,
    this.evPlug = '',
    this.fareCard = FareCard.adult,
    this.theme = '',
    this.seenVersion = '',
    this.hiddenDays = const [],
    this.hawkers = const {},
    this.halalPlaces = const {},
    this.carparks = const {},
    this.watchedBlocks = const {},
    this.compareBlocks = const [],
    this.recentBlocks = const [],
    this.extraPlaces = const [],
    this.workDays = const {1, 2, 3, 4, 5},
    this.mrtLines = const {},
    this.dayPlans = const [],
    this.shifts = const [],
    this.pattern = const ShiftPattern(),
    this.restQuiet = true,
    this.needsLifts = false,
    this.wtlArea = '',
    this.wtlMode = '',
    this.wtlFlat = '',
  });

  final Map<PlaceKind, Place> places;
  final Set<String> lines;
  final TimeOfDayHM leaveHome;
  final TimeOfDayHM leaveWork;
  final bool mrtAlerts;
  final bool rainAlerts;
  final bool hawkerAlerts;
  final bool dengueAlerts;
  final bool heatAlerts;

  /// Most alerts a day of the kinds that count ([NoteKind.counted]); 0 for no limit.
  final int alertLimit;
  final bool homesAlerts;

  /// Lunch suggestion on work and school days (off until switched on), at [lunchAt].
  final bool lunchAlerts;

  /// Bus arriving: after I'm leaving, watch the trip's bus and alert when it is near.
  final bool busAlerts;
  final TimeOfDayHM lunchAt;

  /// Keep trip times and meals the user logs (on this phone only) for insights.
  final bool learnHabits;

  /// Weekly "This week around you" notification on Sunday evening.
  final bool digestAlerts;

  /// Leave-by reminder before the usual departure.
  final bool leaveAlerts;

  /// True after the user finished the first-run setup.
  final bool onboarded;

  /// Show MUIS prayer times in Nearby (opt-in, off by default).
  final bool showPrayer;

  /// Show halal places (Muslim.sg listings) in Nearby and Home (opt-in).
  final bool showHalal;

  /// Electric car plug for EV chargers ('' = no electric car, 'any', 'Type 2', 'CCS2', 'CHAdeMO').
  final String evPlug;
  bool get drivesEv => evPlug.isNotEmpty;

  /// The card bus and MRT fares in History are estimated for.
  final FareCard fareCard;

  /// Appearance: '' follows the phone, 'light' or 'dark' (see [appearanceChoices]).
  final String theme;

  /// App version whose "What's new" card the user has seen or closed ('' = never).
  final String seenVersion;

  /// Special day cards closed with the X (`SpecialCard.id`), newest last.
  final List<String> hiddenDays;

  /// Favourite hawker centre ids (hawkers.json "id").
  final Set<String> hawkers;

  /// Favourite halal places (`halalPlaceId`: position plus name; the halal bundle has no
  /// ids). Older position-only entries are ignored and cleared on the next toggle there.
  final Set<String> halalPlaces;

  /// Saved HDB car park numbers (carparks.json "id").
  final Set<String> carparks;

  /// Watched HDB blocks: "BLOCK|STREET" -> resale transactions seen so far.
  final Map<String, int> watchedBlocks;

  /// Blocks picked for side-by-side comparison (max 3).
  final List<String> compareBlocks;

  /// Blocks whose page was opened lately, newest first (max [maxRecentBlocks]), offered when
  /// adding a block to compare. On the phone only, never in the share code.
  final List<String> recentBlocks;
  static const maxRecentBlocks = 6;

  /// Custom favourite places (kind `other`), max [maxExtraPlaces].
  final List<Place> extraPlaces;
  static const maxExtraPlaces = 5;

  /// Weekdays (1 = Monday … 7 = Sunday) the user goes to work or school.
  final Set<int> workDays;

  /// Line picked for a trip's MRT part ([tripRouteKey] -> 'EWL'...); absent = the usual route.
  final Map<String, String> mrtLines;

  /// The plans picked on Today, one a day, by day ([DayPlan]); not in the family share code.
  final List<DayPlan> dayPlans;

  /// The shifts to pick from for a day at work ([Shift]); not in the family share code.
  final List<Shift> shifts;

  /// The [shifts] in a round that repeats; not in the family share code.
  final ShiftPattern pattern;

  /// No alerts while the rider sleeps after a shift over midnight (`restsAfterShift`).
  final bool restQuiet;

  /// The rider needs lifts: told before a trip when one is out on its MRT way, and shown the ways
  /// around it first (`liftTrip`). On the phone only; not in the family share code.
  final bool needsLifts;
  static const maxShifts = 6;
  static const maxMrtLines = 20;

  /// Commute and all-in cost on "Prices, rent and commute": office area picked by hand ('' = the one
  /// nearest work or school), mode ('' = rent, 'buy') and flat type ('' = 4-room). Checked against
  /// the where-to-live bundle when read (wtlChoiceFor); phone only, never in the share code.
  final String wtlArea;
  final String wtlMode;
  final String wtlFlat;

  bool get isSetUp => places.containsKey(PlaceKind.home);

  Favorites copyWith({
    Map<PlaceKind, Place>? places,
    Set<String>? lines,
    TimeOfDayHM? leaveHome,
    TimeOfDayHM? leaveWork,
    bool? mrtAlerts,
    bool? rainAlerts,
    bool? hawkerAlerts,
    bool? dengueAlerts,
    bool? heatAlerts,
    int? alertLimit,
    bool? homesAlerts,
    bool? lunchAlerts,
    bool? busAlerts,
    TimeOfDayHM? lunchAt,
    bool? learnHabits,
    bool? digestAlerts,
    bool? leaveAlerts,
    bool? onboarded,
    bool? showPrayer,
    bool? showHalal,
    String? evPlug,
    FareCard? fareCard,
    String? theme,
    String? seenVersion,
    List<String>? hiddenDays,
    Set<String>? hawkers,
    Set<String>? halalPlaces,
    Set<String>? carparks,
    Map<String, int>? watchedBlocks,
    List<String>? compareBlocks,
    List<String>? recentBlocks,
    List<Place>? extraPlaces,
    Set<int>? workDays,
    Map<String, String>? mrtLines,
    List<DayPlan>? dayPlans,
    List<Shift>? shifts,
    ShiftPattern? pattern,
    bool? restQuiet,
    bool? needsLifts,

    /// Takes the place of the plan of its own day; the other days keep theirs.
    DayPlan? dayPlan,
    String? wtlArea,
    String? wtlMode,
    String? wtlFlat,
  }) =>
      Favorites(
        places: places ?? this.places,
        lines: lines ?? this.lines,
        leaveHome: leaveHome ?? this.leaveHome,
        leaveWork: leaveWork ?? this.leaveWork,
        mrtAlerts: mrtAlerts ?? this.mrtAlerts,
        rainAlerts: rainAlerts ?? this.rainAlerts,
        hawkerAlerts: hawkerAlerts ?? this.hawkerAlerts,
        dengueAlerts: dengueAlerts ?? this.dengueAlerts,
        heatAlerts: heatAlerts ?? this.heatAlerts,
        alertLimit: alertLimit ?? this.alertLimit,
        homesAlerts: homesAlerts ?? this.homesAlerts,
        lunchAlerts: lunchAlerts ?? this.lunchAlerts,
        busAlerts: busAlerts ?? this.busAlerts,
        lunchAt: lunchAt ?? this.lunchAt,
        learnHabits: learnHabits ?? this.learnHabits,
        digestAlerts: digestAlerts ?? this.digestAlerts,
        leaveAlerts: leaveAlerts ?? this.leaveAlerts,
        onboarded: onboarded ?? this.onboarded,
        showPrayer: showPrayer ?? this.showPrayer,
        showHalal: showHalal ?? this.showHalal,
        evPlug: evPlug ?? this.evPlug,
        fareCard: fareCard ?? this.fareCard,
        theme: theme ?? this.theme,
        seenVersion: seenVersion ?? this.seenVersion,
        hiddenDays: hiddenDays ?? this.hiddenDays,
        hawkers: hawkers ?? this.hawkers,
        halalPlaces: halalPlaces ?? this.halalPlaces,
        carparks: carparks ?? this.carparks,
        watchedBlocks: watchedBlocks ?? this.watchedBlocks,
        compareBlocks: compareBlocks ?? this.compareBlocks,
        recentBlocks: recentBlocks ?? this.recentBlocks,
        extraPlaces: extraPlaces ?? this.extraPlaces,
        workDays: workDays ?? this.workDays,
        mrtLines: mrtLines ?? this.mrtLines,
        dayPlans: dayPlan == null
            ? dayPlans ?? this.dayPlans
            : ([...(dayPlans ?? this.dayPlans).where((p) => p.day != dayPlan.day), dayPlan]
              ..sort((a, b) => a.day.compareTo(b.day))),
        shifts: shifts ?? this.shifts,
        pattern: pattern ?? this.pattern,
        restQuiet: restQuiet ?? this.restQuiet,
        needsLifts: needsLifts ?? this.needsLifts,
        wtlArea: wtlArea ?? this.wtlArea,
        wtlMode: wtlMode ?? this.wtlMode,
        wtlFlat: wtlFlat ?? this.wtlFlat,
      );

  Map<String, dynamic> toJson() => {
        'places': [for (final p in places.values) p.toJson()],
        'lines': lines.toList()..sort(),
        'leaveHome': leaveHome.toString(),
        'leaveWork': leaveWork.toString(),
        'mrtAlerts': mrtAlerts,
        'rainAlerts': rainAlerts,
        'hawkerAlerts': hawkerAlerts,
        'dengueAlerts': dengueAlerts,
        'heatAlerts': heatAlerts,
        'alertLimit': alertLimit,
        'homesAlerts': homesAlerts,
        'lunchAlerts': lunchAlerts,
        'busAlerts': busAlerts,
        'lunchAt': lunchAt.toString(),
        'learnHabits': learnHabits,
        'digestAlerts': digestAlerts,
        'leaveAlerts': leaveAlerts,
        'onboarded': onboarded,
        'showPrayer': showPrayer,
        'showHalal': showHalal,
        if (evPlug.isNotEmpty) 'evPlug': evPlug,
        if (fareCard != FareCard.adult) 'fareCard': fareCard.name,
        if (theme.isNotEmpty) 'theme': theme,
        if (seenVersion.isNotEmpty) 'seenVersion': seenVersion,
        if (hiddenDays.isNotEmpty) 'hiddenDays': hiddenDays,
        'hawkers': hawkers.toList()..sort(),
        if (halalPlaces.isNotEmpty) 'halalPlaces': halalPlaces.toList()..sort(),
        'carparks': carparks.toList()..sort(),
        'watchedBlocks': watchedBlocks,
        'compareBlocks': compareBlocks,
        'recentBlocks': recentBlocks,
        if (extraPlaces.isNotEmpty) 'extra': [for (final p in extraPlaces) p.toJson()],
        'workDays': workDays.toList()..sort(),
        if (mrtLines.isNotEmpty) 'mrtLines': mrtLines,
        if (shifts.isNotEmpty) 'sh': [for (final x in shifts) x.toJson()],
        if (pattern.days.isNotEmpty) 'pt': pattern.toJson(),
        'restQuiet': restQuiet,
        if (needsLifts) 'lift': true,
        if (dayPlans.isNotEmpty) 'dp': [for (final p in dayPlans) p.toJson()],
        if (wtlArea.isNotEmpty) 'wtlArea': wtlArea,
        if (wtlMode.isNotEmpty) 'wtlMode': wtlMode,
        if (wtlFlat.isNotEmpty) 'wtlFlat': wtlFlat,
      };

  factory Favorites.fromJson(Map<String, dynamic> j) {
    final places = <PlaceKind, Place>{};
    for (final p in (j['places'] as List? ?? const [])) {
      final place = Place.fromJson(p as Map<String, dynamic>);
      // A place without a position (imported from a family code by 2.11.1 or older) is dropped.
      if (place.hasPosition) places[place.kind] = place;
    }
    final shifts = [
      if (j['sh'] case final List<Object?> all)
        for (final e in all.take(maxShifts))
          if (Shift.fromJson(e) case final x?) x,
    ];
    Set<String> strings(String k) => {for (final v in (j[k] as List? ?? const [])) '$v'};
    return Favorites(
      places: places,
      lines: strings('lines'),
      leaveHome: TimeOfDayHM.parse((j['leaveHome'] ?? '7:30') as String),
      leaveWork: TimeOfDayHM.parse((j['leaveWork'] ?? '18:0') as String),
      mrtAlerts: (j['mrtAlerts'] ?? true) as bool,
      rainAlerts: (j['rainAlerts'] ?? true) as bool,
      hawkerAlerts: (j['hawkerAlerts'] ?? true) as bool,
      dengueAlerts: (j['dengueAlerts'] ?? true) as bool,
      heatAlerts: (j['heatAlerts'] ?? true) as bool,
      alertLimit: j['alertLimit'] is int ? j['alertLimit'] as int : 3,
      homesAlerts: (j['homesAlerts'] ?? true) as bool,
      lunchAlerts: (j['lunchAlerts'] ?? false) as bool,
      busAlerts: (j['busAlerts'] ?? true) as bool,
      lunchAt: TimeOfDayHM.parse((j['lunchAt'] ?? '12:0') as String),
      learnHabits: (j['learnHabits'] ?? true) as bool,
      digestAlerts: (j['digestAlerts'] ?? true) as bool,
      leaveAlerts: (j['leaveAlerts'] ?? true) as bool,
      onboarded: (j['onboarded'] ?? false) as bool,
      showPrayer: (j['showPrayer'] ?? false) as bool,
      showHalal: (j['showHalal'] ?? false) as bool,
      evPlug: '${j['evPlug'] ?? ''}',
      fareCard: FareCard.values.asNameMap()['${j['fareCard']}'] ?? FareCard.adult,
      theme: '${j['theme'] ?? ''}',
      seenVersion: '${j['seenVersion'] ?? ''}',
      hiddenDays: [if (j['hiddenDays'] case final List<dynamic> l) ...l.whereType<String>()],
      hawkers: strings('hawkers'),
      halalPlaces: strings('halalPlaces'),
      carparks: strings('carparks'),
      watchedBlocks: {
        for (final e in ((j['watchedBlocks'] as Map?) ?? const {}).entries) '${e.key}': (e.value as num).toInt(),
      },
      compareBlocks: [for (final v in (j['compareBlocks'] as List? ?? const [])) '$v'],
      recentBlocks: [for (final v in (j['recentBlocks'] as List? ?? const [])) '$v'],
      extraPlaces: [
        for (final p in (j['extra'] as List? ?? const [])) Place.fromJson(p as Map<String, dynamic>),
      ],
      workDays: j['workDays'] is List
          ? {for (final d in j['workDays'] as List) (d as num).toInt()}
          : const {1, 2, 3, 4, 5},
      mrtLines: {
        for (final e in ((j['mrtLines'] as Map?) ?? const {}).entries) '${e.key}': '${e.value}',
      },
      dayPlans: DayPlan.listFromJson(j['dp']),
      shifts: shifts,
      pattern: ShiftPattern.fromJson(j['pt'], shifts),
      restQuiet: j['restQuiet'] != false,
      needsLifts: j['lift'] == true,
      wtlArea: '${j['wtlArea'] ?? ''}',
      wtlMode: '${j['wtlMode'] ?? ''}',
      wtlFlat: '${j['wtlFlat'] ?? ''}',
    );
  }
}

/// One upcoming bus for a service at a stop.
class BusEta {
  const BusEta({
    required this.service,
    required this.minutes,
    required this.load,
    this.wheelchair = false,
    this.deck = '',
    this.lat,
    this.lng,
    this.monitored = true,
  });
  final String service;
  final int minutes;

  /// Where the bus is now (LTA GPS), null when LTA has no position for it.
  final double? lat;
  final double? lng;

  /// LTA "Monitored": true when the time comes from the bus's GPS, false when it is only
  /// the timetable.
  final bool monitored;

  /// LTA "Feature": WAB = wheelchair-accessible bus.
  final bool wheelchair;

  /// LTA "Type": SD single deck, DD double deck, BD bendy.
  final String deck;

  /// LTA load code: SEA (seats), SDA (standing), LSD (limited standing).
  final String load;
}

/// Where a coming bus is: the stop on its route it is nearest to, and how many stops
/// before the rider's stop that is. [stopsAway] is null when no route stop is near the bus
/// (route data missing, or a position off the route); [metres] is then the straight line.
class BusWhere {
  const BusWhere({this.near, this.stopsAway, required this.metres});
  final BusStop? near;
  final int? stopsAway;
  final double metres;
}

/// MRT/LRT lines. Codes match LTA DataMall TrainLine / AffectedSegments.Line.
const trainLines = <String, String>{
  'NSL': 'North-South',
  'EWL': 'East-West',
  'CCL': 'Circle',
  'DTL': 'Downtown',
  'NEL': 'North East',
  'TEL': 'Thomson-East Coast',
  'BPL': 'Bukit Panjang LRT',
  'SLRT': 'Sengkang LRT',
  'PLRT': 'Punggol LRT',
};

// ---------------------------------------------------------------- habits (on this phone only)

/// Where the user left the car or motorbike. Saved only on the phone.
class ParkedCar {
  const ParkedCar({
    required this.name,
    required this.lat,
    required this.lng,
    required this.at,
    this.level = '',
    this.lot = '',
    this.remindMinutes,
    this.hdb = false,
    this.central = false,
  });
  final String name;
  final double lat;
  final double lng;

  /// An HDB car park (known rates), and one in the Central Area. For cost estimates.
  final bool hdb;
  final bool central;
  final DateTime at;
  final String level;
  final String lot;

  /// Reminder after this many minutes (e.g. coupon or session time), or null.
  final int? remindMinutes;

  Map<String, dynamic> toJson() => {
        'n': name,
        'la': lat,
        'lo': lng,
        'at': at.toIso8601String(),
        if (level.isNotEmpty) 'lv': level,
        if (lot.isNotEmpty) 'lt': lot,
        if (remindMinutes != null) 'r': remindMinutes,
        if (hdb) 'hdb': true,
        if (central) 'cen': true,
      };

  factory ParkedCar.fromJson(Map<String, dynamic> j) => ParkedCar(
        name: '${j['n'] ?? ''}',
        lat: (j['la'] as num).toDouble(),
        lng: (j['lo'] as num).toDouble(),
        at: DateTime.parse('${j['at']}'),
        level: '${j['lv'] ?? ''}',
        lot: '${j['lt'] ?? ''}',
        remindMinutes: (j['r'] as num?)?.toInt(),
        hdb: j['hdb'] == true,
        central: j['cen'] == true,
      );
}

/// What an early start saved on the first train of a trip (Public Transport Council): up to 50 cents
/// [discount]ed before 7.45 am, or a [free] ride from the north-east. Worked out when the trip starts.
enum EarlyFare { discount, free }

/// One logged trip ("I'm leaving" to "Arrived"), e.g. route "home>work".
class TripLog {
  const TripLog({
    required this.route,
    required this.start,
    required this.minutes,
    this.rainy = false,
    this.mode,
    this.km,
    this.costCents,
    this.timed = true,
    this.early,
  });
  final String route;
  final DateTime start;

  /// Door to door; 0 when the trip was not [timed].
  final int minutes;
  final bool rainy;

  /// False when Arrived was not tapped in time and the trip ended long after it was over (the
  /// app found the phone at its destination later, or Arrived came hours late): it happened, so
  /// History keeps it, but how long it took is not known and it does not count for the usual time.
  final bool timed;

  /// How the trip was made ([TravelMode] name), and the straight-line distance in km.
  /// Kept for cost estimates; null on trips logged before these were recorded.
  final String? mode;
  final double? km;

  /// Cost the user entered or accepted, in cents. Null until there is one.
  final int? costCents;

  /// The early fare the first train of this trip got, for the estimate; null: none, or not known.
  final EarlyFare? early;

  Map<String, dynamic> toJson() => {
        'r': route,
        's': start.toIso8601String(),
        'm': minutes,
        if (rainy) 'w': true,
        if (mode != null) 'md': mode,
        if (km != null) 'km': km,
        if (costCents != null) 'c': costCents,
        if (!timed) 'nt': true,
        if (early != null) 'ea': early!.name,
      };

  factory TripLog.fromJson(Map<String, dynamic> j) => TripLog(
        route: '${j['r']}',
        start: DateTime.parse('${j['s']}'),
        minutes: (j['m'] as num).toInt(),
        rainy: j['w'] == true,
        mode: j['md'] as String?,
        km: (j['km'] as num?)?.toDouble(),
        costCents: (j['c'] as num?)?.toInt(),
        timed: j['nt'] != true,
        early: EarlyFare.values.asNameMap()['${j['ea']}'],
      );

  /// Same trip with the cost the user set (null clears it, back to the estimate).
  TripLog withCost(int? cents) => TripLog(
      route: route, start: start, minutes: minutes, rainy: rainy, mode: mode, km: km, costCents: cents, timed: timed, early: early);
}

/// One finished parking: from "I parked here" to "Picked up".
class ParkLog {
  const ParkLog({
    required this.name,
    required this.start,
    required this.minutes,
    this.costCents,
    this.hdb = false,
    this.central = false,
  });
  final String name;
  final DateTime start;
  final int minutes;

  /// HDB car park (rate known) and in the Central Area.
  final bool hdb;
  final bool central;

  /// Cost the user entered or accepted, in cents.
  final int? costCents;

  Map<String, dynamic> toJson() => {
        'n': name,
        's': start.toIso8601String(),
        'm': minutes,
        if (costCents != null) 'c': costCents,
        if (hdb) 'hdb': true,
        if (central) 'cen': true,
      };

  factory ParkLog.fromJson(Map<String, dynamic> j) => ParkLog(
        name: '${j['n'] ?? ''}',
        start: DateTime.parse('${j['s']}'),
        minutes: (j['m'] as num).toInt(),
        costCents: (j['c'] as num?)?.toInt(),
        hdb: j['hdb'] == true,
        central: j['cen'] == true,
      );

  /// Same parking with the cost the user set (null clears it, back to the estimate).
  ParkLog withCost(int? cents) =>
      ParkLog(name: name, start: start, minutes: minutes, costCents: cents, hdb: hdb, central: central);
}

/// One "Ate here" tap at a hawker centre.
class MealLog {
  const MealLog({required this.hawkerId, required this.at, this.name, this.priceCents});

  /// A hawker centre id, or `mealPlaceId` for other food places (e.g. halal restaurants).
  final String hawkerId;
  final DateTime at;

  /// The place's name for places that are not hawker centres, so History can show it
  /// without the bundle.
  final String? name;

  /// What the meal cost in cents (SGD), when the user entered it. Optional: null for meals
  /// logged without a price and for every meal saved before 2.3.0.
  final int? priceCents;

  /// The same meal at another time (set from History when it was logged late).
  MealLog withTime(DateTime t) => MealLog(hawkerId: hawkerId, at: t, name: name, priceCents: priceCents);

  /// The same meal with another price (null clears it).
  MealLog withPrice(int? cents) => MealLog(hawkerId: hawkerId, at: at, name: name, priceCents: cents);

  Map<String, dynamic> toJson() => {
        'h': hawkerId,
        'at': at.toIso8601String(),
        if (name != null) 'n': name,
        if (priceCents case final c?) 'c': c,
      };

  factory MealLog.fromJson(Map<String, dynamic> j) => MealLog(
        hawkerId: '${j['h']}',
        at: DateTime.parse('${j['at']}'),
        name: j['n'] as String?,
        priceCents: switch (j['c']) { final num c when c >= 0 => c.round(), _ => null },
      );
}

enum StepKind { walk, bus, mrt }

/// One step of a trip with changes (a walk, a bus or an MRT ride), kept with the running trip so
/// the app can walk the rider through it. On the phone only.
class TripStep {
  const TripStep({
    required this.kind,
    required this.from,
    required this.to,
    required this.fromName,
    required this.toName,
    this.service,
    this.stops = 0,
    this.minutes = 0,
    this.metres = 0,
    this.routeKey = '',
  });
  final StepKind kind;

  /// A bus stop code, `mrt:<station name>`, or '' for the trip's own start or end.
  final String from;
  final String to;
  final String fromName;
  final String toName;

  /// Bus number or MRT line ("TEL"); null for a walk.
  final String? service;
  final int stops;

  /// Estimated minutes, the wait before a ride included.
  final int minutes;

  /// Walking distance (walk steps only).
  final double metres;
  final String routeKey;

  bool get isRide => kind != StepKind.walk;

  /// A change between two buses at the same stop: a walk step of no distance there, so the bus
  /// after it is waited for (Bus arriving) before it is ridden (Wake me).
  bool get isChange => kind == StepKind.walk && from.isNotEmpty && from == to;

  Map<String, dynamic> toJson() => {
        'k': kind.name,
        'f': from,
        't': to,
        'fn': fromName,
        'tn': toName,
        if (service != null) 's': service,
        if (stops != 0) 'n': stops,
        'm': minutes,
        if (metres != 0) 'd': metres,
        if (routeKey.isNotEmpty) 'r': routeKey,
      };

  /// Null for an entry this version cannot read (an unknown kind).
  static TripStep? fromJson(Map<String, dynamic> j) {
    final kind = StepKind.values.asNameMap()['${j['k']}'];
    if (kind == null) return null;
    return TripStep(
      kind: kind,
      from: '${j['f'] ?? ''}',
      to: '${j['t'] ?? ''}',
      fromName: '${j['fn'] ?? ''}',
      toName: '${j['tn'] ?? ''}',
      service: j['s'] as String?,
      stops: (j['n'] as num?)?.toInt() ?? 0,
      minutes: (j['m'] as num?)?.toInt() ?? 0,
      metres: (j['d'] as num?)?.toDouble() ?? 0,
      routeKey: '${j['r'] ?? ''}',
    );
  }
}

/// What the user chose to log, kept on the phone for "know me" insights.
/// Never shared (not part of the family share code) and never sent to the server.
class Habits {
  const Habits({
    this.parked,
    this.trips = const [],
    this.meals = const [],
    this.tripRoute,
    this.tripStart,
    this.tripRainy = false,
    this.tripMode,
    this.tripKm,
    this.tripTo,
    this.tripStop,
    this.tripBus,
    this.tripTrain = false,
    this.tripEarly,
    this.tripSteps = const [],
    this.tripStepIndex = 0,
    this.tripStepAt,
    this.parkings = const [],
  });
  final ParkedCar? parked;
  final List<TripLog> trips;
  final List<MealLog> meals;

  /// Finished parkings, oldest first.
  final List<ParkLog> parkings;

  /// Mode and distance of the trip in progress.
  final String? tripMode;
  final double? tripKm;

  /// A trip in progress ("I'm leaving" tapped, "Arrived" not yet).
  final String? tripRoute;
  final DateTime? tripStart;
  final bool tripRainy;

  /// Where the trip in progress goes, so its bus board can be shown again after the app was
  /// closed. A saved or searched place, never the phone's own position; gone when the trip ends.
  final Place? tripTo;

  /// The bus stop the trip in progress starts at (its code), and the bus watched there
  /// ("Bus arriving"), null when none is.
  final String? tripStop;
  final String? tripBus;

  /// The trip in progress was started with "I'm on the train": no bus is watched for it, also
  /// after the ride itself has stopped or the app was reopened.
  final bool tripTrain;

  /// The early fare the first train of the trip in progress gets ([TripLog.early]).
  final EarlyFare? tripEarly;

  /// The steps of the trip in progress when it goes with changes, and the one the rider is on;
  /// empty for a trip with a direct bus or none.
  final List<TripStep> tripSteps;
  final int tripStepIndex;

  /// When the active step began (for the step's estimates).
  final DateTime? tripStepAt;

  static const empty = Habits();
  /// Enough for a month of several trips a day, so a claim for last month is whole.
  static const maxTrips = 400;
  static const maxMeals = 200;
  static const maxParkings = 400;

  Habits copyWith({
    ParkedCar? parked,
    bool clearParked = false,
    List<TripLog>? trips,
    List<MealLog>? meals,
    String? tripRoute,
    DateTime? tripStart,
    bool? tripRainy,
    String? tripMode,
    double? tripKm,
    Place? tripTo,
    String? tripStop,
    String? tripBus,
    bool clearTripBus = false,
    bool? tripTrain,
    EarlyFare? tripEarly,
    bool clearTripEarly = false,
    List<TripStep>? tripSteps,
    int? tripStepIndex,
    DateTime? tripStepAt,
    bool clearTrip = false,
    List<ParkLog>? parkings,
  }) =>
      Habits(
        parked: clearParked ? null : (parked ?? this.parked),
        trips: trips ?? this.trips,
        meals: meals ?? this.meals,
        tripRoute: clearTrip ? null : (tripRoute ?? this.tripRoute),
        tripStart: clearTrip ? null : (tripStart ?? this.tripStart),
        tripRainy: clearTrip ? false : (tripRainy ?? this.tripRainy),
        tripMode: clearTrip ? null : (tripMode ?? this.tripMode),
        tripKm: clearTrip ? null : (tripKm ?? this.tripKm),
        tripTo: clearTrip ? null : (tripTo ?? this.tripTo),
        tripStop: clearTrip ? null : (tripStop ?? this.tripStop),
        tripBus: clearTrip || clearTripBus ? null : (tripBus ?? this.tripBus),
        tripTrain: clearTrip ? false : (tripTrain ?? this.tripTrain),
        tripEarly: clearTrip || clearTripEarly ? null : (tripEarly ?? this.tripEarly),
        tripSteps: clearTrip ? const [] : (tripSteps ?? this.tripSteps),
        tripStepIndex: clearTrip ? 0 : (tripStepIndex ?? this.tripStepIndex),
        tripStepAt: clearTrip ? null : (tripStepAt ?? this.tripStepAt),
        parkings: parkings ?? this.parkings,
      );

  Map<String, dynamic> toJson() => {
        if (parked != null) 'parked': parked!.toJson(),
        'trips': [for (final t in trips) t.toJson()],
        'meals': [for (final m in meals) m.toJson()],
        if (tripRoute != null) 'tr': tripRoute,
        if (tripStart != null) 'ts': tripStart!.toIso8601String(),
        if (tripRainy) 'tw': true,
        if (tripMode != null) 'tm': tripMode,
        if (tripKm != null) 'tk': tripKm,
        if (tripTo != null) 'tt': tripTo!.toJson(),
        if (tripStop != null) 'tp': tripStop,
        if (tripBus != null) 'tb': tripBus,
        if (tripTrain) 'tn': true,
        if (tripEarly != null) 'te': tripEarly!.name,
        if (tripSteps.isNotEmpty) 'st': [for (final st in tripSteps) st.toJson()],
        if (tripStepIndex != 0) 'si': tripStepIndex,
        if (tripStepAt != null) 'sa': tripStepAt!.toIso8601String(),
        if (parkings.isNotEmpty) 'parks': [for (final p in parkings) p.toJson()],
      };

  factory Habits.fromJson(Map<String, dynamic> j) => Habits(
        parked: j['parked'] is Map ? ParkedCar.fromJson((j['parked'] as Map).cast<String, dynamic>()) : null,
        trips: [for (final t in (j['trips'] as List? ?? const [])) TripLog.fromJson((t as Map).cast<String, dynamic>())],
        meals: [for (final m in (j['meals'] as List? ?? const [])) MealLog.fromJson((m as Map).cast<String, dynamic>())],
        tripRoute: j['tr'] as String?,
        tripStart: j['ts'] == null ? null : DateTime.parse('${j['ts']}'),
        tripRainy: j['tw'] == true,
        tripMode: j['tm'] as String?,
        tripKm: (j['tk'] as num?)?.toDouble(),
        tripTo: j['tt'] is Map ? Place.fromJson((j['tt'] as Map).cast<String, dynamic>()) : null,
        tripStop: j['tp'] as String?,
        tripBus: j['tb'] as String?,
        tripTrain: j['tn'] == true,
        tripEarly: EarlyFare.values.asNameMap()['${j['te']}'],
        tripSteps: [
          for (final st in (j['st'] as List? ?? const []))
            if (st is Map)
              if (TripStep.fromJson(st.cast<String, dynamic>()) case final step?) step,
        ],
        tripStepIndex: (j['si'] as num?)?.toInt() ?? 0,
        tripStepAt: DateTime.tryParse('${j['sa'] ?? ''}'),
        parkings: [
          for (final p in (j['parks'] as List? ?? const [])) ParkLog.fromJson((p as Map).cast<String, dynamic>()),
        ],
      );
}

// ---------------------------------------------------------------- alert notifications

/// Sticker colour of a pill in an alert notification. `line` is an MRT line's own colour.
enum PillTone { amber, red, teal, mint, sky, board, line }

/// The small picture beside the pills.
enum NoteArt { none, rain, psi, heat, week, phone, lunch }

class NotePill {
  const NotePill(this.text, this.tone, {this.lineColor});
  final String text;
  final PillTone tone;

  /// 0xRRGGBB of the MRT line, for [PillTone.line] only.
  final int? lineColor;

  Map<String, Object?> toMap() => {'text': text, 'tone': tone.name, 'lineColor': lineColor};
}

/// The kinds of alert More > Alerts can switch. [counted]: held back once the day's limit
/// ([Favorites.alertLimit]) is reached; MRT disruptions and the alerts a trip depends on never are.
enum NoteKind {
  mrt(counted: false),
  rain,
  leave(counted: false),
  heat,
  dengue,
  homes,
  hawker,
  digest,
  lunch,
  bus(counted: false);

  const NoteKind({this.counted = true});
  final bool counted;
}

/// One alert as the notification shows it: plain title and body, plus pills and a picture
/// for the custom layout (the dailylah_notify plugin). Built by the `...Note` functions in
/// logic.dart.
class RichNote {
  const RichNote({
    required this.id,
    required this.title,
    required this.body,
    this.kind,
    this.pills = const [],
    this.art = NoteArt.none,
    this.artValue,
    this.bars = const [],
    this.link,
  });

  /// The Android notification id (one per kind of alert, as before the custom layout).
  final int id;
  final String title;
  final String body;

  /// The switch in More > Alerts that stops it, for "Don't show this again"; null for what the rider
  /// started (a ride, parking) or that has no switch there.
  final NoteKind? kind;

  /// At most three, in the order shown.
  final List<NotePill> pills;
  final NoteArt art;

  /// psi: where the marker sits on the bar; heat: how full the thermometer is. 0 to 1.
  final double? artValue;

  /// week: seven bar heights, 0 to 1.
  final List<double> bars;

  /// What a tap opens (`dailylah://today`, `nearby`, `home`); null opens the app as it is.
  final String? link;

  /// The same note as a sample: [title] instead of its own, under its own id (this one + 100).
  RichNote asSample(String title) => RichNote(
      id: id + 100, title: title, body: body, kind: kind, pills: pills, art: art, artValue: artValue, bars: bars, link: link);

  /// Plain data for the method channel.
  Map<String, Object?> toMap() => {
        'id': id,
        'title': title,
        'body': body,
        'pills': [for (final p in pills) p.toMap()],
        'art': art.name,
        'artValue': artValue,
        'bars': bars,
        'link': link,
      };
}
