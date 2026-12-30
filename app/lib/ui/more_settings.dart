import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../background.dart' show showExampleAlerts;
import '../l10n.dart';
import '../logic.dart';
import '../models.dart';
import '../providers.dart';
import 'theme.dart';
import 'widgets.dart';

const _tripAlerts = [NoteKind.mrt, NoteKind.rain, NoteKind.leave, NoteKind.bus];
const _aroundAlerts = [NoteKind.heat, NoteKind.dengue, NoteKind.hawker, NoteKind.lunch];
const _weekAlerts = [NoteKind.homes, NoteKind.digest];

/// The alerts in the order of the Alerts page.
const alertOrder = [..._tripAlerts, ..._aroundAlerts, ..._weekAlerts];

IconData alertIcon(NoteKind kind) => switch (kind) {
      NoteKind.mrt => Icons.directions_subway_outlined,
      NoteKind.rain => Icons.water_drop_outlined,
      NoteKind.leave => Icons.directions_bus_outlined,
      NoteKind.bus => Icons.notifications_active_outlined,
      NoteKind.heat => Icons.wb_sunny_outlined,
      NoteKind.dengue => Icons.bug_report_outlined,
      NoteKind.hawker => Icons.restaurant_outlined,
      NoteKind.lunch => Icons.ramen_dining_outlined,
      NoteKind.homes => Icons.home_work_outlined,
      NoteKind.digest => Icons.calendar_today_outlined,
    };

/// The switches of the Extras page in its order: icon and whether each is on.
List<(IconData, bool)> extraMarks(Favorites f) => [
      (Icons.access_time, f.showPrayer),
      (Icons.restaurant_menu, f.showHalal),
      (Icons.insights, f.learnHabits),
      (Icons.elevator_outlined, f.needsLifts),
      (Icons.bolt_outlined, f.drivesEv),
    ];

/// More > Alerts: every kind of alert as a switch, the daily limit and the examples.
class AlertsPage extends ConsumerWidget {
  const AlertsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(stringsProvider);
    final fav = ref.watch(favoritesProvider);
    final notifier = ref.read(favoritesProvider.notifier);

    SettingRow alert(NoteKind k) => SettingRow(
          icon: alertIcon(k),
          title: s.alertName(k),
          subtitle: s.alertSub(k),
          value: alertOn(fav, k),
          onTap: () => notifier.update((f) => withAlerts(f, {k}, on: !alertOn(f, k))),
        );

