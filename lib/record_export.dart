import 'brand.dart';
import 'domain.dart';
import 'photo_attachment.dart';

enum RecordExportScope { life, ledger, combined }

/// Presentation choices only. They never change the stored ledger or its links.
class RecordExportOptions {
  RecordExportOptions({
    required DateTime start,
    required DateTime end,
    this.scope = RecordExportScope.combined,
    this.accountNames = false,
    this.entryNotes = false,
    this.noteBody = true,
    this.places = false,
    this.tags = false,
    this.photos = false,
    this.undatedEvents = false,
    this.question = '',
    Set<String> excludedEntries = const {},
    Set<String> excludedNotes = const {},
    Set<String> excludedEvents = const {},
    Set<String> excludedStates = const {},
    Set<String> excludedPhotos = const {},
  })  : start = dateOnly(start),
        end = dateOnly(end),
        excludedEntries = Set.unmodifiable(excludedEntries),
        excludedNotes = Set.unmodifiable(excludedNotes),
        excludedEvents = Set.unmodifiable(excludedEvents),
        excludedStates = Set.unmodifiable(excludedStates),
        excludedPhotos = Set.unmodifiable(excludedPhotos);

  final DateTime start, end;
  final RecordExportScope scope;
  final bool accountNames, entryNotes, noteBody, places, tags, photos;
  final bool undatedEvents;
  final String question;
  final Set<String> excludedEntries, excludedNotes, excludedEvents;
  final Set<String> excludedStates, excludedPhotos;

  bool get includesLife => scope != RecordExportScope.ledger;
  bool get includesLedger => scope != RecordExportScope.life;

  RecordExportOptions copyWith({
    DateTime? start,
    DateTime? end,
    RecordExportScope? scope,
    bool? accountNames,
    bool? entryNotes,
    bool? noteBody,
    bool? places,
    bool? tags,
    bool? photos,
    bool? undatedEvents,
    String? question,
    Set<String>? excludedEntries,
    Set<String>? excludedNotes,
    Set<String>? excludedEvents,
    Set<String>? excludedStates,
    Set<String>? excludedPhotos,
  }) =>
      RecordExportOptions(
        start: start ?? this.start,
        end: end ?? this.end,
        scope: scope ?? this.scope,
        accountNames: accountNames ?? this.accountNames,
        entryNotes: entryNotes ?? this.entryNotes,
        noteBody: noteBody ?? this.noteBody,
        places: places ?? this.places,
        tags: tags ?? this.tags,
        photos: photos ?? this.photos,
        undatedEvents: undatedEvents ?? this.undatedEvents,
        question: question ?? this.question,
        excludedEntries: excludedEntries ?? this.excludedEntries,
        excludedNotes: excludedNotes ?? this.excludedNotes,
        excludedEvents: excludedEvents ?? this.excludedEvents,
        excludedStates: excludedStates ?? this.excludedStates,
        excludedPhotos: excludedPhotos ?? this.excludedPhotos,
      );
}

/// Both output formats consume the same ordered blocks. Text is plain Unicode;
/// Markdown escaping belongs to its renderer, never to the shared content.
class RecordExportBlock {
  const RecordExportBlock(this.text, {this.level = 0, this.photoId});

  final String text;
  final int level;
  final String? photoId;
}

class RecordExportDocument {
  RecordExportDocument({
    required this.options,
    required List<RecordExportBlock> blocks,
    required List<PhotoAttachment> photos,
    required this.dayCount,
    required this.entryCount,
    required this.noteCount,
    required this.stateCount,
    required this.eventCount,
    required this.incomeCents,
    required this.expenseCents,
  })  : blocks = List.unmodifiable(blocks),
        photos = List.unmodifiable(photos);

  final RecordExportOptions options;
  final List<RecordExportBlock> blocks;
  final List<PhotoAttachment> photos;

  /// Number of dated groups emitted, not the coverage denominator.
  final int dayCount, entryCount, noteCount, stateCount, eventCount;
  final int incomeCents, expenseCents;
}

class _ExportDay {
  final entries = <LedgerEntry>[];
  final notes = <LifeNote>[];
  final events = <LifeEvent>[];
  DailyState? state;
}

