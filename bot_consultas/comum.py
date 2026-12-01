"""Partes comuns do bot de consultas: configuração, navegador, avisos e
as rotinas que leem a tela do site (login, passos, vagas, marcação).

Nada aqui é específico de um HTML exato: o bot procura as coisas pelo
texto que aparece na tela (nome da especialidade, horários "08:20",
botões "Agendar"/"Confirmar"). O que muda de site para site fica em
[site] no config.toml.
"""
from __future__ import annotations

import datetime as dt
import json
import os
import random
import re
import sys
import time
import tomllib
import unicodedata
import urllib.parse
import urllib.request
from dataclasses import dataclass, field
from pathlib import Path

PASTA = Path(__file__).resolve().parent
DADOS = Path(os.environ.get("BOT_DADOS") or PASTA)   # o teste usa outra pasta
PERFIL = DADOS / "perfil_navegador"      # cookies do login ficam aqui
LOGS = DADOS / "logs"
ESTADO = DADOS / "estado.json"

URL_PADRAO = "https://cbmerj.rj.gov.br/agendamento/index.php/painel"

# Palavras que o bot NUNCA clica, para não desmarcar uma consulta existente.
PROIBIDO = r"cancel|desmarc|exclu|remov|apagar|deletar|desist|voltar|sair|logout|limpar|fechar|imprimir|\bnao\b"
# Botões/links que levam a um horário (quando o horário está na linha, não no botão).
ACAO_VAGA = r"agendar|marcar|reservar|selecionar|escolher|solicitar|vaga"
# Botões que avançam/confirmam a marcação, do mais forte para o mais fraco.
CONFIRMAR = [
    r"confirm",
    r"agendar|marcar|reservar|solicitar",
    r"salvar|finalizar|concluir|enviar|gravar",
    r"prosseguir|continuar|proximo|avancar",
    r"^\s*(sim|ok)\s*$",
]
SUCESSO = r"sucesso|(agendamento|consulta|marcacao)\s+(foi\s+)?(realizad|confirmad|efetuad|registrad|agendad|marcad)|agendad[oa]\s+com|marcad[oa]\s+com"
FALHA = r"\berro\b|indisponivel|ja\s+(foi|esta)\s+(ocupad|agendad|reservad)|nao\s+foi\s+possivel|nao\s+ha\s+vaga|esgotad|limite"
CONCORDO = r"declaro|concordo|ciente|li\s+e|aceito|termo|estou\s+de\s+acordo"

DIAS = {"seg": 0, "ter": 1, "qua": 2, "qui": 3, "sex": 4, "sab": 5, "dom": 6}


# --------------------------------------------------------------------------
# utilidades
# --------------------------------------------------------------------------

def normalizar(s: str | None) -> str:
    s = unicodedata.normalize("NFKD", s or "")
    s = "".join(c for c in s if not unicodedata.combining(c))
    return re.sub(r"\s+", " ", s).strip().lower()


def agora() -> str:
    return dt.datetime.now().strftime("%d/%m %H:%M:%S")


def log(msg: str) -> None:
    linha = f"[{agora()}] {msg}"
    print(linha, flush=True)
    LOGS.mkdir(exist_ok=True)
    with open(LOGS / f"bot_{dt.date.today():%Y-%m-%d}.log", "a", encoding="utf-8") as f:
        f.write(linha + "\n")


def mascarar(texto: str) -> str:
    """Esconde CPFs e senhas antes de salvar algo em arquivo."""
    texto = re.sub(r"\b\d{3}\.?\d{3}\.?\d{3}-?\d{2}\b", "***CPF***", texto)
    texto = re.sub(r"(?i)((senha|password|passwd|pwd|pass)[^=&\"':]{0,20}[=:]\s*[\"']?)[^&\"'\s]+", r"\1***", texto)
    return texto


def hora_para_min(h: str) -> int:
    hh, mm = re.split(r"[:h]", h.strip())
    return int(hh) * 60 + int(mm)


# --------------------------------------------------------------------------
# configuração
# --------------------------------------------------------------------------

@dataclass
class Pedido:
    paciente: str = ""
    especialidade: str = ""
    medico: str = ""
    unidades: list[str] = field(default_factory=list)
    dias_semana: list[str] = field(default_factory=list)
    horario_de: str = "00:00"
    horario_ate: str = "23:59"
    data_de: str = ""
    data_ate: str = ""

    @property
    def chave(self) -> str:
        return f"{self.paciente} | {self.especialidade}" + (f" | {self.medico}" if self.medico else "")

    def variaveis(self) -> dict:
        return {"paciente": self.paciente, "especialidade": self.especialidade, "medico": self.medico}


