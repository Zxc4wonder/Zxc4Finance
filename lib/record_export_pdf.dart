import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/src/pdf/obj/unicode_cmap.dart';
import 'package:pdf/widgets.dart' as pw;

import 'brand.dart';
import 'record_export.dart';

/// These are safety limits, not silent cutoffs. Markdown remains available for
/// large text exports; the caller retains the selection when PDF fails.
const maxRecordPdfTextUnits = 600000;
const maxRecordPdfBlocks = 30000;
const maxRecordPdfPages = 500;
const maxRecordPdfBytes = 64 * 1024 * 1024;

List<ByteData>? _fontAssets;

/// Real, selectable PDF text. Fonts are bundled; this never uses a network font
/// service or writes to the ledger. Work is moved off the Android UI isolate.
Future<Uint8List> renderRecordExportPdf(
  RecordExportDocument document, {
  Map<String, Uint8List> photoBytes = const {},
}) async {
  var units = 0;
  for (final block in document.blocks) {
    units += block.text.length;
  }
  if (units > maxRecordPdfTextUnits ||
      document.blocks.length > maxRecordPdfBlocks) {
    throw const FormatException('PDF 内容过多，请缩短日期范围或改用 Markdown；没有截断记录。');
  }
  var imageSize = 0;
  final selectedPhotos = <String, Uint8List>{};
  for (final photo in document.photos) {
    final bytes = photoBytes[photo.id];
    if (bytes == null || bytes.isEmpty) {
      throw const FormatException('导出照片尚未读取完成，请重试或关闭照片后导出。');
    }
    imageSize += bytes.length;
    if (imageSize > maxRecordPdfBytes) {
      throw const FormatException('PDF 照片超过 64 MiB，请缩短范围或减少照片。');
    }
    selectedPhotos[photo.id] = bytes;
  }
  // Cache only successful asset reads so a transient failure can be retried.
  final assets = _fontAssets ??= [
    await rootBundle.load('assets/export_fonts/NotoSansSC-Regular.ttf'),
    await rootBundle.load('assets/export_fonts/NotoEmoji-Regular.ttf'),
  ];
  return compute(
    _renderPdf,
    _PdfRequest(document, selectedPhotos, assets[0], assets[1]),
  );
}

class _PdfRequest {
  const _PdfRequest(this.document, this.photos, this.regular, this.emoji);
  final RecordExportDocument document;
  final Map<String, Uint8List> photos;
  final ByteData regular, emoji;
}

/// Upstream 3.13.1 writes astral Unicode scalars as five hexadecimal digits in
/// ToUnicode. PDF requires UTF-16BE, otherwise emoji display but cannot be
/// copied. Keep this compatibility adapter local; never alter the font cmap
/// used for glyph subsetting. The PDF test checks the generated stream itself.
class _CopyableTtfFont extends pw.TtfFont {
  _CopyableTtfFont(super.data);

  @override
  PdfFont buildFont(PdfDocument pdfDocument) {
    final result = PdfTtfFont(pdfDocument, data);
    result.unicodeCMap = _Utf16Cmap(pdfDocument);
    return result;
  }
}

class _Utf16Cmap extends PdfUnicodeCmap {
  _Utf16Cmap(PdfDocument document) : super(document, false);

  @override
  void prepare() {
    final original = List<int>.of(cmap);
    for (var i = 0; i < cmap.length; i++) {
      final scalar = cmap[i];
      if (scalar > 0xffff) {
        final offset = scalar - 0x10000;
        cmap[i] =
            ((0xd800 + (offset >> 10)) << 16) | (0xdc00 + (offset & 0x3ff));
      }
    }
    try {
      super.prepare();
    } finally {
      cmap.setAll(0, original);
    }
  }
}

