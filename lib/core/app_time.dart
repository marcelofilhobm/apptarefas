import 'package:timezone/data/latest_10y.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import 'plain_date.dart';

/// O fuso em que o app decide o que e "hoje".
///
/// Fixo em Sao Paulo de proposito: se o celular estiver com outro fuso — em
/// viagem, ou so mal configurado — "vence hoje" continua significando hoje no
/// Rio, que e onde as tarefas acontecem. O Brasil nao tem mais horario de
/// verao, entao esse fuso e UTC-3 o ano inteiro e nao existe nenhum ramo de
/// codigo sazonal no app.
const String appTimeZoneName = 'America/Sao_Paulo';

tz.Location? _location;

/// Carrega o banco de fusos. Precisa rodar uma vez, no boot, antes de
/// [today] ser chamado.
void initAppTime() {
  tzdata.initializeTimeZones();
  _location = tz.getLocation(appTimeZoneName);
}

/// O dia de hoje em Sao Paulo.
PlainDate today() {
  final location = _location;
  if (location == null) {
    throw StateError('initAppTime() precisa rodar antes de today()');
  }
  final now = tz.TZDateTime.now(location);
  return PlainDate(now.year, now.month, now.day);
}