def carregar_config(caminho: str | None = None) -> dict:
    p = Path(caminho) if caminho else PASTA / "config.toml"
    if not p.exists():
        sys.exit(f"Não achei {p}.\nCopie config.exemplo.toml para config.toml e preencha os seus dados.")
    with open(p, "rb") as f:
        cfg = tomllib.load(f)
    cfg.setdefault("conta", {}).setdefault("url_painel", URL_PADRAO)
    cfg.setdefault("contato", {})
    b = cfg.setdefault("bot", {})
    b.setdefault("intervalo_segundos", 60)
    b.setdefault("intervalo_madrugada_segundos", 30)
    b.setdefault("madrugada_inicio", "23:00")
    b.setdefault("madrugada_fim", "06:00")
    b.setdefault("marcar_automaticamente", False)
    b.setdefault("mostrar_navegador", False)
    b.setdefault("max_opcoes_varridas", 12)
    cfg.setdefault("avisos", {}).setdefault("som", True)
    b.setdefault("max_buscar_mais", 3)
    s = cfg.setdefault("site", {})
    s.setdefault("modo", "cbmerj" if "cbmerj.rj.gov.br" in cfg["conta"]["url_painel"] else "generico")
    s.setdefault("passos", [{"escolher": "{paciente}", "opcional": True},
                            {"escolher": "{especialidade}"},
                            {"clicar": "Pesquisar", "opcional": True}])
    s.setdefault("seletor_vagas", "")
    s.setdefault("ignorar_dentro_de", "")
    cfg["pedidos"] = [Pedido(**{k: v for k, v in p.items() if k in Pedido.__dataclass_fields__})
                      for p in cfg.get("pedido", [])]
    for ped in cfg["pedidos"]:
        for d in ped.dias_semana:
            if normalizar(d)[:3] not in DIAS:
                sys.exit(f"Dia da semana inválido em {ped.chave}: {d!r} (use seg, ter, qua, qui, sex, sab, dom)")
    return cfg


def carregar_estado() -> dict:
    if ESTADO.exists():
        return json.loads(ESTADO.read_text(encoding="utf-8"))
    return {"marcados": {}}


def salvar_estado(estado: dict) -> None:
    ESTADO.write_text(json.dumps(estado, ensure_ascii=False, indent=2), encoding="utf-8")


# --------------------------------------------------------------------------
# avisos (celular e som)
# --------------------------------------------------------------------------

def avisar(cfg: dict, titulo: str, texto: str, urgente: bool = True) -> None:
    log(f"AVISO: {titulo} - {texto}")
    av = cfg.get("avisos", {})
    if av.get("ntfy_topico"):
        try:
            servidor = av.get("ntfy_servidor", "https://ntfy.sh").rstrip("/")
            req = urllib.request.Request(
                f"{servidor}/{av['ntfy_topico']}", data=texto.encode("utf-8"), method="POST",
                headers={"Title": titulo.encode("utf-8").decode("latin-1", "replace"),
                         "Priority": "urgent" if urgente else "default",
                         "Tags": "hospital,rotating_light" if urgente else "hospital"})
            urllib.request.urlopen(req, timeout=15).read()
        except Exception as e:  # noqa: BLE001
            log(f"  (falhou o aviso pelo ntfy: {e})")
    if av.get("telegram_token") and av.get("telegram_chat_id"):
        try:
            dados = urllib.parse.urlencode({"chat_id": av["telegram_chat_id"],
                                            "text": f"{titulo}\n{texto}"}).encode()
            urllib.request.urlopen(f"https://api.telegram.org/bot{av['telegram_token']}/sendMessage",
                                   data=dados, timeout=15).read()
        except Exception as e:  # noqa: BLE001
            log(f"  (falhou o aviso pelo Telegram: {e})")
    if av.get("som", True) and urgente:
        tocar_alarme()


def tocar_alarme() -> None:
    try:
        if os.name == "nt":
            import winsound
            for _ in range(6):
                winsound.Beep(1800, 350)
                winsound.Beep(1200, 350)
        else:
            for _ in range(6):
                print("\a", end="", flush=True)
                time.sleep(0.4)
    except Exception:  # noqa: BLE001
        pass


# --------------------------------------------------------------------------
# navegador
# --------------------------------------------------------------------------

def abrir_navegador(pw, visivel: bool):
    """Abre o Chromium com um perfil próprio, que guarda o login entre execuções."""
    if os.environ.get("BOT_SEM_JANELA"):   # só para o teste automático
        visivel = False
    opcoes = dict(headless=not visivel, viewport={"width": 1280, "height": 900},
                  locale="pt-BR", timezone_id="America/Sao_Paulo")
    exe = os.environ.get("BOT_CHROMIUM")
    if exe:
        opcoes["executable_path"] = exe
    try:
        ctx = pw.chromium.launch_persistent_context(str(PERFIL), **opcoes)
    except Exception as e:
        if "Executable doesn't exist" in str(e):
            sys.exit("Falta baixar o navegador. Rode:  python -m playwright install chromium")
        if "ProcessSingleton" in str(e) or "lock" in str(e).lower():
            sys.exit("O perfil do navegador já está aberto (o explorar.py ou outro bot.py está rodando?). Feche-o e tente de novo.")
        raise
    ctx.set_default_timeout(20000)
    pagina = ctx.pages[0] if ctx.pages else ctx.new_page()
    pagina.on("dialog", lambda d: d.accept())   # "Confirma o agendamento?" -> OK
    RedeOcupada.instalar(pagina)
    return ctx, pagina


