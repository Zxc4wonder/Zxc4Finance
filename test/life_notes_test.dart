import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:zxc4finance/domain.dart';

LifeNote note({String id = 'note-1', List<String> tags = const []}) => LifeNote(
      id: id,
      body: '散步时看到了晚霞。\n明天再走这条路。🙂',
      occurredAt: DateTime.utc(2026, 10, 10, 16, 30),
      createdAt: DateTime.utc(2026, 10, 13, 2),
      occurredOffsetMinutes: 480,
      createdOffsetMinutes: 480,
      tags: tags,
    );

Map<String, dynamic> backup(LedgerData data) =>
    jsonDecode(encodeBackup(data)) as Map<String, dynamic>;

void main() {
  test('notes can exist without an account and survive a complete v2 backup',
      () {
    final original = LedgerData(notes: [
      note(tags: ['散步', '日常'])
    ]);
    final object = backup(original);
    expect(object['version'], 2);
    final restored = decodeBackup(jsonEncode(object));
    expect(restored.toJson(), original.toJson());
    expect(restored.accounts, isEmpty);
    expect(totalAssets(restored), 0);
    expect(() => restored.notes.clear(), throwsUnsupportedError);
    expect(() => restored.notes.single.tags.clear(), throwsUnsupportedError);
  });

  test('unlabeled notes and Unicode body round-trip without mandatory titles',
      () {
    final restored = decodeBackup(encodeBackup(LedgerData(notes: [note()])));
    expect(restored.notes.single.tags, isEmpty);
    expect(restored.notes.single.body, note().body);
    expect(restored.notes.single.toJson().containsKey('title'), isFalse);
  });

  test('editing retains creation time, original offset, ID and immutable tags',
      () {
    final tags = ['日常'];
    final original = note(tags: tags);
    tags.clear();
    final changed = original.copyWith(body: '修改文字', tags: []);
    expect(original.tags, ['日常']);
    expect(changed.id, original.id);
    expect(changed.createdAt, original.createdAt);
    expect(changed.createdOffsetMinutes, 480);
    expect(changed.occurredAt, original.occurredAt);
    expect(changed.occurredOffsetMinutes, 480);
    expect(changed.tags, isEmpty);
  });

  test('backdated occurrence preserves its original day across UTC midnight',
      () {
    final original = note();
    expect(dateKey(original.occurredAt), '2026-10-10');
    expect(dateKey(original.occurredLocal), '2026-10-11');
    expect(original.occurredLocal.hour, 0);
    final restored = decodeBackup(encodeBackup(LedgerData(notes: [original])));
    expect(dateKey(restored.notes.single.occurredLocal), '2026-10-11');
    final west = original.copyWith(occurredOffsetMinutes: -480);
    expect(west.occurredLocal.hour, 8);
    expect(west.occurredAt, original.occurredAt);
  });

  test(
      'changing occurrence does not change creation and retains explicit offset',
      () {
    final original = note();
    final changed = original.copyWith(
      occurredAt: DateTime.utc(2024, 2, 29, 23, 45),
      occurredOffsetMinutes: -300,
    );
    expect(changed.createdAt, original.createdAt);
    expect(changed.createdOffsetMinutes, original.createdOffsetMinutes);
    expect(changed.occurredLocal.hour, 18);
    expect(dateKey(changed.occurredLocal), '2024-02-29');
  });

  test('v1 backup upgrades with empty notes while preserving all ledger fields',
      () {
    final original = LedgerData(
      accounts: const [
        Account(id: 'cash', name: '现金', openingBalanceCents: 1000)
      ],
      suppressedRecurringKeys: const ['rent:2024-02-29'],
    );
    final legacyData = original.toJson()..remove('notes');
    final old =
        jsonEncode({'version': 1, 'currency': 'CNY', 'data': legacyData});
    final restored = decodeBackup(old);
    expect(restored.toJson(), original.toJson());
    expect(restored.notes, isEmpty);
    expect(backup(restored)['version'], 2);
  });

  test('original v1 backup without optional suppression also remains readable',
      () {
    final old = jsonEncode({
      'version': 1,
      'currency': 'CNY',
      'data': {'accounts': [], 'entries': [], 'rules': []},
    });
    expect(decodeBackup(old).notes, isEmpty);
    expect(decodeBackup(old).suppressedRecurringKeys, isEmpty);
  });

  test('v1 full replacement yields no notes rather than merging current notes',
      () {
    var current = LedgerData(notes: [note()]);
    current = decodeBackup(jsonEncode({
      'version': 1,
      'currency': 'CNY',
      'data': {'accounts': [], 'entries': [], 'rules': []},
    }));
    expect(current.notes, isEmpty);
  });

  test('new backup cannot silently omit or mislabel notes', () {
    final object = backup(LedgerData(notes: [note()]));
    (object['data'] as Map).remove('notes');
    expect(() => decodeBackup(jsonEncode(object)), throwsFormatException);
    final mislabeled = backup(LedgerData(notes: [note()]))..['version'] = 1;
    expect(() => decodeBackup(jsonEncode(mislabeled)), throwsFormatException);
    for (final version in [0, 3, 2.0, '2']) {
      final future = backup(const LedgerData())..['version'] = version;
      expect(() => decodeBackup(jsonEncode(future)), throwsFormatException);
    }
  });

  test('rejects invalid note content, dates, offsets, tags and duplicate IDs',
      () {
    final mutations = <void Function(Map<String, dynamic>)>[
      (json) => json['id'] = ' ',
      (json) => json['body'] = ' \n ',
      (json) => json['body'] = 42,
      (json) => json['body'] = '文' * (maxNoteBodyLength + 1),
      (json) => json['occurredAt'] = '2025-02-29T10:00:00Z',
      (json) => json['occurredAt'] = '2024-13-01T10:00:00Z',
      (json) => json['occurredAt'] = '2024-01-01T24:00:00Z',
      (json) => json['occurredAt'] = '2024-01-01T10:60:00Z',
      (json) => json['occurredAt'] = '2024-01-01T10:00:60Z',
      (json) => json['occurredAt'] = '2024-01-01T10:00:00',
      (json) => json['occurredAt'] = '2024-01-01T10:00:00+08:00',
      (json) => json['createdAt'] = '0000-01-01T10:00:00Z',
      (json) => json['createdAt'] = null,
      (json) => json['occurredOffsetMinutes'] = 841,
      (json) => json['createdOffsetMinutes'] = -841,
      (json) => json['createdOffsetMinutes'] = 480.0,
      (json) => json['tags'] = null,
      (json) => json['tags'] = [false],
      (json) => json['tags'] = [' '],
      (json) => json['tags'] = [' 日常'],
      (json) => json['tags'] = ['日常', '日常'],
      (json) => json['tags'] = ['文' * (maxNoteTagLength + 1)],
      (json) => json['tags'] = List.generate(maxNoteTags + 1, (i) => '$i'),
      (json) {
        json['occurredAt'] = '0001-01-01T00:00:00Z';
        json['occurredOffsetMinutes'] = -60;
      },
      (json) {
        json['createdAt'] = '9999-12-31T23:00:00Z';
        json['createdOffsetMinutes'] = 120;
      },
    ];
    for (var i = 0; i < mutations.length; i++) {
      final object = backup(LedgerData(notes: [note()]));
      mutations[i](object['data']['notes'][0] as Map<String, dynamic>);
      expect(() => decodeBackup(jsonEncode(object)), throwsFormatException,
          reason: 'mutation $i');
    }
    final duplicates = LedgerData(notes: [note(), note()]);
    expect(() => decodeBackup(encodeBackup(duplicates)), throwsFormatException);
  });

  test('microseconds, offset extremes and maximum body length are retained',
      () {
    final precise = LifeNote(
      id: 'precise',
      body: '文' * maxNoteBodyLength,
      occurredAt: DateTime.utc(2024, 2, 29, 23, 59, 59, 123, 456),
      createdAt: DateTime.utc(2026, 10, 13),
      occurredOffsetMinutes: 840,
      createdOffsetMinutes: -840,
    );
    expect(
        decodeBackup(encodeBackup(LedgerData(notes: [precise])))
            .notes
            .single
            .toJson(),
        precise.toJson());
  });

  test(
      'ledger edits and recurring catch-up keep notes and accounting semantics',
      () {
    final original = LedgerData(
      accounts: const [
        Account(id: 'cash', name: '现金', openingBalanceCents: 10000)
      ],
      rules: [
        RecurringRule(
            id: 'rent',
            name: '房租',
            kind: EntryKind.expense,
            amountCents: 100,
            accountId: 'cash',
            category: '居住',
            unit: RepeatUnit.daily,
            startDate: DateTime(2024, 1, 1))
      ],
      notes: [note()],
    );
    final withoutNotes = original.copyWith(notes: []);
    final posted = applyRecurring(original, DateTime(2024, 1, 2));
    final oldPosted = applyRecurring(withoutNotes, DateTime(2024, 1, 2));
    expect(posted.notes.single.toJson(), original.notes.single.toJson());
    expect(totalAssets(posted), totalAssets(oldPosted));
    expect(reportForMonth(posted, DateTime(2024, 1)).expenseCents, 200);
    expect(pendingRecurring(posted, DateTime(2024, 1, 2)), isEmpty);
    expect(exportCsv(original), exportCsv(withoutNotes));
  });

  test('combined note snapshot still enforces the original 10 MiB cap', () {
    final oversized = LedgerData(
        notes: List.generate(
            1200, (i) => note(id: '$i').copyWith(body: '文' * 4000)));
    expect(() => decodeBackup(encodeBackup(oversized)), throwsFormatException);
  });
}
