import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

/// Opens the phone's share sheet with [csv] as a file called [name]. The rider picks where it goes;
/// nothing is sent by the app itself.
typedef ShareCsv = Future<void> Function(String name, String csv);

/// Replaced in tests.
final shareCsvProvider = Provider<ShareCsv>((ref) => _shareCsv);

/// Where the file is written, in the app's private cache, and where the share plugin puts the copy
/// the receiving app reads (it empties that folder at the next share).
const _folder = 'export', _pluginFolder = 'share_plus';

Future<void> _shareCsv(String name, String csv) async {
  final dir = Directory('${(await getTemporaryDirectory()).path}/$_folder');
  await dir.create(recursive: true);
  final file = File('${dir.path}/$name');
  try {
    // With a byte order mark: without it Excel reads Chinese names wrong.
    await file.writeAsBytes([0xEF, 0xBB, 0xBF, ...utf8.encode(csv)], flush: true);
    await SharePlus.instance.share(ShareParams(files: [XFile(file.path, mimeType: 'text/csv')], subject: name));
  } finally {
    await _delete(dir);
  }
}

/// "Delete all my history" also deletes what was made from it: the last exported file.
Future<void> clearExports() async {
  try {
    final tmp = (await getTemporaryDirectory()).path;
    for (final f in const [_folder, _pluginFolder]) {
      await _delete(Directory('$tmp/$f'));
    }
  } on Object catch (e) {
    debugPrint('no export to delete: $e');
  }
}

Future<void> _delete(Directory dir) async {
  try {
    if (await dir.exists()) await dir.delete(recursive: true);
  } on FileSystemException catch (e) {
    debugPrint('export not deleted: $e');
  }
}
