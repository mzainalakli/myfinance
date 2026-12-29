import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/db/database.dart';
import '../../../core/money/calc.dart';
import '../../../core/money/currencies.dart';
import '../../../core/providers.dart';
import '../../../core/theme/tokens.dart';
import '../../debts/sync.dart';
import '../../debts/ui/calc_bar.dart';
import '../../transactions/ui/common.dart';
import '../../../core/util/format.dart';
import '../ai_models.dart';
import '../ai_saver.dart';
import '../ai_store.dart';

/// Catat dengan bicara: ucapan → teks → usulan AI → diperiksa pengguna → disimpan.
/// Tidak ada yang tersimpan tanpa tombol Simpan.
class AiPage extends ConsumerStatefulWidget {
  const AiPage({super.key});
  @override
  ConsumerState<AiPage> createState() => _AiPageState();
}

class _AiPageState extends ConsumerState<AiPage> {
  final _text = TextEditingController();
  List<AiDraft> _drafts = [];
  // Kunci kartu: agar isian tidak tertukar saat satu kartu dihapus.
  List<Key> _keys = [];
  bool _listening = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _toggleMic() async {
    final speech = ref.read(speechProvider);
    if (_listening) {
      await speech.stop();
      if (mounted) setState(() => _listening = false);
      return;
    }
    setState(() {
      _listening = true;
      _error = null;
      _drafts = [];
      _text.clear();
    });
    var ok = false;
    try {
      ok = await speech.start(
        onText: (t) {
          if (mounted) _text.text = t;
        },
        onDone: () {
          if (!mounted) return;
          setState(() => _listening = false);
          // Selesai bicara langsung diproses; hasilnya tetap harus dikonfirmasi sebelum disimpan.
          if (_text.text.trim().isNotEmpty) _process();
        },
      );
    } catch (_) {
      ok = false;
    }
    if (!ok && mounted) {
      setState(() {
        _listening = false;
        _error = 'Pengenalan suara tidak tersedia atau izin mikrofon ditolak. Kamu tetap bisa mengetik.';
      });
    }
  }

  Future<AiContext> _context() async {
    final repo = ref.read(repoProvider);
    final db = repo.db;
    final categories = await db.select(db.categories).get();
    final persons = await db.select(db.persons).get();
    List<String> names(bool income) => [
      for (final c in categories)
        if (!c.isArchived && (c.type.name == 'income') == income && !kDebtCategoryNames.contains(c.name.toLowerCase()))
          c.name,
    ];
    return AiContext(
      now: DateTime.now(),
      defaultCurrency: ref.read(settingsProvider).defaultCurrency,
      expenseCategories: names(false),
      incomeCategories: names(true),
      persons: [for (final p in persons) p.name],
    );
  }

