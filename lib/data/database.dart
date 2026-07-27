import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:uuid/uuid.dart';

import '../core/plain_date.dart';
import 'tables.dart';

part 'database.g.dart';

const _uuid = Uuid();

/// Chaves da tabela [AppSettings].
class SettingKeys {
  /// "apagar evento ao concluir" — liga/desliga.
  static const deleteEventOnComplete = 'delete_event_on_complete';

  /// Calendario destino usado quando a lista da tarefa nao tem um proprio.
  static const defaultCalendarId = 'default_calendar_id';

  // --- sincronizacao com o Claude (fase 7) ---

  /// Toggle mestre. Desligado por padrao.
  static const syncEnabled = 'sync_enabled';

  /// Calendario dedicado ao transporte. Escolhido pelo usuario em Ajustes.
  static const syncCalendarId = 'sync_calendar_id';

  /// Cache do id do envelope. Sempre revalidado pelo titulo antes de usar.
  static const syncEnvelopeEventId = 'sync_envelope_event_id';

  /// Copia do ultimo payload escrito, para nao reescrever sem necessidade.
  static const syncLastPayload = 'sync_last_payload';

  static const syncLastAt = 'sync_last_at';
  static const syncLastImported = 'sync_last_imported';

  /// Quando o envelope precisou ser recriado, e quantas vezes seguidas ele
  /// apareceu sumido (recriamos so na segunda).
  static const syncEnvelopeRecreatedAt = 'sync_envelope_recreated_at';
  static const syncEnvelopeMissStreak = 'sync_envelope_miss_streak';

  /// Ultimo aviso da sincronizacao, mostrado em Ajustes ate ser dispensado.
  static const syncWarning = 'sync_warning';
}

@DriftDatabase(tables: [TaskLists, Tasks, AppSettings, ImportedEvents])
class AppDatabase extends _$AppDatabase {
  AppDatabase() : super(driftDatabase(name: 'apptarefas'));

  AppDatabase.forTesting(super.executor);

