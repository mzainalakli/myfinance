import 'package:flutter/material.dart';

import '../../../core/money/calc.dart';
import '../../../core/money/currency.dart';
import '../../../core/money/money.dart';
import '../../../core/theme/tokens.dart';

/// Tombol operator untuk kolom nominal berpapan ketik sistem (yang sering tidak punya × ÷), plus hasilnya.
class CalcBar extends StatelessWidget {
  final TextEditingController controller;
  final Currency currency;
  final NumberStyle style;
  const CalcBar({super.key, required this.controller, required this.currency, required this.style});

  void _insert(String symbol) {
    final v = controller.value;
    final sel = v.selection.isValid ? v.selection : TextSelection.collapsed(offset: v.text.length);
    controller.value = TextEditingValue(
      text: v.text.replaceRange(sel.start, sel.end, symbol),
      selection: TextSelection.collapsed(offset: sel.start + symbol.length),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: Tk.s8,
          children: [
            for (final op in CalcOp.values)
              ActionChip(
                label: Text(op.symbol, style: tt.titleMedium),
                onPressed: () => _insert(op.symbol),
              ),
          ],
        ),
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: controller,
          builder: (_, v, _) {
            if (!looksLikeExpression(v.text)) return const SizedBox.shrink();
            final m = parseAmountExpression(v.text, currency, style: style);
            return Text(
              m == null ? 'Tidak bisa dihitung' : '= ${m.format(style: style)}',
              style: tt.titleSmall?.copyWith(color: m == null ? cs.error : cs.onSurfaceVariant),
            );
          },
        ),
      ],
    );
  }
}
