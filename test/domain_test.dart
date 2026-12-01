import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:zxc4finance/domain.dart';

const cash = Account(id: 'cash', name: '现金', openingBalanceCents: 100000);
const bank = Account(id: 'bank', name: '银行卡', openingBalanceCents: 200000);

LedgerEntry entry(
  String id,
  EntryKind kind,
  int amount,
  DateTime date, {
  String account = 'cash',
  String? to,
  String category = '餐饮',
  String note = '',
  String? recurringKey,
}) =>
    LedgerEntry(
      id: id,
      kind: kind,
      amountCents: amount,
      accountId: account,
      toAccountId: to,
      category: category,
      note: note,
      date: date,
      recurringKey: recurringKey,
    );

RecurringRule rule({
  String id = 'rent',
  RepeatUnit unit = RepeatUnit.monthly,
  DateTime? start,
  DateTime? end,
  DateTime? processed,
  bool enabled = true,
}) =>
    RecurringRule(
      id: id,
      name: '房租',
      kind: EntryKind.expense,
      amountCents: 250000,
      accountId: 'cash',
      category: '居住',
      unit: unit,
      startDate: start ?? DateTime(2024, 1, 31),
      endDate: end,
      processedThrough: processed,
      enabled: enabled,
    );

List<String> dates(List<LedgerEntry> values) =>
    values.map((value) => dateKey(value.date)).toList();

Map<String, dynamic> backupObject(LedgerData data) =>
    jsonDecode(encodeBackup(data)) as Map<String, dynamic>;

