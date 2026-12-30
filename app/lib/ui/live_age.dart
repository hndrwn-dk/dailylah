import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../logic.dart';
import '../providers.dart';
import 'theme.dart';

/// "No connection · updated 7:12 AM" under a reading that may no longer hold (`liveAge`). Nothing while
/// the reading is fresh, so a card only says it when it matters.
class LiveAgeLine extends ConsumerWidget {
  const LiveAgeLine(this.age, {super.key, this.ink = false, this.padding = const EdgeInsets.only(top: 6)});
  final LiveAge? age;

  /// On a sticker surface (sky, amber), whose text stays ink in dark mode too.
  final bool ink;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final age = this.age;
    if (age == null) return const SizedBox.shrink();
    final s = ref.watch(stringsProvider);
    final color = ink ? DL.ink.withValues(alpha: 0.75) : DL.muted(context);
    return Padding(
      padding: padding,
      child: Row(
        children: [
          Icon(age.why == LiveGap.waiting ? Icons.schedule : Icons.cloud_off_outlined, size: 15, color: color),
          const SizedBox(width: 6),
          Flexible(
            child: Text(s.liveAge(age), style: Theme.of(context).textTheme.bodySmall?.copyWith(color: color)),
          ),
        ],
      ),
    );
  }
}

/// Under a list with free lots: how old they are when they cannot be refreshed, or that there are none to show.
class LotsAgeLine extends ConsumerWidget {
  const LotsAgeLine({super.key, this.padding = const EdgeInsets.only(top: 6)});
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lots = ref.watch(carparkBodyProvider);
    final now = ref.watch(clockProvider).value ?? DateTime.now();
    if (lots.value != null) return LiveAgeLine(asyncLiveAge(lots, now), padding: padding);
    if (!lots.hasError) return const SizedBox.shrink();
    final color = DL.muted(context);
    return Padding(
      padding: padding,
      child: Row(
        children: [
          Icon(Icons.cloud_off_outlined, size: 15, color: color),
          const SizedBox(width: 6),
          Flexible(
            child: Text(ref.watch(stringsProvider).lotsUnavailable,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(color: color)),
          ),
        ],
      ),
    );
  }
}
