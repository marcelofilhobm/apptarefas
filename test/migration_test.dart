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

    // O seed criaria os tres grupos padrao por cima dos dados que ja existem.
    expect(await db.allLists(), hasLength(1));
    expect(await db.allTasks(), hasLength(2));
  });

  test('banco v1 vazio migra sem erro', () async {
    final db = AppDatabase.forTesting(v1Database(withData: false));
    addTearDown(db.close);

    expect(await db.allTasks(), isEmpty);
    expect(await db.allLists(), isEmpty);
  });

  test('banco novo nasce na v3 ja com os grupos do seed', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);

    expect(
      (await db.allLists()).map((l) => l.name),
      ['Casa', 'Trabalho', 'Faculdade'],
    );
    expect(await db.allTasks(), isEmpty);
    expect((await db.allLists()).every((l) => !l.collapsed), isTrue,
        reason: 'grupo novo nasce aberto');
  });

  group('migracao para a v3', () {
    test('grupo existente nasce expandido', () async {
      final db = AppDatabase.forTesting(v1Database());
      addTearDown(db.close);

      expect((await db.allLists()).every((l) => !l.collapsed), isTrue);
    });

    test('as tarefas ganham posicao na ordem em que ja apareciam', () async {
      // Antes da v3 a tela ordenava por data (nulas por ultimo) e depois por
      // criacao. Quem atualiza nao pode ver as tarefas embaralhadas, entao a
      // migracao congela exatamente essa ordem em sort_order.
      final db = AppDatabase.forTesting(
        NativeDatabase.memory(setup: (raw) {
          raw.execute('''
            CREATE TABLE task_lists (
              id TEXT NOT NULL, name TEXT NOT NULL, color_argb INTEGER NOT NULL,
              sort_order INTEGER NOT NULL, calendar_id TEXT NULL,
              PRIMARY KEY (id))''');
          // Schema da v2: ja tem `origem` e a tabela de eventos importados.
          raw.execute('''
            CREATE TABLE tasks (
              id TEXT NOT NULL,
              list_id TEXT NOT NULL REFERENCES task_lists(id) ON DELETE CASCADE,
              title TEXT NOT NULL, notes TEXT NULL,
              done INTEGER NOT NULL DEFAULT 0 CHECK (done IN (0, 1)),
              due_date TEXT NULL, calendar_id TEXT NULL,
              calendar_event_id TEXT NULL, created_at INTEGER NOT NULL,
              completed_at INTEGER NULL,
              origem TEXT NOT NULL DEFAULT 'app',
              PRIMARY KEY (id))''');
          raw.execute('''
            CREATE TABLE app_settings (
              key TEXT NOT NULL, value TEXT NOT NULL, PRIMARY KEY (key))''');
          raw.execute('''
            CREATE TABLE imported_events (
              event_id TEXT NOT NULL, imported_at INTEGER NOT NULL,
              PRIMARY KEY (event_id))''');
          raw.execute(
            "INSERT INTO task_lists VALUES ('l1', 'Casa', 1, 0, NULL)",
          );
          raw.execute(
            "INSERT INTO task_lists VALUES ('l2', 'Trabalho', 2, 1, NULL)",
          );
          // Inseridas fora de ordem de proposito.
          raw.execute("INSERT INTO tasks VALUES ('sem-data', 'l1', 'c', NULL, "
              "0, NULL, NULL, NULL, 1700000000, NULL, 'app')");
          raw.execute("INSERT INTO tasks VALUES ('depois', 'l1', 'b', NULL, "
              "0, '2026-09-01', NULL, NULL, 1700000001, NULL, 'app')");
          raw.execute("INSERT INTO tasks VALUES ('antes', 'l1', 'a', NULL, "
              "0, '2026-08-01', NULL, NULL, 1700000002, NULL, 'app')");
          // Outro grupo numera do zero de novo.
          raw.execute("INSERT INTO tasks VALUES ('outro', 'l2', 'x', NULL, "
              "0, NULL, NULL, NULL, 1700000003, NULL, 'app')");
          raw.execute('PRAGMA user_version = 2');
        }),
      );
      addTearDown(db.close);

      final porId = {for (final t in await db.allTasks()) t.id: t};
      expect(porId['antes']!.sortOrder, 0);
      expect(porId['depois']!.sortOrder, 1);
      expect(porId['sem-data']!.sortOrder, 2,
          reason: 'sem data ficava por ultimo antes da v3');
      expect(porId['outro']!.sortOrder, 0,
          reason: 'a numeracao recomeca em cada grupo');
    });

    test('pular direto da v1 para a v3 tambem funciona', () async {
      final db = AppDatabase.forTesting(v1Database());
      addTearDown(db.close);

      final tasks = await db.allTasks();
      expect(tasks, hasLength(2));
      expect(tasks.every((t) => t.origem == 'app'), isTrue);
      // t2 tem data e t1 nao, entao t2 vem primeiro.
      final porId = {for (final t in tasks) t.id: t};
      expect(porId['t2']!.sortOrder, 0);
      expect(porId['t1']!.sortOrder, 1);
    });
  });
}