  @override
  int get schemaVersion => 2;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (m) async {
          await m.createAll();
          await _seed();
        },
        onUpgrade: (m, from, to) async {
          if (from < 2) {
            // Fase 7: origem da tarefa e o controle de eventos ja importados.
            await m.addColumn(tasks, tasks.origem);
            await m.createTable(importedEvents);
          }
        },
        beforeOpen: (details) async {
          // Sem isto o SQLite ignora o ON DELETE CASCADE de Tasks.listId.
          await customStatement('PRAGMA foreign_keys = ON');
        },
      );

  /// Estado inicial de um banco novo: os grupos mais comuns, vazios.
  ///
  /// Sem tarefas de exemplo de proposito — elas so dao trabalho de apagar. Os
  /// grupos vazios aparecem na tela inicial e servem de convite; quem nao usar
  /// um deles renomeia ou apaga.
  Future<void> _seed() async {
    const seeds = [
      ('Casa', 0xFF4CAF50),
      ('Trabalho', 0xFF2196F3),
      ('Faculdade', 0xFFFF9800),
    ];
    for (final (index, (name, color)) in seeds.indexed) {
      await into(taskLists).insert(
        TaskListsCompanion.insert(
          id: _uuid.v4(),
          name: name,
          colorArgb: color,
          sortOrder: index,
        ),
      );
    }
  }

  // ---------------------------------------------------------------- listas

  Stream<List<TaskList>> watchLists() =>
      (select(taskLists)..orderBy([(l) => OrderingTerm(expression: l.sortOrder)]))
          .watch();

  Future<List<TaskList>> allLists() =>
      (select(taskLists)..orderBy([(l) => OrderingTerm(expression: l.sortOrder)]))
          .get();

  Future<TaskList?> findList(String id) =>
      (select(taskLists)..where((l) => l.id.equals(id))).getSingleOrNull();

  Future<String> createList(String name, {int colorArgb = 0xFF2196F3}) async {
    final id = _uuid.v4();
    final maxOrder = await (selectOnly(taskLists)
          ..addColumns([taskLists.sortOrder.max()]))
        .map((row) => row.read(taskLists.sortOrder.max()))
        .getSingleOrNull();
    await into(taskLists).insert(
      TaskListsCompanion.insert(
        id: id,
        name: name,
        colorArgb: colorArgb,
        sortOrder: (maxOrder ?? -1) + 1,
      ),
    );
    return id;
  }

  Future<void> updateList(String id, {String? name, int? colorArgb}) =>
      (update(taskLists)..where((l) => l.id.equals(id))).write(
        TaskListsCompanion(
          name: name == null ? const Value.absent() : Value(name),
          colorArgb:
              colorArgb == null ? const Value.absent() : Value(colorArgb),
        ),
      );

  Future<void> setListCalendar(String id, String? calendarId) =>
      (update(taskLists)..where((l) => l.id.equals(id)))
          .write(TaskListsCompanion(calendarId: Value(calendarId)));

  /// Apaga a lista e, por cascata, as tarefas dela. Quem chama e responsavel
  /// por remover os eventos espelho antes — o banco nao sabe do calendario.
  Future<void> deleteList(String id) =>
      (delete(taskLists)..where((l) => l.id.equals(id))).go();

  // --------------------------------------------------------------- tarefas

  Stream<List<Task>> watchTasks() => (select(tasks)
        ..orderBy([
          (t) => OrderingTerm(expression: t.done),
          (t) => OrderingTerm(expression: t.dueDate.isNull()),
          (t) => OrderingTerm(expression: t.dueDate),
          (t) => OrderingTerm(expression: t.createdAt),
        ]))
      .watch();

  Stream<Task?> watchTask(String id) =>
      (select(tasks)..where((t) => t.id.equals(id))).watchSingleOrNull();

  Future<Task?> findTask(String id) =>
      (select(tasks)..where((t) => t.id.equals(id))).getSingleOrNull();

  Future<List<Task>> allTasks() => select(tasks).get();

  Future<List<Task>> tasksInList(String listId) =>
      (select(tasks)..where((t) => t.listId.equals(listId))).get();

  /// Tarefas que deveriam ter um evento espelho agora: tem data e nao estao
  /// concluidas. Base do Reconciliar.
  Future<List<Task>> tasksNeedingMirror() =>
      (select(tasks)..where((t) => t.dueDate.isNotNull() & t.done.equals(false)))
          .get();

  /// Tarefas que guardam um eventId mas nao deveriam mais ter evento: perderam
  /// a data ou foram concluidas. Sao os espelhos orfaos.
  Future<List<Task>> tasksWithStaleMirror() => (select(tasks)
        ..where((t) =>
            t.calendarEventId.isNotNull() &
            (t.dueDate.isNull() | t.done.equals(true))))
      .get();

  Future<String> createTask({
    required String listId,
    required String title,
    String? notes,
    PlainDate? dueDate,
    String origem = 'app',
  }) async {
    final id = _uuid.v4();
    await into(tasks).insert(
      TasksCompanion.insert(
        id: id,
        listId: listId,
        title: title,
        notes: Value(notes),
        dueDate: Value(dueDate),
        createdAt: DateTime.now(),
        origem: Value(origem),
      ),
    );
    return id;
  }

  /// Tarefas em aberto, que sao as unicas que entram no envelope. O que ja foi
  /// concluido nao interessa ao Claude.
  Future<List<Task>> openTasks() => (select(tasks)
        ..where((t) => t.done.equals(false))
        ..orderBy([
          (t) => OrderingTerm(expression: t.dueDate.isNull()),
          (t) => OrderingTerm(expression: t.dueDate),
          (t) => OrderingTerm(expression: t.createdAt),
        ]))
      .get();

  Future<bool> wasEventImported(String eventId) async =>
      await (select(importedEvents)..where((e) => e.eventId.equals(eventId)))
          .getSingleOrNull() !=
      null;

  Future<void> markEventImported(String eventId) =>
      into(importedEvents).insertOnConflictUpdate(
        ImportedEventsCompanion.insert(
          eventId: eventId,
          importedAt: DateTime.now(),
        ),
      );

  /// Um evento importado so precisa ser lembrado enquanto ele puder reaparecer
  /// numa consulta. Depois de uma semana, se ele ainda existe, e outro evento.
  Future<void> pruneImportedEvents() => (delete(importedEvents)
        ..where((e) => e.importedAt.isSmallerThanValue(
              DateTime.now().subtract(const Duration(days: 7)),
            )))
      .go();

  Future<void> updateTaskFields(
    String id, {
    String? title,
    Value<String?> notes = const Value.absent(),
    String? listId,
    Value<PlainDate?> dueDate = const Value.absent(),
  }) =>
      (update(tasks)..where((t) => t.id.equals(id))).write(
        TasksCompanion(
          title: title == null ? const Value.absent() : Value(title),
          notes: notes,
          listId: listId == null ? const Value.absent() : Value(listId),
          dueDate: dueDate,
        ),
      );

  Future<void> setDone(String id, bool done) =>
      (update(tasks)..where((t) => t.id.equals(id))).write(
        TasksCompanion(
          done: Value(done),
          completedAt: Value(done ? DateTime.now() : null),
        ),
      );

  /// Registra qual evento espelha esta tarefa. Passar nulo nos dois desliga o
  /// espelho.
  Future<void> setMirror(String id, String? calendarId, String? eventId) =>
      (update(tasks)..where((t) => t.id.equals(id))).write(
        TasksCompanion(
          calendarId: Value(calendarId),
          calendarEventId: Value(eventId),
        ),
      );

  Future<void> deleteTask(String id) =>
      (delete(tasks)..where((t) => t.id.equals(id))).go();

  // --------------------------------------------------------------- ajustes

  Stream<Map<String, String>> watchSettings() => select(appSettings)
      .watch()
      .map((rows) => {for (final row in rows) row.key: row.value});

  Future<String?> readSetting(String key) async {
    final row = await (select(appSettings)..where((s) => s.key.equals(key)))
        .getSingleOrNull();
    return row?.value;
  }

  Future<void> writeSetting(String key, String value) =>
      into(appSettings).insertOnConflictUpdate(
        AppSettingsCompanion.insert(key: key, value: value),
      );

  Future<void> deleteSetting(String key) =>
      (delete(appSettings)..where((s) => s.key.equals(key))).go();
}
