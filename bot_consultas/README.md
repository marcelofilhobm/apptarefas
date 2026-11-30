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

## 2. Mostrar o site para o bot (uma vez só)

```
python explorar.py
```

Abre um navegador. Faça login, vá até a tela de marcar consulta, escolha
paciente e especialidade e pesquise os horários. Se tiver alguma vaga, clique
nela e vá até o formulário, mas **não confirme**. Em cada tela, volte ao
terminal e aperte ENTER. No fim, digite `fim` e ENTER.

Isso cria a pasta `capturas`. Mande para o Claude os arquivos
**`resumo.md`** e **`rede.txt`**: são texto e saem com CPF e senha escondidos.
Com eles, os `passos` do `[site]` no `config.toml` são ajustados para o site
de verdade. O login também fica salvo para o bot usar.

## 3. Avisos no celular

Instale o app **ntfy** (Android ou iPhone). No app, toque em **+**, assine um
tópico com nome difícil de adivinhar (ex.: `consultas-familia-k93hx27q`) e
ponha o mesmo nome em `ntfy_topico` no `config.toml`. Nas configurações do app, ative
o som para prioridade máxima mesmo no silencioso. Para testar:

```
python bot.py --testar-aviso
```

## 4. Rodar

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

`python teste/testar_bot.py` roda o bot contra um site falso
(`teste/site_falso.py`) e confere que ele faz login, ignora o dia e o horário
errados, preenche o formulário, marca uma vez só e nunca clica em "Cancelar".