Future<Uint8List> _renderPdf(_PdfRequest request) async {
  final regular = _CopyableTtfFont(request.regular);
  final emoji = _CopyableTtfFont(request.emoji);
  final supported = <int>{
    ...TtfParser(request.regular).charToGlyphIndexMap.keys,
    ...TtfParser(request.emoji).charToGlyphIndexMap.keys,
  };
  final missing = <int>{};
  String readable(String source) {
    final output = StringBuffer();
    for (final rune
        in source.replaceAll('\r\n', '\n').replaceAll('\r', '\n').runes) {
      if (rune == 10) {
        output.write('\n');
      } else if (rune == 9) {
        output.write('    ');
      } else if (rune >= 32 && supported.contains(rune)) {
        output.writeCharCode(rune);
      } else {
        missing.add(rune);
        output.write(
            '[U+${rune.toRadixString(16).toUpperCase().padLeft(4, '0')}]');
      }
    }
    return output.toString();
  }

  final texts = [
    for (final block in request.document.blocks) readable(block.text)
  ];
  final theme = pw.ThemeData.withFont(
    base: regular,
    bold: regular,
    italic: regular,
    boldItalic: regular,
    fontFallback: [emoji],
  );
  final pdf = pw.Document(
    theme: theme,
    title: '$appName 记录导出',
    creator: '$appName · 本地生成',
    subject: '按日期整理的原始记录与统计；不是诊断或可恢复备份',
  );
  const ink = PdfColor.fromInt(0xff243347);
  const secondary = PdfColor.fromInt(0xff536174);
  const blue = PdfColor.fromInt(0xff245cb5);

  pw.Widget text(String value, {int level = 0}) {
    final size = switch (level) { 1 => 20.0, 2 => 15.0, 3 => 12.0, _ => 10.5 };
    return pw.Text(
      value,
      style: pw.TextStyle(
        fontSize: size,
        color: level == 2 ? blue : ink,
        lineSpacing: 3,
        wordSpacing: 0,
      ),
      // Splitting at Unicode scalar boundaries also handles a long URL or CJK
      // sentence without losing surrogate pairs at hard line breaks.
      lineSplitter: (line) => line.runes.map(String.fromCharCode).toList(),
      overflow: pw.TextOverflow.span,
    );
  }

  pdf.addPage(pw.MultiPage(
    pageFormat: PdfPageFormat.a4,
    margin: const pw.EdgeInsets.fromLTRB(42, 36, 42, 36),
    maxPages: maxRecordPdfPages,
    header: (context) {
      // MultiPage.maxPages is an assertion in upstream. This guard executes in
      // release builds too and stops the export before an oversized output.
      if (context.pageNumber > maxRecordPdfPages) {
        throw const FormatException('PDF 超过 500 页，请缩短日期范围或改用 Markdown；没有截断记录。');
      }
      return pw.Padding(
        padding: const pw.EdgeInsets.only(bottom: 12),
        child: pw.Text('$appName · 个人记录',
            style: const pw.TextStyle(fontSize: 9, color: secondary)),
      );
    },
    footer: (context) => pw.Padding(
      padding: const pw.EdgeInsets.only(top: 12),
      child: pw.Align(
        alignment: pw.Alignment.centerRight,
        child: pw.Text('${context.pageNumber} / ${context.pagesCount}',
            style: const pw.TextStyle(fontSize: 9, color: secondary)),
      ),
    ),
    build: (_) => [
      if (missing.isNotEmpty) ...[
        text('字符说明：个别字符无法由内置字体呈现，已用 [U+编号] 保留其 Unicode 码点。Markdown 保留原文。'),
        pw.SizedBox(height: 12),
      ],
      for (var i = 0; i < request.document.blocks.length; i++) ...[
        if (request.document.blocks[i].level > 0)
          pw.NewPage(
              freeSpace: request.document.blocks[i].level <= 2 ? 90 : 58),
        if (request.document.blocks[i].level > 0) pw.SizedBox(height: 10),
        text(texts[i], level: request.document.blocks[i].level),
        if (request.document.blocks[i].photoId case final String id)
          pw.Padding(
            padding: const pw.EdgeInsets.symmetric(vertical: 8),
            child: pw.Image(
              pw.MemoryImage(request.photos[id] ??
                  (throw const FormatException('照片读取不完整，请重试。'))),
              height: 220,
              width: 460,
              fit: pw.BoxFit.contain,
            ),
          ),
        pw.SizedBox(height: 5),
      ],
    ],
  ));
  final bytes = await pdf.save();
  if (bytes.length > maxRecordPdfBytes) {
    throw const FormatException('PDF 超过 64 MiB，请缩短范围或减少照片。');
  }
  return bytes;
}
