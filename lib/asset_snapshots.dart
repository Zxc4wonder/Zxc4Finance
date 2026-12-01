import 'package:sqflite/sqflite.dart';

import 'finance.dart';

/// A statement is the position calculated from today's revised ledger. An
/// observation is the last position actually captured on its calendar day.
class AssetSnapshots {
  static const policyVersion = 1;

  static Future<void> create(DatabaseExecutor db) async {
    await db.execute("""CREATE TABLE asset_snapshots (
      series TEXT NOT NULL CHECK(series IN ('statement','observation')),
      as_of TEXT NOT NULL, revision INTEGER NOT NULL, policy_version INTEGER NOT NULL,
      assets INTEGER NOT NULL, debts INTEGER NOT NULL, unclassified INTEGER NOT NULL,
      spendable INTEGER NOT NULL, PRIMARY KEY(series,as_of))""");
    await db.execute('''CREATE TABLE asset_snapshot_accounts (
      series TEXT NOT NULL, as_of TEXT NOT NULL, account_id TEXT NOT NULL,
      class TEXT NOT NULL, balance INTEGER NOT NULL, PRIMARY KEY(series,as_of,account_id),
      FOREIGN KEY(series,as_of) REFERENCES asset_snapshots(series,as_of) ON DELETE CASCADE)''');
  }

  static Future<void> refresh(
      DatabaseExecutor db, LedgerData data, int revision, DateTime day,
      {bool observeToday = true,
      Iterable<DateTime> inventoryDates = const []}) async {
    final today = dateOnly(day);
    final dates = <DateTime>{
      today,
      ...inventoryDates.where((d) => !d.isAfter(today)).map(dateOnly)
    };
    void monthEnd(DateTime? date) {
      if (date == null || date.isAfter(today)) return;
      final end = DateTime(date.year, date.month + 1, 0);
      dates.add(end.isAfter(today) ? today : end);
    }

    for (var i = 1; i < 12; i++) {
      dates.add(DateTime(today.year, today.month - i + 1, 0));
    }
    final baseline = data.baselineDate;
    if (baseline != null && !baseline.isAfter(today)) dates.add(baseline);
    for (final a in data.accounts) {
      monthEnd(a.openingDate);
      for (final policy in a.classHistory) {
        monthEnd(policy.effectiveFrom);
      }
    }
    for (final e in data.entries) {
      monthEnd(e.date);
      for (final period in allocationPeriods(e)) {
        monthEnd(period.date);
      }
    }
    final positions = assetPositionsOn(data, dates);
    final batch = db.batch();
    batch
        .delete('asset_snapshots', where: 'series=?', whereArgs: ['statement']);
    // Only today is captured. A retroactive edit never rewrites what was
    // observed on a previous day. Earlier corrected statements are rebuilt.
    if (observeToday)
      batch.delete('asset_snapshots',
          where: 'series=? AND as_of=?',
          whereArgs: ['observation', dateKey(today)]);
    final accounts = {for (final a in data.accounts) a.id: a};
    for (final point in positions.where((p) => p.covered)) {
      final date = dateKey(point.asOf);
      final row = <String, Object?>{
        'as_of': date,
        'revision': revision,
        'policy_version': policyVersion,
        'assets': point.assetCents,
        'debts': point.debtCents,
        'unclassified': point.unclassifiedCents,
        'spendable': point.spendableCents
      };
      for (final series in [
        'statement',
        if (observeToday && point.asOf == today) 'observation'
      ]) {
        batch.insert('asset_snapshots', {...row, 'series': series});
        for (final balance in point.balances.entries) {
          final account = accounts[balance.key]!;
          if (account.openingDate?.isAfter(point.asOf) == true) continue;
          batch.insert('asset_snapshot_accounts', {
            'series': series,
            'as_of': date,
            'account_id': account.id,
            'class': assetClassAt(account, point.asOf).name,
            'balance': balance.value
          });
        }
      }
    }
    await batch.commit(noResult: true);
  }

