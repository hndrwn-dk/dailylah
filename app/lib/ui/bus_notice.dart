import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../notices.dart';
import '../providers.dart';
import 'widgets.dart';

/// "Bus 10 is diverted and skips 2 stops. Your stop is not one of them." for each diversion about [services] at the stop [board]:
/// under its bus board, only while one is in force. A tap opens the full message.
class BusNotices extends ConsumerWidget {
  const BusNotices({super.key, required this.services, required this.board, this.alight = const {}});
  final Iterable<String> services;
  final String board;

  /// The stop to get off at, by service.
  final Map<String, String> alight;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final found = busNoticesFor(ref.watch(busNoticesProvider), services, board: board, alight: alight);
    if (found.isEmpty) return const SizedBox.shrink();
    final s = ref.watch(stringsProvider);
    final stops = ref.watch(busStopsByCodeProvider);
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final f in found)
            AlertBanner(
              icon: Icons.alt_route,
              text: switch (f.effect) {
                BusNoticeEffect.skipsBoard => s.busSkipsThisStop(f.services),
                BusNoticeEffect.skipsAlight => s.busSkipsYourStop(
                    f.services,
                    [
                      for (final x in f.services)
                        if (alight[x] case final c? when f.notice.skipped.contains(c)) stops[c]?.name ?? c,
                    ].first),
                BusNoticeEffect.otherStops => s.busSkipsOther(f.services, f.notice.skipped.length),
                BusNoticeEffect.unknown => s.busDiverted(f.services),
              },
              onTap: () => showModalBottomSheet<void>(
                context: context,
                isScrollControlled: true,
                showDragHandle: true,
                builder: (_) => BusNoticeSheet(notice: f.notice, services: f.services),
              ),
            ),
        ],
      ),
    );
  }
}

/// The whole message about a diversion, when it was posted and the stops it skips, by name.
class BusNoticeSheet extends ConsumerWidget {
  const BusNoticeSheet({super.key, required this.notice, required this.services});
  final BusNotice notice;
  final List<String> services;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(stringsProvider);
    final t = Theme.of(context).textTheme;
    final stops = ref.watch(busStopsByCodeProvider);
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(header: true, child: Text(s.busNoticeTitle(services), style: t.titleLarge)),
            if (notice.at case final at?) Text(s.noticePosted(at, ref.watch(clockProvider).value ?? DateTime.now()), style: t.bodySmall),
            const SizedBox(height: 12),
            Text(notice.text, style: t.bodyMedium),
            if (notice.skipped.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text(s.busStopsSkipped, style: t.titleSmall),
              for (final c in notice.skipped)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text([if (stops[c] case final x?) x.name, c].join(' · '), style: t.bodyMedium),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
