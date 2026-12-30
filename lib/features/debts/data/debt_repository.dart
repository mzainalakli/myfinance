import 'package:drift/drift.dart';

import '../../../core/db/database.dart';
import '../../../core/money/money.dart';
import '../../../core/util/dates.dart';
import 'debt_models.dart';

const kPersonNameMax = 40;

enum DebtError { emptyName, nameTooLong, duplicateName, invalidAmount, currencyMismatch, overpay, notFound }

class DebtException implements Exception {
  final DebtError error;
  const DebtException(this.error);
  @override
  String toString() => 'DebtException($error)';
}

/// Akses data piutang/hutang. Memakai database yang sama dengan [Repository].
class DebtRepository {
  final AppDatabase db;
  DebtRepository(this.db);

  // ---------- orang ----------

  Stream<List<Person>> watchPersons() => (db.select(db.persons)..orderBy([(p) => OrderingTerm.asc(p.name)])).watch();

  Future<String> _validName(String raw, {int? exceptId}) async {
    final n = raw.trim();
    if (n.isEmpty) throw const DebtException(DebtError.emptyName);
    if (n.length > kPersonNameMax) {
      throw const DebtException(DebtError.nameTooLong);
    }
    final key = n.toLowerCase();
    final all = await db.select(db.persons).get();
    if (all.any((p) => p.id != exceptId && p.name.trim().toLowerCase() == key)) {
      throw const DebtException(DebtError.duplicateName);
    }
    return n;
  }

  Future<int> addPerson(String name, {DateTime? now}) => db.transaction(() async {
    final n = await _validName(name);
    return db.into(db.persons).insert(PersonsCompanion.insert(name: n, createdAt: toEpochMs(now ?? DateTime.now())));
  });

  Future<void> renamePerson(int id, String name) => db.transaction(() async {
    final n = await _validName(name, exceptId: id);
    await (db.update(db.persons)..where((p) => p.id.equals(id))).write(PersonsCompanion(name: Value(n)));
  });

  /// Menghapus orang beserta seluruh catatan dan pengembaliannya (cascade).
  Future<void> deletePerson(int id) => (db.delete(db.persons)..where((p) => p.id.equals(id))).go();

  // ---------- piutang / hutang ----------

  /// Semua catatan dengan orang dan total pengembaliannya. Urut nama orang, lalu yang terbaru.
  Stream<List<DebtRow>> watchDebtRows() => db
      .customSelect(
        'SELECT d.*, p.name AS person_name, p.created_at AS person_created_at, '
        'COALESCE((SELECT SUM(dp.amount_minor) FROM debt_payments dp WHERE dp.debt_id = d.id), 0) AS paid_minor '
        'FROM debts d JOIN persons p ON p.id = d.person_id '
        'ORDER BY p.name COLLATE NOCASE ASC, d.created_at DESC, d.id DESC',
        readsFrom: {db.debts, db.persons, db.debtPayments},
      )
      .watch()
      .map((rows) => rows.map(_toDebtRow).toList());

  Future<List<DebtRow>> allDebtRows() async =>
      (await db
              .customSelect(
                'SELECT d.*, p.name AS person_name, p.created_at AS person_created_at, '
                'COALESCE((SELECT SUM(dp.amount_minor) FROM debt_payments dp WHERE dp.debt_id = d.id), 0) AS paid_minor '
                'FROM debts d JOIN persons p ON p.id = d.person_id',
                readsFrom: {db.debts, db.persons, db.debtPayments},
              )
              .get())
          .map(_toDebtRow)
          .toList();

  DebtRow _toDebtRow(QueryRow r) {
    final debt = db.debts.map(r.data);
    final person = Person(
      id: debt.personId,
      name: r.read<String>('person_name'),
      createdAt: r.read<int>('person_created_at'),
    );
    return DebtRow(debt, person, r.read<int>('paid_minor'));
  }

  Stream<List<DebtPaymentRow>> watchPayments(int debtId) =>
      (db.select(db.debtPayments)
            ..where((p) => p.debtId.equals(debtId))
            ..orderBy([(p) => OrderingTerm.desc(p.paidAt), (p) => OrderingTerm.desc(p.id)]))
          .watch()
          .map((l) => l.map(DebtPaymentRow.new).toList());

  /// Kategori otomatis untuk transaksi piutang/hutang. Dibuat bila belum ada; yang terarsip diaktifkan lagi.
  Future<int> _debtCategoryId(String name, TxType type) async {
    final existing = await (db.select(
      db.categories,
    )..where((c) => c.name.equals(name) & c.type.equalsValue(type))).getSingleOrNull();
    if (existing != null) {
      if (existing.isArchived) {
        await (db.update(
          db.categories,
        )..where((c) => c.id.equals(existing.id))).write(const CategoriesCompanion(isArchived: Value(false)));
      }
      return existing.id;
    }
    final maxOrder =
        await (db.selectOnly(db.categories)
              ..addColumns([db.categories.sortOrder.max()])
              ..where(db.categories.type.equalsValue(type)))
            .map((r) => r.read(db.categories.sortOrder.max()))
            .getSingle();
    final income = type == TxType.income;
    return db
        .into(db.categories)
        .insert(
          CategoriesCompanion.insert(
            name: name,
            icon: income ? 'salary' : 'bill',
            color: income ? 0xFF43A047 : 0xFF546E7A,
            type: type,
            sortOrder: Value((maxOrder ?? -1) + 1),
          ),
        );
  }

  Future<String> _personName(int personId) async =>
      (await (db.select(db.persons)..where((p) => p.id.equals(personId))).getSingle()).name;

