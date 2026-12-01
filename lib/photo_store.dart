import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

import 'domain.dart';
import 'photo_attachment.dart';

/// Private originals use content-addressed names. Draft leases keep cleanup
/// from removing a newly selected photo while another screen saves the ledger.
class PhotoStore {
  PhotoStore(Directory? root) : _root = root;
  final Directory? _root;
  Directory get root =>
      _root ?? (throw UnsupportedError('此预览不使用 Android 私有文件目录'));
  final Map<String, int> _leases = {};
  final Map<String, String> _verified = {};

  File original(PhotoAttachment photo) =>
      File(p.join(root.path, photo.relativePath));
  File thumbnail(PhotoAttachment photo) =>
      File(p.join(root.path, 'thumbs', '${photo.sha256}.jpg'));
  File preview(PhotoAttachment photo) =>
      File(p.join(root.path, 'previews', '${photo.sha256}.jpg'));

  Future<File> temporary(String suffix) async {
    final dir = Directory(p.join(root.path, 'work'));
    await dir.create(recursive: true);
    return File(p.join(dir.path, '${newId()}.$suffix'));
  }

  Future<PhotoAttachment> importStream(Stream<List<int>> stream,
      {required String noteId, required int order}) async {
    final temp = await temporary('image');
    try {
      await copyBounded(stream, temp, maxPhotoBytes);
      final prepared = await compute(_preparePhoto, temp.path);
      final photo = PhotoAttachment(
          id: newId(),
          noteId: noteId,
          order: order,
          sha256: prepared['sha256'] as String,
          byteLength: prepared['byteLength'] as int,
          extension: prepared['extension'] as String,
          width: prepared['width'] as int,
          height: prepared['height'] as int,
          capturedLocal: prepared['capturedLocal'] as String?,
          capturedOffsetMinutes: prepared['capturedOffsetMinutes'] as int?);
      await _install(temp, photo, prepared);
      return photo;
    } finally {
      if (await temp.exists()) await temp.delete();
    }
  }

  Future<void> importVerified(File source, PhotoAttachment expected) async {
    final prepared = await compute(_preparePhoto, source.path);
    if (prepared['sha256'] != expected.sha256 ||
        prepared['byteLength'] != expected.byteLength ||
        prepared['extension'] != expected.extension ||
        prepared['width'] != expected.width ||
        prepared['height'] != expected.height) {
      throw const FormatException('备份照片与清单不一致，未恢复。');
    }
    await _install(source, expected, prepared);
  }

  Future<void> _install(
      File source, PhotoAttachment photo, Map<String, Object?> prepared) async {
    final target = original(photo);
    await target.parent.create(recursive: true);
    // An interrupted import may have left an orphan. Only verified identical
    // bytes may be reused. Never overwrite an existing original on failure.
    if (await target.exists()) {
      await verify(photo);
    } else {
      final partial = File('${target.path}.${newId()}.partial');
      try {
        await source.copy(partial.path);
        await partial.rename(target.path);
      } finally {
        if (await partial.exists()) await partial.delete();
      }
    }
    _leases.update(photo.relativePath, (n) => n + 1, ifAbsent: () => 1);
    try {
      await _writeDerivative(
          thumbnail(photo), prepared['thumbnail'] as Uint8List);
      await _writeDerivative(preview(photo), prepared['preview'] as Uint8List);
    } catch (_) {
      release([photo]);
      rethrow;
    }
  }

  Future<void> _writeDerivative(File file, Uint8List bytes) async {
    if (await file.exists()) return;
    await file.parent.create(recursive: true);
    final partial = File('${file.path}.${newId()}.partial');
    try {
      await partial.writeAsBytes(bytes, flush: true);
      await partial.rename(file.path);
    } finally {
      if (await partial.exists()) await partial.delete();
    }
  }

  Future<void> verify(PhotoAttachment photo, {bool force = false}) async {
    final file = original(photo);
    final stat = await file.stat();
    if (stat.type != FileSystemEntityType.file ||
        stat.size != photo.byteLength) {
      throw const FormatException('照片文件缺失或大小不符，请保留原数据并检查备份。');
    }
    final stamp = '${stat.size}:${stat.modified.microsecondsSinceEpoch}';
    if (!force && _verified[photo.relativePath] == stamp) return;
    final digest = await crypto.sha256.bind(file.openRead()).first;
    if (digest.toString() != photo.sha256) {
      throw const FormatException('照片校验失败，请保留原数据并检查备份。');
    }
    _verified[photo.relativePath] = stamp;
  }

  Future<File> displayFile(PhotoAttachment photo, {bool full = false}) async {
    final target = full ? preview(photo) : thumbnail(photo);
    if (!await target.exists()) {
      await verify(photo);
      final prepared = await compute(_preparePhoto, original(photo).path);
      await _writeDerivative(
          target, prepared[full ? 'preview' : 'thumbnail'] as Uint8List);
    }
    return target;
  }

  Future<Uint8List> displayBytes(PhotoAttachment photo,
          {bool full = false}) async =>
      (await displayFile(photo, full: full)).readAsBytes();

  Future<Uint8List> originalBytes(PhotoAttachment photo) =>
      original(photo).readAsBytes();

  void retain(Iterable<PhotoAttachment> photos) {
    for (final photo in photos) {
      _leases.update(photo.relativePath, (n) => n + 1, ifAbsent: () => 1);
    }
  }

  void release(Iterable<PhotoAttachment> photos) {
    for (final photo in photos) {
      final n = _leases[photo.relativePath] ?? 0;
      if (n <= 1) {
        _leases.remove(photo.relativePath);
      } else {
        _leases[photo.relativePath] = n - 1;
      }
    }
  }

