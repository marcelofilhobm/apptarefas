import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../calendar/calendar_service.dart';
import '../core/app_time.dart';
import '../core/plain_date.dart';
import '../data/database.dart';
import '../providers.dart';
import '../task_actions.dart';
import 'date_label.dart';
import 'mirror_feedback.dart';

/// Cria uma tarefa (passando [initialListId]) ou edita uma existente
/// (passando [taskId]).
class TaskEditScreen extends ConsumerStatefulWidget {
  const TaskEditScreen({super.key, this.taskId, this.initialListId})
      : assert(
          taskId != null || initialListId != null,
          'precisa de uma tarefa para editar ou de uma lista para criar nela',
        );

  final String? taskId;
  final String? initialListId;

  bool get isNew => taskId == null;

  @override
  ConsumerState<TaskEditScreen> createState() => _TaskEditScreenState();
}

class _TaskEditScreenState extends ConsumerState<TaskEditScreen> {
  final _titleController = TextEditingController();
  final _notesController = TextEditingController();
  String? _listId;
  PlainDate? _dueDate;

  /// Os campos so sao populados uma vez a partir do banco; depois disso o que
  /// vale e o que esta na tela, senao o stream sobrescreveria o que o usuario
  /// esta digitando.
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _listId = widget.initialListId;
    _loaded = widget.isNew;
  }

  @override
  void dispose() {
    _titleController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  void _hydrate(Task task) {
    if (_loaded) return;
    _titleController.text = task.title;
    _notesController.text = task.notes ?? '';
    _listId = task.listId;
    _dueDate = task.dueDate;
    _loaded = true;
  }

  @override
  Widget build(BuildContext context) {
    final lists = ref.watch(listsProvider).value ?? const <TaskList>[];
    final task = widget.isNew
        ? null
        : ref.watch(taskProvider(widget.taskId!)).value;
    if (task != null) _hydrate(task);

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.isNew ? 'Nova tarefa' : 'Tarefa'),
        actions: [
          if (!widget.isNew)
            IconButton(
              icon: const Icon(Icons.delete_outline),
              tooltip: 'Apagar',
              onPressed: _confirmDelete,
            ),
        ],
      ),
      body: !_loaded
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
              children: [
                TextField(
                  controller: _titleController,
                  autofocus: widget.isNew,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                    labelText: 'Titulo',
                    border: OutlineInputBorder(),
                  ),
                  onSubmitted: (_) => _save(),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: _notesController,
                  maxLines: 4,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                    labelText: 'Notas',
                    alignLabelWithHint: true,
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 16),
                _ListPicker(
                  lists: lists,
                  value: _listId,
                  onChanged: (value) => setState(() => _listId = value),
                ),
                const SizedBox(height: 8),
                _DueDateField(
                  value: _dueDate,
                  onPick: _pickDate,
                  onClear: () => setState(() => _dueDate = null),
                ),
                const SizedBox(height: 16),
                _MirrorStatusCard(task: task, pendingDate: _dueDate),
              ],
            ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _save,
        icon: const Icon(Icons.check),
        label: const Text('Salvar'),
      ),
    );
  }

  Future<void> _pickDate() async {
    final now = today();
    final initial = (_dueDate ?? now).toUtcMidnight();
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      // Janela generosa; nao ha motivo para limitar tarefa pessoal.
      firstDate: DateTime.utc(now.year - 5),
      lastDate: DateTime.utc(now.year + 10),
      helpText: 'Vence em',
    );
    if (picked == null) return;
    setState(() => _dueDate = PlainDate.fromDateTime(picked));
  }

  Future<void> _save() async {
    final title = _titleController.text.trim();
    if (title.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('A tarefa precisa de um titulo.')),
      );
      return;
    }
    final listId = _listId;
    if (listId == null) return;
    final notes = _notesController.text.trim();

    final actions = ref.read(taskActionsProvider);
    final outcome = widget.isNew
        ? await actions.create(
            listId: listId,
            title: title,
            notes: notes.isEmpty ? null : notes,
            dueDate: _dueDate,
          )
        : await actions.save(
            widget.taskId!,
            title: title,
            notes: notes.isEmpty ? null : notes,
            listId: listId,
            dueDate: _dueDate,
          );

    if (!mounted) return;
    showMirrorOutcome(context, outcome);
    Navigator.of(context).pop();
  }

  Future<void> _confirmDelete() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Apagar tarefa?'),
        content: const Text(
          'A tarefa e o evento dela no calendario serao removidos.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Apagar'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await ref.read(taskActionsProvider).delete(widget.taskId!);
    if (mounted) Navigator.of(context).pop();
  }
}

