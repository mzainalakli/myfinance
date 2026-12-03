import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/app_config.dart';
import '../../../core/money/currencies.dart';
import '../../../core/providers.dart';
import '../../../core/strings.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/util/dates.dart';
import '../../../core/util/format.dart';
import '../../debts/data/debt_models.dart';
import '../../stats/stats_calculator.dart';
import '../data/summary.dart';
import 'common.dart';
import 'quick_add_sheet.dart';

/// Jumlah bulan yang dibandingkan di grafik beranda.
const kCompareMonths = 6;

class HomePage extends ConsumerWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final month = ref.watch(homeMonthProvider);
    final rows = ref.watch(homeMonthRowsProvider(month));
    final recent = ref.watch(homeRecentRowsProvider(month));
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;

    return SafeArea(
      bottom: false,
      child: ContentWidth(
        child: ListView(
          padding: const EdgeInsets.only(bottom: Tk.fabClearance),
          children: [
            PageTitle(
              AppConfig.appName,
              actions: [
                IconButton(
                  tooltip: S.settings,
                  onPressed: () => context.push('/settings'),
                  icon: const Icon(Icons.settings_outlined),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(Tk.s16, Tk.s8, Tk.s16, Tk.s8),
              child: rows.when(
                data: (r) =>
                    SummaryCard(header: const _MonthNav(), showEye: true, totals: summarize(r.map((x) => x.tx))),
                loading: () => const SizedBox(height: 120, child: Card()),
                error: (e, _) => Text('$e'),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(Tk.s16, Tk.s16, Tk.s16, Tk.s4),
              child: Text(
                'Terbaru di ${monthLabel(month)}',
                style: tt.labelLarge?.copyWith(color: cs.onSurfaceVariant),
              ),
            ),
            recent.when(
              data: (r) => r.isEmpty
                  ? const Padding(
                      padding: EdgeInsets.only(top: Tk.s32),
                      child: EmptyState(icon: Icons.edit_note, title: S.noRecordsTitle, message: S.noRecordsHome),
                    )
                  : Column(
                      children: [
                        for (final x in r)
                          TxTile(
                            row: x,
                            showDate: true,
                            onTap: () => showQuickAddSheet(context, editing: x),
                          ),
                        // rata kiri, selebar isinya: tidak membentang ke jalur FAB di kanan bawah
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton(
                            onPressed: () => context.go('/history'),
                            style: TextButton.styleFrom(minimumSize: const Size(Tk.touch, Tk.touch)),
                            child: const Text(S.history),
                          ),
                        ),
                      ],
                    ),
              loading: () => const SkeletonList(count: 4),
              error: (e, _) => Text('$e'),
            ),
            // Grafik dan ringkasan piutang ditaruh di bawah daftar agar daftar terbaru tidak jatuh di bawah FAB.
            const _CompareChart(),
            const _DebtsShortcut(),
          ],
        ),
      ),
    );
  }
}

/// Pindah bulan di kartu saldo. Ketuk nama bulan untuk kembali ke bulan ini. Bulan depan tidak bisa dipilih.
class _MonthNav extends ConsumerWidget {
  const _MonthNav();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final month = ref.watch(homeMonthProvider);
    final notifier = ref.read(homeMonthProvider.notifier);
    final current = startOfMonth(DateTime.now());
    final tt = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    return Row(
      children: [
        IconButton(
          tooltip: 'Bulan sebelumnya',
          constraints: const BoxConstraints(minWidth: Tk.touch, minHeight: Tk.touch),
          onPressed: () => notifier.shift(-1),
          icon: const Icon(Icons.chevron_left),
        ),
        Expanded(
          child: InkWell(
            borderRadius: BorderRadius.circular(Tk.rSm),
            onTap: month == current ? null : notifier.reset,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                'Saldo ${monthLabel(month)}',
                maxLines: 1,
                style: tt.labelLarge?.copyWith(color: cs.onSurfaceVariant),
              ),
            ),
          ),
        ),
        IconButton(
          tooltip: 'Bulan berikutnya',
          constraints: const BoxConstraints(minWidth: Tk.touch, minHeight: Tk.touch),
          onPressed: month.isBefore(current) ? () => notifier.shift(1) : null,
          icon: const Icon(Icons.chevron_right),
        ),
      ],
    );
  }
}

/// Grafik pemasukan vs pengeluaran [kCompareMonths] bulan sampai bulan yang dipilih.
class _CompareChart extends ConsumerWidget {
  const _CompareChart();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final month = ref.watch(homeMonthProvider);
    final rows = ref.watch(windowRowsProvider((end: month, count: kCompareMonths)));
    final defaultCode = ref.watch(settingsProvider.select((s) => s.defaultCurrency));
    final hidden = ref.watch(hiddenProvider);
    final tt = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;