class RedeOcupada:
    """Conta pedidos de rede em andamento, para saber quando a tela terminou de carregar."""

    def __init__(self):
        self.abertos = 0

    @classmethod
    def instalar(cls, pagina):
        r = cls()
        pagina._bot_rede = r
        def inicio(req):
            if req.resource_type in ("document", "xhr", "fetch"):
                r.abertos += 1
        def fim(req):
            if req.resource_type in ("document", "xhr", "fetch"):
                r.abertos = max(0, r.abertos - 1)
        pagina.on("request", inicio)
        pagina.on("requestfinished", fim)
        pagina.on("requestfailed", fim)
        pagina.on("framenavigated", lambda f: setattr(r, "abertos", 0) if f == pagina.main_frame else None)


def esperar(pagina, maximo: float = 15.0) -> None:
    """Espera a página e as chamadas AJAX terminarem (com limite)."""
    try:
        pagina.wait_for_load_state("domcontentloaded", timeout=int(maximo * 1000))
    except Exception:  # noqa: BLE001
        pass
    pagina.wait_for_timeout(300)
    rede = getattr(pagina, "_bot_rede", None)
    fim = time.time() + maximo
    quieto = 0
    while time.time() < fim:
        if rede is None or rede.abertos == 0:
            quieto += 1
            if quieto >= 3:
                break
        else:
            quieto = 0
        pagina.wait_for_timeout(200)


def foto(pagina, nome: str) -> None:
    try:
        LOGS.mkdir(exist_ok=True)
        pagina.screenshot(path=str(LOGS / f"{dt.datetime.now():%Y%m%d_%H%M%S}_{nome}.png"), full_page=True)
    except Exception:  # noqa: BLE001
        pass


def texto_da_pagina(pagina) -> str:
    try:
        return normalizar(pagina.evaluate("() => document.body ? document.body.innerText : ''"))
    except Exception:  # noqa: BLE001
        return ""


# --------------------------------------------------------------------------
# login
# --------------------------------------------------------------------------

def precisa_login(pagina) -> bool:
    try:
        return pagina.locator("input[type=password]:visible").count() > 0
    except Exception:  # noqa: BLE001
        return False


def tem_captcha(pagina) -> bool:
    return pagina.locator(
        "iframe[src*=recaptcha], iframe[src*=hcaptcha], iframe[src*=turnstile], .g-recaptcha, .h-captcha, "
        ".cf-turnstile, input[name*=captcha i], img[src*=captcha i]").count() > 0


CAMPO_USUARIO = ("input:visible:not([type=password]):not([type=hidden]):not([type=checkbox])"
                 ":not([type=radio]):not([type=submit]):not([type=button])")


def _escopo_login(pagina):
    senha = pagina.locator("input[type=password]:visible").first
    form = senha.locator("xpath=ancestor::form[1]")
    return senha, (form if form.count() else pagina)


def preencher_login(pagina, cfg: dict) -> bool:
    """Preenche usuário e senha (se estiverem no config) e marca "lembrar de mim"."""
    conta = cfg["conta"]
    if not (conta.get("usuario") and conta.get("senha")) or not precisa_login(pagina):
        return False
    senha, escopo = _escopo_login(pagina)
    usuario = escopo.locator(CAMPO_USUARIO).first
    if usuario.input_value() != conta["usuario"]:
        usuario.fill(conta["usuario"])
    if senha.input_value() != conta["senha"]:
        senha.fill(conta["senha"])
    for caixa in escopo.locator("input[type=checkbox]").all():
        try:
            rotulo = normalizar(caixa.evaluate(
                "c => (c.labels && c.labels[0] ? c.labels[0].innerText : '') + ' ' + c.name + ' ' + c.id"))
            if re.search(r"lembr|manter|conectad|remember|salvar", rotulo) and not caixa.is_checked():
                caixa.check(force=True)
        except Exception:  # noqa: BLE001
            pass
    return True


def captcha_resolvido(pagina) -> bool:
    """True quando alguém já clicou no "não sou um robô" (o site guarda um código num campo escondido)."""
    try:
        return bool(pagina.evaluate("""() => [...document.querySelectorAll(
            '[name="g-recaptcha-response"], [name="h-captcha-response"], [name="cf-turnstile-response"]')]
            .some(e => (e.value || '').length > 10)"""))
    except Exception:  # noqa: BLE001
        return False


def enviar_login(pagina) -> None:
    senha, escopo = _escopo_login(pagina)
    botao = escopo.locator("button[type=submit]:visible, input[type=submit]:visible").first
    if not botao.count():
        botao = escopo.get_by_role("button", name=re.compile("entrar|acessar|login|logar", re.I)).first
    if botao.count():
        botao.click()
    else:
        senha.press("Enter")
    esperar(pagina)


