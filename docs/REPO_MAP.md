# Repo map

Made by `scripts/repo_map.py`; do not edit by hand. Run `python3 scripts/repo_map.py`
after adding, moving, renaming or removing a file, a public class or function, a provider
or an endpoint. CI (`docs` workflow) fails when this file is out of date. What each
feature does and why: `app/CLAUDE.md` (Feature map) and `backend/CLAUDE.md`.

## App: `app/lib` (52 files)

### `lib/api.dart`
- Types: `DailyLahApi`, `OneMapApi`, `PlacesApi`, `BundleRepository`, `BusStopRepository`, `MapsLinks`

### `lib/background.dart`
- Functions: `initNotifications`, `showNote`, `showOngoingNote`, `showExampleAlerts`, `requestNotificationPermission`, `registerBackgroundWork`, `callbackDispatcher`, `runChecks`, `wayMinutesFor`, `updateWidget`, `resetWidgetCache`

### `lib/bus_watch.dart`
- Types: `BusWatchState`, `BusWatchNotifier`
- Providers: 1 (listed below)

### `lib/data.dart`
- Types: `Closure`, `Hawker`, `DengueCluster`, `Poi`, `PoiKind (enum)`, `PoiSet`, `Carpark`, `HdbBlock`, `ResaleStat`, `ResaleData`, `RentData`, `PrayerTimes`, `EPoint`, `EvPlug`, `EvSite`, `EvLive`, `EmergencyKind (enum)`, `EmergencySet`, `MrtStation`, `StationExit (typedef)`, `Project`, `AroundSet`, `PrivateProject`, `PublicEvent`, `QuarterMedian`, `TownCommute`, `WtlArea`, `WtlTown`, `WhereToLive`, `ToiletKind (enum)`, `Toilet`
- Functions: `expandPlaceName`, `capitalizeWord`, `cleanPlaceName`, `cleanDetail`, `isTemporarilyClosed`

### `lib/export.dart`
- Types: `ShareCsv (typedef)`
- Functions: `clearExports`
- Providers: 1 (listed below)

### `lib/l10n.dart`
- Types: `AirLevel (enum)`, `OrderInReason (enum)`, `ParkTime (enum)`, `TripAdvice (enum)`, `S`
- Functions: `noOrphan`

### `lib/last_ride.dart`
- Types: `RideEnds`, `BusTimes`, `TrainRun (typedef)`, `TrainTimes`, `NightRide (typedef)`, `NightWay`, `NightState (enum)`
- Functions: `lastRideSoon`, `busNightWay`, `trainNightWay`, `nightState`

