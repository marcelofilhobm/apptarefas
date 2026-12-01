"""Caminho específico do site de agendamento do CBMERJ.

Telas (vistas no site real, dez/2026):
  painel        radios name=paciente (rótulo "NOME (Efetivo|Dependente)"),
                select#especialidade -> (AJAX) select#origem (unidade, obrigatória)
                -> (AJAX) select#profissional (opcional), botão #busca "Buscar Horários"
  painel/busca  "Infelizmente não foram encontrados horários disponíveis..." ou
                select#dias ("02/12/2026 - Quarta-Feira", ..., "Buscar mais horários")
                + radios name=horario value="ID|AAAA-MM-DD HH:MM:SS" (todas as datas
                ficam no HTML) + div "Marcar Neste Horário" (onclick marca())
  painel/confirma  "Confirme os Dados": Paciente/Especialidade/Local/Profissional/
                Data/Horário + campos telefone, celular (obrigatório), email
                (obrigatório) + #confirmar "Confirmar Consulta" (e #cancelar, nunca clicado)
  painel/agenda "Buscar/Cancelar Agendamentos": usado para conferir a marcação
  login (index.php) rg + senha + reCAPTCHA
"""
from __future__ import annotations

import datetime as dt
import re
from typing import Iterator

import comum as c

SEM_HORARIOS = r"nao foram encontrados horarios"

JS_PACIENTE = r"""
(alvo) => {
  const norm = s => (s||'').normalize('NFD').replace(/[̀-ͯ]/g,'').toLowerCase().replace(/\s+/g,' ').trim();
  const radios = [...document.querySelectorAll('input[type=radio][name=paciente]')];
  const rot = r => (r.labels && r.labels[0] ? r.labels[0].innerText : (r.parentElement ? r.parentElement.innerText : ''));
  const achados = radios.filter(r => norm(rot(r)).includes(norm(alvo)));
  if (achados.length !== 1) return {erro: achados.length ? 'mais de um paciente com esse nome' : 'paciente não encontrado',
                                    opcoes: radios.map(r => rot(r).trim())};
  const r = achados[0];
  if (!r.checked) r.click();
  if (!r.checked) { r.checked = true; r.dispatchEvent(new Event('change', {bubbles: true})); }
  if (window.jQuery) { try { window.jQuery(r).trigger('change'); } catch (e) {} }
  return {ok: rot(r).trim()};
}
"""

JS_OPCOES = r"""
(id) => { const s = document.getElementById(id); if (!s) return [];
  return [...s.options].filter(o => !o.disabled && o.value !== '').map(o => o.text.trim()); }
"""

JS_ESCOLHER = r"""
({id, texto, comeca}) => {
  const norm = s => (s||'').normalize('NFD').replace(/[̀-ͯ]/g,'').toLowerCase().replace(/\s+/g,' ').trim();
  const s = document.getElementById(id); if (!s) return null;
  const a = norm(texto);
  const ops = [...s.options].filter(o => !o.disabled);
  // igual > começa com > contém (assim "pediatria" pega "PEDIATRIA (ATÉ 17 ANOS)" e não "GASTROPEDIATRIA")
  const op = ops.find(o => norm(o.text) === a) || ops.find(o => norm(o.text).startsWith(a))
             || (comeca ? null : ops.find(o => norm(o.text).includes(a)));
  if (!op) return null;
  s.value = op.value;
  if (window.jQuery) { window.jQuery(s).val(op.value).trigger('change'); }
  else s.dispatchEvent(new Event('change', {bubbles: true}));
  return op.text.trim();
}
"""

JS_HORARIOS = r"""
() => [...document.querySelectorAll('input[type=radio][name=horario]')].map(r => ({
  id: r.id, valor: r.value, desabilitado: r.disabled,
  rotulo: ((r.labels && r.labels[0]) ? r.labels[0].innerText : (r.parentElement ? r.parentElement.innerText : '')).replace(/\s+/g, ' ').trim()
}))
"""

JS_NA_AGENDA = r"""
({data, hora}) => {
  // um bloco pequeno (linha da tabela, item, cartão) que tenha a data E a hora
  for (const el of document.querySelectorAll('tr, li, .card, .panel, .agendamento, div, p')) {
    const t = el.innerText || '';
    if (t.length < 400 && t.includes(data) && t.includes(hora)) return t.replace(/\s+/g, ' ').trim();
  }
  return null;
}
"""