def fazer_login(pagina, cfg: dict) -> bool:
    """Login sem ajuda. Se houver captcha ainda não resolvido, desiste (precisa de uma pessoa)."""
    if not preencher_login(pagina, cfg):
        return False
    if tem_captcha(pagina) and not captcha_resolvido(pagina):
        log("A tela de login tem o 'não sou um robô': preciso que uma pessoa clique.")
        return False
    enviar_login(pagina)
    ok = not precisa_login(pagina)
    log("Login feito." if ok else "Login não funcionou (usuário/senha errados ou a tela mudou).")
    return ok


# --------------------------------------------------------------------------
# passos até a tela de horários
# --------------------------------------------------------------------------

JS_SELECTS = """
({alvo, onde, exato}) => {
  const norm = s => (s||'').normalize('NFD').replace(/[\\u0300-\\u036f]/g,'').toLowerCase().replace(/\\s+/g,' ').trim();
  const visivel = el => { const r = el.getBoundingClientRect(); return r.width > 0 && r.height > 0; };
  let selects = [...document.querySelectorAll('select')];
  if (onde) {
    const o = norm(onde);
    selects = selects.filter(s => {
      if (s.matches && (() => { try { return s.matches(onde); } catch (e) { return false; } })()) return true;
      const rot = [s.name, s.id, s.getAttribute('aria-label'), s.labels && s.labels[0] && s.labels[0].innerText,
                   s.closest('.form-group, .field, td, div') && s.closest('.form-group, .field, td, div').innerText.split('\\n')[0]];
      return rot.some(r => norm(r).includes(o));
    });
  }
  selects = selects.filter(s => !s.disabled).sort((a, b) => visivel(b) - visivel(a));
  const a = norm(alvo);
  for (const fase of (exato ? ['igual'] : ['igual', 'contem'])) {
    for (const s of selects) {
      for (const op of s.options) {
        if (op.disabled) continue;
        const t = norm(op.text);
        if (!t) continue;
        if ((fase === 'igual' && t === a) || (fase === 'contem' && (t.includes(a) || (a.length > 3 && a.includes(t) && t.length > 3)))) {
          s.value = op.value;
          s.dispatchEvent(new Event('input', {bubbles: true}));
          s.dispatchEvent(new Event('change', {bubbles: true}));
          if (window.jQuery) { try { window.jQuery(s).val(op.value).trigger('change'); } catch (e) {} }
          return op.text.trim();
        }
      }
    }
  }
  return null;
}
"""

JS_OPCOES = """
({onde}) => {
  const norm = s => (s||'').normalize('NFD').replace(/[\\u0300-\\u036f]/g,'').toLowerCase().replace(/\\s+/g,' ').trim();
  const o = norm(onde);
  const s = [...document.querySelectorAll('select')].find(s => {
    try { if (s.matches(onde)) return true; } catch (e) {}
    const rot = [s.name, s.id, s.getAttribute('aria-label'), s.labels && s.labels[0] && s.labels[0].innerText];
    return rot.some(r => norm(r).includes(o));
  });
  if (!s) return null;
  return [...s.options].filter(op => !op.disabled && op.value !== '' &&
      !/^(selecione|escolha|--|todos|todas)/.test(norm(op.text)) && norm(op.text) !== '').map(op => op.text.trim());
}
"""


def preencher_texto(modelo: str, pedido: Pedido) -> str:
    return modelo.format_map(_Faltando(pedido.variaveis()))


class _Faltando(dict):
    def __missing__(self, k):
        return "{" + k + "}"


def escolher(pagina, valor: str, onde: str | None = None) -> str:
    escolhido = pagina.evaluate(JS_SELECTS, {"alvo": valor, "onde": onde or "", "exato": False})
    if escolhido:
        esperar(pagina)
        return escolhido
    # Não é uma lista de opções: talvez seja um cartão/botão/link com esse texto.
    alvo = pagina.get_by_text(re.compile(re.escape(valor), re.I)).filter(visible=True)
    if alvo.count():
        alvo.first.click()
        esperar(pagina)
        return valor
    raise RuntimeError(f"não achei a opção {valor!r} na tela")


def clicar_texto(pagina, texto: str) -> None:
    padrao = re.compile(re.escape(texto), re.I)
    for loc in (pagina.get_by_role("button", name=padrao), pagina.get_by_role("link", name=padrao),
                pagina.locator(f"input[type=submit][value*='{texto}' i], input[type=button][value*='{texto}' i]"),
                pagina.get_by_text(padrao)):
        loc = loc.filter(visible=True)
        if loc.count():
            loc.first.click()
            esperar(pagina)
            return
    raise RuntimeError(f"não achei botão/link {texto!r}")


