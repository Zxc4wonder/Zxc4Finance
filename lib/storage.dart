import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import 'domain.dart';
import 'asset_snapshots.dart';
import 'finance_codec.dart';
import 'inventory.dart' as inv;
import 'inventory_store.dart';
import 'inventory_goal_store.dart';
import 'migration_archive.dart';
import 'photo_store.dart';

class LedgerStorageException implements Exception {
  LedgerStorageException(this.message, this.cause);
  final String message;
  final Object cause;
  @override
  String toString() => '$message\n$cause';
}

const _tables = {
  'accounts': 'finance_accounts',
  'entries': 'finance_entries',
  'rules': 'finance_rules',
  'suppressedRecurringKeys': 'finance_suppressed',
  'goals': 'finance_goals',
};

class LedgerStore {
  LedgerStore(
      {String? databasePath,
      DatabaseFactory? factory,
      DateTime Function()? now})
      : _databasePath = databasePath,
        _factory = factory,
        _now = now ?? DateTime.now;
  final String? _databasePath;
  final DatabaseFactory? _factory;
  Database? _database;
  Future<void> _pending = Future<void>.value();
  final DateTime Function() _now;
  bool _closed = false;
  bool migrationExportVerified = false;
  bool _ready = false;
  Directory? migrationBackup;
  int? _revision;

  // Old adapters may still construct a media handle to read legacy input.
  // No financial save calls collect(), and this path never opens the old UI.
  Future<PhotoStore> photoStore() => _serial(() async {
        final db = await _open();
        return PhotoStore(
            Directory(p.join(p.dirname(db.path), 'recorder-media')));
      });

  Future<LedgerData> load() => _serial(() async {
        try {
          final db = await _open();
          await _finishUpgrade(db);
          return await db.transaction((txn) async {
            final row = (await txn.query('finance_state')).single;
            final data = await _read(txn, row);
            _revision = row['revision'] as int;
            final today = dateKey(_now());
            if (data.accounts.isNotEmpty && row['snapshot_day'] != today) {
              await _refreshSnapshots(txn, data, _revision!);
              await txn.update('finance_state', {'snapshot_day': today},
                  where: 'id=1');
            }
            return data;
          });
        } catch (error) {
          _revision = null;
          throw LedgerStorageException('无法读取或升级账本，原始资料已保留。', error);
        }
      });

  Future<void> save(LedgerData data) => _save(data);
  Future<void> replaceFromBackup(
          LedgerData data, List<Map<String, dynamic>> observations) =>
      _save(data, observations: observations);

  Future<List<Map<String, Object?>>> snapshotHistory({int limit = 120}) =>
      _serial(() async {
        if (limit < 1 || limit > 10000)
          throw ArgumentError.value(limit, 'limit');
        final db = await _open();
        return db.query('asset_snapshots',
            orderBy: 'as_of DESC,series ASC', limit: limit);
      });

  Future<String> exportBackup() => _serial(() async {
        final db = await _open();
        return db.transaction((txn) async {
          final state = (await txn.query('finance_state')).single;
          final data = await _read(txn, state);
          return encodeFinanceBackup(data,
              observations: await AssetSnapshots.observations(txn),
              inventory:
                  await InventoryStore.backup(txn, state['revision'] as int));
        });
      });

  Future<void> replaceFromInventoryBackup(LedgerData data,
          List<Map<String, dynamic>> observations, InventoryBackup inventory) =>
      _save(data,
          observations: observations,
          inventory: InventoryBackup.fromJson(inventory.toJson()));

