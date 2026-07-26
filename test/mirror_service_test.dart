import 'package:apptarefas/calendar/calendar_service.dart';
import 'package:apptarefas/calendar/mirror_service.dart';
import 'package:apptarefas/core/all_day_window.dart';
import 'package:apptarefas/core/plain_date.dart';
import 'package:apptarefas/data/database.dart';
import 'package:apptarefas/task_actions.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_calendar_provider.dart';

/// Os criterios de aceite da spec, exercitados de ponta a ponta: banco de
/// verdade em memoria, o `CalendarService` de verdade, e um provider de mentira
/// que normaliza os valores como o Android faz.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late FakeCalendarProvider provider;
  late MirrorService mirror;
  late String listId;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    provider = FakeCalendarProvider()..install();
    mirror = MirrorService(db, CalendarService());
    listId = (await db.allLists()).first.id;
    await mirror.ensureDefaultCalendar();
  });

  tearDown(() async {
    provider.uninstall();
    await db.close();
  });

  Future<CalendarEvent> eventOf(String taskId) async {
    final task = await db.findTask(taskId);
    return CalendarEvent.fromMap(provider.events[task!.calendarEventId!]!);
  }

  group('seed', () {
    test('abre com os grupos comuns, vazios', () async {
      final lists = await db.allLists();
      expect(lists.map((l) => l.name), ['Casa', 'Trabalho', 'Faculdade']);
      expect(await db.allTasks(), isEmpty);
    });
  });

  group('apagar grupo', () {
    test('leva as tarefas e os eventos do calendario junto', () async {
      final actions = TaskActions(db, mirror);
      final datada = await db.createTask(
        listId: listId,
        title: 'Pagar condominio',
        dueDate: const PlainDate(2026, 8, 10),
      );
      await mirror.sync(datada);
      await db.createTask(listId: listId, title: 'Sem data');

      final eventId = (await db.findTask(datada))!.calendarEventId;
      expect(eventId, isNotNull);
      expect(provider.events, contains(eventId));

      await actions.deleteListWithTasks(listId);

      // O evento tem que sumir da agenda: a cascata do banco sozinha apagaria
      // as tarefas e deixaria ele orfao no calendario para sempre.
      expect(provider.events, isNot(contains(eventId)));
      expect(await db.tasksInList(listId), isEmpty);
      expect(await db.findList(listId), isNull);
    });
  });

  group('tarefa sem data', () {
    test('nao cria nada no calendario', () async {
      final id = await db.createTask(listId: listId, title: 'Comprar cimento');
      final outcome = await mirror.sync(id);

      expect(outcome.status, MirrorStatus.unchanged);
      expect(provider.events, isEmpty);
      expect((await db.findTask(id))!.calendarEventId, isNull);
    });
  });

  group('datar uma tarefa', () {
    test('cria um evento de dia inteiro no dia certo', () async {
      final id = await db.createTask(
        listId: listId,
        title: 'Trocar chuveirao',
        dueDate: const PlainDate(2026, 10, 18),
      );
      final outcome = await mirror.sync(id);

      expect(outcome.status, MirrorStatus.created);
      expect(provider.events, hasLength(1));

      final event = await eventOf(id);
      expect(event.date, const PlainDate(2026, 10, 18));
      expect(event.allDay, isTrue);
      expect(event.title, 'Trocar chuveirao');
    });

    test('a janela sobrevive a normalizacao do provider', () async {
      // O provider trunca para a fronteira de dia em UTC. Como gravamos
      // exatamente meia-noite UTC, truncar nao muda nada — que e o ponto.
      const date = PlainDate(2026, 10, 18);
      final id = await db.createTask(listId: listId, title: 'x', dueDate: date);
      await mirror.sync(id);

      final event = await eventOf(id);
      expect(event.startUtcMillis, allDayWindowFor(date).startUtcMillis);
      expect(event.timeZone, 'UTC');
    });
  });

  group('mudar a data', () {
    test('move o mesmo evento em vez de duplicar', () async {
      final id = await db.createTask(
        listId: listId,
        title: 'Consulta',
        dueDate: const PlainDate(2026, 10, 18),
      );
      await mirror.sync(id);
      final firstEventId = (await db.findTask(id))!.calendarEventId;

      await db.updateTaskFields(id, dueDate: const Value(PlainDate(2026, 10, 25)));
      final outcome = await mirror.sync(id);

      expect(outcome.status, MirrorStatus.updated);
      expect(provider.events, hasLength(1));
      expect((await db.findTask(id))!.calendarEventId, firstEventId);
      expect((await eventOf(id)).date, const PlainDate(2026, 10, 25));
    });
  });

  group('tirar a data', () {
    test('apaga o evento e zera o eventId', () async {
      final id = await db.createTask(
        listId: listId,
        title: 'Consulta',
        dueDate: const PlainDate(2026, 10, 18),
      );
      await mirror.sync(id);

      await db.updateTaskFields(id, dueDate: const Value(null));
      final outcome = await mirror.sync(id);

      expect(outcome.status, MirrorStatus.deleted);
      expect(provider.events, isEmpty);

      final task = await db.findTask(id);
      expect(task!.calendarEventId, isNull);
      expect(task.calendarId, isNull);
    });
  });

  group('concluir', () {
    test('apaga o evento com o toggle ligado, que e o padrao', () async {
      final id = await db.createTask(
        listId: listId,
        title: 'Pagar IPTU',
        dueDate: const PlainDate(2026, 10, 18),
      );
      await mirror.sync(id);

      await db.setDone(id, true);
      final outcome = await mirror.sync(id);

      expect(outcome.status, MirrorStatus.deleted);
      expect(provider.events, isEmpty);
    });

    test('mantem o evento com o toggle desligado', () async {
      await db.writeSetting(SettingKeys.deleteEventOnComplete, 'false');
      final id = await db.createTask(
        listId: listId,
        title: 'Pagar IPTU',
        dueDate: const PlainDate(2026, 10, 18),
      );
      await mirror.sync(id);

      await db.setDone(id, true);
      final outcome = await mirror.sync(id);

      expect(outcome.status, MirrorStatus.updated);
      expect(provider.events, hasLength(1));
    });

    test('desmarcar traz o evento de volta', () async {
      final id = await db.createTask(
        listId: listId,
        title: 'Pagar IPTU',
        dueDate: const PlainDate(2026, 10, 18),
      );
      await mirror.sync(id);
      await db.setDone(id, true);
      await mirror.sync(id);
      expect(provider.events, isEmpty);

      await db.setDone(id, false);
      final outcome = await mirror.sync(id);

      expect(outcome.status, MirrorStatus.created);
      expect((await eventOf(id)).date, const PlainDate(2026, 10, 18));
    });
  });

  group('sem permissao', () {
    test('a tarefa e salva e o app nao quebra', () async {
      provider.hasPermissions = false;

      final id = await db.createTask(
        listId: listId,
        title: 'Sem permissao',
        dueDate: const PlainDate(2026, 10, 18),
      );
      final outcome = await mirror.sync(id);

      expect(outcome.status, MirrorStatus.noPermission);
      expect(outcome.isProblem, isTrue);
      // O que importa: a tarefa continua no banco, com a data dela.
      expect((await db.findTask(id))!.dueDate, const PlainDate(2026, 10, 18));
      expect(provider.events, isEmpty);
    });

    test('reconciliar avisa em vez de estourar', () async {
      provider.hasPermissions = false;
      final report = await mirror.reconcile();
      expect(report.noPermission, isTrue);
      expect(report.summary, contains('Sem permissao'));
    });
  });

  group('reconciliar', () {
    test('recria evento que o usuario apagou pelo Google Calendar', () async {
      final id = await db.createTask(
        listId: listId,
        title: 'Consulta',
        dueDate: const PlainDate(2026, 10, 18),
      );
      await mirror.sync(id);
      final oldEventId = (await db.findTask(id))!.calendarEventId!;

      // Some com o evento por fora, pelas costas do app.
      provider.events.remove(oldEventId);

      final report = await mirror.reconcile();

      expect(report.created, 1);
      expect(provider.events, hasLength(1));
      final task = await db.findTask(id);
      expect(task!.calendarEventId, isNot(oldEventId));
      expect((await eventOf(id)).date, const PlainDate(2026, 10, 18));
    });

    test('remove espelho orfao de tarefa que perdeu a data', () async {
      final id = await db.createTask(
        listId: listId,
        title: 'Consulta',
        dueDate: const PlainDate(2026, 10, 18),
      );
      await mirror.sync(id);

      // Simula um estado inconsistente: a data saiu mas o eventId ficou.
      await db.updateTaskFields(id, dueDate: const Value(null));

      final report = await mirror.reconcile();

      expect(report.removed, 1);
      expect(provider.events, isEmpty);
      expect((await db.findTask(id))!.calendarEventId, isNull);
    });

    test('nao mexe em nada quando ja esta tudo certo', () async {
      final id = await db.createTask(
        listId: listId,
        title: 'Consulta',
        dueDate: const PlainDate(2026, 10, 18),
      );
      await mirror.sync(id);
      final eventId = (await db.findTask(id))!.calendarEventId;

      final report = await mirror.reconcile();

      expect(report.created, 0);
      expect(report.removed, 0);
      expect(report.problems, isEmpty);
      expect((await db.findTask(id))!.calendarEventId, eventId);
    });
  });

  group('troca de calendario destino', () {
    test('recria o evento na agenda nova e some da antiga', () async {
      final id = await db.createTask(
        listId: listId,
        title: 'Consulta',
        dueDate: const PlainDate(2026, 10, 18),
      );
      await mirror.sync(id);
      expect((await eventOf(id)).calendarId, '1');

      await db.setListCalendar(listId, '2');
      await db.setMirror(id, null, (await db.findTask(id))!.calendarEventId);
      final outcome = await mirror.sync(id);

      expect(outcome.status, MirrorStatus.created);
      expect(provider.events, hasLength(1));
      expect((await eventOf(id)).calendarId, '2');
    });
  });

  group('falha do provider', () {
    test('vira um problema apresentavel, nao uma excecao solta', () async {
      provider.failWrites = true;
      final id = await db.createTask(
        listId: listId,
        title: 'Consulta',
        dueDate: const PlainDate(2026, 10, 18),
      );

      final outcome = await mirror.sync(id);

      expect(outcome.status, MirrorStatus.failed);
      expect(outcome.isProblem, isTrue);
      expect((await db.findTask(id))!.dueDate, isNotNull);
    });
  });
}
