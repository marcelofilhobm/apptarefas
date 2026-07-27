import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../calendar/calendar_service.dart';
import '../calendar/mirror_service.dart';
import '../core/plain_date.dart';
import '../data/database.dart';
import 'envelope.dart';
import 'inbox_event.dart';

enum SyncStatus {
  /// O toggle esta desligado. Estado normal, nao e problema.
  disabled,
  ok,

  /// Nada foi escrito porque nada mudou.
  unchanged,
  noPermission,

  /// O calendario de sincronizacao nao esta escolhido ou sumiu.
  noCalendar,

  /// O provider nao respondeu. **Nao** significa calendario vazio.
  providerUnavailable,

  /// A descricao do envelope nao e um payload valido.
  corrupted,

  /// O payload la e de uma versao mais nova que a que este app entende.
  newerFormat,
}

class SyncOutcome {
  const SyncOutcome(this.status, {this.imported = 0, this.warning});

  final SyncStatus status;
  final int imported;
  final String? warning;

  bool get isProblem => switch (status) {
        SyncStatus.noPermission ||
        SyncStatus.noCalendar ||
        SyncStatus.providerUnavailable ||
        SyncStatus.corrupted ||
        SyncStatus.newerFormat =>
          true,
        _ => false,
      };

  String get summary => switch (status) {
        SyncStatus.disabled => 'Sincronizacao desligada.',
        SyncStatus.unchanged when imported > 0 =>
          '$imported tarefa(s) importada(s).',
        SyncStatus.unchanged => 'Ja estava tudo em dia.',
        SyncStatus.ok when imported > 0 =>
          '$imported tarefa(s) importada(s), estado atualizado.',
        SyncStatus.ok => 'Estado atualizado.',
        SyncStatus.noPermission => 'Sem permissao de calendario.',
        SyncStatus.noCalendar => 'Calendario de sincronizacao indisponivel.',
        SyncStatus.providerUnavailable =>
          'Nao consegui acessar o calendario agora.',
        SyncStatus.corrupted => 'O JSON do envelope esta quebrado.',
        SyncStatus.newerFormat => 'O envelope esta num formato mais novo.',
      };
}

/// Sincroniza o app com o Claude por dois canais separados, cada um com um
/// unico escritor:
///
/// - **Envelope** (`[SYNC] Estado`): so o app escreve, o Claude le. Carrega o
///   estado das tarefas em aberto, inclusive as sem data.
/// - **Entrada** (`[NOVA] ...`): so o Claude escreve, o app le e apaga. Um
///   evento por tarefa.
///
/// Essa separacao e o ponto principal do desenho. Com um unico objeto mutavel
/// e dois escritores, existiria a corrida em que o app le uma versao velha do
/// payload — porque a escrita do Claude ainda nao desceu para o celular — e ao
/// reescrever apaga uma tarefa que nunca chegou a ver. Aqui isso nao pode
/// acontecer: nenhum objeto tem dois donos.
class SyncService {
  SyncService(this._db, this._calendar, this._mirror);

  final AppDatabase _db;
  final CalendarService _calendar;
  final MirrorService _mirror;

  /// Janela de busca. Larga o bastante para achar eventos de entrada com data
  /// futura, e comecando antes do dia-ancora.
  static const int _yearsBack = 1;
  static const int _yearsForward = 3;

  Future<bool> get isEnabled async =>
      (await _db.readSetting(SettingKeys.syncEnabled)) == 'true';

  /// Guarda o aviso da rodada para Ajustes mostrar.
  ///
  /// Fica aqui, e nao na tela, porque a sincronizacao automatica roda sem
  /// ninguem olhando: se o aviso so fosse guardado pelo botao manual, um
  /// problema detectado na abertura do app sumiria sem deixar rastro.
  Future<SyncOutcome> sync({bool force = false}) async {
    final outcome = await _run(force: force);
    if (outcome.warning != null) {
      await _db.writeSetting(SettingKeys.syncWarning, outcome.warning!);
    } else if (outcome.status == SyncStatus.ok ||
        outcome.status == SyncStatus.unchanged) {
      await _db.deleteSetting(SettingKeys.syncWarning);
    }
    return outcome;
  }

