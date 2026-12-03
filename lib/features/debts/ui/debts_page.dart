import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/db/database.dart';
import '../../../core/money/money.dart';
import '../../../core/providers.dart';
import '../../../core/strings.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/util/format.dart';
import '../../transactions/ui/common.dart';
import '../data/debt_models.dart';
import '../data/debt_repository.dart';
import '../sync.dart';
import 'debt_sheets.dart';

/// Daftar orang yang punya piutang/hutang. Ketuk satu orang untuk melihat catatannya.
class DebtsPage extends ConsumerWidget {
  const DebtsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final persons = ref.watch(personsProvider);
    final rows = ref.watch(debtRowsProvider).value ?? const <DebtRow>[];
    final style = ref.watch(numberStyleProvider);
    final hidden = ref.watch(hiddenProvider);
    final tt = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final totals = outstandingByDirection(rows);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Piutang & hutang'),
        actions: [
          IconButton(
            tooltip: 'Tambah orang',
            icon: const Icon(Icons.person_add_alt_1_outlined),
            onPressed: () => showAddPersonDialog(context, ref),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        tooltip: 'Catat piutang atau hutang',
        onPressed: () => showDebtForm(context, ref),
        icon: const Icon(Icons.add),
        label: const Text(S.record),
      ),
      body: persons.when(
        loading: () => const SkeletonList(),
        error: (e, _) => Text('$e'),
        data: (ps) => ContentWidth(
          child: ListView(
            padding: const EdgeInsets.only(bottom: Tk.fabClearance),
            children: [
              Padding(
                padding: const EdgeInsets.all(Tk.s16),
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.all(Tk.s16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Sisa belum lunas', style: tt.labelLarge?.copyWith(color: cs.onSurfaceVariant)),
                        const SizedBox(height: Tk.s8),
                        _TotalsLine(
                          label: 'Piutang (akan diterima)',
                          totals: totals.lent,
                          color: context.incomeColor,
                          style: style,
                          hidden: hidden,
                        ),
                        _TotalsLine(
                          label: 'Hutang (harus dibayar)',
                          totals: totals.borrowed,
                          color: context.expenseColor,
                          style: style,
                          hidden: hidden,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (ps.isEmpty)
                const Padding(
                  padding: EdgeInsets.only(top: Tk.s24),
                  child: EmptyState(
                    icon: Icons.groups_outlined,
                    title: 'Belum ada orang',
                    message: 'Tambahkan orang lewat ikon di pojok kanan atas, lalu catat piutang atau hutangnya.',
                  ),
                )
              else
                for (final p in ps) _PersonTile(person: p, rows: rows.where((r) => r.person.id == p.id).toList()),
            ],
          ),
        ),
      ),
    );
  }
}

class _TotalsLine extends StatelessWidget {
  final String label;
  final List<OutstandingTotal> totals;
  final Color color;
  final NumberStyle style;
  final bool hidden;
  const _TotalsLine({
    required this.label,
    required this.totals,
    required this.color,
    required this.style,
    required this.hidden,
  });

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: Tk.s4),
      child: Row(
        children: [
          Expanded(
            child: Text(label, style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
          ),
          if (totals.isEmpty)
            Text('—', style: tt.bodyMedium)
          else
            Flexible(
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: Tk.s12,
                children: [
                  for (final t in totals)
                    MoneyText(
                      t.money,
                      style: style,
                      hidden: hidden,
                      textStyle: tt.titleSmall?.copyWith(color: color, fontWeight: FontWeight.w700),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _PersonTile extends ConsumerWidget {
  final Person person;
  final List<DebtRow> rows;
  const _PersonTile({required this.person, required this.rows});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final style = ref.watch(numberStyleProvider);
    final hidden = ref.watch(hiddenProvider);
    final cs = Theme.of(context).colorScheme;
    final open = rows.where((r) => !r.settled).length;
    final o = outstandingByDirection(rows);
    final parts = [
      for (final t in o.lent) 'Piutang ${t.money.format(style: style, hidden: hidden)}',
      for (final t in o.borrowed) 'Hutang ${t.money.format(style: style, hidden: hidden)}',
    ];
    return ListTile(
      minTileHeight: 64,
      contentPadding: const EdgeInsets.symmetric(horizontal: Tk.s16),
      leading: CircleAvatar(child: Text(person.name.substring(0, 1).toUpperCase())),
      title: Text(person.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        rows.isEmpty
            ? 'Belum ada catatan'
            : open == 0
            ? 'Semua lunas'
            : parts.join(' · '),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: cs.onSurfaceVariant),
      ),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => context.push('/debts/person/${person.id}'),
    );
  }
}

/// Halaman satu orang: total, daftar catatan, ubah nama, dan hapus orang.
class PersonPage extends ConsumerWidget {
  final int personId;
  const PersonPage({super.key, required this.personId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final persons = ref.watch(personsProvider).value;
    final allRows = ref.watch(debtRowsProvider).value;
    final style = ref.watch(numberStyleProvider);
    final hidden = ref.watch(hiddenProvider);
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;

    Person? person;
    for (final p in persons ?? const <Person>[]) {
      if (p.id == personId) person = p;
    }
    if (persons == null || allRows == null) {
      return const Scaffold(body: SkeletonList());
    }
    if (person == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const EmptyState(icon: Icons.person_off_outlined, title: 'Orang tidak ditemukan'),
      );
    }
    final p = person;
    final rows = allRows.where((r) => r.person.id == p.id).toList();
    final totals = outstandingByDirection(rows);

    return Scaffold(
      appBar: AppBar(
        title: Text(p.name, overflow: TextOverflow.ellipsis),
        actions: [
          PopupMenuButton<String>(
            tooltip: 'Lainnya',
            onSelected: (v) async {
              if (v == 'rename') {
                await showAddPersonDialog(context, ref, person: p);
              } else if (v == 'delete') {
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: Text('Hapus ${p.name}?'),
                    content: const Text('Semua catatan piutang/hutang orang ini ikut dihapus.'),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Batal')),
                      TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Hapus')),
                    ],
                  ),
                );
                if (ok != true) return;
                await ref.read(debtRepoProvider).deletePerson(p.id);
                await refreshAfterDebtChange(ref);
                if (context.mounted) context.pop();
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'rename', child: Text('Ubah nama')),
              PopupMenuItem(value: 'delete', child: Text('Hapus orang')),
            ],
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        tooltip: 'Catat untuk ${p.name}',
        onPressed: () => showDebtForm(context, ref, personId: p.id),
        icon: const Icon(Icons.add),
        label: const Text(S.record),
      ),
      body: ContentWidth(
        child: ListView(
          padding: const EdgeInsets.only(bottom: Tk.fabClearance),
          children: [
            Padding(
              padding: const EdgeInsets.all(Tk.s16),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(Tk.s16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Sisa belum lunas', style: tt.labelLarge?.copyWith(color: cs.onSurfaceVariant)),
                      const SizedBox(height: Tk.s8),
                      if (totals.lent.isEmpty && totals.borrowed.isEmpty)
                        Text('Semua lunas', style: tt.bodyMedium)
                      else ...[
                        _TotalsLine(
                          label: 'Piutang (dia berutang)',
                          totals: totals.lent,
                          color: context.incomeColor,
                          style: style,
                          hidden: hidden,
                        ),
                        _TotalsLine(
                          label: 'Hutang (saya berutang)',
                          totals: totals.borrowed,
                          color: context.expenseColor,
                          style: style,
                          hidden: hidden,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
            if (rows.isEmpty)
              const Padding(
                padding: EdgeInsets.only(top: Tk.s16),
                child: EmptyState(
                  icon: Icons.handshake_outlined,
                  title: 'Belum ada catatan',
                  message: 'Ketuk Catat untuk menambah piutang atau hutang.',
                ),
              )
            else
              for (final r in rows)
                _DebtTile(row: r, style: style, hidden: hidden, onTap: () => showDebtDetail(context, r.debt.id)),
          ],
        ),
      ),
    );
  }
}

class _DebtTile extends StatelessWidget {
  final DebtRow row;
  final NumberStyle style;
  final bool hidden;
  final VoidCallback onTap;
  const _DebtTile({required this.row, required this.style, required this.hidden, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final color = row.isLent ? context.incomeColor : context.expenseColor;
    final remind = row.remindAt;
    final sub = [
      if (row.settled) 'Lunas' else 'Sisa ${row.outstanding.format(style: style, hidden: hidden)}',
      if (remind != null && !row.settled) 'Ingatkan ${shortDayLabel(remind)}',
      if (row.debt.note.isNotEmpty) row.debt.note,
    ].join(' · ');
    return ListTile(
      minTileHeight: 64,
      contentPadding: const EdgeInsets.symmetric(horizontal: Tk.s16),
      onTap: onTap,
      leading: CircleAvatar(
        backgroundColor: color.withValues(alpha: .16),
        child: Icon(row.isLent ? Icons.call_received : Icons.call_made, color: color, size: 20),
      ),
      title: Text(directionLabel(row.debt.direction)),
      subtitle: Text(
        sub,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: cs.onSurfaceVariant),
      ),
      trailing: MoneyText(
        row.money,
        style: style,
        hidden: hidden,
        textStyle: TextStyle(color: color, fontWeight: FontWeight.w700),
      ),
    );
  }
}

/// Tambah atau ubah nama orang. Mengembalikan id orang yang disimpan, atau null bila dibatalkan.
Future<int?> showAddPersonDialog(BuildContext context, WidgetRef ref, {Person? person}) async {
  final controller = TextEditingController(text: person?.name ?? '');
  String? error;
  int? saved;
  await showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => AlertDialog(
        title: Text(person == null ? 'Tambah orang' : 'Ubah nama'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: kPersonNameMax,
          textCapitalization: TextCapitalization.words,
          decoration: InputDecoration(labelText: 'Nama', errorText: error),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text(S.cancel)),
          FilledButton(
            onPressed: () async {
              final repo = ref.read(debtRepoProvider);
              try {
                if (person == null) {
                  saved = await repo.addPerson(controller.text);
                } else {
                  await repo.renamePerson(person.id, controller.text);
                  saved = person.id;
                }
              } on DebtException catch (e) {
                setState(() => error = debtErrorMessage(e.error));
                return;
              }
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text(S.save),
          ),
        ],
      ),
    ),
  );
  controller.dispose();
  return saved;
}
