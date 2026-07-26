import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:file_selector/file_selector.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../core/plain_date.dart';
import 'database.dart';

/// Exporta e importa o banco inteiro como um JSON.
///
/// Nao e sync nem backup em nuvem — nada disso existe neste app. E so um
/// arquivo que voce manda para onde quiser pelo menu de compartilhar. Existe
/// porque o banco mora so no celular: sem isso, perder o aparelho e perder
/// todas as tarefas.
class BackupService {
  BackupService(this._db);

  final AppDatabase _db;

  static const int formatVersion = 1;

  Future<Map<String, Object?>> buildBackup() async {
    final lists = await _db.allLists();
    final tasks = await _db.allTasks();
    final settings = await _db.select(_db.appSettings).get();

    return {
      'formatVersion': formatVersion,
      'exportedAt': DateTime.now().toIso8601String(),
      'lists': [
        for (final l in lists)
          {
            'id': l.id,
            'name': l.name,
            'colorArgb': l.colorArgb,
            'sortOrder': l.sortOrder,
            'calendarId': l.calendarId,
          },
      ],
      'tasks': [
        for (final t in tasks)
          {
            'id': t.id,
            'listId': t.listId,
            'title': t.title,
            'notes': t.notes,
            'done': t.done,
            // Data como texto yyyy-MM-dd, igual ao banco: legivel e sem fuso.
            'dueDate': t.dueDate?.toString(),
            'calendarId': t.calendarId,
            'calendarEventId': t.calendarEventId,
            'createdAt': t.createdAt.toIso8601String(),
            'completedAt': t.completedAt?.toIso8601String(),
          },
      ],
      'settings': {for (final s in settings) s.key: s.value},
    };
  }

  /// Grava o JSON num arquivo temporario e abre o menu de compartilhar.
  /// Devolve o nome do arquivo gerado.
  Future<String> exportAndShare() async {
    final json = const JsonEncoder.withIndent('  ').convert(await buildBackup());
    final stamp = DateTime.now()
        .toIso8601String()
        .substring(0, 16)
        .replaceAll(RegExp('[:-]'), '')
        .replaceAll('T', '-');
    final name = 'tarefas-$stamp.json';

    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/$name');
    await file.writeAsString(json);

    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(file.path, mimeType: 'application/json')],
        subject: 'Backup do app de tarefas',
      ),
    );
    return name;
  }

  /// Abre o seletor de arquivos e restaura o backup escolhido.
  ///
  /// Substitui tudo: as listas e tarefas atuais sao apagadas. Os `eventId` do
  /// backup sao descartados de proposito, porque eles apontam para eventos do
  /// aparelho antigo. Rode o Reconciliar depois para recriar os espelhos.
  Future<ImportReport?> importFromFile() async {
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(label: 'backup', extensions: ['json']),
      ],
    );
    if (file == null) return null;
    return restoreFromJson(await file.readAsString());
  }

  Future<ImportReport> restoreFromJson(String source) async {
    final Object? decoded = jsonDecode(source);
    if (decoded is! Map<String, Object?>) {
      throw const FormatException('Arquivo nao parece um backup deste app.');
    }
    final version = decoded['formatVersion'];
    if (version != formatVersion) {
      throw FormatException(
        'Backup em formato $version, este app le o formato $formatVersion.',
      );
    }
    final lists = (decoded['lists'] as List?)?.cast<Map<String, Object?>>() ?? [];
    final tasks = (decoded['tasks'] as List?)?.cast<Map<String, Object?>>() ?? [];
    final settings = (decoded['settings'] as Map?)?.cast<String, Object?>() ?? {};

    await _db.transaction(() async {
      // Tasks primeiro: elas apontam para as listas.
      await _db.delete(_db.tasks).go();
      await _db.delete(_db.taskLists).go();
      await _db.delete(_db.appSettings).go();

      for (final l in lists) {
        await _db.into(_db.taskLists).insert(
              TaskListsCompanion.insert(
                id: l['id']! as String,
                name: l['name']! as String,
                colorArgb: (l['colorArgb'] as num?)?.toInt() ?? 0xFF2196F3,
                sortOrder: (l['sortOrder'] as num?)?.toInt() ?? 0,
                calendarId: Value(l['calendarId'] as String?),
              ),
            );
      }
      for (final t in tasks) {
        await _db.into(_db.tasks).insert(
              TasksCompanion.insert(
                id: t['id']! as String,
                listId: t['listId']! as String,
                title: t['title']! as String,
                notes: Value(t['notes'] as String?),
                done: Value(t['done'] as bool? ?? false),
                dueDate: Value(PlainDate.tryParse(t['dueDate'] as String?)),
                createdAt: DateTime.tryParse(t['createdAt'] as String? ?? '') ??
                    DateTime.now(),
                completedAt:
                    Value(DateTime.tryParse(t['completedAt'] as String? ?? '')),
              ),
            );
      }
      for (final entry in settings.entries) {
        await _db.writeSetting(entry.key, entry.value.toString());
      }
    });

    return ImportReport(lists: lists.length, tasks: tasks.length);
  }
}

class ImportReport {
  const ImportReport({required this.lists, required this.tasks});
  final int lists;
  final int tasks;
}
