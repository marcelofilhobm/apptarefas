import 'dart:convert';

import '../core/plain_date.dart';
import '../data/database.dart';

/// Uma tarefa como ela aparece no envelope.
class EnvelopeTask {
  const EnvelopeTask({
    required this.id,
    required this.lista,
    required this.titulo,
    this.data,
    this.notas,
  });

  final String id;
  final String lista;
  final String titulo;
  final PlainDate? data;
  final String? notas;

  Map<String, Object?> toJson() => {
        'id': id,
        'lista': lista,
        'titulo': titulo,
        'data': data?.toString(),
        'notas': notas,
      };

  factory EnvelopeTask.fromJson(Map<String, Object?> json) => EnvelopeTask(
        id: json['id']! as String,
        lista: json['lista'] as String? ?? '',
        titulo: json['titulo'] as String? ?? '',
        data: PlainDate.tryParse(json['data'] as String?),
        notas: json['notas'] as String?,
      );

  EnvelopeTask withoutNotes() =>
      EnvelopeTask(id: id, lista: lista, titulo: titulo, data: data);
}

/// O conteudo da descricao do evento-envelope.
///
/// Repare que **nao existe fila de entrada aqui**. O envelope carrega so o
/// estado, e so o app escreve nele. O caminho contrario — o Claude mandando
/// tarefa para o app — passa por eventos `[NOVA]` separados, um por tarefa.
/// Assim nenhum objeto tem dois escritores, e nao existe a corrida em que o
/// app sobrescreve um item que o Claude acabou de gravar e que ainda nao tinha
/// descido para o celular.
class SyncPayload {
  const SyncPayload({
    required this.atualizadoEm,
    required this.tarefas,
    this.truncado = false,
  });

  /// Versao do formato. Se o app achar um numero maior que este, ele nao
  /// escreve nada e avisa — nao adivinha o que nao conhece.
  static const int formatVersion = 1;

  /// Vai dentro do proprio payload para quem le saber como responder, sem
  /// depender de eu explicar o protocolo toda vez.
  static const String comoEnviar =
      'Para criar uma tarefa: crie um evento neste mesmo calendario com o '
      'titulo "[NOVA] <titulo da tarefa>". A data do evento vira a data da '
      'tarefa; use $anchorDateText para tarefa sem data. Opcionalmente ponha '
      'na descricao um JSON {"lista": "...", "notas": "...", "data": '
      '"AAAA-MM-DD" ou null}. O app importa e apaga o evento sozinho. '
      'Nao edite este evento de estado: ele e sobrescrito pelo app.';

  static const String anchorDateText = '2026-01-01';

  /// O dia onde o envelope mora, e tambem o dia que marca "tarefa sem data"
  /// num evento de entrada. Fixo para sempre.
  static PlainDate get anchorDate => PlainDate.parse(anchorDateText);

  static const String envelopeTitle = '[SYNC] Estado';
  static const String inboxTitlePrefix = '[NOVA]';

  /// A descricao de um evento no Google Calendar comporta ~8000 caracteres.
  /// Paramos antes disso para nunca depender do limite exato.
  static const int maxDescriptionChars = 7000;

  final DateTime atualizadoEm;
  final List<EnvelopeTask> tarefas;
  final bool truncado;

  Map<String, Object?> toJson() => {
        'v': formatVersion,
        'atualizadoEm': atualizadoEm.toIso8601String(),
        'comoEnviar': comoEnviar,
        if (truncado) 'truncado': true,
        'tarefas': [for (final t in tarefas) t.toJson()],
      };

  /// Monta o payload a partir das tarefas em aberto do banco.
  ///
  /// Se nao couber no limite, primeiro derruba as **notas** de todas as
  /// tarefas, e so depois comeca a descartar tarefas inteiras, das mais
  /// antigas para as mais novas. Perder uma nota e bem menos grave do que
  /// sumir com a existencia de uma tarefa.
  factory SyncPayload.fromTasks(
    List<Task> tasks,
    Map<String, String> listNamesById, {
    DateTime? now,
  }) {
    List<EnvelopeTask> build(List<Task> source, {required bool notes}) => [
          for (final t in source)
            EnvelopeTask(
              id: t.id,
              lista: listNamesById[t.listId] ?? '',
              titulo: t.title,
              data: t.dueDate,
              notas: notes ? t.notes : null,
            ),
        ];

    final timestamp = now ?? DateTime.now();

    var payload = SyncPayload(
      atualizadoEm: timestamp,
      tarefas: build(tasks, notes: true),
    );
    if (payload.encode().length <= maxDescriptionChars) return payload;

    payload = SyncPayload(
      atualizadoEm: timestamp,
      tarefas: build(tasks, notes: false),
      truncado: true,
    );

    // Ainda nao coube: vai descartando a tarefa mais antiga da lista.
    final kept = [...payload.tarefas];
    while (kept.isNotEmpty &&
        SyncPayload(atualizadoEm: timestamp, tarefas: kept, truncado: true)
                .encode()
                .length >
            maxDescriptionChars) {
      kept.removeLast();
    }
    return SyncPayload(
      atualizadoEm: timestamp,
      tarefas: kept,
      truncado: true,
    );
  }

  String encode() => jsonEncode(toJson());

  /// Le a descricao de um evento. Devolve nulo se nao for um payload valido —
  /// e quem chama **nunca** deve tratar nulo como "estava vazio, pode
  /// sobrescrever".
  static SyncPayload? tryDecode(String? source) {
    if (source == null || source.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(source);
      if (decoded is! Map<String, Object?>) return null;
      final version = (decoded['v'] as num?)?.toInt();
      if (version == null) return null;
      final raw = decoded['tarefas'];
      return SyncPayload(
        atualizadoEm:
            DateTime.tryParse(decoded['atualizadoEm'] as String? ?? '') ??
                DateTime.fromMillisecondsSinceEpoch(0),
        tarefas: raw is List
            ? [
                for (final item in raw)
                  if (item is Map<String, Object?> && item['id'] is String)
                    EnvelopeTask.fromJson(item),
              ]
            : const [],
        truncado: decoded['truncado'] as bool? ?? false,
      );
    } on FormatException {
      return null;
    }
  }

  /// Versao do formato encontrada numa descricao, mesmo que o resto nao faca
  /// sentido para nos. Serve para detectar um payload mais novo que o app.
  static int? versionOf(String? source) {
    if (source == null || source.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(source);
      if (decoded is! Map<String, Object?>) return null;
      return (decoded['v'] as num?)?.toInt();
    } on FormatException {
      return null;
    }
  }
}
