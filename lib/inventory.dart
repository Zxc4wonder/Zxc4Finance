import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'finance.dart';

String _text(Map map, String key, {int limit = 256}) {
  final value = map[key];
  if (value is! String || value.trim().isEmpty || value.length > limit)
    throw FormatException('盘点字段 $key 无效');
  return value;
}

int _int(Map map, String key) {
  final value = map[key];
  if (value is! int) throw FormatException('盘点整数 $key 无效');
  return value;
}

int? _optionalInt(Map map, String key) =>
    map[key] == null ? null : _int(map, key);
bool _bool(Map map, String key) {
  final value = map[key];
  if (value is! bool) throw FormatException('盘点标记 $key 无效');
  return value;
}

DateTime _day(dynamic value) {
  if (value is! String || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value))
    throw const FormatException('盘点日期无效');
  final parsed = DateTime.tryParse(value);
  if (parsed == null || parsed.year < 1 || dateKey(parsed) != value)
    throw const FormatException('盘点日期无效');
  return dateOnly(parsed);
}

List<T> _list<T>(Map map, String key, T Function(Map<String, dynamic>) read) {
  final value = map[key];
  if (value is! List || value.length > 100000)
    throw FormatException('盘点列表 $key 无效');
  return [
    for (final item in value)
      if (item is Map<String, dynamic>)
        read(item)
      else
        throw FormatException('盘点列表 $key 中存在无效数据')
  ];
}

List<String> _ids(Map map, String key) {
  final values = map[key];
  if (values is! List ||
      values.length > 100000 ||
      values.any((v) => v is! String || v.isEmpty || v.length > 128))
    throw FormatException('盘点引用 $key 无效');
  final ids = values.cast<String>();
  if (ids.toSet().length != ids.length) throw const FormatException('盘点引用重复');
  return List.unmodifiable(ids);
}

void _checkId(String id) {
  if (id.isEmpty || id.length > 128) throw const FormatException('盘点 ID 无效');
}

/// Financial tables may be read in a different order after reopening SQLite.
class _ReadState {
  String? revision;
  List<LedgerEntry>? input;
  DateTime? effectiveDate, previousDate;
  LedgerData? overlay;
  _Impacts? impacts;
  final valuations = <DateTime, Map<String, DateTime>>{};
  final periods = <(DateTime, DateTime), FinanceMonth>{};
}

final _states = Expando<_ReadState>();
_ReadState _state(LedgerData data) => _states[data] ??= _ReadState();

String inventoryRevision(LedgerData data) =>
    _state(data).revision ??= _digest(data);
String _digest(LedgerData data) {
  List<Map<String, dynamic>> ordered(Iterable<Map<String, dynamic>> rows) =>
      rows.toList()
        ..sort((a, b) => (a['id'] as String).compareTo(b['id'] as String));
  final document = {
    'accounts': ordered(data.accounts.map((v) => v.toJson())),
    'entries': ordered(data.entries.map((v) => v.toJson())),
    'rules': ordered(data.rules.map((v) => v.toJson())),
    'suppressed': data.suppressedRecurringKeys.toList()..sort(),
    'goals': ordered(data.goals.map((v) => v.toJson())),
    'baseline': data.baselineDate == null ? null : dateKey(data.baselineDate!),
  };
  return sha256.convert(utf8.encode(jsonEncode(document))).toString();
}

