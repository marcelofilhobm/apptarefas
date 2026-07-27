import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../calendar/calendar_service.dart';
import '../data/database.dart';
import '../providers.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    // Ajustes e um dos dois lugares onde faz sentido pedir a permissao: o
    // usuario veio justamente mexer na integracao com o calendario.
    WidgetsBinding.instance.addPostFrameCallback((_) => _ensurePermission());
  }

  Future<void> _ensurePermission() async {
    final calendar = ref.read(calendarServiceProvider);
    if (await calendar.hasPermissions()) return;
    await calendar.requestPermissions();
    if (!mounted) return;
    ref.invalidate(calendarPermissionProvider);
    ref.invalidate(writableCalendarsProvider);
    await ref.read(mirrorServiceProvider).ensureDefaultCalendar();
  }

  @override
  Widget build(BuildContext context) {
    final permission = ref.watch(calendarPermissionProvider).value ?? false;
    final calendars = ref.watch(writableCalendarsProvider);
    final lists = ref.watch(listsProvider).value ?? const <TaskList>[];
    final deleteOnComplete = ref.watch(deleteEventOnCompleteProvider);
    final defaultCalendarId = ref.watch(defaultCalendarIdProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Ajustes')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          if (!permission) const _PermissionBanner(),
          const _SectionTitle('Calendario'),
          calendars.when(
            loading: () => const ListTile(title: Text('Procurando calendarios...')),
            error: (e, _) => ListTile(
              title: const Text('Nao consegui listar os calendarios'),
              subtitle: Text('$e'),
            ),
            data: (available) => _CalendarSettings(
              calendars: available,
              lists: lists,
              defaultCalendarId: defaultCalendarId,
              onDefaultChanged: (id) => ref
                  .read(databaseProvider)
                  .writeSetting(SettingKeys.defaultCalendarId, id),
              onListCalendarChanged: (listId, calendarId) =>
                  ref.read(databaseProvider).setListCalendar(listId, calendarId),
            ),
          ),
          SwitchListTile(
            value: deleteOnComplete,
            title: const Text('Apagar evento ao concluir'),
            subtitle: const Text(
              'Ao marcar a tarefa como feita, o evento sai do calendario.',
            ),
            onChanged: (value) => ref.read(databaseProvider).writeSetting(
                  SettingKeys.deleteEventOnComplete,
                  value.toString(),
                ),
          ),
          ListTile(
            leading: const Icon(Icons.sync),
            title: const Text('Reconciliar'),
            subtitle: const Text(
              'Varre as tarefas com data e conserta evento faltando ou sobrando.',
            ),
            enabled: !_busy,
            onTap: _reconcile,
          ),
          const Divider(height: 32),
          _SyncSettings(
            busy: _busy,
            calendars: calendars.value ?? const [],
            settings: ref.watch(settingsProvider).value ?? const {},
            onToggle: (value) => ref
                .read(databaseProvider)
                .writeSetting(SettingKeys.syncEnabled, value.toString()),
            onCalendarChanged: (id) => ref
                .read(databaseProvider)
                .writeSetting(SettingKeys.syncCalendarId, id),
            onSyncNow: _syncNow,
            onRebuild: _rebuildEnvelope,
            onDismissWarning: () =>
                ref.read(databaseProvider).deleteSetting(SettingKeys.syncWarning),
          ),
          const Divider(height: 32),
          const _SectionTitle('Backup'),
          ListTile(
            leading: const Icon(Icons.upload_file_outlined),
            title: const Text('Exportar tarefas'),
            subtitle: const Text(
              'Gera um arquivo .json e abre o menu de compartilhar.',
            ),
            enabled: !_busy,
            onTap: _export,
          ),
          ListTile(
            leading: const Icon(Icons.download_outlined),
            title: const Text('Importar backup'),
            subtitle: const Text('Substitui tudo que esta no app hoje.'),
            enabled: !_busy,
            onTap: _import,
          ),
          const Divider(height: 32),
          const _SectionTitle('Sobre'),
          const ListTile(
            leading: Icon(Icons.info_outline),
            title: Text('Como funciona a integracao'),
            subtitle: Text(
              'As tarefas com data viram eventos de dia inteiro no calendario '
              'do proprio Android, que o app do Google Calendar sincroniza com '
              'a sua conta. Nao ha login, servidor nem custo. Tarefas sem data '
              'ficam so aqui.',
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _guard(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _reconcile() => _guard(() async {
        final report = await ref.read(mirrorServiceProvider).reconcile();
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(report.summary)),
        );
      });

  // O proprio SyncService guarda o aviso da rodada; aqui so mostramos o
  // resultado imediato de quem apertou o botao.
  Future<void> _syncNow() => _guard(() async {
        final outcome = await ref.read(syncServiceProvider).sync(force: true);
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(outcome.warning ?? outcome.summary)),
        );
      });

  Future<void> _rebuildEnvelope() => _guard(() async {
        final outcome = await ref.read(syncServiceProvider).rebuildEnvelope();
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(outcome.warning ?? outcome.summary)),
        );
      });

  Future<void> _export() => _guard(() async {
        try {
          await ref.read(backupServiceProvider).exportAndShare();
        } catch (e) {
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Nao consegui exportar: $e')),
          );
        }
      });

  Future<void> _import() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Importar backup?'),
        content: const Text(
          'Todas as listas e tarefas atuais serao substituidas pelas do '
          'arquivo. Os eventos ja criados no calendario nao sao apagados; rode '
          'o Reconciliar depois para alinhar tudo.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Importar'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    await _guard(() async {
      try {
        final report = await ref.read(backupServiceProvider).importFromFile();
        if (!mounted || report == null) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Importado: ${report.lists} lista(s), ${report.tasks} tarefa(s).',
            ),
          ),
        );
      } catch (e) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Nao consegui importar: $e')),
        );
      }
    });
  }
}

