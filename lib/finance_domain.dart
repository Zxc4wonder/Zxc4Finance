part of 'domain.dart';

enum AssetClass {
  unclassified,
  cash,
  receivable,
  deposit,
  housingFund,
  investment,
  prepaid,
  liability,
  restricted
}

extension AssetClassLabels on AssetClass {
  String get label => switch (this) {
        AssetClass.unclassified => '待分类',
        AssetClass.cash => '现金及活期',
        AssetClass.receivable => '待收款',
        AssetClass.deposit => '可退押金',
        AssetClass.housingFund => '公积金',
        AssetClass.investment => '投资',
        AssetClass.prepaid => '预付费用',
        AssetClass.liability => '负债',
        AssetClass.restricted => '其他受限资产',
      };
}

class AccountPolicy {
  const AccountPolicy(this.effectiveFrom, this.assetClass);
  final DateTime effectiveFrom;
  final AssetClass assetClass;
  Map<String, dynamic> toJson() =>
      {'from': dateKey(effectiveFrom), 'class': assetClass.name};
}

List<AccountPolicy> _accountHistory(Map<String, dynamic> json) {
  if (!json.containsKey('classHistory')) return const [];
  final policies = _objects(json, 'classHistory')
      .map((value) => AccountPolicy(
            _date(value['from'], '分类生效日期'),
            _enum(value, 'class', AssetClass.values),
          ))
      .toList()
    ..sort((a, b) => a.effectiveFrom.compareTo(b.effectiveFrom));
  _unique(policies.map((v) => dateKey(v.effectiveFrom)), '账户分类生效日期');
  return List.unmodifiable(policies);
}

AssetClass assetClassAt(Account account, DateTime day) {
  AccountPolicy? latest;
  for (final value in account.classHistory) {
    if (!value.effectiveFrom.isAfter(day) &&
        (latest == null || value.effectiveFrom.isAfter(latest.effectiveFrom)))
      latest = value;
  }
  return latest?.assetClass ?? AssetClass.unclassified;
}

enum FinanceType { standard, movement, prepayment, investmentReturn }

class SavingsGoal {
  const SavingsGoal(
      {required this.id,
      required this.name,
      required this.accountId,
      required this.targetCents,
      required this.reservedCents,
      this.dueDate});
  final String id, name, accountId;
  final int targetCents, reservedCents;
  final DateTime? dueDate;
  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'accountId': accountId,
        'targetCents': targetCents,
        'reservedCents': reservedCents,
        if (dueDate != null) 'dueDate': dateKey(dueDate!)
      };
  factory SavingsGoal.fromJson(Map<String, dynamic> json) => SavingsGoal(
      id: _string(json, 'id', max: 128),
      name: _string(json, 'name', max: 120),
      accountId: _string(json, 'accountId', max: 128),
      targetCents: _amount(json, 'targetCents'),
      reservedCents: _amount(json, 'reservedCents', zero: true),
      dueDate: json['dueDate'] == null ? null : _date(json['dueDate'], '目标日期'));
}

void _validateFinancialData(List<Account> accounts, List<LedgerEntry> entries,
    List<SavingsGoal> goals) {
  final openings = {
    for (final account in accounts) account.id: account.openingDate
  };
  final ids = openings.keys.toSet();
  _unique(goals.map((g) => g.id), '目标 ID');
  for (final goal in goals) {
    if (!ids.contains(goal.accountId))
      throw const FormatException('目标引用的账户不存在');
  }
  final byId = {for (final entry in entries) entry.id: entry};
  final refunded = <String, int>{};
  final terminated = <String>{};
  for (final e in entries) {
    for (final id in [e.accountId, if (e.toAccountId != null) e.toAccountId!]) {
      final opened = openings[id];
      if (opened != null && e.date.isBefore(opened))
        throw const FormatException('账单早于账户的期初生效日。请先在账户中核对期初日期和金额，或调整账单日期。');
    }
    if (e.postValuationAdjustment &&
        (e.kind != EntryKind.adjustment ||
            e.financeType != FinanceType.standard))
      throw const FormatException('估值后校准只能用于普通余额校准');
    final source = e.refundOf == null ? null : byId[e.refundOf];
    if (e.refundOf != null) {
      if (source == null ||
          source.financeType != FinanceType.prepayment &&
              !(source.financeType == FinanceType.standard &&
                  source.kind == EntryKind.expense) ||
          e.kind != EntryKind.income ||
          e.financeType != FinanceType.standard ||
          e.date.isBefore(source.date) ||
          e.recurringKey != null)
        throw const FormatException('退款必须关联发生日之前或当天的原始消费或预付交易；请先处理关联退款。');
      if (source.toAccountId == e.accountId &&
          source.financeType == FinanceType.prepayment)
        throw const FormatException('预付退款不能退回原预付账户。');
      final total = (refunded[source.id] ?? 0) + e.amountCents;
      if (total > source.amountCents)
        throw const FormatException('累计退款超过原付款金额。');
      refunded[source.id] = total;
    }
    if (e.terminatePrepayment &&
        (source == null ||
            source.financeType != FinanceType.prepayment ||
            !terminated.add(source.id)))
      throw const FormatException('每笔预付计划只能提前终止一次。');
  }
  final observations = <String>{};
  for (final e in entries) {
    if (e.financeType == FinanceType.prepayment) {
      final first = e.firstServiceMonth;
      if (e.kind != EntryKind.transfer ||
          first == null ||
          first.day != 1 ||
          first.isBefore(DateTime(e.date.year, e.date.month)) ||
          e.prepaymentMonths < 1 ||
          e.prepaymentMonths > 120 ||
          first.year + (first.month + e.prepaymentMonths - 2) ~/ 12 > 9999)
        throw const FormatException('预付计划需要两个账户及 1 至 120 个有效受益月');
    } else if (e.firstServiceMonth != null || e.prepaymentMonths != 0) {
      throw const FormatException('只有预付交易可以添加分摊月份');
    }
    if (e.extraExpenseCents != 0 &&
        (e.financeType != FinanceType.movement || e.kind != EntryKind.transfer))
      throw const FormatException('复合付款利息仅用于资产转移');
    if (e.financeType == FinanceType.movement && e.kind != EntryKind.transfer)
      throw const FormatException('资产转移必须包含转出及转入账户');
    if (e.financeType == FinanceType.investmentReturn &&
        (e.kind == EntryKind.transfer ||
            (e.kind == EntryKind.adjustment) != (e.valuationCents != null)))
      throw const FormatException('投资损益类型或估值不一致');
    if (e.valuationCents != null &&
        (e.financeType != FinanceType.investmentReturn ||
            !observations.add('${e.accountId}/${dateKey(e.date)}')))
      throw const FormatException('每个投资账户每天只允许一项期末估值');
  }
}
