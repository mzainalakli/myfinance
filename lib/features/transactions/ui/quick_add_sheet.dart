import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/db/database.dart';
import '../../../core/money/calc.dart';
import '../../../core/money/currencies.dart';
import '../../../core/money/money.dart';
import '../../../core/providers.dart';
import '../../../core/strings.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/util/category_style.dart';
import '../../../core/util/dates.dart';
import '../../debts/data/debt_models.dart';
import '../../debts/data/debt_repository.dart';
import '../../debts/sync.dart';

import '../../debts/ui/debt_sheets.dart';
import '../../debts/ui/debts_page.dart';
import '../../scan_faktur/faktur_parser.dart';
import '../../scan_faktur/scan_page.dart';
import '../../widget/widget_service.dart';
import '../data/repository.dart';
import '../data/summary.dart';
import 'common.dart';
import 'numpad.dart';
import 'pickers.dart';

/// Buka sheet pencatatan di aplikasi utama.
Future<void> showQuickAddSheet(BuildContext context, {TxType? type, TxRow? editing}) {
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    constraints: const BoxConstraints(maxWidth: 560),
    builder: (ctx) => QuickAddSheet(
      initialType: type,
      editing: editing,
      allowScan: editing == null, // kamera hanya di aplikasi utama, bukan di popup widget
      onDone: () => Navigator.of(ctx).pop(),
    ),
  );
}

/// Operasi utang/piutang yang bisa dicatat dari sheet ini. Kasnya ikut tercatat otomatis lewat [DebtRepository].
enum _DebtOp { lend, borrow, repayBorrowed, repayLent }

const _linkedMessage = 'Catatan ini dikelola dari Piutang & hutang.';

/// Sheet pencatatan: Keluar/Masuk, kategori, catatan, nominal + mata uang, numpad, Simpan.
/// Dipakai bersama oleh aplikasi utama dan popup widget.
class QuickAddSheet extends ConsumerStatefulWidget {
  final TxType? initialType;
  final TxRow? editing;
  final VoidCallback onDone;

  /// Tampilkan tombol "Scan faktur" (hanya aplikasi utama, pencatatan baru, jenis Keluar).
  final bool allowScan;

  /// Pengganti layar scan untuk pengujian (bawaan: [ScanPage] dengan kamera).
  final Future<ScanOutcome?> Function(BuildContext context)? scanOverride;
  const QuickAddSheet({
    super.key,
    this.initialType,
    this.editing,
    required this.onDone,
    this.allowScan = false,
    this.scanOverride,
  });

  @override
  ConsumerState<QuickAddSheet> createState() => _QuickAddSheetState();
}

class _QuickAddSheetState extends ConsumerState<QuickAddSheet> {
  late TxType type;
  int? categoryId;
  late AmountExpression input;
  late String currencyCode;
  late DateTime date;
  final note = TextEditingController();
  final noteFocus = FocusNode();
  bool saving = false;

  /// Faktur hasil scan yang melekat pada catatan ini (nomor disimpan bersama transaksi).
  FakturData? invoice;

  /// Penjual belum dikenal: kategori sengaja kosong dan disorot sampai pengguna memilih.
  bool awaitingCategory = false;

  /// Operasi utang/piutang yang dipilih (null = transaksi biasa).
  _DebtOp? debtOp;
  int? personId;

  /// Pinjaman yang dibayar (untuk Bayar utang / Terima pengembalian).
  int? debtId;

  /// Pengingat untuk pinjaman baru (opsional).
  DateTime? remindAt;

  bool get _isLoan => debtOp == _DebtOp.lend || debtOp == _DebtOp.borrow;
  bool get _isRepay => debtOp == _DebtOp.repayBorrowed || debtOp == _DebtOp.repayLent;

  static TxType _typeOf(_DebtOp op) =>
      op == _DebtOp.lend || op == _DebtOp.repayBorrowed ? TxType.expense : TxType.income;

  static String _debtOpLabel(_DebtOp op) => switch (op) {
    _DebtOp.lend => 'Beri pinjaman',
    _DebtOp.borrow => 'Pinjam (utang)',
    _DebtOp.repayBorrowed => 'Bayar utang',
    _DebtOp.repayLent => 'Terima pengembalian',
  };

  static String _fmtDt(DateTime d) =>
      '${d.day}/${d.month}/${d.year} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

