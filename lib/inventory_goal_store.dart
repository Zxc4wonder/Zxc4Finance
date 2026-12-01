import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:sqflite/sqflite.dart';
import 'domain.dart';

/// The final goal configuration observed on a local calendar day. An empty
/// list is evidence as well. A missing prior date means there is no evidence.
class GoalVersion {
  GoalVersion(this.date, Iterable<SavingsGoal> values)
      : goals = List.unmodifiable(
            values.toList()..sort((a, b) => a.id.compareTo(b.id)));
  final DateTime date;
  final List<SavingsGoal> goals;
  List<Map<String, dynamic>> get _fields => [for (final g in goals) g.toJson()];
  String get digest =>
      sha256.convert(utf8.encode(jsonEncode(_fields))).toString();
  Map<String, dynamic> toJson() => {'date': dateKey(date), 'goals': _fields};

  factory GoalVersion.fromJson(Object? value) {
    if (value is! Map<String, dynamic> ||
        value['date'] is! String ||
        value['goals'] is! List) throw const FormatException('目标历史结构无效。');
    final date = DateTime.tryParse(value['date'] as String);
    final raw = value['goals'] as List;
    if (date == null || dateKey(date) != value['date'] || raw.length > 100000)
      throw const FormatException('目标历史日期或数量无效。');
    final goals = <SavingsGoal>[], ids = <String>{};
    for (final row in raw) {
      if (row is! Map<String, dynamic>) throw const FormatException('历史目标无效。');
      final goal = SavingsGoal.fromJson(row);
      if (!ids.add(goal.id)) throw const FormatException('历史目标 ID 重复。');
      goals.add(goal);
    }
    return GoalVersion(date, goals);
  }
}

class InventoryGoalStore {
  static Future<void> create(DatabaseExecutor db) async {
    await db.execute(
        'CREATE TABLE inventory_goal_versions(as_of TEXT PRIMARY KEY NOT NULL, hash TEXT NOT NULL)');
    await db.execute('''CREATE TABLE inventory_goal_details(
      as_of TEXT NOT NULL REFERENCES inventory_goal_versions(as_of) ON DELETE CASCADE,
      goal_id TEXT NOT NULL, payload TEXT NOT NULL, PRIMARY KEY(as_of,goal_id))''');
  }

  static Future<GoalVersion> _read(
      DatabaseExecutor db, Map<String, Object?> head) async {
    final rows = await db.query('inventory_goal_details',
        where: 'as_of=?', whereArgs: [head['as_of']], orderBy: 'goal_id');
    final value = GoalVersion.fromJson({
      'date': head['as_of'],
      'goals': [for (final row in rows) jsonDecode(row['payload'] as String)]
    });
    if (value.digest != head['hash']) throw const FormatException('历史目标校验失败。');
    return value;
  }

  static Future<List<SavingsGoal>?> at(
      DatabaseExecutor db, DateTime date) async {
    final row = (await db.query('inventory_goal_versions',
            where: 'as_of<=?',
            whereArgs: [dateKey(date)],
            orderBy: 'as_of DESC',
            limit: 1))
        .firstOrNull;
    return row == null ? null : (await _read(db, row)).goals;
  }

  static Future<void> _insert(
      DatabaseExecutor db, GoalVersion version, String digest) async {
    final day = dateKey(version.date);
    final batch = db.batch();
    batch.insert('inventory_goal_versions', {'as_of': day, 'hash': digest});
    for (final g in version.goals) {
      batch.insert('inventory_goal_details',
          {'as_of': day, 'goal_id': g.id, 'payload': jsonEncode(g.toJson())});
    }
    await batch.commit(noResult: true);
  }

  static Future<void> observe(
      DatabaseExecutor db, DateTime date, LedgerData ledger) async {
    final head = (await db.query('inventory_goal_versions',
            orderBy: 'as_of DESC', limit: 1))
        .firstOrNull;
    if (head == null && ledger.accounts.isEmpty) return;
    final version = GoalVersion(date, ledger.goals), day = dateKey(date);
    final digest = version.digest;
    if (head?['hash'] == digest) return;
    if (head != null && (head['as_of'] as String).compareTo(day) > 0)
      throw StateError('设备日期早于最近的目标记录，请核对系统日期后再修改目标。');
    if (head?['as_of'] == day) {
      await db.delete('inventory_goal_versions',
          where: 'as_of=?', whereArgs: [day]);
    }
    await _insert(db, version, digest);
  }

  static Future<List<GoalVersion>> backup(DatabaseExecutor db) async => [
        for (final row
            in await db.query('inventory_goal_versions', orderBy: 'as_of'))
          await _read(db, row)
      ];

  static Future<void> restore(
      DatabaseExecutor db, List<GoalVersion> versions) async {
    await db.delete('inventory_goal_versions');
    for (final v in versions) {
      await _insert(db, v, v.digest);
    }
  }
}