class InventoryDraft {
  InventoryDraft(
      {required this.id,
      required DateTime date,
      required this.baseRevision,
      Map<String, int> actualCents = const {},
      List<LedgerEntry> entries = const [],
      this.stage = 0,
      this.comparisonBound = false,
      this.previousId})
      : date = dateOnly(date),
        actualCents = Map.unmodifiable(actualCents),
        entries = List.unmodifiable(entries) {
    _checkId(id);
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(baseRevision) ||
        stage < 0 ||
        stage > 2 ||
        this.date.year < 1 ||
        this.date.year > 9999) throw const FormatException('盘点草稿基线、日期或阶段无效');
    if (actualCents.length > 100000 || entries.length > 100000)
      throw const FormatException('盘点草稿超出容量');
    for (final id in actualCents.keys) {
      _checkId(id);
    }
    if (previousId != null) _checkId(previousId!);
  }
  final String id, baseRevision;
  final DateTime date;
  final Map<String, int> actualCents;
  final List<LedgerEntry> entries;
  final int stage;
  final bool comparisonBound;
  final String? previousId;
  InventoryDraft copyWith(
          {Map<String, int>? actualCents,
          List<LedgerEntry>? entries,
          int? stage}) =>
      InventoryDraft(
          id: id,
          date: date,
          baseRevision: baseRevision,
          actualCents: actualCents ?? this.actualCents,
          entries: entries ?? this.entries,
          stage: stage ?? this.stage,
          comparisonBound: comparisonBound,
          previousId: previousId);
  Map<String, dynamic> toJson() => {
        'id': id,
        'date': dateKey(date),
        'baseRevision': baseRevision,
        'actualCents': actualCents,
        'entries': entries.map((e) => e.toJson()).toList(),
        'stage': stage,
        'comparisonBound': comparisonBound,
        'previousId': previousId
      };
  factory InventoryDraft.fromJson(Map<String, dynamic> map) {
    final actual = map['actualCents'];
    if (actual is! Map<String, dynamic> || actual.values.any((v) => v is! int))
      throw const FormatException('实际余额格式无效');
    return InventoryDraft(
        id: _text(map, 'id'),
        date: _day(map['date']),
        baseRevision: _text(map, 'baseRevision'),
        actualCents: actual.cast<String, int>(),
        entries: _list(map, 'entries', LedgerEntry.fromJson),
        stage: _int(map, 'stage'),
        comparisonBound: map.containsKey('comparisonBound')
            ? _bool(map, 'comparisonBound')
            : false,
        previousId:
            map['previousId'] == null ? null : _text(map, 'previousId'));
  }
}

InventoryDraft startInventory(LedgerData data, DateTime date,
    {String? id,
    DateTime? today,
    InventoryReport? previous,
    bool bindComparison = false}) {
  final end = dateOnly(date);
  if (end.isAfter(dateOnly((today ?? DateTime.now()).toLocal())))
    throw const FormatException('盘点日不能晚于今天');
  if (previous != null && !previous.date.isBefore(end))
    throw const FormatException('比较基线必须早于盘点日');
  return InventoryDraft(
      id: id ?? newId(),
      date: end,
      baseRevision: inventoryRevision(data),
      comparisonBound: bindComparison || previous != null,
      previousId: previous?.id);
}

InventoryDraft refreshInventory(LedgerData data, InventoryDraft draft,
        {DateTime? date,
        DateTime? today,
        InventoryReport? previous,
        bool bindComparison = false}) =>
    startInventory(data, date ?? draft.date,
        id: draft.id,
        today: today,
        previous: previous,
        bindComparison: bindComparison);

InventoryDraft withInventoryEntry(InventoryDraft draft, LedgerEntry entry) =>
    draft.copyWith(entries: [
      for (final old in draft.entries)
        if (old.id != entry.id) old,
      entry
    ]);

class InventoryRow {
  InventoryRow(
      {required this.accountId,
      required this.name,
      required this.assetClass,
      required this.bookCents,
      required this.projectedCents,
      this.actualCents,
      this.valuationDate,
      required this.staleValuation,
      List<String> entryIds = const [],
      required this.resolution})
      : entryIds = List.unmodifiable(entryIds);
  final String accountId, name, resolution;
  final AssetClass assetClass;
  final int bookCents, projectedCents;
  final int? actualCents;
  final DateTime? valuationDate;
  final bool staleValuation;
  final List<String> entryIds;
  bool get reviewed => actualCents != null;
  int? get differenceCents =>
      actualCents == null ? null : actualCents! - bookCents;
  int? get gapCents =>
      actualCents == null ? null : actualCents! - projectedCents;
  Map<String, dynamic> toJson() => {
        'accountId': accountId,
        'name': name,
        'assetClass': assetClass.name,
        'bookCents': bookCents,
        'projectedCents': projectedCents,
        'actualCents': actualCents,
        'valuationDate': valuationDate == null ? null : dateKey(valuationDate!),
        'staleValuation': staleValuation,
        'entryIds': entryIds,
        'resolution': resolution
      };
  factory InventoryRow.fromJson(Map<String, dynamic> m) => InventoryRow(
      accountId: _text(m, 'accountId'),
      name: _text(m, 'name'),
      assetClass: AssetClass.values.firstWhere((c) => c.name == m['assetClass'],
          orElse: () => throw const FormatException('账户分类无效')),
      bookCents: _int(m, 'bookCents'),
      projectedCents: _int(m, 'projectedCents'),
      actualCents: _optionalInt(m, 'actualCents'),
      valuationDate:
          m['valuationDate'] == null ? null : _day(m['valuationDate']),
      staleValuation: _bool(m, 'staleValuation'),
      entryIds: _ids(m, 'entryIds'),
      resolution: _text(m, 'resolution', limit: 2000));
}

