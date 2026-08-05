import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/app_time.dart';
import '../core/plain_date.dart';
import '../data/database.dart';
import '../providers.dart';
import '../task_actions.dart';
import 'date_label.dart';
import 'history_screen.dart';
import 'mirror_feedback.dart';
import 'reorder_lists_screen.dart';
import 'settings_screen.dart';
import 'task_edit_screen.dart';
import 'task_ordering.dart';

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
          if (lists.value case final rows? when rows.isNotEmpty)
            IconButton(
              // Um botao so, que alterna. Se ha qualquer grupo aberto, recolhe
              // todos; se ja esta tudo recolhido, expande.
              icon: Icon(
                rows.every((l) => l.collapsed)
                    ? Icons.unfold_more
                    : Icons.unfold_less,
              ),
              tooltip: rows.every((l) => l.collapsed)
                  ? 'Expandir tudo'
                  : 'Recolher tudo',
              onPressed: () => ref
                  .read(databaseProvider)
                  .setAllListsCollapsed(!rows.every((l) => l.collapsed)),
            ),
          IconButton(
            icon: const Icon(Icons.history),
            tooltip: 'Historico',
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const HistoryScreen()),
            ),
          ),
          PopupMenuButton<String>(
            tooltip: 'Mais',
            onSelected: (value) => switch (value) {
              'novo' => createList(context, ref),
              'ordenar' => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const ReorderListsScreen(),
                  ),
                ),
              _ => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const SettingsScreen(),
                  ),
                ),
            },
            itemBuilder: (context) => const [
              PopupMenuItem(value: 'novo', child: Text('Novo grupo')),
              PopupMenuItem(value: 'ordenar', child: Text('Ordenar grupos')),
              PopupMenuItem(value: 'ajustes', child: Text('Ajustes')),
            ],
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
    // Toda tarefa pertence a um grupo, entao sem nenhum grupo nao ha onde
    // colocar ela: em vez de nao fazer nada, oferecemos criar o primeiro.
    if (lists.isEmpty) {
      await createList(context, ref);
      return;
    }
    await openNewTaskIn(context, lists.first.id);
  }
}

/// Abre o editor de tarefa nova ja dentro de [listId].
Future<void> openNewTaskIn(BuildContext context, String listId) =>
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TaskEditScreen(initialListId: listId),
      ),
    );

class _TaskBoard extends ConsumerWidget {
  const _TaskBoard({required this.lists, required this.tasks});

  final List<TaskList> lists;
  final List<Task> tasks;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (lists.isEmpty) return const _NoLists();

    final hoje = today();
    return CustomScrollView(
      slivers: [
        for (final list in lists) ..._sectionFor(context, ref, list, hoje),
        const SliverToBoxAdapter(child: SizedBox(height: 96)),
      ],
    );
  }

  List<Widget> _sectionFor(
    BuildContext context,
    WidgetRef ref,
    TaskList list,
    PlainDate hoje,
  ) {
    final doGrupo = tasks.where((t) => t.listId == list.id).toList();
    final pendentes = ordenarPendentes(doGrupo, hoje);

    final header = SliverToBoxAdapter(
      child: _ListHeader(list: list, pendingCount: pendentes.length),
    );
    if (list.collapsed) return [header];

    // Grupo vazio continua na tela. Escondendo ele, quem acabou de criar um
    // grupo novo nao veria nada acontecer e acharia que a criacao falhou.
    if (doGrupo.isEmpty) {
      return [
        header,
        const SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(36, 0, 16, 8),
            child: _Faded('Nenhuma tarefa aqui ainda.'),
          ),
        ),
      ];
    }

    // As que exigem atencao ficam fixas no topo e nao sao arrastaveis. Se
    // fossem, soltar uma tarefa normal acima delas faria a lista pular de
    // volta no redesenho, porque elas voltariam a subir — o arrastar
    // pareceria quebrado.
    final fixas = pendentes.where((t) => exigeAtencao(t, hoje)).toList();
    final moveis = pendentes.where((t) => !exigeAtencao(t, hoje)).toList();
    final concluidas = ordenarConcluidas(doGrupo);

    return [
      header,
      SliverList.builder(
        itemCount: fixas.length,
        itemBuilder: (context, index) => _TaskTile(task: fixas[index]),
      ),
      SliverReorderableList(
        itemCount: moveis.length,
        proxyDecorator: _arrastando,
        itemBuilder: (context, index) => _TaskTile(
          key: ValueKey(moveis[index].id),
          task: moveis[index],
          dragIndex: index,
        ),
        // onReorderItem ja entrega o destino corrigido para a remocao do item.
        onReorderItem: (from, to) {
          final reordenadas = [...moveis];
          reordenadas.insert(to, reordenadas.removeAt(from));
          ref
              .read(databaseProvider)
              .reorderTasks([for (final t in reordenadas) t.id]);
        },
      ),
      if (concluidas.isNotEmpty)
        SliverToBoxAdapter(
          child: _CompletedSection(concluidas: concluidas, list: list),
        ),
    ];
  }
}

