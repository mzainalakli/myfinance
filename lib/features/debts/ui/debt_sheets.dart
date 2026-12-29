import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/db/database.dart';
import '../../../core/money/calc.dart';
import '../../../core/money/currencies.dart';
import '../../../core/money/money.dart';
import '../../../core/providers.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/util/dates.dart';
import '../../../core/util/format.dart';
import '../../transactions/ui/common.dart';
import '../../transactions/ui/pickers.dart';
import '../data/debt_models.dart';
import '../data/debt_repository.dart';
import 'calc_bar.dart';
import '../sync.dart';

String directionLabel(DebtDirection d) => d == DebtDirection.lent ? 'Piutang' : 'Hutang';

String debtErrorMessage(DebtError e) => switch (e) {
  DebtError.emptyName => 'Nama tidak boleh kosong',
  DebtError.nameTooLong => 'Nama terlalu panjang (maks. 40 huruf)',
  DebtError.duplicateName => 'Sudah ada orang dengan nama itu',
  DebtError.invalidAmount => 'Nominal harus lebih dari nol',
  DebtError.currencyMismatch => 'Mata uang harus sama dengan catatan',
  DebtError.overpay => 'Melebihi sisa yang belum dikembalikan',
  DebtError.notFound => 'Data tidak ditemukan',
};

/// Mengambil tanggal dan jam pengingat lewat dua dialog bawaan.
Future<DateTime?> pickReminderTime(BuildContext context, {DateTime? initial}) async {
  final now = DateTime.now();
  final start = initial ?? addDays(now, 1);
  final date = await showDatePicker(
    context: context,
    initialDate: startOfDay(start),
    firstDate: startOfDay(now),
    lastDate: DateTime(now.year + 10),
  );
  if (date == null || !context.mounted) return null;
  final time = await showTimePicker(
    context: context,
    initialTime: TimeOfDay(hour: initial?.hour ?? 9, minute: initial?.minute ?? 0),
  );
  if (time == null) return null;
  return DateTime(date.year, date.month, date.day, time.hour, time.minute);
}

/// Lembar "catat piutang/hutang". [personId] terisi bila dibuka dari halaman seseorang.
Future<void> showDebtForm(BuildContext context, WidgetRef ref, {int? personId}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => _DebtForm(initialPersonId: personId),
  );
}

class _DebtForm extends ConsumerStatefulWidget {
  final int? initialPersonId;
  const _DebtForm({this.initialPersonId});
  @override
  ConsumerState<_DebtForm> createState() => _DebtFormState();
}

