# Tarefas

App de tarefas pessoal para Android. Tarefas com ou sem data; as que tem data
viram evento de dia inteiro no seu Google Calendar.

Sem servidor, sem login, sem conta de desenvolvedor, sem mensalidade. Tudo mora
no celular.

---

## Como instalar no celular

Voce nao precisa instalar Flutter nem o SDK do Android. O APK e construido de
graca pelo GitHub Actions a cada push.

1. Abra a aba **Actions** do repositorio e espere o build **APK** terminar
   (uns 5 minutos).
2. Se o push foi para `main`, o APK tambem aparece em **Releases** — esse e o
   caminho mais facil: abra a pagina de Releases **pelo navegador do celular**,
   baixe o `.apk` e toque nele.
   Se preferir pegar pela aba Actions, o arquivo vem dentro de um `.zip`.
3. Na primeira instalacao o Android vai pedir para autorizar "instalar apps
   desconhecidos" para o navegador. Autorize e continue.

Instalando por USB, se preferir: `adb install tarefas-1.0.0-1.apk`.

### A chave de assinatura — configure uma vez

O Android so deixa atualizar um app por cima do outro se **os dois estiverem
assinados com a mesma chave**. Se a chave mudar, instalar a versao nova falha
com "app nao instalado", e a unica saida seria desinstalar — apagando todas as
suas tarefas.

A chave **nao fica no repositorio**. O workflow remonta ela no runner a partir de
quatro GitHub Secrets. Para configurar, va em
**Settings → Secrets and variables → Actions → New repository secret** e crie:

| Secret | Conteudo |
|---|---|
| `ANDROID_KEYSTORE_BASE64` | a keystore inteira, em base64, numa linha so |
| `ANDROID_KEYSTORE_PASSWORD` | a senha da keystore |
| `ANDROID_KEY_ALIAS` | `tarefas` |
| `ANDROID_KEY_PASSWORD` | a mesma senha da keystore |

Enquanto esses secrets nao existirem, o build **continua funcionando**: o APK sai
assinado com a chave de debug. Ele instala e roda normalmente para voce
experimentar, mas cada build tem uma chave diferente, entao nao serve para
atualizar por cima. O workflow avisa isso, e o passo "Conferir a assinatura"
imprime a impressao digital de quem assinou — ela tem que ser sempre a mesma
entre builds.

#### Como conferir se o APK saiu com a chave certa

**Do jeito rapido, sem abrir log:** abra o build na aba **Actions**. Se o build
estiver verde e **nao** tiver a tarja amarela de aviso no topo, foi a chave de
release. Senha ou alias errados fariam o passo "Build do APK assinado" quebrar e
o build ficaria vermelho, entao verde e sem aviso ja responde.

**Do jeito exato:** abra o passo "Conferir a assinatura" e compare a impressao
digital. Cuidado com o formato — as duas ferramentas escrevem o mesmo valor de
jeitos diferentes, e da para achar que mudou quando nao mudou. O `apksigner`, que
roda no CI, usa minusculo sem separador; o `keytool`, que gerou a chave, usa
maiusculo com dois-pontos:

```
apksigner:  V2 Signer: certificate SHA-256 digest: d2e594e96a55dc8c...
keytool:    SHA256: D2:E5:94:E9:6A:55:DC:8C:...
```

O rotulo do apksigner acompanha o esquema de assinatura usado. Como o APK sai
so com assinatura v2, a linha comeca com `V2 Signer:` — e nao com `Signer #1`,
que e o formato da assinatura v1 (JAR).

Para imprimir a impressao digital a partir do `.jks` que voce guardou, e ter com
o que comparar sem depender do CI:

```bash
keytool -list -v -keystore tarefas.jks -alias tarefas | grep SHA256
```

Para gerar uma keystore nova, se um dia precisar:

```bash
keytool -genkeypair -v -keystore tarefas.jks -alias tarefas \
  -keyalg RSA -keysize 4096 -validity 36500 \
  -dname "CN=Tarefas, OU=Uso pessoal, O=Uso pessoal, L=Rio de Janeiro, ST=RJ, C=BR"
base64 -w0 tarefas.jks    # o conteudo de ANDROID_KEYSTORE_BASE64
```

**Guarde o arquivo `.jks` fora do repositorio, num lugar que voce nao perca.**
Sem ele voce nao consegue mais atualizar o app instalado, so reinstalar do zero.

Para compilar assinado na sua propria maquina, crie `android/key.properties`
(ele e ignorado pelo git) apontando para a keystore:

