import 'package:flutter_test/flutter_test.dart';
import 'package:zxc4finance/domain.dart';
import 'package:zxc4finance/note_place.dart';
import 'package:zxc4finance/photo_attachment.dart';
import 'package:zxc4finance/record_export.dart';

final _start = DateTime(2026, 11, 6), _end = DateTime(2026, 11, 7);
final _generated = DateTime.utc(2026, 11, 11, 9);

LedgerEntry _entry(String id, EntryKind kind, int amount, int day,
        {String note = '账单私密备注'}) =>
    LedgerEntry(
      id: id,
      kind: kind,
      amountCents: amount,
      accountId: 'bank',
      toAccountId: kind == EntryKind.transfer ? 'fund' : null,
      category: kind == EntryKind.expense ? '餐饮' : '其他',
      note: note,
      date: DateTime(2026, 11, day),
    );

LifeNote _note(String id, String body, int day, {int hour = 12}) => LifeNote(
      id: id,
      body: body,
      occurredAt: DateTime.utc(2026, 11, day, hour),
      occurredOffsetMinutes: 0,
      createdAt: DateTime.utc(2026, 11, day, hour + 1),
      createdOffsetMinutes: 0,
      tags: ['个人标签'],
      place: const NotePlace(name: '私人地点', address: '私人地址'),
    );

LifeEvent _event(String id,
        {DateTime? start,
        DateTime? end,
        List<String> entries = const [],
        List<String> notes = const []}) =>
    LifeEvent(
      id: id,
      name: '事件$id',
      description: '说明$id',
      startDate: start,
      endDate: end ?? start,
      createdAt: DateTime.utc(2026, 11, 1),
      createdOffsetMinutes: 0,
      entryIds: entries,
      noteIds: notes,
    );

PhotoAttachment _photo(String id, String noteId, int order) => PhotoAttachment(
      id: id,
      noteId: noteId,
      order: order,
      sha256: 'a' * 64,
      byteLength: 20,
      extension: 'jpg',
      width: 10,
      height: 10,
    );

LedgerData _data() => LedgerData(
      accounts: const [
        Account(id: 'bank', name: '我的银行卡', openingBalanceCents: 300000),
        Account(id: 'fund', name: '我的基金', openingBalanceCents: 200000),
      ],
      entries: [
        _entry('e2', EntryKind.expense, 4800, 7),
        _entry('e1', EntryKind.expense, 3200, 6),
        _entry('t1', EntryKind.transfer, 50000, 6),
        _entry('i1', EntryKind.income, 100000, 6),
        _entry('a1', EntryKind.adjustment, -11000, 6),
        _entry('outside', EntryKind.expense, 9900, 8),
      ],
      notes: [
        _note('n2', '今天和朋友看了电影。', 7),
        _note('n1', '今天工作比较累，晚上散步。', 6),
      ],
      dailyStates: [DailyState(date: _start, mood: 3, energy: 2)],
      events: [
        _event('一', start: _start, entries: ['e1'], notes: ['n1']),
        _event('二', start: _end, entries: ['e1'], notes: ['n1']),
      ],
      noteEntryLinks: const [NoteEntryLink(noteId: 'n1', entryId: 'e1')],
    );

RecordExportOptions _options(
        {RecordExportScope scope = RecordExportScope.combined}) =>
    RecordExportOptions(start: _start, end: _end, scope: scope);

RecordExportDocument _build(LedgerData data, [RecordExportOptions? options]) =>
    buildRecordExport(data, options ?? _options(), generatedAt: _generated);

String _text(RecordExportDocument doc) =>
    doc.blocks.map((b) => b.text).join('\n');

