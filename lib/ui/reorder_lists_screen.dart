import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/database.dart';
import '../providers.dart';

/// Tela dedicada so para mudar a ordem dos grupos.
///
/// Separada da Home de proposito. Arrastar o cabecalho de um grupo la dentro
/// disputaria o gesto com o arrastar das tarefas, e a Home ficaria com dois
/// alvos de arrasto sobrepostos. Aqui cada linha e um grupo e so, entao o
/// gesto e obvio.
class ReorderListsScreen extends ConsumerWidget {
  const ReorderListsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lists = ref.watch(listsProvider).value ?? const <TaskList>[];
    final tasks = ref.watch(tasksProvider).value ?? const <Task>[];

    return Scaffold(
      appBar: AppBar(title: const Text('Ordenar grupos')),
      body: lists.isEmpty
          ? const Center(child: Text('Nenhum grupo ainda.'))
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  child: Text(
                    'Arraste para mudar a ordem. E nesta ordem que os grupos '
                    'aparecem na tela inicial.',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.outline,
                        ),
                  ),
                ),
                Expanded(
                  child: ReorderableListView.builder(
                    itemCount: lists.length,
                    // onReorderItem ja entrega o destino corrigido.
                    onReorderItem: (from, to) {
                      final reordenados = [...lists];
                      reordenados.insert(to, reordenados.removeAt(from));
                      ref
                          .read(databaseProvider)
                          .reorderLists([for (final l in reordenados) l.id]);
                    },
                    itemBuilder: (context, index) {
                      final list = lists[index];
                      final pendentes = tasks
                          .where((t) => t.listId == list.id && !t.done)
                          .length;
                      return ListTile(
                        key: ValueKey(list.id),
                        leading: Container(
                          width: 12,
                          height: 12,
                          decoration: BoxDecoration(
                            color: Color(list.colorArgb),
                            shape: BoxShape.circle,
                          ),
                        ),
                        title: Text(list.name),
                        subtitle: Text(
                          pendentes == 1
                              ? '1 tarefa pendente'
                              : '$pendentes tarefas pendentes',
                        ),
                        trailing: ReorderableDragStartListener(
                          index: index,
                          child: const Icon(Icons.drag_handle),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
    );
  }
}
