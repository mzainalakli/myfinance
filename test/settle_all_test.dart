import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:myfinance/core/db/database.dart';
import 'package:myfinance/core/money/currencies.dart';
import 'package:myfinance/core/money/money.dart';
import 'package:myfinance/core/providers.dart';
import 'package:myfinance/features/debts/data/debt_models.dart';
import 'package:myfinance/features/debts/data/debt_repository.dart';
import 'package:myfinance/features/debts/reminders.dart';
import 'package:myfinance/features/debts/ui/debts_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _NoReminders implements ReminderScheduler {
  @override
  Future<bool> requestPermission() async => true;
  @override
  Future<void> sync(Iterable<DebtRow> rows, {DateTime? now}) async {}
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  setUpAll(() => initializeDateFormatting('id_ID'));

  Money money(int v, [String code = 'IDR']) => Money(v, currencyByCode(code));

  /// Budi: hutang 100 (sudah dibayar 40) + hutang 5 USD + piutang 70. Ani: hutang 30.
  Future<({int budi, int ani})> seed(DebtRepository debts) async {
    final budi = await debts.addPerson('Budi');
    final ani = await debts.addPerson('Ani');
    final first = await debts.addDebt(personId: budi, direction: DebtDirection.borrowed, money: money(100));
    await debts.addPayment(debtId: first, money: money(40));
    await debts.addDebt(personId: budi, direction: DebtDirection.borrowed, money: money(500, 'USD'));
    await debts.addDebt(personId: budi, direction: DebtDirection.lent, money: money(70));
    await debts.addDebt(personId: ani, direction: DebtDirection.borrowed, money: money(30));
    return (budi: budi, ani: ani);
  }

  Future<List<int>> outstanding(DebtRepository debts, DebtDirection d) async => [
    for (final r in await debts.allDebtRows())
      if (r.debt.direction == d) r.outstandingMinor,
  ]..sort();

  test('lunasi semua: hanya arah yang dipilih, per orang atau semua, dan kas tercatat', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final debts = DebtRepository(db);
    final ids = await seed(debts);
    final before = (await db.select(db.transactions).get()).length;

    expect(await debts.settleAll(direction: DebtDirection.borrowed, personId: ids.ani), 1);
    expect(await outstanding(debts, DebtDirection.borrowed), [0, 60, 500]);

    expect(await debts.settleAll(direction: DebtDirection.borrowed), 2);
    expect(await outstanding(debts, DebtDirection.borrowed), [0, 0, 0]);
    expect(await outstanding(debts, DebtDirection.lent), [70]);

    final added = (await db.select(db.transactions).get()).skip(before).toList();
    expect([for (final t in added) t.type], everyElement(TxType.expense));
    expect([for (final t in added) '${t.amountMinor} ${t.currencyCode}']..sort(), ['30 IDR', '500 USD', '60 IDR']);
    expect(await debts.settleAll(direction: DebtDirection.borrowed), 0);
  });

  testWidgets('halaman piutang: konfirmasi dulu, baru semua hutang lunas', (t) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final db = AppDatabase(NativeDatabase.memory());
    final debts = DebtRepository(db);
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(360, 800);
    addTearDown(t.view.reset);

    Future<void> settle() async {
      for (var i = 0; i < 5; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    await t.runAsync(() => seed(debts));
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPrefsProvider.overrideWithValue(prefs),
          dbProvider.overrideWithValue(db),
          reminderSchedulerProvider.overrideWithValue(_NoReminders()),
        ],
        child: const MaterialApp(home: DebtsPage()),
      ),
    );
    await settle();

    await t.tap(find.text('Lunasi semua hutang'));
    await settle();
    await t.tap(find.text('Batal'));
    await settle();
    await t.runAsync(() async => expect(await outstanding(debts, DebtDirection.borrowed), [30, 60, 500]));

    await t.tap(find.text('Lunasi semua hutang'));
    await settle();
    await t.tap(find.text('Lunasi'));
    await settle();
    await t.runAsync(() async => expect(await outstanding(debts, DebtDirection.borrowed), [0, 0, 0]));
    expect(find.text('Lunasi semua hutang'), findsNothing);
    expect(find.text('Terima semua piutang'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await settle();
  });
}
