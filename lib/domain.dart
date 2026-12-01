import 'dart:convert';
import 'dart:math';

import 'photo_attachment.dart';
import 'note_place.dart';
import 'financial_plan_settings.dart';

export 'financial_plan_settings.dart'
    show AnnualTargetBasis, FinancialPlanSettings;

part 'finance_domain.dart';

const expenseCategories = <String>[
  '餐饮',
  '交通',
  '购物',
  '居住',
  '娱乐',
  '健康',
  '学习',
  '其他',
];
const incomeCategories = <String>['工资', '奖金', '理财', '其他'];
const maxMoneyCents = 99999999999;
const maxBackupBytes = 10 * 1024 * 1024;
const backupVersion = 2;
const maxNoteBodyLength = 10000;
const maxNoteTags = 10;
const maxNoteTagLength = 40;
const _absent = Object();

enum EntryKind { expense, income, transfer, adjustment }

enum RepeatUnit { daily, weekly, monthly }

String newId() {
  final random = Random.secure();
  final suffix = List.generate(
    16,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
  return '${DateTime.now().microsecondsSinceEpoch.toRadixString(16)}_$suffix';
}

DateTime dateOnly(DateTime value) =>
    DateTime(value.year, value.month, value.day);

String dateKey(DateTime value) => '${value.year.toString().padLeft(4, '0')}-'
    '${value.month.toString().padLeft(2, '0')}-'
    '${value.day.toString().padLeft(2, '0')}';

/// Parses decimal yuan directly into cents, without floating-point arithmetic.
int? parseMoney(String input) {
  final text = input.trim();
  if (text.length > 64 ||
      !RegExp(r'^[+-]?(?:\d+(?:\.\d{0,2})?|\.\d{1,2})$').hasMatch(text)) {
    return null;
  }
  final negative = text.startsWith('-');
  final unsigned = text.replaceFirst(RegExp(r'^[+-]'), '');
  final parts = unsigned.split('.');
  final whole = BigInt.tryParse(parts.first.isEmpty ? '0' : parts.first);
  if (whole == null) return null;
  final fraction = parts.length == 1 ? '00' : parts[1].padRight(2, '0');
  final result = whole * BigInt.from(100) + BigInt.parse(fraction);
  if (result > BigInt.from(maxMoneyCents)) return null;
  return result.toInt() * (negative ? -1 : 1);
}

String money(int cents, {bool symbol = true}) {
  final absolute = cents.abs();
  final whole = (absolute ~/ 100).toString().replaceAllMapped(
        RegExp(r'\B(?=(\d{3})+(?!\d))'),
        (_) => ',',
      );
  final fraction = (absolute % 100).toString().padLeft(2, '0');
  return '${cents < 0 ? '-' : ''}${symbol ? '¥' : ''}$whole.$fraction';
}

class Account {
  const Account({
    required this.id,
    required this.name,
    required this.openingBalanceCents,
    this.openingDate,
    this.classHistory = const [],
    this.counterparty = '',
    this.dueDate,
  });

  final String id;
  final String name;
  final int openingBalanceCents;

  final DateTime? openingDate;
  final List<AccountPolicy> classHistory;
  final String counterparty;
  final DateTime? dueDate;
  AssetClass get assetClass => assetClassAt(this, DateTime.now());

  Account copyWith(
          {String? id,
          String? name,
          int? openingBalanceCents,
          DateTime? openingDate,
          String? counterparty,
          Object? dueDate = _absent,
          List<AccountPolicy>? classHistory}) =>
      Account(
        id: id ?? this.id,
        name: name ?? this.name,
        openingBalanceCents: openingBalanceCents ?? this.openingBalanceCents,
        openingDate: openingDate ?? this.openingDate,
        classHistory: classHistory ?? this.classHistory,
        counterparty: counterparty ?? this.counterparty,
        dueDate:
            identical(dueDate, _absent) ? this.dueDate : dueDate as DateTime?,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'openingBalanceCents': openingBalanceCents,
        if (counterparty.isNotEmpty) 'counterparty': counterparty,
        if (dueDate != null) 'dueDate': dateKey(dueDate!),
        if (openingDate != null) 'openingDate': dateKey(openingDate!),
        if (classHistory.isNotEmpty)
          'classHistory': classHistory.map((v) => v.toJson()).toList(),
      };

  factory Account.fromJson(Map<String, dynamic> json) => Account(
        id: _string(json, 'id', max: 128),
        name: _string(json, 'name', max: 120),
        openingDate: json['openingDate'] == null
            ? null
            : _date(json['openingDate'], 'openingDate'),
        classHistory: _accountHistory(json),
        counterparty: json.containsKey('counterparty')
            ? _string(json, 'counterparty', empty: true, max: 120)
            : '',
        dueDate:
            json['dueDate'] == null ? null : _date(json['dueDate'], 'dueDate'),
        openingBalanceCents: _amount(
          json,
          'openingBalanceCents',
          signed: true,
          zero: true,
        ),
      );
}

class LedgerEntry {
  const LedgerEntry({
    required this.id,
    required this.kind,
    required this.amountCents,
    required this.accountId,
    this.toAccountId,
    required this.category,
    this.note = '',
    required this.date,
    this.recurringKey,
    this.financeType = FinanceType.standard,
    this.firstServiceMonth,
    this.prepaymentMonths = 0,
    this.extraExpenseCents = 0,
    this.valuationCents,
    this.refundOf,
    this.terminatePrepayment = false,
    this.postValuationAdjustment = false,
  });

  final String id;
  final EntryKind kind;
  final int amountCents;
  final String accountId;
  final String? toAccountId;
  final String category;
  final String note;
  final DateTime date;
  final String? recurringKey;
  final FinanceType financeType;
  final DateTime? firstServiceMonth;
  final int prepaymentMonths, extraExpenseCents;
  final int? valuationCents;
  final String? refundOf;
  final bool terminatePrepayment, postValuationAdjustment;

  LedgerEntry copyWith({
    String? id,
    EntryKind? kind,
    int? amountCents,
    String? accountId,
    Object? toAccountId = _absent,
    String? category,
    String? note,
    DateTime? date,
    Object? recurringKey = _absent,
  }) =>
      LedgerEntry(
        id: id ?? this.id,
        financeType: financeType,
        firstServiceMonth: firstServiceMonth,
        refundOf: refundOf,
        terminatePrepayment: terminatePrepayment,
        postValuationAdjustment: postValuationAdjustment,
        prepaymentMonths: prepaymentMonths,
        extraExpenseCents: extraExpenseCents,
        valuationCents: valuationCents,
        kind: kind ?? this.kind,
        amountCents: amountCents ?? this.amountCents,
        accountId: accountId ?? this.accountId,
        toAccountId: identical(toAccountId, _absent)
            ? this.toAccountId
            : toAccountId as String?,
        category: category ?? this.category,
        note: note ?? this.note,
        date: date ?? this.date,
        recurringKey: identical(recurringKey, _absent)
            ? this.recurringKey
            : recurringKey as String?,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'kind': kind.name,
        'amountCents': amountCents,
        'accountId': accountId,
        'toAccountId': toAccountId,
        'category': category,
        'note': note,
        'date': dateKey(date),
        'recurringKey': recurringKey,
        if (refundOf != null) 'refundOf': refundOf,
        if (terminatePrepayment) 'terminatePrepayment': true,
        if (postValuationAdjustment) 'postValuationAdjustment': true,
        if (financeType != FinanceType.standard)
          'financeType': financeType.name,
        if (firstServiceMonth != null)
          'firstServiceMonth': dateKey(firstServiceMonth!),
        if (prepaymentMonths != 0) 'prepaymentMonths': prepaymentMonths,
        if (extraExpenseCents != 0) 'extraExpenseCents': extraExpenseCents,
        if (valuationCents != null) 'valuationCents': valuationCents,
      };

  factory LedgerEntry.fromJson(Map<String, dynamic> json) {
    final kind = _enum(json, 'kind', EntryKind.values);
    final accountId = _string(json, 'accountId', max: 128);
    final toAccountId = _optionalString(json, 'toAccountId', max: 128);
    _validateTransfer(kind, accountId, toAccountId);
    final recurringKey = _optionalString(json, 'recurringKey', max: 200);
    if (recurringKey != null) _validateRecurringKey(recurringKey);
    return LedgerEntry(
      id: _string(json, 'id', max: 128),
      refundOf: _optionalString(json, 'refundOf', max: 128),
      postValuationAdjustment: json.containsKey('postValuationAdjustment')
          ? (json['postValuationAdjustment'] is bool
              ? json['postValuationAdjustment'] as bool
              : throw const FormatException('校准顺序无效'))
          : false,
      terminatePrepayment: json.containsKey('terminatePrepayment')
          ? (json['terminatePrepayment'] is bool
              ? json['terminatePrepayment'] as bool
              : throw const FormatException('终止计划状态无效'))
          : false,
      financeType: json.containsKey('financeType')
          ? _enum(json, 'financeType', FinanceType.values)
          : FinanceType.standard,
      firstServiceMonth: json['firstServiceMonth'] == null
          ? null
          : _date(json['firstServiceMonth'], 'firstServiceMonth'),
      prepaymentMonths: json.containsKey('prepaymentMonths')
          ? _amount(json, 'prepaymentMonths', zero: true)
          : 0,
      extraExpenseCents: json.containsKey('extraExpenseCents')
          ? _amount(json, 'extraExpenseCents', zero: true)
          : 0,
      valuationCents: json.containsKey('valuationCents')
          ? _amount(json, 'valuationCents', zero: true)
          : null,
      kind: kind,
      amountCents: _amount(
        json,
        'amountCents',
        signed: kind == EntryKind.adjustment,
        zero: kind == EntryKind.adjustment && json['valuationCents'] != null ||
            kind == EntryKind.income &&
                json['refundOf'] != null &&
                json['terminatePrepayment'] == true,
      ),
      accountId: accountId,
      toAccountId: toAccountId,
      category: _string(
        json,
        'category',
        empty: kind == EntryKind.transfer || kind == EntryKind.adjustment,
        max: 120,
      ),
      note: _string(json, 'note', empty: true, max: 4000),
      date: _date(json['date'], 'date'),
      recurringKey: recurringKey,
    );
  }
}

class RecurringRule {
  const RecurringRule({
    required this.id,
    required this.name,
    required this.kind,
    required this.amountCents,
    required this.accountId,
    this.toAccountId,
    required this.category,
    required this.unit,
    required this.startDate,
    this.endDate,
    this.enabled = true,
    this.processedThrough,
  });

  final String id;
  final String name;
  final EntryKind kind;
  final int amountCents;
  final String accountId;
  final String? toAccountId;
  final String category;
  final RepeatUnit unit;
  final DateTime startDate;
  final DateTime? endDate;
  final bool enabled;
  final DateTime? processedThrough;

  RecurringRule copyWith({
    String? id,
    String? name,
    EntryKind? kind,
    int? amountCents,
    String? accountId,
    Object? toAccountId = _absent,
    String? category,
    RepeatUnit? unit,
    DateTime? startDate,
    Object? endDate = _absent,
    bool? enabled,
    Object? processedThrough = _absent,
  }) =>
      RecurringRule(
        id: id ?? this.id,
        name: name ?? this.name,
        kind: kind ?? this.kind,
        amountCents: amountCents ?? this.amountCents,
        accountId: accountId ?? this.accountId,
        toAccountId: identical(toAccountId, _absent)
            ? this.toAccountId
            : toAccountId as String?,
        category: category ?? this.category,
        unit: unit ?? this.unit,
        startDate: startDate ?? this.startDate,
        endDate:
            identical(endDate, _absent) ? this.endDate : endDate as DateTime?,
        enabled: enabled ?? this.enabled,
        processedThrough: identical(processedThrough, _absent)
            ? this.processedThrough
            : processedThrough as DateTime?,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'kind': kind.name,
        'amountCents': amountCents,
        'accountId': accountId,
        'toAccountId': toAccountId,
        'category': category,
        'unit': unit.name,
        'startDate': dateKey(startDate),
        'endDate': endDate == null ? null : dateKey(endDate!),
        'enabled': enabled,
        'processedThrough':
            processedThrough == null ? null : dateKey(processedThrough!),
      };

  factory RecurringRule.fromJson(Map<String, dynamic> json) {
    final kind = _enum(json, 'kind', EntryKind.values);
    if (kind == EntryKind.adjustment)
      throw const FormatException('固定消费不能使用余额校准类型');
    final accountId = _string(json, 'accountId', max: 128);
    final toAccountId = _optionalString(json, 'toAccountId', max: 128);
    _validateTransfer(kind, accountId, toAccountId);
    final start = _date(json['startDate'], 'startDate');
    final end =
        json['endDate'] == null ? null : _date(json['endDate'], 'endDate');
    if (end != null && end.isBefore(start))
      throw const FormatException('固定消费结束日期不能早于开始日期');
    if (json['enabled'] is! bool) throw const FormatException('enabled 必须是布尔值');
    return RecurringRule(
      id: _string(json, 'id', max: 128),
      name: _string(json, 'name', max: 120),
      kind: kind,
      amountCents: _amount(json, 'amountCents'),
      accountId: accountId,
      toAccountId: toAccountId,
      category: _string(
        json,
        'category',
        empty: kind == EntryKind.transfer,
        max: 120,
      ),
      unit: _enum(json, 'unit', RepeatUnit.values),
      startDate: start,
      endDate: end,
      enabled: json['enabled'] as bool,
      processedThrough: json['processedThrough'] == null
          ? null
          : _date(json['processedThrough'], 'processedThrough'),
    );
  }
}

/// A text note is independent of accounts and accounting entries.
/// Instants are UTC; the original offsets preserve the recorded calendar day.
class LifeNote {
  LifeNote({
    required this.id,
    required this.body,
    required DateTime occurredAt,
    required DateTime createdAt,
    int? occurredOffsetMinutes,
    int? createdOffsetMinutes,
    List<String> tags = const [],
    this.place,
  })  : occurredAt = occurredAt.toUtc(),
        createdAt = createdAt.toUtc(),
        occurredOffsetMinutes =
            occurredOffsetMinutes ?? occurredAt.timeZoneOffset.inMinutes,
        createdOffsetMinutes =
            createdOffsetMinutes ?? createdAt.timeZoneOffset.inMinutes,
        tags = List.unmodifiable(tags);

  final String id;
  final String body;
  final DateTime occurredAt;
  final DateTime createdAt;
  final int occurredOffsetMinutes;
  final int createdOffsetMinutes;
  final List<String> tags;
  final NotePlace? place;

  // These getters expose wall-clock components, not new UTC instants.
  DateTime get occurredLocal =>
      occurredAt.add(Duration(minutes: occurredOffsetMinutes));
  DateTime get createdLocal =>
      createdAt.add(Duration(minutes: createdOffsetMinutes));

  /// Editing a note preserves its identity and original creation time.
  LifeNote copyWith({
    String? body,
    DateTime? occurredAt,
    int? occurredOffsetMinutes,
    List<String>? tags,
    NotePlace? place,
    bool clearPlace = false,
  }) =>
      LifeNote(
        id: id,
        body: body ?? this.body,
        occurredAt: occurredAt ?? this.occurredAt,
        createdAt: createdAt,
        occurredOffsetMinutes: occurredOffsetMinutes ??
            (occurredAt == null
                ? this.occurredOffsetMinutes
                : occurredAt.timeZoneOffset.inMinutes),
        createdOffsetMinutes: createdOffsetMinutes,
        tags: tags ?? this.tags,
        place: clearPlace ? null : place ?? this.place,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'body': body,
        'occurredAt': occurredAt.toIso8601String(),
        'createdAt': createdAt.toIso8601String(),
        'occurredOffsetMinutes': occurredOffsetMinutes,
        'createdOffsetMinutes': createdOffsetMinutes,
        'tags': tags,
        if (place != null) 'place': place!.toJson(),
      };

  factory LifeNote.fromJson(
    Map<String, dynamic> json, {
    bool allowEmpty = false,
  }) {
    final occurred = _utcTimestamp(json['occurredAt'], 'occurredAt');
    final created = _utcTimestamp(json['createdAt'], 'createdAt');
    final occurredOffset = _offsetMinutes(json['occurredOffsetMinutes']);
    final createdOffset = _offsetMinutes(json['createdOffsetMinutes']);
    for (final wallTime in [
      occurred.add(Duration(minutes: occurredOffset)),
      created.add(Duration(minutes: createdOffset)),
    ]) {
      if (wallTime.year < 1 || wallTime.year > 9999) {
        throw const FormatException('随记本地时间必须在 1 至 9999 年之间');
      }
    }
    final tags = json['tags'];
    if (tags is! List || tags.length > maxNoteTags) {
      throw const FormatException('随记标签必须是列表，最多 10 个');
    }
    final validatedTags = <String>[];
    for (final tag in tags) {
      if (tag is! String ||
          tag.trim().isEmpty ||
          tag != tag.trim() ||
          tag.length > maxNoteTagLength) {
        throw const FormatException('随记标签必须是非空文本，长度不超过 40');
      }
      validatedTags.add(tag);
    }
    _unique(validatedTags, '随记标签');
    return LifeNote(
      id: _string(json, 'id', max: 128),
      body: _string(json, 'body', max: maxNoteBodyLength, empty: allowEmpty),
      occurredAt: occurred,
      createdAt: created,
      occurredOffsetMinutes: occurredOffset,
      createdOffsetMinutes: createdOffset,
      tags: validatedTags,
      place:
          json.containsKey('place') ? NotePlace.fromJson(json['place']) : null,
    );
  }
}

/// Derived only from committed notes; deleting the last reference removes it.
List<NotePlace> historicalPlaces(List<LifeNote> notes) {
  final ordered = [...notes]..sort((a, b) {
      final created = b.createdAt.compareTo(a.createdAt);
      return created != 0 ? created : a.id.compareTo(b.id);
    });
  final seen = <String>{};
  return [
    for (final note in ordered)
      if (note.place != null &&
          seen.add(
            jsonEncode([
              note.place!.name.toLowerCase(),
              note.place!.address.toLowerCase(),
            ]),
          ))
        note.place!,
  ];
}

const maxEvents = 10000;
const maxEventLinks = 100000;
const maxEventNameLength = 100;
const maxEventDescriptionLength = 2000;

/// Events only reference original records; they never own ledger entries/photos.
class LifeEvent {
  LifeEvent({
    required this.id,
    required this.name,
    this.description = '',
    this.startDate,
    this.endDate,
    required DateTime createdAt,
    int? createdOffsetMinutes,
    Iterable<String> noteIds = const [],
    Iterable<String> entryIds = const [],
  })  : createdAt = createdAt.toUtc(),
        createdOffsetMinutes =
            createdOffsetMinutes ?? createdAt.timeZoneOffset.inMinutes,
        noteIds = List.unmodifiable(noteIds),
        entryIds = List.unmodifiable(entryIds);

  final String id, name, description;
  final DateTime? startDate, endDate;
  final DateTime createdAt;
  final int createdOffsetMinutes;
  final List<String> noteIds, entryIds;

  bool includesDate(DateTime date) =>
      startDate == null ||
      (dateKey(date).compareTo(dateKey(startDate!)) >= 0 &&
          dateKey(date).compareTo(dateKey(endDate!)) <= 0);

  LifeEvent copyWith({
    String? name,
    String? description,
    DateTime? startDate,
    DateTime? endDate,
    bool clearDates = false,
    Iterable<String>? noteIds,
    Iterable<String>? entryIds,
  }) =>
      LifeEvent(
        id: id,
        name: name ?? this.name,
        description: description ?? this.description,
        startDate: clearDates ? null : startDate ?? this.startDate,
        endDate: clearDates ? null : endDate ?? this.endDate,
        createdAt: createdAt,
        createdOffsetMinutes: createdOffsetMinutes,
        noteIds: noteIds ?? this.noteIds,
        entryIds: entryIds ?? this.entryIds,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'description': description,
        if (startDate != null) 'startDate': dateKey(startDate!),
        if (endDate != null) 'endDate': dateKey(endDate!),
        'createdAt': createdAt.toIso8601String(),
        'createdOffsetMinutes': createdOffsetMinutes,
        'noteIds': noteIds,
        'entryIds': entryIds,
      };

  factory LifeEvent.fromJson(Map<String, dynamic> json) {
    final name = _string(json, 'name', max: maxEventNameLength);
    final description = _string(
      json,
      'description',
      max: maxEventDescriptionLength,
      empty: true,
    );
    if (name != name.trim() || description != description.trim()) {
      throw const FormatException('事件名称和说明不能包含首尾空白');
    }
    final start = json.containsKey('startDate')
        ? _date(json['startDate'], 'startDate')
        : null;
    final end =
        json.containsKey('endDate') ? _date(json['endDate'], 'endDate') : null;
    if ((start == null) != (end == null) ||
        (start != null && dateKey(start).compareTo(dateKey(end!)) > 0)) {
      throw const FormatException('事件日期范围无效');
    }
    final created = _utcTimestamp(json['createdAt'], 'createdAt');
    final offset = _offsetMinutes(json['createdOffsetMinutes']);
    final wall = created.add(Duration(minutes: offset));
    if (wall.year < 1 || wall.year > 9999)
      throw const FormatException('事件创建时间超出范围');
    List<String> ids(String key) {
      final values = json[key];
      if (values is! List ||
          values.length > maxEventLinks ||
          values.any(
            (v) => v is! String || v.trim().isEmpty || v.length > 128,
          )) {
        throw FormatException('事件 $key 必须是有效的记录 ID 列表');
      }
      final result = values.cast<String>();
      _unique(result, '事件 $key');
      return result;
    }

    return LifeEvent(
      id: _string(json, 'id', max: 128),
      name: name,
      description: description,
      startDate: start,
      endDate: end,
      createdAt: created,
      createdOffsetMinutes: offset,
      noteIds: ids('noteIds'),
      entryIds: ids('entryIds'),
    );
  }
}

/// Called inside the same update that inserts the original record.
LedgerData linkRecordToEvent(
  LedgerData data,
  String eventId, {
  String? noteId,
  String? entryId,
}) {
  if ((noteId == null) == (entryId == null)) throw ArgumentError('需要一种记录类型');
  final event = data.events.where((e) => e.id == eventId).firstOrNull;
  if (event == null) throw StateError('原事件已不存在，未保存记录。可取消事件关联后重试。');
  if (noteId != null && !data.notes.any((n) => n.id == noteId) ||
      entryId != null && !data.entries.any((e) => e.id == entryId)) {
    throw StateError('关联的原记录不存在。');
  }
  return data.copyWith(
    events: data.events
        .map(
          (e) => e.id != eventId
              ? e
              : e.copyWith(
                  noteIds: {...e.noteIds, if (noteId != null) noteId},
                  entryIds: {...e.entryIds, if (entryId != null) entryId},
                ),
        )
        .toList(),
  );
}

int eventExpense(LedgerData data, LifeEvent event) {
  final ids = event.entryIds.toSet();
  return data.entries
      .where((e) => ids.contains(e.id) && e.kind == EntryKind.expense)
      .fold(0, (sum, e) => sum + e.amountCents);
}

LedgerData deleteLifeNote(LedgerData data, String id) => data.copyWith(
      notes: data.notes.where((n) => n.id != id).toList(),
      noteEntryLinks: data.noteEntryLinks.where((l) => l.noteId != id).toList(),
      photos: data.photos.where((p) => p.noteId != id).toList(),
      events: data.events
          .map((e) => e.copyWith(noteIds: e.noteIds.where((n) => n != id)))
          .toList(),
    );

LedgerData deleteLedgerEntry(LedgerData data, String id) {
  final entry = data.entries.where((e) => e.id == id).firstOrNull;
  return data.copyWith(
    entries: data.entries.where((e) => e.id != id).toList(),
    noteEntryLinks: data.noteEntryLinks.where((l) => l.entryId != id).toList(),
    events: data.events
        .map((e) => e.copyWith(entryIds: e.entryIds.where((n) => n != id)))
        .toList(),
    suppressedRecurringKeys: {
      ...data.suppressedRecurringKeys,
      if (entry?.recurringKey != null) entry!.recurringKey!,
    }.toList(),
  );
}

const maxNoteEntryLinks = 100000;

/// One typed edge; both navigation directions derive from this same list.
class NoteEntryLink {
  const NoteEntryLink({required this.noteId, required this.entryId});
  final String noteId, entryId;
  Map<String, dynamic> toJson() => {'noteId': noteId, 'entryId': entryId};
  factory NoteEntryLink.fromJson(Map<String, dynamic> json) => NoteEntryLink(
        noteId: _string(json, 'noteId', max: 128),
        entryId: _string(json, 'entryId', max: 128),
      );
}

Set<String> entriesLinkedToNote(LedgerData data, String? id) => {
      for (final link in data.noteEntryLinks)
        if (link.noteId == id) link.entryId,
    };
Set<String> notesLinkedToEntry(LedgerData data, String? id) => {
      for (final link in data.noteEntryLinks)
        if (link.entryId == id) link.noteId,
    };

LedgerData replaceNoteEntryLinks(
  LedgerData data, {
  required bool noteSide,
  required String sourceId,
  required Iterable<String> targetIds,
}) {
  final ids = targetIds.toSet();
  return data.copyWith(
    noteEntryLinks: [
      ...data.noteEntryLinks.where(
        (link) => noteSide ? link.noteId != sourceId : link.entryId != sourceId,
      ),
      for (final id in ids)
        NoteEntryLink(
          noteId: noteSide ? sourceId : id,
          entryId: noteSide ? id : sourceId,
        ),
    ],
  );
}

/// One optional observation per calendar day. An absent day has no score.
/// Notes continue to live in LifeNote and are joined by their recorded date.
class DailyState {
  const DailyState({
    required this.date,
    required this.mood,
    required this.energy,
  });

  final DateTime date;
  final int mood, energy;

  DailyState copyWith({DateTime? date, int? mood, int? energy}) => DailyState(
        date: date ?? this.date,
        mood: mood ?? this.mood,
        energy: energy ?? this.energy,
      );

  Map<String, dynamic> toJson() => {
        'date': dateKey(date),
        'mood': mood,
        'energy': energy,
      };

  factory DailyState.fromJson(Map<String, dynamic> json) {
    int score(String key) {
      final value = json[key];
      if (value is! int || value < 1 || value > 5) {
        throw FormatException('$key 必须是 1 至 5 的整数评分');
      }
      return value;
    }

    return DailyState(
      date: _date(json['date'], '状态日期'),
      mood: score('mood'),
      energy: score('energy'),
    );
  }
}

/// Optional fixed schedule for estimates only; this is not a time log.
class RoutineSettings {
  const RoutineSettings({
    this.sleepMinutesPerDay = 480,
    this.workMinutesPerWorkday = 480,
    this.commuteMinutesPerWorkday = 60,
    this.workdays = const [1, 2, 3, 4, 5],
  });

  final int sleepMinutesPerDay, workMinutesPerWorkday, commuteMinutesPerWorkday;
  final List<int> workdays;

  int freeMinutesFor(DateTime date) =>
      1440 -
      sleepMinutesPerDay -
      (workdays.contains(date.weekday)
          ? workMinutesPerWorkday + commuteMinutesPerWorkday
          : 0);

  Map<String, dynamic> toJson() => {
        'sleepMinutesPerDay': sleepMinutesPerDay,
        'workMinutesPerWorkday': workMinutesPerWorkday,
        'commuteMinutesPerWorkday': commuteMinutesPerWorkday,
        'workdays': workdays,
      };

  factory RoutineSettings.fromJson(Map<String, dynamic> json) {
    int minutes(String key) {
      final value = json[key];
      if (value is! int || value < 0 || value > 1440) {
        throw FormatException('$key 必须是 0 至 1440 的整数分钟');
      }
      return value;
    }

    final days = json['workdays'];
    if (days is! List ||
        days.length > 7 ||
        days.any((day) => day is! int || day < 1 || day > 7) ||
        days.toSet().length != days.length) {
      throw const FormatException('工作日必须是互不重复的星期一至星期日');
    }
    final result = RoutineSettings(
      sleepMinutesPerDay: minutes('sleepMinutesPerDay'),
      workMinutesPerWorkday: minutes('workMinutesPerWorkday'),
      commuteMinutesPerWorkday: minutes('commuteMinutesPerWorkday'),
      workdays: List<int>.unmodifiable(days.cast<int>()),
    );
    if (result.sleepMinutesPerDay +
            result.workMinutesPerWorkday +
            result.commuteMinutesPerWorkday >
        1440) {
      throw const FormatException('睡眠、工作与通勤每天合计不能超过 24 小时');
    }
    return result;
  }
}

class LedgerData {
  const LedgerData({
    this.accounts = const [],
    this.entries = const [],
    this.rules = const [],
    this.suppressedRecurringKeys = const [],
    this.goals = const [],
    this.financialPlans = const {},
    this.baselineDate,
    this.notes = const [],
    this.photos = const [],
    this.events = const [],
    this.noteEntryLinks = const [],
    this.dailyStates = const [],
    this.routine,
  });

  final List<Account> accounts;
  final List<LedgerEntry> entries;
  final List<RecurringRule> rules;
  final List<String> suppressedRecurringKeys;
  final List<SavingsGoal> goals;
  final Map<int, FinancialPlanSettings> financialPlans;
  final DateTime? baselineDate;
  final List<LifeNote> notes;
  final List<PhotoAttachment> photos;
  final List<LifeEvent> events;
  final List<NoteEntryLink> noteEntryLinks;
  final List<DailyState> dailyStates;
  final RoutineSettings? routine;

  List<PhotoAttachment> photosFor(String noteId) =>
      photos.where((p) => p.noteId == noteId).toList()
        ..sort((a, b) => a.order.compareTo(b.order));

  LedgerData copyWith({
    List<Account>? accounts,
    List<LedgerEntry>? entries,
    List<RecurringRule>? rules,
    List<String>? suppressedRecurringKeys,
    List<SavingsGoal>? goals,
    Map<int, FinancialPlanSettings>? financialPlans,
    DateTime? baselineDate,
    List<LifeNote>? notes,
    List<PhotoAttachment>? photos,
    List<LifeEvent>? events,
    List<NoteEntryLink>? noteEntryLinks,
    List<DailyState>? dailyStates,
    RoutineSettings? routine,
    bool clearRoutine = false,
  }) =>
      LedgerData(
        accounts: accounts ?? this.accounts,
        goals: goals ?? this.goals,
        financialPlans: financialPlans ?? this.financialPlans,
        baselineDate: baselineDate ?? this.baselineDate,
        entries: entries ?? this.entries,
        rules: rules ?? this.rules,
        suppressedRecurringKeys:
            suppressedRecurringKeys ?? this.suppressedRecurringKeys,
        notes: notes ?? this.notes,
        photos: photos ?? this.photos,
        events: events ?? this.events,
        noteEntryLinks: noteEntryLinks ?? this.noteEntryLinks,
        dailyStates: dailyStates ?? this.dailyStates,
        routine: clearRoutine ? null : routine ?? this.routine,
      );

  Map<String, dynamic> toJson() => {
        'accounts': accounts.map((value) => value.toJson()).toList(),
        if (goals.isNotEmpty) 'goals': goals.map((g) => g.toJson()).toList(),
        if (financialPlans.values.any((plan) => !plan.isEmpty))
          'financialPlans': [
            for (final year in financialPlans.keys.toList()..sort())
              if (!financialPlans[year]!.isEmpty)
                _encodeFinancialPlan(year, financialPlans[year]!),
          ],
        if (baselineDate != null) 'baselineDate': dateKey(baselineDate!),
        'entries': entries.map((value) => value.toJson()).toList(),
        'rules': rules.map((value) => value.toJson()).toList(),
        'suppressedRecurringKeys': suppressedRecurringKeys,
        'notes': notes.map((value) => value.toJson()).toList(),
        if (photos.isNotEmpty) 'photos': photos.map((p) => p.toJson()).toList(),
        if (events.isNotEmpty) 'events': events.map((e) => e.toJson()).toList(),
        if (noteEntryLinks.isNotEmpty)
          'noteEntryLinks': noteEntryLinks.map((l) => l.toJson()).toList(),
        if (dailyStates.isNotEmpty)
          'dailyStates': dailyStates.map((state) => state.toJson()).toList(),
        if (routine != null) 'routine': routine!.toJson(),
      };

  factory LedgerData.fromJson(Map<String, dynamic> json) {
    final accounts = _objects(json, 'accounts').map(Account.fromJson).toList();
    final goals = json.containsKey('goals')
        ? _objects(json, 'goals').map(SavingsGoal.fromJson).toList()
        : <SavingsGoal>[];
    final financialPlans = <int, FinancialPlanSettings>{};
    if (json.containsKey('financialPlans')) {
      for (final row in _objects(json, 'financialPlans')) {
        final plan = _decodeFinancialPlan(row);
        if (financialPlans.containsKey(plan.year)) {
          throw const FormatException('储蓄计划年度重复。');
        }
        financialPlans[plan.year] = plan;
      }
    }
    final baselineDate = json['baselineDate'] == null
        ? null
        : _date(json['baselineDate'], 'baselineDate');
    final entries = _objects(
      json,
      'entries',
    ).map(LedgerEntry.fromJson).toList();
    final rules = _objects(json, 'rules').map(RecurringRule.fromJson).toList();
    final photos = json.containsKey('photos')
        ? _objects(json, 'photos').map(PhotoAttachment.fromJson).toList()
        : <PhotoAttachment>[];
    final notes = _objects(
      json,
      'notes',
    ).map((n) => LifeNote.fromJson(n, allowEmpty: true)).toList();
    final events = json.containsKey('events')
        ? _objects(json, 'events').map(LifeEvent.fromJson).toList()
        : <LifeEvent>[];
    final noteEntryLinks = json.containsKey('noteEntryLinks')
        ? _objects(json, 'noteEntryLinks').map(NoteEntryLink.fromJson).toList()
        : <NoteEntryLink>[];
    final dailyStates = json.containsKey('dailyStates')
        ? _objects(json, 'dailyStates').map(DailyState.fromJson).toList()
        : <DailyState>[];
    _unique(dailyStates.map((state) => dateKey(state.date)), '状态日期');
    if (json['routine'] != null && json['routine'] is! Map<String, dynamic>) {
      throw const FormatException('作息设置格式无效');
    }
    final routine = json['routine'] == null
        ? null
        : RoutineSettings.fromJson(json['routine'] as Map<String, dynamic>);
    final suppressed = json.containsKey('suppressedRecurringKeys')
        ? json['suppressedRecurringKeys']
        : <dynamic>[];
    if (suppressed is! List ||
        suppressed.length > 100000 ||
        suppressed.any((value) => value is! String)) {
      throw const FormatException('suppressedRecurringKeys 必须是有效的字符串列表');
    }
    final suppressedKeys = suppressed.cast<String>().toList();
    for (final key in suppressedKeys) {
      _validateRecurringKey(key);
    }
    _unique(accounts.map((value) => value.id), '账户 ID');
    _unique(entries.map((value) => value.id), '账单 ID');
    _unique(rules.map((value) => value.id), '固定消费 ID');
    _unique(notes.map((value) => value.id), '随记 ID');
    _unique(photos.map((value) => value.id), '照片 ID');
    final noteIds = notes.map((n) => n.id).toSet();
    _unique(events.map((e) => e.id), '事件 ID');
    final entryIds = entries.map((e) => e.id).toSet();
    var linkCount = 0;
    if (events.length > maxEvents) throw const FormatException('事件最多 10000 个');
    for (final event in events) {
      linkCount += event.noteIds.length + event.entryIds.length;
      if (linkCount > maxEventLinks)
        throw const FormatException('事件关联总数最多 100000 条');
      if (event.noteIds.any((id) => !noteIds.contains(id)) ||
          event.entryIds.any((id) => !entryIds.contains(id))) {
        throw const FormatException('事件引用了不存在的记录');
      }
    }
    if (noteEntryLinks.length > maxNoteEntryLinks)
      throw const FormatException('随记账单关联最多 100000 条');
    final pairs = <(String, String)>{};
    for (final link in noteEntryLinks) {
      if (!noteIds.contains(link.noteId) || !entryIds.contains(link.entryId)) {
        throw const FormatException('随记账单关联引用了不存在的记录');
      }
      if (!pairs.add((link.noteId, link.entryId)))
        throw const FormatException('随记账单关联重复');
    }
    final originals = <String, PhotoAttachment>{};
    for (final photo in photos) {
      if (!noteIds.contains(photo.noteId)) {
        throw const FormatException('照片引用了不存在的随记');
      }
      final prior = originals[photo.relativePath];
      if (prior != null &&
          (prior.byteLength != photo.byteLength ||
              prior.width != photo.width ||
              prior.height != photo.height ||
              prior.capturedLocal != photo.capturedLocal ||
              prior.capturedOffsetMinutes != photo.capturedOffsetMinutes)) {
        throw const FormatException('同一原图的附件元数据不一致');
      }
      originals[photo.relativePath] = photo;
    }
    final byNote = <String, List<PhotoAttachment>>{};
    for (final photo in photos) {
      (byNote[photo.noteId] ??= []).add(photo);
    }
    for (final note in notes) {
      final attached = [...?byNote[note.id]]
        ..sort((a, b) => a.order.compareTo(b.order));
      if (note.body.trim().isEmpty && attached.isEmpty) {
        throw const FormatException('随记至少需要文字或一张照片');
      }
      if (attached.length > maxPhotosPerNote ||
          attached.asMap().entries.any((e) => e.value.order != e.key)) {
        throw const FormatException('每条随记最多 9 张照片，顺序必须连续');
      }
    }
    _unique(
      entries.map((value) => value.recurringKey).whereType<String>(),
      '固定消费记账标记',
    );
    _unique(suppressedKeys, '已删除固定消费标记');
    final accountIds = accounts.map((value) => value.id).toSet();
    void requireAccount(String id) {
      if (!accountIds.contains(id)) throw FormatException('引用了不存在的账户：$id');
    }

    _validateFinancialData(accounts, entries, goals);
    for (final entry in entries) {
      requireAccount(entry.accountId);
      if (entry.toAccountId != null) requireAccount(entry.toAccountId!);
    }
    for (final rule in rules) {
      requireAccount(rule.accountId);
      if (rule.toAccountId != null) requireAccount(rule.toAccountId!);
    }
    return LedgerData(
      accounts: List.unmodifiable(accounts),
      goals: List.unmodifiable(goals),
      financialPlans: Map.unmodifiable(financialPlans),
      baselineDate: baselineDate,
      entries: List.unmodifiable(entries),
      rules: List.unmodifiable(rules),
      suppressedRecurringKeys: List.unmodifiable(suppressedKeys),
      notes: List.unmodifiable(notes),
      photos: List.unmodifiable(photos),
      events: List.unmodifiable(events),
      noteEntryLinks: List.unmodifiable(noteEntryLinks),
      dailyStates: List.unmodifiable(dailyStates),
      routine: routine,
    );
  }
}

Map<String, Object> _encodeFinancialPlan(int year, FinancialPlanSettings plan) {
  if (year != plan.year) throw const FormatException('储蓄计划年度不一致。');
  return plan.toJson();
}

FinancialPlanSettings _decodeFinancialPlan(Map<String, dynamic> row) {
  final year = row['year'];
  const fields = {
    'year',
    'annualTargetBasis',
    'annualTargetCents',
    'fixedMonthlySavingsCents',
    'expectedMonthlyIncomeCents',
  };
  if (year is! int ||
      year < 1 ||
      year > 9999 ||
      row.keys.any((key) => !fields.contains(key))) {
    throw const FormatException('储蓄计划格式无效。');
  }
  int? amount(String key) =>
      row.containsKey(key) ? _amount(row, key, zero: true) : null;
  final plan = FinancialPlanSettings(
    year: year,
    annualTargetBasis: row.containsKey('annualTargetBasis')
        ? _enum(row, 'annualTargetBasis', AnnualTargetBasis.values)
        : AnnualTargetBasis.netSavings,
    annualTargetCents: amount('annualTargetCents'),
    fixedMonthlySavingsCents: amount('fixedMonthlySavingsCents'),
    expectedMonthlyIncomeCents: amount('expectedMonthlyIncomeCents'),
  );
  if (plan.isEmpty) throw const FormatException('储蓄计划未填写金额。');
  return plan;
}

int accountBalance(LedgerData data, String accountId) {
  final account =
      data.accounts.where((value) => value.id == accountId).firstOrNull;
  if (account == null)
    throw ArgumentError.value(accountId, 'accountId', '账户不存在');
  var result = account.openingBalanceCents;
  for (final entry in data.entries) {
    if (entry.accountId == accountId) {
      switch (entry.kind) {
        case EntryKind.expense:
        case EntryKind.transfer:
          result -= entry.amountCents;
        case EntryKind.income:
        case EntryKind.adjustment:
          result += entry.amountCents;
      }
    }
    if (entry.kind == EntryKind.transfer && entry.toAccountId == accountId) {
      result += entry.amountCents;
    }
  }
  return result;
}

int totalAssets(LedgerData data) {
  var result = data.accounts.fold<int>(
    0,
    (sum, account) => sum + account.openingBalanceCents,
  );
  for (final entry in data.entries) {
    switch (entry.kind) {
      case EntryKind.expense:
        result -= entry.amountCents;
      case EntryKind.income:
      case EntryKind.adjustment:
        result += entry.amountCents;
      case EntryKind.transfer:
        break;
    }
  }
  return result;
}

class MonthReport {
  const MonthReport({
    required this.incomeCents,
    required this.expenseCents,
    required this.balanceCents,
    required this.categoryExpenses,
    required this.dailyExpenses,
  });

  final int incomeCents;
  final int expenseCents;
  final int balanceCents;
  final Map<String, int> categoryExpenses;
  final List<int> dailyExpenses;
}

MonthReport reportForMonth(LedgerData data, DateTime month, {DateTime? asOf}) {
  var income = 0;
  var expense = 0;
  final categories = <String, int>{};
  final daily = List<int>.filled(
    DateTime(month.year, month.month + 1, 0).day,
    0,
  );
  final cutoff = asOf == null ? null : dateOnly(asOf);
  for (final entry in data.entries) {
    if (entry.date.year != month.year ||
        entry.date.month != month.month ||
        (cutoff != null && dateOnly(entry.date).isAfter(cutoff))) continue;
    if (entry.kind == EntryKind.income) income += entry.amountCents;
    if (entry.kind == EntryKind.expense) {
      expense += entry.amountCents;
      categories.update(
        entry.category,
        (value) => value + entry.amountCents,
        ifAbsent: () => entry.amountCents,
      );
      daily[entry.date.day - 1] += entry.amountCents;
    }
  }
  return MonthReport(
    incomeCents: income,
    expenseCents: expense,
    balanceCents: income - expense,
    categoryExpenses: Map.unmodifiable(categories),
    dailyExpenses: List.unmodifiable(daily),
  );
}

/// Day arithmetic uses calendar components, so daylight-saving transitions do
/// not move a scheduled entry to an adjacent calendar date.
int _daysBetween(DateTime first, DateTime last) => DateTime.utc(
      last.year,
      last.month,
      last.day,
    ).difference(DateTime.utc(first.year, first.month, first.day)).inDays;

Iterable<DateTime> _dueDates(RecurringRule rule, DateTime through) sync* {
  final start = dateOnly(rule.startDate);
  var first = start;
  if (rule.processedThrough != null) {
    final cursor = rule.processedThrough!;
    final after = DateTime(cursor.year, cursor.month, cursor.day + 1);
    if (after.isAfter(first)) first = after;
  }
  var last = dateOnly(through);
  if (rule.endDate != null && dateOnly(rule.endDate!).isBefore(last))
    last = dateOnly(rule.endDate!);
  if (first.isAfter(last)) return;
  if (rule.unit == RepeatUnit.monthly) {
    var monthOffset =
        (first.year - start.year) * 12 + first.month - start.month;
    while (true) {
      final month = DateTime(start.year, start.month + monthOffset);
      final days = DateTime(month.year, month.month + 1, 0).day;
      final due = DateTime(month.year, month.month, min(start.day, days));
      if (due.isAfter(last)) break;
      if (!due.isBefore(first)) yield due;
      monthOffset++;
    }
  } else {
    final interval = rule.unit == RepeatUnit.daily ? 1 : 7;
    final elapsed = _daysBetween(start, first);
    var offset = ((elapsed + interval - 1) ~/ interval) * interval;
    while (true) {
      final due = DateTime(start.year, start.month, start.day + offset);
      if (due.isAfter(last)) break;
      yield due;
      offset += interval;
    }
  }
}

/// Dates on the original schedule, including occurrences already posted.
Iterable<DateTime> recurringDates(
    RecurringRule rule, DateTime from, DateTime through) {
  final start = dateOnly(from);
  final beforeStart = DateTime(start.year, start.month, start.day - 1);
  return _dueDates(rule.copyWith(processedThrough: beforeStart), through);
}

List<LedgerEntry> pendingRecurring(LedgerData data, DateTime through) {
  final existing = <String>{
    ...data.suppressedRecurringKeys,
    ...data.entries.map((value) => value.recurringKey).whereType<String>(),
  };
  final pending = <LedgerEntry>[];
  for (final rule in data.rules) {
    if (!rule.enabled) continue;
    var count = 0;
    for (final due in _dueDates(rule, through)) {
      final key = '${rule.id}:${dateKey(due)}';
      if (!existing.add(key)) continue;
      count++;
      if (count > 3660) {
        throw StateError('「${rule.name}」待补记超过 3660 笔，请先调整开始日期或分段处理。');
      }
      pending.add(
        LedgerEntry(
          id: newId(),
          kind: rule.kind,
          amountCents: rule.amountCents,
          accountId: rule.accountId,
          toAccountId: rule.toAccountId,
          category: rule.category,
          note: rule.name,
          date: due,
          recurringKey: key,
        ),
      );
    }
  }
  pending.sort((a, b) {
    final byDate = a.date.compareTo(b.date);
    return byDate == 0 ? a.recurringKey!.compareTo(b.recurringKey!) : byDate;
  });
  return pending;
}

LedgerData applyRecurring(LedgerData data, DateTime through) {
  final pending = pendingRecurring(data, through);
  final cutoff = dateOnly(through);
  return data.copyWith(
    entries: [...data.entries, ...pending],
    rules: data.rules.map((rule) {
      if (!rule.enabled ||
          (rule.processedThrough != null &&
              !cutoff.isAfter(dateOnly(rule.processedThrough!)))) return rule;
      return rule.copyWith(processedThrough: cutoff);
    }).toList(),
  );
}

String encodeBackup(LedgerData data) {
  if (data.photos.isNotEmpty) {
    throw const FormatException('含照片的数据请导出完整备份包，不能仅导出 JSON。');
  }
  return encodeSnapshot(data);
}

String encodeSnapshot(LedgerData data) {
  // Keep the oldest compatible representation when newer features are absent.
  // The chosen version determines every required collection, including empties.
  var version = backupVersion;
  if (data.photos.isNotEmpty) version = 3;
  if (data.notes.any((note) => note.place != null)) version = 4;
  if (data.events.isNotEmpty) version = 5;
  if (data.noteEntryLinks.isNotEmpty) version = 6;
  if (data.dailyStates.isNotEmpty || data.routine != null) version = 7;
  return const JsonEncoder.withIndent('  ').convert({
    'version': version,
    'currency': 'CNY',
    'data': {
      ...data.toJson(),
      if (version >= 3) 'photos': data.photos.map((p) => p.toJson()).toList(),
      if (version >= 5) 'events': data.events.map((e) => e.toJson()).toList(),
      if (version >= 6)
        'noteEntryLinks':
            data.noteEntryLinks.map((link) => link.toJson()).toList(),
      if (version >= 7) ...{
        'dailyStates': data.dailyStates.map((state) => state.toJson()).toList(),
        'routine': data.routine?.toJson(),
      },
    },
  });
}

LedgerData decodeBackup(String source) =>
    _decodeSnapshot(source, allowPhotos: false);
LedgerData decodeSnapshot(String source) =>
    _decodeSnapshot(source, allowPhotos: true);

LedgerData _decodeSnapshot(String source, {required bool allowPhotos}) {
  if (source.length > maxBackupBytes ||
      utf8.encode(source).length > maxBackupBytes) {
    throw const FormatException('备份文件不能超过 10 MB');
  }
  final dynamic decoded;
  try {
    decoded = jsonDecode(source);
  } on FormatException {
    throw const FormatException('备份不是有效的 JSON 文件');
  }
  if (decoded is! Map<String, dynamic>)
    throw const FormatException('备份顶层必须是对象');
  if (decoded['version'] is! int ||
      ![1, 2, if (allowPhotos) 3, 4, 5, 6, 7].contains(decoded['version']))
    throw const FormatException('不支持的备份版本');
  if (decoded['currency'] != 'CNY')
    throw const FormatException('仅支持人民币 CNY 备份');
  if (decoded['data'] is! Map<String, dynamic>)
    throw const FormatException('备份缺少有效的 data 对象');
  final data = decoded['data'] as Map<String, dynamic>;
  if (decoded['version'] < 7 &&
      (data.containsKey('dailyStates') || data.containsKey('routine'))) {
    throw const FormatException('每日状态和作息设置必须使用 v7 快照');
  }
  if (decoded['version'] >= 7 &&
      (!data.containsKey('dailyStates') || !data.containsKey('routine'))) {
    throw const FormatException('生活状态快照缺少状态列表或作息设置');
  }
  if (decoded['version'] < 6 && data.containsKey('noteEntryLinks')) {
    throw const FormatException('随记账单关联必须使用 v6 快照');
  }
  if (decoded['version'] >= 6 && !data.containsKey('noteEntryLinks')) {
    throw const FormatException('直接关联快照缺少关系列表');
  }
  if (decoded['version'] < 5 && data.containsKey('events')) {
    throw const FormatException('事件数据必须使用 v5 快照');
  }
  if (decoded['version'] >= 5 && !data.containsKey('events')) {
    throw const FormatException('事件快照缺少事件列表');
  }
  if (decoded['version'] < 3 && data.containsKey('photos')) {
    throw const FormatException('旧 JSON 备份不能包含照片引用');
  }
  if (decoded['version'] >= 3 && !data.containsKey('photos')) {
    throw const FormatException('照片快照缺少附件列表');
  }
  if (!allowPhotos &&
      data.containsKey('photos') &&
      (data['photos'] is! List || (data['photos'] as List).isNotEmpty)) {
    throw const FormatException('含照片的数据请恢复完整备份包');
  }
  if (decoded['version'] < 4 &&
      data['notes'] is List &&
      (data['notes'] as List).any((n) => n is Map && n.containsKey('place'))) {
    throw const FormatException('地点数据必须使用 v4 快照');
  }
  if (decoded['version'] == 1) {
    // A v1 document cannot contain life records. Reject ambiguous input rather
    // than silently discarding a mislabeled note collection.
    if (data.containsKey('notes')) {
      throw const FormatException('v1 备份不能包含随记，请使用 v2 备份');
    }
    return LedgerData.fromJson({...data, 'notes': <dynamic>[]});
  }
  return LedgerData.fromJson(data);
}

DateTime _utcTimestamp(dynamic value, String field) {
  final match = value is String
      ? RegExp(
          r'^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2}):(\d{2})(?:\.(\d{1,6}))?Z$',
        ).firstMatch(value)
      : null;
  if (match == null) throw FormatException('$field 必须是带 Z 的 UTC 时间');
  final parts = [for (var i = 1; i <= 6; i++) int.parse(match.group(i)!)];
  final result = DateTime.tryParse(value as String);
  if (result == null ||
      parts[0] < 1 ||
      result.year != parts[0] ||
      result.month != parts[1] ||
      result.day != parts[2] ||
      result.hour != parts[3] ||
      result.minute != parts[4] ||
      result.second != parts[5]) {
    throw FormatException('$field 时间不存在');
  }
  return result;
}

int _offsetMinutes(dynamic value) {
  if (value is! int || value < -840 || value > 840) {
    throw const FormatException('随记时区偏移必须是 -840 至 840 的整数分钟');
  }
  return value;
}

String exportCsv(LedgerData data) {
  final names = {for (final account in data.accounts) account.id: account.name};
  const kinds = {
    EntryKind.expense: '支出',
    EntryKind.income: '收入',
    EntryKind.transfer: '转账',
    EntryKind.adjustment: '余额校准',
  };
  String cell(String value) {
    final safe = RegExp(r'^\s*[=+\-@]').hasMatch(value) ? "'$value" : value;
    return '"${safe.replaceAll('"', '""')}"';
  }

  final rows = <String>['日期,类型,分类,账户,转入账户,金额,备注'];
  final entries = [...data.entries]..sort((a, b) => a.date.compareTo(b.date));
  for (final entry in entries) {
    final amount = '${entry.amountCents < 0 ? '-' : ''}'
        '${entry.amountCents.abs() ~/ 100}.${(entry.amountCents.abs() % 100).toString().padLeft(2, '0')}';
    rows.add(
      [
        cell(dateKey(entry.date)),
        cell(kinds[entry.kind]!),
        cell(entry.category),
        cell(names[entry.accountId] ?? entry.accountId),
        cell(
          entry.toAccountId == null
              ? ''
              : names[entry.toAccountId!] ?? entry.toAccountId!,
        ),
        amount,
        cell(entry.note),
      ].join(','),
    );
  }
  return '\uFEFF${rows.join('\r\n')}\r\n';
}

String _string(
  Map<String, dynamic> json,
  String key, {
  bool empty = false,
  int max = 4000,
}) {
  final value = json[key];
  if (value is! String ||
      value.length > max ||
      (!empty && value.trim().isEmpty)) {
    throw FormatException('$key 必须是${empty ? '' : '非空'}字符串，且长度不超过 $max');
  }
  return value;
}

String? _optionalString(
  Map<String, dynamic> json,
  String key, {
  required int max,
}) =>
    json[key] == null ? null : _string(json, key, max: max);

int _amount(
  Map<String, dynamic> json,
  String key, {
  bool signed = false,
  bool zero = false,
}) {
  final value = json[key];
  if (value is! int ||
      value > maxMoneyCents ||
      value < -maxMoneyCents ||
      (!zero && value == 0) ||
      (!signed && value < 0)) {
    throw FormatException('$key 金额无效：必须使用整数分，且在允许范围内');
  }
  return value;
}

T _enum<T extends Enum>(Map<String, dynamic> json, String key, List<T> values) {
  for (final value in values) {
    if (value.name == json[key]) return value;
  }
  throw FormatException('$key 包含不支持的类型');
}

DateTime _date(dynamic value, String field) {
  if (value is! String || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) {
    throw FormatException('$field 日期格式必须是 YYYY-MM-DD');
  }
  final parts = value.split('-').map(int.parse).toList();
  if (parts[0] < 1) throw FormatException('$field 年份无效');
  final result = DateTime(parts[0], parts[1], parts[2]);
  if (result.year != parts[0] ||
      result.month != parts[1] ||
      result.day != parts[2]) {
    throw FormatException('$field 日期不存在');
  }
  return result;
}

void _validateTransfer(EntryKind kind, String from, String? to) {
  if (kind == EntryKind.transfer) {
    if (to == null || to == from) throw const FormatException('转账必须选择两个不同账户');
  } else if (to != null) {
    throw const FormatException('只有转账可以设置转入账户');
  }
}

void _validateRecurringKey(String key) {
  final split = key.lastIndexOf(':');
  if (key.length > 200 ||
      split <= 0 ||
      key.substring(0, split).trim().isEmpty) {
    throw const FormatException('固定消费记账标记无效');
  }
  _date(key.substring(split + 1), '固定消费记账标记');
}

List<Map<String, dynamic>> _objects(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value is! List ||
      value.length > 100000 ||
      value.any((item) => item is! Map<String, dynamic>)) {
    throw FormatException('$key 必须是有效的对象列表，最多 100000 条');
  }
  return value.cast<Map<String, dynamic>>();
}

void _unique(Iterable<String> values, String name) {
  final seen = <String>{};
  for (final value in values) {
    if (!seen.add(value)) throw FormatException('$name 重复：$value');
  }
}