RecordExportDocument buildRecordExport(
  LedgerData data,
  RecordExportOptions options, {
  DateTime? generatedAt,
}) {
  if (options.start.year < 1 ||
      options.end.year > 9999 ||
      options.start.isAfter(options.end)) {
    throw const FormatException('导出日期范围无效，请选择开始日期和结束日期。');
  }
  final first = dateKey(options.start), last = dateKey(options.end);
  bool inRange(String key) =>
      key.compareTo(first) >= 0 && key.compareTo(last) <= 0;
  final calendarDays =
      DateTime.utc(options.end.year, options.end.month, options.end.day)
              .difference(DateTime.utc(
                  options.start.year, options.start.month, options.start.day))
              .inDays +
          1;
  final days = <String, _ExportDay>{};
  _ExportDay day(String key) => days.putIfAbsent(key, _ExportDay.new);
  final selectedEntries = <LedgerEntry>[];
  final selectedNotes = <LifeNote>[];
  final selectedStates = <DailyState>[];
  final selectedEvents = <LifeEvent>[];
  final undated = <LifeEvent>[];

  if (options.includesLedger) {
    final seen = <String>{};
    for (final entry in data.entries) {
      final key = dateKey(entry.date);
      if (!options.excludedEntries.contains(entry.id) &&
          inRange(key) &&
          seen.add(entry.id)) {
        selectedEntries.add(entry);
        day(key).entries.add(entry);
      }
    }
  }
  if (options.includesLife) {
    final seenNotes = <String>{};
    for (final note in data.notes) {
      final key = dateKey(note.occurredLocal);
      if (!options.excludedNotes.contains(note.id) &&
          inRange(key) &&
          seenNotes.add(note.id)) {
        selectedNotes.add(note);
        day(key).notes.add(note);
      }
    }
    final seenStates = <String>{};
    for (final state in data.dailyStates) {
      final key = dateKey(state.date);
      if (!options.excludedStates.contains(key) &&
          inRange(key) &&
          seenStates.add(key)) {
        selectedStates.add(state);
        day(key).state = state;
      }
    }
    final seenEvents = <String>{};
    for (final event in data.events) {
      if (options.excludedEvents.contains(event.id) ||
          !seenEvents.add(event.id)) continue;
      if (event.startDate == null) {
        if (options.undatedEvents) {
          selectedEvents.add(event);
          undated.add(event);
        }
        continue;
      }
      final start = dateKey(event.startDate!), end = dateKey(event.endDate!);
      if (start.compareTo(last) > 0 || end.compareTo(first) < 0) continue;
      selectedEvents.add(event);
      // A spanning event appears once with its actual date range, not once per
      // day and never with an invented occurrence date or copied transactions.
      day(start.compareTo(first) < 0 ? first : start).events.add(event);
    }
  }

  final selectedNoteIds = selectedNotes.map((note) => note.id).toSet();
  final selectedPhotos = <PhotoAttachment>[];
  final photosByNote = <String, List<PhotoAttachment>>{};
  if (options.includesLife && options.photos) {
    final seen = <String>{};
    for (final photo in data.photos) {
      if (selectedNoteIds.contains(photo.noteId) &&
          !options.excludedPhotos.contains(photo.id) &&
          seen.add(photo.id)) {
        selectedPhotos.add(photo);
        photosByNote.putIfAbsent(photo.noteId, () => []).add(photo);
      }
    }
    for (final photos in photosByNote.values) {
      photos.sort((a, b) {
        final order = a.order.compareTo(b.order);
        return order != 0 ? order : a.id.compareTo(b.id);
      });
    }
  }
  final keys = days.keys.toList()..sort();
  final entryReferences = <String, String>{},
      noteReferences = <String, String>{};
  for (final key in keys) {
    final group = days[key]!;
    // Entries have calendar dates but no transaction time. ID gives a stable
    // tie-break without pretending the app knows their within-day chronology.
    group.entries.sort((a, b) => a.id.compareTo(b.id));
    group.notes.sort((a, b) {
      final time = a.occurredLocal.compareTo(b.occurredLocal);
      if (time != 0) return time;
      final created = a.createdAt.compareTo(b.createdAt);
      return created != 0 ? created : a.id.compareTo(b.id);
    });
    group.events.sort(_compareEvents);
    for (var i = 0; i < group.entries.length; i++) {
      entryReferences[group.entries[i].id] = '$key 账目 ${i + 1}';
    }
    for (var i = 0; i < group.notes.length; i++) {
      noteReferences[group.notes[i].id] = '$key 随记 ${i + 1}';
    }
  }
  undated.sort(_compareEvents);
  final linkedEntriesByNote = <String, Set<String>>{};
  if (options.includesLife && options.includesLedger) {
    for (final link in data.noteEntryLinks) {
      final reference = entryReferences[link.entryId];
      if (selectedNoteIds.contains(link.noteId) && reference != null) {
        linkedEntriesByNote.putIfAbsent(link.noteId, () => {}).add(reference);
      }
    }
  }
  final accountNames = {
    for (final account in data.accounts) account.id: account.name
  };
  final income = selectedEntries
      .where((entry) => entry.kind == EntryKind.income)
      .fold<int>(0, (sum, entry) => sum + entry.amountCents);
  final expense = selectedEntries
      .where((entry) => entry.kind == EntryKind.expense)
      .fold<int>(0, (sum, entry) => sum + entry.amountCents);
  final blocks = <RecordExportBlock>[];
  void text(String value, {int level = 0}) =>
      blocks.add(RecordExportBlock(value, level: level));
  final scopeLabel = switch (options.scope) {
    RecordExportScope.life => '生活',
    RecordExportScope.ledger => '账本',
    RecordExportScope.combined => '生活与账本',
  };
  text('$appName $scopeLabel记录', level: 1);
  text('日期范围：$first 至 $last（含首尾，共 $calendarDays 天）');
  final generated = generatedAt ?? DateTime.now();
  text(
      '生成时间：${generated.toIso8601String()}${generated.isUtc ? '' : ' ${_offset(generated.timeZoneOffset.inMinutes)}'}');
  text(
      '本资料仅包含本次选择的记录；未列出的日期没有已选记录，不代表没有生活经历或消费。资料供阅读与讨论，不能用于恢复数据；完整恢复请使用 $appName 备份。');
  if (options.question.trim().isNotEmpty) {
    text('我想讨论的问题', level: 3);
    text(options.question);
  }
  text('范围概览', level: 3);
  text('已选记录分布于 ${keys.length} 个日期。');
  if (options.includesLedger) {
    text(
        '账目：${selectedEntries.length} 笔；收入 ${money(income)}；支出 ${money(expense)}；收支结余 ${money(income - expense)}。币种：人民币 CNY。');
    text(
        '上述合计只计算本次选中的收入与支出。转账及余额校准只列明细，不计入收入、支出或收支结余；收支结余不是账户余额。固定消费仅列已生成的原账目。');
  }
  if (options.includesLife) {
    text(
        '生活：${selectedNotes.length} 条随记、${selectedEvents.length} 个事件、${selectedPhotos.length} 张已选照片。状态覆盖 ${selectedStates.length}/$calendarDays 天；其余 ${calendarDays - selectedStates.length} 天未提供状态（未记录或未选择），不按 0 分计算。');
    if (selectedStates.isNotEmpty) {
      final mood =
          selectedStates.fold<int>(0, (sum, state) => sum + state.mood) /
              selectedStates.length;
      final energy =
          selectedStates.fold<int>(0, (sum, state) => sum + state.energy) /
              selectedStates.length;
      text(
          '已选日期的心情均分 ${mood.toStringAsFixed(1)}/5，精力均分 ${energy.toStringAsFixed(1)}/5；各基于 ${selectedStates.length} 天自评，不代表完整期间或变化原因。');
      for (final isMood in [true, false]) {
        final distribution = [
          for (var score = 1; score <= 5; score++)
            '$score 分：${selectedStates.where((state) => (isMood ? state.mood : state.energy) == score).length} 天'
        ].join('；');
        text('${isMood ? '心情' : '精力'}分布：$distribution。');
      }
      if (selectedStates.length < 3) text('状态记录不足 3 天，仅展示已有自评，不判断趋势。');
    }
  }
  void eventBlocks(LifeEvent event, {bool undated = false}) {
    text('事件：${event.name}', level: 4);
    if (undated) {
      text('发生日期：未设置。不能确定是否发生在所选期间；本次按明确选择收入附录。');
    } else {
      final eventStart = dateKey(event.startDate!),
          eventEnd = dateKey(event.endDate!);
      text(
          '实际日期：${eventStart == eventEnd ? eventStart : '$eventStart 至 $eventEnd'}${eventStart.compareTo(first) < 0 ? '（期间事件，开始于导出范围之前）' : ''}');
    }
    if (options.noteBody && event.description.isNotEmpty)
      text('事件说明（原文）：\n${event.description}');
    final references = <String>{
      if (options.includesLedger)
        for (final id in event.entryIds)
          if (entryReferences.containsKey(id)) entryReferences[id]!,
      for (final id in event.noteIds)
        if (noteReferences.containsKey(id)) noteReferences[id]!,
    }.toList()
      ..sort();
    if (references.isNotEmpty)
      text('明确关联的已选记录：${references.join('；')}。引用不重复计入金额。');
  }

  for (final key in keys) {
    final group = days[key]!;
    text(key, level: 2);
    if (options.includesLedger) {
      text('账目', level: 3);
      if (group.entries.isEmpty) {
        text('无已记录或已选择的账目。');
      } else {
        var dailyIncome = 0, dailyExpense = 0;
        for (var i = 0; i < group.entries.length; i++) {
          final entry = group.entries[i];
          final kind = switch (entry.kind) {
            EntryKind.expense => '支出',
            EntryKind.income => '收入',
            EntryKind.transfer => '转账',
            EntryKind.adjustment => '余额校准',
          };
          text('账目 ${i + 1}：$kind ${money(entry.amountCents)}', level: 4);
          if (entry.kind == EntryKind.expense)
            dailyExpense += entry.amountCents;
          if (entry.kind == EntryKind.income) dailyIncome += entry.amountCents;
          if (entry.category.isNotEmpty) text('分类：${entry.category}');
          if (options.accountNames) {
            final from = accountNames[entry.accountId] ?? '未找到账户';
            text(entry.kind == EntryKind.transfer
                ? '账户：$from → ${accountNames[entry.toAccountId] ?? '未找到转入账户'}'
                : '账户：$from');
          }
          if (entry.kind == EntryKind.transfer) text('自有账户之间转账，不计入收入或支出。');
          if (entry.kind == EntryKind.adjustment) text('余额校准变动额，不计入收入或支出。');
          if (entry.recurringKey != null) text('来源：固定消费生成的账目。');
          if (options.entryNotes && entry.note.isNotEmpty)
            text('账目备注（原文）：\n${entry.note}');
        }
        text(
            '当日已选账目合计：收入 ${money(dailyIncome)}；支出 ${money(dailyExpense)}；收支结余 ${money(dailyIncome - dailyExpense)}。');
      }
    }
    if (options.includesLife) {
      text('状态与感受', level: 3);
      final state = group.state;
      text(state == null
          ? '心情与精力：未记录或未选择。'
          : '心情：${state.mood}/5；精力：${state.energy}/5。');
      if (group.notes.isEmpty) text('随记与感受：无已记录或已选择的随记。');
      for (var i = 0; i < group.notes.length; i++) {
        final note = group.notes[i];
        text('随记 ${i + 1} · ${_time(note.occurredLocal)}', level: 4);
        text(
            '发生时间：${_wallTime(note.occurredLocal)} ${_offset(note.occurredOffsetMinutes)}；创建时间：${_wallTime(note.createdLocal)} ${_offset(note.createdOffsetMinutes)}。');
        if (options.noteBody && note.body.isNotEmpty)
          text('感受／随记（原文）：\n${note.body}');
        if (!options.noteBody && note.body.isNotEmpty) text('生活正文未选择导出。');
        if (options.places && note.place != null) {
          text(
              '地点：${note.place!.name}${note.place!.address.isEmpty ? '' : '；${note.place!.address}'}');
        }
        if (options.tags && note.tags.isNotEmpty)
          text('标签：${note.tags.join('、')}');
        if (options.includesLedger) {
          final references = (linkedEntriesByNote[note.id] ?? {}).toList()
            ..sort();
          if (references.isNotEmpty) text('直接关联的已选账目：${references.join('；')}。');
        }
        final photos = photosByNote[note.id] ?? const <PhotoAttachment>[];
        for (var j = 0; j < photos.length; j++) {
          blocks.add(RecordExportBlock('$key 随记 ${i + 1} 照片 ${j + 1}',
              photoId: photos[j].id));
        }
      }
      for (final event in group.events) eventBlocks(event);
    }
  }
  if (keys.isEmpty) text('所选日期范围内没有已选择的记录。');
  if (undated.isNotEmpty) {
    text('附录：未设置日期的事件', level: 2);
    for (final event in undated) eventBlocks(event, undated: true);
  }
  text('附录：口径与来源', level: 2);
  text(
      '记录按发生日期升序排列，同一天先账目、后生活。账目和每日状态使用其保存的日历日期；随记使用记录中的原时区偏移归日，不转换成导出设备的当前时区。账目未保存具体时刻，同日编号只用于定位，不代表先后顺序。');
  if (options.includesLife) {
    text(
        '心情、精力为 1—5 分个人自评（心情从很差到很好，精力从很疲惫到很充沛），不是临床量表。现有状态未保存填写或修改时间，来源时间未知，无法据此区分当天填写与补记。随记列出保存的发生及创建时间；创建时间不能证明最后编辑时间，后者未知。原文保留用户观点，均分及合计是程序汇总，不作诊断或因果解释。');
    text(
        '事件保留明确设置的日期范围，跨越导出边界的事件在期间首日列出一次并标注实际范围。日期并列只用于回顾，不自动建立关系；显示的关联只引用本次已选原记录。');
  }
  return RecordExportDocument(
    options: options,
    blocks: blocks,
    photos: selectedPhotos,
    dayCount: keys.length,
    entryCount: selectedEntries.length,
    noteCount: selectedNotes.length,
    stateCount: selectedStates.length,
    eventCount: selectedEvents.length,
    incomeCents: income,
    expenseCents: expense,
  );
}