### `lib/logic.dart`
- Types: `AreaForecast`, `LiveGap (enum)`, `LiveAge (typedef)`, `WakeEvent (enum)`, `LineStatus`, `CardKind (enum)`, `DayEnds (typedef)`, `Visit (typedef)`, `WayMinutes (typedef)`, `TripEnd (typedef)`, `DueTrip (typedef)`, `BlockScore`, `ShareChoice`, `ShareImport`, `AlertKind (enum)`, `TodayAlert`, `AirQuality`, `BusRoutes`, `DirectRide`, `BusStrip`, `ParkingLot`, `ExtraSpot`, `TripExtras`, `NavTool (enum)`, `StepAction (enum)`, `TripStops`, `StopChoice`, `LegLive`, `MrtPlan`, `MrtRide`, `ToiletStop`, `FeederBus`, `MrtChoice`, `CrowdSlot (typedef)`, `LiftNotice`, `MrtRideLeg (typedef)`, `FoodKind (enum)`, `LunchPick`, `LeaveBy`, `StopPlan (typedef)`, `TripLeave (typedef)`, `TodayTripSlot (enum)`, `BusWatchEvent (enum)`, `BusTrack`, `BusWatchResult (typedef)`, `TripBoardRow (typedef)`, `EarlyTip (typedef)`, `HistoryKind (enum)`, `HistoryEntry`, `HistoryPeriod (enum)`, `ExportRange (enum)`, `HistorySummary`, `SpendBar`, `SpendInsight`, `MealNudge`, `Holiday`, `SchoolHoliday`, `DaysOff`, `SharedPlace`, `WtlMode (enum)`, `WtlChoice`, `WtlGroup (enum)`, `WtlReason (enum)`, `WtlRow`, `WtlLineKey (enum)`, `WtlCellKind (enum)`, `WtlCell`, `WtlLine`, `TownRent (typedef)`, `WtlSort (enum)`
- Functions: `distanceMeters`, `nearestStops`, `searchStops`, `forecastNear`, `isRainyForecast`, `liveStaleSince`, `withLiveGap`, `fetchedAt`, `liveAge`, `oldestLiveAge`, `wakeEvent`, `parseBusArrival`, `lineStatuses`, `mrtAffected`, `highCrowdShare`, `shiftOn`, `shiftOf`, `nextShift`, `isOvernight`, `shiftDay`, `restsAfterShift`, `hasNightShift`, `commutePlace`, `planOn`, `pickedOn`, `planDay`, `todayPlan`, `withoutStalePlan`, `workingFromHome`, `dayStops`, `dayPlace`, `dayEnds`, `visitsOf`, `visitsToday`, `leavesLater`, `liveFrom`, `visitDue`, `noteFromPlace`, `cardFor`, `todayMoment`, `todayBackToTop`, `isCommuteDay`, `watchedLines`, `planChipKeys`, `extrasForToday`, `originFor`, `destinationFor`, `savedPlaceAt`, `restingAt`, `restingPlace`, `homeFromHere`, `arrivalLogMinutes`, `tripEndNote`, `atTripEnd`, `arrivalUsualMinutes`, `isQuietHour`, `isMrtQuietHour`, `nearestTime`, `dueTrip`, `inRainWindow`, `dayKey`, `dateOnly`, `shortDate`, `sgd`, `monthLabel`, `taxisWithin`, `heatStressNear`, `isHighHeat`, `lightningNear`, `preferIndoor`, `nextPrayerIndex`, `scoreBlock`, `searchBlocks`, `encodeShareCode`, `readShareCode`, `shareConflicts`, `applyShare`, `decodeShareCode`, `todayAlerts`, `parseOneMap`, `looksLikeAddress`, `parsePlaces`, `blockForAddress`, `isPostalCode`, `uvIndex`, `psiLevel`, `pm25Level`, `airNear`, `taxiEase`, `taxisAround`, `compass8`, `peakOnlyService`, `servicesAt`, `directRides`, `busWhere`, `busPick`, `busStrip`, `tripRides`, `usableStops`, `destinationStops`, `parseParking`, `extrasCoord`, `parseTripExtras`, `localTripExtras`, `distanceToSegment`, `stepAfter`, `remainingMinutes`, `nextRideIndex`, `mrtRunEnd`, `navGetOffDue`, `navRideOver`, `stepAction`, `stepLabel`, `choiceMinutes`, `stopChoices`, `tripStops`, `fixGoodEnough`, `withoutWebAddress`, `shortPlaceName`, `routeMetres`, `walkIsDefault`, `defaultTripMode`, `plannedModeKey`, `tripModes`, `modeMinutes`, `busDoorToDoor`, `legLive`, `busNotFaster`, `lineOfCode`, `mrtPlan`, `mrtTracks`, `mrtPlanBetween`, `mrtLeg`, `mrtRide`, `toiletRank`, `toiletsAheadBus`, `toiletsAheadMrt`, `busHopMinutes`, `routeMinutes`, `stationOnLine`, `feederBus`, `mrtDoorMinutes`, `usualMrtChoice`, `lineMrtChoice`, `pickedMrtChoice`, `mrtChoices`, `stationCrowd`, `crowdAhead`, `parseLifts`, `liftsAt`, `liftStations`, `rideMinutesTo`, `rideIndexAt`, `rideEta`, `rideFixIndex`, `mrtRideLegs`, `rideLineAt`, `rideAlertDue`, `homeBlock`, `projectEnded`, `distanceToProject`, `upgradingAtHome`, `foodKindOf`, `titleCase`, `privateProjectFor`, `lunchPick`, `alertsOn`, `alertOn`, `withAlerts`, `withAlertsOff`, `underAlertLimit`, `lunchPlace`, `placeShortName`, `dayRouteKey`, `inLunchWindow`, `lunchCardDue`, `orderInReason`, `isParkNight`, `parkTime`, `transitResting`, `mrtPlanLines`, `walkMinutesTo`, `leaveBy`, `stopPlan`, `tripLeave`, `todayTripSlot`, `plannerPlace`, `busWatchStep`, `tripBoard`, `inLeaveWindow`, `stopBefore`, `wakeRadius`, `tripRouteKey`, `placeTitle`, `mrtRouteKey`, `alreadyLeft`, `tripMinutes`, `mealPlaceId`, `halalPlaceId`, `mealTimeOn`, `mealOnDay`, `mealFirstDay`, `addMeal`, `mealPriceToOffer`, `parseMealCents`, `lastMealPrice`, `parkMinutes`, `adultCardFare`, `cardFare`, `tripFareEstimate`, `earlyFare`, `stepsEarlyFare`, `earlyFareTip`, `hdbParkingCost`, `parkingEstimate`, `historyOfKinds`, `parseCents`, `historySince`, `historyEntries`, `exportEntries`, `csvField`, `historyCsv`, `historySummary`, `historySpendBars`, `historySpendInsight`, `historyPreviousCents`, `mealNudge`, `parkReminderDue`, `weeklyDigest`, `inDigestWindow`, `tripAdvice`, `clockLabel`, `sinceLabel`, `servicesToPlaces`, `schoolHolidayOn`, `isSchoolDay`, `extrasDueNow`, `shortAddress`, `daysToWeekendEnd`, `whatsNewDue`, `evPlugMatches`, `evLiveFor`, `shortForecast`, `weatherKind`, `widgetTrip`, `widgetData`, `tabForWidgetUri`, `nearbySectionForUri`, `mapsLinkIn`, `isMapsLinkHost`, `parseSharedPlace`, `mapsLinkPlace`, `wtlFlatTypes`, `wtlBudgetLimit`, `wtlChecked`, `wtlChangeMode`, `wtlAnchorPlace`, `wtlRank`, `wtlCompareIds`, `wtlToggleCompare`, `wtlTownFor`, `townRents`, `wtlSorted`, `wtlBlockLines`, `withRecentBlock`, `compareCandidates`, `crowdLevel`, `rainNote`, `hazeNote`, `leaveNote`, `visitNote`, `homeNote`, `mrtNote`, `wakeNote`, `hawkerNote`, `lunchNote`, `heatNote`, `digestNote`, `parkNote`, `dengueNote`, `lightningNote`, `homesNote`, `holidayRichNote`, `rideNextNote`, `rideDisruptedNote`, `wakeWatchNote`, `betterWayNote`, `liftNote`, `busWatchNote`, `busNearNote`, `busArrivingNote`, `rideWatchNote`, `sampleNotes`

