import 'package:drift/drift.dart';

import '../core/plain_date.dart';

/// Guarda [PlainDate] como o texto `yyyy-MM-dd`.
///
/// De proposito nao usamos uma coluna de data/hora aqui: drift gravaria um
/// instante e devolveria ele convertido para o fuso do aparelho, e a data de
/// vencimento passaria a depender de onde o celular acha que esta. Como texto
/// ela nao depende de nada, e o backup fica legivel.
class PlainDateConverter extends TypeConverter<PlainDate, String> {
  const PlainDateConverter();

  @override
  PlainDate fromSql(String fromDb) => PlainDate.parse(fromDb);

  @override
  String toSql(PlainDate value) => value.toString();
}

class TaskLists extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  IntColumn get colorArgb => integer()();
  IntColumn get sortOrder => integer()();

  /// Calendario destino padrao desta lista. Nulo = usar o padrao global.
  TextColumn get calendarId => text().nullable()();

  /// Grupo recolhido na Home, mostrando so o cabecalho.
  ///
  /// Fica por grupo e e lembrado entre aberturas, de proposito: e assim que o
  /// proprio uso vira a preferencia. Quem quiser tudo recolhido por padrao usa
  /// "recolher tudo" uma vez e nao mexe mais.
  BoolColumn get collapsed => boolean().withDefault(const Constant(false))();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

class Tasks extends Table {
  TextColumn get id => text()();
  // customConstraint em vez de references(): a forma declarativa nao foi
  // resolvida pelo gerador e a chave estrangeira sumia do schema em silencio.
  // Escrita assim ela aparece no CREATE TABLE, e o NOT NULL precisa vir junto
  // porque customConstraint substitui as constraints geradas.
  TextColumn get listId => text().customConstraint(
        'NOT NULL REFERENCES task_lists(id) ON DELETE CASCADE',
      )();
  TextColumn get title => text()();
  TextColumn get notes => text().nullable()();
  BoolColumn get done => boolean().withDefault(const Constant(false))();

  /// Nulo = tarefa sem data. Ela fica so no banco local e nunca vai para o
  /// calendario.
  TextColumn get dueDate =>
      text().map(const PlainDateConverter()).nullable()();

  /// Os dois campos abaixo so ficam preenchidos enquanto existe um evento
  /// espelho de verdade no calendario.
  TextColumn get calendarId => text().nullable()();
  TextColumn get calendarEventId => text().nullable()();

  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get completedAt => dateTime().nullable()();

  /// 'app' ou 'claude'. So informativo: serve para a UI marcar o que chegou
  /// pela sincronizacao, e para eu conseguir depurar de onde veio uma tarefa.
  TextColumn get origem => text().withDefault(const Constant('app'))();

  /// Posicao escolhida a mao dentro do grupo, arrastando na Home.
  ///
  /// Manda na ordem da lista. A unica excecao e a tarefa vencida ou que vence
  /// hoje, que sobe para o topo do grupo mesmo assim — sem isso, um prazo
  /// arrastado para o fim sumiria de vista justamente no dia dele.
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// Eventos de entrada que ja viraram tarefa.
///
/// O app apaga o evento logo apos importar, entao no caminho feliz esta tabela
/// nem e consultada. Ela existe para o caminho infeliz: se a exclusao falhar
/// (sem rede, provider ocupado), o evento continua la e a proxima
/// sincronizacao o veria de novo. O `eventId` e uma chave exata — diferente de
/// um hash de titulo+data, ele nao funde duas tarefas propositalmente iguais.
class ImportedEvents extends Table {
  TextColumn get eventId => text()();
  DateTimeColumn get importedAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {eventId};
}

/// Ajustes do app, em chave/valor. Fica no mesmo banco para que o backup leve
/// tudo junto num arquivo so.
class AppSettings extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();

  @override
  Set<Column<Object>> get primaryKey => {key};
}
