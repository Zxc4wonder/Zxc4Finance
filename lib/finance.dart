import 'dart:math' as math;
import 'domain.dart';
export 'domain.dart';

bool isManagedFinanceEntry(LedgerData data, LedgerEntry entry) =>
    entry.financeType != FinanceType.standard || entry.refundOf != null;

/// Converts a final observed balance to the anchor replayed before that day's
/// post-valuation corrections. Inventory drafts may stage additional corrections.
int closingValuationAnchor(
    LedgerData data, String accountId, DateTime day, int closingCents,
    {Set<String> stagedIds = const {}}) {
  final date = dateOnly(day);
  final corrections = data.entries.where((entry) =>
      entry.accountId == accountId &&
      dateOnly(entry.date) == date &&
      entry.kind == EntryKind.adjustment &&
      entry.valuationCents == null &&
      (entry.postValuationAdjustment || stagedIds.contains(entry.id)));
  final anchor = closingCents -
      corrections.fold<int>(0, (sum, entry) => sum + entry.amountCents);
  if (anchor < 0 || anchor > maxMoneyCents) {
    throw const FormatException('扣除同日估值后校准后，投资市值超出允许范围');
  }
  return anchor;
}

class AllocationPeriod {
  const AllocationPeriod(this.date, this.cents);
  final DateTime date;
  final int cents;
}

Iterable<AllocationPeriod> allocationPeriods(LedgerEntry entry) sync* {
  final first = entry.firstServiceMonth;
  if (entry.financeType != FinanceType.prepayment ||
      first == null ||
      entry.prepaymentMonths <= 0) return;
  final count = entry.prepaymentMonths, base = entry.amountCents ~/ count;
  for (var i = 0; i < count; i++) {
    var day = DateTime(first.year, first.month + i);
    if (day.isBefore(entry.date)) day = entry.date;
    yield AllocationPeriod(
        day, base + (i == count - 1 ? entry.amountCents % count : 0));
  }
}

class AssetPosition {
  const AssetPosition(
      {required this.asOf,
      required this.balances,
      required this.assetCents,
      required this.debtCents,
      required this.unclassifiedCents,
      required this.spendableCents,
      required this.covered});
  final DateTime asOf;
  final Map<String, int> balances;
  final int assetCents, debtCents, unclassifiedCents, spendableCents;
  final bool covered;
  int get netCents => assetCents - debtCents + unclassifiedCents;
}

bool contributesToSavings(int income, int consumption) =>
    income != 0 || consumption != 0;

class FinanceMonth {
  bool hasSavingsRecords = false;
  int incomeCents = 0,
      consumptionCents = 0,
      cashInCents = 0,
      cashOutCents = 0,
      investmentCents = 0,
      adjustmentCents = 0;
  final Map<String, int> categories = {};
  int get netSavingsCents => incomeCents - consumptionCents;
  int get cashNetCents => cashInCents - cashOutCents;
}

class _Event {
  _Event(this.date, this.order, {this.entry, this.allocation, this.opening});
  final DateTime date;
  final int order;
  final LedgerEntry? entry;
  final Account? opening;
  final AllocationPeriod? allocation;
}

class _Projection {
  _Projection(this.balances, this.month);
  final Map<String, int> balances;
  final FinanceMonth month;
}

// Valuations are end-of-day observations. Earlier edits change the difference
// needed to reach the observed value, never the observation itself.
typedef _RowReader = void Function(
    DateTime date,
    LedgerEntry e,
    bool allocated,
    Map<String, int> legs,
    String category,
    int income,
    int expense,
    int cash,
    int investment,
    int adjustment);
