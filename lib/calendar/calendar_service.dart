import 'package:flutter/services.dart';

import '../core/all_day_window.dart';
import '../core/plain_date.dart';

/// Um calendario gravavel do aparelho.
class DeviceCalendar {
  const DeviceCalendar({
    required this.id,
    required this.name,
    required this.accountName,
    required this.isPrimary,
    this.colorArgb,
  });

  final String id;
  final String name;
  final String accountName;
  final bool isPrimary;
  final int? colorArgb;

  /// Rotulo curto para a UI: o nome da agenda mais a conta, quando as duas
  /// coisas nao sao a mesma.
  String get label =>
      accountName.isEmpty || accountName == name ? name : '$name  ($accountName)';

  factory DeviceCalendar.fromMap(Map<Object?, Object?> map) => DeviceCalendar(
        id: map['id']! as String,
        name: map['name'] as String? ?? '',
        accountName: map['accountName'] as String? ?? '',
        isPrimary: map['isPrimary'] as bool? ?? false,
        colorArgb: map['colorArgb'] as int?,
      );
}

/// Um evento como o provider devolveu, sem interpretacao.
class CalendarEvent {
  const CalendarEvent({
    required this.eventId,
    required this.calendarId,
    required this.title,
    required this.startUtcMillis,
    required this.allDay,
    required this.timeZone,
    this.description,
  });

  final String eventId;
  final String calendarId;
  final String? title;
  final int startUtcMillis;
  final bool allDay;
  final String? timeZone;

  /// Onde mora o payload da sincronizacao com o Claude.
  final String? description;

  /// O dia que este evento representa, pela regra de dia inteiro.
  PlainDate get date => dateFromAllDayStart(startUtcMillis);

  factory CalendarEvent.fromMap(Map<Object?, Object?> map) => CalendarEvent(
        eventId: map['eventId']! as String,
        calendarId: map['calendarId']! as String,
        title: map['title'] as String?,
        startUtcMillis: (map['startUtcMillis']! as num).toInt(),
        allDay: map['allDay'] as bool? ?? false,
        timeZone: map['timeZone'] as String?,
        description: map['description'] as String?,
      );
}

/// Erro vindo do Calendar Provider, ja com mensagem apresentavel.
class CalendarException implements Exception {
  CalendarException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Falamos com o calendario, e so com ele. Quem decide *quando* espelhar e o
/// [MirrorService]; aqui e so o acesso cru.
class CalendarService {
  CalendarService({MethodChannel? channel})
      : _channel =
            channel ?? const MethodChannel('br.com.marcelo.apptarefas/calendar');

  final MethodChannel _channel;

  Future<T> _call<T>(String method, [Map<String, Object?>? args]) async {
    try {
      return await _channel.invokeMethod<T>(method, args) as T;
    } on PlatformException catch (e) {
      throw CalendarException(e.message ?? 'falha ao falar com o calendario');
    } on MissingPluginException {
      throw CalendarException('calendario indisponivel nesta plataforma');
    }
  }

  Future<bool> hasPermissions() => _call<bool>('hasPermissions');

  /// Abre o dialogo do sistema. Devolve false se o usuario negar — e negar e um
  /// caminho normal, nao um erro.
  Future<bool> requestPermissions() => _call<bool>('requestPermissions');

  /// So calendarios em que da para escrever. Os somente-leitura, como o de
  /// feriados, ja vem filtrados do lado Android.
  Future<List<DeviceCalendar>> writableCalendars() async {
    final raw = await _call<List<Object?>>('listWritableCalendars');
    return raw
        .cast<Map<Object?, Object?>>()
        .map(DeviceCalendar.fromMap)
        .toList(growable: false);
  }

  Future<String> createAllDayEvent({
    required String calendarId,
    required String title,
    String? description,
    required PlainDate date,
  }) {
    final window = allDayWindowFor(date);
    return _call<String>('createEvent', {
      'calendarId': calendarId,
      'title': title,
      'description': description,
      'startUtcMillis': window.startUtcMillis,
      'endUtcMillis': window.endUtcMillis,
      'timeZone': AllDayWindow.timeZone,
    });
  }

  Future<bool> updateAllDayEvent({
    required String eventId,
    required String title,
    String? description,
    required PlainDate date,
  }) {
    final window = allDayWindowFor(date);
    return _call<bool>('updateEvent', {
      'eventId': eventId,
      'title': title,
      'description': description,
      'startUtcMillis': window.startUtcMillis,
      'endUtcMillis': window.endUtcMillis,
      'timeZone': AllDayWindow.timeZone,
    });
  }

  Future<bool> deleteEvent(String eventId) =>
      _call<bool>('deleteEvent', {'eventId': eventId});

  /// Todos os eventos de um calendario numa janela de dias.
  ///
  /// Lanca [CalendarException] se o provider falhar. Quem chama **precisa**
  /// tratar isso como "nao sei", nunca como "o calendario esta vazio" — e essa
  /// diferenca que impede o app de recriar o envelope por cima de uma consulta
  /// que so nao respondeu.
  Future<List<CalendarEvent>> queryEvents({
    required String calendarId,
    required PlainDate from,
    required PlainDate to,
  }) async {
    final raw = await _call<List<Object?>>('queryEvents', {
      'calendarId': calendarId,
      'fromUtcMillis': from.toUtcMidnight().millisecondsSinceEpoch,
      'toUtcMillis': to.toUtcMidnight().millisecondsSinceEpoch,
    });
    return raw
        .cast<Map<Object?, Object?>>()
        .map(CalendarEvent.fromMap)
        .toList(growable: false);
  }

  /// Nulo quando o evento nao existe mais no provider.
  Future<CalendarEvent?> getEvent(String eventId) async {
    final raw = await _channel.invokeMethod<Map<Object?, Object?>>(
      'getEvent',
      {'eventId': eventId},
    );
    return raw == null ? null : CalendarEvent.fromMap(raw);
  }
}
