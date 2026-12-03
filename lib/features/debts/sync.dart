import 'package:flutter/foundation.dart';

import 'data/debt_repository.dart';
import 'reminders.dart';

/// Susun ulang semua pengingat dari data terbaru. Dipanggil setelah setiap perubahan piutang/hutang
/// dan saat aplikasi dibuka (agar pengingat tetap ada setelah HP dinyalakan ulang atau data diimpor).
/// Kegagalan notifikasi tidak boleh menggagalkan pencatatan, jadi galatnya hanya dicatat.
Future<void> syncDebtReminders(DebtRepository repo, ReminderScheduler scheduler) async {
  try {
    await scheduler.sync(await repo.allDebtRows());
  } catch (e, st) {
    debugPrint('Sinkronisasi pengingat gagal: $e\n$st');
  }
}