  Future<void> _process() async {
    final text = _text.text.trim();
    if (text.isEmpty || _busy) return;
    final settings = ref.read(aiSettingsProvider);
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
      _drafts = [];
    });
    try {
      if (_listening) await ref.read(speechProvider).stop();
      final key = await ref.read(keyStoreProvider).read(settings.provider);
      if (key == null || key.isEmpty) throw const AiException('API key belum diisi. Buka Pengaturan AI.');
      final drafts = await ref
          .read(aiClientProvider)
          .extract(
            provider: settings.provider,
            apiKey: key,
            model: settings.model,
            text: text,
            context: await _context(),
          );
      if (!mounted) return;
      setState(() {
        _drafts = drafts;
        _keys = [for (final _ in drafts) UniqueKey()];
        if (drafts.isEmpty) _error = 'Tidak ada transaksi yang dikenali. Coba sebut nominal dan keperluannya.';
      });
    } on AiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'Terjadi kesalahan. Coba lagi.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final count = _drafts.length;
    try {
      await saveAiDrafts(ref.read(repoProvider), ref.read(debtRepoProvider), _drafts);
    } on AiException catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e.message;
        });
      }
      return;
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'Gagal menyimpan. Periksa isian lalu coba lagi.';
        });
      }
      return;
    }
    if (!mounted) return;
    final hasReminder = _drafts.any((d) => d.remindAt != null);
    setState(() {
      _busy = false;
      _drafts = [];
      _text.clear();
    });
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$count catatan disimpan.')));
    if (hasReminder) await ref.read(reminderSchedulerProvider).requestPermission();
    if (mounted) await refreshAfterDebtChange(ref);
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(aiSettingsProvider);
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final off = settings.provider == AiProvider.off;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Catat dengan bicara'),
        actions: [
          IconButton(
            tooltip: 'Pengaturan AI',
            onPressed: () => context.push('/settings/ai'),
            icon: const Icon(Icons.tune),
          ),
        ],
      ),
      body: SafeArea(
        child: ContentWidth(
          child: off
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(Tk.s32),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text('Asisten AI belum diaktifkan.', textAlign: TextAlign.center),
                        const SizedBox(height: Tk.s16),
                        FilledButton(onPressed: () => context.push('/settings/ai'), child: const Text('Aktifkan')),
                      ],
                    ),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.all(Tk.s16),
                  children: [
                    TextField(
                      controller: _text,
                      minLines: 2,
                      maxLines: 5,
                      maxLength: 500,
                      decoration: const InputDecoration(
                        border: OutlineInputBorder(),
                        hintText: 'Contoh: makan siang 25 ribu, pinjamkan Budi 100 ribu',
                      ),
                    ),
                    Row(
                      children: [
                        IconButton.filledTonal(
                          tooltip: _listening ? 'Berhenti' : 'Bicara',
                          onPressed: _busy ? null : _toggleMic,
                          icon: Icon(_listening ? Icons.stop : Icons.mic),
                        ),
                        const SizedBox(width: Tk.s8),
                        Expanded(child: Text(_listening ? 'Mendengarkan…' : '', style: tt.bodySmall)),
                        FilledButton(onPressed: _busy ? null : _process, child: const Text('Proses')),
                      ],
                    ),
                    const SizedBox(height: Tk.s8),
                    Text(
                      'Teks, nama kategori, dan nama orang dikirim ke ${settings.provider.label}. '
                      'Saldo dan riwayat tidak dikirim.',
                      style: tt.bodySmall?.copyWith(color: cs.outline),
                    ),
                    if (_busy) ...[const SizedBox(height: Tk.s16), const LinearProgressIndicator()],
                    if (_error != null) ...[
                      const SizedBox(height: Tk.s16),
                      Text(_error!, style: TextStyle(color: cs.error)),
                    ],
                    for (var i = 0; i < _drafts.length; i++)
                      _DraftCard(
                        key: _keys[i],
                        draft: _drafts[i],
                        onChanged: () => setState(() {}),
                        onRemove: () => setState(() {
                          _drafts.removeAt(i);
                          _keys.removeAt(i);
                        }),
                      ),
                    if (_drafts.isNotEmpty) ...[
                      const SizedBox(height: Tk.s16),
                      FilledButton.icon(
                        onPressed: _busy || _drafts.any((d) => d.problem != null) ? null : _save,
                        icon: const Icon(Icons.check),
                        label: const Text('Simpan'),
                      ),
                    ],
                  ],
                ),
        ),
      ),
    );
  }
}

class _DraftCard extends ConsumerWidget {
  final AiDraft draft;
  final VoidCallback onChanged;
  final VoidCallback onRemove;
  const _DraftCard({super.key, required this.draft, required this.onChanged, required this.onRemove});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = draft;
    final cs = Theme.of(context).colorScheme;
    final categories = [
      for (final c in ref.watch(categoriesByUsageProvider(d.kind.txType)).value ?? const <Category>[])
        if (!kDebtCategoryNames.contains(c.name.toLowerCase())) c.name,
    ];
    final persons = [for (final p in ref.watch(personsProvider).value ?? const <Person>[]) p.name.toLowerCase()];
    final newPerson = !d.kind.isCash && d.person.trim().isNotEmpty && !persons.contains(d.person.trim().toLowerCase());
    const gap = SizedBox(height: Tk.s8);

