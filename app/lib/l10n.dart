/// User-facing strings (English). Pure Dart (no Flutter) so the background isolate
/// can word notifications too. Keep all copy here rather than in widgets.
library;

import 'data.dart';
import 'logic.dart';
import 'models.dart';
import 'walk.dart';

/// NEA health advisory bands for haze (24-hour PSI and 1-hour PM2.5).
enum AirLevel { good, moderate, unhealthy, veryUnhealthy, hazardous }

/// Why Nearby suggests ordering food in, most pressing first.
enum OrderInReason { rain, haze, hawkerClosed }

/// Whether now is a good time for a park (see parkTime in logic.dart).
enum ParkTime { lightning, rain, haze, heat, uv, showers, good, goodNight }

/// Weather tips for the chosen way of travelling (see tripAdvice in logic.dart).
enum TripAdvice { lightningRide, lightningWalk, lightningOnFoot, rainRide, rainWalk, rainDrive, rainTaxi, heat, haze }

class S {
  const S();

  // ---------------------------------------------------------------- general
  String get appName => 'DailyLah';
  String get retry => 'Try again';
  String get loading => 'Loading…';
  /// "8:30 PM"; without the half of the day "8:30".
  String clock12(DateTime t, {bool half = true}) =>
      '${(t.hour + 11) % 12 + 1}:${t.minute.toString().padLeft(2, '0')}${half ? (t.hour < 12 ? ' AM' : ' PM') : ''}';

  String liveAge(LiveAge age) {
    final time = clock12(age.at);
    return switch (age.why) {
      LiveGap.waiting => 'Updated $time · refreshing',
      LiveGap.noConnection => 'No connection · updated $time',
      LiveGap.noAnswer => 'Cannot refresh now · updated $time',
    };
  }

  String get lotsUnavailable => 'Free lots cannot be loaded right now.';
  String get noTaxiCount => 'No taxi count right now';
  String get noTaxiCountHint => 'Taxi stands and booking still work.';
  String get noTaxiCountStand => 'The stand below still works.';
  String get retryShort => 'Retry';
  String quieterFrom(String time) => 'Quieter from $time';
  String busierFrom(String time) => 'Busier from $time';
  String crowdForecastAt(String station) => '$station · forecast';
  String get crowdNowSlot => 'Now';
  String crowdLevelWord(String level) => switch (level) { 'h' => crowdHigh, 'm' => crowdMid, _ => crowdLow };
  String get notAvailable => 'Not available yet';
  String get serverWaking =>
      'The server may be waking up. Trying again shortly.';
  String get save => 'Save';
  String get done => 'Done';
  String get cancel => 'Cancel';
  String get remove => 'Remove';
  String get add => 'Add';
  String get search => 'Search';
  String get seeAll => 'See all';
  String minutesAway(int m) => m == 0 ? 'Arr' : '$m';
  String get min => 'min';
  String metres(double m) => m < 1000 ? '${m.round()} m' : '${(m / 1000).toStringAsFixed(1)} km';
  String walkMinutes(double m) => '${(m / 80).ceil()} min walk';

  /// [metres] in two parts, for a large figure over its unit: ('986', 'm'), ('1.2', 'km').
  (String, String) metresParts(double m) => m < 1000 ? ('${m.round()}', 'm') : ((m / 1000).toStringAsFixed(1), 'km');

  // ---------------------------------------------------------------- navigation
  String get tabToday => 'Today';
  String get tabNearby => 'Nearby';
  String get tabHomes => 'Home';
  String get tabMore => 'More';
  String get tabHistory => 'History';

  // ---------------------------------------------------------------- history
  String get historyTitle => 'History';
  String get historySubtitle => 'Your trips, parking and meals. On this phone only.';
  String historyPeriod(String p) => switch (p) {
        'week' => 'This week',
        'month' => 'This month',
        _ => 'All time',
      };
  String get historyOff => 'Turn on "Learn my habits" to keep a history of your trips, parking and meals. '
      'It stays on this phone and is never sent anywhere.';
  String get historyTurnOn => 'Turn on';
  String get historyEmpty => 'Nothing yet. Tap "I\'m leaving" on a trip, "I parked here" in Nearby, or "Ate here" at a hawker centre.';
  String get historyTrips => 'Trips';
  String get historyParking => 'Parking';
  String get historyMeals => 'Meals';
  String get historyCostNote => 'An estimate uses the fare for your card (More > Extras) or HDB parking rates. Meals count only when they have a price. Tap a trip or parking to enter what you paid, or a meal to set its price, date or time.';
  String get historyEstimate => 'estimate';
  String get historyAddPrice => 'Add price';
  String get historyAddCost => 'Add cost';
  String historyEntriesCount(int n) => n == 1 ? '1 entry' : '$n entries';
  // Export
  String get exportTitle => 'Export costs';
  String get exportSub => 'Makes a spreadsheet file (CSV). You choose who gets it; DailyLah sends nothing by itself.';
  String exportRange(String r) => switch (r) {
        'week' => 'This week',
        'month' => 'This month',
        'lastMonth' => 'Last month',
        _ => 'All time',
      };
  String get exportEstimates => 'Amounts marked "estimate" are worked out by DailyLah. For a claim, check them and enter what you paid.';
  String get exportNothing => 'Nothing logged in this time.';
  String exportShare(int n) => n == 1 ? 'Share 1 entry' : 'Share $n entries';
  String get exportFailed => 'The file could not be made. Try again.';
  List<String> get exportHeader => const ['Date', 'Time', 'Type', 'From', 'To', 'Minutes', 'Amount (SGD)', 'Amount is'];
  String get exportEntered => 'entered';
  String get exportMeal => 'Meal';
  String exportTrip(String? mode) => switch (mode) {
        'car' => 'Trip by car',
        'motorcycle' => 'Trip by motorbike',
        'bicycle' => 'Trip by bicycle',
        'taxi' => 'Trip by taxi',
        'walk' => 'Trip on foot',
        _ => 'Trip by bus or MRT',
      };
  String get historySwipeHint => 'Swipe a row left to remove it.';
  String spentIn(String period) => switch (period) {
        'week' => 'spent this week',
        'month' => 'spent this month',
        _ => 'spent in the last 12 months',
      };
  String get historyAll => 'All';
  String historyRemoveShown(int n) => n == 1 ? 'Remove this entry' : 'Remove these $n entries';
  String historyRemoveAsk(int n) => n == 1 ? 'Remove this entry from History?' : 'Remove these $n entries from History?';
  String costEstimate(String amount) => 'Estimate: $amount';
  /// By MRT: what an early start still saves today.
  String earlyTip({required bool free, required String leaveBy, String? from, required String before}) {
    final saves = free ? 'this train ride is free' : '50¢ off the train';
    return from == null
        ? 'Leave by $leaveBy and tap in before $before: $saves.'
        : 'Leave by $leaveBy and tap in between $from and $before: $saves.';
  }

  String costEarlyNote(bool free) =>
      free ? 'You left early enough for the free train ride.' : 'You left early: 50¢ off for tapping in before 07.45.';
  String costFareNote(FareCard card) => switch (card) {
        FareCard.adult => 'Adult card fare for about this distance by bus or MRT. '
            'Student or senior? Set your card in More > Extras.',
        FareCard.student => 'Student card fare for about this distance by bus or MRT.',
        FareCard.senior => 'Senior card fare for about this distance by bus or MRT.',
      };
  String get fareCardTitle => 'My fare card';
  String get fareCardAsk => 'Which card do you pay bus and MRT fares with?';
  /// For the line of Extras on More, where the senior card's full name is too long.
  String fareCardShort(FareCard c) => c == FareCard.senior ? 'Concession card' : '${fareCardName(c)} card';
  String fareCardName(FareCard card) => switch (card) {
        FareCard.adult => 'Adult',
        FareCard.student => 'Student',
        FareCard.senior => 'Senior or persons with disabilities',
      };
  String fareCardHint(FareCard card) => switch (card) {
        FareCard.adult => 'Also university students without a monthly pass',
        FareCard.student => 'Primary, secondary, JC, ITE and polytechnic concession cards',
        FareCard.senior => 'Senior Citizen or Persons with Disabilities concession card',
      };
  String get costNoFareEstimate => 'No estimate for this trip. Enter what you paid, e.g. taxi or petrol.';
  String get costParkingNote => 'HDB car park rates for this time and length of stay.';
  String get costNoParkingEstimate => 'Rates for this car park are not known. Enter what you paid.';
  String get costLabel => 'What it cost';
  String get costInvalid => 'Enter an amount, e.g. 2.19';
  String get costUseEstimate => 'Use the estimate';
  String get costClear => 'Clear';
  String routeLabel(String from, String to) => '$from → $to';
  String get rainyTag => 'rainy';
  String get today => 'Today';
  String get yesterday => 'Yesterday';
  String get historyDeleted => 'Removed from History';
  String get mealTimeHelp => 'When did you eat?';
  String get mealPrice => 'Price (optional)';
  String get mealPriceOther => 'Other';
  String get mealPriceAsk => 'What did it cost?';
  String get mealPriceInvalid => 'Enter an amount from \$0.01 to \$200.00, e.g. 5.50';
  String get mealPriceClear => 'No price';
  String mealTimeAt(String time) => 'Eaten at $time';
  String get mealChangeTime => 'Change time';
  String get mealChangeDate => 'Change date';
  String get mealDateHelp => 'Which day did you eat?';
  String get mealWhenNow => 'Eaten now';
  String mealWhenOn(String day, String time) => 'Eaten $day, $time';
  String get mealAnotherDay => 'Another day';
  List<String> get monthShort =>
      const ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  String get spendTransport => 'Transport';
  String get spendTapHint => 'Tap a bar to see that day.';
  String get spendTapHintMonth => 'Tap a bar to see that month.';
  String spendBar(String when, String money) => '$when: $money';
  String spendAverageDay(String money) => 'About $money a day so far.';
  String spendAverageMonth(String money) => 'About $money a month.';
  String spendTop(String when, String money) => 'Most on $when: $money.';
  String spendTopMonth(String when, String money) => 'Most in $when: $money.';
  String spendVsLast(String money, {required bool more, required bool week}) =>
      '$money ${more ? 'more' : 'less'} than at this point last ${week ? 'week' : 'month'}.';
  String spendSameAsLast({required bool week}) => 'The same as at this point last ${week ? 'week' : 'month'}.';

  /// "$4" for whole dollars, else "$5.50" (the meal price chips).
  String moneyShort(int cents) => cents % 100 == 0 ? '\$${cents ~/ 100}' : money(cents);
  String get mealTimeFuture => 'That time has not come yet today.';
  String get undo => 'Undo';
  String money(int cents) => '\$${(cents / 100).toStringAsFixed(2)}';

  // ---------------------------------------------------------------- EV charging
  String get evChargers => 'EV chargers nearby';
  String evChargersNear(String place) => 'EV chargers near $place';
  String get evNone => 'No EV chargers for your plug within 2 km.';
  String get evNoData => 'The EV charger list is not downloaded yet.';
  String get evAsk => 'Electric car? Show EV chargers';
  String get evToggle => 'My car is electric';
  String get evToggleSub => 'EV chargers with live free spots';
  String get evPlugTitle => 'Charger plug';
  String get evPlugAsk => 'Which plug does your car use?';
  String evPlugHint(String plug) => switch (plug) {
        'any' => 'Show every charger',
        'Type 2' => 'AC charging, on most cars sold in Singapore',
        'CCS2' => 'DC fast charging, on most newer cars',
        'CHAdeMO' => 'DC fast charging, on older Nissan and Mitsubishi',
        _ => '',
      };
  String evPlugName(String plug) => plug == 'any' ? 'Any plug' : plug;
  String evKw(double kw) => '${kw == kw.roundToDouble() ? kw.toStringAsFixed(0) : kw.toStringAsFixed(1)} kW';
  String evPrice(double? price, String unit) =>
      price == null ? '' : '\$${price.toStringAsFixed(2)}${unit.isEmpty ? '' : '/$unit'}';
  String evPlugLine(EvPlug p) => [
        [p.type, p.current, evKw(p.kw)].where((x) => x.isNotEmpty).join(' '),
        evPrice(p.price, p.priceUnit),
      ].where((x) => x.isNotEmpty).join(' · ');
  String evOfFree(int total) => 'of $total free';
  String evPlugFree(EvPlug p) => p.free == null ? '${p.total} chargers' : '${p.free} of ${p.total} free';
  String get evLiveNote => 'Live counts. Not affiliated with the operators.';
  String evOperator(List<String> ops) => ops.isEmpty ? '' : 'Operator: ${ops.join(', ')}';

  // ---------------------------------------------------------------- places
  String placeLabel(String kind) => switch (kind) {
        'home' => 'Home',
        'work' => 'Work',
        'school' => 'School',
        _ => 'Place',
      };
  String busFrom(String place) => 'Buses from $place';

  // ---------------------------------------------------------------- today
  String greeting(int hour) {
    if (hour < 11) return 'Good morning';
    if (hour < 15) return 'Good afternoon';
    if (hour < 19) return 'Good evening';
    return 'Good night';
  }