    return Scaffold(
      appBar: AppBar(title: Text(s.alertsTitle)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: [
          SectionTitle(s.alertsTrips),
          SettingGroup(children: [for (final k in _tripAlerts) alert(k)]),
          SectionTitle(s.alertsAround),
          SettingGroup(
            children: [
              for (final k in _aroundAlerts) alert(k),
              if (fav.lunchAlerts)
                SettingRow(
                  icon: Icons.schedule,
                  title: s.lunchTime,
                  detail: fav.lunchAt.format(),
                  onTap: () async {
                    final picked = await showTimePicker(
                      context: context,
                      helpText: s.lunchTimeHelp,
                      initialTime: TimeOfDay(hour: fav.lunchAt.hour, minute: fav.lunchAt.minute),
                    );
                    if (picked == null) return;
                    notifier.update((f) => f.copyWith(lunchAt: TimeOfDayHM(picked.hour, picked.minute)));
                  },
                ),
            ],
          ),
          SectionTitle(s.alertsWeek),
          SettingGroup(children: [for (final k in _weekAlerts) alert(k)]),
          SectionTitle(s.alertsHowOften),
          SettingGroup(
            children: [
              SettingRow(
                icon: Icons.filter_list,
                title: s.alertLimitTitle,
                subtitle: s.alertLimitSub,
                detail: s.alertLimitDetail(fav.alertLimit),
                onTap: () async {
                  final limit = await showAlertLimitPicker(context, s, fav.alertLimit);
                  if (limit != null) notifier.update((f) => f.copyWith(alertLimit: limit));
                },
              ),
              // Only for who works nights.
              if (hasNightShift(fav))
                SettingRow(
                  icon: Icons.bedtime_outlined,
                  title: s.alertRest,
                  subtitle: s.alertRestSub,
                  value: fav.restQuiet,
                  onTap: () => notifier.update((f) => f.copyWith(restQuiet: !f.restQuiet)),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Center(
            child: TextButton.icon(
              style: TextButton.styleFrom(
                foregroundColor: DL.goText(context),
                minimumSize: const Size(kMinInteractiveDimension, kMinInteractiveDimension),
              ),
              icon: const Icon(Icons.notifications_active_outlined, size: 20),
              label: Text(s.alertExample),
              onPressed: () async {
                final messenger = ScaffoldMessenger.of(context);
                if (!await showExampleAlerts(s)) {
                  messenger.showSnackBar(SnackBar(content: Text(s.alertExampleOff)));
                }
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// More > Extras: what is off until asked for, and the fare card.
class ExtrasPage extends ConsumerWidget {
  const ExtrasPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(stringsProvider);
    final fav = ref.watch(favoritesProvider);
    final notifier = ref.read(favoritesProvider.notifier);

    return Scaffold(
      appBar: AppBar(title: Text(s.extras)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: [
          SectionTitle(s.extrasNearby),
          SettingGroup(
            children: [
              SettingRow(
                icon: Icons.access_time,
                title: s.showPrayer,
                subtitle: s.showPrayerSub,
                value: fav.showPrayer,
                onTap: () => notifier.update((f) => f.copyWith(showPrayer: !f.showPrayer)),
              ),
              SettingRow(
                icon: Icons.restaurant_menu,
                title: s.showHalal,
                subtitle: s.showHalalSub,
                value: fav.showHalal,
                onTap: () => notifier.update((f) => f.copyWith(showHalal: !f.showHalal)),
              ),
            ],
          ),
          SectionTitle(s.extrasTrips),
          SettingGroup(
            children: [
              SettingRow(
                icon: Icons.credit_card,
                title: s.fareCardTitle,
                detail: s.fareCardName(fav.fareCard),
                onTap: () async {
                  final card = await showFareCardPicker(context, s, fav.fareCard);
                  if (card != null) notifier.update((f) => f.copyWith(fareCard: card));
                },
              ),
              SettingRow(
                icon: Icons.insights,
                title: s.learnHabits,
                subtitle: s.learnHabitsSub,
                value: fav.learnHabits,
                onTap: () => notifier.update((f) => f.copyWith(learnHabits: !f.learnHabits)),
              ),
              SettingRow(
                icon: Icons.elevator_outlined,
                title: s.needsLifts,
                subtitle: s.needsLiftsSub,
                value: fav.needsLifts,
                onTap: () => notifier.update((f) => f.copyWith(needsLifts: !f.needsLifts)),
              ),
              SettingRow(
                icon: Icons.bolt_outlined,
                title: s.evToggle,
                subtitle: s.evToggleSub,
                value: fav.drivesEv,
                onTap: () => notifier.update((f) => f.copyWith(evPlug: f.drivesEv ? '' : 'any')),
              ),
              if (fav.drivesEv)
                SettingRow(
                  icon: Icons.power_outlined,
                  title: s.evPlugTitle,
                  detail: s.evPlugName(fav.evPlug),
                  onTap: () async {
                    final plug = await showEvPlugPicker(context, s, fav.evPlug);
                    if (plug != null) notifier.update((f) => f.copyWith(evPlug: plug));
                  },
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Rows of settings in one flat outlined card, with a line between them.
class SettingGroup extends StatelessWidget {
  const SettingGroup({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Container(
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerLowest,
          borderRadius: BorderRadius.circular(DL.radius),
          border: Border.all(color: DL.edge(context), width: DL.stroke),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(DL.radius - DL.stroke),
          child: Material(
            type: MaterialType.transparency,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (i, row) in children.indexed) ...[
                  if (i > 0) Container(height: 1, color: DL.muted(context).withValues(alpha: 0.4)),
                  row,
                ],
              ],
            ),
          ),
        ),
      );
}

/// One setting in a [SettingGroup], the whole row a tap target: a switch with [value], else a link
/// with a chevron and what is picked now ([detail]; under the title when it is long or the text is large).
class SettingRow extends StatelessWidget {
  const SettingRow({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.value,
    this.detail,
    required this.onTap,
  });
  final IconData icon;
  final String title;
  final String? subtitle;
  final bool? value;
  final String? detail;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final small = t.bodySmall?.copyWith(color: DL.muted(context));
    final beside = (detail?.length ?? 0) <= 12 && MediaQuery.textScalerOf(context).scale(1) < 1.3;
    // One node for TalkBack: a switch with its state, or a button.
    return MergeSemantics(
      child: Semantics(
        toggled: value,
        button: value == null ? true : null,
        child: InkWell(
          onTap: () {
            if (value != null) HapticFeedback.selectionClick();
            onTap();
          },
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 52),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                children: [
                  Icon(icon, size: 24),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, style: t.titleSmall),
                        if (subtitle != null) Text(subtitle!, style: small),
                        if (detail != null && !beside) Text(detail!, style: small),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  if (value case final on?) _Knob(on: on) else ...[
                    if (detail != null && beside) Text(detail!, style: t.bodyMedium?.copyWith(color: DL.muted(context))),
                    Icon(Icons.chevron_right, color: DL.muted(context)),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The switch at the end of a [SettingRow]: its side and a tick say on, not only the colour.
class _Knob extends StatelessWidget {
  const _Knob({required this.on});
  final bool on;

  @override
  Widget build(BuildContext context) {
    final time = MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 140);
    return ExcludeSemantics(
      child: AnimatedContainer(
        duration: time,
        curve: Curves.easeOut,
        width: 48,
        height: 28,
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: on ? DL.teal : Colors.transparent,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: on ? DL.edge(context) : DL.muted(context), width: 2),
        ),
        child: AnimatedAlign(
          duration: time,
          curve: Curves.easeOut,
          alignment: on ? Alignment.centerRight : Alignment.centerLeft,
          child: Container(
            width: 18,
            height: 18,
            decoration: BoxDecoration(color: on ? Colors.white : DL.muted(context), shape: BoxShape.circle),
            child: on ? const Icon(Icons.check, size: 13, color: DL.ink) : null,
          ),
        ),
      ),
    );
  }
}

/// A raised card that opens something, one button for TalkBack.
class RaisedSetting extends StatelessWidget {
  const RaisedSetting({super.key, required this.onTap, required this.child});
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) => MergeSemantics(
        child: Semantics(
          button: true,
          child: Container(
            margin: const EdgeInsets.only(right: 4, bottom: 4),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerLowest,
              borderRadius: BorderRadius.circular(DL.radius),
              border: Border.all(color: DL.edge(context), width: DL.stroke),
              boxShadow: DL.hard(context),
            ),
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                borderRadius: BorderRadius.circular(DL.radius),
                onTap: onTap,
                child: Padding(padding: const EdgeInsets.all(12), child: child),
              ),
            ),
          ),
        ),
      );
}

/// The icon of a [RaisedSetting] on its sky sticker.
class SettingChip extends StatelessWidget {
  const SettingChip(this.icon, {super.key});
  final IconData icon;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(7),
        decoration: BoxDecoration(
          color: DL.sky,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: DL.edge(context), width: 2),
        ),
        child: Icon(icon, size: 20, color: DL.ink),
      );
}

/// Alerts and Extras on More: how many are on, and a mark for each (mint when on, faint when off).
class SettingsHub extends StatelessWidget {
  const SettingsHub({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.marks,
    required this.onTap,
  });
  final IconData icon;
  final String title;
  final String subtitle;
  final List<(IconData, bool)> marks;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return RaisedSetting(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              SettingChip(icon),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: t.titleMedium),
                    Text(subtitle, style: t.bodySmall?.copyWith(color: DL.muted(context))),
                  ],
                ),
              ),
              Icon(Icons.chevron_right, color: DL.muted(context)),
            ],
          ),
          const SizedBox(height: 10),
          // The line above says it in words.
          ExcludeSemantics(
            child: Row(
              children: [
                for (final (icon, on) in marks)
                  Flexible(
                    child: Container(
                      constraints: const BoxConstraints(maxWidth: 28),
                      height: 28,
                      margin: const EdgeInsets.only(right: 4),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: on ? DL.mint : null,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                            color: on ? DL.edge(context) : DL.muted(context).withValues(alpha: 0.4), width: 1.5),
                      ),
                      child: Icon(icon, size: 16, color: on ? DL.ink : DL.muted(context).withValues(alpha: 0.6)),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// How many alerts a day at most ([alertLimits]); null when closed without a choice.
Future<int?> showAlertLimitPicker(BuildContext context, S s, int current) => showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.only(bottom: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(s.alertLimitAsk, style: Theme.of(context).textTheme.titleMedium),
              ),
              for (final n in alertLimits)
                ListTile(
                  title: Text(s.alertLimit(n)),
                  trailing: n == current ? Icon(Icons.check_circle, color: Theme.of(context).colorScheme.primary) : null,
                  selected: n == current,
                  onTap: () => Navigator.of(context).pop(n),
                ),
            ],
          ),
        ),
      ),
    );

/// The card fares are estimated for ([Favorites.fareCard]), or null when closed.
Future<FareCard?> showFareCardPicker(BuildContext context, S s, FareCard current) => showModalBottomSheet<FareCard>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.only(bottom: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(s.fareCardAsk, style: Theme.of(context).textTheme.titleMedium),
              ),
              for (final card in FareCard.values)
                ListTile(
                  title: Text(s.fareCardName(card)),
                  subtitle: Text(s.fareCardHint(card)),
                  trailing: card == current ? Icon(Icons.check_circle, color: Theme.of(context).colorScheme.primary) : null,
                  selected: card == current,
                  onTap: () => Navigator.of(context).pop(card),
                ),
            ],
          ),
        ),
      ),
    );

/// Lists every plug in [evPlugChoices], one row each with a short hint and a tick on the
/// current one, so more plugs can be added without the Extras panel growing.
Future<String?> showEvPlugPicker(BuildContext context, S s, String current) => showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.only(bottom: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(s.evPlugAsk, style: Theme.of(context).textTheme.titleMedium),
              ),
              for (final plug in evPlugChoices)
                ListTile(
                  title: Text(s.evPlugName(plug)),
                  subtitle: Text(s.evPlugHint(plug)),
                  trailing: plug == current ? Icon(Icons.check_circle, color: Theme.of(context).colorScheme.primary) : null,
                  selected: plug == current,
                  onTap: () => Navigator.of(context).pop(plug),
                ),
            ],
          ),
        ),
      ),
    );
