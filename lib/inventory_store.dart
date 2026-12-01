import 'dart:convert';
import 'package:sqflite/sqflite.dart';
import 'domain.dart';
import 'inventory.dart';
import 'inventory_goal_store.dart';

/// A token is local to one restored database generation and one draft save.
class InventorySession {
  const InventorySession(this.draft, this.token);
  final InventoryDraft draft;
  final String token;
}

class InventoryDraftConflict implements Exception {
  const InventoryDraftConflict([this.message = '盘点草稿已变化，请重新读取。']);
  final String message;
  @override
  String toString() => message;
}

class InventoryLedgerConflict implements Exception {
  const InventoryLedgerConflict();
  @override
  String toString() => '账本在这次盘点后有变化，请重新核对后再完成。';
}

class InventoryBackup {
  const InventoryBackup(
      {this.draft,
      this.draftNeedsReview = false,
      this.reports = const [],
      this.goalVersions = const []});
  final InventoryDraft? draft;
  final bool draftNeedsReview;
  final List<InventoryReport> reports;
  final List<GoalVersion> goalVersions;
  bool get isEmpty => draft == null && reports.isEmpty && goalVersions.isEmpty;
  void validateGoals(LedgerData ledger) {
    if (goalVersions.isNotEmpty &&
        goalVersions.last.digest !=
            GoalVersion(goalVersions.last.date, ledger.goals).digest)
      throw const FormatException('最近一次目标记录与备份账本不一致。');
  }

  Map<String, dynamic> toJson() => {
        'draft': draft?.toJson(),
        'draftNeedsReview': draftNeedsReview,
        'reports': [for (final report in reports) report.toJson()],
        if (goalVersions.isNotEmpty)
          'goalVersions': [for (final v in goalVersions) v.toJson()],
      };

  factory InventoryBackup.fromJson(Object? raw) {
    if (raw is! Map<String, dynamic> ||
        !raw.containsKey('draft') ||
        raw['draftNeedsReview'] is! bool ||
        raw['reports'] is! List ||
        (raw['reports'] as List).length > 100000) {
      throw const FormatException('盘点备份结构无效。');
    }
    final draftRaw = raw['draft'];
    if (draftRaw != null && draftRaw is! Map<String, dynamic>)
      throw const FormatException('盘点草稿无效。');
    final draft = draftRaw == null
        ? null
        : InventoryDraft.fromJson(draftRaw as Map<String, dynamic>);
    if (draft == null && raw['draftNeedsReview'] == true)
      throw const FormatException('盘点草稿标记无效。');
    final ids = <String>{}, dates = <String>{}, reports = <InventoryReport>[];
    for (final row in raw['reports'] as List) {
      if (row is! Map<String, dynamic>) throw const FormatException('盘点报告无效。');
      final r = InventoryReport.fromJson(row);
      if (!ids.add(r.id) || !dates.add(dateKey(r.date)) || r.id == draft?.id) {
        throw const FormatException('盘点报告 ID 或日期重复。');
      }
      reports.add(r);
    }
    final byId = {for (final r in reports) r.id: r};
    for (final r in reports) {
      if (r.previousId == null) continue;
      final previous = byId[r.previousId];
      if (previous == null ||
          previous.date != r.previousDate ||
          !previous.date.isBefore(r.date)) {
        throw const FormatException('盘点比较基准不存在或日期不一致。');
      }
    }
    if (draft != null) {
      final previous = byId[draft.previousId];
      if (!draft.comparisonBound ||
          (draft.previousId != null &&
              (previous == null || !previous.date.isBefore(draft.date)))) {
        throw const FormatException('草稿比较基准不存在或日期不一致。');
      }
      if (raw['draftNeedsReview'] == false) {
        final earlier = reports.where((r) => r.date.isBefore(draft.date));
        final latest = earlier.fold<InventoryReport?>(null,
            (last, r) => last == null || r.date.isAfter(last.date) ? r : last);
        if (latest?.id != draft.previousId)
          throw const FormatException('草稿比较基准与备份中的最近一次盘点不一致。');
      }
    }
    final versions = <GoalVersion>[];
    if (raw.containsKey('goalVersions')) {
      final values = raw['goalVersions'];
      if (values is! List || values.length > 100000)
        throw const FormatException('目标历史列表无效。');
      for (final row in values) {
        final v = GoalVersion.fromJson(row);
        if (versions.isNotEmpty && !v.date.isAfter(versions.last.date))
          throw const FormatException('目标历史日期重复或顺序无效。');
        versions.add(v);
      }
    }
    return InventoryBackup(
        draft: draft,
        draftNeedsReview: raw['draftNeedsReview'] as bool,
        reports: List.unmodifiable(reports),
        goalVersions: List.unmodifiable(versions));
  }
}