  @override
  void initState() {
    super.initState();
    final s = ref.read(settingsProvider);
    final e = widget.editing;
    if (e != null) {
      type = e.tx.type;
      categoryId = e.tx.categoryId;
      currencyCode = e.tx.currencyCode;
      input = AmountExpression.fromMinor(e.tx.amountMinor, currencyByCode(currencyCode).decimals);
      date = fromEpochMs(e.tx.occurredAt);
      note.text = e.tx.note;
    } else {
      type = widget.initialType ?? s.defaultType;
      currencyCode = s.defaultCurrency;
      input = AmountExpression.empty(currencyByCode(currencyCode).decimals);
      date = DateTime.now();
    }
    noteFocus.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    note.dispose();
    noteFocus.dispose();
    super.dispose();
  }

  Future<void> _save(int? effectiveCategory) async {
    if (saving || input.isZero) return;
    if (debtOp != null) return _saveDebt();
    if (effectiveCategory == null) return;
    setState(() => saving = true);
    final repo = ref.read(repoProvider);
    final money = input.toMoney(currencyByCode(currencyCode));
    final e = widget.editing;
    if (e == null) {
      final now = DateTime.now();
      // Tanggal hari ini: pakai jam sekarang agar urutan di dalam hari benar.
      final at = startOfDay(date) == startOfDay(now) ? now : DateTime(date.year, date.month, date.day, 12);
      try {
        await repo.addTransaction(
          type: type,
          money: money,
          categoryId: effectiveCategory,
          note: note.text,
          occurredAt: at,
          invoiceNo: invoice?.nomorFaktur,
          sellerNpwp: invoice?.npwpPenjual,
        );
      } on DuplicateInvoiceException {
        if (mounted) {
          setState(() => saving = false);
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text(S.invoiceDuplicateSave)));
        }
        return;
      }
    } else {
      final old = fromEpochMs(e.tx.occurredAt);
      final keepTime = startOfDay(old) == startOfDay(date);
      try {
        await repo.updateTransaction(
          e.tx.id,
          type: type,
          money: money,
          categoryId: effectiveCategory,
          note: note.text,
          occurredAt: keepTime ? old : DateTime(date.year, date.month, date.day, 12),
        );
      } on LinkedTransactionException {
        if (mounted) {
          setState(() => saving = false);
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text(_linkedMessage)));
        }
        return;
      }
    }
    await WidgetService.refresh(repo, ref.read(settingsProvider));
    HapticFeedback.lightImpact();
    widget.onDone();
  }

  /// Simpan operasi utang/piutang. Kas ikut tercatat oleh [DebtRepository] (pinjam = kas masuk, beri pinjaman = kas keluar).
  Future<void> _saveDebt() async {
    final op = debtOp!;
    setState(() => saving = true);
    final debts = ref.read(debtRepoProvider);
    final money = input.toMoney(currencyByCode(currencyCode));
    final now = DateTime.now();
    final at = startOfDay(date) == startOfDay(now) ? now : DateTime(date.year, date.month, date.day, 12);
    try {
      switch (op) {
        case _DebtOp.lend:
          await debts.addDebt(
            personId: personId!,
            direction: DebtDirection.lent,
            money: money,
            note: note.text,
            remindAt: remindAt,
            occurredAt: at,
            now: now,
          );
        case _DebtOp.borrow:
          await debts.addDebt(
            personId: personId!,
            direction: DebtDirection.borrowed,
            money: money,
            note: note.text,
            remindAt: remindAt,
            occurredAt: at,
            now: now,
          );
        case _DebtOp.repayBorrowed:
        case _DebtOp.repayLent:
          await debts.addPayment(debtId: debtId!, money: money, note: note.text, paidAt: at, now: now);
      }
    } on DebtException catch (e) {
      if (mounted) {
        setState(() => saving = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(debtErrorMessage(e.error))));
      }
      return;
    }
    if (remindAt != null) await ref.read(reminderSchedulerProvider).requestPermission();
    await refreshAfterDebtChange(ref);
    HapticFeedback.lightImpact();
    widget.onDone();
  }

  Future<void> _addPerson() async {
    final id = await showAddPersonDialog(context, ref);
    if (id != null && mounted) {
      setState(() {
        personId = id;
        debtId = null;
      });
    }
  }

  Future<void> _pickRemind() async {
    final t = await pickReminderTime(context, initial: remindAt);
    if (t != null && mounted) setState(() => remindAt = t);
  }

  /// Chip operasi utang sesuai jenis (Keluar/Masuk), ditaruh di ujung daftar kategori. Hanya untuk pencatatan baru.
  List<Widget> _debtChipList() {
    final cs = Theme.of(context).colorScheme;
    final ops = type == TxType.expense
        ? const [_DebtOp.lend, _DebtOp.repayBorrowed]
        : const [_DebtOp.borrow, _DebtOp.repayLent];
    return [
      for (final op in ops)
        FilterChip(
          avatar: Icon(Icons.handshake_outlined, size: 18, color: cs.primary),
          label: Text(_debtOpLabel(op)),
          selected: debtOp == op,
          showCheckmark: false,
          visualDensity: VisualDensity.standard,
          onSelected: (sel) => setState(() {
            debtOp = sel ? op : null;
            debtId = null;
            categoryId = null;
            awaitingCategory = false;
            invoice = null;
          }),
        ),
    ];
  }

  /// Panel pilihan orang, pinjaman yang dibayar, dan pengingat; menggantikan daftar kategori saat operasi utang dipilih.
  Widget _debtPanel() {
    final tt = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final style = ref.watch(numberStyleProvider);
    final hidden = ref.watch(hiddenProvider);
    final persons = ref.watch(personsProvider).value ?? const <Person>[];
    final rows = ref.watch(debtRowsProvider).value ?? const <DebtRow>[];
    final wantLent = debtOp == _DebtOp.repayLent;
    final open = [
      for (final r in rows)
        if (r.person.id == personId && r.isLent == wantLent && !r.settled) r,
    ];

    Widget label(String t) => Padding(
      padding: const EdgeInsets.only(top: Tk.s8, bottom: Tk.s4),
      child: Text(t, style: tt.labelMedium?.copyWith(color: cs.onSurfaceVariant)),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        label('Dengan siapa?'),
        Wrap(
          spacing: Tk.s8,
          runSpacing: Tk.s8,
          children: [
            for (final p in persons)
              ChoiceChip(
                label: Text(p.name),
                selected: p.id == personId,
                showCheckmark: false,
                onSelected: (_) => setState(() {
                  personId = p.id;
                  debtId = null;
                }),
              ),
            ActionChip(
              avatar: const Icon(Icons.person_add_alt_1, size: 18),
              label: const Text('Orang baru'),
              onPressed: _addPerson,
            ),
          ],
        ),
        if (_isRepay && personId != null) ...[
          label('Pinjaman yang dibayar'),
          if (open.isEmpty)
            Text(
              'Belum ada catatan yang belum lunas untuk orang ini.',
              style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
            )
          else
            Wrap(
              spacing: Tk.s8,
              runSpacing: Tk.s8,
              children: [
                for (final r in open)
                  ChoiceChip(
                    label: MoneyText(r.outstanding, style: style, hidden: hidden, textStyle: tt.labelLarge),
                    selected: r.debt.id == debtId,
                    showCheckmark: false,
                    onSelected: (_) => setState(() {
                      debtId = r.debt.id;
                      currencyCode = r.debt.currencyCode;
                      input = input.withDecimals(currencyByCode(r.debt.currencyCode).decimals);
                    }),
                  ),
              ],
            ),
        ],
        if (_isLoan) ...[
          label('Ingatkan bayar (opsional)'),
          Row(
            children: [
              TextButton.icon(
                icon: const Icon(Icons.alarm),
                label: Text(remindAt == null ? 'Tambah pengingat' : _fmtDt(remindAt!)),
                onPressed: _pickRemind,
              ),
              if (remindAt != null)
                IconButton(
                  tooltip: 'Hapus pengingat',
                  onPressed: () => setState(() => remindAt = null),
                  icon: const Icon(Icons.close),
                ),
            ],
          ),
        ],
      ],
    );
  }

  Future<void> _scan() async {
    final nav = Navigator.of(context, rootNavigator: true);
    final out =
        await (widget.scanOverride?.call(context) ??
            nav.push<ScanOutcome>(MaterialPageRoute(fullscreenDialog: true, builder: (_) => const ScanPage())));
    if (!mounted || out == null) return;
    switch (out) {
      case ScanExisting e:
        // faktur sudah tercatat: tutup sheet ini, buka catatan yang ada
        widget.onDone();
        if (nav.mounted) showQuickAddSheet(nav.context, editing: e.row);
      case ScanNew n:
        await _applyInvoice(n.data);
    }
  }

  /// Isi form dari faktur: Keluar, TWD, total, tanggal, kategori/catatan dari ingatan penjual.
  Future<void> _applyInvoice(FakturData d) async {
    final repo = ref.read(repoProvider);
    final twd = currencyByCode('TWD');
    var minor = d.totalNt;
    for (var i = 0; i < twd.decimals; i++) {
      minor *= 10; // desimal dari tabel ISO 4217, tidak di-hardcode
    }
    if (minor > Money.maxMinor) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text(S.invoiceTooBig)));
      return;
    }
    final cat = await repo.rememberedCategory(d.npwpPenjual);
    final seller = await repo.sellerFor(d.npwpPenjual);
    if (!mounted) return;
    final name = (seller?.name?.isNotEmpty ?? false)
        ? seller!.name!
        : (d.daftarBarang.isNotEmpty ? d.daftarBarang.first.nama : '');
    setState(() {
      invoice = d;
      type = TxType.expense;
      currencyCode = twd.code;
      input = AmountExpression.fromMinor(minor, twd.decimals);
      date = d.tanggal;
      categoryId = cat?.id;
      awaitingCategory = cat == null;
      note.text = name;
    });
  }

  Future<void> _pickDate() async {
    final last = addDays(DateTime.now(), 1);
    final d = await showDatePicker(
      context: context,
      initialDate: date.isAfter(last) ? last : date,
      firstDate: DateTime(2000),
      lastDate: last,
    );
    if (d != null) setState(() => date = d);
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final kb = mq.viewInsets.bottom;
    final keyboard = kb > 0 || noteFocus.hasFocus;
    final style = ref.watch(numberStyleProvider);
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final cur = currencyByCode(currencyCode);
    final accent = type == TxType.income ? context.incomeColor : context.expenseColor;

    var cats = ref.watch(categoriesByUsageProvider(type)).value ?? const <Category>[];
    final e = widget.editing;
    if (e != null && e.tx.type == type && !cats.any((c) => c.id == e.category.id)) {
      cats = [e.category, ...cats]; // kategori terarsip tetap tampil saat mengubah
    }
    final effective = awaitingCategory
        ? null
        : (cats.any((c) => c.id == categoryId) ? categoryId : (cats.isEmpty ? null : cats.first.id));
    final debtReady = personId != null && (!_isRepay || debtId != null);
    final canSave = !input.isZero && !saving && (debtOp != null ? debtReady : effective != null);

    final avail = mq.size.height - mq.padding.top - kb - 8;
    final height = math.min(avail, 720.0);
    final bottomSafe = kb > 0 ? 0.0 : mq.viewPadding.bottom;

    final header = Padding(
      padding: const EdgeInsets.fromLTRB(Tk.s16, 0, Tk.s16, Tk.s8),
      child: SegmentedButton<TxType>(
        showSelectedIcon: false,
        style: SegmentedButton.styleFrom(minimumSize: const Size.fromHeight(44)),
        segments: const [
          ButtonSegment(value: TxType.expense, label: Text(S.expense)),
          ButtonSegment(value: TxType.income, label: Text(S.income)),
        ],
        selected: {type},
        onSelectionChanged: (s) => setState(() {
          type = s.first;
          categoryId = null;
          if (debtOp != null && _typeOf(debtOp!) != type) {
            debtOp = null; // operasi utang mengikuti jenis Keluar/Masuk
            debtId = null;
          }
          if (type == TxType.income) {
            invoice = null; // faktur hanya untuk pengeluaran
            awaitingCategory = false;
          }
        }),
      ),
    );

    final categoryGrid = Flexible(
      child: Container(
        key: const ValueKey('category-area'),
        margin: const EdgeInsets.symmetric(horizontal: Tk.s8),
        decoration: awaitingCategory
            ? BoxDecoration(
                border: Border.all(color: cs.primary, width: 2),
                borderRadius: BorderRadius.circular(Tk.rMd),
              )
            : null,
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: Tk.s16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Align(
                alignment: Alignment.topLeft,
                child: Wrap(
                  spacing: Tk.s8,
                  runSpacing: Tk.s8,
                  children: [
                    if (debtOp == null)
                      for (final c in cats)
                        ChoiceChip(
                          avatar: Icon(iconFor(c.icon), size: 18, color: Color(c.color)),
                          label: Text(c.name),
                          selected: c.id == effective,
                          showCheckmark: false,
                          visualDensity: VisualDensity.standard,
                          onSelected: (_) => setState(() {
                            categoryId = c.id;
                            awaitingCategory = false;
                          }),
                        ),
                    if (widget.editing == null) ..._debtChipList(),
                  ],
                ),
              ),
              if (debtOp != null) _debtPanel(),
            ],
          ),
        ),
      ),
    );

    final invoiceRow = invoice == null
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.fromLTRB(Tk.s16, 0, Tk.s16, Tk.s4),
            child: Align(
              alignment: Alignment.centerLeft,
              child: InputChip(
                avatar: const Icon(Icons.receipt_long, size: 18),
                label: Text(
                  awaitingCategory
                      ? '${S.invoiceChip} ${invoice!.nomorFaktur} · ${S.pickCategory}'
                      : '${S.invoiceChip} ${invoice!.nomorFaktur}',
                ),
                onDeleted: () => setState(() {
                  invoice = null;
                  awaitingCategory = false;
                }),
              ),
            ),
          );

    final noteRow = Padding(
      padding: const EdgeInsets.fromLTRB(Tk.s16, Tk.s8, Tk.s8, 0),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: note,
              focusNode: noteFocus,
              maxLines: 1,
              maxLength: 120,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => noteFocus.unfocus(),
              onTapOutside: (_) => noteFocus.unfocus(),
              decoration: InputDecoration(
                hintText: S.note,
                counterText: '',
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(horizontal: Tk.s12, vertical: 14),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(Tk.rMd)),
              ),
            ),
          ),
          IconButton(
            tooltip: S.date,
            onPressed: _pickDate,
            icon: Badge(
              isLabelVisible: startOfDay(date) != startOfDay(DateTime.now()),
              smallSize: 8,
              child: const Icon(Icons.event),
            ),
            constraints: const BoxConstraints(minWidth: Tk.touch, minHeight: Tk.touch),
          ),
        ],
      ),
    );

    final amountRow = Padding(
      padding: const EdgeInsets.fromLTRB(Tk.s16, Tk.s8, Tk.s16, Tk.s4),
      child: Row(
        children: [
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    input.display(style),
                    style: tt.displaySmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: input.isEmpty ? cs.outline : accent,
                    ),
                  ),
                ),
                // Hasil hitungan: inilah nominal yang disimpan.
                if (input.hasOperator)
                  Text(
                    input.result == null ? 'Tidak bisa dihitung' : '= ${input.toMoney(cur).format(style: style)}',
                    style: tt.titleMedium?.copyWith(color: input.result == null ? cs.error : cs.onSurfaceVariant),
                  ),
              ],
            ),
          ),
          const SizedBox(width: Tk.s8),
          if (widget.allowScan && type == TxType.expense && widget.editing == null)
            IconButton(
              tooltip: S.scanInvoice,
              onPressed: _scan,
              icon: const Icon(Icons.qr_code_scanner),
              constraints: const BoxConstraints(minWidth: Tk.touch, minHeight: Tk.touch),
            ),
          ActionChip(
            label: Text('${cur.symbol} · ${cur.code}'),
            onPressed: () async {
              final used = ref.read(usedCurrenciesProvider).value ?? const <String>[];
              final c = await showCurrencyPicker(
                context,
                selected: currencyCode,
                pinned: [ref.read(settingsProvider).defaultCurrency, ...used],
              );
              if (c != null) {
                setState(() {
                  currencyCode = c.code;
                  input = input.withDecimals(c.decimals);
                });
              }
            },
          ),
        ],
      ),
    );

    final saveButton = Padding(
      padding: const EdgeInsets.fromLTRB(Tk.s16, Tk.s4, Tk.s16, Tk.s8),
      child: FilledButton(
        onPressed: keyboard ? () => noteFocus.unfocus() : (canSave ? () => _save(effective) : null),
        style: FilledButton.styleFrom(
          backgroundColor: keyboard ? null : accent,
          minimumSize: const Size.fromHeight(52),
        ),
        child: Text(keyboard ? S.done : S.save),
      ),
    );

    return Padding(
      padding: EdgeInsets.only(bottom: kb),
      child: SizedBox(
        height: height,
        child: Column(
          children: [
            header,
            invoiceRow,
            categoryGrid,
            noteRow,
            if (!keyboard) amountRow,
            saveButton,
            if (!keyboard)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: Tk.s12),
                child: Numpad(
                  showComma: input.canComma,
                  onDigits: (d) => setState(() => input = input.digits(d)),
                  onOperator: (op) => setState(() => input = input.operator(op)),
                  onComma: () => setState(() => input = input.comma()),
                  onDelete: () => setState(() => input = input.backspace()),
                  onClear: () => setState(() => input = input.clear()),
                ),
              ),
            SizedBox(height: bottomSafe + Tk.s8),
          ],
        ),
      ),
    );
  }
}
