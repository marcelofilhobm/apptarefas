import 'package:apptarefas/core/all_day_window.dart';
import 'package:apptarefas/core/plain_date.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest_10y.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

/// Se estes testes passam, a tarefa cai no dia certo no Google Calendar.
/// E o unico ponto do app onde uma data vira instante, entao e aqui que o bug
/// de "caiu um dia antes" apareceria.
void main() {
  setUpAll(tzdata.initializeTimeZones);

  /// O que o Android exige de um evento com ALL_DAY = 1: DTSTART e DTEND em
  /// meia-noite UTC exata, e o dia representado tem que ser o dia pedido.
  void expectValidAllDayWindow(PlainDate date) {
    final window = allDayWindowFor(date);

    final start =
        DateTime.fromMillisecondsSinceEpoch(window.startUtcMillis, isUtc: true);
    final end =
        DateTime.fromMillisecondsSinceEpoch(window.endUtcMillis, isUtc: true);

    expect(start.hour, 0, reason: 'DTSTART tem que ser meia-noite UTC');
    expect(start.minute, 0);
    expect(start.second, 0);
    expect(start.millisecond, 0);

    expect(end.hour, 0, reason: 'DTEND tem que ser meia-noite UTC');
    expect(end.minute, 0);

    expect(
      start.millisecondsSinceEpoch % Duration.millisecondsPerDay,
      0,
      reason: 'DTSTART tem que cair exatamente numa fronteira de dia UTC',
    );

    expect(PlainDate.fromDateTime(start), date);
    expect(
      window.duration,
      const Duration(hours: 24),
      reason: 'um dia inteiro tem 24h; nao existe dia de 23h ou 25h em UTC',
    );
    expect(AllDayWindow.timeZone, 'UTC');

    // O caminho de volta, que e o usado na conferencia pos-escrita.
    expect(dateFromAllDayStart(window.startUtcMillis), date);
  }

  group('janela de dia inteiro', () {
    test('1 de janeiro', () => expectValidAllDayWindow(const PlainDate(2026, 1, 1)));
    test('31 de dezembro', () => expectValidAllDayWindow(const PlainDate(2026, 12, 31)));

    // Outubro e fevereiro eram justamente os meses em que o horario de verao
    // brasileiro comecava e terminava. Como a janela e sempre UTC, nao ha
    // offset sazonal nenhum e estes dois casos tem que se comportar igual a
    // qualquer outro dia do ano.
    test('outubro', () => expectValidAllDayWindow(const PlainDate(2026, 10, 18)));
    test('fevereiro', () => expectValidAllDayWindow(const PlainDate(2026, 2, 15)));

    test('29 de fevereiro em ano bissexto',
        () => expectValidAllDayWindow(const PlainDate(2028, 2, 29)));

    test('a virada do ano nao escorrega de ano', () {
      final window = allDayWindowFor(const PlainDate(2026, 12, 31));
      expect(dateFromAllDayStart(window.endUtcMillis), const PlainDate(2027, 1, 1));
    });

    test('dias consecutivos encostam sem buraco nem sobreposicao', () {
      final dia18 = allDayWindowFor(const PlainDate(2026, 10, 18));
      final dia19 = allDayWindowFor(const PlainDate(2026, 10, 19));
      expect(dia18.endUtcMillis, dia19.startUtcMillis);
    });
  });

  group('offset de Sao Paulo', () {
    // O Brasil acabou com o horario de verao em 2019. Estes testes travam esse
    // fato: se alguma atualizacao do banco de fusos ressuscitar o DST, eles
    // quebram e a gente fica sabendo em vez de descobrir pelo evento errado.
    tz.Location saoPaulo() => tz.getLocation('America/Sao_Paulo');

    for (final date in [
      const PlainDate(2026, 1, 1),
      const PlainDate(2026, 2, 15),
      const PlainDate(2026, 10, 18),
      const PlainDate(2026, 12, 31),
    ]) {
      test('$date esta em UTC-3', () {
        final local = tz.TZDateTime(saoPaulo(), date.year, date.month, date.day);
        expect(local.timeZoneOffset, const Duration(hours: -3));
      });
    }

    test('o dia civil em Sao Paulo bate com o dia gravado no evento', () {
      // Meia-noite UTC de D, lida no fuso de Sao Paulo, cai as 21h de D-1.
      // Por isso o app nunca deriva a data a partir do horario local: ele le o
      // DTSTART como UTC, que e como o provider guardou.
      const date = PlainDate(2026, 10, 18);
      final window = allDayWindowFor(date);
      final asLocal = tz.TZDateTime.from(
        DateTime.fromMillisecondsSinceEpoch(window.startUtcMillis, isUtc: true),
        saoPaulo(),
      );
      expect(asLocal.day, 17, reason: 'confirma que ler em local erraria o dia');
      expect(dateFromAllDayStart(window.startUtcMillis), date);
    });
  });
}