class InventoryMetrics {
  const InventoryMetrics(
      {required this.assetCents,
      required this.debtCents,
      required this.netCents,
      required this.spendableCents,
      required this.unclassifiedCents,
      required this.covered,
      this.cashInCents,
      this.cashOutCents,
      this.incomeCents,
      this.consumptionCents,
      this.investmentCents,
      this.growthCents});
  final int assetCents, debtCents, netCents, spendableCents, unclassifiedCents;
  final bool covered;
  final int? cashInCents,
      cashOutCents,
      incomeCents,
      consumptionCents,
      investmentCents,
      growthCents;
  int? get cashNetCents =>
      cashInCents == null ? null : cashInCents! - cashOutCents!;
  int? get netSavingsCents =>
      incomeCents == null ? null : incomeCents! - consumptionCents!;
  Map<String, dynamic> toJson() => {
        'assetCents': assetCents,
        'debtCents': debtCents,
        'netCents': netCents,
        'spendableCents': spendableCents,
        'unclassifiedCents': unclassifiedCents,
        'covered': covered,
        'cashInCents': cashInCents,
        'cashOutCents': cashOutCents,
        'incomeCents': incomeCents,
        'consumptionCents': consumptionCents,
        'investmentCents': investmentCents,
        'growthCents': growthCents
      };
  factory InventoryMetrics.fromJson(Map<String, dynamic> m) {
    final metrics = InventoryMetrics(
        assetCents: _int(m, 'assetCents'),
        debtCents: _int(m, 'debtCents'),
        netCents: _int(m, 'netCents'),
        spendableCents: _int(m, 'spendableCents'),
        unclassifiedCents: _int(m, 'unclassifiedCents'),
        covered: _bool(m, 'covered'),
        cashInCents: _optionalInt(m, 'cashInCents'),
        cashOutCents: _optionalInt(m, 'cashOutCents'),
        incomeCents: _optionalInt(m, 'incomeCents'),
        consumptionCents: _optionalInt(m, 'consumptionCents'),
        investmentCents: _optionalInt(m, 'investmentCents'),
        growthCents: _optionalInt(m, 'growthCents'));
    final values = [
      metrics.cashOutCents,
      metrics.incomeCents,
      metrics.consumptionCents,
      metrics.investmentCents
    ];
    if (values.any((v) => (v == null) != (metrics.cashInCents == null)) ||
        metrics.assetCents < 0 ||
        metrics.debtCents < 0 ||
        metrics.netCents !=
            metrics.assetCents - metrics.debtCents + metrics.unclassifiedCents)
      throw const FormatException('盘点报告金额无法核对');
    return metrics;
  }
}

class InventoryGoal {
  const InventoryGoal(
      {required this.id,
      required this.name,
      required this.accountId,
      required this.targetCents,
      required this.reservedCents,
      required this.accountShortfallCents,
      this.fundingKnown = true});
  final String id, name, accountId;
  final int targetCents, reservedCents, accountShortfallCents;
  final bool fundingKnown;
  double get progress => reservedCents / targetCents;
  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'accountId': accountId,
        'targetCents': targetCents,
        'reservedCents': reservedCents,
        'fundingKnown': fundingKnown,
        'accountShortfallCents': accountShortfallCents
      };
  factory InventoryGoal.fromJson(Map<String, dynamic> m) {
    final g = InventoryGoal(
        id: _text(m, 'id'),
        name: _text(m, 'name'),
        accountId: _text(m, 'accountId'),
        targetCents: _int(m, 'targetCents'),
        reservedCents: _int(m, 'reservedCents'),
        fundingKnown:
            m.containsKey('fundingKnown') ? _bool(m, 'fundingKnown') : true,
        accountShortfallCents: _int(m, 'accountShortfallCents'));
    if (g.targetCents <= 0 ||
        g.reservedCents < 0 ||
        g.accountShortfallCents < 0) throw const FormatException('盘点目标金额无效');
    return g;
  }
}

