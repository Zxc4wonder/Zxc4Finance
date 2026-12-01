import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'domain.dart';
import 'finance_codec.dart';
import 'photo_attachment.dart';

class MigrationArchive {
  const MigrationArchive(this.directory, this.finance);
  final Directory directory;
  final LedgerData finance;

  static Future<String> _digest(File file) async =>
      (await sha256.bind(file.openRead()).first).toString();

  static Future<Map<String, File>> _files(Directory directory) async {
    final result = <String, File>{};
    if (!await directory.exists()) return result;
    if (await FileSystemEntity.type(directory.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw const FormatException('备份目录不是普通目录。');
    }
    await for (final item
        in directory.list(recursive: true, followLinks: false)) {
      if (item is Directory) continue;
      if (item is! File) throw const FormatException('旧资料包含无法验证的文件。');
      result[p.relative(item.path, from: directory.path)] = item;
    }
    return result;
  }

  static Future<MigrationArchive> create(
      Directory parent, String source, LedgerData financial) async {
    final old = decodeSnapshot(source);
    final media = Directory(p.join(parent.path, 'recorder-media'));
    final files = await _files(media);
    // Caches and drafts are included so interrupted camera sessions and originals
    // referenced only by a draft survive the retirement of the old photo store.
    final required = [...old.photos];
    final draft = files['picker-draft.json'];
    if (draft != null) {
      if (await draft.length() > 256 * 1024)
        throw const FormatException('相机草稿超过支持范围。');
      final parsed = jsonDecode(await draft.readAsString());
      if (parsed is! Map || parsed['photos'] is! List)
        throw const FormatException('相机草稿不完整。');
      for (final attachment in parsed['photos'] as List) {
        required.add(PhotoAttachment.fromJson(
            Map<String, dynamic>.from(attachment as Map)));
      }
    }

    final root = Directory(p.join(parent.path, 'recorder-migration-backup'));
    await root.create(recursive: true);
    final stage = Directory(p.join(root.path, 'pending'));
    // The SQLite upgrade transaction serializes migrations. A prior incomplete
    // staging copy can be rebuilt from the still-intact legacy source.
    if (await stage.exists()) await stage.delete(recursive: true);
    // A process can die after the immutable archive has been sealed but before
    // SQLite commits. Reuse that generation even if the calendar day changed;
    // a retry must not need a second copy's worth of free disk space.
    await for (final candidate in root.list(followLinks: false)) {
      if (candidate is! Directory ||
          !RegExp(r'^[a-f0-9]{64}$').hasMatch(p.basename(candidate.path)))
        continue;
      final ledger = File(p.join(candidate.path, 'ledger.json'));
      if (!await ledger.exists() || await ledger.readAsString() != source)
        continue;
      final restored = await verify(candidate);
      final info = jsonDecode(
          await File(p.join(candidate.path, 'manifest.json'))
              .readAsString()) as Map;
      final stored = info['files'] as Map;
      if (stored.length != files.length + 2) continue;
      var same = true;
      for (final e in files.entries) {
        final spec = stored['media/${e.key}'];
        if (spec is! Map ||
            spec['bytes'] != await e.value.length() ||
            spec['sha256'] != await _digest(e.value)) {
          same = false;
          break;
        }
      }
      if (same) return MigrationArchive(candidate, restored);
    }
    await stage.create();
    final manifest = <String, Map<String, Object>>{};
    Future<void> describe(String name, File file) async {
      manifest[name] = {
        'bytes': await file.length(),
        'sha256': await _digest(file)
      };
    }

    try {
      for (final entry in files.entries) {
        final name = 'media/${entry.key}';
        final target = File(p.join(stage.path, name));
        await target.parent.create(recursive: true);
        await entry.value.copy(target.path);
        final handle = await target.open(mode: FileMode.append);
        try {
          await handle.flush();
        } finally {
          await handle.close();
        }
        await describe(name, entry.value);
      }
      for (final photo in required) {
        final actual = manifest['media/${photo.relativePath}'];
        if (actual?['sha256'] != photo.sha256 ||
            actual?['bytes'] != photo.byteLength) {
          throw const FormatException('升级备份所需原图缺失或校验失败。');
        }
      }
      for (final entry in {
        'ledger.json': source,
        'finance.json': encodeFinanceBackup(financial)
      }.entries) {
        final file = File(p.join(stage.path, entry.key));
        await file.writeAsString(entry.value, flush: true);
        final bytes = utf8.encode(entry.value);
        manifest[entry.key] = {
          'bytes': bytes.length,
          'sha256': sha256.convert(bytes).toString()
        };
      }
      final sorted = manifest.keys.toList()..sort();
      final text = jsonEncode({
        'format': 'Recorder migration archive',
        'version': 1,
        'files': {for (final name in sorted) name: manifest[name]},
      });
      await File(p.join(stage.path, 'manifest.json'))
          .writeAsString(text, flush: true);
      final target = Directory(
          p.join(root.path, sha256.convert(utf8.encode(text)).toString()));
      await verify(stage, expectedManifest: text);
      if (await target.exists()) {
        await verify(target, expectedManifest: text);
        await stage.delete(recursive: true);
      } else {
        await stage.rename(target.path);
      }
      // Inspect the final named files, including the financial file intended
      // for restoration on another device, before allowing the SQLite cutover.
      final result = await verify(target, expectedManifest: text);
      reconcileLegacy(source, result);
      return MigrationArchive(target, result);
    } finally {
      if (await stage.exists()) await stage.delete(recursive: true);
    }
  }

  static Future<LedgerData> verify(Directory directory,
      {String? expectedManifest}) async {
    final manifestFile = File(p.join(directory.path, 'manifest.json'));
    final text = await manifestFile.readAsString();
    if (expectedManifest != null && text != expectedManifest)
      throw const FormatException('备份清单已变化。');
    if (expectedManifest == null &&
        sha256.convert(utf8.encode(text)).toString() !=
            p.basename(directory.path)) {
      throw const FormatException('升级备份清单校验失败。');
    }
    final decoded = jsonDecode(text) as Map<String, dynamic>;
    if (decoded['format'] != 'Recorder migration archive' ||
        decoded['version'] != 1) {
      throw const FormatException('升级备份格式无效。');
    }
    final expected = decoded['files'] as Map<String, dynamic>;
    final actual = await _files(directory)
      ..remove('manifest.json');
    if (actual.length != expected.length)
      throw const FormatException('升级备份文件数量不符。');
    for (final entry in actual.entries) {
      final spec = expected[entry.key];
      if (spec is! Map ||
          await entry.value.length() != spec['bytes'] ||
          await _digest(entry.value) != spec['sha256']) {
        throw FormatException('升级备份文件校验失败：${entry.key}');
      }
    }
    final source = await actual['ledger.json']!.readAsString();
    decodeSnapshot(source);
    final financial =
        decodeFinanceFile(await actual['finance.json']!.readAsString());
    reconcileLegacy(source, financial);
    return financial;
  }

  /// Only the dedicated upgrade path retires old media. It can resume after
  /// process death, and never deletes a file absent or different in the backup.
  static Future<void> retireMedia(Directory parent, Directory backup) async {
    final media = Directory(p.join(parent.path, 'recorder-media'));
    if (!await media.exists()) return;
    await verify(backup);
    final files = await _files(media);
    final specs = (jsonDecode(
            await File(p.join(backup.path, 'manifest.json')).readAsString())
        as Map)['files'] as Map;
    for (final entry in files.entries) {
      final spec = specs['media/${entry.key}'];
      if (spec is! Map ||
          await entry.value.length() != spec['bytes'] ||
          await _digest(entry.value) != spec['sha256']) {
        throw const FormatException('旧媒体与已验证备份不一致，保留原文件。');
      }
    }
    for (final file in files.values) {
      await file.delete();
    }
    // Remove only empty directories. Unexpected new files cannot be removed.
    final dirs = await media
        .list(recursive: true, followLinks: false)
        .where((e) => e is Directory)
        .cast<Directory>()
        .toList();
    dirs.sort((a, b) => b.path.length.compareTo(a.path.length));
    for (final dir in [...dirs, media]) {
      await dir.delete();
    }
  }
}