void main() {
  test('combined document interleaves accounts and life once per ascending day',
      () {
    final doc = _build(_data());
    final headers = doc.blocks.where((b) => b.level == 2).map((b) => b.text);
    expect(headers, ['2026-11-06', '2026-11-07', '附录：口径与来源']);
    expect(doc.dayCount, 2);
    expect(doc.entryCount, 5);
    expect(doc.noteCount, 2);
    expect(doc.eventCount, 2);
    expect(doc.stateCount, 1);
    final md = recordExportMarkdown(doc);
    final first = md.indexOf('## 2026-11-06\n');
    final second = md.indexOf('## 2026-11-07\n');
    final sources = md.indexOf('## 附录：口径与来源\n');
    expect(first, greaterThan(0));
    expect(second, greaterThan(first));
    expect(sources, greaterThan(second));
    for (final slice in [
      md.substring(first, second),
      md.substring(second, sources)
    ]) {
      expect(slice.indexOf('### 账目'), greaterThanOrEqualTo(0));
      expect(slice.indexOf('### 状态与感受'), greaterThan(slice.indexOf('### 账目')));
    }
    expect(md.substring(first, second), contains('今天工作比较累，晚上散步。'));
    expect(md.substring(second), contains('今天和朋友看了电影。'));
    expect(md.substring(0, first), isNot(contains('来源时间未知')));
    expect(md.substring(sources), contains('来源时间未知'));
    expect(md, isNot(contains('outside')));
  });

  test(
      'exact money excludes transfers and adjustments and shared references do not duplicate',
      () {
    final doc = _build(_data());
    expect(doc.incomeCents, 100000);
    expect(doc.expenseCents, 8000);
    final text = _text(doc);
    expect(text, contains('收支结余 ¥920.00'));
    expect(text, contains('转账 ¥500.00'));
    expect(text, contains('余额校准 -¥110.00'));
    expect(text, contains('不计入收入或支出'));
    expect(text, contains('直接关联的已选账目：2026-11-06 账目 2'));
    expect(RegExp(r'账目 \d+：支出 ¥32\.00').allMatches(text), hasLength(1));
    expect(text, contains('引用不重复计入金额'));
    expect(text, isNot(contains('¥99.00')));
  });

  test(
      'life-only and ledger-only never leak the other scope through metadata or links',
      () {
    final life = _build(_data(), _options(scope: RecordExportScope.life));
    expect(life.entryCount, 0);
    expect(life.incomeCents, 0);
    expect(life.expenseCents, 0);
    expect(_text(life), isNot(contains('¥')));
    expect(_text(life), isNot(contains('账目 1')));
    expect(_text(life), isNot(contains('账目 2')));
    expect(_text(life), contains('2026-11-06 随记 1'));

    final ledger = _build(_data(), _options(scope: RecordExportScope.ledger));
    expect(ledger.noteCount, 0);
    expect(ledger.stateCount, 0);
    expect(ledger.eventCount, 0);
    expect(ledger.photos, isEmpty);
    for (final private in [
      '今天工作',
      '今天和朋友',
      '心情',
      '精力',
      '事件一',
      '个人标签',
      '私人地点'
    ]) {
      expect(_text(ledger), isNot(contains(private)));
    }
  });

  test('privacy switches and exclusions affect both body and selected totals',
      () {
    final data = _data();
    final defaultText = _text(_build(data));
    for (final private in ['我的银行卡', '我的基金', '账单私密备注', '私人地点', '私人地址', '个人标签']) {
      expect(defaultText, isNot(contains(private)));
    }
    final full = _build(
        data,
        _options().copyWith(
            accountNames: true, entryNotes: true, places: true, tags: true));
    for (final visible in ['我的银行卡', '我的基金', '账单私密备注', '私人地点', '私人地址', '个人标签']) {
      expect(_text(full), contains(visible));
    }
    final excluded = _build(
        data,
        _options().copyWith(
          excludedEntries: {'e1', 'i1'},
          excludedNotes: {'n1'},
          excludedEvents: {'一'},
          excludedStates: {'2026-11-06'},
        ));
    expect(excluded.entryCount, 3);
    expect(excluded.expenseCents, 4800);
    expect(excluded.incomeCents, 0);
    expect(excluded.noteCount, 1);
    expect(excluded.eventCount, 1);
    expect(excluded.stateCount, 0);
    expect(_text(excluded), isNot(contains('今天工作')));
    expect(_text(excluded), isNot(contains('事件一')));
    expect(_text(excluded), contains('未记录或未选择'));
    expect(_text(excluded), isNot(contains('明确关联的已选记录')));
    expect(_text(_build(data, _options().copyWith(noteBody: false))),
        isNot(contains('说明一')));
  });

  test('saved offsets determine note dates regardless of UTC date', () {
    final data = LedgerData(notes: [
      LifeNote(
          id: 'east',
          body: '东侧',
          occurredAt: DateTime.utc(2026, 11, 5, 20),
          occurredOffsetMinutes: 480,
          createdAt: DateTime.utc(2026, 11, 7),
          createdOffsetMinutes: -300),
      LifeNote(
          id: 'west',
          body: '西侧不在范围',
          occurredAt: DateTime.utc(2026, 11, 6, 2),
          occurredOffsetMinutes: -300,
          createdAt: DateTime.utc(2026, 11, 7),
          createdOffsetMinutes: 0),
    ]);
    final doc = _build(
        data, _options(scope: RecordExportScope.life).copyWith(end: _start));
    expect(doc.noteCount, 1);
    expect(doc.blocks.where((b) => b.level == 2).map((b) => b.text),
        ['2026-11-06', '附录：口径与来源']);
    expect(_text(doc), contains('发生时间：2026-11-06 04:00:00 UTC+08:00'));
    expect(_text(doc), contains('创建时间：2026-11-06 19:00:00 UTC-05:00'));
    expect(_text(doc), isNot(contains('西侧不在范围')));
  });

  test('calendar denominator includes leap day and missing values are not zero',
      () {
    final date = DateTime(2024, 2, 29);
    final doc = _build(
        LedgerData(dailyStates: [DailyState(date: date, mood: 5, energy: 4)]),
        RecordExportOptions(
            start: DateTime(2024, 2, 28),
            end: DateTime(2024, 3, 1),
            scope: RecordExportScope.life));
    expect(doc.dayCount, 1);
    expect(_text(doc), contains('共 3 天'));
    expect(_text(doc), contains('状态覆盖 1/3 天'));
    expect(_text(doc), contains('心情均分 5.0/5'));
    expect(_text(doc), contains('精力均分 4.0/5'));
    expect(_text(doc), contains('来源时间未知'));
    expect(_text(doc), contains('不足 3 天'));
  });

  test(
      'events keep actual ranges, spanning events appear once, undated events are opt-in',
      () {
    final data = LedgerData(events: [
      _event('跨界', start: DateTime(2026, 10, 1), end: DateTime(2026, 12, 1)),
      _event('区间内', start: _end),
      _event('未定'),
      _event('之外', start: DateTime(2025, 1, 1), end: DateTime(2025, 2, 1)),
    ]);
    final doc = _build(data, _options(scope: RecordExportScope.life));
    expect(doc.eventCount, 2);
    expect(_text(doc), contains('实际日期：2026-10-01 至 2026-12-01（期间事件'));
    expect(RegExp('事件：事件跨界').allMatches(_text(doc)), hasLength(1));
    expect(_text(doc), isNot(contains('事件未定')));
    expect(_text(doc), isNot(contains('事件之外')));
    final withUndated = _build(data,
        _options(scope: RecordExportScope.life).copyWith(undatedEvents: true));
    expect(withUndated.eventCount, 3);
    expect(withUndated.blocks.where((b) => b.level == 2).map((b) => b.text),
        ['2026-11-06', '2026-11-07', '附录：未设置日期的事件', '附录：口径与来源']);
    expect(_text(withUndated), contains('不能确定是否发生在所选期间'));
  });

  test(
      'photo selection follows selected notes and emits only safe relative package links',
      () {
    final data = _data().copyWith(photos: [
      _photo('p2', 'n1', 1),
      _photo('p1', 'n1', 0),
      _photo('p3', 'n2', 0)
    ]);
    expect(_build(data).photos, isEmpty);
    final doc = _build(
        data,
        _options().copyWith(
            photos: true, excludedNotes: {'n2'}, excludedPhotos: {'p2'}));
    expect(doc.photos.map((p) => p.id), ['p1']);
    expect(doc.blocks.where((b) => b.photoId != null).map((b) => b.photoId),
        ['p1']);
    expect(() => recordExportMarkdown(doc), throwsFormatException);
    for (final unsafe in [
      '/private/data/p.jpg',
      '../p.jpg',
      'photos/../p.jpg',
      'https://a/p.jpg',
      'photos/p.jpg\n# forged',
      'photos/p.jpg?token=x'
    ]) {
      expect(() => recordExportMarkdown(doc, photoPaths: {'p1': unsafe}),
          throwsFormatException);
    }
    final md =
        recordExportMarkdown(doc, photoPaths: {'p1': 'photos/photo-001.jpg'});
    expect(md, contains('![2026-11-06 随记 1 照片 1](photos/photo-001.jpg)'));
  });

  test(
      'Markdown keeps stable headings and money while escaping embedded syntax and HTML',
      () {
    const body =
        '## 2099-01-01\n<script>alert(1)</script>\n![secret](https://example.test/x)\n1. fake list\n---\n    code\n**bold** & <name>\n金额 32.00 元。';
    final data = _data().copyWith(notes: [_note('n1', body, 6)]);
    final doc = _build(data);
    expect(_text(doc), contains(body));
    final md = recordExportMarkdown(doc);
    expect(md, contains('## 2026-11-06\n'));
    expect(md, isNot(contains('\n## 2099')));
    expect(md, contains(r'\#\# 2099-01-01'));
    expect(md, isNot(contains('<script>')));
    expect(md, contains('&lt;script&gt;'));
    expect(md, contains(r'!\[secret\]\(https://example.test/x\)'));
    expect(md, contains(r'1\. fake list'));
    expect(md, contains(r'\---'));
    expect(md, contains('&#32;&#32;&#32;&#32;code'));
    expect(md, contains('金额 32.00 元。'));
    expect(md, contains('¥32.00'));
    expect(md, contains(r'\*\*bold\*\*'));
  });

  test(
      'large selection and full note text are not truncated to image-share limits',
      () {
    final longBody = '这是完整原文。' * 1200;
    final notes = [
      for (var i = 0; i < 125; i++)
        _note('n${i.toString().padLeft(3, '0')}',
            i == 124 ? longBody : '随记第$i条', 6),
    ];
    final doc = _build(
        LedgerData(notes: notes), _options(scope: RecordExportScope.life));
    expect(doc.noteCount, 125);
    expect(doc.blocks.where((b) => b.level == 4 && b.text.startsWith('随记 ')),
        hasLength(125));
    expect(_text(doc), contains(longBody));
    expect(recordExportMarkdown(doc), contains(longBody));
  });

  test(
      'options and outputs are immutable and exporting does not change source accounting',
      () {
    final excluded = <String>{'outside'};
    final options = _options().copyWith(excludedEntries: excluded);
    excluded.add('e1');
    expect(options.excludedEntries, {'outside'});
    expect(() => options.excludedEntries.add('e1'), throwsUnsupportedError);
    final data = _data();
    final before = encodeSnapshot(data);
    final balances = [
      accountBalance(data, 'bank'),
      accountBalance(data, 'fund')
    ];
    final doc = _build(data, options);
    recordExportMarkdown(doc);
    expect(encodeSnapshot(data), before);
    expect(
        [accountBalance(data, 'bank'), accountBalance(data, 'fund')], balances);
    expect(() => doc.blocks.clear(), throwsUnsupportedError);
    expect(
        () => doc.photos.add(_photo('new', 'n1', 0)), throwsUnsupportedError);
    expect(doc.options.copyWith().excludedEntries, options.excludedEntries);
  });

  test('empty ranges are explicit and invalid ranges fail without output', () {
    final doc = _build(const LedgerData());
    expect(doc.dayCount, 0);
    expect(_text(doc), contains('所选日期范围内没有已选择的记录'));
    expect(
        doc.blocks.where((b) => b.level == 2).map((b) => b.text), ['附录：口径与来源']);
    expect(() => _build(_data(), RecordExportOptions(start: _end, end: _start)),
        throwsFormatException);
    expect(
        () =>
            _build(_data(), RecordExportOptions(start: DateTime(0), end: _end)),
        throwsFormatException);
  });
}
