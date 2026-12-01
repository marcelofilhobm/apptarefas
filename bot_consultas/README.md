# Bot de consultas (agendamento CBMERJ)

Fica olhando o site de agendamento nas especialidades e horários que você
escolher. Quando aparece uma vaga que serve, ele marca, preenchendo telefone,
e-mail e as caixas de "declaro que li". Depois avisa no celular e toca um
alarme no computador.

Ele roda **no seu computador** (o site só funciona com o seu login), que
precisa ficar ligado e sem entrar em suspensão enquanto o bot vigia.

## 1. Instalar (uma vez só)

1. Instale o Python 3.12 ou mais novo: https://www.python.org/downloads/
   (no Windows, marque **"Add python.exe to PATH"** na primeira tela).
2. Baixe esta pasta `bot_consultas` para o computador.
3. Abra um terminal dentro da pasta (no Windows: abra a pasta no Explorer,
   clique na barra de endereço, digite `cmd` e aperte Enter) e rode:

   ```
   pip install -r requirements.txt
   python -m playwright install chromium
   ```

4. Copie `config.exemplo.toml` para `config.toml` e preencha os dados
   (pode abrir no Bloco de Notas). Por enquanto, deixe `marcar_automaticamente = false`.

## 2. O caminho no site do CBMERJ

O bot já conhece as telas do site (modo `cbmerj`, montado a partir das telas
reais): escolhe o paciente e a especialidade, busca em cada unidade pedida,
lê todas as datas, inclusive as de "Buscar mais horários", e escolhe o
primeiro horário que bate com o pedido. Depois clica em "Marcar Neste
Horário", preenche celular, telefone e e-mail e confere se Paciente, Data e
Horário estão certos **antes** de clicar em "Confirmar Consulta". No fim,
abre "Buscar/Cancelar Agendamentos" para ver se a consulta aparece lá. Se
não aparecer, ele te avisa e para de tentar esse pedido, para não marcar duas vezes.

Se o site mudar e algo parar de funcionar, rode `python explorar.py`
(ou cole `capturar_tela.js` no Console do navegador, F12) e mande o resumo.

## 3. Avisos no celular

Instale o app **ntfy** (Android ou iPhone). No app, toque em **+**, assine um
tópico com nome difícil de adivinhar (ex.: `consultas-familia-k93hx27q`) e
ponha o mesmo nome em `ntfy_topico` no `config.toml`. Nas configurações do app, ative
o som para prioridade máxima mesmo no silencioso. Para testar:

```
python bot.py --testar-aviso
```

## 4. Sessão que cai de madrugada e o "não sou um robô"

O bot olha o site a cada 30–60 s, o que costuma manter a sessão viva. No login,
ele marca "manter conectado" se o site tiver essa opção. Se mesmo assim a
sessão cair:

1. ele abre a janela do site no PC e deixa usuário e senha preenchidos
   (por isso `usuario` e `senha` precisam estar no `config.toml`);
2. manda no celular **"preciso de você"**, repetindo a cada 5 min;
3. você clica no "não sou um robô" e mais nada. Assim que o captcha fica
   resolvido, o bot aperta Entrar sozinho, avisa "logado de novo" e volta a vigiar.

O bot não tenta passar pelo captcha sozinho. O captcha existe para barrar
robôs, e tentar enganá-lo pode bloquear a sua conta. Para clicar de longe,
instale o **Chrome Remote Desktop** (grátis):

- no PC: abra https://remotedesktop.google.com/access, clique em
  "Configurar acesso remoto", instale e crie um PIN;
- no celular: instale o app "Chrome Remote Desktop", entre com a mesma conta
  Google, toque no seu PC e no PIN, e clique na caixinha.

Configure o Windows para não suspender: Configurações → Sistema → Energia →
"Suspender" = Nunca (com o PC na tomada).

## 5. Rodar

```
python bot.py --uma-vez     # olha uma vez e mostra o que achou (teste)
python bot.py               # fica vigiando até marcar tudo; Ctrl+C para parar
```

Primeiro rode com `marcar_automaticamente = false`: quando achar vaga, ele só
avisa. Se os avisos estiverem certos, troque para `true`.

- Cada `[[pedido]]` marcado fica guardado em `estado.json` e o bot não marca
  de novo. Para vigiar o mesmo pedido outra vez, apague a linha dele (ou o arquivo).
- Se a sessão do site cair e não houver usuário/senha no config (ou se o site
  tiver captcha), o bot avisa e abre o navegador para você logar.
- Tudo fica registrado na pasta `logs` (texto e fotos de cada marcação).
- O bot espera no mínimo 20 s entre uma olhada e outra, para o site não
  bloquear a sua conta.

## Segurança

- O bot nunca clica em botões com "cancelar", "desmarcar", "excluir", "voltar" etc.
- Só marca quando consegue ler a data e o horário e os dois batem com o pedido.
  Se aparecer um horário com data que ele não conseguiu ler, ele só avisa.
- `config.toml`, `perfil_navegador/` (o seu login), `capturas/`, `logs/` e
  `estado.json` ficam fora do Git.

## Teste

`python teste/testar_cbmerj.py` roda o bot contra uma réplica do site do
CBMERJ (`teste/site_falso_cbmerj.py`, mesmas telas e campos, dados inventados):
login com o "não sou um robô", várias unidades, "Buscar mais horários", filtro
de dia/horário, confirmação e conferência na agenda.

`python teste/testar_bot.py` roda o bot contra um site falso
(`teste/site_falso.py`) e confere que ele faz login, ignora o dia e o horário
errados, preenche o formulário, marca uma vez só e nunca clica em "Cancelar".
