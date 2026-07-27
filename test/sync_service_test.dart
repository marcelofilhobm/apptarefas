import 'dart:convert';

import 'package:apptarefas/calendar/calendar_service.dart';
import 'package:apptarefas/calendar/mirror_service.dart';
import 'package:apptarefas/core/plain_date.dart';
import 'package:apptarefas/data/database.dart';
import 'package:apptarefas/sync/envelope.dart';
import 'package:apptarefas/sync/sync_service.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_calendar_provider.dart';

/// O calendario dedicado ao transporte, no provider falso.
const syncCalendarId = '9';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late FakeCalendarProvider provider;
  late SyncService sync;
  late MirrorService mirror;
  late String listId;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    provider = FakeCalendarProvider()..install();
    final calendar = CalendarService();
    mirror = MirrorService(db, calendar);
    sync = SyncService(db, calendar, mirror);
    listId = (await db.allLists()).first.id;

    await db.writeSetting(SettingKeys.syncEnabled, 'true');
    await db.writeSetting(SettingKeys.syncCalendarId, syncCalendarId);
    await mirror.ensureDefaultCalendar();
  });

  tearDown(() async {
    provider.uninstall();
    await db.close();
  });

  /// O envelope como esta no calendario agora.
  SyncPayload? readEnvelope() {
    final event = provider.events.values.firstWhere(
      (e) => e['title'] == SyncPayload.envelopeTitle,
      orElse: () => {},
    );
    if (event.isEmpty) return null;
    return SyncPayload.tryDecode(event['description'] as String?);
  }

  Map<String, Object?>? envelopeEvent() {
    for (final e in provider.events.values) {
      if (e['title'] == SyncPayload.envelopeTitle) return e;
    }
    return null;
  }

  /// Simula o Claude criando uma tarefa.
  String claudeSends(
    String titulo, {
    PlainDate? data,
    String? extrasJson,
  }) =>
      provider.seedEvent(
        calendarId: syncCalendarId,
        title: '${SyncPayload.inboxTitlePrefix} $titulo',
        description: extrasJson,
        utcMidnight: (data ?? SyncPayload.anchorDate).toUtcMidnight(),
      );

  group('envelope de estado', () {
    test('leva tarefa sem data, que e o motivo de ele existir', () async {
      await db.createTask(listId: listId, title: 'Comprar cimento');
      await sync.sync();

      final payload = readEnvelope()!;
      final semData = payload.tarefas.firstWhere((t) => t.titulo == 'Comprar cimento');
      expect(semData.data, isNull);
      expect(semData.lista, isNotEmpty, reason: 'o grupo vai junto no payload');
    });

    test('fica ancorado em 2026-01-01, nao em 31/12/2025', () async {
      await sync.sync();

      final event = envelopeEvent()!;
      final start = DateTime.fromMillisecondsSinceEpoch(
        event['startUtcMillis']! as int,
        isUtc: true,
      );
      expect(PlainDate.fromDateTime(start), const PlainDate(2026, 1, 1));
      expect(event['allDay'], isTrue);
      expect(event['timeZone'], 'UTC');
    });

    test('nao inclui tarefa concluida', () async {
      final id = await db.createTask(listId: listId, title: 'Ja fiz');
      await db.setDone(id, true);
      await sync.sync();

      expect(
        readEnvelope()!.tarefas.map((t) => t.titulo),
        isNot(contains('Ja fiz')),
      );
    });

    test('sobrevive a acento, aspas duplas e nota multilinha', () async {
      await db.createTask(
        listId: listId,
        title: 'Trocar chuveirão "elétrico"',
        notes: 'primeira linha\nsegunda linha\ncom "aspas"',
        dueDate: const PlainDate(2026, 8, 3),
      );
      await sync.sync();

      final task = readEnvelope()!
          .tarefas
          .firstWhere((t) => t.titulo.startsWith('Trocar chuveir'));
      expect(task.titulo, 'Trocar chuveirão "elétrico"');
      expect(task.notas, 'primeira linha\nsegunda linha\ncom "aspas"');
      expect(task.data, const PlainDate(2026, 8, 3));
    });

    test('nao reescreve quando nada mudou', () async {
      await db.createTask(listId: listId, title: 'Estavel');
      final first = await sync.sync();
      expect(first.status, SyncStatus.ok);

      final descriptionBefore = envelopeEvent()!['description'];
      final second = await sync.sync();

      expect(second.status, SyncStatus.unchanged);
      expect(envelopeEvent()!['description'], descriptionBefore);
    });

    test('nao escreve nada com o toggle desligado', () async {
      await db.writeSetting(SettingKeys.syncEnabled, 'false');
      final outcome = await sync.sync();

      expect(outcome.status, SyncStatus.disabled);
      expect(envelopeEvent(), isNull);
    });
  });

  group('entrada vinda do Claude', () {
    test('vira tarefa e o evento e apagado', () async {
      final eventId = claudeSends('Comprar cimento');
      final outcome = await sync.sync();

      expect(outcome.imported, 1);
      final task = (await db.allTasks())
          .firstWhere((t) => t.title == 'Comprar cimento');
      expect(task.origem, 'claude');
      expect(task.dueDate, isNull);
      expect(provider.events.containsKey(eventId), isFalse,
          reason: 'apagar o evento e o "recebido"');
    });

    test('sem grupo cai no primeiro grupo da tela', () async {
      claudeSends('Sem lista');
      await sync.sync();

      final task =
          (await db.allTasks()).firstWhere((t) => t.title == 'Sem lista');
      // Sem nome cravado: o primeiro grupo e o que estiver la, qualquer que
      // seja o nome que o usuario tenha dado.
      expect(task.listId, (await db.allLists()).first.id);
    });

    test('grupo que nao existe cai no primeiro, sem descartar a tarefa',
        () async {
      claudeSends('Grupo errado', extrasJson: '{"lista": "Nao existe"}');
      await sync.sync();

      final task =
          (await db.allTasks()).firstWhere((t) => t.title == 'Grupo errado');
      expect(task.listId, (await db.allLists()).first.id);
    });

    test('lista existente pelo nome e respeitada', () async {
      await db.createList('Mercado');
      claudeSends('Comprar pao', extrasJson: '{"lista": "Mercado"}');
      await sync.sync();

      final task =
          (await db.allTasks()).firstWhere((t) => t.title == 'Comprar pao');
      final list = await db.findList(task.listId);
      expect(list!.name, 'Mercado');
    });

    test('com data cria a tarefa e o evento espelho no dia certo', () async {
      claudeSends('Levar cachorro no vet', data: const PlainDate(2026, 8, 3));
      await sync.sync();

      final task = (await db.allTasks())
          .firstWhere((t) => t.title == 'Levar cachorro no vet');
      expect(task.dueDate, const PlainDate(2026, 8, 3));

      // O espelho da fase 4 vai para o calendario do usuario, nao para o [SYNC].
      expect(task.calendarEventId, isNotNull);
      final mirrorEvent = provider.events[task.calendarEventId]!;
      expect(mirrorEvent['calendarId'], isNot(syncCalendarId));
      expect(
        PlainDate.fromDateTime(DateTime.fromMillisecondsSinceEpoch(
          mirrorEvent['startUtcMillis']! as int,
          isUtc: true,
        )),
        const PlainDate(2026, 8, 3),
      );
    });

    test('data explicitamente nula na descricao vence a data do evento', () async {
      claudeSends(
        'Sem prazo',
        data: const PlainDate(2026, 8, 3),
        extrasJson: '{"data": null}',
      );
      await sync.sync();

      final task =
          (await db.allTasks()).firstWhere((t) => t.title == 'Sem prazo');
      expect(task.dueDate, isNull);
      expect(task.calendarEventId, isNull);
    });

    test('descricao em texto puro vira nota', () async {
      claudeSends('Com nota', extrasJson: 'lembrar de levar a nota fiscal');
      await sync.sync();

      final task =
          (await db.allTasks()).firstWhere((t) => t.title == 'Com nota');
      expect(task.notes, 'lembrar de levar a nota fiscal');
    });

    test('o mesmo evento processado duas vezes nao duplica', () async {
      final eventId = claudeSends('So uma vez');
      await sync.sync();

      // O evento reaparece: e o caso de a exclusao ter falhado.
      provider.events[eventId] = {
        'eventId': eventId,
        'calendarId': syncCalendarId,
        'title': '${SyncPayload.inboxTitlePrefix} So uma vez',
        'description': null,
        'startUtcMillis':
            SyncPayload.anchorDate.toUtcMidnight().millisecondsSinceEpoch,
        'endUtcMillis': SyncPayload.anchorDate
            .addDays(1)
            .toUtcMidnight()
            .millisecondsSinceEpoch,
        'allDay': true,
        'timeZone': 'UTC',
      };
      await sync.sync();

      final matches =
          (await db.allTasks()).where((t) => t.title == 'So uma vez');
      expect(matches, hasLength(1));
      expect(provider.events.containsKey(eventId), isFalse);
    });

    test('duas tarefas identicas de proposito viram duas tarefas', () async {
      // Deduplicar por titulo fundiria estas duas. Por eventId, nao.
      claudeSends('Ligar pro medico');
      claudeSends('Ligar pro medico');
      await sync.sync();

      expect(
        (await db.allTasks()).where((t) => t.title == 'Ligar pro medico'),
        hasLength(2),
      );
    });

    test('importa a entrada antes de reescrever o estado', () async {
      claudeSends('Recem chegada');
      await sync.sync();

      // Se a ordem fosse invertida, a tarefa nova nao apareceria no envelope
      // desta mesma rodada.
      expect(
        readEnvelope()!.tarefas.map((t) => t.titulo),
        contains('Recem chegada'),
      );
    });
  });

  group('resiliencia', () {
    test('consulta que falha nao recria envelope e nao mexe em tarefa', () async {
      await db.createTask(listId: listId, title: 'Intacta');
      await sync.sync();
      final envelopeBefore = envelopeEvent()!['eventId'];
      final tasksBefore = (await db.allTasks()).length;

      provider.failQueries = true;
      final outcome = await sync.sync();

      expect(outcome.status, SyncStatus.providerUnavailable);
      expect((await db.allTasks()).length, tasksBefore);
      expect(
        provider.events.values
            .where((e) => e['title'] == SyncPayload.envelopeTitle),
        hasLength(1),
        reason: 'nao pode nascer um segundo envelope por causa de uma falha',
      );
      expect(envelopeEvent()!['eventId'], envelopeBefore);
    });

    test('envelope apagado so e recriado na segunda rodada, com aviso', () async {
      await sync.sync();
      final original = envelopeEvent()!['eventId']! as String;

      provider.events.remove(original);

      // Primeira rodada sem achar: nao recria ainda.
      final first = await sync.sync();
      expect(envelopeEvent(), isNull);
      expect(first.warning, contains('proxima abertura'));

      // Segunda: recria e avisa.
      final second = await sync.sync();
      expect(envelopeEvent(), isNotNull);
      expect(second.warning, contains('recriado'));
      expect(
        await db.readSetting(SettingKeys.syncEnvelopeRecreatedAt),
        isNotNull,
      );
    });

    test('recriar o envelope nao perde tarefa nenhuma', () async {
      await db.createTask(listId: listId, title: 'Sobrevivente');
      await sync.sync();
      provider.events.remove(envelopeEvent()!['eventId']);

      await sync.sync();
      await sync.sync();

      expect(
        (await db.allTasks()).map((t) => t.title),
        contains('Sobrevivente'),
      );
      expect(
        readEnvelope()!.tarefas.map((t) => t.titulo),
        contains('Sobrevivente'),
      );
    });

    test('dois envelopes: usa o mais recente, nao apaga nenhum, avisa', () async {
      final antigo = SyncPayload(
        atualizadoEm: DateTime.utc(2026, 1, 1),
        tarefas: const [],
      );
      final recente = SyncPayload(
        atualizadoEm: DateTime.utc(2026, 7, 1),
        tarefas: const [],
      );
      provider.seedEvent(
        calendarId: syncCalendarId,
        title: SyncPayload.envelopeTitle,
        description: antigo.encode(),
        utcMidnight: SyncPayload.anchorDate.toUtcMidnight(),
      );
      final recenteId = provider.seedEvent(
        calendarId: syncCalendarId,
        title: SyncPayload.envelopeTitle,
        description: recente.encode(),
        utcMidnight: SyncPayload.anchorDate.toUtcMidnight(),
      );

      await db.createTask(listId: listId, title: 'Nova');
      final outcome = await sync.sync();

      expect(outcome.warning, contains('2 envelopes'));
      expect(
        provider.events.values
            .where((e) => e['title'] == SyncPayload.envelopeTitle),
        hasLength(2),
        reason: 'apagar evento sem confirmacao e irreversivel',
      );
      // O mais recente foi o atualizado.
      final atualizado =
          SyncPayload.tryDecode(provider.events[recenteId]!['description'] as String?);
      expect(atualizado!.tarefas.map((t) => t.titulo), contains('Nova'));
    });

    test('JSON quebrado: nao escreve nada, nao perde tarefa', () async {
      await db.createTask(listId: listId, title: 'Preservada');
      provider.seedEvent(
        calendarId: syncCalendarId,
        title: SyncPayload.envelopeTitle,
        description: '{isso nao e json',
        utcMidnight: SyncPayload.anchorDate.toUtcMidnight(),
      );

      final outcome = await sync.sync();

      expect(outcome.status, SyncStatus.corrupted);
      expect(envelopeEvent()!['description'], '{isso nao e json');
      expect((await db.allTasks()).map((t) => t.title), contains('Preservada'));
    });

    test('JSON quebrado nao impede a entrada de ser importada', () async {
      provider.seedEvent(
        calendarId: syncCalendarId,
        title: SyncPayload.envelopeTitle,
        description: 'lixo',
        utcMidnight: SyncPayload.anchorDate.toUtcMidnight(),
      );
      claudeSends('Chegou mesmo assim');

      final outcome = await sync.sync();

      expect(outcome.status, SyncStatus.corrupted);
      expect(outcome.imported, 1);
      expect(
        (await db.allTasks()).map((t) => t.title),
        contains('Chegou mesmo assim'),
      );
    });

    test('reconstruir envelope conserta o JSON quebrado', () async {
      await db.createTask(listId: listId, title: 'Depois do conserto');
      provider.seedEvent(
        calendarId: syncCalendarId,
        title: SyncPayload.envelopeTitle,
        description: 'lixo',
        utcMidnight: SyncPayload.anchorDate.toUtcMidnight(),
      );

      final outcome = await sync.rebuildEnvelope();

      expect(outcome.status, SyncStatus.ok);
      expect(
        readEnvelope()!.tarefas.map((t) => t.titulo),
        contains('Depois do conserto'),
      );
    });

    test('formato mais novo: nao sobrescreve', () async {
      provider.seedEvent(
        calendarId: syncCalendarId,
        title: SyncPayload.envelopeTitle,
        description: jsonEncode({'v': 99, 'tarefas': []}),
        utcMidnight: SyncPayload.anchorDate.toUtcMidnight(),
      );

      final outcome = await sync.sync();

      expect(outcome.status, SyncStatus.newerFormat);
      expect(envelopeEvent()!['description'], contains('"v":99'));
    });

    test('calendario sumiu: desliga o sync, app segue funcionando', () async {
      provider.calendars.removeWhere((c) => c['id'] == syncCalendarId);

      final outcome = await sync.sync();

      expect(outcome.status, SyncStatus.noCalendar);
      expect(await db.readSetting(SettingKeys.syncEnabled), 'false');
      // O app local continua intacto.
      await db.createTask(listId: listId, title: 'Ainda funciona');
      expect(
        (await db.allTasks()).map((t) => t.title),
        contains('Ainda funciona'),
      );
    });

    test('sem permissao: nao escreve nada', () async {
      provider.hasPermissions = false;
      final outcome = await sync.sync();

      expect(outcome.status, SyncStatus.noPermission);
      expect(envelopeEvent(), isNull);
    });
  });

  group('limite de tamanho', () {
    test('acima do limite trunca e marca a flag', () async {
      // Notas gordas o bastante para estourar os 7000 caracteres.
      for (var i = 0; i < 60; i++) {
        await db.createTask(
          listId: listId,
          title: 'Tarefa numero $i com um titulo razoavelmente comprido',
          notes: 'nota ${'x' * 200}',
        );
      }
      await sync.sync();

      final payload = readEnvelope()!;
      expect(payload.truncado, isTrue);
      expect(payload.encode().length,
          lessThanOrEqualTo(SyncPayload.maxDescriptionChars));
      // Notas caem primeiro; tarefas so depois.
      expect(payload.tarefas.every((t) => t.notas == null), isTrue);
      expect(payload.tarefas, isNotEmpty);
    });

    test('abaixo do limite nao trunca', () async {
      await db.createTask(listId: listId, title: 'Curta', notes: 'nota');
      await sync.sync();

      expect(readEnvelope()!.truncado, isFalse);
    });
  });

  group('o espelho da fase 4 nao muda', () {
    test('tarefa datada continua ganhando evento no calendario do usuario', () async {
      final id = await db.createTask(
        listId: listId,
        title: 'Consulta',
        dueDate: const PlainDate(2026, 10, 18),
      );
      final outcome = await mirror.sync(id);

      expect(outcome.status, MirrorStatus.created);
      final task = await db.findTask(id);
      expect(provider.events[task!.calendarEventId]!['calendarId'], '1');
    });
  });
}