```properties
storeFile=keystore/tarefas.jks
storePassword=...
keyAlias=tarefas
keyPassword=...
```

### Atualizar depois, sem perder as tarefas

Com a chave de release configurada, e so instalar o APK novo por cima: o Android
atualiza no lugar e o banco continua intacto, porque a assinatura e a mesma e o
`applicationId` nao muda.

Para gerar uma versao nova, suba o `version:` do `pubspec.yaml`
(`1.0.0+1` → `1.0.1+2`: o numero depois do `+` **tem** que aumentar) e faca
push. O build sai sozinho.

O unico jeito de perder as tarefas e desinstalar o app. Antes de fazer isso,
exporte um backup em **Ajustes → Exportar tarefas**.

---

## O que o app faz

- **Grupos** para separar as tarefas por assunto. Um app novo ja abre com Casa,
  Trabalho e Faculdade, vazios; da para criar, renomear, trocar a cor e apagar
  pela propria tela inicial (o `+` no cabecalho cria tarefa direto no grupo).
  Apagar um grupo apaga as tarefas dele junto, e os eventos correspondentes
  saem do calendario.
- Tarefas com titulo e notas, cada uma dentro de um grupo.
- Tarefa **sem data**: fica so no app. Nao aparece no calendario, e nao ganha
  nenhum aviso por isso — e um estado normal, nao uma pendencia.
- Tarefa **com data**: vira um evento de dia inteiro no calendario escolhido.
  - Mudou a data → o mesmo evento se move, nao duplica.
  - Tirou a data → o evento e apagado.
  - Concluiu a tarefa → o evento e apagado (da para desligar em Ajustes).
- **Uma agenda por grupo** (em Ajustes): cada grupo pode mandar seus eventos
  para uma agenda diferente do Google — trabalho numa, casa noutra. Quem nao
  escolher usa o calendario padrao.
- **Recolher grupo**: tocar no cabecalho recolhe e expande, e o app lembra por
  grupo. Ha tambem "recolher tudo / expandir tudo" no topo. Nao existe um
  padrao imposto: quem quiser tudo fechado recolhe tudo uma vez e pronto, quem
  quiser tudo aberto so nao mexe.
