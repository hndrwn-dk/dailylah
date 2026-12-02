# Today follows the day: a plan for today, and the trip home from where you are

Date: 2026-12-01. Status: draft, for the owner's approval.

The aim, in the owner's words: the app should be more personal, like a personal assistant or a
digital secretary that arranges their travel. This design is the first step: the app knows where
the day is spent and where the rider is, so it says the trip without being asked.

## Why

The owner does not go to the office every day. Some days they work from home, some days they are at
a customer's office (today: ST Engineering Hub, 24 Ang Mo Kio Street 65). Today still shows the
office commute (Home to Work in the morning, Work to Home in the evening), so on those days it is
wrong. To get home from the customer they have to open Plan a trip. They want:

1. Today to see that the phone is not at Home or Work and show the way home from where they are,
   with no trip planning.
2. A plan for the day ("office", "home", "somewhere else"). When it is not the office, the evening
   reminder comes from the place picked, not from the office.

How it works today:

- `commutePlace` (logic.dart) is the work or school place when today is one of its days, else none.
  `originFor` and `destinationFor` build Today's trip from it: Home to Work before the midpoint of
  the usual go and back times (`cardFor`), Work to Home after.
- The shell reads the position when the app opens or comes back (`_locate` in `ui/shell.dart`) and
  keeps only which saved Home, Work or School it is at (`savedPlaceAt`, `phoneAtProvider`, memory
  only). Any other place reads as "not at a saved place", and the position itself is dropped.
- The background pass (every 15 min, `lib/background.dart`) sends one "leave by" note in the
  morning window (`inLeaveWindow`, `commuteTimes`). There is no evening note.
- The background pass never reads the position, and the privacy policy (`docs/legal/privacy.md`
  section 4) says the position is used on the phone, not kept and not sent.

## Goals

- **A plan for today**, set in one tap on Today: Office (the usual work or school place), Home
  (working from home), or Somewhere else (a saved place, or a place found with the planner's
  search). It holds until midnight. Without a pick, the day is what it is today: the commute on
  its days, a day off on the others. The plan can be set on any day: a pick of Office or Somewhere
  else on a weekend or public holiday makes that day a trip day (owner: yes).
- **Today follows the plan**: the trip, the greeting at the place, and the weather at both ends use
  the planned place instead of the office.
- **The trip home from where you are (on screen)**: when the app reads the position and the phone
  is away from Home and from today's place, the evening card shows the trip from Current location
  to Home: buses, MRT and ways with changes, as the planner would, without opening it. This
  applies on any day, weekends, holidays and working-from-home days included (owner: yes).
- **An evening reminder home**: at the usual time to leave (the work place's `back`, else
  `Favorites.leaveWork`), one "Leave by" note for the trip home, from today's place. That is the
  work place on a plain office day or the place picked, and none when working from home, on a day
  off without a pick, or on a School day. A School place may be a child's school, so it never names
  the rider's start (decided while writing this; the owner can override).

## Non-goals

- No location in the background. The evening note uses the planned place, never a position.
- No weekly schedule in Setup and no calendar integration.
- No learning of where the owner goes on which day.
- The morning leave-by keeps its rules. It only uses the planned place as its destination
  (see Design, Morning).

## Anti-goals (failure even if it works)

- The phone's position is sent to the server, or kept after the screen is closed.
- A notification says "leave from <place>" for a place the rider is not at because of a guess.
  Only the rider's own pick, or the office on a plain office day, names the start.
- Today flips between trips while the rider looks at it (the position is read once per open, as now).
- More taps than before on a plain office day.

## Approaches

1. **A. The rider picks the plan on Today (chosen)**: one tap, an explicit place, works for the
   background note without keeping a position.
2. **B. Detect the place from the position when the app opens (chosen, on screen only)**: no tap
   needed for the trip home. Alone, it cannot drive the evening note without keeping the position,
   which the privacy policy rules out.
3. **C. A weekly schedule in Setup (dropped)**: too rigid for customer visits that move around.

The owner picked A plus B: A for the plan and the evening note, B for the trip home on screen.

## Design

### The plan for today

- New model `DayPlan` (models.dart): `day` (the date it is for), `kind` (`office`, `home`,
  `place`) and, for `place`, the `Place` itself (a saved place or a searched address, as the
  planner keeps it). Stored in `Favorites.dayPlan` (JSON key `dp`, absent on older saves). It is not
  in the family share code.
- `todayPlan(fav, now, off)` (logic.dart) returns the plan for `now`: the stored one when its `day`
  is today, else the default (`office` on a commute day, else none). A plan from an earlier day is
  ignored, and cleared the next time Favorites are saved.