class InventoryReport {
  InventoryReport(
      {required this.id,
      required this.date,
      required this.completedAt,
      required this.complete,
      required this.metrics,
      required this.goalsAvailable,
      required List<InventoryRow> rows,
      required List<InventoryGoal> goals,
      required List<LedgerEntry> entries,
      List<LedgerEntry> replacedEntries = const [],
      Map<String, int> valuationGains = const {},
      this.previousId,
      this.previousDate})
      : rows = List.unmodifiable(rows),
        goals = List.unmodifiable(goals),
        entries = List.unmodifiable(entries),
        replacedEntries = List.unmodifiable(replacedEntries),
        valuationGains = Map.unmodifiable(valuationGains);
  final String id;
  final String? previousId;
  final DateTime date, completedAt;
  final DateTime? previousDate;
  final bool complete, goalsAvailable;
  final InventoryMetrics metrics;
  final List<InventoryGoal> goals;
  final List<InventoryRow> rows;
  final List<LedgerEntry> entries, replacedEntries;
  final Map<String, int> valuationGains;
  List<String> get entryIds => List.unmodifiable(entries.map((e) => e.id));
  Map<String, dynamic> toJson() => {
        'id': id,
        'date': dateKey(date),
        'completedAt': completedAt.toUtc().toIso8601String(),
        'previousId': previousId,
        'previousDate': previousDate == null ? null : dateKey(previousDate!),
        'complete': complete,
        'goalsAvailable': goalsAvailable,
        'metrics': metrics.toJson(),
        'rows': rows.map((r) => r.toJson()).toList(),
        'goals': goals.map((g) => g.toJson()).toList(),
        'entries': entries.map((e) => e.toJson()).toList(),
        'replacedEntries': replacedEntries.map((e) => e.toJson()).toList(),
        'valuationGains': valuationGains
      };
  factory InventoryReport.fromJson(Map<String, dynamic> m) {
    final timestamp = DateTime.tryParse(_text(m, 'completedAt'));
    if (timestamp == null ||
        !timestamp.isUtc ||
        timestamp.toIso8601String() != m['completedAt'] ||
        m['metrics'] is! Map<String, dynamic>)
      throw const FormatException('盘点报告缺少有效提交时间或汇总');
    final gains = m['valuationGains'] ?? <String, dynamic>{};
    if (gains is! Map<String, dynamic> || gains.values.any((v) => v is! int))
      throw const FormatException('盘点估值收益无效');
    final report = InventoryReport(
        valuationGains: gains.cast<String, int>(),
        id: _text(m, 'id'),
        date: _day(m['date']),
        completedAt: timestamp,
        previousId: m['previousId'] == null ? null : _text(m, 'previousId'),
        previousDate:
            m['previousDate'] == null ? null : _day(m['previousDate']),
        complete: _bool(m, 'complete'),
        goalsAvailable: _bool(m, 'goalsAvailable'),
        metrics: InventoryMetrics.fromJson(m['metrics']),
        rows: _list(m, 'rows', InventoryRow.fromJson),
        goals: _list(m, 'goals', InventoryGoal.fromJson),
        entries: _list(m, 'entries', LedgerEntry.fromJson),
        replacedEntries: _list(m, 'replacedEntries', LedgerEntry.fromJson));
    final ids = report.entryIds.toSet(),
        accounts = report.rows.map((r) => r.accountId).toSet();
    final vouchers = {for (final e in report.entries) e.id: e};
    final referenced = <String, Set<String>>{};
    var assets = 0, debt = 0, pending = 0, spendable = 0;
    for (final row in report.rows) {
      for (final id in row.entryIds) {
        final voucher = vouchers[id];
        if (voucher == null ||
            voucher.accountId != row.accountId &&
                voucher.toAccountId != row.accountId &&
                voucher.refundOf == null)
          throw const FormatException('盘点凭证与账户关联不符');
        (referenced[id] ??= {}).add(row.accountId);
      }
      final expectedStale = row.assetClass == AssetClass.investment &&
          (row.valuationDate == null ||
              !_sameDay(row.valuationDate!, report.date));
      if (row.staleValuation != expectedStale)
        throw const FormatException('盘点估值日期与状态不符');
      final amount = row.projectedCents;
      if (row.assetClass == AssetClass.unclassified) {
        pending += amount;
      } else if (amount < 0) {
        debt -= amount;
      } else {
        assets += amount;
      }
      if (row.assetClass == AssetClass.cash) spendable += amount;
      if (row.entryIds.any((id) => !ids.contains(id)) ||
          row.reviewed && row.gapCents != 0 ||
          row.valuationDate?.isAfter(report.date) == true)
        throw const FormatException('盘点报告明细无法核对');
    }
    final totals = report.metrics;
    if (report.rows.isEmpty ||
        !report.rows.any((r) => r.reviewed) ||
        report.complete != report.rows.every((r) => r.reviewed) ||
        accounts.length != report.rows.length ||
        ids.length != report.entries.length ||
        report.replacedEntries.map((e) => e.id).toSet().length !=
            report.replacedEntries.length ||
        report.goals.map((g) => g.id).toSet().length != report.goals.length ||
        report.valuationGains.keys
            .any((id) => vouchers[id]?.valuationCents == null) ||
        report.entries.any((e) =>
            referenced[e.id]?.contains(e.accountId) != true ||
            e.toAccountId != null &&
                referenced[e.id]?.contains(e.toAccountId) != true) ||
        report.entries.any((e) =>
            !accounts.contains(e.accountId) ||
            e.toAccountId != null && !accounts.contains(e.toAccountId) ||
            e.date.isAfter(report.date)) ||
        report.replacedEntries.any(
            (e) => vouchers[e.id] == null || !_sameMark(e, vouchers[e.id]!)) ||
        report.goals.any((g) =>
            g.fundingKnown && !accounts.contains(g.accountId) ||
            !g.fundingKnown && g.accountShortfallCents != 0) ||
        (!report.goalsAvailable && report.goals.isNotEmpty) ||
        (report.previousId == null) != (report.previousDate == null) ||
        report.previousDate != null &&
            !report.previousDate!.isBefore(report.date) ||
        (report.previousId == null) != (totals.cashInCents == null) ||
        totals.growthCents != null &&
            (!report.complete ||
                !totals.covered ||
                report.previousDate == null) ||
        assets != totals.assetCents ||
        debt != totals.debtCents ||
        pending != totals.unclassifiedCents ||
        spendable != totals.spendableCents)
      throw const FormatException('盘点报告汇总与原始记录不一致');
    return report;
  }
}