class InventoryStore {
  static Future<void> create(DatabaseExecutor db) async {
    await InventoryGoalStore.create(db);
    await db.execute(
        'CREATE TABLE inventory_generation(id INTEGER PRIMARY KEY CHECK(id=1), epoch TEXT NOT NULL)');
    await db.insert('inventory_generation', {'id': 1, 'epoch': newId()});
    await db.execute("""CREATE TABLE inventory_documents(
      kind TEXT NOT NULL CHECK(kind IN ('draft','report')), id TEXT NOT NULL,
      as_of TEXT NOT NULL, token TEXT, base_finance_revision INTEGER,
      part_count INTEGER NOT NULL CHECK(part_count>0), PRIMARY KEY(kind,id))""");
    await db.execute(
        "CREATE UNIQUE INDEX inventory_one_draft ON inventory_documents(kind) WHERE kind='draft'");
    await db.execute(
        "CREATE UNIQUE INDEX inventory_report_day ON inventory_documents(as_of) WHERE kind='report'");
    await db.execute('''CREATE TABLE inventory_chunks(
      kind TEXT NOT NULL, id TEXT NOT NULL, part INTEGER NOT NULL, payload TEXT NOT NULL,
      PRIMARY KEY(kind,id,part), FOREIGN KEY(kind,id) REFERENCES inventory_documents(kind,id) ON DELETE CASCADE)''');
  }

  static Future<String> epoch(DatabaseExecutor db) async =>
      (await db.query('inventory_generation', columns: ['epoch']))
          .single['epoch'] as String;

  static Future<void> checkEpoch(
      DatabaseExecutor db, InventorySession session) async {
    if (!session.token.startsWith('${await epoch(db)}/'))
      throw const InventoryDraftConflict('账本已恢复，请重新进入盘点。');
  }

  static Future<Map<String, dynamic>> _readPayload(
      DatabaseExecutor db, Map<String, Object?> head) async {
    final parts = await db.query('inventory_chunks',
        columns: ['part', 'payload'],
        where: 'kind=? AND id=?',
        whereArgs: [head['kind'], head['id']],
        orderBy: 'part');
    if (parts.length != head['part_count'])
      throw const FormatException('盘点资料分片缺失。');
    final source = StringBuffer();
    for (var i = 0; i < parts.length; i++) {
      if (parts[i]['part'] != i) throw const FormatException('盘点资料分片顺序无效。');
      source.write(parts[i]['payload'] as String);
    }
    final result = jsonDecode(source.toString());
    if (result is! Map<String, dynamic> ||
        result['id'] != head['id'] ||
        result['date'] != head['as_of'])
      throw const FormatException('盘点资料格式无效。');
    return result;
  }

  static Future<void> _insert(DatabaseExecutor db, String kind, String id,
      DateTime day, Map<String, dynamic> values,
      {String? token, int? baseRevision}) async {
    final source = jsonEncode(values), chunks = <String>[];
    for (var i = 0; i < source.length;) {
      var end = i + 48 * 1024;
      if (end >= source.length) {
        end = source.length;
      } else if (source.codeUnitAt(end - 1) >= 0xd800 &&
          source.codeUnitAt(end - 1) <= 0xdbff) {
        end--;
      }
      chunks.add(source.substring(i, end));
      i = end;
    }
    await db.insert('inventory_documents', {
      'kind': kind,
      'id': id,
      'as_of': dateKey(day),
      'token': token,
      'base_finance_revision': baseRevision,
      'part_count': chunks.length
    });
    final batch = db.batch();
    for (var i = 0; i < chunks.length; i++) {
      batch.insert('inventory_chunks',
          {'kind': kind, 'id': id, 'part': i, 'payload': chunks[i]});
    }
    await batch.commit(noResult: true);
  }