class _ListPicker extends StatelessWidget {
  const _ListPicker({
    required this.lists,
    required this.value,
    required this.onChanged,
  });

  final List<TaskList> lists;
  final String? value;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) {
    return DropdownButtonFormField<String>(
      initialValue: lists.any((l) => l.id == value) ? value : null,
      decoration: const InputDecoration(
        labelText: 'Lista',
        border: OutlineInputBorder(),
      ),
      items: [
        for (final list in lists)
          DropdownMenuItem(
            value: list.id,
            child: Row(
              mainAxisSize: MainAxisSize.min,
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
                Text(list.name),
              ],
            ),
          ),
      ],
      onChanged: onChanged,
    );
  }
}

class _DueDateField extends StatelessWidget {
  const _DueDateField({
    required this.value,
    required this.onPick,
    required this.onClear,
  });

  final PlainDate? value;
  final VoidCallback onPick;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final date = value;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: const Icon(Icons.event_outlined),
      title: Text(date == null ? 'Sem data' : fullDateLabel(date)),
      subtitle: Text(
        date == null
            ? 'Fica so no app, nao vai para o calendario'
            : 'Vira um evento de dia inteiro',
        style: Theme.of(context).textTheme.bodySmall,
      ),
      trailing: date == null
          ? TextButton(onPressed: onPick, child: const Text('Definir'))
          : IconButton(
              icon: const Icon(Icons.close),
              tooltip: 'Remover data',
              onPressed: onClear,
            ),
      onTap: onPick,
    );
  }
}

/// Diz, em texto, onde a tarefa esta no calendario. E o unico lugar do app que
/// expoe o estado do espelho.
class _MirrorStatusCard extends ConsumerWidget {
  const _MirrorStatusCard({required this.task, required this.pendingDate});

  final Task? task;
  final PlainDate? pendingDate;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final calendars = ref.watch(writableCalendarsProvider).value;

    final (IconData icon, String text) = switch (task) {
      null when pendingDate == null => (
          Icons.event_busy_outlined,
          'Sem data: nao vai para o calendario.',
        ),
      null => (
          Icons.event_outlined,
          'Ao salvar, vira um evento de dia inteiro no calendario.',
        ),
      final t when t.calendarEventId != null => (
          Icons.event_available_outlined,
          'No calendario ${_calendarName(calendars, t.calendarId)}.',
        ),
      final t when t.dueDate != null => (
          Icons.sync_problem_outlined,
          'Tem data, mas ainda nao esta no calendario.',
        ),
      _ => (
          Icons.event_busy_outlined,
          'Sem data: nao esta no calendario.',
        ),
    };

    return Card(
      margin: EdgeInsets.zero,
      color: theme.colorScheme.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            Icon(icon, size: 20, color: theme.colorScheme.onSurfaceVariant),
            const SizedBox(width: 12),
            Expanded(
              child: Text(text, style: theme.textTheme.bodySmall),
            ),
          ],
        ),
      ),
    );
  }

  String _calendarName(List<DeviceCalendar>? calendars, String? id) {
    if (id == null) return 'padrao';
    final match = calendars?.where((c) => c.id == id).firstOrNull;
    return match?.name ?? id;
  }
}