class InventoryPreview {
  static const unresolvedDifferenceMessage = '有实际余额差额尚未解释完毕';

  InventoryPreview(
      {required this.ledger,
      required List<InventoryRow> rows,
      required this.metrics,
      required List<InventoryGoal> goals,
      required this.goalsAvailable,
      required List<String> errors,
      Map<String, int> valuationGains = const {},
      this.previousDate})
      : rows = List.unmodifiable(rows),
        goals = List.unmodifiable(goals),
        errors = List.unmodifiable(errors),
        valuationGains = Map.unmodifiable(valuationGains);
  final LedgerData ledger;
  final List<InventoryRow> rows;
  final InventoryMetrics metrics;
  final List<InventoryGoal> goals;
  final bool goalsAvailable;
  final List<String> errors;
  final Map<String, int> valuationGains;
  final DateTime? previousDate;
  bool get hasUnreviewed => rows.any((r) => !r.reviewed);
  bool get canCommit =>
      errors.isEmpty &&
      rows.any((r) => r.reviewed) &&
      rows.every((r) => !r.reviewed || r.gapCents == 0);
}

class InventoryCompletion {
  const InventoryCompletion(this.ledger, this.report);
  final LedgerData ledger;
  final InventoryReport report;
}

bool _sameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;
bool _sameMark(LedgerEntry a, LedgerEntry b) =>
    a.valuationCents != null &&
    b.valuationCents != null &&
    a.accountId == b.accountId &&
    _sameDay(a.date, b.date);