class _DebtFormState extends ConsumerState<_DebtForm> {
  DebtDirection _dir = DebtDirection.lent;
  int? _personId;
  late String _currency;
  final _amount = TextEditingController();
  final _note = TextEditingController();
  DateTime? _remindAt;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _personId = widget.initialPersonId;
    _currency = ref.read(settingsProvider).defaultCurrency;
  }

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final cur = currencyByCode(_currency);
    final style = ref.read(numberStyleProvider);
    final money = parseAmountExpression(_amount.text, cur, style: style);
    if (_personId == null) {
      setState(() => _error = 'Pilih orang terlebih dahulu');
      return;
    }
    if (money == null || money.minor <= 0) {
      setState(() => _error = 'Masukkan nominal yang benar');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final repo = ref.read(debtRepoProvider);
    try {
      await repo.addDebt(personId: _personId!, direction: _dir, money: money, note: _note.text, remindAt: _remindAt);
    } on DebtException catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = debtErrorMessage(e.error);
        });
      }
      return;
    }
    if (!mounted) return;
    if (_remindAt != null) {
      await ref.read(reminderSchedulerProvider).requestPermission();
    }
    if (!mounted) return;
    await refreshAfterDebtChange(ref);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final persons = ref.watch(personsProvider).value ?? const <Person>[];
    final used = ref.watch(usedCurrenciesProvider).value ?? const <String>[];
    final tt = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final cur = currencyByCode(_currency);

    return Padding(
      padding: EdgeInsets.fromLTRB(Tk.s16, 0, Tk.s16, Tk.s16 + MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Catat piutang / hutang', style: tt.titleMedium),
            const SizedBox(height: Tk.s12),
            SegmentedButton<DebtDirection>(
              showSelectedIcon: false,
              style: SegmentedButton.styleFrom(minimumSize: const Size.fromHeight(Tk.touch)),
              segments: const [
                ButtonSegment(value: DebtDirection.lent, label: Text('Piutang')),
                ButtonSegment(value: DebtDirection.borrowed, label: Text('Hutang')),
              ],
              selected: {_dir},
              onSelectionChanged: (v) => setState(() => _dir = v.first),
            ),
            Padding(
              padding: const EdgeInsets.only(top: Tk.s4, bottom: Tk.s12),
              child: Text(
                _dir == DebtDirection.lent ? 'Orang ini berutang kepada saya.' : 'Saya berutang kepada orang ini.',
                style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
              ),
            ),
            if (widget.initialPersonId == null)
              persons.isEmpty
                  ? Text(
                      'Tambahkan orang dulu lewat ikon "Tambah orang" di halaman Piutang & hutang.',
                      style: tt.bodyMedium,
                    )
                  : DropdownButtonFormField<int>(
                      initialValue: _personId,
                      decoration: const InputDecoration(labelText: 'Orang'),
                      items: [for (final p in persons) DropdownMenuItem(value: p.id, child: Text(p.name))],
                      onChanged: (v) => setState(() => _personId = v),
                    ),
            const SizedBox(height: Tk.s12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _amount,
                    autofocus: widget.initialPersonId != null,
                    keyboardType: TextInputType.numberWithOptions(decimal: cur.decimals > 0),
                    decoration: const InputDecoration(labelText: 'Nominal'),
                  ),
                ),
                const SizedBox(width: Tk.s8),
                ActionChip(
                  label: Text(_currency),
                  onPressed: () async {
                    final c = await showCurrencyPicker(context, selected: _currency, pinned: used);
                    if (c != null) setState(() => _currency = c.code);
                  },
                ),
              ],
            ),
            CalcBar(controller: _amount, currency: cur, style: ref.watch(numberStyleProvider)),
            const SizedBox(height: Tk.s12),
            TextField(
              controller: _note,
              maxLength: 100,
              decoration: const InputDecoration(labelText: 'Catatan (opsional)'),
            ),
            _ReminderTile(value: _remindAt, onChanged: (d) => setState(() => _remindAt = d)),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: Tk.s8),
                child: Text(_error!, style: TextStyle(color: cs.error)),
              ),
            const SizedBox(height: Tk.s12),
            FilledButton(
              onPressed: _saving ? null : _save,
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(Tk.touch)),
              child: const Text('Simpan'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Baris pengingat: "Tanpa pengingat" atau tanggal + jam, dengan tombol hapus.
class _ReminderTile extends StatelessWidget {
  final DateTime? value;
  final ValueChanged<DateTime?> onChanged;
  const _ReminderTile({required this.value, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      minTileHeight: Tk.touch,
      leading: Icon(Icons.notifications_outlined, color: cs.onSurfaceVariant),
      title: Text(value == null ? 'Tanpa pengingat' : 'Ingatkan ${fullDayLabel(value!)}, ${timeLabel(value!)}'),
      subtitle: const Text('Notifikasi muncul pada waktu yang dipilih'),
      trailing: value == null
          ? null
          : IconButton(tooltip: 'Hapus pengingat', icon: const Icon(Icons.close), onPressed: () => onChanged(null)),
      onTap: () async {
        final d = await pickReminderTime(context, initial: value);
        if (d != null) onChanged(d);
      },
    );
  }
}

/// Lembar pengembalian (sebagian atau penuh) untuk satu catatan.
Future<void> showPaymentForm(BuildContext context, DebtRow row) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => _PaymentForm(row: row),
  );
}

class _PaymentForm extends ConsumerStatefulWidget {
  final DebtRow row;
  const _PaymentForm({required this.row});
  @override
  ConsumerState<_PaymentForm> createState() => _PaymentFormState();
}

