import 'package:apptarefas/core/plain_date.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('serializacao', () {
    test('vai e volta pelo texto yyyy-MM-dd', () {
      const date = PlainDate(2026, 3, 7);
      expect(date.toString(), '2026-03-07');
      expect(PlainDate.parse('2026-03-07'), date);
    });

    test('recusa formato solto', () {
      expect(() => PlainDate.parse('7/3/2026'), throwsFormatException);
      expect(() => PlainDate.parse('2026-3-7'), throwsFormatException);
      expect(() => PlainDate.parse(''), throwsFormatException);
    });

    test('recusa data que nao existe em vez de normalizar em silencio', () {
      expect(() => PlainDate.parse('2026-02-30'), throwsFormatException);
      expect(() => PlainDate.parse('2026-13-01'), throwsFormatException);
      // 2026 nao e bissexto.
      expect(() => PlainDate.parse('2026-02-29'), throwsFormatException);
      expect(PlainDate.parse('2028-02-29'), const PlainDate(2028, 2, 29));
    });

    test('tryParse devolve nulo em vez de estourar', () {
      expect(PlainDate.tryParse(null), isNull);
      expect(PlainDate.tryParse('nada'), isNull);
      expect(PlainDate.tryParse('2026-03-07'), const PlainDate(2026, 3, 7));
    });
  });

  group('aritmetica', () {
    test('soma dias atravessando mes e ano', () {
      expect(const PlainDate(2026, 1, 31).addDays(1), const PlainDate(2026, 2, 1));
      expect(const PlainDate(2026, 12, 31).addDays(1), const PlainDate(2027, 1, 1));
      expect(const PlainDate(2026, 1, 1).addDays(-1), const PlainDate(2025, 12, 31));
    });

    test('diferenca em dias', () {
      expect(
        const PlainDate(2026, 3, 10).differenceInDays(const PlainDate(2026, 3, 7)),
        3,
      );
      expect(
        const PlainDate(2026, 3, 7).differenceInDays(const PlainDate(2026, 3, 10)),
        -3,
      );
    });

    test('ordena por dia de calendario', () {
      expect(const PlainDate(2026, 3, 7) < const PlainDate(2026, 3, 8), isTrue);
      expect(const PlainDate(2026, 4, 1) > const PlainDate(2026, 3, 31), isTrue);
      expect(const PlainDate(2027, 1, 1) > const PlainDate(2026, 12, 31), isTrue);
      expect(const PlainDate(2026, 3, 7) <= const PlainDate(2026, 3, 7), isTrue);
    });
  });
}