_Projection _project(LedgerData data, DateTime through,
    {DateTime? periodStart,
    Set<String>? entryIds,
    _RowReader? onRow,
    List<DateTime> checkpoints = const [],
    void Function(DateTime, Map<String, int>)? capture}) {
  final end = dateOnly(through);
  final balances = <String, int>{for (final a in data.accounts) a.id: 0};
  final accounts = {for (final a in data.accounts) a.id: a};
  final monthly = FinanceMonth();
  // A first quote establishes the balance if the ledger has no prior basis.
  final establishedBalances = <String>{};
  final remainingPrepayments = <String, int>{};
  final sources = {
    for (final e in data.entries)
      if (e.financeType == FinanceType.prepayment ||
          e.kind == EntryKind.expense)
        e.id: e
  };
  final events = <_Event>[];
  for (final account in data.accounts) {
    if (account.openingDate == null) {
      balances[account.id] = account.openingBalanceCents;
      if (account.openingBalanceCents != 0) establishedBalances.add(account.id);
      continue;
    }
    if (!account.openingDate!.isAfter(end))
      events.add(_Event(account.openingDate!, 0, opening: account));
  }
  for (final entry in data.entries) {
    if (entry.date.isAfter(end)) continue;
    events.add(_Event(
        entry.date,
        entry.postValuationAdjustment
            ? 5
            : entry.valuationCents != null
                ? 4
                : entry.refundOf != null
                    ? 3
                    : 1,
        entry: entry));
    for (final allocation in allocationPeriods(entry)) {
      if (allocation.date.isAfter(end)) break;
      events.add(
          _Event(allocation.date, 2, entry: entry, allocation: allocation));
    }
  }
  events.sort((a, b) {
    final d = a.date.compareTo(b.date);
    if (d != 0) return d;
    final o = a.order.compareTo(b.order);
    return o != 0 ? o : (a.entry?.id ?? '').compareTo(b.entry?.id ?? '');
  });
  var checkpoint = 0;
  void captureThrough(DateTime? next) {
    while (checkpoint < checkpoints.length &&
        (next == null || checkpoints[checkpoint].isBefore(next))) {
      final day = checkpoints[checkpoint++];
      capture?.call(day, balances);
    }
  }

  for (final ev in events) {
    captureThrough(ev.date);
    if (ev.opening != null) {
      final a = ev.opening!;
      balances[a.id] = balances[a.id]! + a.openingBalanceCents;
      if (a.openingBalanceCents != 0) establishedBalances.add(a.id);
      continue;
    }
    final e = ev.entry!;
    final legs = <String, int>{};
    var income = 0, expense = 0, investment = 0, adjustment = 0;
    var category = e.category;
    if (ev.allocation != null) {
      final available = remainingPrepayments[e.id] ?? 0;
      expense = math.min(available, ev.allocation!.cents);
      remainingPrepayments[e.id] = available - expense;
      if (expense == 0) continue;
      legs[e.toAccountId!] = -expense;
    } else if (e.refundOf != null) {
      final source = sources[e.refundOf];
      if (source == null) throw StateError('退款原交易不存在');
      category = source.category;
      legs[e.accountId] = e.amountCents;
      if (source.financeType == FinanceType.prepayment) {
        final unrecognized = remainingPrepayments[source.id] ?? 0;
        final returned = math.min(unrecognized, e.amountCents);
        final writtenOff = e.terminatePrepayment ? unrecognized - returned : 0;
        legs[source.toAccountId!] = -returned - writtenOff;
        remainingPrepayments[source.id] = unrecognized - returned - writtenOff;
        expense = writtenOff - (e.amountCents - returned);
      } else {
        expense = -e.amountCents;
      }
    } else if (e.valuationCents != null) {
      final difference = e.valuationCents! - (balances[e.accountId] ?? 0);
      if (establishedBalances.add(e.accountId)) {
        adjustment = difference;
      } else {
        investment = difference;
      }
      legs[e.accountId] = difference;
    } else {
      switch (e.kind) {
        case EntryKind.expense:
          legs[e.accountId] = -e.amountCents;
          if (e.financeType == FinanceType.investmentReturn) {
            investment = -e.amountCents;
          } else {
            expense = e.amountCents;
          }
        case EntryKind.income:
          legs[e.accountId] = e.amountCents;
          if (e.financeType == FinanceType.investmentReturn) {
            investment = e.amountCents;
          } else {
            income = e.amountCents;
          }
        case EntryKind.adjustment:
          legs[e.accountId] = e.amountCents;
          adjustment = e.amountCents;
        case EntryKind.transfer:
          if (e.financeType == FinanceType.prepayment)
            remainingPrepayments[e.id] = e.amountCents;
          legs[e.accountId] = -e.amountCents - e.extraExpenseCents;
          legs[e.toAccountId!] = e.amountCents;
          if (e.extraExpenseCents != 0) {
            expense = e.extraExpenseCents;
            category = '借款利息';
          }
      }
    }
    var cash = 0;
    for (final leg in legs.entries) {
      balances[leg.key] = (balances[leg.key] ?? 0) + leg.value;
      if (leg.value != 0) establishedBalances.add(leg.key);
      final account = accounts[leg.key];
      if (account != null &&
          assetClassAt(account, ev.date) == AssetClass.cash &&
          e.kind != EntryKind.adjustment &&
          ev.allocation == null) cash += leg.value;
    }
    if (periodStart == null ||
        ev.date.isBefore(periodStart) ||
        entryIds != null && !entryIds.contains(e.id)) continue;
    onRow?.call(ev.date, e, ev.allocation != null, legs, category, income,
        expense, cash, investment, adjustment);
    _add(monthly, category, income, expense, cash, investment, adjustment);
  }
  captureThrough(null);
  return _Projection(balances, monthly);
}