  String get morningCard => 'Morning card';
  String get eveningCard => 'Evening card';
  String get weather2h => 'Next 2 hours';
  String get bringUmbrella => 'Bring an umbrella';
  String get noRain => 'No rain expected';
  String validUntil(String text) => 'Valid $text';
  String get mrtLinesAll => 'MRT & LRT';
  String get allLinesNormal => 'All lines running normally';
  String get trainsResting => 'Trains have stopped for the night. First trains from about 5:30 am.';
  String get mrtResting => 'Closed for the night';
  String get busesResting => 'Buses have stopped for the night. They start again from about 5:30 am.';
  String get starLine => 'Star this line';
  String get maxStarredLines => 'You can star up to 3 lines.';
  String get starHint => 'Tap a line to star it (up to 3) for alerts and crowd levels.';
  String mrtAllRunning(int n) => 'All $n running';
  String mrtLinesDown(int n) => n == 1 ? '1 line disrupted' : '$n lines disrupted';
  String get mrtNormalShort => 'Normal';
  String get unstarLine => 'Tap to unstar';
  String starredLineLabel(String line, String status) => status.isEmpty ? '$line, starred' : '$line, starred, $status';
  String get starHintNone => 'You get alerts for any line. Tap a line to star up to 3 and keep alerts to those.';
  String get days => 'Days';
  String get showHalal => 'Halal food nearby';
  String get showHalalSub => 'From Muslim.sg, in Nearby and Home. Not affiliated with MUIS.';
  /// Under the address on the sheet of a halal place: the disclaimer goes wherever halal places do.
  String halalSheetSubtitle(String address) => '$address\n$halalDisclaimer';
  String get halalTab => 'Halal';
  String get halalFood => 'Halal food';
  String get halalDisclaimer =>
      'Not affiliated with MUIS. Always verify halal status directly: look for the MUIS halal certificate at the premises.';
  String get halalSearchHint => 'Search, e.g. nasi padang, cafe, prata';
  String get halalNone => 'No halal places found here.';
  String get goAt => 'Leave home';
  String backAt(String placeKind) => placeKind == 'school' ? 'Leave school' : 'Leave work';
  String get mrtLines => 'Your MRT lines';
  String get mrtNormal => 'Running normally';
  String get mrtDisrupted => 'Disrupted';
  String get noBusesNow => 'No buses right now';
  String get busesUnavailable => 'Bus times not available';
  String get crowdLow => 'Quiet';
  String get crowdMid => 'Busy';
  String get crowdHigh => 'Packed';
  String loadLabel(String code) => switch (code) {
        'SEA' => 'Seats free',
        'SDA' => 'Standing',
        'LSD' => 'Packed',
        _ => '',
      };
  String get taxisNearby => 'Taxis nearby';
  String taxisWithin(int n) => '$n available within 500 m';
  String get parkingAt => 'Parking';
  String get freeLots => 'free';
  String lotsFree(int n) => '$n lots free';
  String get lotsFreeShort => 'lots free';
  String get pullToRefresh => 'Pull down to refresh.';

  // alerts strip
  String hawkerClosedToday(String name) => '$name is closed today';
  String hawkerClosedTomorrow(String name) => '$name is closed tomorrow';
  String dengueNear(String place, int n) => n == 1 ? '1 dengue cluster near $place' : '$n dengue clusters near $place';
  String heatAt(String place, String level) => 'Heat stress $level near $place';
  String get lightningNear => 'Lightning nearby. Stay indoors.';
  String mrtAlert(String lines) => 'Disruption on $lines';
  String rainAt(String place) => 'Rain expected near $place';
  String rainingNow(double mm) => 'Raining now · ${rainMm(mm)}';

  /// The rain tip for a trip's mode, as a line of the weather card (which already says to bring
  /// an umbrella). Null for advice that is not about rain.
  String? rainTip(TripAdvice a) => switch (a) {
        TripAdvice.rainRide => 'Riding: bring a rain jacket or wait it out.',
        TripAdvice.rainWalk => 'Walking: take the sheltered way.',
        TripAdvice.rainDrive => 'Driving: roads get slower, so allow extra time.',
        TripAdvice.rainTaxi => 'Taxi: they get scarce in the rain, so book early.',
        _ => null,
      };

  String tryInstead(String name, String dist) => 'Try $name ($dist)';
  String rainMm(double mm) => mm == 0 ? 'Dry' : '${mm.toStringAsFixed(1)} mm';
  String get uvLabel => 'UV';
  String uvLevel(int v) => v >= 11
      ? 'Extreme'
      : v >= 8
          ? 'Very high'
          : v >= 6
              ? 'High'
              : v >= 3
                  ? 'Moderate'
                  : 'Low';
  String get heatLabel => 'Heat stress';
  String heatLevel(String c) => switch (c.toLowerCase()) {
        'low' => 'Low',
        'moderate' => 'Moderate',
        'high' => 'High',
        _ => c,
      };
  String get weatherNow => 'Weather now';
  String nearestStation(String name) => 'Nearest station: $name';

  // air quality
  String get airLabel => 'Air (PSI)';
  String airLevel(AirLevel l) => switch (l) {
        AirLevel.good => 'Good',
        AirLevel.moderate => 'Moderate',
        AirLevel.unhealthy => 'Unhealthy',
        AirLevel.veryUnhealthy => 'Very unhealthy',
        AirLevel.hazardous => 'Hazardous',
      };
  String airAdviceShort(AirLevel level) => switch (level) {
        AirLevel.unhealthy => 'Haze: reduce strenuous outdoor activity. Elderly, children and people with heart or lung conditions should limit time outside.',
        AirLevel.veryUnhealthy => 'Haze very unhealthy: avoid strenuous outdoor activity. Wear an N95 mask if you must be outside for long.',
        AirLevel.hazardous => 'Haze hazardous: stay indoors where possible. Wear an N95 mask if you go out.',
        AirLevel.good || AirLevel.moderate => 'Air quality is fine. No mask needed.',
      };
  String get maskNeeded => 'Mask advised';
  String get noMask => 'No mask needed';
  String get hazeTitle => 'Haze';

  String taxisNear(String place) => 'Taxis near $place';
  String get within200 => 'within 200 m';
  String get within500 => 'within 500 m';
  String get taxiWithin1km => 'within 1 km';
  String get taxiStands => 'Nearest taxi stands';
  String get taxiLive => 'Free taxis right now. Updated every few minutes.';
  String get taxiMapLegend => 'Dots are free taxis, squares are taxi stands. Rings at 250 m, 500 m and 1 km.';
  String taxiEaseTitle(int level) => switch (level) {
        0 => 'No free taxis nearby',
        1 => 'Hard to get one now',
        2 => 'Might take a while',
        3 => 'Easy to get one now',
        _ => 'Very easy right now',
      };
  String taxiEaseSub(int n) => n == 1 ? '1 free taxi within 1 km' : '$n free taxis within 1 km';
  String get easeHard => 'Hard';
  String get easeEasy => 'Easy';
  String get fastestWay => 'Fastest way';
  String taxiStandAt(String name) => 'Taxi stand · $name';
  String standLine(double m, int taxis) =>
      '${metres(m)} · ${walkMinutes(m)} · ${taxis == 1 ? '1 free taxi' : '$taxis free taxis'} around it';
  String get walkThere => 'Walk there';
  String get taxisWhereNow => 'Where they are now';
  String underWalk(double m) => 'under ${(m / 80).ceil()} min walk';
  String ringMin(double m) => '${(m / 80).ceil()} min';
  String get legendTaxi => 'Free taxi';
  String get legendStand => 'Taxi stand';
  String get legendYou => 'You';
  String get taxiTapHint => 'Tap a taxi or a stand for details.';
  String taxiRadarLabel(int n) => n == 0
      ? 'Taxi map: no free taxi within 1 km.'
      : 'Taxi map: ${n == 1 ? '1 free taxi' : '$n free taxis'} within 1 km. Double-tap for the nearest one.';
  List<String> get compassNames =>
      const ['north', 'north-east', 'east', 'south-east', 'south', 'south-west', 'west', 'north-west'];
  String freeTaxiAt(double m, int dir) => 'Free taxi · ${metres(m)} ${compassNames[dir]} · ${walkMinutes(m)}';
  String get bookTaxi => 'Book a ride';
  String get bookTaxiNote => 'Opens the app if installed, otherwise its Play Store page.';
  String get callCdg => 'Call ComfortDelGro 6552 1111';
  String airDetail(String region, int? psi, int? pm) => 'Region: $region${psi == null ? '' : ' · PSI (24h) $psi'}${pm == null ? '' : ' · PM2.5 (1h) $pm µg/m³'}';
  String get moreAtHaze => 'More at haze.gov.sg';
  String get seeHawkers => 'See hawkers nearby';

  // trips and routines
  String modeLabel(String mode) => switch (mode) {
        'transit' => 'Bus/MRT',
        'car' => 'Car',
        'motorcycle' => 'Motorbike',
        'bicycle' => 'Bicycle',
        'walk' => 'Walk',
        _ => 'Taxi',
      };
  /// A rough travel time small enough for the mode picker: "18 min", "1 h 28".
  String shortMinutes(int m) => m < 60 ? '$m min' : (m % 60 == 0 ? '${m ~/ 60} h' : '${m ~/ 60} h ${m % 60}');
  /// After a trip's title when the mode picker shows icons only: "Home → Work · Car".
  String tripBy(String mode) => ' · $mode';
  String get usuallyBy => 'Usually by';
  String get usuallyByHint => 'Pick one or more. The first is used on the Today card.';
  String get whenLabel => 'When';
  String whenName(String w) => switch (w) {
        'weekdays' => 'Weekdays',
        'weekends' => 'Weekends',
        _ => 'Anytime',
      };
  String get workDaysTitle => 'Work or school days';
  List<String> get dayShort => const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  List<String> get dayLong =>
      const ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
  String tripTitle(String from, String to) => '$from → $to';
  String busesTo(String place) => 'Buses to $place';
  String rideInfo(int stops, double km, String alight) =>
      '${stopsTag(stops)} · ${km.toStringAsFixed(1)} km · get off at $alight';
  /// The folded bus list on a trip the bus does not shorten.
  String busNotFaster(String service, int stops) => 'Bus $service · ${stopsTag(stops)} · not faster than walking';
  String get busNotFasterHint => 'Handy in the rain or with bags. Tap to see the buses.';
  /// Rough time and distance on a mode card, e.g. "About 10 min by bicycle · 2.4 km".
  String modeEta(String mode, int minutes, String dist) => switch (mode) {
        'bicycle' => 'About $minutes min by bicycle · $dist',
        'motorcycle' => 'About $minutes min by motorbike · $dist',
        'taxi' => 'About $minutes min by taxi · $dist',
        _ => 'About $minutes min by car · $dist',
      };
  // Live LTA details on a mode card
  String get liveUnavailable => 'Live info unavailable';
  String asOf(String time) => 'as of $time';
  String lotsAsOf(String time) => 'Lots as of $time';
  String taxisInRadius(int n, int metres) => '${n == 1 ? '1 taxi' : '$n taxis'} within $metres m';
  String get seeTaxis => 'See taxis and stands';
  String lotsLabel(int n, {required bool motorbike}) =>
      motorbike ? (n == 1 ? 'motorbike lot' : 'motorbike lots') : (n == 1 ? 'car lot' : 'car lots');
  String get noParkingNear => 'No car park with live lots within 1 km.';
  String get noBicycleParkingNear => 'No bicycle parking within 500 m.';
  /// LTA's rack type as words: "HDB_RACKS" is "HDB racks", "Yellow Box" stays.
  String rackType(String type) {
    final parts = type.split('_').where((p) => p.isNotEmpty).toList();
    return [if (parts.isNotEmpty) parts.first, for (final p in parts.skip(1)) p.toLowerCase()].join(' ');
  }

  /// The name of a bicycle parking place. LTA names racks at HDB blocks by the block's postal
  /// code and a number ("560201-2"): that reads as "Racks at postal code 560201".
  String rackName(String name) {
    final code = RegExp(r'^(\d{6})(-\d+)?$').firstMatch(name.trim());
    return code == null ? name : 'Racks at postal code ${code.group(1)}';
  }

  /// "Yellow Box · 24 racks · sheltered" from what LTA gives; parts it lacks are left out.
  String rackLine(String type, int? racks, bool? sheltered) => [
        if (type.isNotEmpty) rackType(type),
        if (racks != null && racks > 0) racks == 1 ? '1 rack' : '$racks racks',
        if (sheltered != null) sheltered ? 'sheltered' : 'not sheltered',
      ].join(' · ');
  String get modeEtaNote => 'A rough estimate from the distance, without traffic or waiting.';
  // trip navigation (steps of a trip with changes)
  String get stepsTitle => 'Your trip, step by step';
  String stepOf(int i, int n) => 'Step $i of $n';
  String stepWalkTo(String place) => noOrphan('Walk to $place');
  String stepChangeAt(String stop) => noOrphan('Change at $stop');
  String get stepWalkEnd => 'Walk the rest of the way';
  String stepBus(String service, String to) => noOrphan('Bus $service to $to');
  String stepTrain(String line, String to) => noOrphan('$line to $to');
  String stepOnBus(String service) => "I'm on $service";
  String get stepOnTrain => "I'm on the train";
  String get stepGotOff => 'Got off';
  String stepDone(String step) => 'Done: $step';
  String stepNow(String step) => 'Now: $step';

  // a faster way while waiting (trip navigation)
  String betterWayTitle(String rides) => 'Faster: $rides from here';
  String betterWayBody(int minutes) => 'About $minutes min sooner than your way. Open DailyLah to switch.';
  String betterWayPill(int minutes) => '$minutes min sooner';
  String betterWayLine(int minutes) => 'About $minutes min sooner than your way.';
  String get betterWaySwitch => 'Switch';
  String get betterWayKeep => 'Keep my way';
  String get betterWaySwitched => 'Switched to the faster way.';

