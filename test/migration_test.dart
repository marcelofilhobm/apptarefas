import 'package:apptarefas/core/plain_date.dart';
import 'package:apptarefas/data/database.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

/// A fase 7 subiu o schema para a v2. Quem ja tem o app instalado abre um banco
/// v1 na primeira vez que atualizar, e a migracao precisa aproveitar os dados
/// que ja estao la. Se ela falhar, o app quebra ao abrir e o usuario perde
/// tudo — por isso este teste monta um banco v1 de verdade e abre por cima.
void main() {
  /// O schema exatamente como ele era na v1, antes de `origem` e da tabela de
  /// eventos importados existirem.
  NativeDatabase v1Database({bool withData = true}) =>
      NativeDatabase.memory(setup: (db) {
        db.execute('''
          CREATE TABLE task_lists (
            id TEXT NOT NULL,
            name TEXT NOT NULL,
            color_argb INTEGER NOT NULL,
            sort_order INTEGER NOT NULL,
            calendar_id TEXT NULL,
            PRIMARY KEY (id)
          )''');
        db.execute('''
          CREATE TABLE tasks (
            id TEXT NOT NULL,
            list_id TEXT NOT NULL REFERENCES task_lists(id) ON DELETE CASCADE,
            title TEXT NOT NULL,
            notes TEXT NULL,
            done INTEGER NOT NULL DEFAULT 0 CHECK (done IN (0, 1)),
            due_date TEXT NULL,
            calendar_id TEXT NULL,
            calendar_event_id TEXT NULL,
            created_at INTEGER NOT NULL,
            completed_at INTEGER NULL,
            PRIMARY KEY (id)
          )''');
        db.execute('''
          CREATE TABLE app_settings (
            key TEXT NOT NULL,
            value TEXT NOT NULL,
            PRIMARY KEY (key)
          )''');

        if (withData) {
          db.execute(
            "INSERT INTO task_lists VALUES ('l1', 'Tarefas de casa', 1, 0, NULL)",
          );
          db.execute(
            "INSERT INTO tasks VALUES ('t1', 'l1', 'Trocar chuveirao', "
            "'nota antiga', 0, NULL, NULL, NULL, 1700000000, NULL)",
          );
          db.execute(
            "INSERT INTO tasks VALUES ('t2', 'l1', 'Pagar IPTU', NULL, 0, "
            "'2026-08-03', '1', '55', 1700000001, NULL)",
          );
          db.execute(
            "INSERT INTO app_settings VALUES "
            "('delete_event_on_complete', 'false')",
          );
        }
        db.execute('PRAGMA user_version = 1');
      });

  test('migrar da v1 preserva listas, tarefas e ajustes', () async {
    final db = AppDatabase.forTesting(v1Database());
    addTearDown(db.close);

    final lists = await db.allLists();
    expect(lists.single.name, 'Tarefas de casa');

    final tasks = await db.allTasks();
    expect(tasks, hasLength(2));

    final semData = tasks.firstWhere((t) => t.id == 't1');
    expect(semData.title, 'Trocar chuveirao');
    expect(semData.notes, 'nota antiga');
    expect(semData.dueDate, isNull);

    final comData = tasks.firstWhere((t) => t.id == 't2');
    expect(comData.dueDate, const PlainDate(2026, 8, 3));
    expect(comData.calendarEventId, '55',
        reason: 'o espelho da fase 4 nao pode se perder na migracao');

    expect(
      await db.readSetting(SettingKeys.deleteEventOnComplete),
      'false',
    );
  });

  test('tarefa que ja existia vira origem "app"', () async {
    final db = AppDatabase.forTesting(v1Database());
    addTearDown(db.close);

    expect((await db.allTasks()).every((t) => t.origem == 'app'), isTrue);
  });

  test('a tabela de eventos importados passa a existir', () async {
    final db = AppDatabase.forTesting(v1Database());
    addTearDown(db.close);

    expect(await db.wasEventImported('123'), isFalse);
    await db.markEventImported('123');
    expect(await db.wasEventImported('123'), isTrue);
  });

  test('migrar nao roda o seed por cima do banco existente', () async {
    final db = AppDatabase.forTesting(v1Database());
    addTearDown(db.close);

    // O seed criaria uma segunda lista "Tarefas de casa" e duas tarefas novas.
    expect(await db.allLists(), hasLength(1));
    expect(await db.allTasks(), hasLength(2));
  });

  test('banco v1 vazio migra sem erro', () async {
    final db = AppDatabase.forTesting(v1Database(withData: false));
    addTearDown(db.close);

    expect(await db.allTasks(), isEmpty);
    expect(await db.allLists(), isEmpty);
  });

  test('banco novo nasce na v2 ja com o seed', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);

    expect((await db.allLists()).single.name, 'Tarefas de casa');
    expect(await db.allTasks(), hasLength(2));
    expect((await db.allTasks()).every((t) => t.origem == 'app'), isTrue);
  });
}
