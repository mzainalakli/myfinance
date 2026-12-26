import 'package:drift/drift.dart';

import '../../core/db/database.dart';
import '../../core/money/money.dart';
import '../debts/data/debt_repository.dart';
import '../transactions/data/repository.dart';
import 'ai_models.dart';

/// Simpan usulan yang sudah dikonfirmasi lewat jalur yang sama dengan tombol Catat.
/// Semua atau tidak sama sekali: bila satu gagal, tidak ada yang tersimpan.
Future<void> saveAiDrafts(Repository repo, DebtRepository debts, List<AiDraft> drafts, {DateTime? now}) =>
    repo.db.transaction(() async {
      for (var i = 0; i < drafts.length; i++) {
        final d = drafts[i];
        final problem = d.problem;
        if (problem != null) throw AiException('Catatan ${i + 1}: $problem');
        await _save(repo, debts, d, d.money!, now ?? DateTime.now());
      }
    });

Future<void> _save(Repository repo, DebtRepository debts, AiDraft d, Money money, DateTime now) async {
  final db = repo.db;
  if (d.kind.isCash) {
    final category =
        await (db.select(db.categories)
              ..where((c) => c.name.equals(d.category) & c.type.equalsValue(d.kind.txType) & c.isArchived.not())
              ..limit(1))
            .getSingleOrNull();
    if (category == null) throw AiException('Kategori "${d.category}" tidak ditemukan.');
    await repo.addTransaction(
      type: d.kind.txType,
      money: money,
      categoryId: category.id,
      note: d.note,
      occurredAt: d.date,
      now: now,
    );
    return;
  }

  final key = d.person.trim().toLowerCase();
  final people = await db.select(db.persons).get();
  final found = people.where((p) => p.name.trim().toLowerCase() == key).firstOrNull;

  if (d.kind.isNewDebt) {
    final personId = found?.id ?? await debts.addPerson(d.person, now: now);
    await debts.addDebt(
      personId: personId,
      direction: d.kind == AiKind.lend ? DebtDirection.lent : DebtDirection.borrowed,
      money: money,
      note: d.note,
      remindAt: d.remindAt,
      occurredAt: d.date,
      now: now,
    );
    return;
  }

  // Pembayaran: dibagikan ke catatan terlama lebih dulu.
  final direction = d.kind == AiKind.repay ? DebtDirection.borrowed : DebtDirection.lent;
  final what = d.kind == AiKind.repay ? 'utang ke' : 'piutang dari';
  final open = [
    for (final r in await debts.allDebtRows())
      if (r.person.id == found?.id &&
          r.debt.direction == direction &&
          r.debt.currencyCode == money.currency.code &&
          !r.settled)
        r,
  ]..sort((a, b) => a.debt.createdAt != b.debt.createdAt ? a.debt.createdAt - b.debt.createdAt : a.debt.id - b.debt.id);
  if (open.isEmpty) {
    throw AiException('Tidak ada $what ${d.person} (${money.currency.code}) yang belum lunas.');
  }
  final total = open.fold(0, (s, r) => s + r.outstandingMinor);
  if (money.minor > total) {
    throw AiException('Nominal melebihi sisa $what ${d.person}: ${Money(total, money.currency).format()}.');
  }
  var left = money.minor;
  for (final r in open) {
    if (left == 0) break;
    final pay = left < r.outstandingMinor ? left : r.outstandingMinor;
    await debts.addPayment(
      debtId: r.debt.id,
      money: Money(pay, money.currency),
      note: d.note,
      paidAt: d.date,
      now: now,
    );
    left -= pay;
  }
}