LedgerData _overlay(LedgerData data, InventoryDraft draft,
    {DateTime? previousDate}) {
  if (draft.entries.isEmpty) return data;
  final cache = _state(data);
  final last = cache.input;
  if (cache.overlay != null &&
      cache.effectiveDate == draft.date &&
      cache.previousDate == previousDate &&
      last != null &&
      last.length == draft.entries.length) {
    var unchanged = true;
    for (var i = 0; i < last.length; i++) {
      if (!identical(last[i], draft.entries[i])) {
        unchanged = false;
        break;
      }
    }
    if (unchanged) return cache.overlay!;
  }
  final byId = {for (final e in data.entries) e.id: e};
  final ids = <String>{};
  final marks = {
    for (final e in [...data.entries, ...draft.entries])
      if (e.valuationCents != null) (e.accountId, dateKey(e.date))
  };
  final accounts = {for (final a in data.accounts) a.id: a};
  for (var entry in draft.entries) {
    if (!ids.add(entry.id)) throw const FormatException('盘点凭证 ID 重复');
    if (entry.date.isAfter(draft.date) ||
        previousDate != null && !entry.date.isAfter(previousDate))
      throw const FormatException('解释凭证日期应在上次盘点后，且不晚于本次盘点日');
    if (entry.recurringKey != null)
      throw const FormatException('盘点不能改写固定收支的发生键');
    final existing = byId[entry.id];
    if (existing != null && !_sameMark(existing, entry))
      throw const FormatException('盘点不能覆盖既有账目，只可更新同日同账户估值');
    if (entry.valuationCents != null &&
        (accounts[entry.accountId] == null ||
            assetClassAt(accounts[entry.accountId]!, entry.date) !=
                AssetClass.investment))
      throw const FormatException('估值需要当日已分类的投资账户');
    if (entry.kind == EntryKind.adjustment &&
        entry.valuationCents == null &&
        marks.contains((entry.accountId, dateKey(entry.date))) &&
        !entry.postValuationAdjustment) {
      entry = LedgerEntry.fromJson(
          {...entry.toJson(), 'postValuationAdjustment': true});
    }
    byId[entry.id] = entry;
  }
  final adjusted = data.copyWith(entries: byId.values.toList(growable: false));
  // Exercise the normal integrity checks before exposing any proposed amounts.
  LedgerData.fromJson(adjusted.toJson());
  cache.input = draft.entries;
  cache.effectiveDate = draft.date;
  cache.previousDate = previousDate;
  cache.overlay = adjusted;
  return adjusted;
}

LedgerEntry inventoryValuation(
    LedgerData data, InventoryDraft draft, String accountId, int actualCents) {
  final day = draft.date;
  final account = data.accounts.where((a) => a.id == accountId).firstOrNull;
  if (account == null || assetClassAt(account, day) != AssetClass.investment)
    throw const FormatException('请选择盘点日有效的投资账户');
  bool candidate(LedgerEntry e) =>
      e.accountId == accountId &&
      e.valuationCents != null &&
      _sameDay(e.date, day);
  final old = data.entries.where(candidate).firstOrNull;
  final staged = draft.entries.where(candidate).firstOrNull;
  final existing = staged ?? old;
  final without =
      data.copyWith(entries: data.entries.where((e) => !candidate(e)).toList());
  final remaining = draft.copyWith(
      entries: draft.entries.where((e) => !candidate(e)).toList());
  final adjusted = _overlay(without, remaining);
  final stagedIds = remaining.entries.map((e) => e.id).toSet();
  final anchor = closingValuationAnchor(adjusted, accountId, day, actualCents,
      stagedIds: stagedIds);
  if (existing != null && existing.valuationCents == anchor) return existing;
  final balance = assetPosition(adjusted, day).balances[accountId]!;
  return LedgerEntry(
      id: old?.id ?? staged?.id ?? newId(),
      kind: EntryKind.adjustment,
      accountId: accountId,
      date: day,
      category: existing?.category ?? '盘点估值',
      note: existing?.note ?? '',
      financeType: FinanceType.investmentReturn,
      valuationCents: anchor,
      amountCents: actualCents - balance);
}

String _resolution(List<LedgerEntry> entries, bool reviewed) {
  if (entries.isEmpty) return reviewed ? '余额已核对' : '未核对，沿用账面余额';
  final labels = <String>{
    for (final e in entries)
      if (e.valuationCents != null)
        '投资估值'
      else if (e.refundOf != null)
        '退款'
      else
        switch (e.kind) {
          EntryKind.income => '收入',
          EntryKind.expense => '支出',
          EntryKind.transfer => '转账',
          EntryKind.adjustment => '余额校准'
        }
  };
  return '${labels.join('、')} · ${entries.length} 笔${reviewed ? '' : '，账户未核对'}';
}