class _PaymentFormState extends ConsumerState<_PaymentForm> {
  final _amount = TextEditingController();
  final _note = TextEditingController();
  DateTime _when = DateTime.now();
  String? _error;
  bool _saving = false;

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _save(Money money) async {
    setState(() {
      _saving = true;
      _error = null;
    });
    final repo = ref.read(debtRepoProvider);
    try {
      await repo.addPayment(debtId: widget.row.debt.id, money: money, note: _note.text, paidAt: _when);
    } on DebtException catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = debtErrorMessage(e.error);
        });
      }
      return;
    }
    if (!mounted) return;
    await refreshAfterDebtChange(ref);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final row = widget.row;
    final style = ref.watch(numberStyleProvider);
    final tt = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final cur = row.money.currency;
    final outstanding = row.outstanding;

    return Padding(
      padding: EdgeInsets.fromLTRB(Tk.s16, 0, Tk.s16, Tk.s16 + MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(row.isLent ? 'Catat pengembalian' : 'Catat pembayaran', style: tt.titleMedium),
            Padding(
              padding: const EdgeInsets.only(top: Tk.s4, bottom: Tk.s12),
              child: Text(
                'Sisa: ${outstanding.format(style: style)}',
                style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
              ),
            ),
            TextField(
              controller: _amount,
              autofocus: true,
              keyboardType: TextInputType.numberWithOptions(decimal: cur.decimals > 0),
              decoration: InputDecoration(labelText: 'Nominal (${cur.code})'),
            ),
            CalcBar(controller: _amount, currency: cur, style: style),
            const SizedBox(height: Tk.s8),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => _amount.text = outstanding.formatNumber(style: style, trimZeroDecimals: true),
                child: const Text('Lunasi sisa'),
              ),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              minTileHeight: Tk.touch,
              leading: Icon(Icons.event_outlined, color: cs.onSurfaceVariant),
              title: Text(fullDayLabel(_when)),
              onTap: () async {
                final d = await showDatePicker(
                  context: context,
                  initialDate: _when,
                  firstDate: DateTime(2000),
                  lastDate: DateTime.now(),
                );
                if (d != null) {
                  setState(() => _when = DateTime(d.year, d.month, d.day, _when.hour, _when.minute));
                }
              },
            ),
            TextField(
              controller: _note,
              maxLength: 100,
              decoration: const InputDecoration(labelText: 'Catatan (opsional)'),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: Tk.s8),
                child: Text(_error!, style: TextStyle(color: cs.error)),
              ),
            const SizedBox(height: Tk.s12),
            FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(Tk.touch)),
              onPressed: _saving
                  ? null
                  : () {
                      final m = parseAmountExpression(_amount.text, cur, style: style);
                      if (m == null || m.minor <= 0) {
                        setState(() => _error = 'Masukkan nominal yang benar');
                        return;
                      }
                      _save(m);
                    },
              child: const Text('Simpan'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Detail satu catatan: sisa, pengembalian, pengingat, dan hapus. Data diambil ulang agar selalu terkini.
Future<void> showDebtDetail(BuildContext context, int debtId) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => _DebtDetail(debtId: debtId),
  );
}