### `lib/main.dart`
- Types: `DailyLahApp`
- Functions: `main`

### `lib/models.dart`
- Types: `PlaceKind (enum)`, `PlaceKindLabel (extension)`, `BusStop`, `TravelMode (enum)`, `PlaceWhen (enum)`, `AddressHit`, `PlaceHits`, `Place`, `Shift`, `ShiftPattern`, `DayPlanKind (enum)`, `DayPlan`, `TimeOfDayHM`, `FareCard (enum)`, `Favorites`, `BusEta`, `BusWhere`, `ParkedCar`, `EarlyFare (enum)`, `TripLog`, `ParkLog`, `MealLog`, `StepKind (enum)`, `TripStep`, `Habits`, `PillTone (enum)`, `NoteArt (enum)`, `NotePill`, `NoteKind (enum)`, `RichNote`
- Functions: `travelModeFrom`

### `lib/mrt_ride.dart`
- Types: `RideState`, `RideNotifier`
- Providers: 2 (listed below)

### `lib/notices.dart`
- Types: `ServiceMessage`, `MrtDelay`, `BusNotice`, `BusNoticeEffect (enum)`, `MrtSegment`
- Functions: `lineFromLta`, `withoutStamp`, `isResumed`, `isBusNotice`, `serviceMessages`, `linesWithoutStretch`, `resumedLines`, `linesInLastMessage`, `mrtDelays`, `busNotices`, `stationNames`, `isRun`