  // ways with changes (transitOptions)
  String get transitOptionsTitle => 'Ways with changes';
  String get transitEstimate => 'Times after the first bus or train are estimates.';
  String transitMinutes(int m) => '~$m min';
  String transitWalk(String metres, int minutes) => 'Walk $metres · $minutes min';
  String transitBus(String service, int stops, String to) =>
      noOrphan('Bus $service · ${stops == 1 ? '1 stop' : '$stops stops'} to $to');
  String transitTrain(String line, int stops, String to) =>
      noOrphan('$line · ${stops == 1 ? '1 stop' : '$stops stops'} to $to');
  String transitFrom(String name) => noOrphan('From $name');
  String transitNoTimes(String service) => noOrphan('No times for bus $service at this stop right now.');
  /// Live times on a bus leg of a way with changes (`legLive`).
  String legLiveFirst(String service, int minutes, int? next) =>
      noOrphan('${minutes <= 0 ? '$service arriving' : '$service in $minutes min'}${next == null ? '' : ' · then $next min'}');
  String legLiveLater(int reach, String service, int wait) =>
      noOrphan('At the stop in ~$reach min · ${wait <= 0 ? '$service due then' : '$service ~$wait min after'}');
  String legLiveTooFar(int reach, String service) =>
      noOrphan('At the stop in ~$reach min · no live time for $service that far ahead');
  String legNoTimes(String service) => noOrphan('No times for $service right now');
  String transitOptionLabel(int i, int walkMinutes, String summary, int minutes) =>
      'Option $i: ${walkMinutes > 0 ? 'walk $walkMinutes min, then ' : ''}$summary, about $minutes minutes';
  String get noDirectBus => 'No direct bus from this stop. Check the full route in Google Maps.';
  String get routeInMaps => 'Route in Google Maps';
  String get otherBuses => 'Other buses at this stop';
  String get changeStop => 'Change stop';
  String get goSomewhere => 'Go somewhere';
  String get planTrip => 'Plan a trip';
  String get whereTo => 'Where to?';
  String get tooSoon => 'Too soon';
  String leaveInHead(String service, int minutes) => noOrphan(
      minutes == 0 ? 'Leave now to catch $service' : 'Leave in $minutes min to catch $service');
  /// At the stop already: nothing to leave for, only the bus to wait for.
  String atStopHead(String service, int minutes) =>
      noOrphan(minutes <= 0 ? '$service is arriving' : '$service in $minutes min');
  String get atStopLine => "You're at the stop";
  /// A bell while Wake me runs for another bus.
  String wakeSwitchTitle(String service) => 'Watch $service instead?';
  String wakeSwitchBody(String wakeService) =>
      'Wake me is on for bus $wakeService. Watching this bus turns Wake me off.';
  String get wakeSwitchOk => 'Watch this bus';
  // No-break spaces: a wrap comes after the "·" and "bus in 11 min" moves on as a whole.
  String walkToStopThenBus(int walk, int bus) => walk == 0
      ? "You're at the stop\u00A0· bus\u00A0in\u00A0$bus\u00A0min"
      : '$walk min walk to the stop\u00A0· bus\u00A0in\u00A0$bus\u00A0min';
  String fromStop(String name) => noOrphan('From stop: $name');
  String get swapEnds => 'Swap From and To';
  String get searchAddressHint => 'Search a place, address or postal code';
  String get clearSearch => 'Clear';
  String get weekendCard => 'This weekend near home';
  String get weekendIndoor => 'Rain or haze around: indoor ideas first.';
  String get eventsNearby => 'Events nearby';
  String get freeEvent => 'Free';
  String get eventDetails => 'Details and tickets';
  String eventsFrom(String sources) => 'Events from $sources. Check details and tickets on their pages.';
  String weekendKind(String k) => switch (k) {
        'museum' => 'Museum',
        'library' => 'Library',
        'activesg' => 'Sport centre',
        'attraction' => 'Attraction',
        'park' => 'Park',
        'bbq' => 'BBQ pit',
        'pcn' => 'Park connector',
        _ => k,
      };
  String get goSomewhereHint => 'Pick a place to see how to get there now.';
  String get fromHome => 'From Home';
  String get fromHere => 'From here';
  String parkingNearPlace(String place) => 'Parking near $place';
  String get trafficOnWay => 'Traffic on the way';
  String get noIncidents => 'No reported incidents near your route.';
  String get driveInMaps => 'Drive with Google Maps';
  String get rideInMaps => 'Ride with Google Maps';
  String get bicycleParking => 'Bicycle parking near';
  String get cycleWeatherTip => 'Check rain, haze and heat above before you ride.';
  String get taxiFromHere => 'Taxi from';
  String get addPlacesHint => 'Tip: add places like your favourite food spot in Setup to pick them here.';

  String get mrtOption => 'By MRT';
  String lineName(String code) {
    final n = trainLines[code] ?? code;
    return n.endsWith('LRT') ? n : '$n Line';
  }

  String changeAt(String station) => 'Change trains at $station';
  // "I'm on the train"
  String get rideTitle => 'On the train';
  String rideRunning(String station) => 'Riding to $station';
  String rideNextStop(String station) => 'Next stop: $station. Get ready to alight.';
  String rideDisrupted(String line) => 'Disruption on the $line. Open DailyLah for Plan B.';
  String get imOnTrain => "I'm on the train";
  String get imOnTrainSub => 'Watches the line and tells you before your stop';
  String lineRunningNormally(String line) => '$line running normally';
  String lineCheckedAt(String time) => 'LTA train alerts · checked $time';
  String rideTo(String station) => 'To $station';
  String rideSub(String line, int left, String eta) =>
      '$line · ${left == 1 ? '1 stop' : '$left stops'} left · arrive about $eta';
  String get rideOk => 'Running normally';
  String get rideChecking => 'Checking the line…';
  String get rideCheckNote => 'Checked every 2 min while you ride';
  String rideDisruptionOn(String line) => 'Disruption on the $line';
  String get ridePassed => 'passed';
  String get rideAboutHere => 'about here';
  String get rideAlertHere => 'alert here';
  String get rideChangeHere => 'change here';
  String rideYourStop(String time) => 'your stop · $time';
  String get rideEstimateNote =>
      'Your position is estimated from the time (about 2 min a stop): GPS does not work in tunnels.';
  String get rideAlertTitle => 'Alert me one stop before';
  String rideAlertSub(String station) => 'At $station, with sound and vibration';
  String get rideStop => 'Stop';
  String get rideArrived => "I've arrived";
  String rideBannerSub(int left, String eta, String? disruption) =>
      '${left == 1 ? '1 stop' : '$left stops'} left · about $eta · ${disruption ?? 'running normally'}';
  String walkIsQuicker(String minutes, String dist) => '$minutes · $dist';
  /// The walk all the way, in the minutes the bus is compared with (`walkMinutesTo`).
  // The walk after getting off.
  String walkStart(String name, String? exit) => exit == null ? name : '$name, Exit $exit';
  String walkGuideOpen(String start) => 'How to walk from $start';
  String walkGuideFrom(String metres, String start) => '$metres from $start';
  String walkGuideLeft(int minutes) => '$minutes min left';
  String walkGuideIn(String metres, String what) => '$what in $metres';
  String walkGuideThen(String metres, String? place) => place == null ? 'Then $metres' : 'Then $metres to $place';
  String walkExit(String exit) => 'Exit $exit';
  String walkGuideThere(String place) => 'You are at $place';
  String get walkGuideThereSub => 'Look for the entrance near you.';
  String get walkGuideLoading => 'Finding the way…';
  String walkGuideStraight(String metres, String dir) => '$metres to the $dir';
  String walkGuideFromStart(String metres, String dir, String start) => '$metres to the $dir of $start';
  String get walkGuideOff => 'You are off the route. This is the straight line to the place.';
  String get walkGuideOffline => 'No street directions now. This is the straight line to the place.';
  String get walkGuideNone => 'OneMap has no walking route here. This is the straight line to the place.';
  String get walkGuideMove => 'Walk a few steps and an arrow will point the way.';
  String get walkGuideArrow => 'The arrow points there when you hold the phone the way you walk.';
  String get walkGuideShowMe => 'Show where I am';
  String get walkGuideNoLocation => 'Location is off for DailyLah. The steps still work without it.';
  String get walkGuidePrivate => 'Your position stays on your phone.';
  String get walkGuideNote =>
      'Your position stays on your phone. The way may differ on the ground: follow the signs and crossings.';
  String walkGuideMap(String place) => 'Map of the walk to $place, north up. The steps are listed below.';
  String walkTurn(WalkTurn turn, String road, {int? heading}) {
    final onto = road.isEmpty ? '' : ' onto $road';
    return switch (turn) {
      WalkTurn.start => switch ((road, heading)) {
          ('', null) => 'Follow the path',
          ('', final h?) => 'Go straight, ${compassNames[h]}',
          (_, null) => 'Walk along $road',
          (_, final h?) => 'Walk ${compassNames[h]} along $road',
        },
      WalkTurn.straight => road.isEmpty ? 'Go straight' : 'Go straight on $road',
      WalkTurn.slightLeft => 'Keep left$onto',
      WalkTurn.left => 'Turn left$onto',
      WalkTurn.slightRight => 'Keep right$onto',
      WalkTurn.right => 'Turn right$onto',
      WalkTurn.back => road.isEmpty ? 'Turn around' : 'Turn around on $road',
      WalkTurn.stairs => road.isEmpty ? 'Take the stairs or lift' : 'Take the stairs or lift to $road',
    };
  }

