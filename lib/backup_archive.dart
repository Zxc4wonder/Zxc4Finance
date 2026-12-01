import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/foundation.dart';

import 'domain.dart';
import 'photo_attachment.dart';
import 'photo_store.dart';

/// Validate every original and its manifest before projecting an old package to
/// finance. Imported photos and journals are never installed in the live app.
Future<String> readVerifiedLegacyArchive(File source) =>
    compute(_readArchive, {'source': source.path});

class PreparedBackup {
  PreparedBackup(this.data,
      {required this.legacy, this.media, this.leases = const []});
  final LedgerData data;
  final bool legacy;
  final PhotoStore? media;
  final List<PhotoAttachment> leases;
  Future<void> dispose(LedgerData saved) async {
    media?.release(leases);
    try {
      await media?.collect(saved);
    } catch (_) {}
  }
}

/// Versioned ZIP container. Entries are stored (not deflated): photos already
/// compress well, and this bounded format avoids unbounded decompression.
class BackupArchive {
  BackupArchive(this.media);
  final PhotoStore media;

  Future<File> export(LedgerData data) async {
    final snapshot = encodeSnapshot(data);
    decodeSnapshot(snapshot);
    final unique = {for (final photo in data.photos) photo.relativePath: photo};
    media.retain(unique.values);
    try {
      if (unique.length > 4096)
        throw const FormatException('一次备份最多 4096 个原始照片文件');
      var size = utf8.encode(snapshot).length;
      for (final photo in unique.values) {
        size += photo.byteLength;
        await media.verify(photo, force: true);
      }
      // Keep headroom for the manifest and ZIP directory.
      if (size > maxArchiveBytes - 2 * 1024 * 1024) {
        throw const FormatException('完整备份超过 512 MiB，本次未导出');
      }
      final output = await media.temporary('zip');
      try {
        await compute(_writeArchive, {
          'output': output.path,
          'snapshot': snapshot,
          'photos': [
            for (final photo in unique.values)
              {'source': media.original(photo).path, ...photo.toJson()}
          ]
        });
        return output;
      } catch (_) {
        if (await output.exists()) await output.delete();
        rethrow;
      }
    } finally {
      media.release(unique.values);
    }
  }

  Future<PreparedBackup> prepare(File source) async {
    final extracted =
        await Directory((await media.temporary('restore')).path).create();
    final leases = <PhotoAttachment>[];
    try {
      final snapshot = await compute(
          _readArchive, {'source': source.path, 'directory': extracted.path});
      final data = decodeSnapshot(snapshot);
      final unique = {
        for (final photo in data.photos) photo.relativePath: photo
      };
      // Preparing only adds immutable files with draft leases. It neither
      // commits a ledger nor removes files referenced by the current ledger.
      for (final photo in unique.values) {
        await media.importVerified(
            File('${extracted.path}/${photo.relativePath}'), photo);
        leases.add(photo);
      }
      return PreparedBackup(data, legacy: false, media: media, leases: leases);
    } catch (_) {
      media.release(leases);
      rethrow;
    } finally {
      await extracted.delete(recursive: true);
    }
  }
}

Future<void> _writeArchive(Map<String, Object?> request) async {
  final snapshot = utf8.encode(request['snapshot'] as String);
  final files = (request['photos'] as List).cast<Map>();
  final manifest = utf8.encode(jsonEncode({
    'format': 'Recorder',
    'version': 1,
    'ledger': {
      'path': 'ledger.json',
      'bytes': snapshot.length,
      'sha256': crypto.sha256.convert(snapshot).toString()
    },
    'photos': [
      for (final file in files)
        {
          'path': file['relativePath'],
          'bytes': file['byteLength'],
          'sha256': file['sha256']
        }
    ],
  }));
  final encoder = ZipFileEncoder();
  encoder.create(request['output'] as String, level: ZipFileEncoder.store);
  try {
    encoder.addArchiveFile(
        ArchiveFile('manifest.json', manifest.length, manifest)
          ..compression = CompressionType.none);
    encoder.addArchiveFile(ArchiveFile('ledger.json', snapshot.length, snapshot)
      ..compression = CompressionType.none);
    for (final file in files) {
      encoder.addArchiveFile(ArchiveFile.stream(file['relativePath'] as String,
          InputFileStream(file['source'] as String))
        ..compression = CompressionType.none);
    }
  } finally {
    await encoder.close();
  }
  if (File(request['output'] as String).lengthSync() > maxArchiveBytes) {
    throw const FormatException('完整备份超过 512 MiB');
  }
}