### `lib/providers.dart`
- Types: `FavoritesNotifier`, `HabitsNotifier`, `ExtrasQuery (typedef)`
- Functions: `noRetry`, `wayMinutesWith`, `openWayIndex`, `nowOf`, `liveGapOf`, `asyncLiveAge`
- Providers: 103 (listed below)

### `lib/share_intake.dart`
- Functions: `sharedPlaces`

### `lib/special_day.dart`
- Types: `SpecialEvent (typedef)`, `SpecialRoad (typedef)`, `SpecialStation (typedef)`, `SpecialRide (typedef)`, `SpecialLink (typedef)`, `LaterBuses`, `SpecialDay`, `LateRides`, `SpecialCard`, `SpecialIcon (enum)`, `SpecialLine (typedef)`
- Functions: `officialLink`, `holidayRuns`, `specialCards`, `specialTitle`, `specialWhen`, `specialCardLines`, `specialHasClosures`, `specialEventsDay`, `specialChecked`, `withHiddenDay`

### `lib/store.dart`
- Types: `FavoritesStore`, `HabitsStore`, `AlertsOff`, `AlertLog`, `LiveCache`

### `lib/transit.dart`
- Types: `LegKind (enum)`, `TransitLeg`, `TransitOption`, `TransitNet`, `on (extension)`, `LiftTrip (typedef)`
- Functions: `plannedRides`, `transitOptions`, `stepsOf`, `betterWay`, `rideWaitMinutes`, `withoutDisrupted`, `stationsUsed`, `liftFirst`, `waysFor`, `ridesResting`, `liftsInTheWay`, `liftTrip`

### `lib/trip_nav.dart`
- Types: `TripPlanBefore (typedef)`, `TripNavigator`
- Providers: 3 (listed below)

### `lib/ui/about.dart`
- Types: `DataSource`, `AboutDailyLahPage`
- Functions: `openPlayListing`, `appVersionLabel`, `openExternal`

### `lib/ui/address_picker.dart`
- Types: `AddressPickerPage`

### `lib/ui/app_frame.dart`
- Types: `PhoneColumn`, `ColumnPageTransitionsBuilder`, `AppFrame`, `FoldFlap`
- Functions: `frameWidth`, `isWide`

### `lib/ui/block_commute.dart`
- Types: `BlockCommute`, `TownsBoard`, `WtlCellText`, `DataFooter`
- Functions: `wtlTownUrl`, `wtlSessionChoice`, `dataDay`, `showAboutData`

### `lib/ui/bus_notice.dart`
- Types: `BusNotices`, `BusNoticeSheet`

### `lib/ui/bus_sheet.dart`
- Types: `WhereBusSheet`
- Functions: `showWhereBus`

### `lib/ui/day_plan.dart`
- Types: `DayPlanRow`, `DayPlanSheet`, `StopsCard`, `StopsPage`, `StopOrderSheet`, `WfhCard`
- Functions: `showDayPlanSheet`

### `lib/ui/ev.dart`
- Types: `EvChargers`

### `lib/ui/history.dart`
- Types: `HistoryPage`, `ExportSheet`
- Providers: 2 (listed below)

### `lib/ui/home.dart`
- Types: `HomePage`, `HomeTopicPage`, `NearItem`, `NearGroup`

### `lib/ui/homes.dart`
- Types: `BlockSearchPage`, `BlockTile`, `BlockPage`, `LeaseBar`, `FlatChip`, `ComparePage`, `AgentCheckPage`
- Functions: `pickBlockToCompare`

### `lib/ui/keyboard.dart`
- Types: `KeyboardNavigatorObserver`, `KeyboardRepaint`

### `lib/ui/last_ride.dart`
- Types: `LastRideCard`

### `lib/ui/live_age.dart`
- Types: `LiveAgeLine`, `LotsAgeLine`

