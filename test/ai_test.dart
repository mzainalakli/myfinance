import 'dart:convert';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:myfinance/core/db/database.dart';
import 'package:myfinance/core/providers.dart';
import 'package:myfinance/features/ai/ai_client.dart';
import 'package:myfinance/features/ai/ai_models.dart';
import 'package:myfinance/features/ai/ai_saver.dart';
import 'package:myfinance/features/ai/ai_store.dart';
import 'package:myfinance/features/ai/speech.dart';
import 'package:myfinance/features/ai/ui/ai_page.dart';
import 'package:myfinance/features/debts/data/debt_repository.dart';
import 'package:myfinance/features/debts/reminders.dart';
import 'package:myfinance/features/debts/data/debt_models.dart';
import 'package:myfinance/features/transactions/data/repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Keys implements KeyStore {
  @override
  Future<String?> read(AiProvider p) async => 'kunci-uji';
  @override
  Future<void> write(AiProvider p, String key) async {}
  @override
  Future<void> delete(AiProvider p) async {}
}

class _NoSpeech implements SpeechInput {
  @override
  Future<bool> start({required void Function(String) onText, required void Function() onDone}) async => false;
  @override
  Future<void> stop() async {}
}

/// Meniru satu ucapan yang langsung selesai.
class _Spoken implements SpeechInput {
  @override
  Future<bool> start({required void Function(String) onText, required void Function() onDone}) async {
    onText('makan 25 ribu');
    onDone();
    return true;
  }

  @override
  Future<void> stop() async {}
}

class _NoReminders implements ReminderScheduler {
  @override
  Future<bool> requestPermission() async => true;
  @override
  Future<void> sync(Iterable<DebtRow> rows, {DateTime? now}) async {}
}

final _now = DateTime(2026, 3, 10, 14);
final _ctx = AiContext(
  now: _now,
  defaultCurrency: 'IDR',
  expenseCategories: const ['Makan', 'Transport'],
  incomeCategories: const ['Gaji'],
  persons: const ['Budi'],
);

Map<String, String> _item(String kind, String amount, {String category = '', String person = '', String date = ''}) => {
  'kind': kind,
  'amount': amount,
  'currency': '',
  'category': category,
  'person': person,
  'date': date,
  'remind_date': '',
  'note': '',
};