RE_VALOR = re.compile(r"\|(\d{4})-(\d{2})-(\d{2})[ T](\d{2}):(\d{2})")


def _esperar_opcoes(pagina, id_: str, segundos: float = 12) -> list[str]:
    fim = dt.datetime.now() + dt.timedelta(seconds=segundos)
    while dt.datetime.now() < fim:
        ops = pagina.evaluate(JS_OPCOES, id_)
        if ops:
            return ops
        pagina.wait_for_timeout(300)
    return []


def _escolher(pagina, id_: str, texto: str, comeca: bool = False) -> str:
    feito = pagina.evaluate(JS_ESCOLHER, {"id": id_, "texto": texto, "comeca": comeca})
    if not feito:
        raise RuntimeError(f"não achei {texto!r} na lista {id_}")
    c.esperar(pagina)
    return feito


def _preparar_busca(pagina, pedido: c.Pedido, cfg: dict) -> list[str]:
    """Painel aberto: escolhe paciente e especialidade; devolve as unidades oferecidas."""
    r = pagina.evaluate(JS_PACIENTE, pedido.paciente)
    if "erro" in r:
        raise RuntimeError(f"{r['erro']}: {pedido.paciente!r}. Na tela: {r['opcoes']}")
    c.esperar(pagina)
    esp = _escolher(pagina, "especialidade", pedido.especialidade)
    if c.normalizar(esp) != c.normalizar(pedido.especialidade):
        c.log(f"  especialidade escolhida: {esp}")
    return _esperar_opcoes(pagina, "origem")


def _unidades_do_pedido(oferecidas: list[str], pedido: c.Pedido) -> list[str]:
    if not pedido.unidades:
        return oferecidas
    querer = [c.normalizar(u) for u in pedido.unidades]
    return [o for o in oferecidas if any(q in c.normalizar(o) for q in querer)]


def _ler_vagas(pagina, unidade: str) -> list[c.Vaga]:
    vagas = []
    for h in pagina.evaluate(JS_HORARIOS):
        m = RE_VALOR.search(h["valor"])
        if not m or h["desabilitado"]:
            continue
        a, mes, d, hh, mm = m.groups()
        vagas.append(c.Vaga(id=h["id"], tag="INPUT", tipo="radio", hora=f"{hh}:{mm}",
                            data=dt.date(int(a), int(mes), int(d)), texto=h["rotulo"][:120],
                            contexto=f"{h['rotulo']} | {unidade}"))
    return vagas


def buscar(pagina, pedido: c.Pedido, cfg: dict) -> Iterator[tuple[str, list[c.Vaga]]]:
    """Para cada unidade, faz a busca e entrega (unidade, vagas) com a página na tela
    de horários (para poder marcar na hora). Se a tela tiver "Buscar mais horários",
    pede mais até max_buscar_mais vezes enquanto aparecerem horários novos."""
    c.ir_para_painel(pagina, cfg)
    oferecidas = _preparar_busca(pagina, pedido, cfg)
    if not oferecidas:
        c.log(f"{pedido.chave}: nenhuma unidade oferecida para essa especialidade.")
        return
    unidades = _unidades_do_pedido(oferecidas, pedido)
    if not unidades:
        c.log(f"{pedido.chave}: nenhuma das unidades pedidas está na lista ({', '.join(oferecidas)}).")
        return
    for i, unidade in enumerate(unidades):
        if i > 0:
            c.ir_para_painel(pagina, cfg)
            _preparar_busca(pagina, pedido, cfg)
        _escolher(pagina, "origem", unidade)
        _esperar_opcoes(pagina, "profissional", 2)
        with pagina.expect_navigation(timeout=30000):
            pagina.locator("#busca").click()
        c.esperar(pagina)
        if c.precisa_login(pagina):
            raise c.PrecisaLogin()
        if re.search(SEM_HORARIOS, c.texto_da_pagina(pagina)):
            yield unidade, []
            continue
        vistos: set[str] = set()
        for _ in range(1 + int(cfg["bot"].get("max_buscar_mais", 3))):
            vagas = _ler_vagas(pagina, unidade)
            novas = [v for v in vagas if v.id + v.descricao() not in vistos]
            if not novas and vistos:
                break
            vistos |= {v.id + v.descricao() for v in vagas}
            yield unidade, vagas
            if not pagina.evaluate("() => !!document.getElementById('dias') && [...document.getElementById('dias').options].some(o => /buscar mais/i.test(o.text))"):
                break
            try:
                _escolher(pagina, "dias", "buscar mais", comeca=True)
            except Exception:  # noqa: BLE001
                break