    return Card(
      margin: const EdgeInsets.only(top: Tk.s16),
      child: Padding(
        padding: const EdgeInsets.all(Tk.s12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: DropdownButton<AiKind>(
                    isExpanded: true,
                    value: d.kind,
                    items: [for (final k in AiKind.values) DropdownMenuItem(value: k, child: Text(k.label))],
                    onChanged: (k) {
                      if (k == null) return;
                      if (k.txType != d.kind.txType || !k.isCash) d.category = '';
                      if (!k.isNewDebt) d.remindAt = null;
                      d.kind = k;
                      onChanged();
                    },
                  ),
                ),
                IconButton(tooltip: 'Buang', onPressed: onRemove, icon: const Icon(Icons.close)),
              ],
            ),
            _AmountField(draft: d, onChanged: onChanged),
            gap,
            if (d.kind.isCash)
              DropdownButtonFormField<String>(
                // Kunci ikut jenis: daftar kategori berbeda untuk Keluar dan Masuk.
                key: ValueKey('${d.kind.name}-${categories.length}'),
                initialValue: categories.contains(d.category) ? d.category : null,
                decoration: const InputDecoration(labelText: 'Kategori'),
                items: [for (final c in categories) DropdownMenuItem(value: c, child: Text(c))],
                onChanged: (v) {
                  d.category = v ?? '';
                  onChanged();
                },
              )
            else
              TextFormField(
                initialValue: d.person,
                decoration: InputDecoration(labelText: 'Orang', helperText: newPerson ? 'Orang baru' : null),
                onChanged: (v) {
                  d.person = v.trim();
                  onChanged();
                },
              ),
            gap,
            TextFormField(
              initialValue: d.note,
              decoration: const InputDecoration(labelText: 'Catatan'),
              onChanged: (v) => d.note = v,
            ),
            gap,
            Wrap(
              spacing: Tk.s8,
              children: [
                ActionChip(
                  avatar: const Icon(Icons.event, size: 18),
                  label: Text(fullDayLabel(d.date)),
                  onPressed: () async {
                    final now = DateTime.now();
                    final picked = await showDatePicker(
                      context: context,
                      initialDate: d.date.isAfter(now) ? now : d.date,
                      firstDate: DateTime(2000),
                      lastDate: now,
                    );
                    if (picked == null) return;
                    d.date = DateTime(picked.year, picked.month, picked.day, 12);
                    onChanged();
                  },
                ),
                if (d.remindAt != null)
                  InputChip(
                    avatar: const Icon(Icons.notifications_outlined, size: 18),
                    label: Text('${fullDayLabel(d.remindAt!)}, ${timeLabel(d.remindAt!)}'),
                    onDeleted: () {
                      d.remindAt = null;
                      onChanged();
                    },
                  ),
              ],
            ),
            if (d.problem != null) ...[gap, Text(d.problem!, style: TextStyle(color: cs.error))],
          ],
        ),
      ),
    );
  }
}

/// Nominal ditulis sesuai gaya angka pengguna dan boleh berupa hitungan; draf menyimpan bentuk polosnya.
class _AmountField extends ConsumerStatefulWidget {
  final AiDraft draft;
  final VoidCallback onChanged;
  const _AmountField({required this.draft, required this.onChanged});
  @override
  ConsumerState<_AmountField> createState() => _AmountFieldState();
}

class _AmountFieldState extends ConsumerState<_AmountField> {
  late final _controller = TextEditingController(
    text:
        widget.draft.money?.formatNumber(style: ref.read(numberStyleProvider), trimZeroDecimals: true) ??
        widget.draft.amount,
  );
  late String _last = _controller.text;

  @override
  void initState() {
    super.initState();
    // Listener (bukan onChanged) agar sisipan dari tombol operator ikut terbaca.
    _controller.addListener(() {
      if (_controller.text == _last) return;
      _last = _controller.text;
      final d = widget.draft;
      final m = parseAmountExpression(_last, currencyByCode(d.currency), style: ref.read(numberStyleProvider));
      d.amount = m?.toPlainString() ?? '';
      widget.onChanged();
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cur = currencyByCode(widget.draft.currency);
    final style = ref.watch(numberStyleProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: _controller,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(labelText: 'Nominal', prefixText: '${cur.symbol} '),
        ),
        CalcBar(controller: _controller, currency: cur, style: style),
      ],
    );
  }
}