def executar_passo(pagina, passo: dict, pedido: Pedido, cfg: dict) -> None:
    v = lambda k: preencher_texto(str(passo[k]), pedido)  # noqa: E731
    if "ir" in passo:
        url = v("ir").replace("{url_painel}", cfg["conta"]["url_painel"])
        pagina.goto(url)
        esperar(pagina)
    elif "escolher" in passo:
        escolher(pagina, v("escolher"), passo.get("em"))
    elif "clicar" in passo:
        clicar_texto(pagina, v("clicar"))
    elif "clicar_seletor" in passo:
        pagina.locator(v("clicar_seletor")).filter(visible=True).first.click()
        esperar(pagina)
    elif "preencher" in passo:
        alvo = v("preencher")
        loc = pagina.get_by_label(re.compile(re.escape(alvo), re.I))
        if not loc.count():
            loc = pagina.locator(alvo)
        loc.first.fill(v("valor"))
    elif "esperar" in passo:
        pagina.wait_for_timeout(int(float(passo["esperar"]) * 1000))
    else:
        raise RuntimeError(f"passo que não entendi: {passo}")


def listar_opcoes(pagina, passo: dict) -> list[str]:
    if "varrer" in passo:
        return pagina.evaluate(JS_OPCOES, {"onde": passo["varrer"]}) or []
    loc = pagina.locator(passo["varrer_cliques"]).filter(visible=True)
    return [t.strip() for t in loc.all_inner_texts()]


def escolher_opcao(pagina, passo: dict, indice: int, texto: str) -> None:
    if "varrer" in passo:
        pagina.evaluate(JS_SELECTS, {"alvo": texto, "onde": passo["varrer"], "exato": True})
    else:
        pagina.locator(passo["varrer_cliques"]).filter(visible=True).nth(indice).click()
    esperar(pagina)


def percorrer(pagina, pedido: Pedido, cfg: dict, na_tela_de_vagas) -> None:
    """Segue os passos de [site] até a(s) tela(s) de horários.

    Um passo "varrer" (ou "varrer_cliques") abre uma opção de cada vez, por
    exemplo cada data da lista. Para cada combinação, chama
    na_tela_de_vagas(pagina, contexto); se ela devolver True, para tudo.
    """
    passos = cfg["site"]["passos"]
    limite = int(cfg["bot"]["max_opcoes_varridas"])
    fila: list[list[int]] = [[]]
    while fila:
        indices = fila.pop(0)
        ir_para_painel(pagina, cfg)
        contexto: list[str] = []
        k = 0
        chegou = True
        for passo in passos:
            if "varrer" in passo or "varrer_cliques" in passo:
                ops = listar_opcoes(pagina, passo)
                if k == len(indices):
                    fila[0:0] = [indices + [j] for j in range(1, min(len(ops), limite))]
                    indices = indices + [0]
                j = indices[k]
                k += 1
                if j >= len(ops):
                    if not ops:
                        alvo = passo.get("varrer") or passo.get("varrer_cliques")
                        log(f"{pedido.chave}: nenhuma opção em {alvo!r} (sem vagas).")
                    chegou = False
                    break
                escolher_opcao(pagina, passo, j, ops[j])
                contexto.append(ops[j])
                continue
            try:
                executar_passo(pagina, passo, pedido, cfg)
            except Exception:
                if passo.get("opcional"):
                    continue
                raise
        if chegou and na_tela_de_vagas(pagina, contexto):
            return


def ir_para_painel(pagina, cfg: dict) -> None:
    pagina.goto(cfg["conta"]["url_painel"])
    esperar(pagina)
    if precisa_login(pagina):
        if not fazer_login(pagina, cfg):
            raise PrecisaLogin()
        if pagina.url.rstrip("/") != cfg["conta"]["url_painel"].rstrip("/"):
            pagina.goto(cfg["conta"]["url_painel"])
            esperar(pagina)


class PrecisaLogin(Exception):
    pass


# --------------------------------------------------------------------------
# achar vagas na tela
# --------------------------------------------------------------------------