class _DebtDetail extends ConsumerWidget {
  final int debtId;
  const _DebtDetail({required this.debtId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rows = ref.watch(debtRowsProvider).value;
    final style = ref.watch(numberStyleProvider);
    final hidden = ref.watch(hiddenProvider);
    final tt = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    DebtRow? row;
    for (final r in rows ?? const <DebtRow>[]) {
      if (r.debt.id == debtId) row = r;
    }
    if (rows == null) return const SizedBox(height: 200);
    if (row == null) {
      return const Padding(padding: EdgeInsets.all(Tk.s24), child: Text('Catatan ini sudah dihapus.'));
    }
    final r = row;
    final payments = ref.watch(debtPaymentsProvider(debtId)).value ?? const <DebtPaymentRow>[];
    final total = r.money.minor;
    final progress = total == 0 ? 0.0 : (total - r.outstandingMinor) / total;

    Future<void> afterChange() => refreshAfterDebtChange(ref);

    return Padding(
      padding: const EdgeInsets.fromLTRB(Tk.s16, 0, Tk.s16, Tk.s16),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('${directionLabel(r.debt.direction)} · ${r.person.name}', style: tt.titleMedium),
            if (r.debt.note.isNotEmpty) Text(r.debt.note, style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
            const SizedBox(height: Tk.s12),
            const Align(alignment: Alignment.centerRight, child: HideToggleButton()),
            Row(
              children: [
                Expanded(child: Text('Total', style: tt.labelMedium)),
                MoneyText(r.money, style: style, hidden: hidden, textStyle: tt.bodyLarge),
              ],
            ),
            Row(
              children: [
                Expanded(child: Text('Sisa', style: tt.labelMedium)),
                MoneyText(
                  r.outstanding,
                  style: style,
                  hidden: hidden,
                  textStyle: tt.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                ),
              ],
            ),
            const SizedBox(height: Tk.s8),
            LinearProgressIndicator(value: progress.clamp(0.0, 1.0).toDouble(), minHeight: 6),
            const SizedBox(height: Tk.s4),
            Text(
              r.settled ? 'Lunas' : '${(progress * 100).round()}% sudah dikembalikan',
              style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              minTileHeight: Tk.touch,
              leading: Icon(Icons.notifications_outlined, color: cs.onSurfaceVariant),
              title: Text(
                r.remindAt == null
                    ? 'Tanpa pengingat'
                    : 'Ingatkan ${fullDayLabel(r.remindAt!)}, ${timeLabel(r.remindAt!)}',
              ),
              trailing: TextButton(
                onPressed: () async {
                  final d = await pickReminderTime(context, initial: r.remindAt);
                  if (d == null) return;
                  await ref.read(reminderSchedulerProvider).requestPermission();
                  await ref.read(debtRepoProvider).updateDebt(r.debt.id, note: r.debt.note, remindAt: d);
                  await afterChange();
                },
                child: Text(r.remindAt == null ? 'Atur' : 'Ubah'),
              ),
            ),
            const Divider(),
            Text('Pengembalian', style: tt.labelLarge),
            if (payments.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: Tk.s8),
                child: Text('Belum ada pengembalian.', style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
              ),
            for (final p in payments)
              ListTile(
                contentPadding: EdgeInsets.zero,
                minTileHeight: Tk.touch,
                title: MoneyText(
                  Money(p.payment.amountMinor, r.money.currency),
                  style: style,
                  hidden: hidden,
                  textStyle: const TextStyle(fontWeight: FontWeight.w600),
                ),
                subtitle: Text([fullDayLabel(p.paidAt), if (p.payment.note.isNotEmpty) p.payment.note].join(' · ')),
                trailing: IconButton(
                  tooltip: 'Hapus pengembalian',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () async {
                    await ref.read(debtRepoProvider).deletePayment(p.payment.id);
                    await afterChange();
                  },
                ),
              ),
            const SizedBox(height: Tk.s12),
            FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(Tk.touch)),
              onPressed: r.settled ? null : () => showPaymentForm(context, r),
              child: Text(r.isLent ? 'Catat pengembalian' : 'Catat pembayaran'),
            ),
            const SizedBox(height: Tk.s8),
            TextButton(
              style: TextButton.styleFrom(foregroundColor: cs.error, minimumSize: const Size.fromHeight(Tk.touch)),
              onPressed: () async {
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: const Text('Hapus catatan ini?'),
                    content: const Text('Catatan beserta semua pengembaliannya akan dihapus.'),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Batal')),
                      TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Hapus')),
                    ],
                  ),
                );
                if (ok != true) return;
                await ref.read(debtRepoProvider).deleteDebt(r.debt.id);
                await afterChange();
                if (context.mounted) Navigator.of(context).pop();
              },
              child: const Text('Hapus catatan'),
            ),
          ],
        ),
      ),
    );
  }
}
