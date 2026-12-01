import 'dart:convert';

import 'domain.dart';
import 'asset_snapshots.dart';
import 'inventory_store.dart';
import 'inventory.dart' show inventoryRevision;

const financeFormatVersion = 8;
const inventoryFormatVersion = 9;
const financialPlanFormatVersion = 10;
const maxFinanceBackupBytes = 128 * 1024 * 1024;
const financeCollections = [
  'accounts',
  'entries',
  'rules',
  'suppressedRecurringKeys',
  'goals'
];

Map<String, dynamic> financeFields(LedgerData data) {
  final fields = data.toJson();
  return {
    for (final name in financeCollections) name: fields[name] ?? [],
    'baselineDate': fields['baselineDate'],
    if (fields.containsKey('financialPlans'))
      'financialPlans': fields['financialPlans'],
  };
}

LedgerData readFinanceFields(Map<String, dynamic> fields) {
  if (fields.keys.any((k) => ![
            ...financeCollections,
            'baselineDate',
            'financialPlans'
          ].contains(k)) ||
      financeCollections.any((k) => fields[k] is! List) ||
      !fields.containsKey('baselineDate')) {
    throw const FormatException('财务备份字段不完整或不受支持。');
  }
  return LedgerData.fromJson({...fields, 'notes': <dynamic>[]});
}

String encodeFinanceBackup(LedgerData data,
    {List<Map<String, dynamic>> observations = const [],
    InventoryBackup inventory = const InventoryBackup()}) {
  final fields = financeFields(data);
  final version = fields.containsKey('financialPlans')
      ? financialPlanFormatVersion
      : inventory.isEmpty
          ? financeFormatVersion
          : inventoryFormatVersion;
  return jsonEncode({
    'version': version,
    'currency': 'CNY',
    'data': fields,
    if (observations.isNotEmpty) 'observations': observations,
    if (!inventory.isEmpty) 'inventory': inventory.toJson()
  });
}

class FinanceRestore {
  const FinanceRestore(this.data,
      {required this.legacy,
      this.observations = const [],
      this.inventory = const InventoryBackup()});
  final LedgerData data;
  final bool legacy;
  final List<Map<String, dynamic>> observations;
  final InventoryBackup inventory;
}

LedgerData decodeFinanceFile(String source,
        {bool originalPhotosVerified = false, DateTime? migratedOn}) =>
    decodeFinanceContents(source,
            originalPhotosVerified: originalPhotosVerified,
            migratedOn: migratedOn)
        .data;