class _Impacts {
  const _Impacts(this.byAccount, this.gains);
  final Map<String, List<LedgerEntry>> byAccount;
  final Map<String, int> gains;
}

_Impacts _explain(LedgerData data, InventoryDraft draft) {
  if (draft.entries.isEmpty) return const _Impacts({}, {});
  final byId = {for (final e in draft.entries) e.id: e};
  final from =
      draft.entries.map((e) => e.date).reduce((a, b) => a.isBefore(b) ? a : b);
  final byAccount = <String, Set<String>>{}, gains = <String, int>{};
  for (final row
      in financeRows(data, from, draft.date, entryIds: byId.keys.toSet())) {
    for (final id in row.legs.keys) {
      (byAccount[id] ??= {}).add(row.entry.id);
    }
    if (row.entry.valuationCents != null)
      gains[row.entry.id] = row.investmentCents;
  }
  return _Impacts({
    for (final pair in byAccount.entries)
      pair.key: [for (final id in pair.value) byId[id]!]
  }, gains);
}

InventoryPreview previewInventory(LedgerData data, InventoryDraft draft,
    {InventoryReport? previous,
    DateTime? today,
    List<SavingsGoal>? historicalGoals}) {
  final now = dateOnly((today ?? DateTime.now()).toLocal()), day = draft.date;
  final errors = <String>[];
  if (day.isAfter(now)) errors.add('盘点日不能晚于今天');
  if (draft.baseRevision != inventoryRevision(data))
    errors.add('账本已经变化，请刷新基线并重新核对');
  if (draft.comparisonBound && draft.previousId != previous?.id)
    errors.add('比较基线已变化，请刷新盘点');
  if (previous != null && !previous.date.isBefore(day)) {
    errors.add('比较基线必须早于盘点日');
    previous = null;
  }
  final active = data.accounts
      .where((a) => a.openingDate == null || !a.openingDate!.isAfter(day))
      .toList();
  final accounts = {for (final a in active) a.id};
  if (active.isEmpty) errors.add('盘点日没有有效账户');
  if (draft.actualCents.isEmpty) errors.add('请至少核对一个账户');
  if (draft.actualCents.keys.any((id) => !accounts.contains(id)))
    errors.add('草稿中有盘点日无效的账户，请重新核对');
  var proposed = data;
  try {
    proposed = _overlay(data, draft, previousDate: previous?.date);
  } on FormatException catch (e) {
    errors.add(e.message);
  }
  final book = assetPosition(data, day),
      position = assetPosition(proposed, day);
  final cache = _state(proposed);
  final lastValuations = cache.valuations.putIfAbsent(day, () {
    final map = <String, DateTime>{};
    for (final e in proposed.entries) {
      if (e.valuationCents == null || e.date.isAfter(day)) continue;
      final old = map[e.accountId];
      if (old == null || old.isBefore(e.date)) map[e.accountId] = e.date;
    }
    return map;
  });
  final impacts = identical(proposed, data)
      ? const _Impacts({}, {})
      : (cache.impacts ??= _explain(proposed, draft));
  final explained = impacts.byAccount;
  if (draft.entries.isNotEmpty && !identical(proposed, data)) {
    final tied = {
      for (final line in explained.entries)
        if (draft.actualCents.containsKey(line.key))
          ...line.value.map((e) => e.id)
    };
    if (draft.entries.any((e) => !tied.contains(e.id)))
      errors.add('每笔差额解释至少应关联一个已核对的账户');
  }
  final rows = <InventoryRow>[];
  for (final a in active) {
    final cls = assetClassAt(a, day),
        val = lastValuations[a.id],
        actual = draft.actualCents[a.id],
        entries = explained[a.id] ?? const <LedgerEntry>[];
    rows.add(InventoryRow(
        accountId: a.id,
        name: a.name,
        assetClass: cls,
        bookCents: book.balances[a.id]!,
        projectedCents: position.balances[a.id]!,
        actualCents: actual,
        valuationDate: val,
        staleValuation: cls == AssetClass.investment &&
            (val == null || !_sameDay(val, day)),
        entryIds: entries.map((e) => e.id).toList(),
        resolution: _resolution(entries, actual != null)));
  }
  if (rows.any((r) => r.reviewed && r.gapCents != 0))
    errors.add(InventoryPreview.unresolvedDifferenceMessage);
  final complete =
      rows.isNotEmpty && rows.every((r) => r.reviewed && r.gapCents == 0);
  final previousDate = previous?.date;
  final period = previousDate == null
      ? null
      : cache.periods.putIfAbsent(
          (previousDate, day),
          () => financePeriod(
              proposed,
              DateTime(
                  previousDate.year, previousDate.month, previousDate.day + 1),
              day));
  final metrics = InventoryMetrics(
      assetCents: position.assetCents,
      debtCents: position.debtCents,
      netCents: position.netCents,
      spendableCents: position.spendableCents,
      unclassifiedCents: position.unclassifiedCents,
      covered: position.covered,
      cashInCents: period?.cashInCents,
      cashOutCents: period?.cashOutCents,
      incomeCents: period?.incomeCents,
      consumptionCents: period?.consumptionCents,
      investmentCents: period?.investmentCents,
      growthCents: previous != null &&
              previous.complete &&
              previous.metrics.covered &&
              complete &&
              position.covered
          ? position.netCents - previous.metrics.netCents
          : null);
  // The caller resolves the last goal configuration observed on/before the cut.
  // An empty observed configuration is distinct from absent historical evidence.
  final goalSource = _sameDay(day, now) ? proposed.goals : historicalGoals;
  final goalsAvailable = goalSource != null;
  final goals = <InventoryGoal>[];
  if (goalSource != null) {
    final reserved = <String, int>{};
    for (final g in goalSource) {
      reserved.update(g.accountId, (v) => v + g.reservedCents,
          ifAbsent: () => g.reservedCents);
    }
    final byAccount = {for (final r in rows) r.accountId: r};
    for (final g in goalSource) {
      final row = byAccount[g.accountId];
      final fundingKnown = row != null &&
          row.assetClass != AssetClass.unclassified &&
          (position.covered || row.reviewed);
      final available = row != null &&
              row.assetClass == AssetClass.cash &&
              row.projectedCents > 0
          ? row.projectedCents
          : 0;
      final gap = reserved[g.accountId]! - available;
      goals.add(InventoryGoal(
          id: g.id,
          name: g.name,
          accountId: g.accountId,
          targetCents: g.targetCents,
          reservedCents: g.reservedCents,
          fundingKnown: fundingKnown,
          accountShortfallCents: fundingKnown && gap > 0 ? gap : 0));
    }
  }
  return InventoryPreview(
      ledger: proposed,
      rows: rows,
      metrics: metrics,
      goals: goals,
      goalsAvailable: goalsAvailable,
      errors: errors,
      valuationGains: impacts.gains,
      previousDate: previous?.date);
}