- **Arrastar para ordenar**: cada tarefa movivel tem uma **alca** (⠿) na
  direita — arraste por ela para mudar a ordem dentro do grupo. Para mudar a
  ordem entre os grupos, segure o cabecalho de um grupo (ou use "Ordenar
  grupos" no menu). E voce quem decide o que vem primeiro.
- **Historico** das concluidas: a tela inicial guarda so as 5 ultimas de cada
  grupo, e o resto fica no historico, com filtro por periodo e por grupo e a
  ordem invertivel.
- **Reconciliar** (em Ajustes): varre tudo e conserta evento que faltou ou que
  sobrou — util se voce apagou algo direto no app do Google Calendar.
- **Exportar / importar** um `.json` com tudo, para nao depender de um aparelho
  so.
- **Sincronizar com o Claude** (opcional, desligado por padrao) — veja abaixo.
- Tema claro e escuro, seguindo o sistema.

Negar a permissao de calendario nao quebra nada: o app continua funcionando
inteiro como lista de tarefas offline, so o espelho fica desligado.

---

## Sincronizar com o Claude

Opcional e desligado por padrao. Serve para o Claude **ler suas tarefas e criar
tarefas novas** — inclusive **sem data** — continuando sem servidor, sem login e
sem custo.

### Como ligar

1. No Google Calendar, crie um calendario novo so para isso (o nome nao
   importa; algo como `[SYNC] Claude` ajuda a lembrar).
2. No app, em **Ajustes → Sincronizar com o Claude**, escolha esse calendario e
   ligue o toggle.
3. No Claude, dê acesso ao seu Google Calendar.

O app sincroniza sozinho toda vez que abre (com uma pausa de 60s entre
rodadas, para alternar de app nao virar escrita atras de escrita), e tem um
botao "Sincronizar agora".

> **Nunca compartilhe esse calendario.** O titulo de todas as suas tarefas em
> aberto fica escrito ali, em texto puro.

### Como funciona: dois canais, um dono cada

| Canal | Evento | Quem escreve | Quem le |
|---|---|---|---|
| Estado | um so, `[SYNC] Estado`, ancorado em 01/01/2026 | o app | o Claude |
| Entrada | um por tarefa, `[NOVA] <titulo>` | o Claude | o app, que apaga depois |

O estado vai no campo **descricao** do evento, como JSON. Tarefa sem data entra
normalmente — e justamente por isso o transporte e um envelope de texto, e nao
um evento por tarefa: uma agenda e uma grade de dias, e tarefa sem data nao tem
onde ser desenhada.

Para o Claude criar uma tarefa, ele cria um evento `[NOVA] Comprar cimento` no
mesmo calendario. A data do evento vira a data da tarefa; o dia-ancora
(01/01/2026) significa "sem data". Opcionalmente a descricao pode trazer
`{"lista": "...", "notas": "...", "data": "AAAA-MM-DD" ou null}`. O proprio
payload do envelope carrega essas instrucoes num campo `comoEnviar`, entao o
Claude descobre o protocolo lendo o evento — nao e preciso explicar toda vez.

### Por que dois canais, e nao um envelope so

Esta foi a correcao mais importante em cima da ideia original, que usava **um
unico evento** com uma fila `entrada` dentro do mesmo JSON. Isso poe **dois
escritores no mesmo objeto, sem trava**, e perde tarefa em silencio:

1. O Claude escreve `entrada: [X]` na nuvem.
2. Antes de descer para o celular, o app abre, le a versao **antiga** (sem X),
   nao importa nada e reescreve a descricao com `entrada: []`.
3. A escrita do app vence no merge. **X sumiu, sem erro e sem aviso.**

Nenhuma checagem resolve isso de dentro: verificar depois da escrita apenas
**confirma** a perda. Com os canais separados o problema deixa de existir por
construcao — nenhum objeto tem dois donos. Um evento `[NOVA]` so e apagado
depois de a tarefa estar salva no banco, e a ordem da sincronizacao e sempre
**importar a entrada antes de reescrever o estado**.

De quebra isso simplificou o resto: a chave de deduplicacao passou a ser o
`eventId` do evento, que e exata — um hash de `titulo|lista|data` fundiria duas
tarefas propositalmente iguais ("Ligar pro medico" duas vezes vira uma so).

### O que acontece quando algo dá errado

- **Consulta ao calendario falha** → aborta. Consulta que falhou nao e
  calendario vazio; confundir as duas faria o app recriar o envelope por cima de
  um provider que so estava indisponivel, gerando duplicata.
- **Envelope apagado** → nenhuma tarefa se perde, porque o envelope so carrega
  estado, reconstruivel a partir do banco. O app so recria depois de **duas**
  rodadas sem achar, e avisa.
- **Dois envelopes** → usa o mais recente e **nao apaga nenhum** (apagar evento
  sem confirmacao e irreversivel), avisando para voce remover o extra na mao.
- **JSON editado na mao e quebrado** → o app nao sobrescreve. Use
  **Reconstruir envelope** em Ajustes. A entrada continua sendo importada
  normalmente nesse meio tempo.
- **Payload de versao mais nova** → nao escreve nada e avisa.
- **Calendario sumiu** → desliga a sincronizacao e avisa. Nao escolhe outro
  calendario sozinho: despejar os titulos das suas tarefas numa agenda que voce
  nao escolheu seria pior do que nao sincronizar.
- **Payload passa de 7000 caracteres** (a descricao do Google Calendar comporta
  ~8000) → derruba primeiro as **notas**, e so depois tarefas inteiras, marcando
  `"truncado": true`. Perder uma nota e menos grave que sumir com a existencia
  de uma tarefa.

Os avisos ficam guardados em Ajustes ate voce dispensar — inclusive os das
sincronizacoes automaticas, que rodam sem ninguem olhando.

---

## As decisoes de arquitetura

### Duas camadas, e o banco local manda

| Camada | Onde vive | O que tem |
|---|---|---|
| Tarefas | SQLite no celular | Todas, inclusive as sem data |
| Espelho | Calendar Provider do Android | So as que tem data |

Agenda e grade de dias: tarefa sem data nao tem onde ser desenhada. Entao a
fonte da verdade e o banco local, e o calendario e um espelho parcial. Quando as
duas pontas divergem, quem manda e o banco.

### Por que nao usamos a API REST do Google Calendar com OAuth

Seria a rota obvia, e e uma armadilha para um app pessoal:

- Uma tela de consentimento OAuth em modo **"Testing"** tem os refresh tokens
  expirados pelo Google em **7 dias**. Voce teria que refazer login toda semana.
- Sair de "Testing" exige passar pelo processo de verificacao do app no Google.
- E precisaria de um projeto no Google Cloud Console, `client_id`,
  `client_secret` e algum lugar seguro para guardar o refresh token — ou seja,
  um servidor.

Em vez disso o app escreve no **Calendar Provider do proprio Android**, que e
onde o app do Google Calendar ja mantem as suas agendas sincronizadas. O Android
sobe para a nuvem sozinho. Sem projeto no Cloud, sem tela de consentimento, sem
cota de API, sem servidor, sem custo.

Consequencia aceita: as tarefas aparecem como **eventos**, nao como itens do
Google Tasks. Nao existe provider local de Google Tasks no Android, entao Tasks
esta fora de escopo.

### Por que a integracao e um canal proprio, e nao o pacote `device_calendar`

A spec original pedia `device_calendar`. Ele nao serve mais: a ultima versao e
de setembro de 2024 e o `android/build.gradle` dele ainda usa
`compileSdkVersion`, `minSdkVersion` e `lintOptions`, todos **removidos no
Android Gradle Plugin 9**, que e o que o Flutter 3.44 gera. O app nao compilaria.
A unica alternativa mantida no pub (`add_2_calendar`) so dispara um intent de
"adicionar evento" e nao devolve o id do evento, entao nao da para atualizar nem
apagar depois — inutil para um espelho.

Entao a ponte com o Calendar Provider e um canal de plataforma proprio, em
`android/app/src/main/kotlin/.../CalendarChannel.kt`. Sao ~200 linhas de Kotlin
contra `CalendarContract`, compiladas junto com o app. A rota continua sendo
exatamente a mesma da spec — o Calendar Provider do Android —, so que sem
depender de um pacote parado no tempo, e com controle exato sobre o contrato de
evento de dia inteiro, que e onde mora o bug descrito abaixo.

### Evento de dia inteiro: meia-noite **UTC**, nao meia-noite de Sao Paulo

Este e o unico ponto do app onde uma data vira instante, e e a fonte classica do
bug "a tarefa caiu um dia antes".

O `CalendarContract` do Android e explicito: num evento com `ALL_DAY = 1`, o
`DTSTART` tem que cair em meia-noite **UTC** e o `EVENT_TIMEZONE` tem que ser
`"UTC"`. Nao e preferencia, e o contrato — quando um app grava outra coisa, o
provider trunca o instante para a fronteira de dia em UTC por conta propria, e e
assim que o evento escorrega de dia.

> A spec original pedia meia-noite de `America/Sao_Paulo` com
> `eventStartTimeZone = 'America/Sao_Paulo'`. Isso estava errado em dois niveis.
> Primeiro, ia contra o contrato do provider: gravar 00:00 em Sao Paulo e gravar
> 03:00 UTC. No caso do Brasil o truncamento cai para baixo e ainda acerta o dia,
> por sorte de estarmos a oeste de Greenwich — em qualquer fuso a leste a mesma
> logica erraria o dia. Segundo, `eventStartTimeZone` e `eventEndTimeZone` nem
> existiam como campos gravaveis na API do `device_calendar` 4.x; o fuso vinha
> do `TZDateTime`. O app grava o que o contrato pede, sem depender de sorte.

Efeito colateral bom: como a janela e sempre UTC, **nao existe nenhum ramo de
codigo dependente de horario de verao** — nem para o Brasil nem para ninguem.
O fuso `America/Sao_Paulo` continua no app, mas so para decidir o que e "hoje"
na tela (`lib/core/app_time.dart`), e fica fixo mesmo se o celular estiver com
outro fuso.

A conversao esta em `lib/core/all_day_window.dart`, isolada e testada em
`test/all_day_window_test.dart`: 1º de janeiro, 31 de dezembro, outubro e
fevereiro (os meses que antigamente viravam o horario de verao), 29 de fevereiro
e a virada do ano.

**Conferencia pos-escrita:** depois de criar ou atualizar um evento, o app
**rele ele pelo id** e confirma que o dia bateu. Se nao bateu, registra o desvio
com os timestamps crus e avisa na tela. O retorno da criacao nao e confiavel,
porque o provider normaliza valores por conta propria. Isso esta em
`MirrorService._verify`, e os testes usam um provider falso que **imita a
truncagem do Android** para provar que os valores gravados sobrevivem a ela.

### Ordem manual, com uma excecao

A posicao que voce arrasta manda na ordem da lista. A unica excecao e a tarefa
**vencida ou que vence hoje**, que sobe para o topo do grupo mesmo assim — sem
isso, um prazo arrastado para o fim sumiria de vista justamente no dia dele.

Como consequencia, essas tarefas urgentes aparecem no topo **sem** poder ser
arrastadas. Se fossem arrastaveis, soltar uma tarefa normal acima delas faria a
lista pular de volta no redesenho, porque elas voltariam a subir — e o arrastar
pareceria quebrado. A regra inteira mora em `lib/ui/task_ordering.dart`,
separada da tela, e e testada em `test/task_ordering_test.dart`.

### Por que a linha arrastada precisa de `Material` proprio

`ListTile` **nao pinta fundo**: ele conta com o `Material` que vem do Scaffold.
Enquanto uma linha esta sendo arrastada, ela e levantada para um `Overlay` e
perde esse ancestral — sem um `Material` com cor explicita no proprio item, a
tarefa fica transparente ("some" no meio do arrasto) e o fundo padrao do
Flutter aparece como um bloco claro atras dela.

Por isso `_TaskTile` e as linhas de "Ordenar grupos" envolvem o `ListTile` num
`Material` colorido, e as duas listas passam um `proxyDecorator` proprio, que
transforma a linha num cartao elevado enquanto ela esta na mao. Mexer nisso sem
manter o `Material` traz o defeito de volta.

### Data guardada como texto, nao como timestamp

`dueDate` e um `PlainDate` (ano, mes, dia) gravado como o texto `yyyy-MM-dd`.
Uma coluna de data/hora guardaria um instante e o devolveria convertido para o
fuso do aparelho — a data de vencimento passaria a depender de onde o celular
acha que esta. Como texto ela nao depende de nada, e o backup fica legivel.

---

## Estrutura

```
lib/
  core/        PlainDate, conversao de dia inteiro, "hoje" em Sao Paulo
  data/        banco drift, tabelas, backup em json
  calendar/    canal com o Calendar Provider, e o servico de espelho
  sync/        envelope de estado e entrada, a sincronizacao com o Claude
  ui/          Home, detalhe da tarefa, Ajustes
android/app/src/main/kotlin/.../CalendarChannel.kt   a ponte em Kotlin
```

`minSdkVersion` = **24** (Android 7.0), que e o padrao do Flutter 3.44.
`compileSdk` e `targetSdk` = 36.

---

## Mexer no codigo

```bash
flutter pub get
dart run build_runner build   # gera o codigo do drift (os *.g.dart)
flutter analyze
flutter test
```

Os `*.g.dart` nao vao para o repositorio; rode o `build_runner` depois de
qualquer mudanca em `lib/data/tables.dart` ou `lib/data/database.dart`.

Build local do APK, se voce tiver o SDK do Android instalado:

```bash
flutter build apk --release
# sai em build/app/outputs/flutter-apk/app-release.apk
```

Migracoes: o schema esta na **versao 3**.

- v2 trouxe `Task.origem` e a tabela `ImportedEvents`, da sincronizacao com o
  Claude.
- v3 trouxe `Task.sortOrder` (a ordem manual) e `TaskList.collapsed`. A
  migracao **preenche** o `sortOrder` de tudo que ja existia, na mesma ordem em
  que as tarefas ja apareciam na tela; sem isso, quem atualizasse veria a lista
  embaralhada.

Ao mudar qualquer tabela, suba o `schemaVersion` em `lib/data/database.dart` e
escreva o `onUpgrade` — senao o app quebra ao abrir um banco antigo.
`test/migration_test.dart` monta bancos v1 e v2 de verdade e abre por cima
deles, justamente para pegar isso.

---

## Fora de escopo, de proposito

Google Tasks, login, sync entre aparelhos, backup automatico em nuvem,
colaboracao, subtarefas, tags, prioridades, recorrencia, widget de home screen.

iOS tambem esta fora: exigiria um Mac com Xcode, e no provisionamento gratuito
da Apple o app **expira em 7 dias** no aparelho. Se um dia voce quiser, da para
conversar — mas o `CalendarChannel.kt` teria que ser reescrito em Swift contra o
EventKit.

## Uma observacao sobre custo

O app em si nao tem custo nenhum. O GitHub Actions em repositorio privado usa a
cota gratuita da conta (2.000 minutos/mes no plano Free); cada build gasta uns
5 minutos, entao para uso pessoal isso nao chega perto do limite. Se um dia
quiser zerar ate isso, deixe o repositorio publico — ai os minutos sao
ilimitados — ou compile localmente.
