import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myfinance/core/db/database.dart';
import 'package:myfinance/core/money/currencies.dart';
import 'package:myfinance/core/money/money.dart';
import 'package:myfinance/core/util/dates.dart';
import 'package:myfinance/features/debts/data/debt_models.dart';
import 'package:myfinance/features/debts/data/debt_repository.dart';
import 'package:myfinance/features/debts/reminders.dart';
import 'package:myfinance/features/stats/stats_calculator.dart';
import 'package:myfinance/features/transactions/data/repository.dart';
import 'package:myfinance/features/transactions/data/tx_filter.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  final idr = currencyByCode('IDR');
  final usd = currencyByCode('USD');
  final now = DateTime(2026, 11, 18, 12);

  late AppDatabase db;
  late DebtRepository debts;
  late Repository repo;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    debts = DebtRepository(db);
    repo = Repository(db);
  });
  tearDown(() => db.close());

  Future<DebtRow> rowOf(int debtId) async => (await debts.allDebtRows()).firstWhere((r) => r.debt.id == debtId);

  test('migrasi v2 -> v3 menambah tabel piutang dan tidak menyentuh transaksi lama', () async {
    final dir = Directory.systemTemp.createTempSync('myfinance_debt_mig');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/mig.db');

    // Simulasikan basis data v2 (skema lengkap sebelum fitur piutang): hapus tabel baru, lalu turunkan user_version.
    final old = AppDatabase(NativeDatabase(file));
    final oldRepo = Repository(old);
    final cats = await oldRepo.watchCategories(TxType.expense).first;
    await oldRepo.addTransaction(type: TxType.expense, money: Money(4500, idr), categoryId: cats.first.id);
    await old.customStatement('DROP TABLE debt_payments');
    await old.customStatement('DROP TABLE debts');
    await old.customStatement('DROP TABLE persons');
    await old.customStatement('PRAGMA user_version = 2');
    await old.close();

    final upgraded = AppDatabase(NativeDatabase(file));
    addTearDown(upgraded.close);
    expect(await Repository(upgraded).countTransactions(), 1);
    final v = await upgraded.customSelect('PRAGMA user_version').getSingle();
    expect(v.read<int>('user_version'), AppDatabase.currentVersion);
    // Tabel baru sudah ada dan bisa dipakai.
    final id = await DebtRepository(upgraded).addPerson('Migrasi');
    expect(id, isPositive);
  });

  group('orang', () {
    test('nama kosong, terlalu panjang, dan kembar (huruf besar/kecil diabaikan) ditolak', () async {
      await debts.addPerson('Budi');
      expect(
        () => debts.addPerson('   '),
        throwsA(isA<DebtException>().having((e) => e.error, 'error', DebtError.emptyName)),
      );
      expect(
        () => debts.addPerson('a' * 41),
        throwsA(isA<DebtException>().having((e) => e.error, 'error', DebtError.nameTooLong)),
      );
      expect(
        () => debts.addPerson(' budi '),
        throwsA(isA<DebtException>().having((e) => e.error, 'error', DebtError.duplicateName)),
      );
    });

    test('ubah nama tidak bentrok dengan namanya sendiri', () async {
      final id = await debts.addPerson('Sari');
      await debts.renamePerson(id, 'Sari ');
      final names = (await debts.watchPersons().first).map((p) => p.name).toList();
      expect(names, ['Sari']);
    });

    test('hapus orang ikut menghapus catatan dan pengembaliannya', () async {
      final pid = await debts.addPerson('Andi');
      final did = await debts.addDebt(personId: pid, direction: DebtDirection.lent, money: Money(50000, idr));
      await debts.addPayment(debtId: did, money: Money(10000, idr));
      await debts.deletePerson(pid);
      expect(await debts.allDebtRows(), isEmpty);
      expect(await db.select(db.debtPayments).get(), isEmpty);
    });
  });

  group('piutang & hutang', () {
    test('sisa dihitung dari total pengembalian; pengembalian penuh melunasi', () async {
      final pid = await debts.addPerson('Citra');
      final did = await debts.addDebt(
        personId: pid,
        direction: DebtDirection.lent,
        money: Money(100000, idr),
        now: now,
      );
      await debts.addPayment(debtId: did, money: Money(30000, idr), now: now);
      var r = await rowOf(did);
      expect(r.outstandingMinor, 70000);
      expect(r.settled, isFalse);

      await debts.addPayment(debtId: did, money: Money(70000, idr), now: now);
      r = await rowOf(did);
      expect(r.outstandingMinor, 0);
      expect(r.settled, isTrue);
    });

    test('pengembalian lebih dari sisa ditolak', () async {
      final pid = await debts.addPerson('Dodi');
      final did = await debts.addDebt(personId: pid, direction: DebtDirection.borrowed, money: Money(20000, idr));
      await debts.addPayment(debtId: did, money: Money(15000, idr));
      expect(
        () => debts.addPayment(debtId: did, money: Money(6000, idr)),
        throwsA(isA<DebtException>().having((e) => e.error, 'error', DebtError.overpay)),
      );
    });

    test('mata uang pengembalian harus sama dengan catatan; nominal nol ditolak', () async {
      final pid = await debts.addPerson('Eka');
      final did = await debts.addDebt(personId: pid, direction: DebtDirection.lent, money: Money(5, usd));
      expect(
        () => debts.addPayment(debtId: did, money: Money(5, idr)),
        throwsA(isA<DebtException>().having((e) => e.error, 'error', DebtError.currencyMismatch)),
      );
      expect(
        () => debts.addDebt(personId: pid, direction: DebtDirection.lent, money: Money(0, idr)),
        throwsA(isA<DebtException>().having((e) => e.error, 'error', DebtError.invalidAmount)),
      );
    });

    test('hapus satu pengembalian mengembalikan sisa', () async {
      final pid = await debts.addPerson('Fani');
      final did = await debts.addDebt(personId: pid, direction: DebtDirection.lent, money: Money(40000, idr));
      final payId = await debts.addPayment(debtId: did, money: Money(40000, idr));
      expect((await rowOf(did)).settled, isTrue);
      await debts.deletePayment(payId);
      expect((await rowOf(did)).outstandingMinor, 40000);
    });

    test('pengingat dan catatan bisa diubah tanpa mengubah nominal', () async {
      final pid = await debts.addPerson('Gilang');
      final did = await debts.addDebt(personId: pid, direction: DebtDirection.lent, money: Money(9000, idr));
      final at = DateTime(2026, 12, 1, 9);
      await debts.updateDebt(did, note: 'pinjam buku', remindAt: at);
      var r = await rowOf(did);
      expect(r.debt.note, 'pinjam buku');
      expect(r.remindAt, at);
      expect(r.debt.amountMinor, 9000);
      await debts.updateDebt(did, note: 'pinjam buku', remindAt: null);
      expect((await rowOf(did)).remindAt, isNull);
    });

    test('sisa dipisah per arah dan per mata uang; catatan lunas tidak ikut', () async {
      final pid = await debts.addPerson('Hana');
      final l1 = await debts.addDebt(personId: pid, direction: DebtDirection.lent, money: Money(100000, idr));
      await debts.addDebt(personId: pid, direction: DebtDirection.lent, money: Money(20, usd));
      final b1 = await debts.addDebt(personId: pid, direction: DebtDirection.borrowed, money: Money(50000, idr));
      final lunas = await debts.addDebt(personId: pid, direction: DebtDirection.lent, money: Money(7000, idr));
      await debts.addPayment(debtId: l1, money: Money(25000, idr));
      await debts.addPayment(debtId: lunas, money: Money(7000, idr));

      final o = outstandingByDirection(await debts.allDebtRows());
      expect([for (final t in o.lent) (t.currencyCode, t.minor)], [('IDR', 75000), ('USD', 20)]);
      expect([for (final t in o.borrowed) (t.currencyCode, t.minor)], [('IDR', 50000)]);
      expect(b1, isNonZero);
    });

    test('daftar catatan menyertakan nama orang dan total pengembalian', () async {
      final pid = await debts.addPerson('Irfan');
      final did = await debts.addDebt(personId: pid, direction: DebtDirection.lent, money: Money(1000, idr));
      await debts.addPayment(debtId: did, money: Money(400, idr));
      final rows = await debts.allDebtRows();
      expect(rows.single.person.name, 'Irfan');
      expect(rows.single.paidMinor, 400);
    });
  });

  group('pengingat', () {
    DebtRow fake({required int id, required bool lent, required int amount, required int paid, DateTime? remind}) {
      final debt = Debt(
        id: id,
        personId: 1,
        direction: lent ? DebtDirection.lent : DebtDirection.borrowed,
        amountMinor: amount,
        currencyCode: 'IDR',
        note: '',
        createdAt: 0,
        remindAt: remind == null ? null : toEpochMs(remind),
      );
      return DebtRow(debt, Person(id: 1, name: 'Joko', createdAt: 0), paid);
    }

    test('hanya catatan belum lunas, punya pengingat, dan waktunya belum lewat yang dijadwalkan', () {
      final future = now.add(const Duration(days: 2));
      final rows = [
        fake(id: 1, lent: true, amount: 100, paid: 0, remind: future),
        fake(id: 2, lent: true, amount: 100, paid: 100, remind: future), // lunas
        fake(id: 3, lent: false, amount: 100, paid: 0, remind: null), // tanpa pengingat
        fake(id: 4, lent: false, amount: 100, paid: 0, remind: now.subtract(const Duration(hours: 1))), // lewat
        fake(id: 5, lent: false, amount: 100, paid: 10, remind: future), // hutang belum lunas
      ];
      final plan = planReminders(rows, now);
      expect([for (final p in plan) p.id], [1, 5]);
      expect(plan.first.title, contains('Tagih piutang'));
      expect(plan.last.title, contains('bayar hutang'));
    });

    test('isi notifikasi tidak menampilkan nominal (aman di layar kunci)', () {
      final plan = planReminders([
        fake(id: 1, lent: true, amount: 123456789, paid: 0, remind: now.add(const Duration(days: 1))),
      ], now);
      expect(plan.single.body.contains('123'), isFalse);
      expect(plan.single.body.contains('Rp'), isFalse);
    });
  });

  group('beranda per bulan', () {
test('rentang bulan inklusif dan tidak memasukkan bulan lain', () async {
      final cats = await repo.watchAllCategories().first;
      final exp = cats.firstWhere((c) => c.type == TxType.expense).id;
      await repo.addTransaction(
        type: TxType.expense,
        money: Money(100, idr),
        categoryId: exp,
        occurredAt: DateTime(2026, 11, 1, 8),
      );
      await repo.addTransaction(
        type: TxType.expense,
        money: Money(200, idr),
        categoryId: exp,
        occurredAt: DateTime(2026, 11, 30, 20),
      );
      await repo.addTransaction(
        type: TxType.expense,
        money: Money(400, idr),
        categoryId: exp,
        occurredAt: DateTime(2026, 12, 1, 0, 30),
      );
      final rows = await repo.rows(
        TxFilter(customRange: DayRange(DateTime(2026, 11, 1), DateTime(2026, 11, 30))),
        now: now,
      );
      expect(rows.map((r) => r.tx.amountMinor).toList()..sort(), [100, 200]);
    });

    test('windowBars menampilkan enam bulan termasuk bulan kosong, dan hanya mata uang terpilih', () async {
      final cats = await repo.watchAllCategories().first;
      final exp = cats.firstWhere((c) => c.type == TxType.expense).id;
      final inc = cats.firstWhere((c) => c.type == TxType.income).id;
      Future<void> put(TxType t, int cat, int minor, String code, DateTime at) =>
          repo.addTransaction(type: t, money: Money(minor, currencyByCode(code)), categoryId: cat, occurredAt: at);
      await put(TxType.income, inc, 5000, 'IDR', DateTime(2026, 6, 10));
      await put(TxType.expense, exp, 3000, 'IDR', DateTime(2026, 11, 2));
      await put(TxType.expense, exp, 999, 'USD', DateTime(2026, 11, 2));
      await put(TxType.expense, exp, 777, 'IDR', DateTime(2026, 5, 31)); // di luar jendela
      final all = await repo.rows(TxFilter.all, now: now);

      final bars = windowBars(all, 'IDR', DateTime(2026, 11, 18), 6);
      expect(bars.length, 6);
      expect(
        [for (final b in bars) (b.month.year, b.month.month)],
        [(2026, 6), (2026, 7), (2026, 8), (2026, 9), (2026, 10), (2026, 11)],
      );
      expect(bars.first.incomeMinor, 5000);
      expect(bars.last.expenseMinor, 3000);
      expect(bars.map((b) => b.expenseMinor).reduce((a, b) => a + b), 3000);
      expect(bars[1].incomeMinor, 0);
    });
  });
}