/// As concluidas do grupo, recolhidas e limitadas as mais recentes.
///
/// O corte existe para a Home nao virar um deposito: depois de alguns meses de
/// uso, mostrar tudo aqui empurraria os grupos seguintes para fora da tela. O
/// resto continua inteiro no historico.
class _CompletedSection extends StatelessWidget {
  const _CompletedSection({required this.concluidas, required this.list});

  final List<Task> concluidas;
  final TaskList list;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final visiveis = concluidas.take(concluidasNaHome).toList();
    final escondidas = concluidas.length - visiveis.length;

    return Theme(
      data: theme.copyWith(dividerColor: Colors.transparent),
      child: ExpansionTile(
        tilePadding: const EdgeInsets.symmetric(horizontal: 16),
        title: Text(
          escondidas == 0
              ? 'Concluidas (${concluidas.length})'
              : 'Concluidas (ultimas ${visiveis.length} de ${concluidas.length})',
          style: theme.textTheme.bodyMedium
              ?.copyWith(color: theme.colorScheme.outline),
        ),
        children: [
          for (final task in visiveis) _TaskTile(task: task),
          if (escondidas > 0)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  icon: const Icon(Icons.history, size: 18),
                  label: Text('Ver as outras $escondidas no historico'),
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => HistoryScreen(initialListId: list.id),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _ListHeader extends ConsumerWidget {
  const _ListHeader({required this.list, required this.pendingCount});

  final TaskList list;
  final int pendingCount;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    return InkWell(
      // O cabecalho inteiro recolhe e expande: alvo grande, sem precisar
      // acertar a setinha.
      onTap: () => ref
          .read(databaseProvider)
          .setListCollapsed(list.id, !list.collapsed),
      // Segurar o cabecalho leva direto para a tela de ordenar grupos. E onde
      // a mao vai naturalmente quando se quer mover um grupo — arrastar aqui
      // mesmo nao da, porque o gesto ja e das tarefas.
      onLongPress: () => Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => const ReorderListsScreen()),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 20, 4, 6),
        child: Row(
          children: [
            Icon(
              list.collapsed ? Icons.chevron_right : Icons.expand_more,
              size: 20,
              color: theme.colorScheme.outline,
            ),
            const SizedBox(width: 4),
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
            IconButton(
              icon: const Icon(Icons.add, size: 20),
              tooltip: 'Nova tarefa em ${list.name}',
              visualDensity: VisualDensity.compact,
              onPressed: () => openNewTaskIn(context, list.id),
            ),
            PopupMenuButton<String>(
              icon: const Icon(Icons.more_vert, size: 20),
              tooltip: 'Opcoes do grupo',
              onSelected: (value) {
                if (value == 'rename') {
                  _rename(context, ref);
                } else {
                  _delete(context, ref);
                }
              },
              itemBuilder: (context) => const [
                PopupMenuItem(value: 'rename', child: Text('Renomear e cor')),
                PopupMenuItem(value: 'delete', child: Text('Apagar grupo')),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _rename(BuildContext context, WidgetRef ref) async {
    final result = await showListDialog(
      context,
      title: 'Editar grupo',
      initialName: list.name,
      initialColor: list.colorArgb,
    );
    if (result == null) return;
    await ref.read(databaseProvider).updateList(
          list.id,
          name: result.name,
          colorArgb: result.colorArgb,
        );
  }

  Future<void> _delete(BuildContext context, WidgetRef ref) async {
    final count = (ref.read(tasksProvider).value ?? const <Task>[])
        .where((t) => t.listId == list.id)
        .length;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Apagar "${list.name}"?'),
        content: Text(
          count == 0
              ? 'O grupo esta vazio.'
              : 'As $count tarefa(s) dentro dele sao apagadas junto, e os '
                  'eventos delas saem do calendario.',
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
    await ref.read(taskActionsProvider).deleteListWithTasks(list.id);
  }
}

/// Convite para criar o primeiro grupo. Sem grupo nao da nem para criar tarefa,
/// entao a tela vazia precisa levar para ca.
class _NoLists extends ConsumerWidget {
  const _NoLists();

  @override
  Widget build(BuildContext context, WidgetRef ref) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const _Faded(
                'Nenhum grupo ainda.\nOs grupos separam as tarefas por '
                'assunto: casa, trabalho, faculdade.',
                center: true,
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                icon: const Icon(Icons.add),
                label: const Text('Criar grupo'),
                onPressed: () => createList(context, ref),
              ),
            ],
          ),
        ),
      );
}

/// Cria um grupo, perguntando nome e cor.
Future<void> createList(BuildContext context, WidgetRef ref) async {
  final result = await showListDialog(context, title: 'Novo grupo');
  if (result == null) return;
  await ref
      .read(databaseProvider)
      .createList(result.name, colorArgb: result.colorArgb);
}

/// Cores oferecidas para os grupos. Poucas e bem distintas: a cor aqui serve
/// para bater o olho e achar o grupo, nao para decorar.
const listColors = [
  0xFF4CAF50,
  0xFF2196F3,
  0xFFFF9800,
  0xFFE91E63,
  0xFF9C27B0,
  0xFF607D8B,
];

Future<({String name, int colorArgb})?> showListDialog(
  BuildContext context, {
  required String title,
  String? initialName,
  int? initialColor,
}) =>
    showDialog<({String name, int colorArgb})>(
      context: context,
      builder: (context) => _ListDialog(
        title: title,
        initialName: initialName,
        initialColor: initialColor,
      ),
    );

class _ListDialog extends StatefulWidget {
  const _ListDialog({
    required this.title,
    this.initialName,
    this.initialColor,
  });

  final String title;
  final String? initialName;
  final int? initialColor;

  @override
  State<_ListDialog> createState() => _ListDialogState();
}

class _ListDialogState extends State<_ListDialog> {
  late final TextEditingController _name =
      TextEditingController(text: widget.initialName);
  late int _color = widget.initialColor ?? listColors.first;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _name,
            autofocus: true,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              labelText: 'Nome',
              hintText: 'Trabalho, Faculdade, Mercado...',
            ),
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _save(),
          ),
          const SizedBox(height: 20),
          Wrap(
            spacing: 12,
            children: [
              for (final color in listColors)
                GestureDetector(
                  onTap: () => setState(() => _color = color),
                  child: Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: Color(color),
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: _color == color
                            ? Theme.of(context).colorScheme.onSurface
                            : Colors.transparent,
                        width: 3,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: _name.text.trim().isEmpty ? null : _save,
          child: const Text('Salvar'),
        ),
      ],
    );
  }

  void _save() {
    final name = _name.text.trim();
    if (name.isEmpty) return;
    Navigator.of(context).pop((name: name, colorArgb: _color));
  }
}

class _Faded extends StatelessWidget {
  const _Faded(this.text, {this.center = false});