FinanceRestore decodeFinanceContents(String source,
    {bool originalPhotosVerified = false, DateTime? migratedOn}) {
  if (source.length > maxFinanceBackupBytes ||
      utf8.encode(source).length > maxFinanceBackupBytes) {
    throw const FormatException('财务备份超出支持的 128 MiB。');
  }
  final Object? envelope;
  try {
    envelope = jsonDecode(source);
  } on FormatException {
    throw const FormatException('无法读取财务备份，文件不是完整的 JSON。请重新选择原始备份文件。');
  }
  if (envelope is! Map<String, dynamic> ||
      envelope['data'] is! Map<String, dynamic>) {
    throw const FormatException('备份结构无效。');
  }
  final version = envelope['version'];
  if (version == financeFormatVersion ||
      version == inventoryFormatVersion ||
      version == financialPlanFormatVersion) {
    if (envelope['currency'] != 'CNY') throw const FormatException('不支持的币种。');
    final fields = envelope['data'] as Map<String, dynamic>;
    if (fields.containsKey('financialPlans') !=
        (version == financialPlanFormatVersion)) {
      throw const FormatException('储蓄计划与备份版本不匹配。');
    }
    final observations =
        AssetSnapshots.parseObservations(envelope['observations']);
    final data = readFinanceFields(fields);
    var archive = const InventoryBackup();
    if (version == inventoryFormatVersion ||
        version == financialPlanFormatVersion &&
            envelope.containsKey('inventory')) {
      archive = InventoryBackup.fromJson(envelope['inventory']);
      archive.validateGoals(data);
      if (archive.draft != null &&
          !archive.draftNeedsReview &&
          archive.draft!.baseRevision != inventoryRevision(data)) {
        throw const FormatException('草稿与备份账本修订不一致。');
      }
    } else if (envelope.containsKey('inventory')) {
      throw const FormatException('盘点备份需要 v9 或 v10 格式。');
    }
    return FinanceRestore(data,
        legacy: false, observations: observations, inventory: archive);
  }
  final legacy =
      originalPhotosVerified ? decodeSnapshot(source) : decodeBackup(source);
  // Read only fields defined by versions 1–7. Legacy input cannot introduce
  // modern classifications, goals or a fictitious starting observation.
  const accountKeys = ['id', 'name', 'openingBalanceCents'];
  const entryKeys = [
    'id',
    'kind',
    'amountCents',
    'accountId',
    'toAccountId',
    'category',
    'note',
    'date',
    'recurringKey'
  ];
  const ruleKeys = [
    'id',
    'name',
    'kind',
    'amountCents',
    'accountId',
    'toAccountId',
    'category',
    'unit',
    'startDate',
    'endDate',
    'enabled',
    'processedThrough'
  ];
  Map<String, dynamic> keep(Map<String, dynamic> row, List<String> keys) =>
      {for (final key in keys) key: row[key]};
  final raw = envelope['data'] as Map<String, dynamic>;
  final data = readFinanceFields({
    'accounts': [
      for (final item in raw['accounts'] as List)
        keep(item as Map<String, dynamic>, accountKeys)
    ],
    'entries': [
      for (final item in raw['entries'] as List)
        keep(item as Map<String, dynamic>, entryKeys)
    ],
    'rules': [
      for (final item in raw['rules'] as List)
        keep(item as Map<String, dynamic>, ruleKeys)
    ],
    'suppressedRecurringKeys': legacy.suppressedRecurringKeys,
    'goals': [],
    'baselineDate': dateKey(migratedOn ?? DateTime.now()),
  });
  return FinanceRestore(data, legacy: true);
}

/// Calculate the old signed balances and monthly totals without using the new
/// report engine. Comparing only a grand total could hide a reversed transfer.
void reconcileLegacy(String source, LedgerData migrated) {
  final raw = (jsonDecode(source) as Map)['data'] as Map;
  Map<String, int> balances(List accounts, List entries) {
    final result = {
      for (final a in accounts)
        a['id'] as String: a['openingBalanceCents'] as int
    };
    for (final row in entries) {
      final id = row['accountId'] as String, amount = row['amountCents'] as int;
      final outgoing = row['kind'] == 'expense' || row['kind'] == 'transfer';
      result[id] = result[id]! + (outgoing ? -amount : amount);
      if (row['kind'] == 'transfer') {
        final other = row['toAccountId'] as String;
        result[other] = result[other]! + amount;
      }
    }
    return result;
  }

  final actual = financeFields(migrated);
  // Compare every legacy field on every record, including names, notes and dates;
  // optional fields absent in the old writer may have an explicit null today.
  for (final name in ['accounts', 'entries', 'rules']) {
    final after = {for (final row in actual[name] as List) row['id']: row};
    final before = raw[name] as List;
    if (after.length != before.length) throw FormatException('迁移记录数不一致：$name');
    for (final row in before.cast<Map>()) {
      final next = after[row['id']];
      if (next == null) throw FormatException('迁移缺少记录：${row['id']}');
      for (final field in row.keys) {
        if (next.containsKey(field) &&
            jsonEncode(row[field]) != jsonEncode(next[field])) {
          throw FormatException('迁移核对失败：${row['id']} / $field');
        }
      }
    }
  }
  final old = balances(raw['accounts'] as List, raw['entries'] as List);
  final next = balances(actual['accounts'] as List, actual['entries'] as List);
  if (old.entries.any((e) => next[e.key] != e.value) ||
      jsonEncode(raw['suppressedRecurringKeys'] ?? []) !=
          jsonEncode(actual['suppressedRecurringKeys'])) {
    throw const FormatException('迁移余额或固定收支发生键不一致。');
  }
}
