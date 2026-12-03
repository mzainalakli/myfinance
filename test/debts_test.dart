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
import 'package:myfinance/features/transactions/data/summary.dart';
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

  test('buka ulang basis data berisi piutang dan transaksi tidak kehilangan data', () async {
    // Catatan: uji upgrade dari v2/v3 tidak disimulasikan di sini, karena kolom FK pada transaksi
    // tidak bisa di-DROP di SQLite. Uji ini memastikan basis data versi terkini bisa dibuka ulang.
    final dir = Directory.systemTemp.createTempSync('myfinance_debt_mig');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/mig.db');

    final first = AppDatabase(NativeDatabase(file));
    final firstDebts = DebtRepository(first);
    final pid = await firstDebts.addPerson('Migrasi');
    await firstDebts.addDebt(personId: pid, direction: DebtDirection.lent, money: Money(4500, idr), now: now);
    await first.close();

    final reopened = AppDatabase(NativeDatabase(file));
    addTearDown(reopened.close);
    final v = await reopened.customSelect('PRAGMA user_version').getSingle();
    expect(v.read<int>('user_version'), AppDatabase.currentVersion);
    expect(await Repository(reopened).countTransactions(), 1);
    expect((await DebtRepository(reopened).allDebtRows()).single.person.name, 'Migrasi');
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
    DebtRow fake({
      required int id,
      required bool lent,
      required int amount,
      required int paid,
      DateTime? remind,
      int personId = 1,
      String name = 'Joko',
    }) {
      final debt = Debt(
        id: id,
        personId: personId,
        direction: lent ? DebtDirection.lent : DebtDirection.borrowed,
        amountMinor: amount,
        currencyCode: 'IDR',
        note: '',
        createdAt: 0,
        remindAt: remind == null ? null : toEpochMs(remind),
      );
      return DebtRow(debt, Person(id: personId, name: name, createdAt: 0), paid);
    }

    test('hanya catatan belum lunas, punya pengingat, dan waktunya belum lewat yang dijadwalkan', () {
      final future = now.add(const Duration(days: 2));
      final rows = [
        fake(id: 1, lent: true, amount: 100, paid: 0, remind: future),
        fake(id: 2, lent: true, amount: 100, paid: 100, remind: future), // lunas
        fake(id: 3, lent: false, amount: 100, paid: 0, remind: null), // tanpa pengingat
        fake(id: 4, lent: false, amount: 100, paid: 0, remind: now.subtract(const Duration(hours: 1))), // lewat
        fake(id: 5, lent: false, amount: 100, paid: 10, remind: future, personId: 2, name: 'Ani'), // hutang belum lunas
      ];
      final plan = planReminders(rows, now);
      // Satu pengingat per orang, bukan per catatan.
      expect([for (final p in plan) p.id], [1, 2]);
      expect(plan.first.title, 'Pengingat: Joko');
      expect(plan.first.body, contains('piutang'));
      expect(plan.last.title, 'Pengingat: Ani');
      expect(plan.last.body, contains('hutang'));
    });

    test('beberapa catatan satu orang menghasilkan satu pengingat pada waktu paling awal', () {
      final soon = now.add(const Duration(days: 1));
      final later = now.add(const Duration(days: 5));
      final plan = planReminders([
        fake(id: 1, lent: true, amount: 100, paid: 0, remind: later),
        fake(id: 2, lent: false, amount: 100, paid: 0, remind: soon),
      ], now);
      expect(plan.single.at, soon);
      expect(plan.single.body, contains('1 piutang'));
      expect(plan.single.body, contains('1 hutang'));
    });

    test('isi notifikasi tidak menampilkan nominal (aman di layar kunci)', () {
      final plan = planReminders([
        fake(id: 1, lent: true, amount: 123456789, paid: 0, remind: now.add(const Duration(days: 1))),
      ], now);
      expect(plan.single.body.contains('123'), isFalse);
      expect(plan.single.body.contains('Rp'), isFalse);
    });
  });

  group('sinkron kas', () {
    test('pinjam menambah kas dan membuat hutang; beri pinjaman mengurangi kas dan membuat piutang', () async {
      final pid = await debts.addPerson('Joni');
      await debts.addDebt(
        personId: pid,
        direction: DebtDirection.borrowed,
        money: Money(50000, idr),
        occurredAt: now,
        now: now,
      );
      await debts.addDebt(
        personId: pid,
        direction: DebtDirection.lent,
        money: Money(20000, idr),
        occurredAt: now,
        now: now,
      );
      final kas = summarize((await repo.rows(TxFilter.all, now: now)).map((r) => r.tx));
      expect(kas.single.net.minor, 30000);
      final o = outstandingByDirection(await debts.allDebtRows());
      expect(o.lent.single.minor, 20000);
      expect(o.borrowed.single.minor, 50000);
    });

    test('pengembalian ikut mengubah kas: bayar utang mengurangi, terima piutang menambah', () async {
      final pid = await debts.addPerson('Kiki');
      final borrowed = await debts.addDebt(
        personId: pid,
        direction: DebtDirection.borrowed,
        money: Money(50000, idr),
        occurredAt: now,
        now: now,
      );
      final lent = await debts.addDebt(
        personId: pid,
        direction: DebtDirection.lent,
        money: Money(20000, idr),
        occurredAt: now,
        now: now,
      );
      await debts.addPayment(debtId: borrowed, money: Money(20000, idr), paidAt: now, now: now);
      await debts.addPayment(debtId: lent, money: Money(5000, idr), paidAt: now, now: now);
      // 50000 - 20000 - 20000 + 5000 = 15000
      final kas = summarize((await repo.rows(TxFilter.all, now: now)).map((r) => r.tx));
      expect(kas.single.net.minor, 15000);
    });

    test('hapus utang ikut menghapus transaksi kasnya', () async {
      final pid = await debts.addPerson('Lina');
      final did = await debts.addDebt(
        personId: pid,
        direction: DebtDirection.borrowed,
        money: Money(9000, idr),
        occurredAt: now,
        now: now,
      );
      expect(await db.select(db.transactions).get(), hasLength(1));
      await debts.deleteDebt(did);
      expect(await db.select(db.transactions).get(), isEmpty);
    });

    test('transaksi yang dikelola dari utang tidak bisa dihapus dari Riwayat', () async {
      final pid = await debts.addPerson('Mira');
      await debts.addDebt(
        personId: pid,
        direction: DebtDirection.borrowed,
        money: Money(9000, idr),
        occurredAt: now,
        now: now,
      );
      final tx = (await db.select(db.transactions).get()).single;
      await expectLater(repo.deleteTransaction(tx.id), throwsA(isA<LinkedTransactionException>()));
    });
  });

  group('beranda keseluruhan', () {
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

    test('monthlyBars hanya memuat bulan berisi data, dan hanya mata uang terpilih', () async {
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

      final bars = monthlyBars(all, 'IDR', maxMonths: 6);
      expect([for (final b in bars) (b.month.year, b.month.month)], [(2026, 5), (2026, 6), (2026, 11)]);
      expect(bars.first.expenseMinor, 777);
      expect(bars[1].incomeMinor, 5000);
      expect(bars.last.expenseMinor, 3000);
    });
  });
}
