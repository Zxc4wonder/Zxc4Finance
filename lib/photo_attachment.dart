/// Original photos are immutable; paths are derived from their content hash.
/// Only these references are stored in SQLite, never the image bytes.
const maxPhotosPerNote = 9;
const maxPhotoBytes = 20 * 1024 * 1024;
const maxPhotoPixels = 40 * 1000 * 1000;
const maxArchiveBytes = 512 * 1024 * 1024;

class PhotoAttachment {
  const PhotoAttachment({
    required this.id,
    required this.noteId,
    required this.order,
    required this.sha256,
    required this.byteLength,
    required this.extension,
    required this.width,
    required this.height,
    this.capturedLocal,
    this.capturedOffsetMinutes,
  });

  final String id, noteId, sha256, extension;
  final int order, byteLength, width, height;
  // EXIF often contains wall time without a timezone. Never invent an offset.
  final String? capturedLocal;
  final int? capturedOffsetMinutes;
  String get relativePath => 'photos/$sha256.$extension';

  PhotoAttachment withOrder(int value) => PhotoAttachment(
      id: id,
      noteId: noteId,
      order: value,
      sha256: sha256,
      byteLength: byteLength,
      extension: extension,
      width: width,
      height: height,
      capturedLocal: capturedLocal,
      capturedOffsetMinutes: capturedOffsetMinutes);

  Map<String, dynamic> toJson() => {
        'id': id,
        'noteId': noteId,
        'order': order,
        'sha256': sha256,
        'byteLength': byteLength,
        'extension': extension,
        'width': width,
        'height': height,
        'relativePath': relativePath,
        'capturedLocal': capturedLocal,
        'capturedOffsetMinutes': capturedOffsetMinutes,
      };

  factory PhotoAttachment.fromJson(Map<String, dynamic> json) {
    String text(String key) {
      final value = json[key];
      if (value is! String || value.trim().isEmpty || value.length > 128) {
        throw FormatException('照片 $key 无效');
      }
      return value;
    }

    int number(String key, int min, int max) {
      final value = json[key];
      if (value is! int || value < min || value > max) {
        throw FormatException('照片 $key 超出支持范围');
      }
      return value;
    }

    final hash = text('sha256'), extension = text('extension');
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(hash) ||
        !['jpg', 'png', 'webp'].contains(extension)) {
      throw const FormatException('照片格式或校验值无效');
    }
    final width = number('width', 1, maxPhotoPixels);
    final height = number('height', 1, maxPhotoPixels);
    if (width * height > maxPhotoPixels) {
      throw const FormatException('照片超过 4000 万像素');
    }
    final captured = json['capturedLocal'];
    if (captured != null) {
      if (captured is! String ||
          !RegExp(r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}$')
              .hasMatch(captured)) {
        throw const FormatException('照片拍摄时间无效');
      }
      final date = DateTime.tryParse('${captured}Z');
      if (date == null ||
          date.year < 1 ||
          date.toIso8601String().substring(0, 19) != captured) {
        throw const FormatException('照片拍摄时间不存在');
      }
    }
    final offset = json['capturedOffsetMinutes'];
    if (offset != null &&
        (captured == null || offset is! int || offset < -840 || offset > 840)) {
      throw const FormatException('照片拍摄时区无效');
    }
    final result = PhotoAttachment(
        id: text('id'),
        noteId: text('noteId'),
        order: number('order', 0, maxPhotosPerNote - 1),
        sha256: hash,
        byteLength: number('byteLength', 1, maxPhotoBytes),
        extension: extension,
        width: width,
        height: height,
        capturedLocal: captured as String?,
        capturedOffsetMinutes: offset as int?);
    if (json['relativePath'] != result.relativePath) {
      throw const FormatException('照片路径无效');
    }
    return result;
  }
}
