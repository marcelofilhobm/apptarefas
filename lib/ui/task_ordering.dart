import '../core/plain_date.dart';
import '../data/database.dart';

/// Quantas concluidas a Home mostra por grupo. O resto fica no historico.
const int concluidasNaHome = 5;

/// A tarefa precisa de atencao hoje?
///
/// Vencida ou vencendo hoje. Concluida nunca precisa.
bool exigeAtencao(Task task, PlainDate hoje) =>
    !task.done && task.dueDate != null && task.dueDate! <= hoje;

/// A ordem das pendentes dentro de um grupo.
///
/// A ordem que o usuario montou arrastando manda — e o combinado: quem decide
/// o que vem primeiro e ele. A unica excecao e prazo estourado: tarefa vencida
/// ou que vence hoje sobe para o topo do grupo, senao um prazo arrastado para
/// o fim da lista sumiria de vista justamente no dia em que importa.
///
/// Entre as urgentes, a mais atrasada vem primeiro. Entre as demais, vale a
/// posicao escolhida a mao.
List<Task> ordenarPendentes(List<Task> doGrupo, PlainDate hoje) {
  final pendentes = doGrupo.where((t) => !t.done).toList();

  final urgentes = pendentes.where((t) => exigeAtencao(t, hoje)).toList()
    ..sort((a, b) {
      final porData = a.dueDate!.compareTo(b.dueDate!);
      return porData != 0 ? porData : a.sortOrder.compareTo(b.sortOrder);
    });

  final resto = pendentes.where((t) => !exigeAtencao(t, hoje)).toList()
    ..sort((a, b) {
      final porPosicao = a.sortOrder.compareTo(b.sortOrder);
      return porPosicao != 0 ? porPosicao : a.createdAt.compareTo(b.createdAt);
    });

  return [...urgentes, ...resto];
}

/// As concluidas de um grupo, da mais recente para a mais antiga.
List<Task> ordenarConcluidas(List<Task> doGrupo) {
  final concluidas = doGrupo.where((t) => t.done).toList()
    ..sort((a, b) {
      // Tarefa concluida antes desta versao pode nao ter completedAt. Ela vai
      // para o fim, em vez de sumir ou estourar.
      final quandoA = a.completedAt;
      final quandoB = b.completedAt;
      if (quandoA == null && quandoB == null) return 0;
      if (quandoA == null) return 1;
      if (quandoB == null) return -1;
      return quandoB.compareTo(quandoA);
    });
  return concluidas;
}
