import 'package:flutter/material.dart';

import '../calendar/mirror_service.dart';

/// Mostra o resultado do espelho no calendario, mas so quando ha problema.
///
/// Sucesso e silencioso de proposito: a tarefa aparecer no calendario e o
/// esperado, nao uma novidade que mereca uma barra na tela toda vez.
void showMirrorOutcome(BuildContext context, MirrorOutcome outcome) {
  if (!outcome.isProblem) return;
  final messenger = ScaffoldMessenger.of(context);
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(
    SnackBar(
      content: Text(outcome.message ?? 'Nao consegui atualizar o calendario.'),
      behavior: SnackBarBehavior.floating,
      duration: const Duration(seconds: 5),
    ),
  );
}