### `lib/ui/more.dart`
- Types: `MorePage`, `TileGrid`, `SettingTile`, `FamilySharePage`
- Functions: `tileColumns`, `showAppearancePicker`

### `lib/ui/more_settings.dart`
- Types: `AlertsPage`, `ExtrasPage`, `SettingGroup`, `SettingRow`, `SettingCard`, `SettingChip`, `SettingsHub`
- Functions: `alertIcon`, `showAlertLimitPicker`, `showFareCardPicker`, `showEvPlugPicker`

### `lib/ui/mrt_ride.dart`
- Types: `MrtRidePage`, `RideStatusCard`, `RideBanner`
- Functions: `finishRide`

### `lib/ui/nearby.dart`
- Types: `NearbyPage`

### `lib/ui/place_sheet.dart`
- Types: `OneMapCredit`
- Functions: `oneMapStatic`, `openDirections`, `openRoute`, `openInMaps`, `mercatorOffset`, `showPlaceSheet`

### `lib/ui/setup.dart`
- Types: `SetupPage`, `ShiftSheet`, `PatternSheet`, `ModeChips`

### `lib/ui/shell.dart`
- Types: `AppShell`

### `lib/ui/special_day.dart`
- Types: `SpecialDayCard`, `SpecialRow`, `SpecialDaySheet`
- Functions: `noBusesText`, `showSpecialDaySheet`

### `lib/ui/stop_picker.dart`
- Types: `StopPickerPage`

### `lib/ui/theme.dart`
- Types: `DL`, `PressBorder`
- Functions: `themeModeFor`, `buildTheme`

### `lib/ui/today.dart`
- Types: `LunchCard`, `AtPlaceCard`, `TodayPage`, `LiftsSheet`, `BusStopCard`, `BusRow`, `StopArrivalsPage`, `TaxiPage`, `TaxiEaseCard`, `TaxiRadar`, `TaxiStandPin`, `WhatsNewCard`
- Functions: `openNearbyEat`, `showLiftsSheet`, `openApp`, `openTaxis`

### `lib/ui/toilets.dart`
- Types: `ToiletRide (enum)`, `ToiletSheet`, `ToiletsNearby`, `ToiletRows`, `ToiletFooter`
- Functions: `showToiletSheet`

### `lib/ui/trip.dart`
- Types: `TripSection`, `TransitOptionsCard`, `OptionLegs`, `MrtLineSheet`, `StopChoiceSheet`, `TripBusCard`, `GoSomewhere`, `TripPlannerPage`, `PlanTripCard`, `TripBanner`, `BetterWayCard`, `TripStepsCard`, `RunningTripPage`
- Functions: `modeIcon`, `showMrtLineSheet`, `showStopChoiceSheet`, `freshFix`

### `lib/ui/visit_plan.dart`
- Types: `VisitPlanCard`
- Functions: `pickVisitTime`, `watchVisits`, `visitClock`

### `lib/ui/wake.dart`
- Types: `WakeMePage`, `WakeBanner`

### `lib/ui/walk_guide.dart`
- Types: `WalkGuideButton`, `WalkGuidePage`
- Functions: `walkTurnIcon`

### `lib/ui/walk_map.dart`
- Types: `WalkMe (typedef)`, `MapFrame (typedef)`, `WalkMap`
- Functions: `oneMapTile`, `worldPixels`, `walkFrame`

### `lib/ui/widgets.dart`
- Types: `BusPlate`, `LoadMeter`, `LineChip`, `Panel`, `StickerCard`, `SectionTitle`, `AlertTone (enum)`, `AlertBanner`, `EmptyNote`, `Stat`, `PlaceSelector`, `HeroHeader`, `StatusBarFade`, `StickerIconButton`, `PageTitle`, `BentoTile`, `ModeRail`, `PillRow`, `Pulse`, `PillNav`, `StationChip`, `PaintedBlockNumber`, `BoardRow`, `BoardBell`, `LoadBars`, `BusBoard`, `ParkTimeBanner`, `InfoChips`, `FacilityIcons`, `DialogButtons`, `BigNumber`, `CrowdPeople`, `MealPricePicker`, `FullWidth`, `KeepWithNext`, `OpensWithHeading`, `CardColumns`, `WordWrapTitle`, `SectionTiles`, `MoreRows`, `PlaceRow`, `MrtStatusPill`, `LiftOutLine`, `MrtDisruptionBox`, `MrtDelayBox`
- Functions: `navClearance`, `foodIcon`, `facilityIcon`, `showActionSnackBar`, `popAfterKeyboard`, `askMealPrice`, `splitColumns`, `splitColumnsFrom`

