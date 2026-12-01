import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter/services.dart';

import 'brand.dart';
import 'photo_store.dart';
import 'record_export.dart';
import 'record_export_pdf.dart';

enum RecordExportFormat { pdf, markdown, both }

/// Reading exports are deliberately separate from restorable ledger backups.
class RecordExportFile {
  const RecordExportFile({
    required this.name,
    required this.mimeType,
    required this.bytes,
  });

  final String name;
  final String mimeType;
  final Uint8List bytes;
}

/// A visible, recoverable limit rather than truncating a large document.
const maxRecordExportBytes = 64 * 1024 * 1024;
const recordExportChannel = MethodChannel('app.recorder/files');

void _checkSize(int size) {
  if (size > maxRecordExportBytes) {
    throw const FormatException('导出内容超过 64 MiB，请缩短日期范围或取消部分照片后重试。原始记录未修改。');
  }
}

String _dateName(DateTime date) => '${date.year.toString().padLeft(4, '0')}'
    '${date.month.toString().padLeft(2, '0')}'
    '${date.day.toString().padLeft(2, '0')}';

/// Generates from an already frozen and privacy-filtered document. No ledger
/// update, relationship mutation or backup operation occurs here.
Future<RecordExportFile> generateRecordExportFile(
  RecordExportDocument document,
  RecordExportFormat format, {
  PhotoStore? media,
}) async {
  final name = '$appName-${document.options.scope.name}-'
      '${_dateName(document.options.start)}-${_dateName(document.options.end)}';
  final pictures = <String, Uint8List>{};
  final paths = <String, String>{};
  var sourceSize = 0;
  if (document.photos.isNotEmpty && media == null) {
    throw StateError('无法读取选中的照片，请返回后重试或关闭照片导出。');
  }
  media?.retain(document.photos);
  try {
    for (final photo in document.photos) {
      // Check originals first; a cached derivative must not hide missing or
      // corrupt originals. Exports contain only oriented, EXIF-free previews.
      await media!.verify(photo, force: true);
      final bytes = await media.displayBytes(photo, full: true);
      sourceSize += bytes.length;
      _checkSize(sourceSize);
      pictures[photo.id] = bytes;
      paths[photo.id] = 'images/photo-${paths.length + 1}.jpg';
    }

    final markdown = Uint8List.fromList(
      utf8.encode(recordExportMarkdown(document, photoPaths: paths)),
    );
    _checkSize(sourceSize + markdown.length);
    if (format == RecordExportFormat.markdown && pictures.isEmpty) {
      return RecordExportFile(
        name: '$name.md',
        mimeType: 'text/markdown',
        bytes: markdown,
      );
    }

    Uint8List? pdf;
    if (format != RecordExportFormat.markdown) {
      pdf = await renderRecordExportPdf(document, photoBytes: pictures);
      _checkSize(pdf.length);
      if (format == RecordExportFormat.pdf) {
        return RecordExportFile(
          name: '$name.pdf',
          mimeType: 'application/pdf',
          bytes: pdf,
        );
      }
    }

    // A Markdown image reference and its actual resource travel together.
    // Both formats are generated from the same document and selected photos.
    _checkSize(sourceSize + markdown.length + (pdf?.length ?? 0));
    final archive = Archive()
      ..addFile(ArchiveFile('record.md', markdown.length, markdown));
    if (pdf != null) {
      archive.addFile(ArchiveFile('record.pdf', pdf.length, pdf));
    }
    for (final entry in pictures.entries) {
      archive.addFile(
        ArchiveFile(paths[entry.key]!, entry.value.length, entry.value),
      );
    }
    final bytes = Uint8List.fromList(ZipEncoder().encode(archive));
    _checkSize(bytes.length);
    return RecordExportFile(
      name: '$name.zip',
      mimeType: 'application/zip',
      bytes: bytes,
    );
  } finally {
    media?.release(document.photos);
  }
}

void _validateFile(RecordExportFile file) {
  final match = RegExp(
    r'^(?:Meconomics|Recorder)-(life|ledger|combined)-[0-9]{8}-[0-9]{8}\.(pdf|md|zip)$',
  ).firstMatch(file.name);
  const types = {
    'pdf': 'application/pdf',
    'md': 'text/markdown',
    'zip': 'application/zip',
  };
  if (match == null ||
      match.end != file.name.length ||
      types[match.group(2)] != file.mimeType ||
      file.bytes.isEmpty) {
    throw const FormatException('导出文件无效，请重新生成。');
  }
  _checkSize(file.bytes.length);
}

/// Returns false only for a cancelled destination picker. Partial-write errors
/// propagate instead of reporting a successful export.
Future<bool> saveRecordExportFile(RecordExportFile file) async {
  _validateFile(file);
  try {
    final saved = await recordExportChannel.invokeMethod<bool>(
      'saveDocument',
      {'bytes': file.bytes, 'name': file.name, 'mimeType': file.mimeType},
    );
    if (saved == null) throw StateError('未收到保存结果，请检查目标位置后重试。');
    return saved;
  } on MissingPluginException {
    throw StateError('当前预览环境不支持系统文件保存，请在 Android 应用中使用。');
  }
}

/// Completes when the system chooser opens, never when another app sends or
/// reads the document. Native private cache remains available for delayed reads.
Future<void> shareRecordExportFile(RecordExportFile file) async {
  _validateFile(file);
  try {
    final opened = await recordExportChannel.invokeMethod<bool>(
      'shareDocument',
      {'bytes': file.bytes, 'name': file.name, 'mimeType': file.mimeType},
    );
    if (opened != true) {
      throw StateError('系统分享面板未打开，请重试或改用保存文件。');
    }
  } on MissingPluginException {
    throw StateError('当前预览环境不支持系统分享，请在 Android 应用中使用。');
  }
}
