import 'amount_input.dart';
import 'currency.dart';
import 'money.dart';

/// Aritmatika nominal: + − × ÷ dengan urutan operasi biasa (× ÷ lebih dulu).
/// Dihitung sebagai pecahan BigInt (tanpa double), dibulatkan sekali di akhir.
enum CalcOp {
  add('+'),
  subtract('−'),
  multiply('×'),
  divide('÷');

  final String symbol;
  const CalcOp(this.symbol);

  /// Angka setelah × dan ÷ adalah pengali/pembagi, bukan uang.
  bool get isFactor => this == multiply || this == divide;
}

/// Desimal maksimum untuk pengali/pembagi (mis. × 1,5).
const int kFactorDecimals = 3;

typedef _Rational = ({BigInt n, BigInt d});

/// [terms] satu lebih banyak dari [ops]. Tiap suku: (angka bulat tanpa pemisah, jumlah desimal).
/// Null bila membagi nol, hasilnya negatif, atau di luar batas.
int? _evaluate(List<(BigInt, int)> terms, List<CalcOp> ops, int decimals) {
  _Rational of((BigInt, int) t) => (n: t.$1, d: BigInt.from(10).pow(t.$2));

  var total = (n: BigInt.zero, d: BigInt.one);
  var sign = BigInt.one;
  var product = of(terms.first);
  void flush() => total = (n: total.n * product.d + sign * product.n * total.d, d: total.d * product.d);

  for (var i = 0; i < ops.length; i++) {
    final next = of(terms[i + 1]);
    switch (ops[i]) {
      case CalcOp.multiply:
        product = (n: product.n * next.n, d: product.d * next.d);
      case CalcOp.divide:
        if (next.n == BigInt.zero) return null;
        product = (n: product.n * next.d, d: product.d * next.n);
      case CalcOp.add:
      case CalcOp.subtract:
        flush();
        sign = ops[i] == CalcOp.add ? BigInt.one : -BigInt.one;
        product = next;
    }
  }
  flush();
  if (total.n.isNegative) return null;
  final scaled = total.n * BigInt.from(10).pow(decimals);
  final rounded = (scaled * BigInt.two + total.d) ~/ (total.d * BigInt.two);
  return rounded > BigInt.from(Money.maxMinor) ? null : rounded.toInt();
}

/// Isian numpad berupa hitungan, mis. `25.000 + 5.000 × 2`. Tidak bisa diubah (seperti [AmountInput]).
class AmountExpression {
  /// Desimal mata uang.
  final int decimals;
  final List<AmountInput> terms;
  final List<CalcOp> ops;
  const AmountExpression._(this.decimals, this.terms, this.ops);

  AmountExpression.empty(int decimals) : this._(decimals, [AmountInput.empty(decimals)], const []);

  AmountExpression.fromMinor(int minor, int decimals)
    : this._(decimals, [AmountInput.fromMinor(minor, decimals)], const []);

  AmountInput get _last => terms.last;
  bool get hasOperator => ops.isNotEmpty;
  bool get isEmpty => !hasOperator && _last.isEmpty;

  /// Koma tersedia untuk mata uang berdesimal, atau saat mengetik pengali/pembagi.
  bool get canComma => _last.canComma;

  AmountExpression _withLast(AmountInput v) =>
      identical(v, _last) ? this : AmountExpression._(decimals, [...terms.take(terms.length - 1), v], ops);

  AmountExpression digits(String ds) => _withLast(_last.digits(ds));
  AmountExpression comma() => _withLast(_last.comma());
  AmountExpression clear() => AmountExpression.empty(decimals);

  AmountExpression operator(CalcOp op) {
    final empty = AmountInput.empty(op.isFactor ? kFactorDecimals : decimals);
    if (_last.isEmpty) {
      // Belum ada angka setelah operator sebelumnya: ganti operatornya. Di awal: abaikan.
      if (!hasOperator) return this;
      return AmountExpression._(decimals, [...terms.take(terms.length - 1), empty], [...ops.take(ops.length - 1), op]);
    }
    return AmountExpression._(decimals, [...terms, empty], [...ops, op]);
  }

  /// Hapus satu karakter; bila angka terakhir sudah kosong, hapus operatornya.
  AmountExpression backspace() {
    if (_last.isEmpty && hasOperator) {
      return AmountExpression._(decimals, terms.sublist(0, terms.length - 1), ops.sublist(0, ops.length - 1));
    }
    return _withLast(_last.backspace());
  }

  AmountExpression withDecimals(int newDecimals) => AmountExpression._(newDecimals, [
    for (var i = 0; i < terms.length; i++) i > 0 && ops[i - 1].isFactor ? terms[i] : terms[i].withDecimals(newDecimals),
  ], ops);

  /// Hasil dalam satuan terkecil. Operator yang belum diikuti angka diabaikan. Null bila tidak bisa dihitung.
  int? get result {
    final n = hasOperator && _last.isEmpty ? terms.length - 1 : terms.length;
    return _evaluate(
      [for (final t in terms.take(n)) (BigInt.from(t.toMinorUnits()), t.decimals)],
      ops.sublist(0, n - 1),
      decimals,
    );
  }

  bool get isZero => (result ?? 0) == 0;

  Money toMoney(Currency c) => Money(result ?? 0, c);

  String display(NumberStyle style) {
    final b = StringBuffer(terms.first.display(style));
    for (var i = 0; i < ops.length; i++) {
      b.write(' ${ops[i].symbol}');
      if (!terms[i + 1].isEmpty) b.write(' ${terms[i + 1].display(style)}');
    }
    return b.toString();
  }
}

final _operatorPattern = RegExp(r'[+\-−*x×X/÷:]');

/// Apakah teks berisi hitungan (bukan sekadar angka).
bool looksLikeExpression(String text) => text.trim().contains(_operatorPattern);

/// Nominal dari kolom teks: angka biasa atau hitungan (`10.000+5.000*2`). Null bila tidak valid.
Money? parseAmountExpression(String text, Currency currency, {NumberStyle style = NumberStyle.id}) {
  var s = text.trim();
  if (!looksLikeExpression(s)) return Money.parse(s, currency, style: style);
  // Operator di ujung (belum ada angkanya) diabaikan.
  s = s.replaceFirst(RegExp(r'\s*[+\-−*x×X/÷:]$'), '');
  final ops = <CalcOp>[];
  final parts = <String>[];
  var start = 0;
  for (final m in _operatorPattern.allMatches(s)) {
    parts.add(s.substring(start, m.start));
    start = m.end;
    ops.add(switch (m[0]!) {
      '+' => CalcOp.add,
      '-' || '−' => CalcOp.subtract,
      '*' || 'x' || 'X' || '×' => CalcOp.multiply,
      _ => CalcOp.divide,
    });
  }
  parts.add(s.substring(start));

  final terms = <(BigInt, int)>[];
  for (var i = 0; i < parts.length; i++) {
    final factor = i > 0 && ops[i - 1].isFactor;
    final unit = factor ? const Currency('', '', kFactorDecimals, '') : currency;
    final m = Money.parse(parts[i], unit, style: style);
    if (m == null) return null;
    terms.add((BigInt.from(m.minor), unit.decimals));
  }
  final r = _evaluate(terms, ops, currency.decimals);
  return r == null ? null : Money(r, currency);
}
