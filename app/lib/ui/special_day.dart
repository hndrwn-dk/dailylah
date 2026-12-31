import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data.dart';
import '../logic.dart';
import '../models.dart';
import '../providers.dart';
import '../special_day.dart';
import 'about.dart' show openExternal;
import 'widgets.dart';

/// "No buses right now" at a stop, or that they have stopped for the night; on a special night with later buses
/// never the last.
String noBusesText(WidgetRef ref) {
  final s = ref.watch(stringsProvider);
  final now = ref.watch(clockProvider).value ?? DateTime.now();
  if (!transitResting(now)) return s.noBusesNow;
  return LateRides.on(ref.watch(specialDaysProvider).value ?? const [], now).anyBus
      ? s.noBusesMayRunLater
      : s.busesResting;
}

/// Public events near home on the holiday of [card]; none without a home.
List<(PublicEvent, double)> _eventsOf(WidgetRef ref, SpecialCard card, int limit) {
  final home = ref.watch(favoritesProvider.select((f) => f.places[PlaceKind.home]));
  final day = specialEventsDay(card);
  if (home == null || !home.hasPosition || day == null) return const [];
  return eventsNear(ref.watch(eventsProvider).value ?? const [], home.lat, home.lng, day, days: 1, limit: limit);
}

/// Today's card about a public holiday or another special day ([SpecialCard]): what it is, up to three facts, and
/// the rest in a sheet.
class SpecialDayCard extends ConsumerWidget {
  const SpecialDayCard({super.key, required this.card, this.noTrip = false, this.trip = false});
  final SpecialCard card;

  /// The holiday switched today's trip off: the card says it instead of the banner.
  final bool noTrip;

  /// Today shows a trip. Without one the weekend card names the events near home already.
  final bool trip;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(stringsProvider);
    final t = Theme.of(context).textTheme;
    final nearby = trip ? _eventsOf(ref, card, 1).firstOrNull : null;
    final rows = [for (final l in specialCardLines(s, card, nearby: nearby)) SpecialRow(l)];
    return Panel(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 4, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.celebration_outlined),
                const SizedBox(width: 10),
                Expanded(child: Semantics(header: true, child: Text(specialTitle(s, card), style: t.titleMedium))),
                IconButton(
                  tooltip: s.specialHide,
                  icon: const Icon(Icons.close),
                  onPressed: () => ref
                      .read(favoritesProvider.notifier)
                      .update((f) => f.copyWith(hiddenDays: withHiddenDay(f.hiddenDays, card.id))),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(specialWhen(s, card, noTrip: noTrip), style: t.bodyMedium),
                  const SizedBox(height: 8),
                  if (CardColumns.splitsAt(context))
                    Row(crossAxisAlignment: CrossAxisAlignment.start, children: [for (final r in rows) Expanded(child: r)])
                  else
                    ...rows,
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      style: TextButton.styleFrom(padding: EdgeInsets.zero, minimumSize: const Size(48, 48)),
                      onPressed: () => showSpecialDaySheet(context, card),
                      child: Text(specialHasClosures(card) ? s.specialMoreClosures : s.specialMore),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One fact of the card or the sheet, read as one by a screen reader.
class SpecialRow extends StatelessWidget {
  const SpecialRow(this.line, {super.key});
  final SpecialLine line;

  @override
  Widget build(BuildContext context) => _FactRow(
        icon: switch (line.icon) {
          SpecialIcon.event => Icons.auto_awesome_outlined,
          SpecialIcon.road => Icons.remove_road,
          SpecialIcon.train => Icons.train_outlined,
          SpecialIcon.bus => Icons.directions_bus_outlined,
          SpecialIcon.holiday => Icons.event_available_outlined,
        },
        title: line.title,
        sub: line.sub,
        lines: line.lines,
      );
}

class _FactRow extends StatelessWidget {
  const _FactRow({required this.icon, required this.title, required this.sub, this.lines = const [], this.onTap});
  final IconData icon;
  final String title, sub;
  final List<String> lines;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final row = Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(padding: const EdgeInsets.only(top: 1), child: Icon(icon, size: 20, color: t.bodySmall?.color)),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (lines.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Wrap(spacing: 6, runSpacing: 4, children: [for (final l in lines) LineChip(l, dense: true)]),
                  ),
                Text(title, style: t.titleSmall),
                if (sub.isNotEmpty) Text(sub, style: t.bodySmall),
              ],
            ),
          ),
        ],
      ),
    );
    return MergeSemantics(
      child: onTap == null
          ? row
          : InkWell(
              onTap: onTap,
              child: ConstrainedBox(constraints: const BoxConstraints(minHeight: 48), child: row),
            ),
    );
  }
}

Future<void> showSpecialDaySheet(BuildContext context, SpecialCard card) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => SpecialDaySheet(card: card),
    );

/// Everything known about a special day, with the official pages it comes from.
class SpecialDaySheet extends ConsumerWidget {
  const SpecialDaySheet({super.key, required this.card});
  final SpecialCard card;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(stringsProvider);
    final t = Theme.of(context).textTheme;
    final events = _eventsOf(ref, card, 5);
    final links = [for (final d in card.extras) ...d.links];
    Widget head(String x) => Padding(
          padding: const EdgeInsets.only(top: 14, bottom: 4),
          child: Semantics(header: true, child: Text(x, style: t.titleMedium)),
        );
    void open(Uri url) => openExternal(context, url, s.cannotOpen(url.host));

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: card.extras.isEmpty ? 0.6 : 0.95,
      maxChildSize: 0.95,
      builder: (context, controller) => ListView(
        controller: controller,
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: [
          Semantics(header: true, child: Text(specialTitle(s, card), style: t.titleLarge)),
          Text(specialWhen(s, card), style: t.bodySmall),
          for (final (title, rows) in specialSheet(s, card)) ...[
            head(title),
            for (final l in rows) SpecialRow(l),
          ],
          if (events.isNotEmpty) ...[
            head(s.eventsNearby),
            for (final (e, d) in events)
              _FactRow(
                icon: Icons.event_outlined,
                title: e.name,
                sub: [
                  if (e.when.isNotEmpty) e.when,
                  if (e.place.isNotEmpty) e.place,
                  s.metres(d),
                  if (e.free) s.freeEvent,
                ].join(' · '),
                onTap: switch (e.link) {
                  final link? => () => open(link),
                  null => null,
                },
              ),
            Text(s.eventsFrom({for (final (e, _) in events) e.source}.join(' and ')), style: t.bodySmall),
          ],
          if (links.isNotEmpty) ...[
            head(s.officialPages),
            for (final l in links)
              _FactRow(
                icon: Icons.open_in_new,
                title: l.name,
                sub: l.url.host.replaceFirst('www.', ''),
                onTap: () => open(l.url),
              ),
          ],
          if (specialChecked(card) case final at?) ...[
            const SizedBox(height: 8),
            Text(s.specialChecked(at), style: t.bodySmall),
          ],
        ],
      ),
    );
  }
}