  static Future<List<Map<String, dynamic>>> observations(
      DatabaseExecutor db) async {
    final accounts = <String, List<Map<String, dynamic>>>{};
    for (final row in await db.query('asset_snapshot_accounts',
        where: 'series=?',
        whereArgs: ['observation'],
        orderBy: 'as_of,account_id')) {
      (accounts[row['as_of'] as String] ??= []).add({
        'id': row['account_id'],
        'class': row['class'],
        'balance': row['balance']
      });
    }
    return [
      for (final row in await db.query('asset_snapshots',
          where: 'series=?', whereArgs: ['observation'], orderBy: 'as_of'))
        {
          for (final key in [
            'as_of',
            'revision',
            'policy_version',
            'assets',
            'debts',
            'unclassified',
            'spendable'
          ])
            key: row[key],
          'accounts': accounts[row['as_of']] ?? []
        }
    ];
  }

  static List<Map<String, dynamic>> parseObservations(Object? value) {
    if (value == null) return [];
    if (value is! List || value.length > 100000)
      throw const FormatException('财务观测清单无效。');
    final dates = <String>{};
    for (final row in value) {
      if (row is! Map<String, dynamic> ||
          row['as_of'] is! String ||
          row['accounts'] is! List ||
          (row['accounts'] as List).length > 100000 ||
          row['policy_version'] != policyVersion ||
          row['revision'] is! int ||
          row['revision'] < 0 ||
          !dates.add(row['as_of'] as String))
        throw const FormatException('财务观测条目无效。');
      if (['assets', 'debts', 'unclassified', 'spendable']
          .any((key) => row[key] is! int)) {
        throw const FormatException('资产快照金额必须为整数分。');
      }
      final date = DateTime.tryParse(row['as_of'] as String);
      if (date == null || dateKey(date) != row['as_of'])
        throw const FormatException('财务观测日期无效。');
      var assets = 0, debts = 0, unclassified = 0, spendable = 0;
      final ids = <String>{};
      for (final a in row['accounts'] as List) {
        if (a is! Map ||
            a['id'] is! String ||
            (a['id'] as String).trim().isEmpty ||
            (a['id'] as String).length > 128 ||
            !ids.add(a['id'] as String) ||
            a['balance'] is! int ||
            !AssetClass.values.any((c) => c.name == a['class'])) {
          throw const FormatException('财务观测账户无效。');
        }
        final amount = a['balance'] as int;
        if (a['class'] == AssetClass.unclassified.name) {
          unclassified += amount;
        } else {
          if (amount < 0) {
            debts -= amount;
          } else {
            assets += amount;
          }
        }
        if (a['class'] == AssetClass.cash.name) spendable += amount;
      }
      if (row['assets'] != assets ||
          row['debts'] != debts ||
          row['unclassified'] != unclassified ||
          row['spendable'] != spendable) {
        throw const FormatException('财务观测与账户明细未能对账。');
      }
    }
    return value.cast<Map<String, dynamic>>();
  }

  static Future<void> restore(
      DatabaseExecutor db, List<Map<String, dynamic>> rows) async {
    parseObservations(rows);
    final batch = db.batch();
    batch.delete('asset_snapshots',
        where: 'series=?', whereArgs: ['observation']);
    for (final row in rows) {
      final date = row['as_of'];
      batch.insert('asset_snapshots', {
        'series': 'observation',
        for (final key in [
          'as_of',
          'revision',
          'policy_version',
          'assets',
          'debts',
          'unclassified',
          'spendable'
        ])
          key: row[key]
      });
      for (final a in row['accounts'] as List) {
        batch.insert('asset_snapshot_accounts', {
          'series': 'observation',
          'as_of': date,
          'account_id': a['id'],
          'class': a['class'],
          'balance': a['balance']
        });
      }
    }
    await batch.commit(noResult: true);
  }
}
