import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'calendar/mirror_service.dart';
import 'core/plain_date.dart';
import 'data/database.dart';
import 'providers.dart';

/// As acoes que a UI dispara sobre uma tarefa.
///
/// Cada uma grava no banco primeiro e so depois mexe no calendario. Nessa
/// ordem, se o calendario falhar a tarefa continua salva, que e o
/// comportamento que queremos: o app tem que servir como lista de tarefas
/// mesmo sem permissao nenhuma.
class TaskActions {
  TaskActions(this._db, this._mirror);

  final AppDatabase _db;
  final MirrorService _mirror;

  Future<MirrorOutcome> create({
    required String listId,
    required String title,
    String? notes,
    PlainDate? dueDate,
  }) async {
    final id = await _db.createTask(
      listId: listId,
      title: title,
      notes: notes,
      dueDate: dueDate,
    );
    // Sem data nao ha o que espelhar, entao nem chamamos o calendario.
    if (dueDate == null) return MirrorOutcome.unchanged;
    return _mirror.sync(id);
  }

  Future<MirrorOutcome> save(
    String id, {
    required String title,
    required String? notes,
    required String listId,
    required PlainDate? dueDate,
  }) async {
    await _db.updateTaskFields(
      id,
      title: title,
      notes: Value(notes),
      listId: listId,
      dueDate: Value(dueDate),
    );
    return _mirror.sync(id);
  }

  Future<MirrorOutcome> setDone(String id, bool done) async {
    await _db.setDone(id, done);
    return _mirror.sync(id);
  }

  /// Apaga a tarefa e, junto, o evento espelho dela.
  Future<void> delete(String id) async {
    final task = await _db.findTask(id);
    if (task?.calendarEventId != null) {
      await _db.updateTaskFields(id, dueDate: const Value(null));
      await _mirror.sync(id);
    }
    await _db.deleteTask(id);
  }

  /// Apaga o grupo e tudo que estava dentro dele.
  ///
  /// As tarefas saem uma a uma por [delete] em vez de irem pela cascata do
  /// banco: a cascata apagaria as linhas e deixaria os eventos espelho para
  /// sempre no calendario, porque o SQLite nao sabe que eles existem.
  Future<void> deleteListWithTasks(String listId) async {
    for (final task in await _db.tasksInList(listId)) {
      await delete(task.id);
    }
    await _db.deleteList(listId);
  }
}

final taskActionsProvider = Provider<TaskActions>(
  (ref) => TaskActions(
    ref.watch(databaseProvider),
    ref.watch(mirrorServiceProvider),
  ),
);
