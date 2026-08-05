import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../data/database.dart';
import '../providers.dart';
import '../task_actions.dart';
import 'mirror_feedback.dart';
import 'task_edit_screen.dart';

/// Janelas de tempo do filtro. `null` em [dias] significa "tudo".
enum JanelaHistorico {
  semana('7 dias', 7),
  mes('30 dias', 30),
  trimestre('90 dias', 90),
  tudo('Tudo', null);

  const JanelaHistorico(this.rotulo, this.dias);
  final String rotulo;
  final int? dias;

  DateTime? get desde =>
      dias == null ? null : DateTime.now().subtract(Duration(days: dias!));
}

/// Tudo que ja foi concluido, que a tela inicial nao mostra mais.
///
/// A Home guarda so as ultimas de cada grupo para nao virar deposito; o
/// historico completo mora aqui, com filtros para achar as coisas.
class HistoryScreen extends ConsumerStatefulWidget {
  const HistoryScreen({super.key, this.initialListId});

  /// Ja abre filtrado por um grupo, quando se chega pelo link de um grupo.
  final String? initialListId;

  @override
  ConsumerState<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends ConsumerState<HistoryScreen> {
  JanelaHistorico _janela = JanelaHistorico.mes;
  bool _maisRecentesPrimeiro = true;
  String? _listId;

  @override
  void initState() {
    super.initState();
    _listId = widget.initialListId;
  }

  @override
  Widget build(BuildContext context) {
    final lists = ref.watch(listsProvider).value ?? const <TaskList>[];
    // Reler a cada mudanca nas tarefas mantem a tela viva quando algo e
    // desmarcado aqui mesmo.
    ref.watch(tasksProvider);

    final nomePorId = {for (final l in lists) l.id: l};

    return Scaffold(
      appBar: AppBar(
        title: const Text('Historico'),
        actions: [
          IconButton(
            icon: Icon(_maisRecentesPrimeiro
                ? Icons.arrow_downward
                : Icons.arrow_upward),
            tooltip: _maisRecentesPrimeiro
                ? 'Mais recentes primeiro'
                : 'Mais antigas primeiro',
            onPressed: () =>
                setState(() => _maisRecentesPrimeiro = !_maisRecentesPrimeiro),
          ),
        ],
      ),
      body: Column(
        children: [
          _Filtros(
            janela: _janela,
            listId: _listId,
            lists: lists,
            onJanela: (v) => setState(() => _janela = v),
            onLista: (v) => setState(() => _listId = v),
          ),
          const Divider(height: 1),
          Expanded(
            child: FutureBuilder<List<Task>>(
              future: ref.read(databaseProvider).completedTasks(
                    since: _janela.desde,
                    listId: _listId,
                    newestFirst: _maisRecentesPrimeiro,
                  ),
              builder: (context, snapshot) {
                if (!snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final concluidas = snapshot.data!;
                if (concluidas.isEmpty) {
                  return _Vazio(janela: _janela, filtrandoGrupo: _listId != null);
                }
                return ListView.builder(
                  itemCount: concluidas.length,
                  itemBuilder: (context, index) => _HistoryTile(
                    task: concluidas[index],
                    list: nomePorId[concluidas[index].listId],
                    // O cabecalho de dia so aparece quando o dia muda.
                    mostrarDia: index == 0 ||
                        !_mesmoDia(
                          concluidas[index].completedAt,
                          concluidas[index - 1].completedAt,
                        ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  static bool _mesmoDia(DateTime? a, DateTime? b) {
    if (a == null || b == null) return a == b;
    return a.year == b.year && a.month == b.month && a.day == b.day;
  }
}

class _Filtros extends StatelessWidget {
  const _Filtros({
    required this.janela,
    required this.listId,
    required this.lists,
    required this.onJanela,
    required this.onLista,
  });

  final JanelaHistorico janela;
  final String? listId;
  final List<TaskList> lists;
  final ValueChanged<JanelaHistorico> onJanela;
  final ValueChanged<String?> onLista;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          child: Row(
            children: [
              for (final opcao in JanelaHistorico.values)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(opcao.rotulo),
                    selected: janela == opcao,
                    onSelected: (_) => onJanela(opcao),
                  ),
                ),
            ],
          ),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
          child: Row(
            children: [
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                  label: const Text('Todos os grupos'),
                  selected: listId == null,
                  onSelected: (_) => onLista(null),
                ),
              ),
              for (final list in lists)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    avatar: CircleAvatar(
                      backgroundColor: Color(list.colorArgb),
                      radius: 6,
                    ),
                    label: Text(list.name),
                    selected: listId == list.id,
                    onSelected: (_) => onLista(list.id),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _HistoryTile extends ConsumerWidget {
  const _HistoryTile({
    required this.task,
    required this.list,
    required this.mostrarDia,
  });

  final Task task;
  final TaskList? list;
  final bool mostrarDia;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (mostrarDia)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
            child: Text(
              _diaLegivel(task.completedAt),
              style: theme.textTheme.labelMedium
                  ?.copyWith(color: theme.colorScheme.primary),
            ),
          ),
        ListTile(
          leading: Checkbox(
            value: true,
            // Desmarcar aqui devolve a tarefa para a lista, e recria o evento
            // no calendario se ela tiver data.
            onChanged: (_) async {
              final outcome =
                  await ref.read(taskActionsProvider).setDone(task.id, false);
              if (context.mounted) showMirrorOutcome(context, outcome);
            },
          ),
          title: Text(
            task.title,
            style: TextStyle(
              decoration: TextDecoration.lineThrough,
              color: theme.colorScheme.outline,
            ),
          ),
          subtitle: list == null
              ? null
              : Row(
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: Color(list!.colorArgb),
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(list!.name, style: theme.textTheme.bodySmall),
                  ],
                ),
          trailing: task.completedAt == null
              ? null
              : Text(
                  DateFormat('HH:mm').format(task.completedAt!),
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: theme.colorScheme.outline),
                ),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => TaskEditScreen(taskId: task.id),
            ),
          ),
        ),
      ],
    );
  }

  static String _diaLegivel(DateTime? at) {
    if (at == null) return 'Sem data de conclusao';
    return DateFormat("EEEE, d 'de' MMMM 'de' y", 'pt_BR').format(at);
  }
}

class _Vazio extends StatelessWidget {
  const _Vazio({required this.janela, required this.filtrandoGrupo});

  final JanelaHistorico janela;
  final bool filtrandoGrupo;

  @override
  Widget build(BuildContext context) {
    final periodo = janela == JanelaHistorico.tudo
        ? 'ainda'
        : 'nos ultimos ${janela.dias} dias';
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Text(
          filtrandoGrupo
              ? 'Nada concluido neste grupo $periodo.'
              : 'Nada concluido $periodo.',
          textAlign: TextAlign.center,
          style: Theme.of(context)
              .textTheme
              .bodyMedium
              ?.copyWith(color: Theme.of(context).colorScheme.outline),
        ),
      ),
    );
  }
}