/// A seccao da sincronizacao com o Claude.
///
/// O toggle so liga quando ha um calendario dedicado escolhido, porque o
/// envelope carrega os titulos de todas as tarefas em aberto e nao deve ser
/// despejado num calendario que o usuario usa para outra coisa.
class _SyncSettings extends StatelessWidget {
  const _SyncSettings({
    required this.busy,
    required this.calendars,
    required this.settings,
    required this.onToggle,
    required this.onCalendarChanged,
    required this.onSyncNow,
    required this.onRebuild,
    required this.onDismissWarning,
  });

  final bool busy;
  final List<DeviceCalendar> calendars;
  final Map<String, String> settings;
  final ValueChanged<bool> onToggle;
  final ValueChanged<String> onCalendarChanged;
  final VoidCallback onSyncNow;
  final VoidCallback onRebuild;
  final VoidCallback onDismissWarning;

  bool get _enabled => settings[SettingKeys.syncEnabled] == 'true';
  String? get _calendarId => settings[SettingKeys.syncCalendarId];
  String? get _warning => settings[SettingKeys.syncWarning];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final lastAt = DateTime.tryParse(settings[SettingKeys.syncLastAt] ?? '');
    final lastImported = settings[SettingKeys.syncLastImported];
    final recreatedAt =
        DateTime.tryParse(settings[SettingKeys.syncEnvelopeRecreatedAt] ?? '');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _SectionTitle('Sincronizar com o Claude'),
        if (_warning != null)
          Container(
            margin: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: theme.colorScheme.errorContainer,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _warning!,
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: theme.colorScheme.onErrorContainer),
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: onDismissWarning,
                    child: const Text('Ok, entendi'),
                  ),
                ),
              ],
            ),
          ),
        SwitchListTile(
          value: _enabled,
          title: const Text('Sincronizar com o Claude'),
          subtitle: Text(
            _calendarId == null
                ? 'Crie um calendario so para isso no Google Calendar e '
                    'escolha ele abaixo.'
                : 'Suas tarefas em aberto ficam num evento deste calendario, '
                    'para o Claude ler e mandar tarefas de volta.',
          ),
          onChanged: _calendarId == null ? null : onToggle,
        ),
        ListTile(
          leading: const Icon(Icons.sync_alt),
          title: const Text('Calendario da sincronizacao'),
          subtitle: calendars.isEmpty
              ? const Text('Nenhum calendario gravavel disponivel.')
              : DropdownButton<String>(
                  isExpanded: true,
                  value: calendars.any((c) => c.id == _calendarId)
                      ? _calendarId
                      : null,
                  hint: const Text('Escolher'),
                  items: [
                    for (final calendar in calendars)
                      DropdownMenuItem(
                        value: calendar.id,
                        child: Text(
                          calendar.label,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (id) => id == null ? null : onCalendarChanged(id),
                ),
        ),
        ListTile(
          leading: const Icon(Icons.sync),
          title: const Text('Sincronizar agora'),
          subtitle: Text(
            lastAt == null
                ? 'Nunca sincronizado.'
                : 'Ultima vez: ${_formatStamp(lastAt)}'
                    '${lastImported == null || lastImported == '0' ? '' : ' — $lastImported importada(s)'}',
          ),
          enabled: !busy && _calendarId != null,
          onTap: onSyncNow,
        ),
        ListTile(
          leading: const Icon(Icons.build_outlined),
          title: const Text('Reconstruir envelope'),
          subtitle: Text(
            recreatedAt == null
                ? 'Reescreve o estado do zero, se o JSON for editado na mao.'
                : 'Reescreve o estado do zero. Ultima recriacao: '
                    '${_formatStamp(recreatedAt)}',
          ),
          enabled: !busy && _calendarId != null,
          onTap: onRebuild,
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          child: Text(
            'Nunca compartilhe esse calendario: ele contem o titulo de todas '
            'as suas tarefas em aberto.',
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.outline),
          ),
        ),
      ],
    );
  }

  String _formatStamp(DateTime at) =>
      DateFormat("d/MM 'as' HH:mm", 'pt_BR').format(at);
}

