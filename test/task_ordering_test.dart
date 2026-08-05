import 'package:apptarefas/core/plain_date.dart';
import 'package:apptarefas/data/database.dart';
import 'package:apptarefas/ui/task_ordering.dart';
import 'package:flutter_test/flutter_test.dart';

/// A regra combinada: a ordem que eu arrastei manda, **menos** para prazo
/// estourado, que sobe. Esta e a unica parte da Home com logica de verdade,
/// entao ela e testada sem abrir tela nenhuma.
void main() {
  const hoje = PlainDate(2026, 8, 10);

  var contador = 0;
  Task tarefa({
    required int posicao,
    PlainDate? data,
    bool done = false,
    DateTime? concluidaEm,
    String? id,
  }) {
    contador++;
    return Task(
      id: id ?? 't$contador',
      listId: 'l1',
      title: 'tarefa $contador',
      done: done,
      dueDate: data,
      createdAt: DateTime.utc(2026, 1, 1).add(Duration(minutes: contador)),
      completedAt: concluidaEm,
      origem: 'app',
      sortOrder: posicao,
    );
  }

  setUp(() => contador = 0);

  group('pendentes', () {
    test('sem prazo nenhum, vale so a ordem que eu arrastei', () {
      final tarefas = [
        tarefa(posicao: 2, id: 'c'),
        tarefa(posicao: 0, id: 'a'),
        tarefa(posicao: 1, id: 'b'),
      ];

      expect(
        ordenarPendentes(tarefas, hoje).map((t) => t.id),
        ['a', 'b', 'c'],
      );
    });

    test('data futura nao fura a fila', () {
      // O ponto do combinado: quem decide o topo sou eu, nao a proximidade da
      // data. Uma tarefa para daqui a duas semanas fica onde eu deixei.
      final tarefas = [
        tarefa(posicao: 0, id: 'primeira'),
        tarefa(posicao: 1, id: 'com-data', data: const PlainDate(2026, 8, 24)),
      ];

      expect(
        ordenarPendentes(tarefas, hoje).map((t) => t.id),
        ['primeira', 'com-data'],
      );
    });

    test('vencida sobe para o topo mesmo arrastada para o fim', () {
      final tarefas = [
        tarefa(posicao: 0, id: 'normal'),
        tarefa(posicao: 1, id: 'outra'),
        tarefa(posicao: 9, id: 'vencida', data: const PlainDate(2026, 8, 1)),
      ];

      expect(
        ordenarPendentes(tarefas, hoje).map((t) => t.id),
        ['vencida', 'normal', 'outra'],
      );
    });

    test('vence hoje tambem sobe', () {
      final tarefas = [
        tarefa(posicao: 0, id: 'normal'),
        tarefa(posicao: 5, id: 'hoje', data: hoje),
      ];

      expect(ordenarPendentes(tarefas, hoje).first.id, 'hoje');
    });

    test('entre as urgentes, a mais atrasada vem primeiro', () {
      final tarefas = [
        tarefa(posicao: 0, id: 'hoje', data: hoje),
        tarefa(posicao: 1, id: 'semana-passada', data: const PlainDate(2026, 8, 3)),
        tarefa(posicao: 2, id: 'ontem', data: const PlainDate(2026, 8, 9)),
      ];

      expect(
        ordenarPendentes(tarefas, hoje).map((t) => t.id),
        ['semana-passada', 'ontem', 'hoje'],
      );
    });

    test('concluida nunca conta como urgente nem aparece', () {
      final tarefas = [
        tarefa(posicao: 0, id: 'aberta'),
        tarefa(
          posicao: 1,
          id: 'feita-e-vencida',
          data: const PlainDate(2026, 8, 1),
          done: true,
          concluidaEm: DateTime.utc(2026, 8, 2),
        ),
      ];

      expect(ordenarPendentes(tarefas, hoje).map((t) => t.id), ['aberta']);
      expect(exigeAtencao(tarefas[1], hoje), isFalse);
    });

    test('posicoes empatadas caem para a ordem de criacao', () {
      final primeira = tarefa(posicao: 0, id: 'antiga');
      final segunda = tarefa(posicao: 0, id: 'nova');

      expect(
        ordenarPendentes([segunda, primeira], hoje).map((t) => t.id),
        ['antiga', 'nova'],
      );
    });
  });

  group('concluidas', () {
    test('da mais recente para a mais antiga', () {
      final tarefas = [
        tarefa(
          posicao: 0,
          id: 'ontem',
          done: true,
          concluidaEm: DateTime.utc(2026, 8, 9),
        ),
        tarefa(
          posicao: 1,
          id: 'hoje',
          done: true,
          concluidaEm: DateTime.utc(2026, 8, 10),
        ),
        tarefa(
          posicao: 2,
          id: 'semana-passada',
          done: true,
          concluidaEm: DateTime.utc(2026, 8, 3),
        ),
      ];

      expect(
        ordenarConcluidas(tarefas).map((t) => t.id),
        ['hoje', 'ontem', 'semana-passada'],
      );
    });

    test('sem data de conclusao vai para o fim, nao some', () {
      final tarefas = [
        tarefa(posicao: 0, id: 'sem-data', done: true),
        tarefa(
          posicao: 1,
          id: 'com-data',
          done: true,
          concluidaEm: DateTime.utc(2026, 8, 3),
        ),
      ];

      expect(
        ordenarConcluidas(tarefas).map((t) => t.id),
        ['com-data', 'sem-data'],
      );
    });

    test('a Home corta nas 5 mais recentes', () {
      final tarefas = [
        for (var i = 0; i < 12; i++)
          tarefa(
            posicao: i,
            id: 'c$i',
            done: true,
            concluidaEm: DateTime.utc(2026, 8, 1).add(Duration(days: i)),
          ),
      ];

      final naHome = ordenarConcluidas(tarefas).take(concluidasNaHome);
      expect(naHome.map((t) => t.id), ['c11', 'c10', 'c9', 'c8', 'c7']);
    });
  });
}
