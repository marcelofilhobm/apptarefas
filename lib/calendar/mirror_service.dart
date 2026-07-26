import 'package:flutter/foundation.dart';

import '../core/plain_date.dart';
import '../data/database.dart';
import 'calendar_service.dart';

enum MirrorStatus {
  /// Nada a fazer: o estado do calendario ja bate com o da tarefa.
  unchanged,
  created,
  updated,
  deleted,

  /// Sem permissao de calendario. A tarefa foi salva mesmo assim.
  noPermission,

  /// Sem calendario gravavel escolhido para esta lista.
  noCalendar,

  /// O evento foi escrito, mas ao reler ele nao caiu no dia pedido.
  mismatch,

  /// O provider recusou a operacao.
  failed,
}

class MirrorOutcome {
  const MirrorOutcome(this.status, [this.message]);

  final MirrorStatus status;
  final String? message;

  /// Vale mostrar para o usuario? Sucesso silencioso nao vale.
  bool get isProblem => switch (status) {
        MirrorStatus.noPermission ||
        MirrorStatus.noCalendar ||
        MirrorStatus.mismatch ||
        MirrorStatus.failed =>
          true,
        _ => false,
      };

  static const unchanged = MirrorOutcome(MirrorStatus.unchanged);
}

/// Mantem o espelho no calendario alinhado com a tarefa no banco.
///
/// A fonte da verdade e sempre o banco local. O calendario e um espelho parcial:
/// so tarefas com data, e so enquanto elas deveriam aparecer la. Se as duas
/// pontas divergirem, e o banco que manda.
class MirrorService {
  MirrorService(this._db, this._calendar);

  final AppDatabase _db;
  final CalendarService _calendar;

  /// Ultimos desvios observados na conferencia pos-escrita, para a tela de
  /// Ajustes mostrar. So memoria, some quando o app fecha.
  final List<String> deviationLog = [];

  Future<bool> get deleteEventOnComplete async =>
      (await _db.readSetting(SettingKeys.deleteEventOnComplete)) != 'false';

  /// A tarefa deveria ter evento no calendario agora?
  Future<bool> _shouldHaveMirror(Task task) async {
    if (task.dueDate == null) return false;
    if (task.done && await deleteEventOnComplete) return false;
    return true;
  }

  /// Em qual calendario esta tarefa deve ser espelhada.
  ///
  /// Ordem: o calendario da lista, senao o padrao global, senao nada — e "nada"
  /// e um resultado legitimo, nao um erro. O app so escolhe sozinho na primeira
  /// vez, em [ensureDefaultCalendar].
  Future<String?> _targetCalendar(Task task) async {
    if (task.calendarId != null) return task.calendarId;
    final list = await _db.findList(task.listId);
    if (list?.calendarId != null) return list!.calendarId;
    return _db.readSetting(SettingKeys.defaultCalendarId);
  }

  /// Na primeira vez que houver permissao, escolhe um calendario padrao
  /// sozinho: o primario da conta, senao o primeiro gravavel. Evita obrigar o
  /// usuario a passar em Ajustes antes de datar a primeira tarefa.
  Future<String?> ensureDefaultCalendar() async {
    final existing = await _db.readSetting(SettingKeys.defaultCalendarId);
    if (existing != null) return existing;
    if (!await _calendar.hasPermissions()) return null;

    final calendars = await _calendar.writableCalendars();
    if (calendars.isEmpty) return null;
    final chosen = calendars.firstWhere(
      (c) => c.isPrimary,
      orElse: () => calendars.first,
    );
    await _db.writeSetting(SettingKeys.defaultCalendarId, chosen.id);
    return chosen.id;
  }