String _readArchive(Map<String, String> request) {
  final source = File(request['source']!);
  final length = source.lengthSync();
  if (length < 22 || length > maxArchiveBytes) {
    throw const FormatException('完整备份为空、损坏或超过 512 MiB');
  }
  // Our writer has no ZIP comment, ZIP64, or multi-volume archives. Bound the
  // central directory before the library allocates its entry objects.
  final handle = source.openSync();
  late ByteData tail;
  try {
    handle.setPositionSync(length - 22);
    tail = ByteData.sublistView(handle.readSync(22));
  } finally {
    handle.closeSync();
  }
  int u16(int n) => tail.getUint16(n, Endian.little);
  int u32(int n) => tail.getUint32(n, Endian.little);
  if (u32(0) != 0x06054b50 ||
      u16(4) != 0 ||
      u16(6) != 0 ||
      u16(8) != u16(10) ||
      u16(10) < 2 ||
      u16(10) > 4098 ||
      u32(12) > 1024 * 1024 ||
      u32(16) + u32(12) != length - 22 ||
      u16(20) != 0) {
    throw const FormatException('请选择支持的完整备份 ZIP 文件');
  }
  final input = InputFileStream(source.path);
  try {
    final directory = ZipDirectory()..read(input);
    if (directory.fileHeaders.length != u16(10))
      throw const FormatException('备份目录不完整');
    final names = <String>{};
    var total = 0;
    for (final header in directory.fileHeaders) {
      final name = header.filename;
      final allowed = name == 'manifest.json' ||
          name == 'ledger.json' ||
          RegExp(r'^photos/[a-f0-9]{64}\.(jpg|png|webp)$').hasMatch(name);
      final maximum = name == 'manifest.json'
          ? 1024 * 1024
          : name == 'ledger.json'
              ? maxBackupBytes
              : maxPhotoBytes;
      if (!allowed ||
          !names.add(name) ||
          header.compressionMethod != 0 ||
          header.generalPurposeBitFlag & 1 != 0 ||
          header.externalFileAttributes >> 16 & 0xf000 == 0xa000 ||
          header.uncompressedSize <= 0 ||
          header.uncompressedSize > maximum ||
          header.compressedSize != header.uncompressedSize ||
          header.file?.filename != name ||
          header.file?.compressionMethod != CompressionType.none ||
          header.file?.uncompressedSize != header.uncompressedSize) {
        throw const FormatException('备份包含无效、重复、加密或不支持的文件');
      }
      total += header.uncompressedSize;
      if (total > maxArchiveBytes)
        throw const FormatException('备份内容超过 512 MiB');
    }
    final archive = ZipDecoder().decodeStream(input);
    Uint8List read(String name) {
      final entry = archive.find(name);
      if (entry == null || !entry.isFile || entry.isSymbolicLink)
        throw const FormatException('备份缺少必要文件');
      final bytes = entry.readBytes();
      if (bytes == null ||
          bytes.length != entry.size ||
          getCrc32(bytes) != entry.crc32) {
        throw const FormatException('备份文件校验失败');
      }
      return bytes;
    }

    final dynamic manifest = jsonDecode(utf8.decode(read('manifest.json')));
    if (manifest is! Map ||
        manifest['format'] != 'Recorder' ||
        manifest['version'] != 1 ||
        manifest['ledger'] is! Map ||
        manifest['photos'] is! List) {
      throw const FormatException('备份清单格式或版本无效');
    }
    final ledger = read('ledger.json');
    void check(Map spec, String path, Uint8List bytes) {
      if (spec['path'] != path ||
          spec['bytes'] != bytes.length ||
          spec['sha256'] != crypto.sha256.convert(bytes).toString()) {
        throw const FormatException('备份内容与清单不一致');
      }
    }

    check(manifest['ledger'] as Map, 'ledger.json', ledger);
    final snapshot = utf8.decode(ledger);
    final data = decodeSnapshot(snapshot);
    final photos = {for (final photo in data.photos) photo.relativePath: photo};
    final specs = manifest['photos'] as List;
    if (specs.length != photos.length || names.length != photos.length + 2) {
      throw const FormatException('照片缺失或备份包含多余文件');
    }
    final seen = <String>{};
    for (final dynamic spec in specs) {
      if (spec is! Map ||
          spec['path'] is! String ||
          !seen.add(spec['path'] as String)) {
        throw const FormatException('照片清单无效或重复');
      }
      final path = spec['path'] as String;
      final photo = photos[path];
      if (photo == null) throw const FormatException('照片没有对应的随记');
      final bytes = read(path);
      check(spec, path, bytes);
      if (bytes.length != photo.byteLength || spec['sha256'] != photo.sha256) {
        throw const FormatException('随记照片与备份不一致');
      }
      final destination = request['directory'];
      if (destination != null) {
        final target = File('$destination/$path');
        target.parent.createSync(recursive: true);
        target.writeAsBytesSync(bytes, flush: true);
      }
      archive.find(path)!.clear();
    }
    return snapshot;
  } finally {
    input.closeSync();
  }
}