### `lib/wake_session.dart`
- Types: `WakeState`, `WakeNotifier`
- Providers: 2 (listed below)

### `lib/walk.dart`
- Types: `WalkStart (typedef)`, `WalkTurn (enum)`, `WalkStep`, `WalkRoute`
- Functions: `walkFromStop`, `walkFromStation`, `walkFromNode`, `walkGuideFor`, `parseWalk`, `walkSteps`, `bearingTo`, `walkCourse`

## Riverpod providers (114)

| Provider | Kind | File |
| --- | --- | --- |
| `busWatchProvider` | `NotifierProvider` | `lib/bus_watch.dart` |
| `shareCsvProvider` | `Provider` | `lib/export.dart` |
| `rideProvider` | `NotifierProvider` | `lib/mrt_ride.dart` |
| `trainToiletsProvider` | `Provider.autoDispose` | `lib/mrt_ride.dart` |
| `apiProvider` | `Provider` | `lib/providers.dart` |
| `oneMapProvider` | `Provider` | `lib/providers.dart` |
| `placesProvider` | `Provider` | `lib/providers.dart` |
| `mapsLinksProvider` | `Provider` | `lib/providers.dart` |
| `bundleRepoProvider` | `Provider` | `lib/providers.dart` |
| `busStopRepoProvider` | `Provider` | `lib/providers.dart` |
| `favoritesStoreProvider` | `Provider` | `lib/providers.dart` |
| `initialFavoritesProvider` | `Provider` | `lib/providers.dart` |
| `favoritesProvider` | `NotifierProvider` | `lib/providers.dart` |
| `habitsProvider` | `NotifierProvider` | `lib/providers.dart` |
| `eventsProvider` | `FutureProvider` | `lib/providers.dart` |
| `schoolHolidaysProvider` | `FutureProvider` | `lib/providers.dart` |
| `holidaysProvider` | `FutureProvider` | `lib/providers.dart` |
| `specialDaysProvider` | `FutureProvider` | `lib/providers.dart` |
| `specialCardsProvider` | `Provider` | `lib/providers.dart` |
| `daysOffProvider` | `Provider` | `lib/providers.dart` |
| `stringsProvider` | `Provider` | `lib/providers.dart` |
| `releaseVersionProvider` | `Provider` | `lib/providers.dart` |
| `busStopsProvider` | `FutureProvider` | `lib/providers.dart` |
| `busStopsByCodeProvider` | `Provider` | `lib/providers.dart` |
| `hawkersProvider` | `FutureProvider` | `lib/providers.dart` |
| `dengueProvider` | `FutureProvider` | `lib/providers.dart` |
| `poisProvider` | `FutureProvider` | `lib/providers.dart` |
| `carparkInfoProvider` | `FutureProvider` | `lib/providers.dart` |
| `hdbBlocksProvider` | `FutureProvider` | `lib/providers.dart` |
| `resaleProvider` | `FutureProvider` | `lib/providers.dart` |
| `rentProvider` | `FutureProvider` | `lib/providers.dart` |
| `whereToLiveProvider` | `FutureProvider` | `lib/providers.dart` |
| `busRoutesProvider` | `FutureProvider` | `lib/providers.dart` |
| `busTimesProvider` | `FutureProvider` | `lib/providers.dart` |
| `trainTimesProvider` | `FutureProvider` | `lib/providers.dart` |
| `transitNetProvider` | `FutureProvider` | `lib/providers.dart` |
| `transitOptionsProvider` | `Provider.autoDispose.family` | `lib/providers.dart` |
| `tripWaysProvider` | `Provider.autoDispose.family` | `lib/providers.dart` |
| `plannedWaysProvider` | `Provider.autoDispose.family` | `lib/providers.dart` |
| `walkRouteProvider` | `FutureProvider.autoDispose.family` | `lib/providers.dart` |
| `liftStationsProvider` | `Provider.autoDispose` | `lib/providers.dart` |
| `liftFreeWaysProvider` | `Provider.autoDispose.family` | `lib/providers.dart` |
| `openWayProvider` | `StateProvider.family` | `lib/providers.dart` |
| `tripStopPickProvider` | `StateProvider.family` | `lib/providers.dart` |
| `privateHomesProvider` | `FutureProvider` | `lib/providers.dart` |
| `homeSectionProvider` | `StateProvider` | `lib/providers.dart` |
| `nearbySectionProvider` | `StateProvider` | `lib/providers.dart` |
| `halalProvider` | `FutureProvider` | `lib/providers.dart` |
| `toiletsProvider` | `FutureProvider` | `lib/providers.dart` |
| `toiletsNearProvider` | `Provider.autoDispose.family` | `lib/providers.dart` |
| `evSitesProvider` | `FutureProvider` | `lib/providers.dart` |
| `evLiveProvider` | `FutureProvider.autoDispose.family` | `lib/providers.dart` |
| `aroundProvider` | `FutureProvider` | `lib/providers.dart` |
| `mrtStationsProvider` | `FutureProvider` | `lib/providers.dart` |
| `stationNamesProvider` | `Provider` | `lib/providers.dart` |
| `busNoticesProvider` | `Provider.autoDispose` | `lib/providers.dart` |
| `goAdhocDestProvider` | `StateProvider` | `lib/providers.dart` |
| `goAdhocFromProvider` | `StateProvider` | `lib/providers.dart` |
| `goFromKeyProvider` | `StateProvider` | `lib/providers.dart` |
| `bicycleRacksProvider` | `FutureProvider` | `lib/providers.dart` |
| `parkingLiveProvider` | `FutureProvider.autoDispose` | `lib/providers.dart` |
| `tripExtrasProvider` | `FutureProvider.autoDispose.family` | `lib/providers.dart` |
| `incidentsProvider` | `FutureProvider.autoDispose` | `lib/providers.dart` |
| `phoneAtProvider` | `StateProvider` | `lib/providers.dart` |
| `phoneHereProvider` | `StateProvider` | `lib/providers.dart` |
| `showTripAnywayProvider` | `StateProvider` | `lib/providers.dart` |
| `usePlannedTripProvider` | `StateProvider` | `lib/providers.dart` |
| `modeOverrideProvider` | `StateProvider` | `lib/providers.dart` |
| `goKeyProvider` | `StateProvider` | `lib/providers.dart` |
| `goPicksProvider` | `StateProvider` | `lib/providers.dart` |
| `goLeftForProvider` | `StateProvider` | `lib/providers.dart` |
| `goFromHereProvider` | `StateProvider` | `lib/providers.dart` |
| `taxiStandsProvider` | `FutureProvider` | `lib/providers.dart` |
| `emergencyProvider` | `FutureProvider` | `lib/providers.dart` |
| `prayerProvider` | `FutureProvider` | `lib/providers.dart` |
| `clockProvider` | `StreamProvider` | `lib/providers.dart` |
| `todayMomentProvider` | `Provider` | `lib/providers.dart` |
| `cardKindProvider` | `Provider` | `lib/providers.dart` |
| `liveCacheProvider` | `Provider` | `lib/providers.dart` |
| `forecastProvider` | `StreamProvider.autoDispose` | `lib/providers.dart` |
| `trainAlertsProvider` | `StreamProvider.autoDispose` | `lib/providers.dart` |
| `liftsBodyProvider` | `StreamProvider.autoDispose` | `lib/providers.dart` |
| `liftsProvider` | `Provider.autoDispose` | `lib/providers.dart` |
| `wbgtProvider` | `?` | `lib/providers.dart` |
| `rainfallProvider` | `?` | `lib/providers.dart` |
| `psiProvider` | `?` | `lib/providers.dart` |
| `pm25Provider` | `?` | `lib/providers.dart` |
| `uvProvider` | `?` | `lib/providers.dart` |
| `lightningProvider` | `?` | `lib/providers.dart` |
| `parkTimeProvider` | `Provider.autoDispose.family` | `lib/providers.dart` |
| `carparkBodyProvider` | `FutureProvider.autoDispose` | `lib/providers.dart` |
| `carparkLiveProvider` | `Provider.autoDispose` | `lib/providers.dart` |
| `taxiProvider` | `FutureProvider.autoDispose` | `lib/providers.dart` |
| `busArrivalBodyProvider` | `FutureProvider.autoDispose.family` | `lib/providers.dart` |
| `busArrivalProvider` | `Provider.autoDispose.family` | `lib/providers.dart` |
| `legArrivalsProvider` | `Provider.autoDispose.family` | `lib/providers.dart` |
| `stationCrowdProvider` | `FutureProvider.autoDispose.family` | `lib/providers.dart` |
| `crowdForecastProvider` | `FutureProvider.autoDispose.family` | `lib/providers.dart` |
| `crowdShareProvider` | `FutureProvider.autoDispose.family` | `lib/providers.dart` |
| `agentProvider` | `FutureProvider.autoDispose.family` | `lib/providers.dart` |
| `nearbyKeyProvider` | `StateProvider` | `lib/providers.dart` |
| `adhocPlaceProvider` | `StateProvider` | `lib/providers.dart` |
| `todayAlertsProvider` | `Provider.autoDispose` | `lib/providers.dart` |
| `widgetDataProvider` | `Provider.autoDispose` | `lib/providers.dart` |
| `addressSearchProvider` | `FutureProvider.autoDispose.family` | `lib/providers.dart` |
| `placeSearchProvider` | `FutureProvider.autoDispose.family` | `lib/providers.dart` |
| `shellTabProvider` | `StateProvider` | `lib/providers.dart` |
| `tripNavigationOnProvider` | `Provider` | `lib/trip_nav.dart` |
| `betterWayProvider` | `StateProvider` | `lib/trip_nav.dart` |
| `tripNavProvider` | `NotifierProvider` | `lib/trip_nav.dart` |
| `historyPeriodProvider` | `StateProvider` | `lib/ui/history.dart` |
| `historyKindProvider` | `StateProvider` | `lib/ui/history.dart` |
| `wakeProvider` | `NotifierProvider` | `lib/wake_session.dart` |
| `busToiletsProvider` | `Provider.autoDispose` | `lib/wake_session.dart` |

