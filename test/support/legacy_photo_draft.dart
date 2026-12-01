import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:zxc4finance/domain.dart';
import 'package:zxc4finance/photo_attachment.dart';
import 'package:zxc4finance/photo_store.dart';

/// Legacy note-picker draft fixture for migration and recovery tests.
const maxPickerDraftBytes = 256 * 1024;

class PhotoDraftStore {
  PhotoDraftStore(this.media);
  final PhotoStore media;
  File get file => File(p.join(media.root.path, 'picker-draft.json'));
  Future<void> save(Map<String, dynamic> draft) async {
    final payload = jsonEncode(draft);
    if (utf8.encode(payload).length > maxPickerDraftBytes)
      throw const FormatException('拍照草稿超过 256 KiB，请减少关联后重试，当前输入未丢失。');
    await file.parent.create(recursive: true);
    final next = File('${file.path}.partial');
    await next.writeAsString(payload, flush: true);
    await next.rename(file.path);
  }

  Future<Map<String, dynamic>?> load() async {
    if (!await file.exists()) return null;
    if (await file.length() > maxPickerDraftBytes)
      throw const FormatException('拍照草稿无效');
    final data = jsonDecode(await file.readAsString());
    if (data is! Map<String, dynamic>) throw const FormatException('拍照草稿无效');
    // Validate before constructing the editor, so malformed private recovery
    // data produces a recoverable load error rather than a build exception.
    final note = LifeNote.fromJson({
      'id': data['noteId'],
      'body': data['body'],
      'occurredAt': data['instant'],
      'createdAt': data['instant'],
      'occurredOffsetMinutes': data['offset'],
      'createdOffsetMinutes': data['offset'],
      'tags': data['tags'],
      if (data.containsKey('place')) 'place': data['place'],
    }, allowEmpty: true);
    final photos = data['photos'];
    if (photos is! List || photos.length > maxPhotosPerNote) {
      throw const FormatException('拍照草稿照片无效');
    }
    final ids = <String>{};
    for (final value in photos) {
      if (value is! Map<String, dynamic>)
        throw const FormatException('拍照草稿照片无效');
      final photo = PhotoAttachment.fromJson(value);
      if (photo.noteId != note.id || !ids.add(photo.id))
        throw const FormatException('拍照草稿照片无效');
    }
    if (data.containsKey('linkedEntryIds') !=
        data.containsKey('initialLinkedEntryIds')) {
      throw const FormatException('拍照草稿关联不完整');
    }
    for (final key in ['initialLinkedEntryIds', 'linkedEntryIds']) {
      if (!data.containsKey(key)) continue;
      final values = data[key];
      if (values is! List ||
          values.length > maxNoteEntryLinks ||
          values
              .any((v) => v is! String || v.trim().isEmpty || v.length > 128) ||
          values.toSet().length != values.length) {
        throw const FormatException('拍照草稿关联无效');
      }
    }
    if (data.containsKey('eventId')) {
      final id = data['eventId'];
      if (id is! String ||
          id.trim().isEmpty ||
          id.length > 128 ||
          data['note'] != null) {
        throw const FormatException('拍照草稿事件无效');
      }
    }
    if (data['note'] != null) {
      if (data['note'] is! Map<String, dynamic> ||
          LifeNote.fromJson(data['note'] as Map<String, dynamic>,
                      allowEmpty: true)
                  .id !=
              note.id) {
        throw const FormatException('拍照草稿随记无效');
      }
    }
    return data;
  }

  Future<void> clear() async {
    if (await file.exists()) await file.delete();
  }
}