  static Future<Map<String, Object?>?> draftHead(DatabaseExecutor db) async =>
      (await db.query('inventory_documents', where: "kind='draft'"))
          .firstOrNull;

  static Future<InventorySession?> loadDraft(DatabaseExecutor db) async {
    final head = await draftHead(db);
    if (head == null) return null;
    return InventorySession(
        InventoryDraft.fromJson(await _readPayload(db, head)),
        head['token'] as String);
  }

  static Future<Map<String, Object?>> requireDraft(
      DatabaseExecutor db, InventorySession session) async {
    await checkEpoch(db, session);
    final head = await draftHead(db);
    if (head == null ||
        head['id'] != session.draft.id ||
        head['token'] != session.token) throw const InventoryDraftConflict();
    return head;
  }

  static Future<void> deleteDraft(DatabaseExecutor db) =>
      db.delete('inventory_documents', where: "kind='draft'").then((_) {});

  static Future<void> advanceDraftBase(
          DatabaseExecutor db, int previous, int next) =>
      db
          .update('inventory_documents', {'base_finance_revision': next},
              where: "kind='draft' AND base_finance_revision=?",
              whereArgs: [previous])
          .then((_) {});

  static Future<InventorySession> writeDraft(
      DatabaseExecutor db, InventoryDraft draft, int baseRevision) async {
    final safe = InventoryDraft.fromJson(draft.toJson());
    final token = '${await epoch(db)}/${newId()}';
    await deleteDraft(db);
    await _insert(db, 'draft', safe.id, safe.date, safe.toJson(),
        token: token, baseRevision: baseRevision);
    return InventorySession(safe, token);
  }

  static Future<InventoryReport?> report(DatabaseExecutor db, String id) async {
    final row = (await db.query('inventory_documents',
            where: "kind='report' AND id=?", whereArgs: [id], limit: 1))
        .firstOrNull;
    return row == null
        ? null
        : InventoryReport.fromJson(await _readPayload(db, row));
  }

  static Future<List<InventoryReport>> history(DatabaseExecutor db,
      {int? limit, int offset = 0, DateTime? before}) async {
    final rows = await db.query('inventory_documents',
        where: before == null ? "kind='report'" : "kind='report' AND as_of<?",
        whereArgs: before == null ? null : [dateKey(before)],
        orderBy: 'as_of DESC',
        limit: limit,
        offset: limit == null ? null : offset);
    return [
      for (final row in rows)
        InventoryReport.fromJson(await _readPayload(db, row))
    ];
  }

  static Future<void> appendReport(
      DatabaseExecutor db, InventoryReport report) async {
    final existing = await db.query('inventory_documents',
        columns: ['id'],
        where: "kind='report' AND as_of=?",
        whereArgs: [dateKey(report.date)],
        limit: 1);
    if (existing.isNotEmpty) throw StateError('这一天已经有盘点报告，请查看历史或选择其他日期。');
    final safe = InventoryReport.fromJson(report.toJson());
    await _insert(db, 'report', safe.id, safe.date, safe.toJson());
  }

  static Future<InventoryBackup> backup(
      DatabaseExecutor db, int revision) async {
    final head = await draftHead(db);
    final draft = head == null
        ? null
        : InventoryDraft.fromJson(await _readPayload(db, head));
    return InventoryBackup(
        draft: draft,
        draftNeedsReview:
            head != null && head['base_finance_revision'] != revision,
        reports: await history(db),
        goalVersions: await InventoryGoalStore.backup(db));
  }

  static Future<void> restore(
      DatabaseExecutor db, InventoryBackup contents, int targetRevision) async {
    await db.delete('inventory_documents');
    await InventoryGoalStore.restore(db, contents.goalVersions);
    await db.update('inventory_generation', {'epoch': newId()}, where: 'id=1');
    for (final r in contents.reports) {
      await appendReport(db, r);
    }
    final draft = contents.draft;
    if (draft != null)
      await writeDraft(
          db, draft, contents.draftNeedsReview ? -1 : targetRevision);
  }
}