void main() {
  group('integer monetary values', () {
    test('parses cents exactly including signed and fractional inputs', () {
      expect(parseMoney('0.29'), 29);
      expect(parseMoney('  +12.3  '), 1230);
      expect(parseMoney('-.09'), -9);
      expect(parseMoney('100.'), 10000);
      expect(parseMoney('-0.00'), 0);
      expect(parseMoney('999999999.99'), maxMoneyCents);
      expect(parseMoney('-999999999.99'), -maxMoneyCents);
    });

    test('rejects excess precision, exponent syntax and overflow', () {
      for (final value in [
        '0.009',
        '1000000000',
        '1e2',
        'NaN',
        '',
        '.',
        '--1',
        '1,000',
        '9' * 200,
      ]) {
        expect(parseMoney(value), isNull, reason: value);
      }
      expect(money(-123456), '-¥1,234.56');
      expect(money(1, symbol: false), '0.01');
    });
  });

  group('balances and reports', () {
    final data = LedgerData(
      accounts: [cash, bank],
      entries: [
        entry('expense', EntryKind.expense, 2000, DateTime(2024, 2, 1)),
        entry(
          'income',
          EntryKind.income,
          8000,
          DateTime(2024, 2, 2),
          category: '工资',
        ),
        entry(
          'transfer',
          EntryKind.transfer,
          30000,
          DateTime(2024, 2, 3),
          to: 'bank',
          category: '',
        ),
        entry(
          'adjustment',
          EntryKind.adjustment,
          -500,
          DateTime(2024, 2, 4),
          category: '',
        ),
        entry(
          'future-expense',
          EntryKind.expense,
          3500,
          DateTime(2024, 2, 15),
          category: '购物',
        ),
        entry(
          'other-month',
          EntryKind.income,
          100,
          DateTime(2024, 1, 1),
          category: '其他',
        ),
      ],
    );

    test('transfers change each account, not total assets', () {
      expect(accountBalance(data, 'cash'), 72100);
      expect(accountBalance(data, 'bank'), 230000);
      expect(totalAssets(data), 302100);
      expect(
        totalAssets(data),
        accountBalance(data, 'cash') + accountBalance(data, 'bank'),
      );
      expect(() => accountBalance(data, 'missing'), throwsArgumentError);
    });

    test('excludes transfers and balance corrections from income/expense', () {
      final report = reportForMonth(data, DateTime(2024, 2));
      expect(report.incomeCents, 8000);
      expect(report.expenseCents, 5500);
      expect(report.balanceCents, 2500);
      expect(report.categoryExpenses, {'餐饮': 2000, '购物': 3500});
      expect(report.dailyExpenses.length, 29);
      expect(report.dailyExpenses[0], 2000);
      expect(report.dailyExpenses[14], 3500);
      expect(report.dailyExpenses.reduce((a, b) => a + b), report.expenseCents);
    });

    test('partial-period comparisons honor inclusive calendar cutoff', () {
      final report = reportForMonth(
        data,
        DateTime(2024, 2),
        asOf: DateTime(2024, 2, 2),
      );
      expect(report.incomeCents, 8000);
      expect(report.expenseCents, 2000);
      expect(report.dailyExpenses.length, 29);
      expect(report.dailyExpenses[14], 0);
      expect(
        reportForMonth(
          data,
          DateTime(2024, 2),
          asOf: DateTime(2024, 1, 31),
        ).expenseCents,
        0,
      );
    });
  });

  group('recurring calendar schedule', () {
    test('31st clamps to month end without drifting; leap year respected', () {
      final data = LedgerData(accounts: [cash], rules: [rule()]);
      expect(dates(pendingRecurring(data, DateTime(2024, 4, 30))), [
        '2024-01-31',
        '2024-02-29',
        '2024-03-31',
        '2024-04-30',
      ]);
      final ordinary = data.copyWith(
        rules: [rule(start: DateTime(2025, 1, 31))],
      );
      expect(dates(pendingRecurring(ordinary, DateTime(2025, 3, 31))), [
        '2025-01-31',
        '2025-02-28',
        '2025-03-31',
      ]);
    });

    test('start, end and through are inclusive calendar dates', () {
      final data = LedgerData(
        accounts: [cash],
        rules: [
          rule(
            unit: RepeatUnit.daily,
            start: DateTime(2024, 2, 27),
            end: DateTime(2024, 2, 29),
          ),
        ],
      );
      expect(dates(pendingRecurring(data, DateTime(2024, 3, 3))), [
        '2024-02-27',
        '2024-02-28',
        '2024-02-29',
      ]);
      expect(dates(pendingRecurring(data, DateTime(2024, 2, 27, 22))), [
        '2024-02-27',
      ]);
      expect(pendingRecurring(data, DateTime(2024, 2, 26)), isEmpty);
    });

    test('weekly recurrence keeps original weekday after cursor', () {
      final data = LedgerData(
        accounts: [cash],
        rules: [
          rule(
            unit: RepeatUnit.weekly,
            start: DateTime(2024, 3, 3),
            processed: DateTime(2024, 3, 5),
          ),
        ],
      );
      expect(dates(pendingRecurring(data, DateTime(2024, 3, 20))), [
        '2024-03-10',
        '2024-03-17',
      ]);
    });

    test('already generated and deleted occurrences cannot be duplicated', () {
      final data = LedgerData(
        accounts: [cash],
        rules: [rule()],
        entries: [
          entry(
            'generated',
            EntryKind.expense,
            250000,
            DateTime(2024, 1, 31),
            recurringKey: 'rent:2024-01-31',
          ),
        ],
        suppressedRecurringKeys: ['rent:2024-02-29'],
      );
      final generated = applyRecurring(data, DateTime(2024, 3, 31));
      expect(dates(generated.entries), ['2024-01-31', '2024-03-31']);
      expect(dateKey(generated.rules.single.processedThrough!), '2024-03-31');
      expect(
        applyRecurring(generated, DateTime(2024, 3, 31)).entries.length,
        2,
      );
      expect(pendingRecurring(generated, DateTime(2024, 3, 31)), isEmpty);
      expect(
        data.entries.length,
        1,
        reason: 'Applying recurrence must not mutate original state',
      );
    });

    test('disabled and future rules stay empty; cursor never regresses', () {
      final data = LedgerData(
        accounts: [cash],
        rules: [
          rule(id: 'disabled', enabled: false),
          rule(id: 'future', start: DateTime(2026, 1, 31)),
          rule(id: 'ahead', processed: DateTime(2025, 12, 31)),
        ],
      );
      final result = applyRecurring(data, DateTime(2025, 5, 20));
      expect(result.entries, isEmpty);
      expect(result.rules[0].processedThrough, isNull);
      expect(dateKey(result.rules[1].processedThrough!), '2025-05-20');
      expect(dateKey(result.rules[2].processedThrough!), '2025-12-31');
    });

    test('resume cursor omits paused interval', () {
      final paused = rule(
        unit: RepeatUnit.daily,
        start: DateTime(2024, 1, 1),
        enabled: false,
      );
      final resumed = paused.copyWith(
        enabled: true,
        processedThrough: DateTime(2024, 2, 10),
      );
      final data = LedgerData(accounts: [cash], rules: [resumed]);
      expect(dates(pendingRecurring(data, DateTime(2024, 2, 12))), [
        '2024-02-11',
        '2024-02-12',
      ]);
    });

    test('catch-up overflow fails atomically rather than truncating', () {
      final start = DateTime(2000, 1, 1);
      final data = LedgerData(
        accounts: [cash],
        rules: [rule(unit: RepeatUnit.daily, start: start)],
      );
      expect(pendingRecurring(data, DateTime(2000, 1, 3660)).length, 3660);
      expect(
        () => applyRecurring(data, DateTime(2000, 1, 3661)),
        throwsStateError,
      );
      expect(data.entries, isEmpty);
      expect(data.rules.single.processedThrough, isNull);
    });
  });

  group('backup prevalidation', () {
    final data = LedgerData(
      accounts: [cash, bank],
      entries: [
        entry(
          'transfer',
          EntryKind.transfer,
          1000,
          DateTime(2024, 1, 31),
          to: 'bank',
        ),
        entry(
          'expense',
          EntryKind.expense,
          350,
          DateTime(2024, 2, 29),
          recurringKey: 'rent:2024-02-29',
        ),
      ],
      rules: [rule()],
      suppressedRecurringKeys: ['rent:2024-01-31'],
    );

    test(
      'round-trip preserves balances, dates, cursors and deletion markers',
      () {
        final restored = decodeBackup(encodeBackup(data));
        expect(restored.toJson(), data.toJson());
        expect(totalAssets(restored), totalAssets(data));
        expect(() => restored.entries.clear(), throwsUnsupportedError);
        expect(
          decodeBackup(encodeBackup(const LedgerData())).accounts,
          isEmpty,
        );
      },
    );

    test('invalid incoming data does not alter existing ledger', () {
      var current = data;
      final original = encodeBackup(current);
      final malformed = backupObject(data);
      (malformed['data']['entries'] as List).last['accountId'] =
          'deleted-account';
      expect(() {
        current = decodeBackup(jsonEncode(malformed));
      }, throwsFormatException);
      expect(encodeBackup(current), original);
    });

    test(
      'rejects schema, currency, dates, amounts, references and duplicate keys',
      () {
        final mutations = <void Function(Map<String, dynamic>)>[
          (json) => json['version'] = 3,
          (json) => json['version'] = 1.0,
          (json) => json['currency'] = 'USD',
          (json) => json['data']['entries'][0]['kind'] = 'unknown',
          (json) => json['data']['rules'][0]['unit'] = 'yearly',
          (json) => json['data']['entries'][0]['date'] = '2025-02-29',
          (json) => json['data']['entries'][0]['date'] = '2024-13-01',
          (json) => json['data']['entries'][0]['date'] = '0000-01-01',
          (json) => json['data']['entries'][0]['amountCents'] = 0,
          (json) => json['data']['entries'][0]['amountCents'] = -1,
          (json) => json['data']['entries'][0]['amountCents'] = 1.1,
          (json) =>
              json['data']['entries'][0]['amountCents'] = maxMoneyCents + 1,
          (json) => json['data']['entries'][0]['toAccountId'] = 'cash',
          (json) => json['data']['entries'][0]['toAccountId'] = 'missing',
          (json) => json['data']['entries'][1]['toAccountId'] = 'bank',
          (json) => json['data']['entries'][1]['id'] = 'transfer',
          (json) =>
              json['data']['entries'][0]['recurringKey'] = 'rent:2024-02-29',
          (json) => json['data']['rules'][0]['endDate'] = '2023-12-31',
          (json) => json['data']['rules'][0]['kind'] = 'adjustment',
          (json) => json['data']['rules'][0]['enabled'] = 'true',
          (json) => json['data']['accounts'][0]['name'] = '  ',
          (json) => json['data']['accounts'][0]['openingBalanceCents'] =
              -9223372036854775808,
          (json) =>
              json['data']['suppressedRecurringKeys'] = ['rent:not-a-date'],
          (json) => json['data']['suppressedRecurringKeys'] = null,
          (json) => json['data']['suppressedRecurringKeys'] = [
                'rent:2024-01-31',
                'rent:2024-01-31',
              ],
        ];
        for (var index = 0; index < mutations.length; index++) {
          final candidate = backupObject(data);
          mutations[index](candidate);
          expect(
            () => decodeBackup(jsonEncode(candidate)),
            throwsFormatException,
            reason: 'mutation $index',
          );
        }
      },
    );

    test('rejects oversized and malformed input', () {
      expect(
        () => decodeBackup(' ' * (maxBackupBytes + 1)),
        throwsFormatException,
      );
      expect(() => decodeBackup('{'), throwsFormatException);
      expect(() => decodeBackup('[]'), throwsFormatException);
    });

    test('nullable copyWith fields can be intentionally cleared', () {
      final recurring = rule(end: DateTime(2025), processed: DateTime(2024, 3));
      expect(
        recurring.copyWith(endDate: null, processedThrough: null).endDate,
        isNull,
      );
      expect(
        recurring
            .copyWith(endDate: null, processedThrough: null)
            .processedThrough,
        isNull,
      );
      expect(
        data.entries.last.copyWith(recurringKey: null).recurringKey,
        isNull,
      );
      expect(
        data.entries.first.copyWith(toAccountId: null).toAccountId,
        isNull,
      );
    });
  });

  test(
      'CSV escapes quotes/newlines and user-controlled formulas; numeric adjustments remain numeric',
      () {
    final data = LedgerData(
      accounts: [cash.copyWith(name: '=1+1')],
      entries: [
        entry(
          'csv',
          EntryKind.adjustment,
          -123,
          DateTime(2024, 1, 1),
          category: '@SUM(A1)',
          note: ' \t+cmd("x")\nnext line',
        ),
      ],
    );
    final csv = exportCsv(data);
    expect(csv, startsWith('\uFEFF日期,类型,分类,账户,转入账户,金额,备注\r\n'));
    expect(csv, contains('"\'=1+1"'));
    expect(csv, contains('"\'@SUM(A1)"'));
    expect(csv, contains('"\' \t+cmd(""x"")\nnext line"'));
    expect(csv, contains(',-1.23,'));
  });
}