void _add(FinanceMonth monthly, String category, int income, int expense,
    int cash, int investment, int adjustment) {
  if (contributesToSavings(income, expense)) monthly.hasSavingsRecords = true;
  monthly.incomeCents += income;
  monthly.consumptionCents += expense;
  monthly.investmentCents += investment;
  monthly.adjustmentCents += adjustment;
  if (expense != 0)
    monthly.categories
        .update(category, (n) => n + expense, ifAbsent: () => expense);
  if (cash > 0) {
    monthly.cashInCents += cash;
  } else {
    monthly.cashOutCents -= cash;
  }
}

class _ReadCache {
  DateTime? monthlyThrough;
  final months = <int, FinanceMonth>{};
  final positions = <DateTime, AssetPosition>{};
}

final _readCache = Expando<_ReadCache>();
_ReadCache _cache(LedgerData data) => _readCache[data] ??= _ReadCache();
int _monthId(DateTime day) => day.year * 12 + day.month;

FinanceMonth financeMonth(LedgerData data, DateTime month, {DateTime? asOf}) {
  final cutoff = dateOnly(asOf ?? DateTime.now()), cache = _cache(data);
  if (cache.monthlyThrough != cutoff) {
    cache.months.clear();
    _project(data, cutoff, periodStart: DateTime(1), onRow: (day, e, allocated,
        legs, category, income, expense, cash, investment, adjustment) {
      final totals =
          cache.months.putIfAbsent(_monthId(day), () => FinanceMonth());
      _add(totals, category, income, expense, cash, investment, adjustment);
    });
    cache.monthlyThrough = cutoff;
  }
  return cache.months[_monthId(month)] ?? FinanceMonth();
}

AssetPosition assetPosition(LedgerData data, DateTime asOf) {
  final day = dateOnly(asOf), cache = _cache(data);
  return cache.positions.putIfAbsent(
      day, () => _position(data, day, _project(data, day).balances));
}

AssetPosition _position(
    LedgerData data, DateTime end, Map<String, int> balances) {
  var assets = 0, debt = 0, unknown = 0, free = 0;
  // Earlier than the first dated account, even a zero position is unobserved.
  var covered = data.accounts
      .any((a) => a.openingDate == null || !a.openingDate!.isAfter(end));
  for (final account in data.accounts) {
    final cls = assetClassAt(account, end), value = balances[account.id]!;
    if (account.openingDate == null &&
        (data.baselineDate == null || end.isBefore(data.baselineDate!)))
      covered = false;
    if (cls == AssetClass.unclassified) {
      unknown += value;
      continue;
    }
    if (value < 0) {
      debt -= value;
    } else {
      assets += value;
    }
    if (cls == AssetClass.cash) free += value;
  }
  return AssetPosition(
      asOf: end,
      balances: Map.unmodifiable(balances),
      assetCents: assets,
      debtCents: debt,
      spendableCents: free,
      unclassifiedCents: unknown,
      covered: covered);
}

List<AssetPosition> assetHistory(LedgerData data, DateTime through,
    {int months = 12}) {
  final dates = [
    for (var i = months - 1; i >= 0; i--)
      i == 0
          ? dateOnly(through)
          : DateTime(through.year, through.month - i + 1, 0)
  ];
  return assetPositionsOn(data, dates);
}

List<AssetPosition> assetPositionsOn(LedgerData data, Iterable<DateTime> days) {
  final dates = days.map(dateOnly).toSet().toList()..sort();
  final positions = _cache(data).positions;
  final missing = dates.where((d) => !positions.containsKey(d)).toList();
  if (missing.isNotEmpty) {
    _project(data, missing.last, checkpoints: missing,
        capture: (date, balances) {
      positions[date] = _position(data, date, balances);
    });
  }
  return [for (final date in dates) positions[date]!];
}

int? recentSavings(LedgerData data, DateTime asOf) {
  final first = DateTime(asOf.year, asOf.month - 6);
  final start = data.baselineDate ??
      data.accounts
          .map((a) => a.openingDate)
          .whereType<DateTime>()
          .fold<DateTime?>(null, (d, a) => d == null || a.isBefore(d) ? a : d);
  if (data.accounts.isEmpty || start == null || start.isAfter(first))
    return null;
  var sum = 0;
  for (var i = 0; i < 6; i++) {
    sum += financeMonth(data, DateTime(first.year, first.month + i), asOf: asOf)
        .netSavingsCents;
  }
  return ((sum.abs() + 3) ~/ 6) * sum.sign;
}