  /// Only call with a successfully loaded/committed snapshot. Never collect
  /// after a read error or before the SQLite transaction has committed.
  Future<void> collect(LedgerData saved) async {
    final keep = {...saved.photos.map((p) => p.relativePath), ..._leases.keys};
    final draft = File(p.join(root.path, 'picker-draft.json'));
    // A process restart loses the in-memory leases. Protect the durable picker
    // draft before any unrelated ledger/recurring save can collect its photos.
    if (await draft.exists()) {
      if (await draft.length() > 256 * 1024) return;
      final dynamic decoded = jsonDecode(await draft.readAsString());
      if (decoded is! Map || decoded['photos'] is! List) return;
      for (final dynamic value in decoded['photos'] as List) {
        final photo =
            PhotoAttachment.fromJson(Map<String, dynamic>.from(value as Map));
        keep.add(photo.relativePath);
      }
    }
    for (final folder in ['photos', 'thumbs', 'previews']) {
      final dir = Directory(p.join(root.path, folder));
      if (!await dir.exists()) continue;
      await for (final file in dir.list(followLinks: false)) {
        if (file is! File) continue;
        final name = p.basename(file.path);
        final retained = folder == 'photos'
            ? keep.contains('photos/$name')
            : keep.any((path) =>
                p.basenameWithoutExtension(path) ==
                p.basenameWithoutExtension(name));
        if (!retained) {
          await file.delete();
          _verified.remove('photos/$name');
        }
      }
    }
  }
}

Future<void> copyBounded(
    Stream<List<int>> stream, File target, int maximum) async {
  final sink = target.openWrite();
  var length = 0;
  try {
    await for (final bytes in stream) {
      length += bytes.length;
      if (length > maximum)
        throw FormatException('文件超过 ${maximum ~/ (1024 * 1024)} MiB 上限');
      sink.add(bytes);
    }
    await sink.flush();
    if (length == 0) throw const FormatException('文件为空');
  } finally {
    await sink.close();
  }
}

// Decoding runs outside the UI isolate. Header dimensions are checked before
// allocating pixels; only a single frame is decoded, never an entire animation.
Map<String, Object?> _preparePhoto(String path) {
  final file = File(path);
  if (file.lengthSync() > maxPhotoBytes)
    throw const FormatException('每张照片最多 20 MiB');
  final bytes = file.readAsBytesSync();
  return preparePhotoBytes(bytes);
}

/// Shared decoder also allows the isolated local browser preview to use the
/// production validation and orientation rules without Android file storage.
Map<String, Object?> preparePhotoBytes(Uint8List bytes) {
  if (bytes.isEmpty || bytes.length > maxPhotoBytes)
    throw const FormatException('照片为空或超过 20 MiB');
  final decoder = img.findDecoderForData(bytes);
  final extension = switch (decoder?.format) {
    img.ImageFormat.jpg => 'jpg',
    img.ImageFormat.png => 'png',
    img.ImageFormat.webp => 'webp',
    _ => null,
  };
  if (extension == null) throw const FormatException('请使用 JPEG、PNG 或 WebP 照片');
  final info = decoder!.startDecode(bytes);
  if (info == null ||
      info.width <= 0 ||
      info.height <= 0 ||
      info.width * info.height > maxPhotoPixels) {
    throw const FormatException('无法读取照片，或照片超过 4000 万像素');
  }
  final decoded = decoder.decodeFrame(0);
  if (decoded == null) throw const FormatException('照片已损坏，无法读取');
  String? captured;
  final raw = decoded.exif.exifIfd['DateTimeOriginal']
      ?.toString()
      .replaceAll('\u0000', '')
      .trim();
  if (raw != null &&
      RegExp(r'^\d{4}:\d{2}:\d{2} \d{2}:\d{2}:\d{2}$').hasMatch(raw)) {
    final value =
        '${raw.substring(0, 10).replaceAll(':', '-')}T${raw.substring(11)}';
    final time = DateTime.tryParse('${value}Z');
    if (time != null &&
        time.year >= 1 &&
        time.toIso8601String().substring(0, 19) == value) captured = value;
  }
  int? offset;
  final rawOffset = decoded.exif.exifIfd['OffsetTimeOriginal']
      ?.toString()
      .replaceAll('\u0000', '')
      .trim();
  if (captured != null &&
      rawOffset != null &&
      RegExp(r'^[+-]\d{2}:\d{2}$').hasMatch(rawOffset)) {
    final hours = int.parse(rawOffset.substring(1, 3));
    final minutes = int.parse(rawOffset.substring(4, 6));
    final value = (hours * 60 + minutes) * (rawOffset[0] == '-' ? -1 : 1);
    if (minutes < 60 && value.abs() <= 840) offset = value;
  }
  final oriented = img.bakeOrientation(decoded);
  Uint8List resized(int maximum) {
    final scaled = oriented.width <= maximum && oriented.height <= maximum
        ? oriented
        : img.copyResize(oriented,
            width: oriented.width >= oriented.height ? maximum : null,
            height: oriented.height > oriented.width ? maximum : null);
    // Derived display files carry no EXIF or GPS; originals remain untouched.
    scaled.exif = img.ExifData();
    return img.encodeJpg(scaled, quality: 85);
  }

  return {
    'sha256': crypto.sha256.convert(bytes).toString(),
    'byteLength': bytes.length,
    'extension': extension,
    'width': oriented.width,
    'height': oriented.height,
    'capturedLocal': captured,
    'capturedOffsetMinutes': offset,
    'thumbnail': resized(360),
    'preview': resized(1600)
  };
}
