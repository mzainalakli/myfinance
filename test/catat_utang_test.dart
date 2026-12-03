import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myfinance/core/db/database.dart';
import 'package:myfinance/core/providers.dart';
import 'package:myfinance/features/debts/data/debt_repository.dart';
import 'package:myfinance/features/transactions/data/repository.dart';
import 'package:myfinance/features/transactions/ui/numpad.dart';
import 'package:myfinance/features/transactions/ui/quick_add_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 4; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> tapDigits(WidgetTester t, String digits) async {
    for (final d in digits.split('')) {
      await t.tap(find.descendant(of: find.byType(Numpad), matching: find.text(d)));
      await t.pump();
    }
  }

  testWidgets('Catat > Masuk > Pinjam: hutang dan kas masuk tercatat, lalu transaksi terkunci dari Riwayat', (t) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final db = AppDatabase(NativeDatabase.memory());
    final debts = DebtRepository(db);
    await t.runAsync(() async {
      await db.customSelect('SELECT 1').get(); // buka basis data
      await debts.addPerson('Budi');
    });

    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(411, 891);
    addTearDown(t.view.reset);

    var done = false;
    await t.pumpWidget(
      ProviderScope(
        overrides: [sharedPrefsProvider.overrideWithValue(prefs), dbProvider.overrideWithValue(db)],
        child: MaterialApp(
          home: Scaffold(body: QuickAddSheet(onDone: () => done = true)),
        ),
      ),
    );
    await settle(t);

    await t.tap(find.text('Masuk'));
    await settle(t);
    await t.tap(find.text('Pinjam (utang)'));
    await settle(t);
    await t.tap(find.text('Budi'));
    await settle(t);
    await tapDigits(t, '50000');
    await settle(t);
    await t.tap(find.text('Simpan'));
    await settle(t);
    await settle(t);

    await t.runAsync(() async {
      final debtRows = await db.select(db.debts).get();
      expect(debtRows, hasLength(1));
      expect(debtRows.single.direction, DebtDirection.borrowed);
      expect(debtRows.single.amountMinor, 50000);

      final txs = await db.select(db.transactions).get();
      expect(txs, hasLength(1));
      expect(txs.single.type, TxType.income); // pinjam menambah kas
      expect(txs.single.amountMinor, 50000);
      expect(txs.single.debtId, debtRows.single.id);

      // Transaksi yang dikelola dari utang tidak boleh diubah dari Riwayat/Ubah.
      await expectLater(Repository(db).deleteTransaction(txs.single.id), throwsA(isA<LinkedTransactionException>()));
    });
    expect(done, isTrue);

    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(milliseconds: 10));
    await t.runAsync(() async => db.close());
  });
}