  final String text;
  final bool center;

  @override
  Widget build(BuildContext context) => Text(
        text,
        textAlign: center ? TextAlign.center : null,
        style: Theme.of(context)
            .textTheme
            .bodySmall
            ?.copyWith(color: Theme.of(context).colorScheme.outline),
      );
}

class _TaskTile extends ConsumerWidget {
  const _TaskTile({super.key, required this.task, this.dragIndex});

  final Task task;

  /// Posicao na lista arrastavel. Nulo quando a tarefa nao pode ser movida —
  /// concluidas e as que exigem atencao hoje.
  final int? dragIndex;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final overdue = isOverdue(task.dueDate, done: task.done);

    // O Material com cor explicita e obrigatorio, nao e enfeite. ListTile nao
    // pinta fundo proprio: ele conta com o Material do Scaffold. Ao arrastar,
    // o item e levantado para um Overlay e perde esse ancestral — sem um
    // Material aqui a tarefa fica transparente ("some") e o fundo padrao do
    // Flutter aparece como um bloco claro atras dela.
    return Material(
      color: theme.colorScheme.surface,
      child: ListTile(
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
        // Alca visivel em vez de segurar-e-adivinhar. O alvo tem 48px, que e o
        // minimo de area tocavel do Material — a versao anterior nao tinha
        // ponto nenhum para mirar.
        trailing: dragIndex == null
            ? null
            : ReorderableDragStartListener(
                index: dragIndex!,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Icon(
                    Icons.drag_indicator,
                    color: theme.colorScheme.outlineVariant,
                  ),
                ),
              ),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => TaskEditScreen(taskId: task.id),
          ),
        ),
      ),
    );
  }
}

/// Como a linha aparece enquanto esta sendo arrastada.
///
/// Sem isto o Flutter usa o decorador padrao, que envolve a linha num Material
/// de cor de tela cheia e faz o item parecer sumir. Aqui ela vira um cartao
/// elevado e levemente maior, entao da para ver o que esta na mao.
Widget _arrastando(Widget child, int index, Animation<double> animation) {
  return AnimatedBuilder(
    animation: animation,
    builder: (context, child) {
      final theme = Theme.of(context);
      final t = Curves.easeInOut.transform(animation.value);
      return Transform.scale(
        scale: 1 + 0.02 * t,
        child: Material(
          elevation: 6 * t,
          color: Color.lerp(
            theme.colorScheme.surface,
            theme.colorScheme.surfaceContainerHighest,
            t,
          ),
          borderRadius: BorderRadius.circular(12 * t),
          child: child,
        ),
      );
    },
    child: child,
  );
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