String _answer(List<Map<String, String>> items) => jsonEncode({'items': items});

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  setUpAll(() => initializeDateFormatting('id_ID'));

  group('parseAiDrafts', () {
    test('mencocokkan kategori dan orang, membuang yang tidak dikenal', () {
      final d = parseAiDrafts(
        _answer([
          _item('expense', '25000', category: 'makan', date: '2026-03-09'),
          _item('lend', '100000', person: 'budi', date: '2030-01-01'),
          _item('expense', '', category: 'Liburan'),
          _item('entah', '1'),
        ]),
        _ctx,
      );
      expect(d, hasLength(3));
      expect(d[0].category, 'Makan');
      expect(d[0].date, DateTime(2026, 3, 9, 12));
      expect(d[0].money!.minor, 25000);
      expect(d[1].person, 'Budi');
      expect(d[1].date, _now, reason: 'tanggal masa depan jatuh ke hari ini');
      expect(d[2].category, '');
      expect(d[2].problem, isNotNull, reason: 'nominal kosong tidak ditebak');
    });

    test('pengingat hanya untuk catatan baru dan masa depan', () {
      final raw = {..._item('borrow', '5', person: 'Ani'), 'remind_date': '2026-03-13'};
      expect(parseAiDrafts(_answer([raw]), _ctx).single.remindAt, DateTime(2026, 3, 13, 9));
      final past = {...raw, 'remind_date': '2026-03-01'};
      expect(parseAiDrafts(_answer([past]), _ctx).single.remindAt, isNull);
    });

    test('jawaban bukan JSON ditolak dengan pesan', () {
      expect(() => parseAiDrafts('halo', _ctx), throwsA(isA<AiException>()));
    });
  });

  group('AiClient', () {
    test('Claude: header, skema, dan jawaban', () async {
      late http.Request sent;
      final client = AiClient(
        MockClient((r) async {
          sent = r;
          return http.Response(
            jsonEncode({
              'stop_reason': 'end_turn',
              'content': [
                {'type': 'thinking', 'thinking': ''},
                {
                  'type': 'text',
                  'text': _answer([_item('expense', '10', category: 'Makan')]),
                },
              ],
            }),
            200,
          );
        }),
      );
      final d = await client.extract(
        provider: AiProvider.claude,
        apiKey: 'kunci-uji',
        model: 'claude-opus-5-6',
        text: 'makan 10',
        context: _ctx,
      );
      expect(d.single.category, 'Makan');
      expect(sent.url.toString(), 'https://api.anthropic.com/v1/messages');
      expect(sent.headers['x-api-key'], 'kunci-uji');
      expect(sent.headers['anthropic-version'], '2026-10-21');
      expect(sent.headers['anthropic-beta'], 'server-side-fallback-2026-07-01');
      final body = jsonDecode(sent.body) as Map;
      expect(body['output_config']['format']['type'], 'json_schema');
      expect(body['fallbacks'], 'default');
    });

    test('Claude: model tanpa fallback tidak mengirim header beta', () async {
      late http.Request sent;
      final client = AiClient(
        MockClient((r) async {
          sent = r;
          return http.Response(jsonEncode({'stop_reason': 'refusal', 'content': []}), 200);
        }),
      );
      await expectLater(
        client.extract(provider: AiProvider.claude, apiKey: 'k', model: 'claude-haiku-5-5', text: 'x', context: _ctx),
        throwsA(isA<AiException>()),
      );
      expect(sent.headers.containsKey('anthropic-beta'), isFalse);
      expect((jsonDecode(sent.body) as Map).containsKey('fallbacks'), isFalse);
    });

    test('Gemini: key di header, bukan di URL; bagian thought dilewati', () async {
      late http.Request sent;
      final client = AiClient(
        MockClient((r) async {
          sent = r;
          return http.Response(
            jsonEncode({
              'candidates': [
                {
                  'finishReason': 'STOP',
                  'content': {
                    'parts': [
                      {'thought': true, 'text': 'pikir'},
                      {
                        'text': _answer([_item('income', '5', category: 'Gaji')]),
                      },
                    ],
                  },
                },
              ],
            }),
            200,
          );
        }),
      );
      final d = await client.extract(
        provider: AiProvider.gemini,
        apiKey: 'kunci-uji',
        model: 'gemini-flash-latest',
        text: 'gaji 5',
        context: _ctx,
      );
      expect(d.single.kind, AiKind.income);
      expect(sent.url.path, '/v1beta/models/gemini-flash-latest:generateContent');
      expect(sent.url.toString(), isNot(contains('kunci-uji')));
      expect(sent.headers['x-goog-api-key'], 'kunci-uji');
    });

    test('kesalahan HTTP menjadi pesan tanpa API key', () async {
      final client = AiClient(
        MockClient(
          (_) async => http.Response(
            jsonEncode({
              'error': {'message': 'invalid x-api-key'},
            }),
            401,
          ),
        ),
      );
      await expectLater(
        client.testConnection(provider: AiProvider.claude, apiKey: 'rahasia', model: 'm'),
        throwsA(
          isA<AiException>().having(
            (e) => e.message,
            'pesan',
            allOf(contains('API key ditolak'), isNot(contains('rahasia'))),
          ),
        ),
      );
    });
  });

  group('saveAiDrafts', () {
    late AppDatabase db;
    late Repository repo;
    late DebtRepository debts;
    setUp(() {
      db = AppDatabase(NativeDatabase.memory());
      repo = Repository(db);
      debts = DebtRepository(db);
    });
    tearDown(() => db.close());

    AiDraft draft(AiKind kind, String amount, {String category = '', String person = ''}) =>
        AiDraft(kind: kind, amount: amount, currency: 'IDR', date: _now, category: category, person: person);

    Future<String> anyExpense() async =>
        (await db.select(db.categories).get()).firstWhere((c) => c.type == TxType.expense && !c.isArchived).name;

    test('transaksi, orang baru, dan pelunasan bertahap dari catatan terlama', () async {
      await saveAiDrafts(repo, debts, [
        draft(AiKind.expense, '25000', category: await anyExpense()),
        draft(AiKind.lend, '100', person: 'Ani'),
        draft(AiKind.lend, '50', person: 'ani'),
        draft(AiKind.collect, '120', person: 'Ani'),
      ], now: _now);

      expect(await db.select(db.persons).get(), hasLength(1));
      final rows = await debts.allDebtRows()
        ..sort((a, b) => a.debt.id - b.debt.id);
      expect([for (final r in rows) r.outstandingMinor], [0, 30]);
      expect(await db.select(db.transactions).get(), hasLength(5));
    });

    test('satu gagal, semua dibatalkan', () async {
      final category = await anyExpense();
      await expectLater(
        saveAiDrafts(repo, debts, [
          draft(AiKind.expense, '1000', category: category),
          draft(AiKind.lend, '100', person: 'Ani'),
          draft(AiKind.collect, '500', person: 'Ani'),
        ], now: _now),
        throwsA(isA<AiException>()),
      );
      expect(await db.select(db.transactions).get(), isEmpty);
      expect(await db.select(db.persons).get(), isEmpty);
    });
  });

  testWidgets('halaman: ketik, proses, periksa, baru tersimpan', (t) async {
    SharedPreferences.setMockInitialValues({'ai_provider': 'claude'});
    final prefs = await SharedPreferences.getInstance();
    final db = AppDatabase(NativeDatabase.memory());
    late String category;
    await t.runAsync(() async {
      category = (await db.select(db.categories).get()).firstWhere((c) => c.type == TxType.expense).name;
    });
    final client = AiClient(
      MockClient(
        (_) async => http.Response(
          jsonEncode({
            'stop_reason': 'end_turn',
            'content': [
              {
                'type': 'text',
                'text': _answer([_item('expense', '25000', category: category)]),
              },
            ],
          }),
          200,
        ),
      ),
    );
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(411, 891);
    addTearDown(t.view.reset);

    Future<void> settle() async {
      for (var i = 0; i < 5; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    await t.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPrefsProvider.overrideWithValue(prefs),
          dbProvider.overrideWithValue(db),
          aiClientProvider.overrideWithValue(client),
          keyStoreProvider.overrideWithValue(_Keys()),
          speechProvider.overrideWithValue(_NoSpeech()),
          reminderSchedulerProvider.overrideWithValue(_NoReminders()),
        ],
        child: const MaterialApp(home: AiPage()),
      ),
    );
    await settle();
    await t.enterText(find.byType(TextField).first, 'makan 25 ribu');
    await t.tap(find.text('Proses'));
    await settle();

    expect(find.text('Simpan'), findsOneWidget);
    await t.runAsync(() async => expect(await db.select(db.transactions).get(), isEmpty));

    await t.ensureVisible(find.text('Simpan'));
    await t.tap(find.text('Simpan'));
    await settle();
    await t.runAsync(() async {
      final txs = await db.select(db.transactions).get();
      expect(txs.single.amountMinor, 25000);
    });
    await t.pumpWidget(const SizedBox());
    await settle();
  });

  testWidgets('halaman: selesai bicara langsung diproses, nominal bisa dihitung', (t) async {
    SharedPreferences.setMockInitialValues({'ai_provider': 'claude'});
    final prefs = await SharedPreferences.getInstance();
    final db = AppDatabase(NativeDatabase.memory());
    late String category;
    await t.runAsync(() async {
      category = (await db.select(db.categories).get()).firstWhere((c) => c.type == TxType.expense).name;
    });
    final client = AiClient(
      MockClient(
        (_) async => http.Response(
          jsonEncode({
            'stop_reason': 'end_turn',
            'content': [
              {
                'type': 'text',
                'text': _answer([_item('expense', '25000', category: category)]),
              },
            ],
          }),
          200,
        ),
      ),
    );
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(411, 891);
    addTearDown(t.view.reset);

    Future<void> settle() async {
      for (var i = 0; i < 5; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    await t.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPrefsProvider.overrideWithValue(prefs),
          dbProvider.overrideWithValue(db),
          aiClientProvider.overrideWithValue(client),
          keyStoreProvider.overrideWithValue(_Keys()),
          speechProvider.overrideWithValue(_Spoken()),
          reminderSchedulerProvider.overrideWithValue(_NoReminders()),
        ],
        child: const MaterialApp(home: AiPage()),
      ),
    );
    await settle();
    await t.tap(find.byTooltip('Bicara'));
    await settle();
    await t.enterText(find.widgetWithText(TextField, 'Nominal'), '25.000+5.000');
    await settle();

    expect(find.text('Simpan'), findsOneWidget);
    await t.runAsync(() async => expect(await db.select(db.transactions).get(), isEmpty));

    await t.ensureVisible(find.text('Simpan'));
    await t.tap(find.text('Simpan'));
    await settle();
    await t.runAsync(() async {
      final txs = await db.select(db.transactions).get();
      expect(txs.single.amountMinor, 30000);
    });
    await t.pumpWidget(const SizedBox());
    await settle();
  });
}
