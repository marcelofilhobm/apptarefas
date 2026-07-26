/// Uma data de calendario pura: ano, mes, dia. Sem hora, sem fuso, sem instante.
///
/// Existe porque `DateTime` carrega hora e fuso junto, e e exatamente dai que
/// nasce o bug classico de "a tarefa caiu um dia antes/depois" quando ela vira
/// evento de dia inteiro. Aqui a data de vencimento nunca vira instante: ela e
/// so um rotulo de dia, guardado no banco como o texto `yyyy-MM-dd`.
class PlainDate implements Comparable<PlainDate> {
  const PlainDate(this.year, this.month, this.day);

  final int year;
  final int month;
  final int day;

  /// O dia de hoje em [zoneNow], que o app sempre resolve no fuso de Sao Paulo.
  factory PlainDate.fromDateTime(DateTime dt) =>
      PlainDate(dt.year, dt.month, dt.day);

  /// Aceita `yyyy-MM-dd`. Lanca [FormatException] em qualquer outra coisa.
  factory PlainDate.parse(String text) {
    final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(text);
    if (match == null) {
      throw FormatException('Data fora do formato yyyy-MM-dd', text);
    }
    final year = int.parse(match.group(1)!);
    final month = int.parse(match.group(2)!);
    final day = int.parse(match.group(3)!);
    // Rejeita 2026-02-31 e afins: DateTime normaliza em silencio, entao
    // comparamos com o que ele devolveu.
    final normalized = DateTime.utc(year, month, day);
    if (normalized.year != year ||
        normalized.month != month ||
        normalized.day != day) {
      throw FormatException('Data inexistente no calendario', text);
    }
    return PlainDate(year, month, day);
  }

  static PlainDate? tryParse(String? text) {
    if (text == null) return null;
    try {
      return PlainDate.parse(text);
    } on FormatException {
      return null;
    }
  }

  /// `yyyy-MM-dd`. E esta a forma guardada no banco e nos backups.
  @override
  String toString() =>
      '${year.toString().padLeft(4, '0')}-'
      '${month.toString().padLeft(2, '0')}-'
      '${day.toString().padLeft(2, '0')}';

  /// Meia-noite UTC deste dia. E o unico ponto do app que transforma uma data
  /// em instante, e ele existe para falar com o Calendar Provider do Android,
  /// que exige meia-noite UTC em evento de dia inteiro.
  DateTime toUtcMidnight() => DateTime.utc(year, month, day);

  PlainDate addDays(int days) =>
      PlainDate.fromDateTime(toUtcMidnight().add(Duration(days: days)));

  int differenceInDays(PlainDate other) =>
      toUtcMidnight().difference(other.toUtcMidnight()).inDays;

  @override
  int compareTo(PlainDate other) {
    if (year != other.year) return year.compareTo(other.year);
    if (month != other.month) return month.compareTo(other.month);
    return day.compareTo(other.day);
  }

  bool operator <(PlainDate other) => compareTo(other) < 0;
  bool operator >(PlainDate other) => compareTo(other) > 0;
  bool operator <=(PlainDate other) => compareTo(other) <= 0;
  bool operator >=(PlainDate other) => compareTo(other) >= 0;

  @override
  bool operator ==(Object other) =>
      other is PlainDate &&
      other.year == year &&
      other.month == month &&
      other.day == day;

  @override
  int get hashCode => Object.hash(year, month, day);
}
