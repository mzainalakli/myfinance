import 'dart:math';

import '../../../core/db/database.dart';
import '../../../core/money/currencies.dart';
import '../../../core/money/money.dart';
import '../../../core/util/dates.dart';

/// Satu catatan piutang/hutang beserta orangnya dan total pengembaliannya.
class DebtRow {
  final Debt debt;
  final Person person;
  final int paidMinor;
  const DebtRow(this.debt, this.person, this.paidMinor);

  bool get isLent => debt.direction == DebtDirection.lent;
  Money get money => Money(debt.amountMinor, currencyByCode(debt.currencyCode));
  int get outstandingMinor => max(0, debt.amountMinor - paidMinor);
  Money get outstanding => Money(outstandingMinor, currencyByCode(debt.currencyCode));
  bool get settled => outstandingMinor == 0;
  DateTime? get remindAt => debt.remindAt == null ? null : fromEpochMs(debt.remindAt!);
}

/// Satu pengembalian (sebagian atau penuh).
class DebtPaymentRow {
  final DebtPayment payment;
  const DebtPaymentRow(this.payment);
  DateTime get paidAt => fromEpochMs(payment.paidAt);
}

/// Total sisa per mata uang untuk satu sisi (piutang atau hutang). Mata uang berbeda tidak pernah dijumlahkan.
class OutstandingTotal {
  final String currencyCode;
  final int minor;
  const OutstandingTotal(this.currencyCode, this.minor);
  Money get money => Money(minor, currencyByCode(currencyCode));
}

/// Jumlah sisa per mata uang, dipisah per arah, dari daftar catatan. Urut kode mata uang.
({List<OutstandingTotal> lent, List<OutstandingTotal> borrowed}) outstandingByDirection(Iterable<DebtRow> rows) {
  final lent = <String, int>{};
  final borrowed = <String, int>{};
  for (final r in rows) {
    if (r.settled) continue;
    final target = r.isLent ? lent : borrowed;
    target[r.debt.currencyCode] = (target[r.debt.currencyCode] ?? 0) + r.outstandingMinor;
  }
  List<OutstandingTotal> toList(Map<String, int> m) {
    final codes = m.keys.toList()..sort();
    return [for (final c in codes) OutstandingTotal(c, m[c]!)];
  }

  return (lent: toList(lent), borrowed: toList(borrowed));
}