  String walkMin(int minutes) => '$minutes min walk';
  String get walkingRoute => 'Walking route';
  String suggestedStop(String dist, String place) => 'Has a direct bus · $dist from $place';
  String get useThisStop => 'Use this stop';
  String stopSaved(String name) => '$name saved as your stop';
  String thenIn(int m) => m == 0 ? 'then Arr' : 'then $m min';
  String get nearestHawker => 'Nearest hawker';
  String headingTo(String place) => 'Heading to $place';
  String get headingHome => 'Heading home';
  String get todayLabel => 'Today';
  String walkTo(String station, String dist) => 'Walk $dist to $station';
  String rideLine(String line, int? stops) => stops == null ? 'Ride $line' : 'Ride $line · ~${stopsTag(stops)}';
  String get changeTrains => 'Change trains on the way';
  String alightAt(String station, String dist) => 'Get off at $station · $dist walk';
  String get mrtRouteInMaps => 'MRT route in Google Maps';
  String get mrtRunning => 'Running';
  String mrtDoor(int minutes, int stops) => '~$minutes min · ${stops == 1 ? '1 stop' : '$stops stops'}';
  String get mrtDoorNote => 'Door to door, with the walks and a short wait';
  String walkStep(String dist, int minutes) => 'Walk $dist · $minutes min';
  String rideStep(int stops, int minutes) => '${stops == 1 ? '1 stop' : '$stops stops'} · ~$minutes min';
  // pick a line for today
  String get changeLine => 'Change line';
  String get changeLineTitle => 'How do you want to go today?';
  String get changeLineSub => 'DailyLah remembers your pick for this trip.';
  /// Change stop on a trip from Here or a searched place ([StopChoiceSheet]).
  String changeStopSub(String to) => 'Stops near the start with a direct bus to $to.';
  String get bestStops => 'Best stops';
  String get bestStopsSub => 'Picked by DailyLah: the quickest door to door.';
  String stopChoiceLine(int walk, List<String> services, int stops) =>
      '$walk min walk · ${services.length == 1 ? 'Bus' : 'Buses'} ${services.join(', ')} · ${stopsTag(stops)}';
  String get usualRoute => 'Quickest way';
  String get changeChoice => 'Change';
  String boardAt(String station) => 'Board at $station';
  String lineColour(String line) => switch (line) {
        'NSL' => 'Red line',
        'EWL' => 'Green line',
        'CCL' => 'Orange line',
        'DTL' => 'Blue line',
        'NEL' => 'Purple line',
        'TEL' => 'Brown line',
        _ => lineName(line),
      };
  String lineChoiceTitle(String line) => '${lineColour(line)} · ${trainLines[line] ?? line}';
  String todayOnLine(String line) => 'Today: ${lineColour(line)} (${trainLines[line] ?? line})';
  String choiceSummary(int? minutes, int changes, String start) => [
        if (minutes != null) '~$minutes min',
        start,
        changes == 0 ? 'no change' : changes == 1 ? '1 change' : '$changes changes',
      ].join(' · ');
  String choiceWalk(String station, double m) => 'walk ${(m / 80).ceil()} min to $station';
  String choiceBus(String service, String station) => 'bus $service to $station';
  String feederStep(String service, String stop, String station, int stops) =>
      'Bus $service from $stop to $station · ${stops == 1 ? '1 stop' : '$stops stops'}';
  String crowdNow(String station, String level) =>
      '$station now: ${switch (level) { 'h' => 'packed', 'm' => 'busy', _ => 'quiet' }}';
  String get liftsOutTitle => 'Lifts under maintenance';
  String liftsOutStations(int n) => n == 1 ? 'At 1 station' : 'At $n stations';
  String liftOut(String where) => where.isEmpty ? 'Lift under maintenance' : 'Lift under maintenance: $where';
  String liftOutAt(String station, String where) =>
      where.isEmpty ? '$station: lift under maintenance' : '$station: lift under maintenance, $where';
  // I need lifts
  String get needsLifts => 'I need lifts';
  String get needsLiftsSub =>
      'Tells you before you leave when a lift is out on your MRT way, and shows ways around it first.';
  String _and(List<String> names) =>
      names.length < 2 ? names.join() : '${names.sublist(0, names.length - 1).join(', ')} and ${names.last}';
  String liftNoteTitle(List<String> stations) =>
      stations.length == 1 ? 'Lift out at ${stations.first}' : 'Lifts out at ${_and(stations)}';
  String liftNoteWay(String rides, String start, int? extra) => 'Another way: $rides from $start${switch (extra) {
        null => '',
        > 1 => ', about $extra min longer',
        _ => ', about as quick',
      }}.';
  String get liftNoWay => 'No other way found. Ask station staff before you go.';
  String get liftAskStaff => 'Ask station staff before you go.';
  String get liftPill => 'Lift out';
  String get sampleLift => 'Exit B, street level to concourse';

  /// On the trip: [other] is whether a way around is shown; null while it is not known.
  String liftBanner(List<String> stations, {required bool? other}) => '${liftNoteTitle(stations)}. ${switch (other) {
        true => 'Ways that avoid it come first.',
        false => liftNoWay,
        null => liftAskStaff,
      }}';
  String get liftNoneOut => 'No lift reported out';
  String get liftWhereUnknown => 'Place not given';
  String get liftsNote => 'This list can be late or incomplete. If you need a lift, check with station staff.';
  String liftsAsOf(String time) => 'As of $time';
  String get noMrtNearby => 'No MRT station within a 15-minute walk of both ends.';
  String mrtLineDisrupted(String line) => '$line is disrupted right now';
  String mrtStations(String stations) => 'Stations: $stations';
  String get freeBusAvailable => 'Free bridging buses';
  String get shuttleAvailable => 'Free shuttle';

  /// "Cheng Lim, Farmway and Thanggam"; a long list is cut after four names.
  String nameList(List<String> names) {
    if (names.length > 5) return '${names.take(4).join(', ')} and ${names.length - 4} more';
    if (names.length < 2) return names.join();
    return '${names.take(names.length - 1).join(', ')} and ${names.last}';
  }

  String mrtFromTo(String a, String b) => '$a to $b';
  String mrtAffectedAt(String where, String direction) => switch (direction.toLowerCase()) {
        '' => 'Affected: $where',
        'both' => 'Affected: $where, both ways',
        _ => 'Affected: $where, towards $direction',
      };
  String get freeBusesEverywhere => 'Free buses across the island';
  String get freeBusesThere => 'Free buses at these stations';
  String freeBusesAt(String where) => 'Free buses at $where';
  String freeShuttleAt(String where) => 'Free shuttle at $where';
  String freeShuttleAreas(List<String> areas) => 'Free shuttle in ${areas.length} areas: ${areas.join('; ')}';
  String mrtLinesDelayed(int n) => n == 1 ? '1 line delayed' : '$n lines delayed';
  String get mrtDelay => 'Delay';
  String noticePosted(DateTime at, DateTime now) => at.year == now.year && at.month == now.month && at.day == now.day
      ? 'Posted ${clock12(at)}'
      : 'Posted ${at.day}/${at.month}, ${clock12(at)}';

  /// "Bus 10 is", "Buses 170 and 170X are".
  String _busesAre(List<String> services) =>
      services.length == 1 ? 'Bus ${services.first} is' : 'Buses ${nameList(services)} are';
  String busSkipsThisStop(List<String> x) => '${_busesAre(x)} diverted and ${x.length == 1 ? 'skips' : 'skip'} this stop.';
  String busSkipsYourStop(List<String> x, String stop) =>
      '${_busesAre(x)} diverted and ${x.length == 1 ? 'skips' : 'skip'} $stop, where you get off.';
  String busSkipsOther(List<String> x, int n) =>
      '${_busesAre(x)} diverted and ${x.length == 1 ? 'skips' : 'skip'} ${n == 1 ? '1 stop' : '$n stops'}. Your stop is not one of them.';
  String busDiverted(List<String> x) => '${_busesAre(x)} diverted. Tap to read the notice.';
  String busNoticeTitle(List<String> x) => '${_busesAre(x)} diverted';
  String get busStopsSkipped => 'Stops skipped';
  String planB(String lines, {required bool busOk, required bool freeBus}) => [
        '$lines disrupted on your way.',
        busOk ? 'Take a direct bus below instead.' : 'No direct bus from here, so a taxi may be quicker.',
        if (freeBus) 'Free bridging buses run between the affected stations.',
      ].join(' ');
  String get lastWayHomeTonight => 'Last way home tonight';
  String get lastWayHome => 'Last way home';
  String lastRidesGone({required bool bus, required bool train}) => bus && train
      ? 'Last bus and train have gone'
      : bus
          ? 'Last bus has gone'
          : 'Last train has gone';
  String firstRides({required bool bus, required bool train}) => bus && train
      ? 'First bus and train'
      : bus
          ? 'First bus'
          : 'First train';
  String leaveByFrom(String time, String from) => 'Leave by $time · $from';
  String lastRideIn(int minutes, String from) => minutes < 1 ? 'Leaves now · $from' : 'Leaves in $minutes min · $from';
  String lastRideLate(String from) => 'Still on its way · $from';
  String lastRideGone(String from) => 'Gone · $from';
  String timeMayRunLater(String time) => '$time, may run later';
  String get mayRunLater => 'May run later';
  String get mayRunLaterTonight => 'May run later tonight';
  String usualLast({required bool bus, required String time, required String from}) =>
      'Usual last ${bus ? 'bus' : 'train'} $time · $from';
  String usualLastGone({required bool bus, required String time}) =>
      'Usual last ${bus ? 'bus' : 'train'} $time. It may run later tonight.';
  String busesLaterNote({required bool sure}) =>
      sure ? 'Some buses run after their usual last one tonight.' : 'Some buses may run after their usual last one tonight.';
  String specialLateLink(String name) => '$name: late rides and closures';
  String get noBusesMayRunLater => 'No buses right now. Some may still run later tonight.';
  String lastBusAt(String time) => 'Last bus $time';
  String lastBusLeft(String time) => 'Last bus left at $time';
  String firstBusAt(String time) => 'First bus $time';
  String firstTrainAt(String time) => 'First train $time';
  String lastTrainFrom(String station, String time) => 'Last train from $station $time';
  String lastTrainLeft(String station, String time) => 'Last train left $station at $time';
  String firstTrainFrom(String station, String time) => 'First train from $station $time';
  String get taxiInstead => 'Taxi instead';
  String leaveIn(String service, int minutes, int walk) => minutes == 0
      ? 'Leave now to catch $service ($walk min walk)'
      : 'Leave in $minutes min to catch $service ($walk min walk)';
  String get leaveTitle => 'Time to go';
  String get sampleCustomer => 'ST Engineering Hub';
  /// The evening note: time to leave today's place for home.
  String homeNoteTitle(String place, int minutes) =>
      noOrphan(minutes <= 0 ? 'Leave $place now' : 'Leave $place in $minutes min');
  String homeNoteBody(String line) => 'For home: $line';
  String wakeMeAt(String stop) => 'Wake me before $stop';
  String get wakeTitle => 'Wake me at my stop';
  String wakeRiding(String service, String stop) => 'On bus $service to $stop';
  String wakeLeft(String distance) => '$distance to go';
  String get wakeHow => 'Your phone buzzes and shows a notification as the bus leaves the stop before yours. '
      'It keeps watching if you leave this screen; stop it here or from the banner above the tabs. '
      'Your location is checked only while this runs and is not saved.';
  String get wakeRunning => 'Watching for your stop';

  // Bus arriving: the bus of a running trip, watched at the boarding stop.
  String get busAlertTitle => 'Bus arriving';
  String get alertBus => 'Bus arriving';
  String get alertBusSub => "After I'm leaving, when your bus is 2 min away";
  String busAtStop(String stop) => 'At $stop';
  String busAtStopTo(String stop, String to) => 'At $stop · to $to';
  String busInTitle(String service, int minutes) => '$service in $minutes min';
  String busArrivingTitle(String service) => '$service is arriving';
  String busMinPill(int minutes) => '$minutes min';
  String get busArrivingPill => 'Arriving';
  String busStopsAwayPill(int stops) => switch (stops) {
        0 => 'Next stop',
        1 => '1 stop away',
        _ => '$stops stops away',
      };
  String busToStopPill(String distance) => '$distance to the stop';
  String get busAtStopPill => 'At the stop';
  String busUpdatedPill(String clock) => 'Updated $clock';
  String busGetOffPill(String stop) => 'Get off at $stop';
  String busTimetableBody(String body) => '$body · Timetable estimate';
  String get busAlertMe => 'Alert me when this bus is arriving';
  String get busAlerting => 'Alerting';
  String get busAlertStop => 'Stop alerting';
  String busAlertsOff(String service) => 'Alerts off for $service';
  String get busAlertAsk => 'Alert me with the screen off';
  String get busNoTimePill => 'No arrival time';
  String busBannerNoTime(String service) => '$service · no arrival time';
  String busBannerIn(String service, int minutes) => '$service in $minutes min';
  String busBannerArriving(String service) => '$service arriving';
  String busBannerUpdated(String service, String clock) => '$service · Updated $clock';
  String get openTrip => 'Open trip';
  String get busAlertsNeedLocation => 'Tap a bell to get alerts with the screen off';
  String get openPlanner => 'Change this trip';
  String planTripTo(String name) => 'To $name';
  String get planTripSee => 'See buses and leave';
  String get wakeNow => 'Your stop is next. Get ready to alight.';
  String wakeNowAt(String stop) => 'Next stop: $stop. Get ready to alight.';
  String wakePassed(String stop) => 'You may have passed $stop. Check where you are.';
  String get wakePickBus => 'Which bus are you on?';
  String get youAreHere => "You're here";
  String get alreadyThere => "You're already there";
  String arrivedAt(String place) => 'You are at $place.';
  /// Today, when the phone is at the trip's destination or still at work or school.
  String atPlaceTitle(String kind) => switch (kind) {
        'work' => 'Have a good day at work',
        'school' => 'Have a good day at school',
        _ => "You're home. Take a rest.",
      };
  String atPlaceSub(String kind, String leaveAt) => kind == 'home'
      ? 'Your trip is hidden while you are here.'
      : 'You usually leave at $leaveAt. Your trip home shows up an hour before.';
  String get showTripAnyway => 'Show my trip anyway';
  String atPlaceNamed(String name) => noOrphan('Have a good day at $name');
  // The plan for today and the days ahead (Today's row and its sheet).
  String dayPlanRow(String what) => 'Today: $what';
  String dayPlanTomorrow(String what) => 'Tomorrow: $what';
  String dayPlanOn(String day, String what) => '$day: $what';
  String get dayPlanHome => 'Working from home';
  String get dayPlanDayOff => 'Day off';
  String get dayPlanTitle => 'Where are you today?';
  String dayPlanTitleOn(String day) => 'Where are you on $day?';
  String get dayPlanToday => 'Today';
  String dayPlanChanged(String day) => '$day, changed';
  String get dayPlanSub => 'DailyLah shows the trip and the reminders for this place, until midnight.';
  String get dayPlanSubNight => 'DailyLah shows the trip and the reminders for this place, until your shift is over.';
  String get dayPlanSubAhead => 'From that morning, DailyLah shows the trip and the reminders for this place.';
  String dayPlanSubNightAhead(String day) => 'For the shift that starts on $day.';
  // Shifts (Setup, and picked for a day).
  String shiftAt(String place, String shift) => '$place · $shift';
  String shiftTimes(String go, String back) => '$go → $back';
  String shiftTimesSpoken(String go, String back) => 'Leave home $go, leave work $back';
  String get shiftsStart => 'I work shifts';
  String get shiftsTitle => 'My shifts';
  String get shiftsSub => 'On Today, tap the top row to pick your shift for each day. Other days use the times above.';
  String get shiftAdd => 'Add a shift';
  String get shiftNew => 'New shift';
  String get shiftEdit => 'Edit shift';
  String get shiftName => 'Name';
  List<String> get shiftNames => const ['Morning', 'Afternoon', 'Night'];
  String get shiftNextDay => 'You leave work the next day.';
  String get shiftSameTime => 'Pick two different times.';
  String get shiftRemove => 'Remove this shift';
  String get shiftInPattern =>
      'This shift is in your pattern. If you remove it, its days go back to your usual work times.';
  // The round of shifts that repeats.
  String get patternStart => 'My shifts repeat';
  String get patternTitle => 'My pattern';
  String patternSub(int days, int today) => days == 1 ? 'The same every day' : '$days days · today is day $today';
  String get patternHelp => 'One line for each day, until it starts again. Public holidays count as normal days.';
  String get patternShiftsSub => 'Your pattern fills in every day. To change one day, tap the top row on Today.';
  String patternDay(int n) => 'Day $n';
  String get patternUsual => 'Usual day';
  String get patternAdd => 'Add a day';
  String patternRemoveDay(int n) => 'Remove day $n';
  String get patternToday => 'Today is';
  String get patternRemove => 'Remove the pattern';
  // Several stops in one day.
  String get stopsTitle => 'Several stops';
  String stopsTitleOn(String day) => 'Several stops on $day';
  String stopsCount(int n) => n == 1 ? '1 stop' : '$n stops';
  String get stopsSub => 'In the order you visit them. Today shows the trip to the next one, then home. Add a time to be reminded when to leave.';
  String get stopsEmpty => 'No stops yet. Add the first place you go to.';
  String get stopsAdd => 'Add a stop';
  String stopsFull(int n) => 'That is the most: $n stops.';
  String get stopsEdit => 'Edit stops';
  String get stopsAllDone => 'All stops done';
  String stopOf(int i, int n) => 'Stop $i of $n';
  String stopRowDone(String place) => '$place, done';
  String stopRowNext(String place) => '$place, next';
  String get stopNextTag => 'Next';
  String get stopHere => "You're here. Tap when you are done.";
  String stopDone(String place) => 'Done at $place';
  String get stopBack => 'Back one stop';
  String stopUp(String place) => 'Move $place up';
  String stopDown(String place) => 'Move $place down';
  String stopRemove(String place) => 'Remove $place';
  // A visit time, and a shorter order.
  String get visitAdd => 'Add a time to be there';
  String visitAt(String time) => 'Be there at $time';
  String visitClear(String place) => 'Remove the time of $place';
  String get visitPick => 'When do you have to be there?';
  String stopWithTime(String name, String time) => '$name · $time';
  String visitLeave(String leave, int minutes) => 'Leave by $leave (about $minutes min).';
  String visitLeaveHome(String leave) => 'Leave home by $leave';
  String visitLate(String time) => 'Leave now: there at about $time';
  String visitTakes(int minutes, int spare) => 'About $minutes min on the way, $spare min to spare.';
  String visitEstimate(String day) => 'An estimate. On $day, Today shows the live times.';
  String get visitEstimateToday => 'An estimate. The live times are below.';
  String get visitEstimateOnToday => 'An estimate. Today shows the live times.';
  String visitEstimateLater(String from) => 'An estimate. Today shows live times from $from.';
  // The cards of a trip that leaves later in the day.
  String plannedTrip(String leave, String from) => 'For your $leave trip. Live times from $from.';
  String get someHoursOnly => 'runs at some hours only';
  String get noRainSoon => 'No rain in the next 2 hours';
  String get rainSoon => 'Rain in the next 2 hours';
  String rainLater(String leave) => 'Too early to tell for your $leave trip. Look again before you leave.';
  String get visitRestingLate => 'Only some buses may still run at that hour. Check the way before you go.';
  String get visitResting => 'Most buses and trains do not run at that hour. Check the way before you go.';
  String get visitNoHome => 'Save your home address in More to see when to leave.';
  String get visitWorking => 'Working out the way…';
  String visitPlannedLeave(String place, String time, String leave) => '$place · $time, leave by $leave';
  String visitNoteTitle(String place, String time) => '$place at $time';
  String visitNoteBody(String from, int minutes, String leave, {required bool now}) =>
      now ? 'Leave now: about $minutes min from $from.' : 'Leave by $leave: about $minutes min from $from.';
  String get orderSuggest => 'Suggest a shorter order';
  String get orderFine => 'This order is fine: no shorter one found.';
  String get orderTitle => 'A shorter order';
  String get orderTimesTitle => 'In the order of your times';
  String orderSaves(String distance) => 'About $distance less, measured in straight lines. Traffic and routes are not counted.';
  String get orderTimesSub => 'Stops with a time come in the order of their times.';
  String get orderUse => 'Use this order';
  String widgetNextStop(String place) => 'Next: $place';
  String get dayPlanSearch => 'Search for a place';
  String get dayPlanUsual => 'Back to my usual day';
  String homeFromHereWhy(String place) => noOrphan("You're not at $place: the way home from here");
  String get homeFromHere => 'The way home from here';
  String usePlannedTrip(String place) => 'Use $place';
  String get wfhCardTitle => 'Working from home today';
  String get wfhCardSub => 'No commute and no leave reminders today.';
  String get wakeStop => 'Stop';
  String get wakeDone => 'Done';

  // ---------------------------------------------------------------- need a toilet
  String get toiletNeed => 'Need a toilet?';
  String toiletGetOff(String stop, int minutes) => 'Get off at $stop (in about $minutes min)';
  String toiletWalk(String toilet, int minutes) => '$toilet, $minutes min walk';
  String get toiletAssumed => 'Stations usually have a toilet';
  String toiletKindWalk(String kind, int minutes) => '$kind · $minutes min walk';
  String toiletNearLine(String kind, String distance, int minutes) => '$kind · $distance · $minutes min walk';
  String get toiletsNearby => 'Toilets nearby';
  String get toiletNoneAhead => 'No toilet found near the stops ahead. Try Nearby > Toilets.';
  String get toiletNoneNear => 'No toilet found nearby.';
  String get toiletNote => 'Times are estimates. Some toilets may be closed or inside paid areas.';
  String get toiletDirections => 'Walking directions';
  String toiletKind(ToiletKind k) => switch (k) {
        ToiletKind.mall => 'Mall',
        ToiletKind.station => 'Station',
        ToiletKind.hawker => 'Hawker centre',
        ToiletKind.park => 'Park',
        ToiletKind.other => 'Public toilet',
      };

  // ---------------------------------------------------------------- parked car
  String get parkedHere => 'I parked here';
  String get yourCar => 'Your car';
  String parkedAgo(String place, String ago) => '$place · parked $ago ago';
  String parkedSince(String place, String since) => '$place · parked since $since';
  String levelLot(String level, String lot) =>
      [if (level.isNotEmpty) 'Level $level', if (lot.isNotEmpty) 'Lot $lot'].join(', ');
  String get parkLevel => 'Level (optional)';
  String get parkLot => 'Lot number (optional)';
  String get parkRemind => 'Remind me after';
  String get parkNoReminder => 'No reminder';
  String hoursShort(int h) => h == 1 ? '1 hour' : '$h hours';
  String get parkSave => 'Save';
  String get parkClear => 'I have left';
  String get parkTitle => 'Parking time';
  String parkReminder(String place) => 'Your parking time at $place is up. Top up or move your car.';
  String get parkWhere => 'Car park';
  String durationShort(int minutes) => minutes < 60
      ? '$minutes min'
      : '${minutes ~/ 60} h${minutes % 60 == 0 ? '' : ' ${minutes % 60} min'}';

  // ---------------------------------------------------------------- know me
  String get imLeaving => "I'm leaving";
  String get arrived => 'Arrived';
  String onTheWay(String since, String elapsed) => 'On the way since $since · $elapsed';
  String tripLogged(int minutes) => 'Logged: $minutes min door to door.';
  String get tripCancel => 'Stop timing';
  /// History and the trip banner: home/work/school by name, anything else as saved.
  /// Trips logged before 2.11.3 kept the phone's position as "Here".
  String routeEnd(String key) => const {'home', 'work', 'school'}.contains(key)
      ? placeLabel(key)
      : key == 'Here'
          ? hereNow
          : key;
  /// A trip end at the phone's position, named after the MRT station or bus stop beside it.
  String nearPlace(String name) => 'Near $name';
  String stationName(String name) => '$name station';
  String get tripTooShort => 'Not logged: that trip looked too short.';
  String get tripLoggedUntimed => 'Logged without a time: it ran too long to be the trip itself.';
  String get tripNotTimed => 'time not known';
  String usualTrip(int minutes, int count) => 'Usually $minutes min door to door ($count trips).';
  String rainyTrip(int minutes) => 'On rainy days $minutes min.';
  String arriveAbout(String time) => 'Leave now and you arrive about $time.';
  String get tripLearnHint => "Tap I'm leaving and Arrived a few times, and DailyLah learns how long this trip takes you.";
  String get ateHere => 'Ate here';
  String ateLogged(String name) => 'Noted: $name.';
  String mealNudge(String usual, int times, String instead, String distance) =>
      "You've eaten at $usual $times times this month. Try $instead? Open today, $distance away.";
  String get learnHabits => 'Learn my habits';
  String get learnHabitsSub => 'Trip times and meals you log stay on this phone only.';
  String get deleteHistory => 'Delete all my history';
  String get deleteHistoryAsk =>
      'Delete all logged trips, parking and meals, with what they cost, your parked car and any trip being timed from this phone? This cannot be undone.';
  String get deleted => 'Deleted.';
  String get delete => 'Delete';

  // ---------------------------------------------------------------- advice per travel mode
  String tripAdvice(TripAdvice a) => switch (a) {
        TripAdvice.lightningRide => 'Lightning nearby. Hold off riding until it passes.',
        TripAdvice.lightningWalk => 'Lightning nearby. Wait under shelter before walking to the stop.',
        TripAdvice.lightningOnFoot => 'Lightning nearby. Wait under shelter until it passes.',
        TripAdvice.rainRide => 'Rain on the way. Bring a rain jacket or wait it out.',
        TripAdvice.rainWalk => 'Rain on the way. Bring an umbrella or take the sheltered way.',
        TripAdvice.rainDrive => 'Rain on the way. Roads get slower, so allow extra time.',
        TripAdvice.rainTaxi => 'Rain on the way. Taxis get scarce, so book early.',
        TripAdvice.heat => 'High heat. Bring water and take the sheltered way.',
        TripAdvice.haze => 'The air is unhealthy. Wear a mask if you are outdoors for long.',
      };

  // ---------------------------------------------------------------- weekly digest
  String get digestTitle => 'This week around you';
  String digestHawker(String name, String from, String to) => '$name closed $from to $to';
  String digestWorks(String what) => 'Works at your block: $what';
  String digestDengue(int n) => n == 1 ? '1 dengue cluster within 1 km of home' : '$n dengue clusters within 1 km of home';
  String digestHoliday(String name, String when) => 'Public holiday: $name, $when';
  String get alertDigest => 'This week around you';
  String get alertDigestSub => 'One summary on Sunday evening';
  String get alertLeave => 'When to leave';
  String get alertLeaveSub => 'Once a day, for my bus';
  String get from => 'From';
  String get to => 'To';
  String get anyAddress => 'Search';

  // emergency
  String get emergency => 'Emergency';
  String get call995 => '995 Ambulance & fire';
  String get call999 => '999 Police';
  String get call1777 => '1777 Non-emergency ambulance';
  String get aeHospitals => 'Hospital A&E (24 hours)';
  String get aeds => 'Nearest AEDs';
  String get fireStations => 'Fire stations';
  String get chasClinics => 'CHAS clinics';
  String get shelters => 'Civil Defence shelters';
  String get emergencyNote => 'In a life-threatening emergency, call 995 first. Locations may be out of date.';
  String get callLabel => 'Call';
  String fromYou(String d) => '$d from you';
  String away(String d) => '$d away';
  String busNo(String service) => 'Bus $service';
  String get wayWalk => 'Walk';
  String get wayTransit => 'Bus/MRT';
  String get wayBike => 'Bike';
  String get wayCar => 'Car';
  String get seeInMaps => 'in Maps';
  String get estimateNote => 'Rough times from distance. Google Maps has the live route and traffic.';
  String get getDirections => 'Get directions';
  String get openInMaps => 'Open in Maps';
  String get mapUnavailable => 'Map preview not available. Directions still work.';
  String get oneMapCredit => 'OneMap © contributors | Singapore Land Authority';
  String get directionsNote => 'Directions open in Google Maps from where you are.';
  String get saveCarpark => 'Save car park';
  String get savedCarpark => 'Saved';
  String get directions => 'Directions';

  // ---------------------------------------------------------------- nearby
  String get hawkers => 'Hawker';
  String get parking => 'Parking';
  String get dengue => 'Dengue';
  String get weekend => 'Weekend';
  String get mosques => 'Mosques';
  String get around => 'Around';
  String get openNow => 'Open';
  String get closedNow => 'Closed today';
  String closedRange(String from, String to, String reason) =>
      'Closed $from–$to ($reason)';
  String closureReason(String code) => switch (code) {
        'cleaning' => 'cleaning',
        'works' => 'repairs',
        _ => code,
      };
  String get starPlace => 'Add to favourites';
  String get unstarPlace => 'Remove from favourites';
  String get noUpcomingClosure => 'No closure scheduled';
  String get dengueNone => 'No active dengue cluster within 2 km.';
  String dengueCases(int n) => '$n cases';
  String get dengueTips => 'Check for stagnant water at home once a week: flower pots, pails, roof gutters.';
  String get freeParking => 'Free parking';
  String get nightParking => 'Night parking';
  String get weekendSunny => 'Dry weather: good time to head outdoors.';
  String get weekendRainy => 'Rain expected: indoor ideas nearby.';
  String get schools => 'Schools';
  String get primarySchools => 'Primary schools';
  String get secondarySchools => 'Secondary schools';
  String get preschools => 'Preschools';
  String get within1km => 'Within 1 km';
  String get between1and2km => '1 to 2 km';
  String get p1Note => 'Straight-line distance from your saved address. MOE uses its own home-to-school measurement for P1 priority, so confirm on SchoolFinder.';
  String get openSchoolFinder => 'Open MOE SchoolFinder';
  String get setAddressForSchools => 'Set your home address for accurate school distances.';
  String get parks => 'Parks';
  String get libraries => 'Libraries';
  String get communityClubs => 'Community clubs';
  String get sports => 'Pools & sports nearby';
  String get activeSgCentres => 'ActiveSG sport centres';
  String get bookOnActiveSg => 'Book on ActiveSG';
  String get prayerTimes => 'Prayer times today';
  String get nextPrayer => 'Next';
  List<String> get prayerNames => const ['Subuh', 'Syuruk', 'Zohor', 'Asar', 'Maghrib', 'Isyak'];
  String get fridayNote => 'Friday: Zohor is replaced by Friday prayer.';
  String get findMosque => 'Find a mosque (MUIS directory)';
  String get prayerTomorrow => 'Tomorrow';
  String prayerYearPending(int year) => 'MUIS has not published the $year timetable yet. It usually comes out near the end of the year.';

  // ---------------------------------------------------------------- homes (HDB)
  String get homesTitle => 'Find an HDB block';
  String get homeTitle => 'Home';
  String homeSection(String k) => switch (k) {
        'home' => 'My home',
        'safety' => 'Safety',
        'schools' => 'Schools',
        'health' => 'Health',
        'community' => 'Community',
        'weekend' => 'Weekend',
        'food' => 'Food',
        'parking' => 'Parking',
        _ => k,
      };

  /// What My home links to on a page of its own.
  String homeTopic(String k) => switch (k) {
        'works' => 'Upgrading and works',
        'recycling' => 'Recycling',
        'blocks' => 'Blocks and agents',
        _ => k,
      };
  String get aroundBlock => 'Around your home';
  String get worksNoneShort => 'None listed within 1 km';
  String get recyclingHint => 'E-waste drop-off, donate, resell or repair';
  String blocksHint(int watched, int compared) => [
        watched == 0 ? 'No watched blocks' : (watched == 1 ? '1 watched block' : '$watched watched blocks'),
        if (compared >= 2) '$compared to compare',
        'check a property agent',
      ].join(' · ');
  String get factBuilt => 'built';
  String get factLease => 'lease left';
  String get factStoreys => 'storeys';
  String yearsShort(int n) => '$n yrs';
  String get evChargersTitle => 'EV chargers';
  String get psfLabel => 'median per sq ft';
  String salesCount(int n, int months) => '$n ${n == 1 ? 'sale' : 'sales'} in the last ${months == 12 ? '12 months' : '3 years'}';
  String get latestSales => 'Latest sales';
  String saleLine(String month, String price, int sqm, String floor) =>
      '$month · $price · ${(sqm * 10.7639).round()} sq ft${floor == '-' ? '' : ' · floor $floor'}';
  String get rentByBedrooms => 'Median rent, last 12 months';
  String bedrooms(String b) => b == 'NA' ? 'Whole house' : '$b bedroom${b == '1' ? '' : 's'}';
  String get privateHomesNote => 'From caveats lodged; bulk sales excluded.';
  String get nearestPrimary => 'Nearest primary school';
  String get nearestAed => 'Nearest AED';
  String get nearestHawkerShort => 'Nearest hawker';
  String worksNearby(int n) => n == 1 ? '1 upgrading or construction project within 1 km' : '$n upgrading or construction projects within 1 km';
  String blockLabel(String b) => 'Blk $b';
  String get setHomeFirst => 'Set your home to see everything around it.';
  String get setHome => 'Set home';
  String get notHdb => 'No HDB block or private project found at this address. Everything around your home is in the chips above.';
  String get blockDetails => 'Prices, rent and commute';
  String medianFor(String flatType) => '${wtlFlatName(flatType)} median';
  String rentMedian(String flatType, String amount, [String period = '']) {
    final flat = wtlFlatName(flatType);
    return 'Rent around $amount a month for ${flat.startsWith('E') ? 'an' : 'a'} $flat in this town'
        '${period.isEmpty ? '' : ' ($period median)'}';
  }
  String get propertyAgents => 'Property agents';
  String get worksNone => 'No upgrading or construction listed within 1 km.';
  String atYourBlock(String what) => 'At your block: $what';
  String projectKind(String k) => switch (k) {
        'lup' => 'Lift Upgrading',
        'nrp' => 'Neighbourhood Renewal',
        'eup' => 'Estate Upgrading',
        'hdb' => 'New HDB flats',
        'hdbroad' => 'HDB road works',
        'cycling' => 'Cycling path works',
        'road' => 'LTA road works',
        'rail' => 'MRT works',
        'drain' => 'Drainage works',
        'sewer' => 'Sewer works',
        'water' => 'Water pipe works',
        'abc' => 'Waterway works',
        'park' => 'New park',
        'pc' => 'Park connector works',
        'parkfac' => 'Park facility works',
        'ura' => 'URA project',
        _ => 'Works',
      };
  String projectWhen(String from, String to) => [
        if (from.isNotEmpty) 'from $from',
        if (to.isNotEmpty) 'until $to',
      ].join(' ');
  String get hipNote => 'HIP (Home Improvement Programme) status is not published as open data. Check your block on the HDB website.';
  String get checkHip => 'Check HIP on HDB';
  String get dengueHeading => 'Dengue';
  String get schoolsTitle => 'Schools';
  String get scdfFireStations => 'SCDF fire stations';
  String get meetingPoints => 'Emergency meeting points';
  String get within2km => 'Civil Defence shelters within 2 km';
  String get shelterNote => 'Public shelters are opened by SCDF during an emergency. Follow SGSecure and SCDF instructions.';
  String get healthTitle => 'Health';
  String get pharmacies => 'Pharmacies';
  String get police => 'Police posts and centres';
  String get communityTitle => 'Community';
  String get residentsCommittees => 'Residents\' Committees';
  String get mpOffices => 'MP offices (Meet-the-People)';
  String get hdbBranch => 'HDB branch';
  String get eldercare => 'Active Ageing Centres and eldercare';
  String get supermarkets => 'Supermarkets';
  String get setLeaveTime => 'Set a usual time (optional)';
  String leaveHomeAt(String time) => 'Leave home at $time';
  String get clearTime => 'Clear';
  String leaveForPlace(String place, String line) => '$place: $line';
  String schoolHolidayToday(String name) => '$name: no school today, so no school trip.';
  String publicHolidayToday(String name) => '$name: public holiday, no work or school trip today.';

  // special day card
  String specialTitle(String name, int days) => days == 0
      ? name
      : days == 1
          ? 'Tomorrow: $name'
          : 'In $days days: $name';
  /// "Wed 10 Mar".
  String dayDate(DateTime d) => '${dayShort[d.weekday - 1]} ${d.day} ${monthShort[d.month - 1]}';

  /// "Sat 6 to Mon 8 Feb"; one day is just that day.
  String dayRange(DateTime a, DateTime b) => a == b
      ? dayDate(a)
      : '${a.month == b.month ? '${dayShort[a.weekday - 1]} ${a.day}' : dayDate(a)} to ${dayDate(b)}';

  /// "6 PM".
  String hour12(DateTime t) => '${(t.hour + 11) % 12 + 1} ${t.hour < 12 ? 'AM' : 'PM'}';
  String holidayOn(String day) => 'Public holiday on $day';
  String holidayFromTo(String days) => 'Public holiday from $days';
  String holidayUntil(String day) => 'Public holiday until $day';
  /// "New Year’s Day: public holiday on Fri 1 Jan".
  String holidayNamed(String name, String when) => '$name: ${when[0].toLowerCase()}${when.substring(1)}';
  String get holidayTodayOnly => 'Public holiday today';
  String get holidayNoTrip => 'No work or school trip today.';
  String longWeekend(int days) => 'Long weekend of $days days';
  String get busesOnSundayTimes => 'Buses run at Sunday times';
  String busesOnSundayTimesSub(String days) => 'First and last bus as on a Sunday, $days';
  String get trainsOwnTimes => 'Trains have their own times for the day';
  String get trainsOwnTimesSub => 'Your trip on Today uses the timetable of that date.';
  String roadsClosed(String? from, String? to) => switch ((from, to)) {
        (final a?, final b?) => 'Roads closed $a to $b',
        (final a?, null) => 'Roads closed from $a',
        (null, final b?) => 'Roads closed until $b',
        _ => 'Roads closed',
      };
  String ridesLater({required bool trains, required bool sure}) => trains
      ? (sure ? 'Trains and some buses run later' : 'Trains run later, some buses may too')
      : (sure ? 'Some buses run later' : 'Some buses may run later');
  String get checkOperator => 'Check yours on the official pages';
  String get notAllBuses => 'Not all buses. Check yours on the official pages.';
  String get timeToCome => 'Time to be announced';
  String get whatsOn => "What's on";
  String get stationsHead => 'Stations';
  String get lastRidesHead => 'Last trains and buses';
  String get officialPages => 'Official pages';
  String get specialHide => 'Hide this card';
  String get specialMore => 'More about this day';
  String get specialMoreClosures => 'Closures, last rides and links';
  String specialChecked(DateTime d) =>
      'Checked on ${d.day} ${monthShort[d.month - 1]} ${d.year}. Plans can change: follow the signs and staff there.';
  String holidayTitle(String name) => 'Happy $name · no commute today';
  String get holidayEnjoy => 'Enjoy the day off.';
  String eventNearby(String name, String distance) => '$name · $distance';
  String get studentCare => 'Student care';
  String get familyServices => 'Family services';
  String get ewastePoints => 'E-waste drop-off';
  String get reuseChannels => 'Donate, resell or repair';
  String get recyclingNote => 'Blue recycling bins are at every HDB block and collected by your public waste collector; collection days are not published as open data.';
  String get weekendTitle => 'Weekend near home';
  String get attractions => 'Attractions';
  String get museums => 'Museums';
  String get bbqPits => 'BBQ pits';
  String get pcnAccess => 'Park connector access';
  String get foodTitle => 'Food';
  String get parkingTitle => 'Parking';
  String get hdbCarparks => 'HDB car parks';
  String get hawkerClosures => 'Hawker closures in the next 30 days';
  String hawkerClosed(String name, String from, String to) => '$name · $from to $to';
  String showAll(int n) => 'Show all ($n)';
  String showAllBuses(int n) => 'Show all $n buses';
  String get showFewer => 'Show fewer';
  String get wheelchairBus => '♿ Wheelchair';
  String deckLabel(String type) => switch (type) {
        'SD' => 'Single deck',
        'DD' => 'Double deck',
        'BD' => 'Bendy bus',
        _ => '',
      };
  /// Load, wheelchair access and bus type in one line, e.g. "Seats · ♿ Wheelchair · Single deck".
  /// Live position of a coming bus, e.g. "Now near Blk 201 · 3 stops away".
  String busWhereLine(BusWhere w) => switch (w.stopsAway) {
        0 => 'At your stop now',
        // No-break spaces keep "3 stops away" together, so "away" never sits alone on a line.
        1 => 'Now near ${w.near!.name} · 1\u00A0stop\u00A0away',
        final int n => 'Now near ${w.near!.name} · $n\u00A0stops\u00A0away',
        null => 'Now ${w.metres >= 1000 ? '${(w.metres / 1000).toStringAsFixed(1)}\u00A0km' : '${(w.metres / 50).round() * 50}\u00A0m'}\u00A0away',
      };
  String get busScheduled => 'Timetable estimate, no live GPS';

  /// The live line under a bus arrival: where it is, or that the time is only the timetable.
  String? busLive(BusEta e, BusWhere? w) => !e.monitored ? busScheduled : w == null ? null : busWhereLine(w);
  /// Wheelchair access and bus type, e.g. "♿ Wheelchair · Double deck" (load is shown as a meter).
  String busExtras(BusEta e) => [if (e.wheelchair) wheelchairBus, deckLabel(e.deck)].where((x) => x.isNotEmpty).join(' · ');
  String get tapBusHint => 'Tap a bus to see where it is';
  String get whereBusTitle => "Where's my bus?";
  String whereBusTo(String place, String time) => place.isEmpty ? 'Updated $time' : 'To $place · updated $time';
  String nextBusChip(int min) => min == 0 ? 'Next · Arr' : 'Next · $min min';
  String thenBusChip(int min) => 'Then · $min min';
  String get passedTag => 'passed';
  String get busHereTag => 'bus here';
  /// The bus between two stops in "Where's my bus?", e.g. "On the way · 1.5 km from your stop".
  String busOnTheWay(double metres) =>
      'On the way · ${metres >= 1000 ? '${(metres / 1000).toStringAsFixed(1)}\u00A0km' : '${(metres / 50).round() * 50}\u00A0m'} from your\u00A0stop';
  String stopsTag(int n) => n == 1 ? '1 stop' : '$n stops';
  String youTag(int min) => min == 0 ? 'YOU · Arr' : 'YOU · $min min';
  String get noBusPosition => 'Timetable estimate, no live GPS. The bus is not shown on the route.';
  String get busOffRoute => 'This bus is not near its usual route right now. Open in Maps shows where it is.';
  String get busGone => 'This bus is no longer listed at your stop.';
  String busInfo(BusEta e) =>
      [loadLabel(e.load), if (e.wheelchair) wheelchairBus, deckLabel(e.deck)].where((x) => x.isNotEmpty).join(' · ');
  String toPlaces(List<String> places) => 'to ${places.join(' and ')}';
  String get aedShort => 'AED';
  String get aeShort => 'A&E';
  String get policeShort => 'Police';
  String get showLess => 'Show less';
  String get findBlock => 'Find another HDB block';
  String get homesIntro => 'Search a block to see resale prices, rent and the trip to work.';
  String get blockSearchHint => 'Block and street, e.g. 123 Bedok North';
  String get watched => 'Watched blocks';
  String get compare => 'Compare';
  String compareCount(int n) => 'Compare ($n)';
  String get addToCompare => 'Add to compare';
  String get inCompare => 'In comparison';
  String openCompare(int n) => 'Compare ($n)';
  String get watch => 'Notify me of new sales';
  String get watching => 'Notifying you';
  String get watchNote => 'You get a notification when a flat in this block is sold, with the price and flat type.';
  String get thisBlock => 'This block';
  String compareAdded(int n) => n < 3 ? 'Added. Add another block to compare' : 'Added. $n blocks to compare';
  String get addBlock => 'Add block';
  String get addAnotherBlock => 'Add another block to compare';
  String get addBlockTitle => 'Add a block to compare';
  String get recentBlocks => 'Recently viewed';
  String get noCompareYet => 'No blocks to compare yet.';
  String get open => 'Open';
  String builtIn(int y) => 'Built $y';
  String leaseLeft(int years) => '$years years lease left';
  String storeys(int n) => '$n storeys';
  String get resalePrices => 'Resale prices, last 24 months';
  String get noResale => 'No resale transactions in this block in the last 24 months.';
  String medianOf(int n) => 'median of $n sales';
  String latestSale(String month, String price) => 'Latest $month: $price';
  String townMedian(String town) => '$town median';
  String get rentTitle => 'Typical rent in this town';
  String get rentNote => 'Median monthly rent of approved HDB rentals.';
  String get perMonth => '/month';
  String get nearestMrt => 'Nearest MRT';
  String get builtLabel => 'Year built';
  String get leaseLabel => 'Lease left (years)';
  String get checkAgent => 'Check a property agent';
  String get agentHint => 'CEA registration number, e.g. R012345A';
  String get agentNotFound => 'No agent with this number in the CEA register.';
  String get agentRegistered => 'Registered with CEA';
  String get homesDisclaimer => 'Past sales, not listings. Not financial advice.';
  String get emptyWatch => 'Watch a block to get notified about new resale transactions.';
  String newSales(String block, int n) => '$n new resale transaction(s) at $block';

  // ---------------------------------------------------------------- settings / more
  String get settings => 'Settings';
  String get welcome => 'Welcome to DailyLah';
  String get welcomeTo => 'Welcome to';
  String get welcomeIntro => 'Set it up once and DailyLah tells you what matters: buses, MRT, rain and more. Everything stays on this phone.';
  String get places => 'Places';
  String get optional => 'optional';
  String pickStopNear(String place) => 'Pick the bus stop nearest to $place';
  String get pickStop => 'Pick a stop';
  String get addAnotherStop => 'Add another stop';
  String get yourLines => 'MRT/LRT lines you use';
  String get departureTimesSub => 'The Today card switches from the morning to the evening trip halfway between these times.';
  String get departureTimes => 'Usual departure times';
  String get leaveHome => 'Leave home';
  String get leaveWork => 'Leave work';
  String get notifications => 'Notifications';
  String get alertMrt => 'MRT disruption';
  String get alertMrtSub => 'On my lines, from 5\u00a0am to 10\u00a0pm or before your trip';
  String get alertRain => 'Rain before I leave';
  String get alertRainSub => 'None 10 pm–6 am except before your trip';
  String get alertRest => 'Quiet after a night shift';
  String get alertRestSub =>
      'For 8 hours, from 1 hour after you leave work. Heat, haze, lightning, MRT and rain alerts wait too. Alerts about your next trip still come.';
  String get alertHawker => 'Hawker closed';
  String get alertHawkerSub => 'A favourite, tomorrow';
  String get alertDengue => 'New dengue cluster';
  String get alertNearSub => 'Near home or school';
  String get alertHeat => 'Heat, lightning or haze';
  String get alertHomes => 'New resale sales';
  String get alertHomesSub => 'At watched blocks';
  String get alertLunch => 'Lunch suggestion';
  String get alertLunchSub => 'An open hawker centre near work or school, on the days you go';
  String get lunchTime => 'Lunch time';
  String get lunchTimeHelp => 'When to suggest lunch';
  String get extras => 'Extras';
  String get showPrayer => 'Show prayer times';
  String get showPrayerSub => 'MUIS daily prayer times in Nearby';
  String get pickHomeFirst => 'Set your home address first.';
  String get familyShare => 'Share with family';
  String get familyShareSub => 'Copy to another phone';
  String get familyShareIntro => 'Send this code to someone in your family who has DailyLah. Pick what to include; '
      'they choose what to take, and nothing they saved is replaced unless they say so. No account or server involved.';
  String get shareInclude => 'Include';
  String get shareLinesTimes => 'MRT lines and times';
  String get shareHawkers => 'Favourite hawkers';
  String get shareNothing => 'Pick at least one thing to share.';
  String get importWhat => 'What to import';
  String replacesYours(String place) => 'Replaces your $place';
  String get importSelected => 'Import selected';
  String hawkersCount(int n) => n == 1 ? '1 hawker centre' : '$n hawker centres';
  String get shareApp => 'Share DailyLah';
  String get shareAppSub => 'Tell a friend about the app';
  String shareAppText(String playUrl) => 'DailyLah: buses, MRT, weather and your HDB block for every day in Singapore. '
      'Free, no account.\n\nGet it on Google Play: $playUrl\nMore: https://dailylah.sg';
  String get rateApp => 'Rate DailyLah';
  String get rateAppSub => 'A review on Google Play helps others find it';
  String get copyCode => 'Copy code';
  String get website => 'Website';
  String get shareCode => 'Share code';
  String get codeCopied => 'Code copied';
  String get importCode => 'Import from a family member';
  String get pasteCode => 'Paste the code here';
  String get importDone => 'Imported';
  String get importInvalid => 'This code is not a DailyLah share code.';
  String get about => 'About DailyLah';
  String get aboutSub => 'Privacy, terms and data sources';

  // appearance
  String get appearance => 'Appearance';
  String get appearanceAsk => 'How should DailyLah look?';
  String appearanceName(String theme) => switch (theme) {
        'light' => 'Light',
        'dark' => 'Dark',
        _ => 'Follow my phone',
      };
  String appearanceHint(String theme) => switch (theme) {
        'light' => 'Always light',
        'dark' => 'Always dark, easier on the eyes at night',
        _ => 'Light or dark, the same as your phone',
      };

  // home screen widget (more labels live in android/app/src/main/res/values/strings.xml)
  String get widgetMorning => 'Morning';
  String get widgetEvening => 'Evening';
  String get widgetMrtOk => 'MRT running normally';
  String widgetMrtBad(String lines) => '$lines disrupted';
  String widgetTripTo(String place, String time) => 'To $place · usual $time';
  String widgetTripHome(String time) => 'Home · usual $time';
  String widgetLeaveBy(String service, String time) => 'Bus $service · leave by $time';
  String widgetMore(int n) => '+$n more';

  // what's new (keep in sync with docs/store/whatsnew/whatsnew-en-US, checked by a test)
  String whatsNewTitle(String v) => "What's new in $v";
  String get whatsNewClose => 'Close';
  List<String> get whatsNewNotes => const [
        'Public holidays get a card on Today from the day before: the dates, a long weekend and which bus times apply.',
        'On big days it also lists events, road closures and official pages when they are confirmed.',
        'On nights with later buses, the last bus is no longer said to be gone.',
      ];

  // about
  String version(String v) => 'Version $v · Tursina Labs';
  String get versionTitle => 'Version';
  String get copyVersion => 'Copy version';
  String get versionCopied => 'Version copied';
  String aboutSubWith(String v) => 'Version $v · privacy, terms and data sources';
  String get aboutIntro => 'A daily companion for life in Singapore. No account, no ads. Your places and settings stay on this phone.';
  String get privacyPolicy => 'Privacy policy';
  String get termsOfService => 'Terms of service';
  String get contactUs => 'Contact us';
  String get dataSources => 'Data sources';
  String get sourceLta => 'LTA DataMall';
  String get sourceLtaSub => 'Bus arrivals, train alerts, car parks, taxis, EV chargers and bicycle parking';
  String get sourceDataGov => 'data.gov.sg';
  String get sourceDataGovSub => 'Weather and haze, hawker centres, HDB blocks, prices and rents, prayer times, estate agents, schools, parks, libraries, clinics, AEDs, public holidays and more, from:';
  /// The agencies whose data.gov.sg datasets the app uses, as named in the terms (docs/legal/terms.md, section 5).
  List<String> get dataAgencies =>
      const ['NEA', 'HDB', 'CEA', 'MUIS', 'NParks', 'NLB', 'SportSG', 'PA', 'MOE', 'SCDF', 'MOH', 'MOM', 'ECDA'];
  String get sourceMuslimSg => 'Muslim.sg';
  String get sourceMuslimSgSub => 'Halal places, refreshed daily. DailyLah is not affiliated with MUIS.';
  String get sourceOsm => 'OpenStreetMap via Geoapify';
  String get sourceOsmSub => 'Place names and public toilets (with NParks and NEA hawker centres). © OpenStreetMap contributors (ODbL)';
  String get sourceUra => 'URA';
  String get sourceUraSub => 'Private home sale prices and rents, from the Urban Redevelopment Authority.';
  String get sourceOneMap => 'OneMap (SLA)';
  String get sourceOneMapSub => 'Address search, maps, commute times, and works and services near home. $oneMapCredit';
  String get sourceEventfinda => 'Eventfinda';
  String get sourceEventfindaSub => 'Weekend events near home.';
  String get estimatesNote => 'Bus times, crowd levels, forecasts and prices are estimates.';
  String get openDataLicence => 'Singapore Open Data Licence';
  String get opensWebsite => 'Opens in your browser';
  String get independent => 'DailyLah is an independent app and is not affiliated with LTA, NEA, HDB or the Singapore government.';
  String get openSourceLicences => 'Open-source licences';
  String cannotOpen(String url) => 'Cannot open $url';
  String get yourSetup => 'Your setup';
  String get editSetup => 'Places, lines and times';
  String get alertsAndExtras => 'Alerts and extras';
  String get alertsTitle => 'Alerts';
  String get alertsTrips => 'Your trips';
  String get alertsAround => 'Around you';
  String get alertsWeek => 'Home and week';
  String get alertsHowOften => 'How often';
  String get extrasNearby => 'Near you';
  String get extrasTrips => 'Trips and costs';
  String alertsOn(int on, int all) => '$on of $all on';
  String get theApp => 'The app';
  String get systemLanguage => 'Phone default';

  // address
  String get address => 'Address';
  String get setAddress => 'Set address';
  String get changeAddress => 'Change address';
  String addressFor(String place) => 'Address of $place';
  String get addressHint => 'Postal code, block and street, or building';
  String get useMyLocation => 'Use my current location';
  String get myLocation => 'My location';
  String get noAddressFound => 'No address found.';
  String get noAddressTips =>
      'Search finds addresses and buildings, not shop or restaurant names. Try the building name or the postal code, '
      'or open the place in Google Maps, tap Share and pick DailyLah.';
  String get sharedPlace => 'Shared place';
  String sharedNoAddress(String? name) => name == null
      ? 'No address came with what you shared. Type its postal code.'
      : 'No address came with $name. Type its postal code or building.';
  String sharedNotFound(String postal) => 'Postal code $postal was not found. Search for the address instead.';
  String get findingShared => 'Finding the shared place…';
  String get addressPrivacy => 'Search uses OneMap (Singapore Land Authority). Your saved address stays on this phone.';
  String get placeHint => 'Place name, postal code or address';
  String get noPlaceTips =>
      'Try the postal code or the building name, or open the place in Google Maps, tap Share and pick DailyLah.';
  String get placesAttribution => 'Powered by Geoapify · © OpenStreetMap contributors';
  String get placePrivacy =>
      'Place names are searched with Geoapify, addresses with OneMap (Singapore Land Authority). '
      'Your places stay on this phone.';
  String get busStopsHere => 'Bus stops';
  String get stopsAutoPicked => 'Nearest stops picked for you. Change them any time.';
  String get pickAddressFirst => 'Set your home address first.';
  String get bundlesLoading => 'Downloading local data. Pull down or reopen the app in a moment.';
  String get blockNotInData => 'This address is not in the HDB block data yet.';

  // custom places and "anywhere"
  String get otherPlaces => 'Other places';
  String get otherPlacesHint => "Save places you visit often, like your parents' home, the gym or your mosque.";
  String get addPlace => 'Add a place';
  String get placeName => 'Name';
  String get placeNameHint => "e.g. Mum's house, Gym";
  String get rename => 'Rename';
  String get hereNow => 'Current location';

  // ---------------------------------------------------------------- nearby (out and about)
  String get nearbyChoosePlace => 'Choose a place';
  String get nearbyWhere => 'Nearby where?';
  String get nearbyChangePlace => 'Change place';
  String get nearbySearchPlace => 'Search for a place';
  String taxiNearLine(int n, String? stand) =>
      '${n == 1 ? '1 free taxi' : '$n free taxis'} within 500 m${stand == null ? '' : ' · stand $stand'}';
  String get nearbySubtitle => 'What you need around you right now.';
  String get nearbyPickPrompt => 'Use your location to see buses, food, parking and help around you.';
  String get busesNearHere => 'Buses near here';
  String get noStopsNear => 'No bus stops within 500 m.';
  String get eat => 'Eat';
  String get orderIn => 'Order in';
  String orderInWhy(OrderInReason r) => switch (r) {
        OrderInReason.rain => 'Raining nearby. Order in instead?',
        OrderInReason.haze => 'The air is unhealthy. Order in instead?',
        OrderInReason.hawkerClosed => 'The nearest hawker is closed today. Order in instead?',
      };
  String parkTimeLine(ParkTime p) => switch (p) {
        ParkTime.lightning => 'Lightning nearby. Stay under cover for now.',
        ParkTime.rain => 'Raining near home. Better later.',
        ParkTime.haze => 'The air is unhealthy. Keep it short, or go indoors.',
        ParkTime.heat => 'High heat now. Go before 10 am or after 5 pm.',
        ParkTime.uv => 'UV is very high. Pick shade, bring a hat and water.',
        ParkTime.showers => 'Showers expected today. Bring an umbrella.',
        ParkTime.good => 'Good time for a park or walk.',
        ParkTime.goodNight => 'Clear tonight. Fine for an evening walk or BBQ, keep to lit paths.',
      };
  String get facilities => 'Facilities';
  String get orderInNote => 'Opens the app on your phone. DailyLah does not take orders.';
  String get parkNearby => 'Parking nearby';
  String get taxiNearby => 'Taxi';
  String get helpNearby => 'Help nearby';
  String get halalNearby => 'Halal food nearby';
  String nearbySection(String k) => switch (k) {
        'bus' => 'Bus',
        'eat' => 'Eat',
        'green' => 'Parks',
        'park' => 'Parking',
        'taxi' => 'Taxi',
        'prayer' => 'Prayer',
        'help' => 'Help',
        'toilet' => 'Toilets',
        _ => k,
      };
  String get searchPlace => 'Search';
  String maxPlaces(int n) => 'You can save up to $n places.';

  // stop picker
  String get stopSearchHint => 'Stop name, road or 5-digit code';
  String get nearestStops => 'Nearest stops to my location';
  String get locationUpdated => 'Location updated';
  String get locationDenied => 'Location permission denied. Search by name instead.';
  String get locationUnavailable => 'Location not available. Search by name instead.';
  String get stopsUnavailable => 'Stop list not available yet. Try again later.';
  String get checkBuses => 'Check buses';
  String stopCode(String code) => 'Stop $code';

  // notifications (background)
  String get channelName => 'DailyLah alerts';
  String get channelDesc => 'MRT disruptions, rain, hawker closures, dengue and heat';
  String get checkAlternatives => 'Check alternative routes.';
  String get hawkerTomorrowTitle => 'Hawker closed tomorrow';
  String get lunchTitle => 'Lunch time';
  String lunchBody(String place, String name, String dist) =>
      'Near $place: $name, $dist, open today. Tap to see what is near you now.';
  String get lunchBodyNone => 'Tap to see where to eat near you now.';
  String lunchPill(String name, String dist) => '$name, $dist';
  String get lunchStarredPill => 'Your favourite';
  String get lunchRainPill => 'Rain expected';
  /// Today at lunch time: inside the greeting at work or school, or a card of its own.
  String lunchNear(String name, String dist) => 'Lunch? $name is $dist away and open today.';
  String get lunchCardTitle => 'Lunch time';
  String get lunchCardSub => 'See where to eat near you now.';
  String get lunchWhereToEat => 'Where to eat';
  String get dengueTitle => 'Dengue cluster nearby';
  String get heatTitle => 'Heat and lightning';

  // ---------------------------------------------------------------- where to live
  String wtlRankedFor(String area, PlaceKind kind, double km) {
    final place = kind == PlaceKind.school ? 'school' : 'work';
    return km < 0.5
        ? 'The office area where your $place is.'
        : 'The office area nearest your $place (${km.toStringAsFixed(1)} km).';
  }
  String get wtlPickedArea => 'The office area you picked.';
  String get wtlPickArea => 'Pick the office area you travel to. Save your work place in setup to rank for it.';
  String get wtlFarArea => 'Your saved place is not near one of the six office areas. Pick the one you travel to.';
  String get wtlOfficeArea => 'Office area';
  String get wtlIWantTo => 'I want to';
  String get wtlRent => 'Rent';
  String get wtlBuy => 'Buy resale';
  String get wtlFlatType => 'Flat type';
  String wtlBudgetLabel(WtlMode mode) => mode == WtlMode.buy ? r'Max price ($)' : r'Max rent per month ($)';
  String get wtlAny => 'Any';
  String get wtlTravelTime => 'Travel time';
  String get wtlAnyTime => 'Any time';
  String wtlUpTo(int m) => 'Up to $m min';
  /// One spelling for every flat type, whatever the source writes ("3 ROOM", "3-ROOM"): "3-room",
  /// "Executive", "Multi-generation".
  String wtlFlatName(String flat) => switch (flat.trim().toUpperCase().replaceAll(' ', '-')) {
        'EXECUTIVE' => 'Executive',
        'MULTI-GENERATION' => 'Multi-generation',
        final f => f.toLowerCase(),
      };
  String wtlToArea(String area) => 'To $area';
  String wtlModeName(WtlMode mode) => mode == WtlMode.buy ? 'Buy resale' : 'Rent';
  String get wtlRentOnly => 'rent only';
  String get rentInTown => 'Rent in town';
  String get resaleMedian => 'Resale median';
  String get cmpBusStops => 'Bus stops ≤ 400 m';
  String get cmpHawkers => 'Hawkers ≤ 1 km';
  String get cmpPrimary => 'Primary schools ≤ 1 km';
  String get cmpParks => 'Parks ≤ 1 km';
  String get cmpDengue => 'Dengue clusters ≤ 1 km';
  String leaseEnds(int year) => 'ends $year';
  String get perMonthShort => '/mo';

  // One line at the foot of the block page and the comparison; the rest is in "About this data".
  String dataFooter(String updated) => 'Indicative only, not advice.${updated.isEmpty ? '' : ' Updated $updated.'}';
  String get aboutData => 'About this data';
  String get seeDataSources => 'See data sources';
  String get aboutDataMethod => 'How the numbers are made';
  String get aboutDataMethodText => 'Resale prices are medians of the last 24 months of sales. Town rents are '
      'quarterly medians, each shown with its own quarter. Commutes are planned weekday 08:30 trips by MRT and '
      "bus from the town's MRT station, so the trip from a block itself can differ. A month is 22 working days "
      'there and back, at the adult card fare; all-in is rent plus those fares.';
  String get aboutDataListings => 'Past transactions, not listings';
  String get aboutDataListingsText => 'These are past transactions and approved rentals from public data, not '
      'flats for sale or rent now. Indicative only, not financial advice.';
  String get checkEligibility => 'Check eligibility on hdb.gov.sg';
  String get wtlCommuteTitle => 'Commute and all-in cost';
  String wtlTownsTitle(String area) => 'Towns by trip to $area';
  String wtlTownsSub(String flat, WtlMode mode) =>
      'Weekday 08:30 by MRT and bus, ${wtlFlatName(flat)} ${mode == WtlMode.buy ? 'resale' : 'rent'}';
  String get wtlSortBy => 'Sort by';
  String get wtlSortTime => 'Time';
  String get wtlSortPrice => 'Price';
  String get wtlYourTown => "This block's town";
  String wtlFromStation(String station) => 'from $station MRT';
  String get wtlNotInData => 'No commute data for this town yet.';
  String get wtlPerTrip => 'a trip, adult card';
  String get wtlAllInLabel => 'all-in a month, rent + fares · estimate';
  String get wtlFaresLabel => 'fares a month · estimate';
  String get wtlHoursLabel => 'on the road a month · estimate';
  String wtlHours(int h) => '$h h';
  String wtlFits(int n) => 'Fits your choices ($n)';
  String wtlNoPriceGroup(String flat, int n) => 'No ${wtlFlatName(flat)} price data ($n)';
  String wtlOutside(int n) => 'Outside your choices ($n)';
  String get wtlNothingFits => 'Alamak, nothing fits. Try a bigger budget or longer travel time.';
  String wtlShowAll(int n) => 'Show all $n';
  String get wtlFastest => 'Fastest';
  String get wtlBestValue => 'Best value';
  String get wtlHere => 'Here';

  /// "2026-Q3" -> "Q3 2026".
  String wtlQuarter(String q) {
    final m = RegExp(r'^(\d{4})-Q([1-4])$').firstMatch(q);
    return m == null ? '' : 'Q${m[2]} ${m[1]}';
  }

  String wtlShortPrice(WtlMode mode, QuarterMedian? p) =>
      p == null ? 'No data' : (mode == WtlMode.buy ? sgd(p.median) : '${sgd(p.median)}/mo');
  String wtlTransfers(int n) => n == 0 ? 'no transfer' : (n == 1 ? '1 transfer' : '$n transfers');
  String wtlRoute(WtlRow r) {
    final c = r.commute;
    if (c == null) return 'No route data';
    if (c.sameArea) return 'In this area (${r.town.station} MRT)';
    return 'From ${r.town.station} MRT, ${wtlTransfers(c.transfers ?? 0)}';
  }

  String wtlPriceDetail(WtlChoice c, QuarterMedian? p) {
    final what = '${wtlFlatName(c.flat)} median ${c.mode == WtlMode.buy ? 'resale price' : 'rent'}';
    return p == null ? '$what: not enough data' : '$what, ${wtlQuarter(p.quarter)}';
  }
  String wtlTransfersValue(int n) => n == 0 ? 'No transfer' : (n == 1 ? '1 transfer' : '$n transfers');
  String get wtlTransfersCaption => 'on the way';
  String wtlAllInParts(String rent, String fares) => '$rent rent + $fares fares';

  /// "≈ S$3,535/mo all-in with fares, 26 h on the road a month (estimate)", or the known parts.
  String wtlAllIn(({int? fares, int hours, int? total, bool same})? m) {
    if (m == null) return '';
    if (m.same) return 'In this area: no commute to pay for (estimate)';
    final parts = [
      if (m.total != null)
        '≈ ${sgd(m.total!)}/mo all-in with fares'
      else if (m.fares != null)
        '≈ ${sgd(m.fares!)}/mo in fares',
      '${m.hours} h on the road a month',
    ];
    return '${parts.join(', ')} (estimate)';
  }

  String wtlReason(WtlReason? r, int? max) => switch (r) {
        WtlReason.far => 'Over $max min',
        WtlReason.budget => 'Over your budget',
        WtlReason.route => 'No route data',
        null => '',
      };
  String wtlMoreAbout(String town) => 'More about $town';
  String wtlLine(WtlLineKey k, String area, WtlChoice c) => switch (k) {
        WtlLineKey.time => 'Time to $area',
        WtlLineKey.transfers => 'Transfers',
        WtlLineKey.fare => 'Fare per trip (adult card)',
        WtlLineKey.price => c.mode == WtlMode.buy
            ? '${_cap(wtlFlatName(c.flat))} median resale price'
            : '${_cap(wtlFlatName(c.flat))} median rent',
        WtlLineKey.allIn => 'All-in a month (rent + fares)',
        WtlLineKey.faresMonth => 'Fares a month',
        WtlLineKey.hours => 'On the road a month',
      };
  static String _cap(String x) => x.isEmpty ? x : '${x[0].toUpperCase()}${x.substring(1)}';
  String wtlCell(WtlLineKey k, WtlCell cell, WtlMode mode) => switch (cell.kind) {
        WtlCellKind.inArea => 'In this area',
        WtlCellKind.inAreaRent => '≈ ${sgd(cell.shown!)}',
        WtlCellKind.noRoute => k == WtlLineKey.time ? 'No route data' : '–',
        WtlCellKind.unknown => switch (k) {
            WtlLineKey.fare => 'Not known',
            WtlLineKey.price => 'Not enough data',
            _ => '–',
          },
        WtlCellKind.value => switch (k) {
            WtlLineKey.time => '${cell.shown} min',
            WtlLineKey.transfers => cell.shown == 0 ? 'No transfer' : (cell.shown == 1 ? '1 transfer' : '${cell.shown} transfers'),
            WtlLineKey.fare => 'S\$${(cell.shown! / 100).toStringAsFixed(2)}',
            WtlLineKey.price => '${mode == WtlMode.buy ? sgd(cell.shown!) : '${sgd(cell.shown!)}/mo'}\n'
                '${wtlQuarter(cell.quarter ?? '')}',
            WtlLineKey.allIn || WtlLineKey.faresMonth => '≈ ${sgd(cell.shown!)}',
            WtlLineKey.hours => '${cell.shown} h',
          },
      };
  String get wtlBest => 'Best';
  String get wtlNoData => 'The town data has not loaded yet. Check your connection and try again.';

  // alert notifications (pills and wording of the custom layout)
  String placeNear(String kind) => switch (kind) {
        'home' => 'home',
        'work' => 'your office',
        'school' => 'school',
        _ => 'you',
      };
  String get rainNoteTitle => 'Rain before you leave.';
  String rainNoteBody(String near, String area, String forecast) =>
      'Rain near $near ($area): $forecast. Bring an umbrella.';
  String rainPill(String place) => '☂ Rain near $place';
  String forecastPill(String window) => 'Forecast $window';
  String hazeNoteTitle(String level) => 'Haze: $level';
  String psiPill(int psi, String level) => 'PSI $psi $level';
  String pm25Pill(int pm25, String level) => 'PM2.5 $pm25 $level';
  String leaveInPill(int minutes) => 'Leave in $minutes min';
  String get leaveNowPill => 'Leave now';
  String usuallyPill(int minutes) => 'Usually $minutes min';
  String get disruptedPill => 'Disrupted';
  String get wakeNextPill => 'Your stop is next';
  String get wakePassedPill => 'May have passed';
  String get closedTomorrowPill => 'Closed tomorrow';
  String openPill(String name, String dist) => 'Open: $name, $dist';
  String get heatNoteTitle => 'Heat stress high.';
  String heatNoteBody(String place) => 'Near $place. Bring water and take the sheltered way.';
  String heatPill(String level) => 'Heat stress $level';
  String uvPill(int uv) => 'UV $uv';
  String weekCostPill(String money) => '≈ $money this week';
  String alertName(NoteKind kind) => switch (kind) {
        NoteKind.mrt => alertMrt,
        NoteKind.rain => alertRain,
        NoteKind.leave => alertLeave,
        NoteKind.heat => alertHeat,
        NoteKind.dengue => alertDengue,
        NoteKind.homes => alertHomes,
        NoteKind.hawker => alertHawker,
        NoteKind.digest => alertDigest,
        NoteKind.lunch => alertLunch,
        NoteKind.bus => alertBus,
      };
  String alertSub(NoteKind kind) => switch (kind) {
        NoteKind.mrt => alertMrtSub,
        NoteKind.rain => alertRainSub,
        NoteKind.leave => alertLeaveSub,
        NoteKind.heat || NoteKind.dengue => alertNearSub,
        NoteKind.homes => alertHomesSub,
        NoteKind.hawker => alertHawkerSub,
        NoteKind.digest => alertDigestSub,
        NoteKind.lunch => alertLunchSub,
        NoteKind.bus => alertBusSub,
      };
  String get alertOffButton => "Don't show this again";
  String alertOffDone(String name) => '$name: off. Switch it on again in More > Alerts.';
  String alertOffExample(String name) => 'Only an example. On a real alert this switches off: $name.';
  String alertLimit(int n) => n <= 0 ? 'No daily limit' : 'At most $n ${n == 1 ? 'alert' : 'alerts'} a day';
  String get alertLimitTitle => 'Daily limit';
  String alertLimitDetail(int n) => n <= 0 ? 'None' : '$n a day';
  String alertLimitShort(int n) => n <= 0 ? 'no daily limit' : 'at most $n a day';
  String get alertLimitSub => 'MRT disruptions, When to leave and Bus arriving always come';
  String get alertLimitAsk => 'How many alerts a day?';
  String get alertExample => 'Show me an example';
  String exampleTitle(String title) => 'Example: $title';
  String get alertExampleOff => 'Allow notifications to see the examples';
  String stopsToGoPill(int n) => n == 1 ? '1 stop to go' : '$n stops to go';
  String get parkUpPill => 'Time is up';
  String nearPill(String place) => 'Near $place';
  String get lightningNoteTitle => 'Lightning nearby.';
  String lightningNoteBody(String place) => 'Near $place. Stay indoors.';
  String get lightningPill => '⚡ Lightning nearby';
  String get stayIndoorsPill => 'Stay indoors';
  String newSalesPill(int n) => n == 1 ? '1 new sale' : '$n new sales';
  String get holidayPill => 'Public holiday';
  // sample values for "Show me an example"
  String get sampleDengue => 'Tampines St 11';
  String get sampleBlock => 'Blk 156 Tampines St 12';
  String get sampleHolidayTitle => 'Happy Deepavali';
  String get sampleHolidayBody => 'No commute today. Partly cloudy near home.';
  String get sampleStation => 'Raffles Place';
  String get sampleMrtDetail => 'No train service between Bugis and Lavender. Free bridging buses are running.';
  String get sampleStop => 'Opp Blk 123';
  String get sampleHawker => 'Maxwell Food Centre';
  String get sampleHawkerAlt => 'Amoy Street Food Centre';
  List<String> get sampleDigest => const [
        'Maxwell Food Centre is closed Mon to Wed for cleaning',
        'Lift upgrading starts at your block',
        'Public holiday on Friday',
      ];
}

/// Joins the last two words with a no-break space, so a line never ends with one word alone
/// ("away", "6") when the text wraps.
String noOrphan(String text) {
  final i = text.trimRight().lastIndexOf(' ');
  return i <= 0 ? text : '${text.substring(0, i)}\u00A0${text.substring(i + 1)}';
}