## Backend endpoints (17)

| Method | Path | Handler | File |
| --- | --- | --- | --- |
| GET | `/health` | `health` | `backend/app/main.py` |
| POST | `/internal/poll` | `poll` | `backend/app/main.py` |
| GET | `/v1/agent/{reg_no}` | `agent` | `backend/app/main.py` |
| GET | `/v1/bus-arrival/{stop_code}` | `bus_arrival` | `backend/app/main.py` |
| GET | `/v1/carpark` | `carpark` | `backend/app/main.py` |
| GET | `/v1/crowd/{line}` | `crowd` | `backend/app/main.py` |
| GET | `/v1/ev/{postal}` | `ev_chargers` | `backend/app/main.py` |
| GET | `/v1/lifts` | `lifts` | `backend/app/main.py` |
| GET | `/v1/parking` | `parking` | `backend/app/main.py` |
| GET | `/v1/places` | `places` | `backend/app/main.py` |
| GET | `/v1/search` | `search` | `backend/app/main.py` |
| GET | `/v1/taxi` | `taxi` | `backend/app/main.py` |
| GET | `/v1/traffic-incidents` | `traffic_incidents` | `backend/app/main.py` |
| GET | `/v1/train-alerts` | `train_alerts` | `backend/app/main.py` |
| GET | `/v1/trip-extras` | `trip_extras` | `backend/app/main.py` |
| GET | `/v1/walk` | `walk` | `backend/app/main.py` |
| GET | `/v1/weather/{kind}` | `weather` | `backend/app/main.py` |
