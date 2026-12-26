import 'dart:math';

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/app_config.dart';
import '../../../core/money/currencies.dart';
import '../../../core/money/money.dart';
import '../../../core/providers.dart';
import '../../../core/strings.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/util/format.dart';
import '../../debts/data/debt_models.dart';
import '../../stats/stats_calculator.dart';
import '../data/summary.dart';
import 'common.dart';
import 'quick_add_sheet.dart';

/// Jumlah bulan terakhir yang ditampilkan di grafik beranda.
const kCompareMonths = 12;

/// Beranda menampilkan keuangan keseluruhan (sepanjang waktu), bukan per bulan.
class HomePage extends ConsumerWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final all = ref.watch(allRowsProvider);
    final recent = ref.watch(recentRowsProvider);
    final tt = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;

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
                  tooltip: 'Catat dengan bicara',
                  onPressed: () => context.push('/voice'),
                  icon: const Icon(Icons.mic_none),
                ),
                IconButton(
                  tooltip: S.settings,
                  onPressed: () => context.push('/settings'),
                  icon: const Icon(Icons.settings_outlined),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(Tk.s16, Tk.s8, Tk.s16, Tk.s8),
              child: all.when(
                data: (r) => const _OverallCard(),
                loading: () => const SizedBox(height: 120, child: Card()),
                error: (e, _) => Text('$e'),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(Tk.s16, Tk.s16, Tk.s16, Tk.s4),
              child: Text('Terbaru', style: tt.labelLarge?.copyWith(color: cs.onSurfaceVariant)),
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
            // Grafik ditaruh di bawah daftar agar daftar terbaru tidak jatuh di bawah FAB.
            const _CompareChart(),
          ],
        ),
      ),
    );
  }
}

/// Kartu keuangan keseluruhan per mata uang: saldo kas, piutang, hutang, dan posisi bersih.
/// Posisi bersih = saldo + piutang - hutang.
class _OverallCard extends ConsumerWidget {
  const _OverallCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final all = ref.watch(allRowsProvider).value ?? const <TxRow>[];
    final debts = ref.watch(debtRowsProvider).value ?? const <DebtRow>[];
    final defaultCode = ref.watch(settingsProvider.select((s) => s.defaultCurrency));
    final style = ref.watch(numberStyleProvider);
    final hidden = ref.watch(hiddenProvider);
    final tt = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;

    final saldo = {for (final t in summarize(all.map((x) => x.tx))) t.currency.code: t.net.minor};
    final outstanding = outstandingByDirection(debts);
    int sumOf(List<OutstandingTotal> list, String code) =>
        list.where((t) => t.currencyCode == code).fold(0, (s, t) => s + t.minor);

    final codes = <String>{
      ...saldo.keys,
      ...outstanding.lent.map((t) => t.currencyCode),
      ...outstanding.borrowed.map((t) => t.currencyCode),
    }.toList();
    // Mata uang default ditaruh pertama, sisanya berurutan kode.
    codes.sort((a, b) => a == defaultCode ? -1 : (b == defaultCode ? 1 : a.compareTo(b)));

    Widget cell(String label, Money value, Color color) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: tt.labelMedium?.copyWith(color: cs.onSurfaceVariant)),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: MoneyText(
              value,
              style: style,
              hidden: hidden,
              textStyle: tt.bodyMedium?.copyWith(color: color, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );

    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(Tk.rMd),
        onTap: () => context.push('/debts'),
        child: Padding(
          padding: const EdgeInsets.all(Tk.s16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text('Keuangan saya', style: tt.labelLarge?.copyWith(color: cs.onSurfaceVariant)),
                  ),
                  // Ketuk kartu membuka Piutang & hutang per orang; ikon ini menandainya.
                  Icon(Icons.chevron_right, size: 20, color: cs.onSurfaceVariant),
                  const HideToggleButton(),
                ],
              ),
              if (codes.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: Tk.s4),
                  child: Text('—', style: tt.headlineSmall),
                ),
              for (var i = 0; i < codes.length; i++) ...[
                if (i > 0) const Divider(height: Tk.s24),
                Builder(
                  builder: (_) {
                    final code = codes[i];
                    final cur = currencyByCode(code);
                    final lent = sumOf(outstanding.lent, code);
                    final borrowed = sumOf(outstanding.borrowed, code);
                    final cash = saldo[code] ?? 0;
                    final net = cash + lent - borrowed;
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (codes.length > 1) Text(code, style: tt.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
                        Text('Saldo kas', style: tt.labelMedium?.copyWith(color: cs.onSurfaceVariant)),
                        const SizedBox(height: 2),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: MoneyText(
                            Money(cash, cur),
                            style: style,
                            hidden: hidden,
                            textStyle: tt.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
                          ),
                        ),
                        const SizedBox(height: Tk.s8),
                        Row(
                          children: [
                            cell('Piutang', Money(lent, cur), context.incomeColor),
                            cell('Hutang', Money(borrowed, cur), context.expenseColor),
                            cell('Posisi bersih', Money(net, cur), cs.onSurface),
                          ],
                        ),
                      ],
                    );
                  },
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Grafik pemasukan vs pengeluaran per bulan (keseluruhan), [kCompareMonths] bulan terakhir yang punya data.
class _CompareChart extends ConsumerWidget {
  const _CompareChart();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rows = ref.watch(allRowsProvider);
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
        final bars = monthlyBars(r, code, maxMonths: kCompareMonths);
        var maxV = 0;
        for (final b in bars) {
          maxV = max(maxV, max(b.incomeMinor, b.expenseMinor));
        }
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
          sub: 'Sepanjang waktu · $kCompareMonths bulan terakhir · ${currency.code}',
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
