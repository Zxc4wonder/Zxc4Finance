import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';

import 'brand.dart';
import 'domain.dart';
import 'finance_codec.dart';
export 'finance_codec.dart' show FinanceRestore;
import 'backup_archive.dart';
import 'photo_attachment.dart';
import 'photo_store.dart';

Future<bool> saveMigrationDirectory(Directory directory) async =>
    await const MethodChannel('app.recorder/files').invokeMethod<bool>(
        'saveMigrationDirectory', {'path': directory.path}) ??
    false;

FinanceRestore readFinanceRestore(String source,
        {bool verifiedPackage = false}) =>
    decodeFinanceContents(source, originalPhotosVerified: verifiedPackage);

Future<FinanceRestore?> pickFinanceRestore() async {
  final selected = await FilePicker.pickFile(
      dialogTitle: '选择 $appName 备份',
      type: FileType.custom,
      allowedExtensions: ['json', 'zip']);
  if (selected == null) return null;
  final directory = await Directory.systemTemp.createTemp('recorder-import-');
  try {
    final file = File('${directory.path}/input');
    await copyBounded(selected.readAsByteStream(), file, maxArchiveBytes);
    final handle = await file.open();
    late final List<int> magic;
    try {
      magic = await handle.read(4);
    } finally {
      await handle.close();
    }
    if (magic.length == 4 && magic[0] == 0x50 && magic[1] == 0x4b) {
      return readFinanceRestore(await readVerifiedLegacyArchive(file),
          verifiedPackage: true);
    }
    if (await file.length() > maxFinanceBackupBytes)
      throw const FormatException('财务 JSON 超过 128 MiB。');
    final text = await file.readAsString();
    return readFinanceRestore(
        text.startsWith('\uFEFF') ? text.substring(1) : text);
  } finally {
    await directory.delete(recursive: true);
  }
}

Future<bool> saveFinanceBackup(String source) async {
  final parsed = readFinanceRestore(source);
  if (encodeFinanceBackup(parsed.data,
          observations: parsed.observations, inventory: parsed.inventory) !=
      source) {
    throw const FormatException('财务备份往返校验失败。');
  }
  final bytes = Uint8List.fromList(utf8.encode(source));
  return await FilePicker.saveFile(
          dialogTitle: '保存财务备份',
          fileName: '$appName-finance-${_timestamp()}.json',
          bytes: bytes,
          mimeType: 'application/json',
          type: FileType.custom,
          allowedExtensions: ['json']) !=
      null;
}

/// Native streaming export avoids passing a 512 MiB archive through the Dart
/// heap and platform-channel byte array. The user chooses a SAF destination.
Future<bool> saveArchiveFile(File file) async =>
    await const MethodChannel('app.recorder/files')
        .invokeMethod<bool>('saveArchive', {
      'path': file.path,
      'name': '$appName-backup-${_timestamp()}.zip',
    }) ??
    false;

Future<PreparedBackup?> pickFullBackup(PhotoStore media) async {
  final selected = await FilePicker.pickFile(
      dialogTitle: '选择 $appName 备份',
      type: FileType.custom,
      allowedExtensions: ['json', 'zip']);
  if (selected == null) return null;
  final length = selected.lengthSync() ?? await selected.length();
  if (length != null && length > maxArchiveBytes) {
    throw const FormatException('备份超过 512 MiB');
  }
  final temporary = await media.temporary('incoming');
  try {
    await copyBounded(selected.readAsByteStream(), temporary, maxArchiveBytes);
    final input = await temporary.open();
    late final List<int> magic;
    try {
      magic = await input.read(4);
    } finally {
      await input.close();
    }
    if (magic.length == 4 && magic[0] == 0x50 && magic[1] == 0x4b) {
      return await BackupArchive(media).prepare(temporary);
    }
    if (await temporary.length() > maxBackupBytes)
      throw const FormatException('JSON 备份超过 10 MiB');
    var text = await temporary.readAsString();
    if (text.startsWith('\uFEFF')) text = text.substring(1);
    return PreparedBackup(decodeBackup(text),
        legacy: (jsonDecode(text) as Map)['version'] == 1);
  } finally {
    if (await temporary.exists()) await temporary.delete();
  }
}

/// Bounds memory use before parsing an externally supplied backup.
const maxBackupFileBytes = maxBackupBytes;

String _timestamp() {
  final now = DateTime.now();
  String two(int value) => value.toString().padLeft(2, '0');
  return '${now.year}${two(now.month)}${two(now.day)}-'
      '${two(now.hour)}${two(now.minute)}${two(now.second)}';
}

/// Android's document picker writes the bytes to the location the user selects.
/// No broad storage permission, raw file-path write, or server is needed.
/// Returns false only when the user cancels; write failures remain exceptions.
Future<bool> saveBackupFile(String jsonText) async {
  final bytes = Uint8List.fromList(utf8.encode(jsonText));
  if (bytes.length > maxBackupFileBytes) {
    throw const FormatException('备份超过 10 MiB，无法导出为可恢复的备份。');
  }
  final uri = await FilePicker.saveFile(
    dialogTitle: '保存 $appName 备份',
    fileName: '$appName-backup-${_timestamp()}.json',
    bytes: bytes,
    mimeType: 'application/json',
    type: FileType.custom,
    allowedExtensions: ['json'],
  );
  return uri != null;
}

Future<bool> saveCsvFile(String csvText) async {
  // A UTF-8 BOM lets spreadsheet applications recognize Chinese column names.
  final text = csvText.startsWith('\uFEFF') ? csvText : '\uFEFF$csvText';
  final uri = await FilePicker.saveFile(
    dialogTitle: '导出 $appName 账单',
    fileName: '$appName-transactions-${_timestamp()}.csv',
    bytes: Uint8List.fromList(utf8.encode(text)),
    mimeType: 'text/csv',
    type: FileType.custom,
    allowedExtensions: ['csv'],
  );
  return uri != null;
}

/// Returns null for cancellation. Parsing and the restore confirmation belong
/// to the caller; choosing a file never changes the current ledger.
Future<String?> pickBackupFile() async {
  final file = await FilePicker.pickFile(
    dialogTitle: '选择 $appName JSON 备份',
    type: FileType.custom,
    allowedExtensions: ['json'],
  );
  if (file == null) return null;
  final length = file.lengthSync() ?? await file.length();
  if (length != null && length > maxBackupFileBytes) {
    throw const FormatException('备份文件超过 10 MiB，请选择 $appName 导出的 JSON 备份。');
  }
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in file.readAsByteStream()) {
    if (bytes.length + chunk.length > maxBackupFileBytes) {
      throw const FormatException('备份文件超过 10 MiB。');
    }
    bytes.add(chunk);
  }
  if (bytes.isEmpty) throw const FormatException('备份文件为空。');
  late final String text;
  try {
    text = utf8.decode(bytes.takeBytes());
  } on FormatException {
    throw const FormatException('备份不是有效的 UTF-8 文本，请重新选择 JSON 备份。');
  }
  return text.startsWith('\uFEFF') ? text.substring(1) : text;
}