  Future<SyncOutcome> _run({bool force = false}) async {
    if (!force && !await isEnabled) {
      return const SyncOutcome(SyncStatus.disabled);
    }
    if (!await _calendar.hasPermissions()) {
      return const SyncOutcome(SyncStatus.noPermission);
    }

    final calendarId = await _db.readSetting(SettingKeys.syncCalendarId);
    if (calendarId == null) {
      return const SyncOutcome(
        SyncStatus.noCalendar,
        warning: 'Escolha o calendario de sincronizacao em Ajustes.',
      );
    }

    // O calendario ainda existe? Se sumiu, desligamos a sincronizacao em vez
    // de escolher outro por conta propria — escrever o estado das tarefas num
    // calendario que o usuario nao pediu seria pior do que nao sincronizar.
    final List<DeviceCalendar> calendars;
    try {
      calendars = await _calendar.writableCalendars();
    } on CalendarException catch (e) {
      return SyncOutcome(SyncStatus.providerUnavailable, warning: e.message);
    }
    if (!calendars.any((c) => c.id == calendarId)) {
      await _db.writeSetting(SettingKeys.syncEnabled, 'false');
      const warning = 'O calendario de sincronizacao sumiu. Recrie ele e '
          'escolha de novo em Ajustes. O app continua funcionando normalmente.';
      await _db.writeSetting(SettingKeys.syncWarning, warning);
      return const SyncOutcome(SyncStatus.noCalendar, warning: warning);
    }

    // Consulta unica. Uma excecao aqui aborta tudo: consulta que falhou nao e
    // calendario vazio, e tratar as duas igual faria o app recriar o envelope
    // por cima de um provider que so estava indisponivel.
    final List<CalendarEvent> events;
    try {
      final today = PlainDate.fromDateTime(DateTime.now());
      events = await _calendar.queryEvents(
        calendarId: calendarId,
        from: PlainDate(today.year - _yearsBack, 1, 1),
        to: PlainDate(today.year + _yearsForward, 1, 1),
      );
    } on CalendarException catch (e) {
      return SyncOutcome(SyncStatus.providerUnavailable, warning: e.message);
    }

    // 1) Entrada primeiro, sempre. Um evento `[NOVA]` so existe no calendario;
    //    se ele fosse apagado antes de virar tarefa, a tarefa se perderia.
    final imported = await _importInbox(events);

    // 2) Depois o estado.
    final outcome = await _writeEnvelope(
      calendarId: calendarId,
      events: events,
      imported: imported,
    );

    await _db.pruneImportedEvents();
    await _db.writeSetting(
      SettingKeys.syncLastAt,
      DateTime.now().toIso8601String(),
    );
    await _db.writeSetting(SettingKeys.syncLastImported, '$imported');
    return outcome;
  }

  // ---------------------------------------------------------------- entrada

  Future<int> _importInbox(List<CalendarEvent> events) async {
    final drafts = events
        .map(InboxDraft.tryParse)
        .whereType<InboxDraft>()
        .toList(growable: false);
    if (drafts.isEmpty) return 0;

    final defaultListId = await _resolveDefaultList();
    final lists = await _db.allLists();

    var count = 0;
    for (final draft in drafts) {
      try {
        // Se a exclusao do evento falhou numa rodada anterior, ele reaparece
        // aqui. O eventId ja registrado impede a tarefa duplicada.
        if (await _db.wasEventImported(draft.eventId)) {
          await _deleteQuietly(draft.eventId);
          continue;
        }

        final listId = lists
                .where((l) =>
                    l.name.toLowerCase() == (draft.lista ?? '').toLowerCase())
                .firstOrNull
                ?.id ??
            defaultListId;

        final taskId = await _db.createTask(
          listId: listId,
          title: draft.titulo,
          notes: draft.notas,
          dueDate: draft.data,
          origem: 'claude',
        );
        await _db.markEventImported(draft.eventId);

        // Tarefa com data ganha o evento espelho normal da fase 4, com a
        // verificacao pos-escrita que ja existe.
        if (draft.data != null) await _mirror.sync(taskId);

        await _deleteQuietly(draft.eventId);
        count++;
      } on CalendarException catch (e) {
        debugPrint('entrada ${draft.eventId} falhou: ${e.message}');
      }
    }
    return count;
  }

  /// A tarefa ja esta salva; se apagar o evento falhar, a proxima rodada tenta
  /// de novo e o registro de importados evita duplicar.
  Future<void> _deleteQuietly(String eventId) async {
    try {
      await _calendar.deleteEvent(eventId);
    } on CalendarException catch (e) {
      debugPrint('nao consegui apagar o evento de entrada $eventId: $e');
    }
  }

  /// Onde cai a tarefa quando o Claude nao diz o grupo, ou diz um que nao
  /// existe.
  ///
  /// E o primeiro grupo da tela. Nao ha nome fixo aqui de proposito: os grupos
  /// sao criados e renomeados pelo usuario, entao qualquer nome cravado no
  /// codigo viraria mentira no dia em que ele renomear.
  Future<String> _resolveDefaultList() async {
    final lists = await _db.allLists();
    if (lists.isNotEmpty) return lists.first.id;
    // Sem nenhum grupo nao ha onde por a tarefa, e descartar o que o Claude
    // mandou seria pior do que criar um grupo.
    return _db.createList('Tarefas');
  }

  // --------------------------------------------------------------- envelope

