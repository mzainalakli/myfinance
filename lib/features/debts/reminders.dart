import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import 'data/debt_models.dart';

/// Satu notifikasi yang akan dijadwalkan.
class PlannedReminder {
  final int id;
  final DateTime at;
  final String title;
  final String body;
  const PlannedReminder(this.id, this.at, this.title, this.body);
}

/// Pengingat yang perlu dijadwalkan: catatan belum lunas, punya waktu pengingat, dan waktunya belum lewat.
/// Fungsi murni agar bisa dites tanpa perangkat.
List<PlannedReminder> planReminders(Iterable<DebtRow> rows, DateTime now) {
  final out = <PlannedReminder>[];
  for (final r in rows) {
    final at = r.remindAt;
    if (r.settled || at == null || !at.isAfter(now)) continue;
    // Nominal sengaja tidak ditampilkan: notifikasi bisa terlihat di layar kunci.
    final title = r.isLent ? 'Tagih piutang: ${r.person.name}' : 'Waktunya bayar hutang: ${r.person.name}';
    const body = 'Buka MyFinance untuk melihat sisanya.';
    out.add(PlannedReminder(r.debt.id, at, title, body));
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
