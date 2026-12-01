import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:zxc4finance/domain.dart';
import 'package:zxc4finance/finance_codec.dart';
import 'package:zxc4finance/storage.dart';

void main() {
  setUpAll(sqfliteFfiInit);
  final today = DateTime(2026, 4, 30);
  const plan = FinancialPlanSettings(
    year: 2026,
    annualTargetCents: 125000,
    fixedMonthlySavingsCents: 10000,
    expectedMonthlyIncomeCents: 0,
  );
  late Directory root;
  late String path;
  late LedgerStore store;

  LedgerStore open(String target) => LedgerStore(
        databasePath: target,
        factory: databaseFactoryFfi,
        now: () => today,
      );

  setUp(() async {
    root = await Directory.systemTemp.createTemp('recorder-plans-');
    path = '${root.path}/recorder.sqlite';
    store = open(path);
    await store.load();
    await store.save(LedgerData(
      accounts: [
        Account(
          id: 'bank',
          name: '工资卡',
          openingBalanceCents: 100000,
          openingDate: DateTime(2026),
          classHistory: [AccountPolicy(DateTime(2026), AssetClass.cash)],
        ),
      ],
      goals: const [
        SavingsGoal(
          id: 'legacy',
          name: '旧储蓄目标',
          accountId: 'bank',
          targetCents: 50000,
          reservedCents: 40000,
        )
      ],
    ));
  });

  tearDown(() async {
    await store.close();
    await root.delete(recursive: true);
  });

  test('v4 upgrade preserves the ledger, old goals, observations and draft',
      () async {
    final session = (await store.editInventory(today)).session;
    final before = await store.exportBackup();
    await store.close();
    final raw = await databaseFactoryFfi.openDatabase(path,
        options: OpenDatabaseOptions(singleInstance: false));
    await raw.execute('ALTER TABLE finance_state DROP COLUMN financial_plans');
    await raw.setVersion(4);
    await raw.close();

    store = open(path);
    final loaded = await store.load();
    expect(loaded.financialPlans, isEmpty);
    expect(loaded.goals.single.reservedCents, 40000);
    expect((await store.loadInventoryDraft())!.token, session.token);
    expect(await store.exportBackup(), before);
  });

  test('plan saves and v10 backup preserve existing inventory and old goals',
      () async {
    final first = await store.editInventory(DateTime(2026, 4, 29));
    final reviewed = await store.saveInventoryDraft(first.session,
        first.session.draft.copyWith(actualCents: {'bank': 100000}, stage: 2));
    final posted = await store.submitInventory(reviewed);
    final second = await store.editInventory(today);
    final draft = await store.saveInventoryDraft(second.session,
        second.session.draft.copyWith(actualCents: {'bank': 100000}, stage: 2));

    await store.save(second.ledger.copyWith(financialPlans: {plan.year: plan}));
    await store.close();
    store = open(path);
    final updated = await store.load();
    expect(updated.financialPlans[2026]!.toJson(), plan.toJson());
    expect(updated.goals.single.reservedCents, 40000);
    final source = await store.exportBackup();
    expect(jsonDecode(source)['version'], 10);
    final backup = decodeFinanceContents(source);
    expect(backup.inventory.draftNeedsReview, isFalse);
    expect(backup.inventory.draft!.id, draft.draft.id);
    expect(backup.inventory.reports.single.toJson(), posted.report.toJson());
    expect(backup.inventory.goalVersions, isNotEmpty);

    final target = open('${root.path}/restore.sqlite');
    try {
      await target.load();
      await target.replaceFromInventoryBackup(
          backup.data, backup.observations, backup.inventory);
      expect(await target.exportBackup(), source);
      expect((await target.loadInventoryDraft())!.token, isNot(draft.token));
    } finally {
      await target.close();
    }
    final subsequent = await store.submitInventory(draft);
    expect(subsequent.ledger.financialPlans[2026]!.toJson(), plan.toJson());
    expect(subsequent.ledger.goals.single.reservedCents, 40000);
    expect(subsequent.ledger.entries, isEmpty);
    expect((await store.load()).financialPlans[2026]!.toJson(), plan.toJson());
  });

  test('plan-free backup versions and invalid plan checks remain strict',
      () async {
    final snapshot = await store.load();
    final planFree = encodeFinanceBackup(snapshot);
    expect(jsonDecode(planFree)['version'], 8);
    expect(decodeFinanceContents(planFree).data.financialPlans, isEmpty);
    final planOnly = encodeFinanceBackup(
        snapshot.copyWith(financialPlans: {plan.year: plan}));
    expect(decodeFinanceContents(planOnly).data.financialPlans[2026]!.toJson(),
        plan.toJson());
    expect(
        decodeFinanceContents(planOnly)
            .data
            .financialPlans[2026]!
            .annualTargetBasis,
        AnnualTargetBasis.netSavings);
    final data = jsonDecode(planOnly) as Map<String, dynamic>;
    final plans = data['data']['financialPlans'] as List;
    plans.add(plans.first);
    expect(
        () => decodeFinanceContents(jsonEncode(data)), throwsFormatException);
    plans.removeLast();
    plans.single['fixedMonthlySavingsCents'] = -1;
    expect(
        () => decodeFinanceContents(jsonEncode(data)), throwsFormatException);
    plans.single['fixedMonthlySavingsCents'] = 0;
    plans.single['annualTargetBasis'] = 'unknown';
    expect(
        () => decodeFinanceContents(jsonEncode(data)), throwsFormatException);
    plans.single.remove('annualTargetBasis');
    data['version'] = 9;
    expect(
        () => decodeFinanceContents(jsonEncode(data)), throwsFormatException);
    final empty = snapshot.copyWith(financialPlans: const {
      2026: FinancialPlanSettings(year: 2026),
    });
    expect(encodeFinanceBackup(empty), planFree);
  });

  test('asset target basis persists through a plan-only write and v10 restore',
      () async {
    final snapshot = await store.load();
    const assetPlan = FinancialPlanSettings(
      year: 2026,
      annualTargetBasis: AnnualTargetBasis.netAssets,
    );
    await store.save(snapshot.copyWith(financialPlans: {2026: assetPlan}));
    final source = await store.exportBackup();
    expect(jsonDecode(source)['version'], 10);
    expect(jsonDecode(source)['data']['financialPlans'], [
      {'year': 2026, 'annualTargetBasis': 'netAssets'},
    ]);
    final backup = decodeFinanceContents(source);
    final target = open('${root.path}/asset-plan.sqlite');
    try {
      await target.load();
      await target.replaceFromInventoryBackup(
          backup.data, backup.observations, backup.inventory);
      final restored = (await target.load()).financialPlans[2026]!;
      expect(restored.annualTargetBasis, AnnualTargetBasis.netAssets);
      expect(restored.annualTargetCents, isNull);
      expect(await target.exportBackup(), source);
    } finally {
      await target.close();
    }
  });
}
