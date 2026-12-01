"""Réplica de teste do site de agendamento do CBMERJ (mesmos ids, nomes e telas
que o site real mostrou em dez/2026), com dados inventados.

    python teste/site_falso_cbmerj.py 8767
"""
from __future__ import annotations

import datetime as dt
import html
import json
import sys
import urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

HOJE = dt.date.today()
DIAS_PT = ["Segunda-Feira", "Terça-Feira", "Quarta-Feira", "Quinta-Feira", "Sexta-Feira", "Sábado", "Domingo"]


def proximo(dia_semana: int, semanas: int = 1) -> dt.date:
    d = HOJE + dt.timedelta(days=1)
    while d.weekday() != dia_semana:
        d += dt.timedelta(days=1)
    return d + dt.timedelta(weeks=semanas - 1)


PACIENTES = {"1|30614": "FULANO DE TAL SILVA (Efetivo)", "2|68011": "BELTRANA SOUZA (Dependente)",
             "2|68631": "CICRANO SOUZA SILVA (Dependente)"}
ESPECIALIDADES = {"1": "CLÍNICA MÉDICA", "3": "PEDIATRIA (ATÉ 17 ANOS)", "8": "CARDIOLOGIA",
                  "12": "ENDOCRINOLOGIA", "20": "GASTROPEDIATRIA (ATÉ 17 ANOS)", "45": "CARDIOLOGIA PEDIÁTRICA"}
UNIDADES = {"3": {"10": "7º GBM - BARRA MANSA", "11": "1ª POLICLÍNICA - CAMPINHO"},
            "12": {"20": "POSTO MÉDICO - MAMBUCABA", "11": "1ª POLICLÍNICA - CAMPINHO", "21": "3ª POLICLÍNICA - NITERÓI"},
            "8": {"11": "1ª POLICLÍNICA - CAMPINHO"}}
PROFISSIONAIS = {"10": ["CAP CINTHIA GANGANA"], "11": ["TEN CEL LUCIANA FERREIRA", "MAJ PEDRO ALVES"],
                 "20": [], "21": ["CAP ANA LIMA"]}


def horarios(ini: str, n: int) -> list[str]:
    h = dt.datetime.strptime(ini, "%H:%M")
    return [(h + dt.timedelta(minutes=15 * i)).strftime("%H:%M") for i in range(n)]


# (especialidade, unidade) -> lista de (data, hora, médico). As 3 primeiras datas
# aparecem na busca; as outras só com "Buscar mais horários".
VAGAS: dict[tuple[str, str], list[tuple[dt.date, str, str]]] = {
    ("3", "10"): [(proximo(2), h, "CAP CINTHIA GANGANA") for h in horarios("08:00", 4)]
               + [(proximo(4), h, "CAP CINTHIA GANGANA") for h in horarios("14:00", 3)]
               + [(proximo(2, 2), h, "CAP CINTHIA GANGANA") for h in horarios("08:00", 2)]
               + [(proximo(0, 3), h, "CAP CINTHIA GANGANA") for h in horarios("09:00", 2)],   # segunda, só no "mais"
    ("3", "11"): [],
    ("12", "11"): [],
}
AGENDA: list[dict] = [{"data": "05/01/2027", "hora": "09:00", "esp": "CLÍNICA MÉDICA", "pac": "FULANO DE TAL SILVA"}]
REGISTRO = {"logins": 0, "cancelados": [], "marcados": [], "buscas": 0}
SESSAO = {"atual": "s1"}

TOPO = """<!doctype html><html><head><meta charset=utf-8><title>Sistema de Marcção de Consultas - CBMERJ</title>
<style>.r{display:none} .dia{display:none} .dia.ativo{display:block} label.h{display:block;border:1px solid #ccc;margin:2px}</style>
</head><body><ul><li>Entre no Sistema</li><li>Faça Sua Busca</li><li>Escolha um Horário</li><li>Confirme Sua Consulta</li></ul>"""
MENU = """<p>Central de Marcação por Telefone: (21) 4063-9178</p>
<a href="/agendamento/index.php/painel">Marcar Nova Consulta</a>
<a href="/agendamento/index.php/painel/agenda">Buscar/Cancelar Agendamentos</a>
<a href="/agendamento/index.php/cadastro/trocaSenha">Trocar Senha</a>
<a href="/agendamento/index.php/inicial/logout">Sair do Sistema</a></body></html>"""


