import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/database.dart';
import '../providers.dart';
import '../task_actions.dart';
import 'date_label.dart';
import 'mirror_feedback.dart';
import 'settings_screen.dart';
import 'task_edit_screen.dart';

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lists = ref.watch(listsProvider);
    final tasks = ref.watch(tasksProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Tarefas'),
        actions: [
          IconButton(
            icon: const Icon(Icons.settings_outlined),
            tooltip: 'Ajustes',
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const SettingsScreen()),
            ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _openNewTask(context, ref),
        icon: const Icon(Icons.add),
        label: const Text('Nova tarefa'),
      ),
      body: switch ((lists, tasks)) {
        (AsyncError(:final error), _) || (_, AsyncError(:final error)) =>
          _Message(text: 'Nao consegui abrir o banco: $error'),
        (AsyncData(value: final listRows), AsyncData(value: final taskRows)) =>
          _TaskBoard(lists: listRows, tasks: taskRows),
        _ => const Center(child: CircularProgressIndicator()),
      },
    );
  }

  Future<void> _openNewTask(BuildContext context, WidgetRef ref) async {
    final lists = ref.read(listsProvider).value ?? const [];
    if (lists.isEmpty) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TaskEditScreen(initialListId: lists.first.id),
      ),
    );
  }
}

class _TaskBoard extends StatelessWidget {
  const _TaskBoard({required this.lists, required this.tasks});

  final List<TaskList> lists;
  final List<Task> tasks;

  @override
  Widget build(BuildContext context) {
    if (lists.isEmpty) {
      return const _Message(text: 'Nenhuma lista ainda.');
    }
    if (tasks.isEmpty) {
      return const _Message(
        text: 'Nada por aqui.\nToque em "Nova tarefa" para comecar.',
      );
    }

    return ListView(
      padding: const EdgeInsets.only(bottom: 96),
      children: [
        for (final list in lists) ..._sectionFor(context, list),
      ],
    );
  }

  List<Widget> _sectionFor(BuildContext context, TaskList list) {
    final mine = tasks.where((t) => t.listId == list.id).toList();
    if (mine.isEmpty) return const [];

    final pending = mine.where((t) => !t.done).toList();
    final done = mine.where((t) => t.done).toList();

    return [
      _ListHeader(list: list, pendingCount: pending.length),
      for (final task in pending) _TaskTile(task: task),
      if (done.isNotEmpty)
        // Concluidas ficam recolhidas no fim da lista, fora do caminho.
        Theme(
          data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
          child: ExpansionTile(
            tilePadding: const EdgeInsets.symmetric(horizontal: 16),
            title: Text(
              'Concluidas (${done.length})',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: Theme.of(context).colorScheme.outline,
                  ),
            ),
            children: [for (final task in done) _TaskTile(task: task)],
          ),
        ),
    ];
  }
}

class _ListHeader extends StatelessWidget {
  const _ListHeader({required this.list, required this.pendingCount});

  final TaskList list;
  final int pendingCount;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 6),
      child: Row(
        children: [
          Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(
              color: Color(list.colorArgb),
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              list.name,
              style: theme.textTheme.titleSmall
                  ?.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
          Text(
            '$pendingCount',
            style: theme.textTheme.labelMedium
                ?.copyWith(color: theme.colorScheme.outline),
          ),
        ],
      ),
    );
  }
}

class _TaskTile extends ConsumerWidget {
  const _TaskTile({required this.task});

  final Task task;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final overdue = isOverdue(task.dueDate, done: task.done);

    return ListTile(
      leading: Checkbox(
        value: task.done,
        onChanged: (value) async {
          final outcome =
              await ref.read(taskActionsProvider).setDone(task.id, value!);
          if (context.mounted) showMirrorOutcome(context, outcome);
        },
      ),
      title: Text(
        task.title,
        style: task.done
            ? TextStyle(
                decoration: TextDecoration.lineThrough,
                color: theme.colorScheme.outline,
              )
            : null,
      ),
      subtitle: task.dueDate == null
          // Tarefa sem data nao ganha aviso nenhum: e um estado normal.
          ? null
          : Row(
              children: [
                Icon(
                  task.calendarEventId != null
                      ? Icons.event_available_outlined
                      : Icons.event_outlined,
                  size: 14,
                  color: overdue
                      ? theme.colorScheme.error
                      : theme.colorScheme.outline,
                ),
                const SizedBox(width: 4),
                Text(
                  dueDateLabel(task.dueDate!),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: overdue
                        ? theme.colorScheme.error
                        : theme.colorScheme.outline,
                    fontWeight: overdue ? FontWeight.w600 : null,
                  ),
                ),
              ],
            ),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => TaskEditScreen(taskId: task.id),
        ),
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text(
            text,
            textAlign: TextAlign.center,
            style: Theme.of(context)
                .textTheme
                .bodyMedium
                ?.copyWith(color: Theme.of(context).colorScheme.outline),
          ),
        ),
      );
}