def marcar(pagina, vaga: c.Vaga, pedido: c.Pedido, cfg: dict) -> tuple[str, str]:
    """Devolve ("ok"|"falhou"|"incerto", mensagem)."""
    data_txt = vaga.data.strftime("%d/%m/%Y")
    # 1) mostra a data certa e escolhe o horário
    try:
        _escolher(pagina, "dias", data_txt, comeca=True)
    except Exception:  # noqa: BLE001
        pass
    marcado = pagina.evaluate("""(id) => { const r = document.getElementById(id); if (!r) return false;
        if (!r.checked) r.click(); if (!r.checked) { r.checked = true; r.dispatchEvent(new Event('change', {bubbles: true})); }
        return r.checked; }""", vaga.id)
    if not marcado:
        return "falhou", "o horário sumiu da tela"
    # 2) "Marcar Neste Horário"
    botao = pagina.get_by_text(re.compile(r"marcar\s+neste\s+hor", re.I)).filter(visible=True)
    with pagina.expect_navigation(timeout=30000):
        if botao.count():
            botao.first.click()
        else:
            pagina.evaluate("() => marca()")
    c.esperar(pagina)
    # 3) confere a tela de confirmação antes de confirmar
    texto = c.texto_da_pagina(pagina)
    c.foto(pagina, "confirmacao")
    esperado = [f"data: {data_txt}", f"horario: {vaga.hora}", c.normalizar(pedido.paciente)]
    faltando = [e for e in esperado if e not in texto]
    if faltando:
        return "falhou", f"a tela de confirmação não bate ({faltando}); não confirmei"
    # 4) contato
    contato = cfg["contato"]
    for campo, valor, so_digitos in (("celular", contato.get("celular") or contato.get("telefone"), True),
                                     ("telefone", contato.get("telefone"), True),
                                     ("email", contato.get("email"), False)):
        loc = pagina.locator(f"#{campo}")
        if not valor or not loc.count() or loc.input_value().strip():
            continue
        loc.click()
        loc.press_sequentially(re.sub(r"\D", "", str(valor)) if so_digitos else str(valor), delay=25)
    vazios = [f for f in ("celular", "email") if pagina.locator(f"#{f}").count() and not pagina.locator(f"#{f}").input_value().strip()]
    if vazios:
        return "falhou", f"campos obrigatórios vazios: {vazios} (preencha [contato] no config.toml)"
    # 5) confirmar
    c.log("  clicando em 'Confirmar Consulta'")
    try:
        with pagina.expect_navigation(timeout=30000):
            pagina.locator("#confirmar").click()
    except Exception:  # noqa: BLE001
        pass
    c.esperar(pagina)
    c.foto(pagina, "depois_de_confirmar")
    resposta = c.texto_da_pagina(pagina)[:300]
    # 6) confere em "Buscar/Cancelar Agendamentos"
    try:
        pagina.goto(cfg["conta"]["url_painel"].rstrip("/") + "/agenda")
        c.esperar(pagina)
        linha = pagina.evaluate(JS_NA_AGENDA, {"data": data_txt, "hora": vaga.hora})
        c.foto(pagina, "agenda")
    except Exception:  # noqa: BLE001
        linha = None
    if linha:
        return "ok", f"aparece em Meus Agendamentos: {linha[:150]}"
    if re.search(c.FALHA, resposta) and not re.search(c.SUCESSO, resposta):
        return "falhou", f"o site respondeu: {resposta[:200]}"
    return "incerto", f"confirmei, mas não achei na agenda. Resposta do site: {resposta[:200]}"
