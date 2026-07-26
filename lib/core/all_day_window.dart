import 'plain_date.dart';

/// A janela de tempo que um evento de dia inteiro ocupa no Calendar Provider
/// do Android, para uma tarefa que vence no dia D.
///
/// ## Por que meia-noite UTC, e nao meia-noite de Sao Paulo
///
/// O `CalendarContract.Events` do Android e explicito: para um evento com
/// `ALL_DAY = 1`, o `DTSTART` tem que cair em meia-noite **UTC** e o
/// `EVENT_TIMEZONE` tem que ser `"UTC"`. Nao e uma preferencia nossa, e o
/// contrato do provider — quando um app grava outra coisa, o provider trunca o
/// instante para a fronteira de dia em UTC, e e assim que o evento escorrega
/// para o dia anterior.
///
/// Escrever meia-noite de `America/Sao_Paulo` (UTC-3) resultaria em 03:00 UTC.
/// Nesse caso especifico o truncamento cai para baixo e ainda acerta o dia, por
/// sorte de o Brasil estar a oeste de Greenwich. Em qualquer fuso a leste (a
/// Europa, por exemplo) a mesma logica erraria o dia. Nao dependemos da sorte:
/// gravamos exatamente o que o contrato pede.
///
/// Consequencia boa: como a janela e sempre UTC, aqui nao ha offset sazonal
/// nenhum para tratar. Nao existe caminho de codigo dependente de horario de
/// verao, nem para o Brasil nem para ninguem.
class AllDayWindow {
  const AllDayWindow({required this.startUtcMillis, required this.endUtcMillis});

  /// Meia-noite UTC do dia D, em millis desde a epoca.
  final int startUtcMillis;

  /// Meia-noite UTC do dia D+1. Exclusivo, como o Android espera: um evento de
  /// um dia so vai de 00:00 de D ate 00:00 do dia seguinte.
  final int endUtcMillis;

  /// O valor literal de `EVENT_TIMEZONE`. Sempre UTC em evento de dia inteiro.
  static const String timeZone = 'UTC';

  Duration get duration =>
      Duration(milliseconds: endUtcMillis - startUtcMillis);

  @override
  bool operator ==(Object other) =>
      other is AllDayWindow &&
      other.startUtcMillis == startUtcMillis &&
      other.endUtcMillis == endUtcMillis;

  @override
  int get hashCode => Object.hash(startUtcMillis, endUtcMillis);

  @override
  String toString() =>
      'AllDayWindow($startUtcMillis..$endUtcMillis, tz=$timeZone)';
}

/// Converte a data de vencimento de uma tarefa na janela do evento espelho.
AllDayWindow allDayWindowFor(PlainDate dueDate) {
  final start = dueDate.toUtcMidnight();
  // Somar 1 dia em UTC e exato: UTC nao tem horario de verao, entao todo dia
  // tem 24 horas e nao existe o caso de 23h ou 25h.
  final end = start.add(const Duration(days: 1));
  return AllDayWindow(
    startUtcMillis: start.millisecondsSinceEpoch,
    endUtcMillis: end.millisecondsSinceEpoch,
  );
}

/// O caminho de volta: dado o `DTSTART` que o provider devolveu, qual dia esse
/// evento representa. Usado na conferencia pos-escrita — depois de criar ou
/// atualizar um evento, relemos ele e passamos o `DTSTART` por aqui para
/// confirmar que o dia bateu com o que a tarefa pedia.
PlainDate dateFromAllDayStart(int startUtcMillis) {
  final utc = DateTime.fromMillisecondsSinceEpoch(startUtcMillis, isUtc: true);
  return PlainDate(utc.year, utc.month, utc.day);
}
