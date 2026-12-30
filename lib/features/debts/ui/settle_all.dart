import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/db/database.dart';
import '../../../core/providers.dart';
import '../../../core/strings.dart';
import '../../../core/theme/tokens.dart';
import '../../transactions/ui/common.dart';
import '../data/debt_models.dart';
import '../sync.dart';

/// Tombol pelunasan sekaligus untuk [rows] (semua orang, atau satu orang bila [personId] diisi).
/// Hutang dan piutang terpisah karena arah kasnya berlawanan.
class SettleAllButtons extends ConsumerWidget {
  final List<DebtRow> rows;
  final int? personId;
  const SettleAllButtons({super.key, required this.rows, this.personId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final totals = outstandingByDirection(rows);
    if (totals.lent.isEmpty && totals.borrowed.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: Tk.s16),
      child: Wrap(
        spacing: Tk.s8,
        runSpacing: Tk.s8,
        children: [
          if (totals.borrowed.isNotEmpty)
            FilledButton.tonalIcon(
              onPressed: () => _settle(context, ref, DebtDirection.borrowed, totals.borrowed),
              icon: const Icon(Icons.done_all),
              label: const Text('Lunasi semua hutang'),
            ),
          if (totals.lent.isNotEmpty)
            OutlinedButton.icon(
              onPressed: () => _settle(context, ref, DebtDirection.lent, totals.lent),
              icon: const Icon(Icons.done_all),
              label: const Text('Terima semua piutang'),
            ),
        ],
      ),
    );
  }

  Future<void> _settle(
    BuildContext context,
    WidgetRef ref,
    DebtDirection direction,
    List<OutstandingTotal> totals,
  ) async {
    final borrowed = direction == DebtDirection.borrowed;
    final count = rows.where((r) => !r.settled && r.debt.direction == direction).length;
    final messenger = ScaffoldMessenger.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(borrowed ? 'Lunasi semua hutang?' : 'Terima semua piutang?'),
        content: Consumer(
          builder: (ctx, ref, _) {
            final style = ref.watch(numberStyleProvider);
            final hidden = ref.watch(hiddenProvider);
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AmountTitle(borrowed ? 'Total dibayar' : 'Total diterima'),
                for (final t in totals)
                  MoneyText(t.money, style: style, hidden: hidden, textStyle: Theme.of(ctx).textTheme.titleLarge),
                const SizedBox(height: Tk.s8),
                Text(
                  '$count catatan akan ditandai lunas dengan tanggal hari ini, dan kas '
                  '${borrowed ? 'berkurang' : 'bertambah'} sebesar total di atas.',
                ),
              ],
            );
          },
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text(S.cancel)),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Lunasi')),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    final done = await ref.read(debtRepoProvider).settleAll(direction: direction, personId: personId);
    if (!context.mounted) return;
    messenger.showSnackBar(SnackBar(content: Text('$done catatan dilunasi.')));
    await refreshAfterDebtChange(ref);
  }
}