int _compareEvents(LifeEvent a, LifeEvent b) {
  final start = (a.startDate == null ? '' : dateKey(a.startDate!))
      .compareTo(b.startDate == null ? '' : dateKey(b.startDate!));
  if (start != 0) return start;
  final created = a.createdAt.compareTo(b.createdAt);
  return created != 0 ? created : a.id.compareTo(b.id);
}

String _time(DateTime value) =>
    '${value.hour.toString().padLeft(2, '0')}:${value.minute.toString().padLeft(2, '0')}';
String _wallTime(DateTime value) =>
    '${dateKey(value)} ${_time(value)}:${value.second.toString().padLeft(2, '0')}';
String _offset(int value) =>
    'UTC${value < 0 ? '-' : '+'}${(value.abs() ~/ 60).toString().padLeft(2, '0')}:${(value.abs() % 60).toString().padLeft(2, '0')}';

/// User-authored text stays literal even when it resembles Markdown headings,
/// HTML, links, images or numbered lists. Line breaks remain hard breaks.
String _markdownText(String text) => text
    .replaceAll('\r\n', '\n')
    .replaceAll('\r', '\n')
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAllMapped(RegExp(r'[\\`*_{}\[\]()#|~]'), (match) => '\\${match[0]}')
    .split('\n')
    .map((line) => line
        .replaceFirstMapped(RegExp(r'^[-+]'), (match) => '\\${match[0]}')
        .replaceFirstMapped(RegExp(r'^(\d+)\.'), (match) => '${match[1]}\\.')
        .replaceAllMapped(
            RegExp(r'^[ \t]+'),
            (match) =>
                match[0]!.replaceAll(' ', '&#32;').replaceAll('\t', '&#9;')))
    .join('  \n');

String recordExportMarkdown(
  RecordExportDocument document, {
  Map<String, String> photoPaths = const {},
}) {
  final result = StringBuffer();
  for (final block in document.blocks) {
    if (block.photoId != null) {
      final path = photoPaths[block.photoId];
      // The exporter supplies package-relative, generated names. Never emit an
      // App-private path, remote URL, traversal, query or Markdown injection.
      if (path == null ||
          !RegExp(r'^[A-Za-z0-9_-]+(?:/[A-Za-z0-9_-]+)*\.(?:jpg|jpeg|png|webp)$')
              .hasMatch(path)) {
        throw const FormatException('照片缺少有效的相对附件路径，不能生成完整 Markdown。');
      }
      result.writeln('![${_markdownText(block.text)}]($path)');
    } else if (block.level > 0) {
      if (block.level > 4) throw const FormatException('导出标题层级无效。');
      result.writeln(
          '${List.filled(block.level, '#').join()} ${_markdownText(block.text)}');
    } else {
      result.writeln(_markdownText(block.text));
    }
    result.writeln();
  }
  return result.toString();
}
