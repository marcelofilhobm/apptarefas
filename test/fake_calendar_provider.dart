import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Um Calendar Provider de mentira, ligado no lugar do Android de verdade.
///
/// Imita as coisas que o provider real faz e que importam para nos:
///
/// 1. Em evento de dia inteiro ele **forca** `EVENT_TIMEZONE` para UTC e trunca
///    `DTSTART`/`DTEND` para a fronteira de dia em UTC. E essa normalizacao que
///    joga o evento para o dia anterior quando o app grava meia-noite local em
///    vez de meia-noite UTC.
/// 2. Ele devolve nulo para um evento apagado, que e o caso de quando o usuario
///    remove o evento pelo app do Google Calendar.
/// 3. Ele pode simplesmente falhar. [failQueries] existe para provar que o app
///    nao confunde "a consulta falhou" com "o calendario esta vazio".
class FakeCalendarProvider {
  FakeCalendarProvider({this.hasPermissions = true});

  static const channel = MethodChannel('br.com.marcelo.apptarefas/calendar');

  bool hasPermissions;
  int permissionRequests = 0;

  /// Quando ligado, `insert` recusa. Serve para testar caminho de erro.
  bool failWrites = false;

  /// Quando ligado, `queryEvents` lanca — provider indisponivel.
  bool failQueries = false;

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
    {
      'id': '9',
      'name': '[SYNC] Claude',
      'accountName': 'marcelo@gmail.com',
      'isPrimary': false,
      'colorArgb': 0xFF9C27B0,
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

  /// Coloca um evento no calendario sem passar pelo app, como se tivesse vindo
  /// da nuvem. E assim que os testes simulam o Claude escrevendo.
  String seedEvent({
    required String calendarId,
    required String title,
    String? description,
    required DateTime utcMidnight,
  }) {
    final id = (_nextId++).toString();
    events[id] = {
      'eventId': id,
      'calendarId': calendarId,
      'title': title,
      'description': description,
      'startUtcMillis': _truncateToUtcDay(utcMidnight.millisecondsSinceEpoch),
      'endUtcMillis': _truncateToUtcDay(
        utcMidnight.add(const Duration(days: 1)).millisecondsSinceEpoch,
      ),
      'allDay': true,
      'timeZone': 'UTC',
    };
    return id;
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
          throw PlatformException(
              code: 'calendar_error', message: 'provider recusou');
        }
        final id = (_nextId++).toString();
        events[id] = _normalize(args, id);
        return id;

      case 'updateEvent':
        final id = args['eventId']! as String;
        final existing = events[id];
        if (existing == null) return false;
        events[id] =
            _normalize(args, id, calendarId: existing['calendarId'] as String);
        return true;

      case 'deleteEvent':
        return events.remove(args['eventId']) != null;

      case 'getEvent':
        return events[args['eventId']];

      case 'queryEvents':
        if (failQueries) {
          throw PlatformException(
            code: 'calendar_error',
            message: 'provider indisponivel',
          );
        }
        final calendarId = args['calendarId']! as String;
        final from = (args['fromUtcMillis']! as num).toInt();
        final to = (args['toUtcMillis']! as num).toInt();
        return events.values.where((e) {
          final start = e['startUtcMillis']! as int;
          return e['calendarId'] == calendarId && start >= from && start < to;
        }).toList();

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
        'description': args['description'],
        'startUtcMillis':
            _truncateToUtcDay((args['startUtcMillis']! as num).toInt()),
        'endUtcMillis':
            _truncateToUtcDay((args['endUtcMillis']! as num).toInt()),
        'allDay': true,
        // O provider ignora o que foi mandado e crava UTC.
        'timeZone': 'UTC',
      };
}
