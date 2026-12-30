import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';

import '../l10n.dart';
import '../logic.dart';
import '../models.dart';
import '../providers.dart';
import 'about.dart';
import 'more_settings.dart';
import 'setup.dart';
import 'theme.dart';
import 'widgets.dart';

/// More: setup, family share, the ways to Alerts and Extras (more_settings.dart), appearance and about.
class MorePage extends ConsumerWidget {
  const MorePage({super.key, this.controller});

  /// Main list scroll, owned by the shell.
  final ScrollController? controller;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(stringsProvider);
    final fav = ref.watch(favoritesProvider);
    final notifier = ref.read(favoritesProvider.notifier);
    final extras = extraMarks(fav);

    return Scaffold(
      body: ListView(
        controller: controller,
        padding: EdgeInsets.only(bottom: navClearance(context)),
        children: [
          HeroHeader(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(height: 8),
                PageTitle(s.tabMore),
                const SizedBox(height: 8),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            child: CardColumns(
              children: [
                SectionTitle(s.yourSetup),
                TileGrid(
                  children: [
                    SettingTile(
                      icon: Icons.tune,
                      title: s.editSetup,
                      onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SetupPage())),
                    ),
                    SettingTile(
                      icon: Icons.qr_code_2,
                      title: s.familyShare,
                      subtitle: s.familyShareSub,
                      onTap: () =>
                          Navigator.of(context).push(MaterialPageRoute(builder: (_) => const FamilySharePage())),
                    ),
                  ],
                ),
                SectionTitle(s.alertsAndExtras),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SettingsHub(
                      icon: Icons.notifications_outlined,
                      title: s.alertsTitle,
                      subtitle: '${s.alertsOn(alertsOn(fav), NoteKind.values.length)} · ${s.alertLimitShort(fav.alertLimit)}',
                      marks: [for (final k in alertOrder) (alertIcon(k), alertOn(fav, k))],
                      onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AlertsPage())),
                    ),
                    const SizedBox(height: 12),
                    SettingsHub(
                      icon: Icons.widgets_outlined,
                      title: s.extras,
                      subtitle: '${s.alertsOn(extras.where((x) => x.$2).length, extras.length)} · ${s.fareCardShort(fav.fareCard)}',
                      marks: extras,
                      onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ExtrasPage())),
                    ),
                    const SizedBox(height: 12),
                  ],
                ),
                SectionTitle(s.theApp),
                TileGrid(
                  children: [
                    SettingTile(
                      icon: Icons.contrast,
                      title: s.appearance,
                      subtitle: s.appearanceName(fav.theme),
                      onTap: () async {
                        final theme = await showAppearancePicker(context, s, fav.theme);
                        if (theme != null) notifier.update((f) => f.copyWith(theme: theme));
                      },
                    ),
                    SettingTile(
                      icon: Icons.info_outline,
                      title: s.about,
                      subtitle: s.aboutSubWith(appVersion),
                      onTap: () =>
                          Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AboutDailyLahPage())),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Tiles side by side on More: two columns, one when a tile would be too narrow for whole words
/// at this width and text size (`tileColumns`). Tiles in a row are the same width and height.
/// With [wideMinWidth], all tiles share one row when each would be at least that wide (times
/// the text scale): the totals of History on a foldable or tablet.
class TileGrid extends StatelessWidget {
  const TileGrid({super.key, required this.children, this.wideMinWidth, this.minTileWidth = tileMinWidth});
  final List<Widget> children;
  final double? wideMinWidth;

  /// The narrowest a tile may be at 100% text before the grid goes to one column.
  final double minTileWidth;

  @override
  Widget build(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).scale(1);
    return LayoutBuilder(builder: (context, box) {
      final n = children.length;
      final oneRow = wideMinWidth != null && n > 2 && (box.maxWidth - _tileGap * (n - 1)) / n >= wideMinWidth! * scale;
      final cols = oneRow ? n : tileColumns(box.maxWidth, scale, minTileWidth);
      return Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < children.length; i += cols)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var j = i; j < i + cols; j++) ...[
                        if (j > i) const SizedBox(width: _tileGap),
                        Expanded(child: j < children.length ? children[j] : const SizedBox()),
                      ],
                    ],
                  ),
                ),
              ),
          ],
        ),
      );
    });
  }
}

const _tileGap = 12.0;

