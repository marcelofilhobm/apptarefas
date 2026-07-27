import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers.dart';
import 'sync_service.dart';

/// Dispara a sincronizacao quando o app abre e a cada volta do segundo plano.
///
/// O debounce existe porque alternar de app e barato e frequente: sem ele, ir
/// ate o Google Calendar conferir uma tarefa e voltar dispararia uma escrita
/// nova a cada ida e volta.
class SyncOnResume extends ConsumerStatefulWidget {
  const SyncOnResume({super.key, required this.child});

  final Widget child;

  static const Duration debounce = Duration(seconds: 60);

  @override
  ConsumerState<SyncOnResume> createState() => _SyncOnResumeState();
}

class _SyncOnResumeState extends ConsumerState<SyncOnResume>
    with WidgetsBindingObserver {
  DateTime? _lastRun;
  bool _running = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybeSync());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _maybeSync();
  }

  Future<void> _maybeSync() async {
    if (_running) return;
    final last = _lastRun;
    if (last != null &&
        DateTime.now().difference(last) < SyncOnResume.debounce) {
      return;
    }
    _running = true;
    try {
      final outcome = await ref.read(syncServiceProvider).sync();
      _lastRun = DateTime.now();
      // Sincronizacao automatica e silenciosa no sucesso. Problema aparece em
      // Ajustes, que e onde o usuario pode fazer algo a respeito — nao vale
      // interromper quem so abriu o app para marcar uma tarefa.
      if (outcome.status != SyncStatus.disabled && outcome.imported > 0) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('${outcome.imported} tarefa(s) do Claude.')),
        );
      }
    } finally {
      _running = false;
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
