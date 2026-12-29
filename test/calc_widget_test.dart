import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myfinance/core/db/database.dart';
import 'package:myfinance/core/money/currencies.dart';
import 'package:myfinance/core/money/money.dart';
import 'package:myfinance/core/providers.dart';
import 'package:myfinance/features/transactions/ui/numpad.dart';
import 'package:myfinance/features/transactions/ui/quick_add_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  for (final size in const [Size(360, 640), Size(411, 891)]) {
    testWidgets(
      'Catat: hitung 2000 × 3 + 500, yang tersimpan hasilnya (${size.width.toInt()}x${size.height.toInt()})',
      (t) async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final db = AppDatabase(NativeDatabase.memory());
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = size;
        addTearDown(t.view.reset);

        Future<void> settle() async {
          for (var i = 0; i < 5; i++) {
            await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
            await t.pump(const Duration(milliseconds: 100));
          }
        }

        await t.pumpWidget(
          ProviderScope(
            overrides: [sharedPrefsProvider.overrideWithValue(prefs), dbProvider.overrideWithValue(db)],
            child: MaterialApp(
              home: Scaffold(body: QuickAddSheet(onDone: () {})),
            ),
          ),
        );
        await settle();
        for (final k in ['2', '000', '×', '3', '+', '5', '0', '0']) {
          await t.tap(find.descendant(of: find.byType(Numpad), matching: find.text(k)));
          await t.pump();
        }
        expect(find.text('2.000 × 3 + 500'), findsOneWidget);
        expect(find.text('= ${Money(6500, currencyByCode('IDR')).format()}'), findsOneWidget);
        await t.tap(find.text('Simpan'));
        await settle();
        await t.runAsync(() async {
          expect((await db.select(db.transactions).get()).single.amountMinor, 6500);
        });
        await t.pumpWidget(const SizedBox());
        await settle();
      },
    );
  }
}
