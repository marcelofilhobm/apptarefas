import 'dart:convert';

import '../calendar/calendar_service.dart';
import '../core/plain_date.dart';
import 'envelope.dart';

/// Uma tarefa que o Claude mandou, ainda nao importada.
///
/// Vem de um evento `[NOVA] <titulo>` no calendario de sincronizacao. O evento
/// e do Claude: so ele escreve ali. O app le, cria a tarefa e apaga o evento —
/// apagar e o "recebido".
class InboxDraft {
  const InboxDraft({
    required this.eventId,
    required this.titulo,
    this.lista,
    this.data,
    this.notas,
  });

  final String eventId;
  final String titulo;

  /// Nome da lista desejada. Nulo cai na lista padrao.
  final String? lista;
  final PlainDate? data;
  final String? notas;

  /// Le um evento do calendario de sincronizacao.
  ///
  /// Devolve nulo se o evento nao for de entrada — o envelope de estado e
  /// qualquer coisa que o usuario tenha posto nesse calendario passam batido.
  ///
  /// A data sai do proprio evento, que e o jeito mais natural de o Claude
  /// dizer "para tal dia". O dia-ancora significa "sem data". Um JSON na
  /// descricao pode sobrescrever isso, inclusive com `"data": null`.
  static InboxDraft? tryParse(CalendarEvent event) {
    final title = event.title?.trim() ?? '';
    if (!title.startsWith(SyncPayload.inboxTitlePrefix)) return null;

    final titulo =
        title.substring(SyncPayload.inboxTitlePrefix.length).trim();
    if (titulo.isEmpty) return null;

    // A data do evento vale, a menos que ele esteja parado no dia-ancora, que
    // e a convencao para tarefa sem data.
    final eventDate = event.date;
    PlainDate? data = eventDate == SyncPayload.anchorDate ? null : eventDate;
    String? lista;
    String? notas;

    final extras = _decodeExtras(event.description);
    if (extras != null) {
      if (extras.containsKey('data')) {
        // Presente e explicitamente nulo significa "sem data", e e diferente
        // de ausente, que significa "use a data do evento".
        data = PlainDate.tryParse(extras['data'] as String?);
      }
      lista = (extras['lista'] as String?)?.trim();
      notas = (extras['notas'] as String?)?.trim();
    } else {
      // Descricao que nao e JSON vira nota, em vez de ser descartada.
      final raw = event.description?.trim();
      if (raw != null && raw.isNotEmpty) notas = raw;
    }

    return InboxDraft(
      eventId: event.eventId,
      titulo: titulo,
      lista: (lista?.isEmpty ?? true) ? null : lista,
      data: data,
      notas: (notas?.isEmpty ?? true) ? null : notas,
    );
  }

  static Map<String, Object?>? _decodeExtras(String? description) {
    final source = description?.trim();
    if (source == null || !source.startsWith('{')) return null;
    try {
      final decoded = jsonDecode(source);
      return decoded is Map<String, Object?> ? decoded : null;
    } on FormatException {
      return null;
    }
  }
}