JS_VAGAS = r"""
(o) => {
  const RE_HORA = /\b([01]?\d|2[0-3])\s*[:h]\s*([0-5]\d)\b/;
  const RE_HORA_G = /\b([01]?\d|2[0-3])\s*[:h]\s*([0-5]\d)\b/g;
  const RE_DATA = /\b(\d{1,2})\/(\d{1,2})(?:\/(\d{2,4}))?\b/;
  const RE_DATA_G = /\b\d{1,2}\/\d{1,2}(?:\/\d{2,4})?\b/g;
  const norm = s => (s||'').normalize('NFD').replace(/[̀-ͯ]/g,'').toLowerCase().replace(/\s+/g,' ').trim();
  const PROIBIDO = new RegExp(o.proibido, 'i');
  const ACAO = new RegExp(o.acao, 'i');
  const visivel = el => {
    if (el.tagName === 'OPTION') { const s = el.closest('select'); return !!s; }
    const r = el.getBoundingClientRect(); const st = getComputedStyle(el);
    if (el.tagName === 'INPUT' && (el.type === 'radio' || el.type === 'checkbox') && el.labels && el.labels[0]) {
      const rl = el.labels[0].getBoundingClientRect(); if (rl.width > 0) return true;
    }
    return r.width > 0 && r.height > 0 && st.visibility !== 'hidden' && st.display !== 'none';
  };
  const textoDe = el => {
    if (el.tagName === 'INPUT') {
      if (el.type === 'radio' || el.type === 'checkbox') {
        const l = el.labels && el.labels[0];
        return (l ? l.innerText : '') || el.value || '';
      }
      return el.value || '';
    }
    if (el.tagName === 'OPTION') return el.text || '';
    return el.innerText || el.textContent || '';
  };
  const unicos = (txt, re) => new Set([...(txt||'').matchAll(re)].map(m => m[0].replace(/\s/g,'')));
  document.querySelectorAll('[data-botvaga]').forEach(e => e.removeAttribute('data-botvaga'));
  const seletor = o.seletor || 'button, a, input[type=radio], input[type=button], input[type=submit], option, [role=button], [onclick]';
  const ignorar = o.ignorar ? [...document.querySelectorAll(o.ignorar)] : [];
  const vagas = []; const chaves = new Set();
  for (const el of document.querySelectorAll(seletor)) {
    if (el.disabled || el.getAttribute('aria-disabled') === 'true' || el.classList.contains('disabled')) continue;
    if (el.tagName === 'OPTION' && el.closest('select') && el.closest('select').disabled) continue;
    if (ignorar.some(c => c.contains(el))) continue;
    if (el.tagName === 'LABEL' && el.control) continue;
    if (!visivel(el)) continue;
    const t = textoDe(el); const tn = norm(t);
    if (PROIBIDO.test(tn)) continue;
    let hora = null, perto = '';
    if (unicos(t, RE_HORA_G).size === 1) { hora = t.match(RE_HORA); perto = t; }
    else if (ACAO.test(tn) || el.tagName === 'INPUT') {
      let a = el.parentElement, n = 0;
      while (a && n < 6) {
        const at = a.innerText || '';
        const hs = unicos(at, RE_HORA_G);
        if (hs.size === 1) { hora = at.match(RE_HORA); perto = at; break; }
        if (hs.size > 1) break;
        a = a.parentElement; n++;
      }
    }
    if (!hora) continue;
    let data = t.match(RE_DATA); let contexto = perto.length < 400 ? perto : t;
    let a = el.parentElement, n = 0;
    while (a && n < 10) {
      const at = a.innerText || '';
      if (contexto.length < 40 && at.length < 400) contexto = at;
      if (data) break;
      const ds = unicos(at, RE_DATA_G);
      if (ds.size === 1) { data = at.match(RE_DATA); break; }
      if (ds.size > 1) break;
      a = a.parentElement; n++;
    }
    if (!data) {  // data num título logo antes do bloco (ex.: <h4>10/12</h4><div>botões</div>)
      let b = el; let passos = 0;
      while (b && passos < 4 && !data) {
        let irmao = b.previousElementSibling; let k = 0;
        while (irmao && k < 6 && !data) {
          const ds = unicos(irmao.innerText, RE_DATA_G);
          if (ds.size === 1) data = irmao.innerText.match(RE_DATA);
          else if (ds.size > 1) break;
          irmao = irmao.previousElementSibling; k++;
        }
        b = b.parentElement; passos++;
      }
    }
    const hh = hora[1].padStart(2, '0') + ':' + hora[2];
    const chave = hh + '|' + (data ? data[0] : '') + '|' + norm(contexto).slice(0, 200);
    if (chaves.has(chave)) continue;
    chaves.add(chave);
    const id = String(vagas.length);
    el.setAttribute('data-botvaga', id);
    vagas.push({id, tag: el.tagName, tipo: el.type || '', hora: hh,
                data: data ? [data[1], data[2], data[3] || ''] : null,
                texto: t.trim().replace(/\s+/g, ' ').slice(0, 120),
                contexto: contexto.trim().replace(/\s+/g, ' ').slice(0, 300)});
  }
  return vagas;
}
"""


@dataclass
class Vaga:
    id: str
    tag: str
    tipo: str
    hora: str
    data: dt.date | None
    texto: str
    contexto: str

    def descricao(self) -> str:
        d = self.data.strftime("%a %d/%m/%Y").replace("Mon", "seg").replace("Tue", "ter").replace(
            "Wed", "qua").replace("Thu", "qui").replace("Fri", "sex").replace("Sat", "sab").replace(
            "Sun", "dom") if self.data else "data ?"
        return f"{d} {self.hora}"


def _data(partes, contexto_datas: list[str]) -> dt.date | None:
    if not partes:
        for t in contexto_datas:   # a data pode estar na opção escolhida antes (ex.: lista de datas)
            m = re.search(r"\b(\d{1,2})/(\d{1,2})(?:/(\d{2,4}))?\b", t)
            if m:
                partes = [m.group(1), m.group(2), m.group(3) or ""]
                break
    if not partes:
        return None
    d, m, a = partes
    hoje = dt.date.today()
    try:
        if a:
            ano = int(a) + (2000 if len(a) == 2 else 0)
            return dt.date(ano, int(m), int(d))
        data = dt.date(hoje.year, int(m), int(d))
        return data if data >= hoje - dt.timedelta(days=1) else dt.date(hoje.year + 1, int(m), int(d))
    except ValueError:
        return None