  Future<void> _save(LedgerData data,
      {List<Map<String, dynamic>>? observations,
      InventoryBackup inventory = const InventoryBackup()}) {
    late final Map<String, dynamic> fields;
    late final LedgerData validated;
    try {
      if (data.notes.isNotEmpty ||
          data.photos.isNotEmpty ||
          data.events.isNotEmpty ||
          data.noteEntryLinks.isNotEmpty ||
          data.dailyStates.isNotEmpty ||
          data.routine != null) {
        throw const FormatException('财务账本只接受财务记录。');
      }
      validated = readFinanceFields(financeFields(data));
      fields = financeFields(validated);
      if (observations != null) {
        inventory.validateGoals(validated);
        observations = AssetSnapshots.parseObservations(
            jsonDecode(jsonEncode(observations)));
        final draft = inventory.draft;
        if (draft != null &&
            !inventory.draftNeedsReview &&
            draft.baseRevision != inv.inventoryRevision(validated)) {
          throw const FormatException('草稿与备份账本修订不一致。');
        }
      }
    } catch (error) {
      return Future.error(LedgerStorageException('账本未通过校验。', error));
    }
    final capturedObservations = observations;
    return _serial(() async {
      try {
        final db = await _open();
        await _finishUpgrade(db);
        final plans = jsonEncode(fields['financialPlans'] ?? const []);
        final revision = await db.transaction((txn) async {
          final state = (await txn.query('finance_state')).single;
          final current = state['revision'] as int;
          if ((_revision == null && current != 0) ||
              (_revision != null && current != _revision)) {
            throw StateError('账本已有新的修订，请重新读取后再保存。');
          }
          final plansOnly = capturedObservations == null &&
              state['financial_plans'] != plans &&
              inv.inventoryRevision(await _read(txn, state)) ==
                  inv.inventoryRevision(validated);
          await _replace(txn, fields);
          if (capturedObservations != null) {
            await AssetSnapshots.restore(txn, capturedObservations);
            await InventoryStore.restore(txn, inventory, current + 1);
          } else if (plansOnly) {
            await InventoryStore.advanceDraftBase(txn, current, current + 1);
          }
          await InventoryGoalStore.observe(txn, _now(), validated);
          await _refreshSnapshots(txn, validated, current + 1,
              observeToday: capturedObservations == null ||
                  !capturedObservations
                      .any((o) => o['as_of'] == dateKey(_now())));
          await txn.update(
              'finance_state',
              {
                'revision': current + 1,
                'baseline_date': fields['baselineDate'],
                'financial_plans': plans,
                'snapshot_day': dateKey(_now())
              },
              where: 'id=1');
          return current + 1;
        });
        _revision = revision;
      } catch (error) {
        throw LedgerStorageException('保存失败，本次更改未写入。', error);
      }
    });
  }

  Future<T> _inventory<T>(Future<T> Function(Transaction) action) =>
      _serial(() async {
        final db = await _open();
        await _finishUpgrade(db);
        // Yield between attempts so another connection can finish its SQLite
        // transaction, including when both connections share the FFI isolate.
        for (var attempt = 0;; attempt++) {
          try {
            return await db.transaction(action);
          } on DatabaseException catch (error) {
            final primaryCode = (error.getResultCode() ?? 0) & 0xff;
            if ((primaryCode != 5 && primaryCode != 6) || attempt >= 7) rethrow;
            await Future<void>.delayed(Duration(milliseconds: 12 << attempt));
          }
        }
      });

  Future<InventorySession?> loadInventoryDraft() =>
      _inventory(InventoryStore.loadDraft);
  Future<List<SavingsGoal>?> inventoryGoalsAt(DateTime date) =>
      _inventory((txn) async {
        if (dateOnly(date) == dateOnly(_now())) {
          return [
            for (final row in await txn.query('finance_goals',
                columns: ['payload'], orderBy: 'position'))
              SavingsGoal.fromJson(
                  jsonDecode(row['payload'] as String) as Map<String, dynamic>)
          ];
        }
        return InventoryGoalStore.at(txn, date);
      });

  Future<({InventorySession session, LedgerData ledger})> editInventory(
      DateTime date,
      {InventorySession? refresh}) async {
    final result = await _inventory((txn) async {
      final state = (await txn.query('finance_state')).single;
      final revision = state['revision'] as int;
      final data = await _read(txn, state);
      if (refresh != null) {
        await InventoryStore.requireDraft(txn, refresh);
      } else {
        final existing = await InventoryStore.loadDraft(txn);
        if (existing != null)
          return (session: existing, ledger: data, revision: revision);
      }
      final previous =
          (await InventoryStore.history(txn, before: date, limit: 1))
              .firstOrNull;
      final draft = inv.startInventory(data, date,
          id: refresh?.draft.id,
          today: _now(),
          previous: previous,
          bindComparison: true);
      final session = await InventoryStore.writeDraft(txn, draft, revision);
      return (session: session, ledger: data, revision: revision);
    });
    _revision = result.revision;
    return (session: result.session, ledger: result.ledger);
  }