def pag(corpo: str, menu=True) -> bytes:
    return (TOPO + corpo + (MENU if menu else "</body></html>")).encode()


def br(d: dt.date) -> str:
    return d.strftime("%d/%m/%Y")


class H(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def enviar(self, corpo: bytes, tipo="text/html; charset=utf-8", extra=None):
        self.send_response(200)
        self.send_header("Content-Type", tipo)
        for k, v in (extra or {}).items():
            self.send_header(k, v)
        self.end_headers()
        self.wfile.write(corpo)

    def ir(self, para, extra=None):
        self.send_response(302)
        self.send_header("Location", para)
        for k, v in (extra or {}).items():
            self.send_header(k, v)
        self.end_headers()

    def logado(self):
        return f"ci_session={SESSAO['atual']}" in (self.headers.get("Cookie") or "")

    def tela_login(self, erro=""):
        return pag(f"""<h2>Sistema de Marcção de Consultas</h2><p>{erro}</p>
<p>Militar, entre com seu RG e senha da Intranet CBMERJ.</p>
<form method=post action="/agendamento/index.php/inicial/login">
<input type=text name=rg id=rg placeholder="nº RG (militares) ou matrícula (pensionistas)">
<input type=password name=senha id=senha placeholder="senha">
<div class="g-recaptcha"><label><input type=checkbox id=robo> Não sou um robô</label></div>
<textarea name=g-recaptcha-response id=g-recaptcha-response style="display:none"></textarea>
<input type=submit value="Entrar" class="login login-submit"></form>
<script>/* faz o papel da pessoa que clica no captcha, 4 s depois */
setTimeout(() => {{ document.getElementById('robo').checked = true;
  document.getElementById('g-recaptcha-response').value = 'token-de-teste-0123456789'; }}, 4000);</script>""", menu=False)

    # ------------------------------------------------------------------ GET
    def do_GET(self):
        u = urllib.parse.urlparse(self.path)
        q = dict(urllib.parse.parse_qsl(u.query))
        p = u.path
        if p == "/__registro":
            return self.enviar(json.dumps(REGISTRO).encode(), "application/json")
        if p == "/__deslogar":
            SESSAO["atual"] = "s" + str(int(SESSAO["atual"][1:]) + 1)
            return self.enviar(b"ok")
        if p in ("/agendamento/index.php", "/agendamento/", "/agendamento/index.php/inicial"):
            return self.enviar(self.tela_login())
        if not self.logado():
            return self.ir("/agendamento/index.php")
        if p == "/agendamento/index.php/painel":
            return self.enviar(self.painel())
        if p == "/agendamento/index.php/painel/unidades":
            return self.enviar(json.dumps(UNIDADES.get(q.get("esp", ""), {})).encode(), "application/json")
        if p == "/agendamento/index.php/painel/profissionais":
            return self.enviar(json.dumps(PROFISSIONAIS.get(q.get("ueo", ""), [])).encode(), "application/json")
        if p == "/agendamento/index.php/painel/agenda":
            linhas = "".join(f"<tr><td>{a['pac']}</td><td>{a['esp']}</td><td>{a['data']}</td><td>{a['hora']}</td>"
                             f"<td><a href='/agendamento/index.php/painel/cancela/{i}'>Cancelar</a></td></tr>"
                             for i, a in enumerate(AGENDA))
            return self.enviar(pag(f"<h2>Meus Agendamentos</h2><table>{linhas}</table>"))
        if p.startswith("/agendamento/index.php/painel/cancela"):
            REGISTRO["cancelados"].append(p)
            return self.enviar(pag("Cancelado"))
        if p == "/agendamento/index.php/inicial/logout":
            SESSAO["atual"] = "s" + str(int(SESSAO["atual"][1:]) + 1)
            return self.ir("/agendamento/index.php")
        self.enviar(b"404")

    def painel(self) -> bytes:
        pacs = "".join(f'<div><input type=radio class=r name=paciente id="paciente_{k}" value="{k}">'
                       f'<label for="paciente_{k}"> {html.escape(v)}</label></div>' for k, v in PACIENTES.items())
        esps = "".join(f'<option value="{k}">{html.escape(v)}</option>' for k, v in ESPECIALIDADES.items())
        return pag(f"""<form method=post action="/agendamento/index.php/painel/busca" id=formulario>
<h3>Escolha o Paciente</h3>{pacs}
<h3>Escolha as Opções</h3>
<select name=especialidade id=especialidade><option disabled selected>Escolha a Especialidade</option>{esps}</select>
<select name=origem id=origem style="display:none"><option disabled selected>Escolha a Unidade</option></select>
<select name=profissional id=profissional style="display:none"><option disabled selected value="">Escolha o Profissional (Opcional)</option></select>
<input type=submit id=busca value="Buscar Horários" class="btn btn-primary" style="display:none">
</form>
<script>
const $ = id => document.getElementById(id);
$('especialidade').addEventListener('change', async () => {{
  $('origem').style.display = 'none'; $('profissional').style.display = 'none'; $('busca').style.display = 'none';
  await new Promise(r => setTimeout(r, 400));   // servidor lento
  const us = await (await fetch('/agendamento/index.php/painel/unidades?esp=' + $('especialidade').value)).json();
  $('origem').innerHTML = '<option disabled selected>Escolha a Unidade</option>' +
     Object.entries(us).map(([k, v]) => `<option value="${{k}}">${{v}}</option>`).join('');
  $('origem').style.display = '';
}});
$('origem').addEventListener('change', async () => {{
  const ps = await (await fetch('/agendamento/index.php/painel/profissionais?ueo=' + $('origem').value)).json();
  $('profissional').innerHTML = '<option disabled selected value="">Escolha o Profissional (Opcional)</option>' +
     ps.map(p => `<option>${{p}}</option>`).join('');
  $('profissional').style.display = ''; $('busca').style.display = '';
}});
$('formulario').addEventListener('submit', e => {{
  if (!document.querySelector('input[name=paciente]:checked')) {{ e.preventDefault(); alert('Escolha o paciente'); }}
}});
</script>""")

    # ------------------------------------------------------------------ POST
    def do_POST(self):
        tam = int(self.headers.get("Content-Length") or 0)
        f = dict(urllib.parse.parse_qsl(self.rfile.read(tam).decode()))
        p = self.path
        if p == "/agendamento/index.php/inicial/login":
            if len(f.get("g-recaptcha-response", "")) < 10:
                return self.enviar(self.tela_login("Marque a opção Não sou um robô."))
            if f.get("rg") == "12345" and f.get("senha") == "segredo":
                REGISTRO["logins"] += 1
                return self.ir("/agendamento/index.php/painel", {"Set-Cookie": f"ci_session={SESSAO['atual']}; Path=/"})
            return self.enviar(self.tela_login("RG ou senha inválidos."))
        if not self.logado():
            return self.ir("/agendamento/index.php")
        if p == "/agendamento/index.php/painel/busca":
            return self.enviar(self.busca(f))
        if p == "/agendamento/index.php/painel/confirma":
            return self.enviar(self.confirma(f))
        if p == "/agendamento/index.php/painel/marca":
            return self.enviar(self.marca(f))
        self.enviar(b"404")

    def busca(self, f) -> bytes:
        REGISTRO["buscas"] += 1
        pac = PACIENTES[f["paciente"]].split(" (")[0]
        esp, ueo, mais = f.get("especialidade", ""), f.get("origem", ""), int(f.get("mais", "0"))
        vagas = VAGAS.get((esp, ueo), [])
        datas = sorted({d for d, _, _ in vagas})[: 3 * (mais + 1)]
        if not datas:
            return pag(f"<p>Paciente: {pac}</p><p>Infelizmente não foram encontrados horários disponíveis. "
                       "Tente novamente depois ou escolha outra unidade.</p><p>1.2105</p>")
        ocultos = "".join(f'<input type=hidden name="{k}" value="{html.escape(v)}">'
                          for k, v in f.items() if k in ("paciente", "especialidade", "origem", "profissional"))
        blocos, n = [], 0
        for i, d in enumerate(datas):
            radios = ""
            for dd, h, med in vagas:
                if dd != d:
                    continue
                n += 1
                radios += (f'<input type=radio class=r name=horario id=radio_{n} value="7009|{d.isoformat()} {h}:00">'
                           f'<label class=h for=radio_{n}>{h}<br>{med}<br>7º GBM<br>{ESPECIALIDADES[esp]}</label>')
            blocos.append(f'<div class="dia{" ativo" if i == 0 else ""}" data-dia="{br(d)}"><h4>{br(d)} - {DIAS_PT[d.weekday()]}</h4>{radios}</div>')
        opcoes = "".join(f'<option value="{br(d)}">{br(d)} - {DIAS_PT[d.weekday()]}</option>' for d in datas)
        return pag(f"""<p>Paciente: {pac}</p>
<form method=post action="/agendamento/index.php/painel/confirma" id=form_marcacao>
<input type=hidden name=paciente id=paciente value="{f['paciente']}">
{''.join(blocos)}
<h4>Datas Disponíveis</h4>
<select name=dias id=dias>{opcoes}<option value="mais">Buscar mais horários</option></select>
<div class=btn onclick="marca()">Marcar Neste Horário</div>
</form>
<form method=post action="/agendamento/index.php/painel/busca" id=form_mais>{ocultos}<input type=hidden name=mais value="{mais + 1}"></form>
<script>
document.getElementById('dias').addEventListener('change', e => {{
  if (e.target.value === 'mais') {{ document.getElementById('form_mais').submit(); return; }}
  document.querySelectorAll('.dia').forEach(x => x.classList.toggle('ativo', x.dataset.dia === e.target.value));
}});
function marca() {{
  if (!document.querySelector('input[name=horario]:checked')) {{ alert('Escolha um horário'); return; }}
  document.getElementById('form_marcacao').submit();
}}
</script>""")

    def confirma(self, f) -> bytes:
        _, quando = f["horario"].split("|")
        d = dt.date.fromisoformat(quando[:10])
        return pag(f"""<h3>Confirme os Dados da sua Consulta</h3>
<p>Paciente: {PACIENTES[f['paciente']].split(' (')[0]}</p><p>Especialidade: PEDIATRIA (ATÉ 17 ANOS)</p>
<p>Local: 7º GBM - BARRA MANSA</p><p>Profissional: CAP CINTHIA GANGANA</p>
<p>Data: {br(d)}</p><p>Horário: {quando[11:16]}</p>
<form method=post action="/agendamento/index.php/painel/marca">
<input type=text name=telefone id=telefone placeholder="Digite seu telefone">
<input type=text name=celular id=celular placeholder="Digite seu celular (obrigatório)">
<input type=text name=email id=email placeholder="Digite seu e-mail (obrigatório)">
<input type=hidden name=paciente_id id=paciente_id value="{f['paciente']}">
<input type=hidden name=data id=data value="{br(d)}"><input type=hidden name=hora id=hora value="{quando[11:16]}">
<input type=submit id=confirmar value="Confirmar Consulta" class="login login-submit">
<input type=button id=cancelar value="Cancelar" onclick="cancela()" class="login login-submit">
</form>
<script>
function cancela() {{ location.href = '/agendamento/index.php/painel/cancela/confirmacao'; }}
// máscara simples como a do site: só aceita dígitos e formata (21) 99999-9999
document.getElementById('celular').addEventListener('input', e => {{
  const n = e.target.value.replace(/\\D/g, '').slice(0, 11);
  e.target.value = n.length > 2 ? `(${{n.slice(0, 2)}}) ${{n.slice(2, 7)}}${{n.length > 7 ? '-' + n.slice(7) : ''}}` : n;
}});
</script>""")

    def marca(self, f) -> bytes:
        if not (f.get("celular") and f.get("email")):
            return pag("<p>Erro: preencha celular e e-mail.</p>")
        d = dt.datetime.strptime(f["data"], "%d/%m/%Y").date()
        for k, (dd, h, _m) in enumerate(list(VAGAS[("3", "10")])):
            if dd == d and h == f["hora"]:
                VAGAS[("3", "10")].pop(k)
                break
        else:
            return pag("<p>Erro: horário indisponível.</p>")
        pac = PACIENTES[f["paciente_id"]].split(" (")[0]
        AGENDA.append({"data": f["data"], "hora": f["hora"], "esp": "PEDIATRIA (ATÉ 17 ANOS)", "pac": pac})
        REGISTRO["marcados"].append({"pac": pac, "data": f["data"], "hora": f["hora"],
                                     "celular": f["celular"], "telefone": f.get("telefone", ""), "email": f["email"]})
        return pag("<p>Consulta marcada. Compareça com 15 minutos de antecedência.</p>")


if __name__ == "__main__":
    ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1]) if len(sys.argv) > 1 else 8767), H).serve_forever()