def achar_vagas(pagina, cfg: dict, contexto: list[str]) -> list[Vaga]:
    brutas = pagina.evaluate(JS_VAGAS, {"proibido": PROIBIDO, "acao": ACAO_VAGA,
                                         "seletor": cfg["site"].get("seletor_vagas", ""),
                                         "ignorar": cfg["site"].get("ignorar_dentro_de", "")})
    return [Vaga(id=b["id"], tag=b["tag"], tipo=b["tipo"], hora=b["hora"], data=_data(b["data"], contexto),
                 texto=b["texto"], contexto=b["contexto"] + (" | " + " | ".join(contexto) if contexto else ""))
            for b in brutas]


def _ler_data(s: str) -> dt.date | None:
    try:
        return dt.datetime.strptime(s.strip(), "%d/%m/%Y").date()
    except ValueError:
        return None


def avaliar(vaga: Vaga, pedido: Pedido) -> tuple[str, str]:
    """Devolve ('sim'|'talvez'|'nao', motivo)."""
    m = hora_para_min(vaga.hora)
    if not (hora_para_min(pedido.horario_de) <= m <= hora_para_min(pedido.horario_ate)):
        return "nao", "fora do horário"
    if pedido.medico and normalizar(pedido.medico) not in normalizar(vaga.contexto + " " + vaga.texto):
        return "nao", "outro médico"
    precisa_data = bool(pedido.dias_semana or pedido.data_ate or pedido.data_de)
    if vaga.data is None:
        return ("talvez", "não consegui ler a data") if precisa_data else ("sim", "")
    if vaga.data < dt.date.today():
        return "nao", "data passada"
    if pedido.dias_semana and vaga.data.weekday() not in {DIAS[normalizar(d)[:3]] for d in pedido.dias_semana}:
        return "nao", "dia da semana"
    if pedido.data_de and (lim := _ler_data(pedido.data_de)) and vaga.data < lim:
        return "nao", "antes da data mínima"
    if pedido.data_ate and (lim := _ler_data(pedido.data_ate)) and vaga.data > lim:
        return "nao", "depois da data limite"
    return "sim", ""


# --------------------------------------------------------------------------
# marcar
# --------------------------------------------------------------------------

JS_FORM = r"""
(o) => {
  const norm = s => (s||'').normalize('NFD').replace(/[̀-ͯ]/g,'').toLowerCase().replace(/\s+/g,' ').trim();
  const visivel = el => { const r = el.getBoundingClientRect(); const st = getComputedStyle(el);
                          return r.width > 0 && r.height > 0 && st.visibility !== 'hidden'; };
  const modal = [...document.querySelectorAll('.modal.show, .modal.in, [role=dialog], dialog[open], .swal2-popup, .ui-dialog')].filter(visivel).pop();
  const raiz = modal || document;
  const desc = el => norm([el.name, el.id, el.placeholder, el.getAttribute('aria-label'), el.title,
                           el.labels && el.labels[0] && el.labels[0].innerText,
                           el.closest('.form-group, .field, .input-group, td, tr') &&
                           el.closest('.form-group, .field, .input-group, td, tr').innerText.slice(0, 80)].join(' '));
  document.querySelectorAll('[data-botcampo],[data-botbtn]').forEach(e => { e.removeAttribute('data-botcampo'); e.removeAttribute('data-botbtn'); });
  const campos = [];
  let i = 0;
  for (const el of raiz.querySelectorAll('input, textarea, select')) {
    if (el.disabled || el.readOnly || el.type === 'hidden' || el.type === 'password' || !visivel(el)) {
      if (!(el.type === 'checkbox' && el.labels && el.labels[0] && visivel(el.labels[0]))) continue;
    }
    if (['submit', 'button', 'image', 'reset', 'file', 'radio'].includes(el.type)) continue;
    el.setAttribute('data-botcampo', String(i));
    campos.push({id: String(i), tag: el.tagName, tipo: el.type || '', desc: desc(el),
                 vazio: el.tagName === 'SELECT' ? (el.value === '' || el.selectedIndex <= 0) : (el.type === 'checkbox' ? !el.checked : !el.value),
                 opcoes: el.tagName === 'SELECT' ? [...el.options].map(x => x.text.trim()) : []});
    i++;
  }
  const PROIBIDO = new RegExp(o.proibido, 'i');
  const botoes = [...raiz.querySelectorAll('button, input[type=submit], input[type=button], a.btn, a.button, [role=button]')]
    .filter(b => visivel(b) && !b.disabled && !b.hasAttribute('data-botvaga'))
    .map(b => ({el: b, t: norm(b.innerText || b.value || b.getAttribute('aria-label') || '')}))
    .filter(b => b.t && !PROIBIDO.test(b.t));
  let escolhido = null;
  for (const padrao of o.confirmar) {
    const re = new RegExp(padrao, 'i');
    const achados = botoes.filter(b => re.test(b.t));
    if (achados.length) { escolhido = achados[achados.length - 1]; break; }  // o último costuma ser o do formulário/modal
  }
  if (escolhido) escolhido.el.setAttribute('data-botbtn', '1');
  return {campos, botao: escolhido ? escolhido.t : null, modal: !!modal};
}
"""