  Future<InventorySession> saveInventoryDraft(
          InventorySession session, inv.InventoryDraft changed) =>
      _inventory((txn) async {
        final head = await InventoryStore.requireDraft(txn, session);
        final persisted = (await InventoryStore.loadDraft(txn))!.draft;
        if (changed.id != persisted.id ||
            changed.date != persisted.date ||
            changed.baseRevision != persisted.baseRevision ||
            changed.comparisonBound != persisted.comparisonBound ||
            changed.previousId != persisted.previousId) {
          throw const InventoryDraftConflict('日期或账本基线发生变化，请通过重新核对来变更。');
        }
        return InventoryStore.writeDraft(
            txn, changed, head['base_finance_revision'] as int);
      });

  Future<void> discardInventoryDraft(InventorySession session) =>
      _inventory((txn) async {
        await InventoryStore.requireDraft(txn, session);
        await InventoryStore.deleteDraft(txn);
      });

  Future<List<inv.InventoryReport>> inventoryHistory(
      {int limit = 100, int offset = 0}) {
    if (limit < 1 || limit > 1000 || offset < 0)
      throw const FormatException('盘点分页范围无效。');
    return _inventory(
        (txn) => InventoryStore.history(txn, limit: limit, offset: offset));
  }

  Future<inv.InventoryReport?> inventoryReport(String id) =>
      _inventory((txn) => InventoryStore.report(txn, id));
  Future<inv.InventoryReport?> previousInventory(DateTime date) => _inventory(
      (txn) async => (await InventoryStore.history(txn, limit: 1, before: date))
          .firstOrNull);

  Future<({LedgerData ledger, inv.InventoryReport report})> submitInventory(
      InventorySession session,
      {bool confirmPartial = false}) async {
    final result = await _inventory((txn) async {
      await InventoryStore.checkEpoch(txn, session);
      final state = (await txn.query('finance_state')).single;
      final revision = state['revision'] as int;
      final ledger = await _read(txn, state);
      final receipt = await InventoryStore.report(txn, session.draft.id);
      if (receipt != null)
        return (ledger: ledger, report: receipt, revision: revision);
      final head = await InventoryStore.requireDraft(txn, session);
      final persisted = (await InventoryStore.loadDraft(txn))!.draft;
      final previous =
          (await InventoryStore.history(txn, limit: 1, before: persisted.date))
              .firstOrNull;
      if (head['base_finance_revision'] != revision ||
          persisted.baseRevision != inv.inventoryRevision(ledger) ||
          !persisted.comparisonBound ||
          persisted.previousId != previous?.id)
        throw const InventoryLedgerConflict();
      final completion = inv.completeInventory(ledger, persisted,
          previous: previous,
          confirmPartial: confirmPartial,
          today: _now(),
          historicalGoals: await InventoryGoalStore.at(txn, persisted.date));
      final fields = financeFields(completion.ledger);
      final next = readFinanceFields(fields);
      final nextRevision = revision + 1;
      await InventoryStore.appendReport(txn, completion.report);
      await _replace(txn, fields);
      await InventoryGoalStore.observe(txn, _now(), next);
      await _refreshSnapshots(txn, next, nextRevision);
      await txn.update(
          'finance_state',
          {
            'revision': nextRevision,
            'baseline_date': fields['baselineDate'],
            'snapshot_day': dateKey(_now())
          },
          where: 'id=1');
      await InventoryStore.deleteDraft(txn);
      return (ledger: next, report: completion.report, revision: nextRevision);
    });
    _revision = result.revision;
    return (ledger: result.ledger, report: result.report);
  }

  Future<void> _refreshSnapshots(
      DatabaseExecutor db, LedgerData data, int revision,
      {bool observeToday = true}) async {
    final days = await db.query('inventory_documents',
        columns: ['as_of'], where: "kind='report'");
    await AssetSnapshots.refresh(db, data, revision, _now(),
        observeToday: observeToday,
        inventoryDates:
            days.map((row) => DateTime.parse(row['as_of'] as String)));
  }

