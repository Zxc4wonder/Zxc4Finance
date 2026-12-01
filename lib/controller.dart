import 'package:flutter/foundation.dart';
import 'domain.dart';
import 'storage.dart';
import 'inventory.dart';
import 'inventory_store.dart';
export 'inventory_store.dart'
    show InventorySession, InventoryLedgerConflict, InventoryDraftConflict;

class LedgerController extends ChangeNotifier {
  final LedgerStore store;
  LedgerController(this.store);
  LedgerData data = const LedgerData();
  bool loading = true;
  bool saving = false;
  String? error;
  bool _disposed = false;
  String? _submissionToken;
  Future<InventoryReport>? _submission;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  Future<void> load() async {
    if (_disposed) return;
    loading = true;
    error = null;
    _notify();
    try {
      data = await store.load();
    } catch (e) {
      error = '无法读取账本。请重试；原有数据不会被覆盖。\n$e';
    } finally {
      loading = false;
      _notify();
    }
  }

  Future<void> update(LedgerData Function(LedgerData) transform,
      {List<Map<String, dynamic>>? restoredObservations,
      InventoryBackup restoredInventory = const InventoryBackup()}) async {
    if (_disposed) throw StateError('账本已关闭。');
    if (loading || error != null) throw StateError('账本尚未加载，暂时不能保存。');
    if (saving) throw StateError('正在保存上一项更改，请稍候。');
    saving = true;
    _notify();
    try {
      final next = transform(data);
      if (restoredObservations == null) {
        await store.save(next);
      } else if (restoredInventory.isEmpty) {
        await store.replaceFromBackup(next, restoredObservations);
      } else {
        await store.replaceFromInventoryBackup(
            next, restoredObservations, restoredInventory);
      }
      data = next;
    } finally {
      saving = false;
      _notify();
    }
  }

  Future<InventorySession?> loadInventoryDraft() => store.loadInventoryDraft();
  Future<List<SavingsGoal>?> inventoryGoalsAt(DateTime date) =>
      store.inventoryGoalsAt(date);
  Future<List<InventoryReport>> inventoryHistory(
          {int limit = 100, int offset = 0}) =>
      store.inventoryHistory(limit: limit, offset: offset);
  Future<InventoryReport?> inventoryReport(String id) =>
      store.inventoryReport(id);
  Future<InventoryReport?> previousInventory(DateTime date) =>
      store.previousInventory(date);

  Future<InventorySession> startInventory(DateTime date) =>
      _editInventory(date);
  Future<InventorySession> changeInventoryDate(
          InventorySession session, DateTime date) =>
      _editInventory(date, session: session);
  Future<InventorySession> rebaseInventoryDraft(InventorySession session) =>
      _editInventory(session.draft.date, session: session);

  Future<T> _writeInventory<T>(Future<T> Function() work) async {
    if (_disposed || loading || error != null || saving)
      throw StateError('账本正在读取或保存，请稍后重试。');
    saving = true;
    _notify();
    try {
      return await work();
    } finally {
      saving = false;
      _notify();
    }
  }

  Future<InventorySession> _editInventory(DateTime date,
          {InventorySession? session}) =>
      _writeInventory(() async {
        final result = await store.editInventory(date, refresh: session);
        data = result.ledger;
        return result.session;
      });

  Future<InventorySession> saveInventoryDraft(
      InventorySession session, InventoryDraft changed) async {
    if (_disposed || loading || error != null) throw StateError('尚未打开账本。');
    final result = await store.saveInventoryDraft(session, changed);
    _notify();
    return result;
  }

  Future<void> discardInventoryDraft(InventorySession session) async {
    if (_disposed || loading || error != null) throw StateError('尚未打开账本。');
    await store.discardInventoryDraft(session);
    _notify();
  }

  Future<InventoryReport> submitInventory(InventorySession session,
      {bool confirmPartial = false}) {
    if (_submissionToken == session.token && _submission != null)
      return _submission!;
    if (_submission != null) return Future.error(StateError('正在提交另一次盘点。'));
    _submissionToken = session.token;
    return _submission = _writeInventory(() async {
      final result =
          await store.submitInventory(session, confirmPartial: confirmPartial);
      data = result.ledger;
      return result.report;
    }).whenComplete(() {
      _submissionToken = null;
      _submission = null;
    });
  }
}