/// The narrowest a tile may be at 100% text for its longest words ("disruption", "Appearance")
/// to stay whole; it grows with the text size.
const tileMinWidth = 120.0;

/// Columns of a [TileGrid] that is [width] wide at this text scale: two while each tile keeps
/// [tileMinWidth] times the scale, else one. So a 360 dp phone has two up to 130% text, a 320 dp
/// phone up to 110%, and 200% text is always one.
int tileColumns(double width, double textScale, [double minWidth = tileMinWidth]) =>
    (width - _tileGap) / 2 >= minWidth * textScale ? 2 : 1;

/// A tile on More that opens something: raised, with a chevron.
class SettingTile extends StatelessWidget {
  const SettingTile({super.key, required this.icon, required this.title, this.subtitle, required this.onTap});
  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return RaisedSetting(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 84),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                SettingChip(icon),
                const Spacer(),
                Icon(Icons.chevron_right, color: DL.muted(context)),
              ],
            ),
            const SizedBox(height: 10),
            Text(title, style: t.titleSmall),
            if (subtitle != null) ...[
              const SizedBox(height: 2),
              Text(subtitle!, style: t.bodySmall?.copyWith(color: DL.muted(context))),
            ],
          ],
        ),
      ),
    );
  }
}

/// Family share: the sender picks what goes in the code (QR or text); the receiver picks
/// what to take, and places they already saved are only replaced when they tick them.
/// Nothing goes through a server.
class FamilySharePage extends ConsumerStatefulWidget {
  const FamilySharePage({super.key});

  @override
  ConsumerState<FamilySharePage> createState() => _FamilySharePageState();
}

class _FamilySharePageState extends ConsumerState<FamilySharePage> {
  final _ctrl = TextEditingController();
  ShareChoice _choice = const ShareChoice();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _import() async {
    final s = ref.read(stringsProvider);
    final messenger = ScaffoldMessenger.of(context);
    final imp = readShareCode(_ctrl.text);
    if (imp == null) {
      messenger.showSnackBar(SnackBar(content: Text(s.importInvalid)));
      return;
    }
    final current = ref.read(favoritesProvider);
    final conflicts = shareConflicts(imp, current);
    final picked = await showModalBottomSheet<(Set<PlaceKind>, bool, bool)>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _ImportSheet(imp: imp, conflicts: conflicts),
    );
    if (picked == null) return;
    final (take, lines, hawkers) = picked;
    await ref
        .read(favoritesProvider.notifier)
        .update((f) => applyShare(f, imp, take: take, lines: lines, hawkers: hawkers));
    _ctrl.clear();
    messenger.showSnackBar(SnackBar(content: Text(s.importDone)));
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(stringsProvider);
    final fav = ref.watch(favoritesProvider);
    final t = Theme.of(context).textTheme;
    final kinds = [for (final k in const [PlaceKind.home, PlaceKind.school, PlaceKind.work]) if (fav.places.containsKey(k)) k];
    final choice = _choice.copyWith(places: _choice.places.where(kinds.contains).toSet());
    final empty = choice.places.isEmpty && !choice.lines && !(choice.hawkers && fav.hawkers.isNotEmpty);
    final code = !fav.isSetUp || empty ? null : encodeShareCode(fav, choice);
    return Scaffold(
      appBar: AppBar(title: Text(s.familyShare)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(s.familyShareIntro, style: t.bodyMedium),
          const SizedBox(height: 16),
          if (!fav.isSetUp)
            Panel(child: EmptyNote(s.pickHomeFirst))
          else ...[
            Text(s.shareInclude, style: t.titleSmall),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final k in kinds)
                  FilterChip(
                    label: Text(s.placeLabel(k.name)),
                    selected: choice.places.contains(k),
                    onSelected: (on) => setState(() => _choice = _choice.copyWith(
                          places: on ? {..._choice.places, k} : ({..._choice.places}..remove(k)),
                        )),
                  ),
                FilterChip(
                  label: Text(s.shareLinesTimes),
                  selected: choice.lines,
                  onSelected: (on) => setState(() => _choice = _choice.copyWith(lines: on)),
                ),
                if (fav.hawkers.isNotEmpty)
                  FilterChip(
                    label: Text(s.shareHawkers),
                    selected: choice.hawkers,
                    onSelected: (on) => setState(() => _choice = _choice.copyWith(hawkers: on)),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            if (code == null)
              Panel(child: EmptyNote(s.shareNothing))
            else
              Panel(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(20)),
                        child: QrImageView(
                          data: code,
                          size: 220,
                          eyeStyle: const QrEyeStyle(eyeShape: QrEyeShape.square, color: DL.ink),
                          dataModuleStyle:
                              const QrDataModuleStyle(dataModuleShape: QrDataModuleShape.square, color: DL.ink),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                              icon: const Icon(Icons.copy),
                              label: Text(s.copyCode),
                              onPressed: () async {
                                await Clipboard.setData(ClipboardData(text: code));
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s.codeCopied)));
                                }
                              },
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: FilledButton.icon(
                              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                              icon: const Icon(Icons.share),
                              label: Text(s.shareCode),
                              onPressed: () => SharePlus.instance.share(ShareParams(text: code, subject: 'DailyLah')),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
          ],
          SectionTitle(s.importCode),
          TextField(
            controller: _ctrl,
            minLines: 2,
            maxLines: 4,
            decoration: InputDecoration(hintText: s.pasteCode),
          ),
          const SizedBox(height: 12),
          FilledButton.tonal(onPressed: _import, child: Text(s.importCode)),
        ],
      ),
    );
  }
}

