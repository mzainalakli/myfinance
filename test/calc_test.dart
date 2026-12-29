import 'package:flutter_test/flutter_test.dart';
import 'package:myfinance/core/money/calc.dart';
import 'package:myfinance/core/money/currencies.dart';
import 'package:myfinance/core/money/money.dart';

void main() {
  final idr = currencyByCode('IDR');
  final usd = currencyByCode('USD');

  AmountExpression type(String keys, {int decimals = 0}) {
    var e = AmountExpression.empty(decimals);
    for (final k in keys.split('')) {
      e = switch (k) {
        '+' => e.operator(CalcOp.add),
        '-' => e.operator(CalcOp.subtract),
        '*' => e.operator(CalcOp.multiply),
        '/' => e.operator(CalcOp.divide),
        ',' => e.comma(),
        '<' => e.backspace(),
        _ => e.digits(k),
      };
    }
    return e;
  }

  group('AmountExpression', () {
    test('urutan operasi: kali dan bagi lebih dulu', () {
      expect(type('100+50*2').result, 200);
      expect(type('100-50/2').result, 75);
      expect(type('10*3-5*2').result, 20);
    });

    test('pengali boleh desimal walau mata uang tanpa desimal; dibulatkan sekali di akhir', () {
      expect(type('10000*1,5').result, 15000);
      expect(type('100/3*3').result, 100);
      expect(type('100/3').result, 33);
      expect(type('200/3').result, 67);
    });

    test('mata uang berdesimal', () {
      expect(type('10,5+0,25', decimals: 2).result, 1075);
      expect(type('10/4', decimals: 2).result, 250);
    });

    test('operator di ujung diabaikan, bisa diganti, dan bisa dihapus', () {
      expect(type('500+').result, 500);
      expect(type('500+').display(NumberStyle.id), '500 +');
      expect(type('500+*').display(NumberStyle.id), '500 ×');
      expect(type('500+<').hasOperator, isFalse);
      expect(type('+').isEmpty, isTrue);
    });

    test('hasil negatif atau bagi nol tidak bisa disimpan', () {
      expect(type('10-20').result, isNull);
      expect(type('10-20').isZero, isTrue);
      expect(type('10/0,0').result, isNull);
    });
  });

  group('parseAmountExpression', () {
    int? idrOf(String s) => parseAmountExpression(s, idr)?.minor;

    test('angka biasa tetap seperti semula', () {
      expect(idrOf('25.000'), 25000);
      expect(idrOf('abc'), isNull);
    });

    test('hitungan dengan berbagai tulisan operator', () {
      expect(idrOf('10.000 + 5.000 x 2'), 20000);
      expect(idrOf('100.000 : 4'), 25000);
      expect(idrOf('15.000*3-5.000'), 40000);
      expect(idrOf('10.000+'), 10000);
      expect(parseAmountExpression('1,5+2', usd)?.minor, 350);
    });

    test('tidak valid', () {
      expect(idrOf('10++2'), isNull);
      expect(idrOf('5-10'), isNull);
      expect(idrOf('5/0'), isNull);
    });
  });
}