APELIDOS = {
    "telefone": ["telefone", "celular", "fone", "whats", "contato", "tel"],
    "celular": ["celular", "telefone", "fone", "whats"],
    "email": ["email", "e-mail", "e mail", "correio"],
    "observacao": ["observ", "obs", "motivo", "comentario"],
}


def valor_para_campo(desc: str, contato: dict) -> str | None:
    for chave, valor in contato.items():
        if not valor:
            continue
        for palavra in APELIDOS.get(normalizar(chave), [normalizar(chave)]):
            if palavra in desc:
                return str(valor)
    return None


def preencher_formulario(pagina, pedido: Pedido, cfg: dict) -> dict:
    info = pagina.evaluate(JS_FORM, {"proibido": PROIBIDO, "confirmar": CONFIRMAR})
    for c in info["campos"]:
        loc = pagina.locator(f'[data-botcampo="{c["id"]}"]')
        try:
            if c["tipo"] == "checkbox":
                if c["vazio"] and re.search(CONCORDO, c["desc"]):
                    loc.check(force=True)
                    log(f"  marquei a caixa: {c['desc'][:60]}")
            elif c["tag"] == "SELECT":
                if c["vazio"]:
                    for alvo in (pedido.paciente, pedido.especialidade, pedido.medico):
                        if alvo and any(normalizar(alvo) in normalizar(o) for o in c["opcoes"]):
                            op = next(o for o in c["opcoes"] if normalizar(alvo) in normalizar(o))
                            loc.select_option(label=op, force=True)
                            log(f"  escolhi {op!r} em {c['desc'][:40]}")
                            break
            elif c["vazio"]:
                valor = valor_para_campo(c["desc"], cfg["contato"])
                if valor:
                    loc.fill(valor)
                    log(f"  preenchi {c['desc'][:40]!r}")
        except Exception as e:  # noqa: BLE001
            log(f"  não consegui preencher {c['desc'][:40]!r}: {e}")
    return info


def marcar(pagina, vaga: Vaga, pedido: Pedido, cfg: dict) -> tuple[bool, str]:
    antes = texto_da_pagina(pagina)
    ja_tinha_sucesso = bool(re.search(SUCESSO, antes))
    el = pagina.locator(f'[data-botvaga="{vaga.id}"]')
    if vaga.tag == "OPTION":
        el.evaluate("""o => { const s = o.closest('select'); s.value = o.value;
            s.dispatchEvent(new Event('change', {bubbles: true}));
            if (window.jQuery) { try { window.jQuery(s).val(o.value).trigger('change'); } catch (e) {} } }""")
    elif vaga.tipo in ("radio", "checkbox"):
        el.check(force=True)
    else:
        el.click()
    esperar(pagina)
    for etapa in range(5):
        texto = texto_da_pagina(pagina)
        if re.search(SUCESSO, texto) and not (ja_tinha_sucesso and texto == antes):
            foto(pagina, "marcado")
            return True, "confirmado pelo site"
        if etapa > 0 and re.search(FALHA, texto) and not re.search(FALHA, antes):
            foto(pagina, "falhou")
            m = re.search(r".{0,60}(" + FALHA + r").{0,80}", texto)
            return False, "o site disse: " + (m.group(0) if m else "erro")
        info = preencher_formulario(pagina, pedido, cfg)
        if not info["botao"]:
            break
        foto(pagina, f"etapa{etapa}")
        log(f"  clicando em {info['botao']!r}")
        antes = texto
        pagina.locator('[data-botbtn="1"]').first.click()
        esperar(pagina)
    foto(pagina, "incerto")
    texto = texto_da_pagina(pagina)
    if re.search(SUCESSO, texto):
        return True, "confirmado pelo site"
    return False, "não consegui confirmar (veja as fotos na pasta logs)"


# --------------------------------------------------------------------------
# intervalo
# --------------------------------------------------------------------------

def intervalo(cfg: dict) -> float:
    b = cfg["bot"]
    agora_min = dt.datetime.now().hour * 60 + dt.datetime.now().minute
    ini, fim = hora_para_min(b["madrugada_inicio"]), hora_para_min(b["madrugada_fim"])
    madrugada = (ini <= agora_min or agora_min < fim) if ini > fim else (ini <= agora_min < fim)
    base = float(b["intervalo_madrugada_segundos"] if madrugada else b["intervalo_segundos"])
    base = max(base, 20.0)   # não martelar o site: pode bloquear a sua conta
    return base * random.uniform(0.8, 1.2)