  /// Alinha o calendario com o estado atual da tarefa. Idempotente: chamar duas
  /// vezes seguidas nao cria evento duplicado.
  Future<MirrorOutcome> sync(String taskId) async {
    final task = await _db.findTask(taskId);
    if (task == null) return MirrorOutcome.unchanged;

    final wanted = await _shouldHaveMirror(task);
    final eventId = task.calendarEventId;

    if (!await _calendar.hasPermissions()) {
      // Sem permissao nao da nem para apagar. Deixamos o eventId gravado para o
      // Reconciliar limpar depois, quando houver permissao.
      if (!wanted && eventId == null) return MirrorOutcome.unchanged;
      return const MirrorOutcome(
        MirrorStatus.noPermission,
        'Sem permissao de calendario: a tarefa foi salva so aqui no app.',
      );
    }

    try {
      if (!wanted) {
        if (eventId == null) return MirrorOutcome.unchanged;
        await _calendar.deleteEvent(eventId);
        await _db.setMirror(task.id, null, null);
        return const MirrorOutcome(MirrorStatus.deleted);
      }

      final calendarId = await _targetCalendar(task) ?? await ensureDefaultCalendar();
      if (calendarId == null) {
        return const MirrorOutcome(
          MirrorStatus.noCalendar,
          'Nenhum calendario gravavel escolhido. Veja em Ajustes.',
        );
      }

      final dueDate = task.dueDate!;

      // Um eventId gravado nao garante que o evento ainda exista: o usuario
      // pode ter apagado ele pelo app do Google Calendar. Conferimos antes de
      // tentar atualizar, senao a tarefa ficaria orfa em silencio.
      final existing = eventId == null ? null : await _calendar.getEvent(eventId);

      // Trocar de calendario destino exige recriar: o provider nao move evento
      // entre agendas de forma confiavel.
      final mustRecreate = existing == null || existing.calendarId != calendarId;

      final String finalEventId;
      final MirrorStatus status;
      if (mustRecreate) {
        if (existing != null) await _calendar.deleteEvent(existing.eventId);
        finalEventId = await _calendar.createAllDayEvent(
          calendarId: calendarId,
          title: task.title,
          description: task.notes,
          date: dueDate,
        );
        status = MirrorStatus.created;
      } else {
        await _calendar.updateAllDayEvent(
          eventId: eventId!,
          title: task.title,
          description: task.notes,
          date: dueDate,
        );
        finalEventId = eventId;
        status = MirrorStatus.updated;
      }

      await _db.setMirror(task.id, calendarId, finalEventId);
      return _verify(finalEventId, dueDate, status);
    } on CalendarException catch (e) {
      return MirrorOutcome(MirrorStatus.failed, 'Calendario: ${e.message}');
    }
  }

  /// Conferencia pos-escrita: rele o evento e confirma que ele caiu no dia
  /// pedido. Nao confiamos no retorno da criacao — o provider normaliza valores
  /// por conta propria, e e exatamente ai que mora o bug de "caiu um dia
  /// antes".
  Future<MirrorOutcome> _verify(
    String eventId,
    PlainDate expected,
    MirrorStatus successStatus,
  ) async {
    final event = await _calendar.getEvent(eventId);
    if (event == null) {
      return const MirrorOutcome(
        MirrorStatus.failed,
        'O evento sumiu logo apos ser gravado.',
      );
    }
    if (event.date == expected && event.allDay) return MirrorOutcome(successStatus);

    final deviation = 'Evento $eventId: pedimos $expected, o calendario '
        'devolveu ${event.date} (allDay=${event.allDay}, '
        'tz=${event.timeZone}, dtstart=${event.startUtcMillis}).';
    deviationLog.add(deviation);
    debugPrint('espelho fora do lugar -> $deviation');
    return MirrorOutcome(
      MirrorStatus.mismatch,
      'O evento foi criado em ${event.date}, nao em $expected. '
      'Confira no app do calendario.',
    );
  }

  /// Varre tudo e conserta: cria espelho que faltou, apaga espelho orfao,
  /// corrige data que saiu do lugar.
  Future<ReconcileReport> reconcile() async {
    if (!await _calendar.hasPermissions()) {
      return ReconcileReport(noPermission: true);
    }
    final report = ReconcileReport();

    for (final task in await _db.tasksWithStaleMirror()) {
      final outcome = await sync(task.id);
      if (outcome.status == MirrorStatus.deleted) report.removed++;
      if (outcome.isProblem) report.problems.add(outcome.message ?? 'falha');
    }

    for (final task in await _db.tasksNeedingMirror()) {
      final outcome = await sync(task.id);
      switch (outcome.status) {
        case MirrorStatus.created:
          report.created++;
        case MirrorStatus.updated:
          report.updated++;
        default:
          if (outcome.isProblem) report.problems.add(outcome.message ?? 'falha');
      }
    }
    return report;
  }
}

class ReconcileReport {
  ReconcileReport({this.noPermission = false});

  final bool noPermission;
  int created = 0;
  int updated = 0;
  int removed = 0;
  final List<String> problems = [];

  String get summary {
    if (noPermission) return 'Sem permissao de calendario.';
    final parts = <String>[
      if (created > 0) '$created criado(s)',
      if (updated > 0) '$updated atualizado(s)',
      if (removed > 0) '$removed removido(s)',
    ];
    final base = parts.isEmpty ? 'Tudo ja estava em ordem.' : parts.join(', ');
    return problems.isEmpty ? base : '$base — ${problems.length} problema(s)';
  }
}