  Future<void> _finishUpgrade(Database db) async {
    if (_ready) return;
    final state = (await db.query('finance_state')).single;
    final archive = state['archive'] as String?;
    if (archive != null) {
      if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(archive))
        throw const FormatException('升级备份路径无效。');
      final parent = Directory(p.dirname(db.path));
      final directory =
          Directory(p.join(parent.path, 'recorder-migration-backup', archive));
      migrationBackup = directory;
      migrationExportVerified = state['media_retired'] == 1;
    }
    _ready = true;
  }

  // Invoked only after SAF read every external file back and verified its hash.
  // App starts, ordinary saves and cancelled exports never retire old data.
  Future<void> completeVerifiedArchiveExport() => _serial(() async {
        final db = await _open();
        await _finishUpgrade(db);
        if (migrationExportVerified || migrationBackup == null) return;
        await MigrationArchive.verify(migrationBackup!);
        await MigrationArchive.retireMedia(
            Directory(p.dirname(db.path)), migrationBackup!);
        await db.transaction((txn) async {
          for (final name in [
            'ledger_chunks',
            'ledger_state',
            'app_preferences'
          ]) {
            await txn.execute('DROP TABLE IF EXISTS $name');
          }
          await txn.update('finance_state', {'media_retired': 1},
              where: 'id=1');
        });
        migrationExportVerified = true;
      });

  Future<void> close() => _serial(() async {
        if (_closed) return;
        await _database?.close();
        _database = null;
        _closed = true;
      });

  Future<Database> _open() async {
    if (_closed) throw StateError('账本数据库已关闭。');
    if (_database != null) return _database!;
    final factory = _factory ?? databaseFactory;
    final path = _databasePath ??
        p.join(await factory.getDatabasesPath(), 'recorder.sqlite');
    _database = await factory.openDatabase(path,
        options: OpenDatabaseOptions(
          version: 5,
          singleInstance: false,
          onConfigure: (db) async {
            await db.execute('PRAGMA foreign_keys=ON');
          },
          onCreate: (db, _) async {
            await _create(db);
            final media = Directory(p.join(p.dirname(path), 'recorder-media'));
            if (await media.exists() && !await media.list().isEmpty) {
              await _convert(db, path, encodeSnapshot(const LedgerData()));
            }
          },
          onUpgrade: (db, from, to) async {
            if (from == 3 || from == 4) {
              await db.execute(
                  "ALTER TABLE finance_state ADD COLUMN financial_plans TEXT NOT NULL DEFAULT '[]'");
            }
            if (from == 4) return;
            if (from == 3) {
              await InventoryStore.create(db);
              final state = (await db.query('finance_state')).single;
              await InventoryGoalStore.observe(
                  db, _now(), await _read(db, state));
              return;
            }
            if (from != 1 && from != 2)
              throw FormatException('不支持的旧数据库版本 $from');
            final rows = await db.query('ledger_state');
            final chunks = await db.query('ledger_chunks', orderBy: 'part');
            final empty = rows.isEmpty && chunks.isEmpty;
            if (!empty &&
                (rows.length != 1 ||
                    rows.single['id'] != 1 ||
                    rows.single['part_count'] != chunks.length ||
                    chunks.isEmpty)) {
              throw const FormatException('旧账本分片数量不完整。');
            }
            final source = StringBuffer();
            for (var i = 0; i < chunks.length; i++) {
              if (chunks[i]['part'] != i || chunks[i]['payload'] is! String)
                throw const FormatException('旧账本分片不连续。');
              source.write(chunks[i]['payload']);
            }
            await _create(db);
            final media = Directory(p.join(p.dirname(path), 'recorder-media'));
            if (!empty || await media.exists()) {
              await _convert(
                  db,
                  path,
                  empty
                      ? encodeSnapshot(const LedgerData())
                      : source.toString());
            }
            if (empty && !await media.exists()) {
              await db.execute('DROP TABLE ledger_chunks');
              await db.execute('DROP TABLE ledger_state');
              if (from == 2) await db.execute('DROP TABLE app_preferences');
            }
          },
        ));
    return _database!;
  }

  Future<void> _convert(Database db, String path, String source) async {
    final data = decodeFinanceFile(source,
        originalPhotosVerified: true, migratedOn: _now());
    reconcileLegacy(source, data);
    final backup =
        await MigrationArchive.create(Directory(p.dirname(path)), source, data);
    final fields = financeFields(backup.finance);
    await _replace(db, fields);
    await db.update(
        'finance_state',
        {
          'revision': 1,
          'baseline_date': fields['baselineDate'],
          'archive': p.basename(backup.directory.path),
          'media_retired': 0,
        },
        where: 'id=1');
    final restored = await _read(db, (await db.query('finance_state')).single);
    await InventoryGoalStore.observe(db, _now(), restored);
    await _refreshSnapshots(db, restored, 1);
    await db.update('finance_state', {'snapshot_day': dateKey(_now())},
        where: 'id=1');
    reconcileLegacy(source, restored);
    if (encodeFinanceBackup(restored) != encodeFinanceBackup(backup.finance)) {
      throw const FormatException('迁移后财务备份往返不一致。');
    }
  }

  Future<void> _create(Database db) async {
    await AssetSnapshots.create(db);
    await InventoryStore.create(db);
    await db.execute(
        "CREATE TABLE finance_state (id INTEGER PRIMARY KEY CHECK(id=1), revision INTEGER NOT NULL, baseline_date TEXT, snapshot_day TEXT, archive TEXT, media_retired INTEGER NOT NULL, financial_plans TEXT NOT NULL DEFAULT '[]')");
    await db
        .insert('finance_state', {'id': 1, 'revision': 0, 'media_retired': 1});
    for (final table in _tables.values) {
      final isEntry = table == 'finance_entries',
          linked = isEntry || table == 'finance_rules';
      final extra = [
        if (linked)
          'account_id TEXT NOT NULL REFERENCES finance_accounts(id) DEFERRABLE INITIALLY DEFERRED',
        if (linked)
          'to_account_id TEXT REFERENCES finance_accounts(id) DEFERRABLE INITIALLY DEFERRED',
        if (linked)
          "amount_cents INTEGER NOT NULL CHECK(typeof(amount_cents)='integer')",
        if (isEntry) 'effective_date TEXT NOT NULL',
        if (isEntry) 'occurrence_key TEXT UNIQUE',
      ];
      await db.execute(
          'CREATE TABLE $table (id TEXT PRIMARY KEY NOT NULL, position INTEGER NOT NULL, payload TEXT NOT NULL${extra.isEmpty ? '' : ', ${extra.join(', ')}'})');
    }
    await db.execute(
        'CREATE INDEX finance_entries_account_date ON finance_entries(account_id,effective_date)');
    await db.execute(
        'CREATE INDEX finance_entries_to_date ON finance_entries(to_account_id,effective_date)');
  }

  Future<LedgerData> _read(
      DatabaseExecutor db, Map<String, Object?> state) async {
    final fields = <String, dynamic>{
      'baselineDate': state['baseline_date'],
      'financialPlans': jsonDecode(state['financial_plans'] as String),
    };
    for (final collection in _tables.entries) {
      final records = await db.query(collection.value,
          columns: ['payload'], orderBy: 'position');
      fields[collection.key] = [
        for (final row in records) jsonDecode(row['payload'] as String)
      ];
    }
    return readFinanceFields(fields);
  }

  Future<void> _replace(
      DatabaseExecutor db, Map<String, dynamic> fields) async {
    final batch = db.batch();
    for (final collection in _tables.entries) {
      final existing = {
        for (final row in await db
            .query(collection.value, columns: ['id', 'position', 'payload']))
          row['id'] as String: row
      };
      final records = fields[collection.key] as List;
      for (var i = 0; i < records.length; i++) {
        final value = records[i];
        final key = value is String ? value : value['id'] as String;
        final payload = jsonEncode(value);
        final previous = existing.remove(key);
        if (previous?['position'] == i && previous?['payload'] == payload)
          continue;
        final linked = collection.key == 'entries' || collection.key == 'rules';
        final row = <String, Object?>{
          'id': key,
          'position': i,
          'payload': payload,
          if (linked) 'account_id': value['accountId'],
          if (linked) 'to_account_id': value['toAccountId'],
          if (linked) 'amount_cents': value['amountCents'],
          if (collection.key == 'entries') 'effective_date': value['date'],
          if (collection.key == 'entries')
            'occurrence_key': value['recurringKey'],
        };
        // Delete changed rows first so a full restore may replace generated
        // entry IDs or swap occurrence keys without a transient uniqueness hit.
        if (previous != null)
          await db.delete(collection.value, where: 'id=?', whereArgs: [key]);
        batch.insert(collection.value, row);
      }
      for (final key in existing.keys) {
        await db.delete(collection.value, where: 'id=?', whereArgs: [key]);
      }
    }
    await batch.commit(noResult: true);
  }

  Future<T> _serial<T>(Future<T> Function() operation) {
    final result = Completer<T>();
    _pending = _pending.then((_) async {
      try {
        result.complete(await operation());
      } catch (error, stack) {
        result.completeError(error, stack);
      }
    });
    return result.future;
  }
}