  Future<SyncOutcome> _writeEnvelope({
    required String calendarId,
    required List<CalendarEvent> events,
    required int imported,
  }) async {
    final envelopes = events
        .where((e) => (e.title?.trim() ?? '') == SyncPayload.envelopeTitle)
        .toList(growable: false);

    String? warning;
    if (envelopes.length > 1) {
      warning = 'Ha ${envelopes.length} envelopes no calendario de '
          'sincronizacao. Nenhum foi apagado; remova os extras na mao. '
          'Nenhuma tarefa foi perdida.';
    }

    // Entre varios, vale o mais recente. Como o envelope so carrega estado, os
    // extras sao inofensivos — nao ha fila para se perder neles.
    CalendarEvent? active;
    DateTime? activeStamp;
    for (final candidate in envelopes) {
      final payload = SyncPayload.tryDecode(candidate.description);
      final stamp = payload?.atualizadoEm ?? DateTime.fromMillisecondsSinceEpoch(0);
      if (activeStamp == null || stamp.isAfter(activeStamp)) {
        active = candidate;
        activeStamp = stamp;
      }
    }

    if (active != null) {
      final version = SyncPayload.versionOf(active.description);
      if (version != null && version > SyncPayload.formatVersion) {
        return SyncOutcome(
          SyncStatus.newerFormat,
          imported: imported,
          warning: 'O envelope esta no formato v$version e este app entende '
              'ate a v${SyncPayload.formatVersion}. Nao mexi em nada.',
        );
      }
      final existing = SyncPayload.tryDecode(active.description);
      if (existing == null && (active.description?.trim().isNotEmpty ?? false)) {
        // Descricao preenchida mas ilegivel: alguem editou na mao. Nao
        // sobrescrevemos sem o usuario mandar (botao "Reconstruir envelope").
        debugPrint('envelope ilegivel: ${active.description}');
        return SyncOutcome(
          SyncStatus.corrupted,
          imported: imported,
          warning: 'Nao consegui ler o JSON do envelope, entao nao escrevi '
              'nada. Use "Reconstruir envelope" em Ajustes.',
        );
      }
    }

    final payload = await _buildPayload();

    if (active != null) {
      final existing = SyncPayload.tryDecode(active.description);
      // Escrever a cada abertura so gera trafego de sync a toa.
      if (existing != null && _sameTasks(existing, payload)) {
        await _db.writeSetting(SettingKeys.syncEnvelopeEventId, active.eventId);
        await _db.writeSetting(SettingKeys.syncEnvelopeMissStreak, '0');
        return SyncOutcome(
          SyncStatus.unchanged,
          imported: imported,
          warning: warning,
        );
      }
    }

    if (active == null) {
      final decision = await _shouldCreateEnvelope();
      if (!decision.create) {
        return SyncOutcome(
          SyncStatus.ok,
          imported: imported,
          warning: decision.warning ?? warning,
        );
      }
      warning ??= decision.warning;
    }

    try {
      final String eventId;
      if (active != null) {
        await _calendar.updateAllDayEvent(
          eventId: active.eventId,
          title: SyncPayload.envelopeTitle,
          description: payload.encode(),
          date: SyncPayload.anchorDate,
        );
        eventId = active.eventId;
      } else {
        eventId = await _calendar.createAllDayEvent(
          calendarId: calendarId,
          title: SyncPayload.envelopeTitle,
          description: payload.encode(),
          date: SyncPayload.anchorDate,
        );
      }

      await _db.writeSetting(SettingKeys.syncEnvelopeEventId, eventId);
      await _db.writeSetting(SettingKeys.syncEnvelopeMissStreak, '0');
      await _db.writeSetting(SettingKeys.syncLastPayload, payload.encode());

      final verification = await _verify(eventId, payload);
      return SyncOutcome(
        SyncStatus.ok,
        imported: imported,
        warning: verification ?? warning,
      );
    } on CalendarException catch (e) {
      // Falhar ao escrever o estado e benigno: o banco continua correto e a
      // proxima rodada reescreve. So nao pode falhar antes de importar a
      // entrada — e por isso que a importacao vem primeiro.
      return SyncOutcome(
        SyncStatus.providerUnavailable,
        imported: imported,
        warning: 'Nao consegui atualizar o envelope: ${e.message}',
      );
    }
  }

  Future<SyncPayload> _buildPayload() async {
    final tasks = await _db.openTasks();
    final lists = await _db.allLists();
    return SyncPayload.fromTasks(
      tasks,
      {for (final l in lists) l.id: l.name},
    );
  }

  bool _sameTasks(SyncPayload a, SyncPayload b) =>
      jsonEncode([for (final t in a.tarefas) t.toJson()]) ==
          jsonEncode([for (final t in b.tarefas) t.toJson()]) &&
      a.truncado == b.truncado;

