import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import 'data/debt_models.dart';

/// Satu notifikasi yang akan dijadwalkan. [id] = id orang (satu notifikasi per orang).
class PlannedReminder {
  final int id;
  final DateTime at;
  final String title;
  final String body;
  const PlannedReminder(this.id, this.at, this.title, this.body);
}

/// Pengingat per orang: satu notifikasi untuk setiap orang yang punya catatan belum lunas dan pengingat yang
/// waktunya belum lewat, baik piutang maupun hutang. Waktunya = pengingat paling awal dari catatan orang itu.
/// Nominal sengaja tidak ditampilkan: notifikasi bisa terlihat di layar kunci. Fungsi murni agar bisa dites.
List<PlannedReminder> planReminders(Iterable<DebtRow> rows, DateTime now) {
  final byPerson = <int, List<DebtRow>>{};
  for (final r in rows) {
    final at = r.remindAt;
    if (r.settled || at == null || !at.isAfter(now)) continue;
    byPerson.putIfAbsent(r.person.id, () => []).add(r);
  }
  final out = <PlannedReminder>[];
  for (final e in byPerson.entries) {
    final list = e.value;
    final name = list.first.person.name;
    final at = list.map((r) => r.remindAt!).reduce((a, b) => a.isBefore(b) ? a : b);
    final lent = list.where((r) => r.isLent).length;
    final borrowed = list.length - lent;
    final parts = [if (lent > 0) '$lent piutang', if (borrowed > 0) '$borrowed hutang'];
    out.add(
      PlannedReminder(
        e.key,
        at,
        'Pengingat: $name',
        'Ada ${parts.join(' dan ')} yang belum lunas. Buka MyFinance untuk melihat sisanya.',
      ),
    );
  }
  return out;
}

/// Penjadwal notifikasi. Dipisah dari plugin agar UI dan tes bisa memakai versi palsu.
abstract class ReminderScheduler {
  /// Minta izin notifikasi (Android 13+). Mengembalikan true bila diizinkan.
  Future<bool> requestPermission();

  /// Ganti semua pengingat terjadwal dengan yang dihasilkan dari [rows].
  Future<void> sync(Iterable<DebtRow> rows, {DateTime? now});
}

class LocalReminderScheduler implements ReminderScheduler {
  static const _channelId = 'debt_reminders';
  static const _channelName = 'Pengingat piutang & hutang';
  static const _closeActionId = 'close';
  static const _autoRemoveMs = 24 * 60 * 60 * 1000;

  final FlutterLocalNotificationsPlugin _plugin = FlutterLocalNotificationsPlugin();
  Future<void>? _init;

  Future<void> _ensureInit() => _init ??= () async {
    tzdata.initializeTimeZones();
    await _plugin.initialize(
      settings: const InitializationSettings(android: AndroidInitializationSettings('@mipmap/ic_launcher')),
    );
  }();

  AndroidFlutterLocalNotificationsPlugin? get _android =>
      _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();

  @override
  Future<bool> requestPermission() async {
    await _ensureInit();
    return await _android?.requestNotificationsPermission() ?? false;
  }

  @override
  Future<void> sync(Iterable<DebtRow> rows, {DateTime? now}) async {
    await _ensureInit();
    await _plugin.cancelAll();
    final planned = planReminders(rows, now ?? DateTime.now());
    const details = NotificationDetails(
      android: AndroidNotificationDetails(
        _channelId,
        _channelName,
        importance: Importance.high,
        priority: Priority.high,
        // Tidak ongoing: bisa digeser untuk menghapus. Hilang saat diketuk, dan otomatis hilang setelah 24 jam.
        ongoing: false,
        autoCancel: true,
        timeoutAfter: _autoRemoveMs,
        actions: [AndroidNotificationAction(_closeActionId, 'Tutup', cancelNotification: true)],
      ),
    );
    for (final p in planned) {
      await _plugin.zonedSchedule(
        id: p.id,
        title: p.title,
        body: p.body,
        // Instan absolut dipertahankan; zona waktu lokal tidak diperlukan untuk pengingat sekali.
        scheduledDate: tz.TZDateTime.from(p.at, tz.UTC),
        notificationDetails: details,
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      );
    }
  }
}