  /// Catat piutang/hutang baru. Kas ikut berubah: hutang menambah pemasukan, piutang menambah pengeluaran.
  /// Transaksi yang tercipta terhubung ke catatan ini dan dihapus bersamanya.
  Future<int> addDebt({
    required int personId,
    required DebtDirection direction,
    required Money money,
    String note = '',
    DateTime? remindAt,
    DateTime? occurredAt,
    DateTime? now,
  }) => db.transaction(() async {
    if (money.minor <= 0 || money.minor > Money.maxMinor) {
      throw const DebtException(DebtError.invalidAmount);
    }
    final person = await (db.select(db.persons)..where((p) => p.id.equals(personId))).getSingleOrNull();
    if (person == null) throw const DebtException(DebtError.notFound);
    final at = toEpochMs(occurredAt ?? now ?? DateTime.now());
    final borrowed = direction == DebtDirection.borrowed;
    final id = await db
        .into(db.debts)
        .insert(
          DebtsCompanion.insert(
            personId: personId,
            direction: direction,
            amountMinor: money.minor,
            currencyCode: money.currency.code,
            note: Value(note.trim()),
            createdAt: at,
            remindAt: Value(remindAt == null ? null : toEpochMs(remindAt)),
          ),
        );
    final label = note.trim().isNotEmpty
        ? note.trim()
        : (borrowed ? 'Utang dari ${person.name}' : 'Piutang ke ${person.name}');
    await db
        .into(db.transactions)
        .insert(
          TransactionsCompanion.insert(
            type: borrowed ? TxType.income : TxType.expense,
            amountMinor: money.minor,
            currencyCode: money.currency.code,
            categoryId: await _debtCategoryId(
              borrowed ? 'Utang' : 'Piutang',
              borrowed ? TxType.income : TxType.expense,
            ),
            note: Value(label),
            occurredAt: at,
            createdAt: at,
            updatedAt: at,
            debtId: Value(id),
          ),
        );
    return id;
  });

  /// Ubah catatan dan pengingat. [remindAt] null menghapus pengingat. Nominal, arah, dan orang tidak diubah.
  Future<void> updateDebt(int id, {required String note, DateTime? remindAt}) async {
    await (db.update(db.debts)..where((d) => d.id.equals(id))).write(
      DebtsCompanion(note: Value(note.trim()), remindAt: Value(remindAt == null ? null : toEpochMs(remindAt))),
    );
  }

  Future<void> deleteDebt(int id) => (db.delete(db.debts)..where((d) => d.id.equals(id))).go();

  /// Catat pengembalian (sebagian atau penuh). Kas ikut berubah: membayar utang = pengeluaran,
  /// menerima pengembalian piutang = pemasukan. Tidak boleh melebihi sisa; mata uang harus sama.
  Future<int> addPayment({
    required int debtId,
    required Money money,
    String note = '',
    DateTime? paidAt,
    DateTime? now,
  }) => db.transaction(() async {
    final debt = await (db.select(db.debts)..where((d) => d.id.equals(debtId))).getSingleOrNull();
    if (debt == null) throw const DebtException(DebtError.notFound);
    if (money.currency.code != debt.currencyCode) {
      throw const DebtException(DebtError.currencyMismatch);
    }
    if (money.minor <= 0) throw const DebtException(DebtError.invalidAmount);
    final paidExpr = db.debtPayments.amountMinor.sum();
    final sumRow =
        await (db.selectOnly(db.debtPayments)
              ..addColumns([paidExpr])
              ..where(db.debtPayments.debtId.equals(debtId)))
            .getSingle();
    final paid = sumRow.read(paidExpr) ?? 0;
    if (money.minor > debt.amountMinor - paid) throw const DebtException(DebtError.overpay);
    final at = toEpochMs(paidAt ?? now ?? DateTime.now());
    final pid = await db
        .into(db.debtPayments)
        .insert(
          DebtPaymentsCompanion.insert(debtId: debtId, amountMinor: money.minor, paidAt: at, note: Value(note.trim())),
        );
    final borrowed = debt.direction == DebtDirection.borrowed;
    final name = await _personName(debt.personId);
    final label = note.trim().isNotEmpty
        ? note.trim()
        : (borrowed ? 'Bayar utang ke $name' : 'Terima piutang dari $name');
    await db
        .into(db.transactions)
        .insert(
          TransactionsCompanion.insert(
            type: borrowed ? TxType.expense : TxType.income,
            amountMinor: money.minor,
            currencyCode: money.currency.code,
            categoryId: await _debtCategoryId(
              borrowed ? 'Bayar utang' : 'Terima piutang',
              borrowed ? TxType.expense : TxType.income,
            ),
            note: Value(label),
            occurredAt: at,
            createdAt: at,
            updatedAt: at,
            debtId: Value(debtId),
            debtPaymentId: Value(pid),
          ),
        );
    return pid;
  });

  /// Lunasi sekaligus semua sisa pada satu arah (semua orang, atau satu orang). Tiap catatan mendapat
  /// pengembalian sendiri sehingga kas ikut tercatat dan bisa dibatalkan satu per satu. Semua atau tidak
  /// sama sekali. Mengembalikan jumlah catatan yang dilunasi.
  Future<int> settleAll({required DebtDirection direction, int? personId, DateTime? paidAt, DateTime? now}) =>
      db.transaction(() async {
        final open = [
          for (final r in await allDebtRows())
            if (r.debt.direction == direction && !r.settled && (personId == null || r.person.id == personId)) r,
        ];
        for (final r in open) {
          await addPayment(debtId: r.debt.id, money: r.outstanding, paidAt: paidAt, now: now);
        }
        return open.length;
      });

  Future<void> deletePayment(int id) => (db.delete(db.debtPayments)..where((p) => p.id.equals(id))).go();
}
