import 'package:intl/intl.dart';

import '../core/app_time.dart';
import '../core/plain_date.dart';

/// Como uma data de vencimento aparece na lista: "Hoje", "Amanha", "Ontem",
/// "ter, 12 ago", e o ano so quando nao e o ano corrente.
String dueDateLabel(PlainDate date) {
  final delta = date.differenceInDays(today());
  return switch (delta) {
    0 => 'Hoje',
    1 => 'Amanha',
    -1 => 'Ontem',
    _ => _formatted(date),
  };
}

String _formatted(PlainDate date) {
  final dt = date.toUtcMidnight();
  final pattern = date.year == today().year ? 'EEE, d MMM' : 'd MMM yyyy';
  return DateFormat(pattern, 'pt_BR').format(dt);
}

/// Data por extenso, para a tela de detalhe.
String fullDateLabel(PlainDate date) =>
    DateFormat("EEEE, d 'de' MMMM 'de' y", 'pt_BR').format(date.toUtcMidnight());

/// A tarefa esta atrasada? Concluida nunca conta como atrasada.
bool isOverdue(PlainDate? date, {required bool done}) =>
    date != null && !done && date < today();