- `dayPlace(fav, now, off)` (logic.dart): the place the day is spent at, the planned place or the
  commute place, or null for home or a day off. It replaces `commutePlace` in `originFor`,
  `destinationFor`, `restingAt`, `commuteTimes` (for the times only the work place's times are used)
  and the background leave-by. `commutePlace` stays for what is about the job itself: school
  alerts, lunch and `isSchoolDay` follow the real work or school days.

  Builder's call: whether lunch follows the planned place. Proposal: yes, it is "where I am today".

### On Today

- Under the greeting, a row: "Today: Office ▾" (or "Home" / the place's name). A tap opens a sheet
  with Office (the work or school place's name), Working from home, the saved places, and Search for
  a place (the planner's place search, `AddressPickerPage(places: true)`). The pick is saved at once.
  The row is always on Today, on every day. Without a pick it reads the default: "Today: Office" on
  a commute day, "Today: Day off" on the others.

  Text sketch:

  ```
  Good morning                         ☁ 29°
  Today: Customer · ST Engineering Hub  ▾
  ┌ Home → ST Engineering Hub ─────────────┐
  │ Bus/MRT · Leave in 6 min to catch 857  │
  ```

- **Home (working from home)**: no commute card. A short card says "Working from home today", with
  Plan a trip. The morning leave-by and the evening note are off for the day.
- **Somewhere else**: the morning card is Home to that place and the evening card that place to
  Home, with the same `TripSection` as the commute (modes, I'm leaving, buses, MRT).

### A plan on a day off

- A pick of Office or Somewhere else on a weekend or public holiday makes `dayPlace` that place for
  the day. Today then shows the trip, the morning leave-by and the evening note with the work
  place's go and back times (else `Favorites.leaveHome` / `leaveWork`). The public holiday banner
  still shows, and the holiday note does not replace a planned day's leave-by. The weekend card
  goes, as on a work day.

### The trip home from where you are (B)

- `_locate` keeps the position in memory for this open (`phoneHereProvider`: lat and lng, never
  stored), next to `phoneAtProvider`.
- On the evening card, any day, when the phone is away from Home and further than `arrivedMetres`
  from today's place (or from Home alone on a day with no place), Today's trip starts at Current location: `TripSection(from: Here)` to Home, titled
  "Current location → Home" (the name comes from `hereName`, so "Near Ang Mo Kio station" when
  close to one). It is the same card the planner shows. Nothing about Here is sent to the server
  (the rule `startsHere` already follows).
- A small line on that card says why: "You're not at <today's place>: the way home from here". It
  has an "Use <today's place>" link that brings the planned trip back until the app is next opened
  (like `showTripAnywayProvider`). On a day with no place the line is "The way home from here" and
  there is no link.
- On a day off it sits above the weekend card, which stays. No notification comes with it: there is
  no planned place to name.
- In the morning the position changes nothing (the rider is normally at home). Builder's call: when
  the phone is away from home in the morning, keep the planned trip; do not guess.
- When the phone is at today's planned place, the greeting shows as it does at the office
  (`AtPlaceCard`, with the place's name).

### The evening note

- New: `homeNote` (logic.dart), ID 26, at most once a day (`home:<day>`). In the background pass,
  on the evening card, within `inLeaveWindow` of the usual time to leave, for today's place to
  Home: the first bus worth leaving for, with the same rule as the morning note (`leaveBy`). It
  reads "Leave ST Engineering Hub in 6 min · 857". It follows `Favorites.leaveAlerts` (More >
  Alerts, Leave by), so no new switch. There is none when working from home or on a day off.
- It is added to "Show me an example" (`sampleNotes`) and the alert ID test.

### Privacy

- `docs/legal/privacy.md`: (1) the plan for today, with the place picked, is kept on the phone until
  the day ends; (2) the position read when the app opens now also starts Today's trip home when you
  are away from your places. It is still not kept or sent. Nothing new goes to the server: bus stop
  codes as before. The landing page's privacy answers stay true.

## Testing

- logic_test: `todayPlan` (default, stored, yesterday's ignored), `dayPlace`, and `originFor`,
  `destinationFor`, `restingAt` and `commuteTimes` with each plan kind. `homeNote` content and window.
- features_test: pick Somewhere else (a saved place) and see that place to Home in the evening;
  pick a customer on a Saturday and see the trip and reminders; on a Sunday evening away from home
  see the way home from here above the weekend card;
  pick Home and see no commute card; the evening trip from Current location when the phone is away;
  "Use <place>" brings the planned trip back.
- background_rules_test: the evening note from the picked place, none when working from home, once
  a day.
- screens matrix: the plan sheet; persona_test: the office worker's customer day.
- Maestro: the Today flows still pass (the plan row is one more line on Today).

## Left to the builder

- Wording of the plan row and sheet, in `S`, and its look in the sticker style (a `PillRow` or a
  raised row that opens the sheet).
- Exactly where the row sits on a wide window (`FullWidth`).
- Release notes and the version bump (a feature: 2.26.0).