  /// Envelope nao encontrado: foi apagado, ou so nao veio nesta consulta?
  ///
  /// Chegar aqui ja garante que a consulta respondeu sem erro e que o
  /// calendario existe. Mesmo assim, se o app **ja conhecia** um envelope,
  /// exigimos duas rodadas seguidas sem achar antes de recriar. Recriar cedo
  /// demais nao perde tarefa nenhuma — o envelope e so estado, reconstruivel a
  /// partir do banco — mas gera evento duplicado quando o original reaparece.
  Future<_CreateDecision> _shouldCreateEnvelope() async {
    final knownId = await _db.readSetting(SettingKeys.syncEnvelopeEventId);
    if (knownId == null) {
      // Primeira vez: nunca houve envelope, pode criar direto.
      return const _CreateDecision(create: true);
    }

    final streak =
        int.tryParse(await _db.readSetting(SettingKeys.syncEnvelopeMissStreak) ?? '0') ??
            0;
    if (streak < 1) {
      await _db.writeSetting(SettingKeys.syncEnvelopeMissStreak, '${streak + 1}');
      return const _CreateDecision(
        create: false,
        warning: 'Nao achei o envelope desta vez. Se ele continuar sumido na '
            'proxima abertura, eu recrio.',
      );
    }

    final now = DateTime.now().toIso8601String();
    await _db.writeSetting(SettingKeys.syncEnvelopeRecreatedAt, now);
    return const _CreateDecision(
      create: true,
      warning: 'Envelope de sincronizacao recriado. Nenhuma tarefa foi '
          'perdida: o envelope so carrega estado, e ele foi remontado a partir '
          'do banco.',
    );
  }

  /// Rele o envelope e confere que ele bate com o que pedimos. O retorno da
  /// escrita nao e prova de nada.
  Future<String?> _verify(String eventId, SyncPayload expected) async {
    final event = await _calendar.getEvent(eventId);
    if (event == null) {
      return 'O envelope sumiu logo depois de ser gravado.';
    }
    final written = SyncPayload.tryDecode(event.description);
    if (written == null) {
      return 'O envelope foi gravado mas nao consegui reler o JSON dele.';
    }
    if (written.tarefas.length != expected.tarefas.length) {
      return 'O envelope ficou com ${written.tarefas.length} tarefa(s), mas '
          'eu escrevi ${expected.tarefas.length}. Pode ter sido cortado pelo '
          'limite de tamanho da descricao.';
    }
    if (event.date != SyncPayload.anchorDate) {
      return 'O envelope caiu em ${event.date} em vez de '
          '${SyncPayload.anchorDate}.';
    }
    return null;
  }

  /// Reescreve o payload do zero, ignorando o que estiver la. E a saida para
  /// quando alguem edita o JSON na mao e quebra ele.
  Future<SyncOutcome> rebuildEnvelope() async {
    final calendarId = await _db.readSetting(SettingKeys.syncCalendarId);
    if (calendarId == null) {
      return const SyncOutcome(SyncStatus.noCalendar);
    }
    if (!await _calendar.hasPermissions()) {
      return const SyncOutcome(SyncStatus.noPermission);
    }

    final List<CalendarEvent> events;
    try {
      final today = PlainDate.fromDateTime(DateTime.now());
      events = await _calendar.queryEvents(
        calendarId: calendarId,
        from: PlainDate(today.year - _yearsBack, 1, 1),
        to: PlainDate(today.year + _yearsForward, 1, 1),
      );
    } on CalendarException catch (e) {
      return SyncOutcome(SyncStatus.providerUnavailable, warning: e.message);
    }

    final payload = await _buildPayload();
    final existing = events
        .where((e) => (e.title?.trim() ?? '') == SyncPayload.envelopeTitle)
        .firstOrNull;

    try {
      final eventId = existing == null
          ? await _calendar.createAllDayEvent(
              calendarId: calendarId,
              title: SyncPayload.envelopeTitle,
              description: payload.encode(),
              date: SyncPayload.anchorDate,
            )
          : await _calendar
              .updateAllDayEvent(
                eventId: existing.eventId,
                title: SyncPayload.envelopeTitle,
                description: payload.encode(),
                date: SyncPayload.anchorDate,
              )
              .then((_) => existing.eventId);

      await _db.writeSetting(SettingKeys.syncEnvelopeEventId, eventId);
      await _db.writeSetting(SettingKeys.syncLastPayload, payload.encode());
      final verification = await _verify(eventId, payload);
      return SyncOutcome(SyncStatus.ok, warning: verification);
    } on CalendarException catch (e) {
      return SyncOutcome(SyncStatus.providerUnavailable, warning: e.message);
    }
  }
}

class _CreateDecision {
  const _CreateDecision({required this.create, this.warning});
  final bool create;
  final String? warning;
}
