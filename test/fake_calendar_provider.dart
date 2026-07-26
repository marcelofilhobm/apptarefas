import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Um Calendar Provider de mentira, ligado no lugar do Android de verdade.
///
/// Imita duas coisas que o provider real faz e que importam para nos:
///
/// 1. Em evento de dia inteiro ele **forca** `EVENT_TIMEZONE` para UTC e trunca
///    `DTSTART`/`DTEND` para a fronteira de dia em UTC. E essa normalizacao que
///    joga o evento para o dia anterior quando o app grava meia-noite local em
///    vez de meia-noite UTC.
/// 2. Ele devolve nulo para um evento apagado, que e o caso de quando o usuario
///    remove o evento pelo app do Google Calendar.
class FakeCalendarProvider {
  FakeCalendarProvider({this.hasPermissions = true});

  static const channel = MethodChannel('br.com.marcelo.apptarefas/calendar');

  bool hasPermissions;
  int permissionRequests = 0;

  /// Quando ligado, o `insert` recusa. Serve para testar caminho de erro.
  bool failWrites = false;

  final Map<String, Map<String, Object?>> events = {};
  List<Map<String, Object?>> calendars = [
    {
      'id': '1',
      'name': 'marcelo@gmail.com',
      'accountName': 'marcelo@gmail.com',
      'isPrimary': true,
      'colorArgb': 0xFF3F51B5,
    },
    {
      'id': '2',
      'name': 'Casa',
      'accountName': 'marcelo@gmail.com',
      'isPrimary': false,
      'colorArgb': 0xFF4CAF50,
    },
  ];

  int _nextId = 100;

  void install() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, _handle);
  }

  void uninstall() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  }

  /// A normalizacao do provider real: dia inteiro sempre vira meia-noite UTC.
  static int _truncateToUtcDay(int millis) =>
      (millis ~/ Duration.millisecondsPerDay) * Duration.millisecondsPerDay;

  Future<Object?> _handle(MethodCall call) async {
    final args = (call.arguments as Map?)?.cast<String, Object?>() ?? {};

    switch (call.method) {
      case 'hasPermissions':
        return hasPermissions;

      case 'requestPermissions':
        permissionRequests++;
        return hasPermissions;

      case 'listWritableCalendars':
        if (!hasPermissions) return <Map<String, Object?>>[];
        return calendars;

      case 'createEvent':
        if (failWrites) {
          throw PlatformException(code: 'calendar_error', message: 'provider recusou');
        }
        final id = (_nextId++).toString();
        events[id] = _normalize(args, id);
        return id;

      case 'updateEvent':
        final id = args['eventId']! as String;
        final existing = events[id];
        if (existing == null) return false;
        events[id] = _normalize(args, id, calendarId: existing['calendarId'] as String);
        return true;

      case 'deleteEvent':
        return events.remove(args['eventId']) != null;

      case 'getEvent':
        return events[args['eventId']];

      default:
        throw MissingPluginException(call.method);
    }
  }

  Map<String, Object?> _normalize(
    Map<String, Object?> args,
    String eventId, {
    String? calendarId,
  }) =>
      {
        'eventId': eventId,
        'calendarId': calendarId ?? args['calendarId'] as String,
        'title': args['title'],
        'startUtcMillis': _truncateToUtcDay((args['startUtcMillis']! as num).toInt()),
        'endUtcMillis': _truncateToUtcDay((args['endUtcMillis']! as num).toInt()),
        'allDay': true,
        // O provider ignora o que foi mandado e crava UTC.
        'timeZone': 'UTC',
      };
}