    Widget card(Widget child, {String? sub}) => Padding(
      padding: const EdgeInsets.fromLTRB(Tk.s16, Tk.s8, Tk.s16, Tk.s8),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(Tk.s16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Pemasukan vs pengeluaran', style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
              if (sub != null) Text(sub, style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
              const SizedBox(height: Tk.s12),
              child,
            ],
          ),
        ),
      ),
    );

    return rows.when(
      // Placeholder setinggi kartu agar tata letak tidak melompat saat data tiba.
      loading: () => card(const SizedBox(height: 200)),
      error: (e, _) => Text('$e'),
      data: (r) {
        final codes = currenciesIn(r);
        if (codes.isEmpty) {
          return card(
            SizedBox(
              height: 80,
              child: Center(
                child: Text(S.noData, style: TextStyle(color: cs.onSurfaceVariant)),
              ),
            ),
          );
        }
        final code = codes.contains(defaultCode) ? defaultCode : codes.first;
        final currency = currencyByCode(code);
        final bars = windowBars(r, code, month, kCompareMonths);
        final maxV = bars.fold<int>(0, (m, b) => [m, b.incomeMinor, b.expenseMinor].reduce((x, y) => x > y ? x : y));
        double v(int minor) => minor / _pow10(currency.decimals);

        final chart = SizedBox(
          height: 200,
          child: BarChart(
            BarChartData(
              maxY: maxV == 0 ? 1 : v(maxV) * 1.15,
              gridData: FlGridData(
                drawVerticalLine: false,
                getDrawingHorizontalLine: (_) => FlLine(color: cs.outlineVariant, strokeWidth: .5),
              ),
              borderData: FlBorderData(show: false),
              barTouchData: BarTouchData(enabled: false),
              titlesData: FlTitlesData(
                topTitles: const AxisTitles(),
                rightTitles: const AxisTitles(),
                leftTitles: AxisTitles(
                  sideTitles: SideTitles(
                    showTitles: !hidden,
                    reservedSize: hidden ? 0 : 44,
                    getTitlesWidget: (x, m) => x == m.max
                        ? const SizedBox.shrink()
                        : Text(compactNumber(x), style: tt.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
                  ),
                ),
                bottomTitles: AxisTitles(
                  sideTitles: SideTitles(
                    showTitles: true,
                    reservedSize: 28,
                    getTitlesWidget: (x, m) {
                      final i = x.toInt();
                      if (i < 0 || i >= bars.length) {
                        return const SizedBox.shrink();
                      }
                      return Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(
                          shortMonthLabel(bars[i].month),
                          style: tt.labelSmall?.copyWith(color: cs.onSurfaceVariant),
                        ),
                      );
                    },
                  ),
                ),
              ),
              barGroups: [
                for (var i = 0; i < bars.length; i++)
                  BarChartGroupData(
                    x: i,
                    barsSpace: 3,
                    barRods: [
                      BarChartRodData(
                        toY: v(bars[i].incomeMinor),
                        color: context.incomeColor,
                        width: 8,
                        borderRadius: BorderRadius.circular(3),
                      ),
                      BarChartRodData(
                        toY: v(bars[i].expenseMinor),
                        color: context.expenseColor,
                        width: 8,
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        );

        return card(
          Column(
            children: [
              chart,
              const SizedBox(height: Tk.s8),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  _Dot(color: context.incomeColor, label: S.income),
                  const SizedBox(width: Tk.s16),
                  _Dot(color: context.expenseColor, label: S.expense),
                ],
              ),
            ],
          ),
          sub: '$kCompareMonths bulan terakhir · ${currency.code}',
        );
      },
    );
  }
}

double _pow10(int n) {
  var f = 1.0;
  for (var i = 0; i < n; i++) {
    f *= 10;
  }
  return f;
}

class _Dot extends StatelessWidget {
  final Color color;
  final String label;
  const _Dot({required this.color, required this.label});
  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 10,
        height: 10,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      ),
      const SizedBox(width: Tk.s4),
      Text(label, style: Theme.of(context).textTheme.labelMedium),
    ],
  );
}

/// Ringkasan piutang dan hutang yang belum lunas; ketuk untuk membuka halaman per orang.
class _DebtsShortcut extends ConsumerWidget {
  const _DebtsShortcut();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final style = ref.watch(numberStyleProvider);
    final hidden = ref.watch(hiddenProvider);
    final rows = ref.watch(debtRowsProvider);
    final tt = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;

    Widget line(String label, List<OutstandingTotal> totals, Color color) => Padding(
      padding: const EdgeInsets.only(top: Tk.s4),
      child: Row(
        children: [
          Expanded(
            child: Text(label, style: tt.labelMedium?.copyWith(color: cs.onSurfaceVariant)),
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
                      textStyle: tt.bodyMedium?.copyWith(color: color, fontWeight: FontWeight.w700),
                    ),
                ],
              ),
            ),
        ],
      ),
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(Tk.s16, Tk.s8, Tk.s16, Tk.s8),
      child: Card(
        child: InkWell(
          borderRadius: BorderRadius.circular(Tk.rMd),
          onTap: () => context.push('/debts'),
          child: Padding(
            padding: const EdgeInsets.all(Tk.s16),
            child: rows.when(
              loading: () => const SizedBox(height: 96),
              error: (e, _) => Text('$e'),
              data: (r) {
                final o = outstandingByDirection(r);
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text('Piutang & hutang', style: tt.labelLarge?.copyWith(color: cs.onSurfaceVariant)),
                        ),
                        Icon(Icons.chevron_right, color: cs.onSurfaceVariant),
                      ],
                    ),
                    if (r.isEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: Tk.s4),
                        child: Text(
                          'Catat piutang dan hutang per orang, lengkap dengan pengingat.',
                          style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
                        ),
                      )
                    else ...[
                      line('Piutang (akan diterima)', o.lent, context.incomeColor),
                      line('Hutang (harus dibayar)', o.borrowed, context.expenseColor),
                    ],
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