class _CalendarSettings extends StatelessWidget {
  const _CalendarSettings({
    required this.calendars,
    required this.lists,
    required this.defaultCalendarId,
    required this.onDefaultChanged,
    required this.onListCalendarChanged,
  });

  final List<DeviceCalendar> calendars;
  final List<TaskList> lists;
  final String? defaultCalendarId;
  final ValueChanged<String> onDefaultChanged;
  final void Function(String listId, String? calendarId) onListCalendarChanged;

  @override
  Widget build(BuildContext context) {
    if (calendars.isEmpty) {
      return const ListTile(
        leading: Icon(Icons.event_busy_outlined),
        title: Text('Nenhum calendario gravavel'),
        subtitle: Text(
          'Sem permissao, ou a conta so tem calendarios somente-leitura.',
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          leading: const Icon(Icons.event_outlined),
          title: const Text('Calendario padrao'),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Agenda que recebe os eventos dos grupos que nao escolheram '
                'uma propria.',
              ),
              _CalendarDropdown(
                calendars: calendars,
                value: defaultCalendarId,
                includeInherit: false,
                onChanged: (id) => onDefaultChanged(id!),
              ),
            ],
          ),
        ),
        if (lists.isNotEmpty) ...[
          const _SectionTitle('Agenda por grupo'),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
            child: Text(
              'Cada grupo de tarefas pode mandar seus eventos para uma agenda '
              'diferente — trabalho numa, casa noutra. "Usar o padrao" segue a '
              'agenda escolhida acima.',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.outline,
                  ),
            ),
          ),
        ],
        for (final list in lists)
          ListTile(
            leading: Container(
              width: 12,
              height: 12,
              margin: const EdgeInsets.only(top: 4),
              decoration: BoxDecoration(
                color: Color(list.colorArgb),
                shape: BoxShape.circle,
              ),
            ),
            title: Text(list.name),
            subtitle: _CalendarDropdown(
              calendars: calendars,
              value: list.calendarId,
              includeInherit: true,
              onChanged: (id) => onListCalendarChanged(list.id, id),
            ),
          ),
      ],
    );
  }
}

class _CalendarDropdown extends StatelessWidget {
  const _CalendarDropdown({
    required this.calendars,
    required this.value,
    required this.includeInherit,
    required this.onChanged,
  });

  final List<DeviceCalendar> calendars;
  final String? value;
  final bool includeInherit;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) {
    final known = calendars.any((c) => c.id == value);
    return DropdownButton<String?>(
      isExpanded: true,
      value: known ? value : null,
      hint: Text(includeInherit ? 'Usar o padrao' : 'Escolher'),
      items: [
        if (includeInherit)
          const DropdownMenuItem(value: null, child: Text('Usar o padrao')),
        for (final calendar in calendars)
          DropdownMenuItem(
            value: calendar.id,
            child: Text(calendar.label, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: onChanged,
    );
  }
}

class _PermissionBanner extends ConsumerWidget {
  const _PermissionBanner();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    return Container(
      margin: const EdgeInsets.all(16),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: theme.colorScheme.errorContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Sem permissao de calendario',
            style: theme.textTheme.titleSmall?.copyWith(
              color: theme.colorScheme.onErrorContainer,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'O app continua funcionando como lista de tarefas. So o espelho no '
            'calendario fica desligado.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onErrorContainer,
            ),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () async {
                await ref.read(calendarServiceProvider).requestPermissions();
                ref.invalidate(calendarPermissionProvider);
                ref.invalidate(writableCalendarsProvider);
                await ref.read(mirrorServiceProvider).ensureDefaultCalendar();
              },
              child: const Text('Permitir'),
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
        child: Text(
          text,
          style: Theme.of(context).textTheme.labelLarge?.copyWith(
                color: Theme.of(context).colorScheme.primary,
              ),
        ),
      );
}
