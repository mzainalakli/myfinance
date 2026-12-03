import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';
import '../widget/widget_service.dart';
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

/// Setelah piutang/hutang atau pengembaliannya berubah: jadwalkan ulang pengingat dan perbarui widget
/// (kas berubah karena pencatatan utang ikut menulis transaksi).
Future<void> refreshAfterDebtChange(WidgetRef ref) async {
  await syncDebtReminders(ref.read(debtRepoProvider), ref.read(reminderSchedulerProvider));
  await WidgetService.refresh(ref.read(repoProvider), ref.read(settingsProvider));
}