int forecastAssets(LedgerData data, DateTime today,
    {required int monthlySavings,
    required int months,
    required double annualPercent,
    double investedFraction = 0}) {
  final position = assetPosition(data, today);
  var investments = data.accounts
      .where((a) => assetClassAt(a, today) == AssetClass.investment)
      .fold<int>(0, (v, a) => v + (position.balances[a.id] ?? 0));
  if (months < 0 ||
      months > 60 ||
      !annualPercent.isFinite ||
      annualPercent < -100 ||
      annualPercent > 100 ||
      !investedFraction.isFinite ||
      investedFraction < 0 ||
      investedFraction > 1) throw ArgumentError('预测假设超出支持范围');
  var cash = position.spendableCents;
  var net = position.netCents;
  final monthly = math.pow(1 + annualPercent / 100, 1 / 12) - 1;
  for (var i = 0; i < months; i++) {
    final gain = (math.max(0, investments) * monthly).round();
    net += monthlySavings + gain;
    investments += gain;
    if (monthlySavings >= 0) {
      final allocated = (monthlySavings * investedFraction).round();
      investments += allocated;
      cash += monthlySavings - allocated;
    } else {
      final needed = -monthlySavings;
      final preferred = (needed * investedFraction).round();
      final liquidated = math.min<int>(math.max<int>(investments, 0),
          math.max<int>(preferred, needed - math.max<int>(cash, 0)));
      investments -= liquidated;
      cash -= needed - liquidated;
    }
  }
  return net;
}

FinanceMonth financePeriod(LedgerData data, DateTime start, DateTime end,
        {Set<String>? entryIds}) =>
    _project(data, end, periodStart: dateOnly(start), entryIds: entryIds).month;

String financeCsv(LedgerData data,
    {DateTime? start, DateTime? end, Set<String>? entryIds}) {
  String cell(String value) {
    final escaped = RegExp(r'^\s*[=+@-]').hasMatch(value) ? "'$value" : value;
    return '"${escaped.replaceAll('"', '""')}"';
  }

  String decimal(int cents) =>
      '${cents < 0 ? '-' : ''}${cents.abs() ~/ 100}.${(cents.abs() % 100).toString().padLeft(2, '0')}';
  final names = {for (final a in data.accounts) a.id: a.name};
  final rows = ['日期,来源账单ID,业务,来源账户,目标账户,分类,原始金额,非投资收入,实际消费,现金净流量,投资收益,校准,备注'];
  _project(data, end ?? dateOnly(DateTime.now()),
      periodStart: start ?? DateTime(1), entryIds: entryIds, onRow: (day,
          e,
          allocated,
          legs,
          category,
          income,
          expense,
          cash,
          investment,
          adjustment) {
    final label = e.refundOf != null
        ? (e.terminatePrepayment ? '预付终止' : '退款')
        : allocated
            ? '按月摊销'
            : switch (e.financeType) {
                FinanceType.prepayment => '预付',
                FinanceType.movement => e.category,
                FinanceType.investmentReturn =>
                  e.valuationCents == null ? '投资收付' : '期末估值',
                FinanceType.standard => switch (e.kind) {
                    EntryKind.income => '收入',
                    EntryKind.expense => '支出',
                    EntryKind.transfer => '转账',
                    EntryKind.adjustment => '余额校准'
                  },
              };
    rows.add([
      cell(dateKey(day)),
      cell(e.id),
      cell(label),
      cell(names[allocated ? e.toAccountId : e.accountId] ?? ''),
      cell(allocated ? '' : names[e.toAccountId] ?? ''),
      cell(category),
      decimal(allocated ? expense : e.valuationCents ?? e.amountCents),
      decimal(income),
      decimal(expense),
      decimal(cash),
      decimal(investment),
      decimal(adjustment),
      cell(e.note)
    ].join(','));
  });
  return '\uFEFF${rows.join('\r\n')}\r\n';
}

class FinanceRow {
  const FinanceRow(
      this.date,
      this.entry,
      this.allocated,
      this.legs,
      this.category,
      this.incomeCents,
      this.consumptionCents,
      this.cashNetCents,
      this.investmentCents,
      this.adjustmentCents);
  final DateTime date;
  final LedgerEntry entry;
  final bool allocated;
  final Map<String, int> legs;
  final String category;
  final int incomeCents,
      consumptionCents,
      cashNetCents,
      investmentCents,
      adjustmentCents;
}

List<FinanceRow> financeRows(LedgerData data, DateTime start, DateTime end,
    {Set<String>? entryIds}) {
  final rows = <FinanceRow>[];
  _project(data, end, periodStart: dateOnly(start), entryIds: entryIds, onRow:
      (day, e, allocated, legs, category, income, expense, cash, investment,
          adjustment) {
    rows.add(FinanceRow(day, e, allocated, Map.unmodifiable(legs), category,
        income, expense, cash, investment, adjustment));
  });
  return rows;
}