InventoryCompletion completeInventory(LedgerData data, InventoryDraft draft,
    {InventoryReport? previous,
    bool confirmPartial = false,
    DateTime? today,
    List<SavingsGoal>? historicalGoals}) {
  final now = today ?? DateTime.now();
  // Recompute the financial digest at the write boundary, even if a caller
  // mutated an old in-memory object in place. The store also checks inside its transaction.
  if (_digest(data) != draft.baseRevision)
    throw StateError('账本已经变化，请刷新基线并重新核对');
  final preview = previewInventory(data, draft,
      previous: previous, today: now, historicalGoals: historicalGoals);
  if (!preview.canCommit) throw StateError(preview.errors.join('。'));
  if (preview.hasUnreviewed && !confirmPartial)
    throw StateError('还有账户未核对，请明确确认部分盘点');
  final adopted = {for (final e in preview.ledger.entries) e.id: e};
  final existing = {for (final e in data.entries) e.id: e};
  final entries = [for (final e in draft.entries) adopted[e.id]!];
  final report = InventoryReport(
      id: draft.id,
      date: draft.date,
      completedAt: now,
      previousId: previous?.id,
      previousDate: previous?.date,
      complete: !preview.hasUnreviewed,
      metrics: preview.metrics,
      goalsAvailable: preview.goalsAvailable,
      rows: preview.rows,
      goals: preview.goals,
      entries: entries,
      valuationGains: preview.valuationGains,
      replacedEntries: [
        for (final e in entries)
          if (existing.containsKey(e.id) &&
              jsonEncode(existing[e.id]!.toJson()) != jsonEncode(e.toJson()))
            existing[e.id]!
      ]);
  return InventoryCompletion(preview.ledger, report);
}
