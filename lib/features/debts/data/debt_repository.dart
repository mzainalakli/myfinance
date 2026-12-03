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

  Future<int> addDebt({
    required int personId,
    required DebtDirection direction,
    required Money money,
    String note = '',
    DateTime? remindAt,
    DateTime? now,
  }) => db.transaction(() async {
    if (money.minor <= 0 || money.minor > Money.maxMinor) {
      throw const DebtException(DebtError.invalidAmount);
    }
    final person = await (db.select(db.persons)..where((p) => p.id.equals(personId))).getSingleOrNull();
    if (person == null) throw const DebtException(DebtError.notFound);
    return db
        .into(db.debts)
        .insert(
          DebtsCompanion.insert(
            personId: personId,
            direction: direction,
            amountMinor: money.minor,
            currencyCode: money.currency.code,
            note: Value(note.trim()),
            createdAt: toEpochMs(now ?? DateTime.now()),
            remindAt: Value(remindAt == null ? null : toEpochMs(remindAt)),
          ),
        );
  });

  /// Ubah catatan dan pengingat. [remindAt] null menghapus pengingat. Nominal, arah, dan orang tidak diubah.
  Future<void> updateDebt(int id, {required String note, DateTime? remindAt}) async {
    await (db.update(db.debts)..where((d) => d.id.equals(id))).write(
      DebtsCompanion(note: Value(note.trim()), remindAt: Value(remindAt == null ? null : toEpochMs(remindAt))),
    );
  }

  Future<void> deleteDebt(int id) => (db.delete(db.debts)..where((d) => d.id.equals(id))).go();

  /// Catat pengembalian. Tidak boleh melebihi sisa, dan mata uangnya harus sama dengan catatan.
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
    if (money.minor > debt.amountMinor - paid) {
      throw const DebtException(DebtError.overpay);
    }
    return db
        .into(db.debtPayments)
        .insert(
          DebtPaymentsCompanion.insert(
            debtId: debtId,
            amountMinor: money.minor,
            paidAt: toEpochMs(paidAt ?? now ?? DateTime.now()),
            note: Value(note.trim()),
          ),
        );
  });

  Future<void> deletePayment(int id) => (db.delete(db.debtPayments)..where((p) => p.id.equals(id))).go();
}