/// Lets the receiver tick what to take from a code. New places are ticked; places that
/// would replace one they saved are not, and say so.
class _ImportSheet extends ConsumerStatefulWidget {
  const _ImportSheet({required this.imp, required this.conflicts});
  final ShareImport imp;
  final Set<PlaceKind> conflicts;

  @override
  ConsumerState<_ImportSheet> createState() => _ImportSheetState();
}

class _ImportSheetState extends ConsumerState<_ImportSheet> {
  late final Set<PlaceKind> _take = widget.imp.places.keys.where((k) => !widget.conflicts.contains(k)).toSet();
  late bool _lines = widget.imp.lines != null;
  late bool _hawkers = widget.imp.hawkers.isNotEmpty;

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(stringsProvider);
    final t = Theme.of(context).textTheme;
    final imp = widget.imp;
    final nothing = _take.isEmpty && !_lines && !_hawkers;
    return SafeArea(
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(s.importWhat, style: t.titleMedium),
          ),
          for (final e in imp.places.entries)
            CheckboxListTile(
              value: _take.contains(e.key),
              onChanged: (on) => setState(() => on == true ? _take.add(e.key) : _take.remove(e.key)),
              title: Text(s.placeLabel(e.key.name)),
              subtitle: Text([
                if (e.value.address case final a? when a.isNotEmpty) a,
                if (widget.conflicts.contains(e.key)) s.replacesYours(s.placeLabel(e.key.name).toLowerCase()),
              ].join(' · ')),
            ),
          if (imp.lines != null)
            CheckboxListTile(
              value: _lines,
              onChanged: (on) => setState(() => _lines = on ?? false),
              title: Text(s.shareLinesTimes),
              subtitle: imp.lines!.isEmpty ? null : Text(imp.lines!.map(s.lineName).join(', ')),
            ),
          if (imp.hawkers.isNotEmpty)
            CheckboxListTile(
              value: _hawkers,
              onChanged: (on) => setState(() => _hawkers = on ?? false),
              title: Text(s.shareHawkers),
              subtitle: Text(s.hawkersCount(imp.hawkers.length)),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
              onPressed: nothing ? null : () => Navigator.of(context).pop((_take, _lines, _hawkers)),
              child: Text(s.importSelected),
            ),
          ),
        ],
      ),
    );
  }
}

/// Light, dark or follow the phone. Returns the picked Favorites.theme, or null.
Future<String?> showAppearancePicker(BuildContext context, S s, String current) => showModalBottomSheet<String>(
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
                child: Text(s.appearanceAsk, style: Theme.of(context).textTheme.titleMedium),
              ),
              for (final theme in appearanceChoices)
                ListTile(
                  title: Text(s.appearanceName(theme)),
                  subtitle: Text(s.appearanceHint(theme)),
                  trailing: theme == current ? Icon(Icons.check_circle, color: Theme.of(context).colorScheme.primary) : null,
                  selected: theme == current,
                  onTap: () => Navigator.of(context).pop(theme),
                ),
            ],
          ),
        ),
      ),
    );
