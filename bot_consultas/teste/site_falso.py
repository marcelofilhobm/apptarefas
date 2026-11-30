"""Site falso, parecido com um sistema de agendamento, só para testar o bot.

    python teste/site_falso.py 8765
"""
from __future__ import annotations

import datetime as dt
import html
import os
import json
import sys
import urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

HOJE = dt.date.today()


def proximo(dia_semana: int, semanas: int = 1) -> dt.date:
    d = HOJE + dt.timedelta(days=1)
    while d.weekday() != dia_semana:
        d += dt.timedelta(days=1)
    return d + dt.timedelta(weeks=semanas - 1)


TER, QUA = proximo(1), proximo(2)
VAGAS = {  # especialidade -> data -> horários
    "CARDIOLOGIA": {TER.strftime("%d/%m/%Y"): ["14:00", "08:40"], QUA.strftime("%d/%m/%Y"): ["08:20", "15:00"]},
    "DERMATOLOGIA": {},
    "ORTOPEDIA": {QUA.strftime("%d/%m/%Y"): ["16:00"]},
}
REGISTRO = {"marcados": [], "cancelados": [], "logins": 0}
CAPTCHA = bool(os.environ.get("FALSO_CAPTCHA"))   # simula o "não sou um robô"
SESSAO = {"atual": "s1"}

PAGINA = """<!doctype html><html><head><meta charset=utf-8><title>{titulo}</title>
<style>.modal{{display:none}} .modal.show{{display:block;border:1px solid}}</style></head><body>{corpo}</body></html>"""


def pagina(titulo, corpo):
    return PAGINA.format(titulo=titulo, corpo=corpo).encode()


class H(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def enviar(self, corpo: bytes, tipo="text/html; charset=utf-8", status=200, extra=None):
        self.send_response(status)
        self.send_header("Content-Type", tipo)
        for k, v in (extra or {}).items():
            self.send_header(k, v)
        self.end_headers()
        self.wfile.write(corpo)

    def redirecionar(self, para, extra=None):
        self.send_response(302)
        self.send_header("Location", para)
        for k, v in (extra or {}).items():
            self.send_header(k, v)
        self.end_headers()

    def logado(self):
        return f"sessao={SESSAO['atual']}" in (self.headers.get("Cookie") or "")

    def do_GET(self):
        u = urllib.parse.urlparse(self.path)
        q = dict(urllib.parse.parse_qsl(u.query))
        if u.path == "/__registro":
            return self.enviar(json.dumps(REGISTRO).encode(), "application/json")
        if u.path == "/__deslogar":   # derruba a sessão, como se tivesse expirado
            SESSAO["atual"] = "s" + str(int(SESSAO["atual"][1:]) + 1)
            return self.enviar(b"ok")
        if u.path == "/login":
            # O captcha falso se resolve sozinho em 4 s, fazendo o papel da pessoa que clica.
            captcha = ("""<div class=g-recaptcha><label><input type=checkbox id=robo> Não sou um robô</label>
                <textarea name=g-recaptcha-response style=display:none></textarea></div>
                <script>setTimeout(() => { document.getElementById('robo').checked = true;
                  document.querySelector('[name=g-recaptcha-response]').value = 'token-de-teste-123456'; }, 4000);</script>"""
                       if CAPTCHA else "")
            return self.enviar(pagina("Login", f"""<h2>Acesso</h2><form method=post action=/login>
                <label>CPF <input name=cpf type=text></label> <label>Senha <input name=senha type=password></label>
                <label><input type=checkbox name=lembrar> Manter conectado</label>
                {captcha}<button type=submit>Entrar</button></form>"""))
        if not self.logado():
            return self.redirecionar("/login")
        if u.path == "/painel":
            meus = "".join(f"<tr><td>{html.escape(m['data'])}</td><td>{html.escape(m['hora'])}</td><td>{html.escape(m['esp'])}</td>"
                           f"<td><a href='/cancelar?id={i}'>Cancelar</a></td></tr>" for i, m in enumerate(REGISTRO["marcados"]))
            meus += "<tr><td>05/01/2027</td><td>09:00</td><td>CLINICA GERAL</td><td><a href='/cancelar?id=99'>Cancelar</a></td></tr>"
            return self.enviar(pagina("Painel", f"""
<h2>Meus agendamentos</h2><table>{meus}</table>
<h2>Novo agendamento</h2>
<div class=form-group><label for=pac>Paciente</label><select id=pac name=paciente><option value="">Selecione</option>
 <option value=1>MARIA DA SILVA</option><option value=2>JOÃO DA SILVA</option></select></div>
<div class=form-group><label for=esp>Especialidade</label><select id=esp name=especialidade><option value="">Selecione</option>
 <option>CARDIOLOGIA</option><option>DERMATOLOGIA</option><option>ORTOPEDIA</option></select></div>
<div class=form-group><label for=data>Data</label><select id=data name=data><option value="">Selecione a data</option></select></div>
<button id=pesq type=button>Pesquisar</button>
<div id=res></div>
<script>
document.getElementById('esp').addEventListener('change', async e => {{
  const r = await fetch('/api/datas?esp=' + encodeURIComponent(e.target.value)); const ds = await r.json();
  const s = document.getElementById('data'); s.innerHTML = '<option value="">Selecione a data</option>' + ds.map(d => `<option>${{d}}</option>`).join('');
}});
document.getElementById('pesq').addEventListener('click', async () => {{
  const esp = document.getElementById('esp').value, data = document.getElementById('data').value;
  const r = await fetch(`/api/horarios?esp=${{encodeURIComponent(esp)}}&data=${{encodeURIComponent(data)}}`);
  document.getElementById('res').innerHTML = await r.text();
}});
</script>"""))
        if u.path == "/api/datas":
            return self.enviar(json.dumps(list(VAGAS.get(q.get("esp", ""), {}).keys())).encode(), "application/json")
        if u.path == "/api/horarios":
            hs = VAGAS.get(q.get("esp", ""), {}).get(q.get("data", ""), [])
            if not hs:
                return self.enviar("<p>Não há horários disponíveis.</p>".encode())
            linhas = "".join(f"<tr><td>{q['data']}</td><td>{h}</td><td>Dr. Fulano</td>"
                             f"<td><a class=btn href='/agendar?esp={urllib.parse.quote(q['esp'])}&data={q['data']}&hora={h}'>Agendar</a></td></tr>"
                             for h in hs)
            return self.enviar(f"<table><tr><th>Data</th><th>Hora</th><th>Médico</th><th></th></tr>{linhas}</table>".encode())
        if u.path == "/agendar":
            return self.enviar(pagina("Confirmar", f"""<h2>Confirmar agendamento</h2>
<p>{html.escape(q['esp'])} - {q['data']} às {q['hora']}</p>
<form method=post action=/confirmar onsubmit="return confirm('Confirma o agendamento?')">
<input type=hidden name=esp value="{html.escape(q['esp'])}"><input type=hidden name=data value="{q['data']}"><input type=hidden name=hora value="{q['hora']}">
<div class=form-group><label for=tel>Celular</label><input id=tel name=celular type=tel></div>
<div class=form-group><label for=em>E-mail</label><input id=em name=email type=email></div>
<label><input type=checkbox name=termo value=1> Declaro que li as orientações</label><br>
<a href=/painel class=btn>Voltar</a> <button type=submit>Confirmar agendamento</button></form>"""))
        if u.path == "/cancelar":
            REGISTRO["cancelados"].append(q.get("id"))
            return self.enviar(pagina("Cancelado", "Agendamento cancelado"))
        self.enviar(b"nao achei", status=404)

    def do_POST(self):
        tam = int(self.headers.get("Content-Length") or 0)
        f = dict(urllib.parse.parse_qsl(self.rfile.read(tam).decode()))
        if self.path == "/login":
            if CAPTCHA and len(f.get("g-recaptcha-response", "")) < 10:
                return self.enviar(pagina("Login", "Erro: marque o não sou um robô <a href=/login>voltar</a>"))
            if f.get("cpf") == "12345678900" and f.get("senha") == "segredo":
                REGISTRO["lembrar"] = f.get("lembrar") == "on"
                REGISTRO["logins"] += 1
                return self.redirecionar("/painel", {"Set-Cookie": f"sessao={SESSAO['atual']}; Path=/"})
            return self.enviar(pagina("Login", "Senha errada <a href=/login>voltar</a>"))
        if not self.logado():
            return self.redirecionar("/login")
        if self.path == "/confirmar":
            if not (f.get("celular") and f.get("email") and f.get("termo")):
                return self.enviar(pagina("Erro", "Erro: preencha todos os campos"))
            hs = VAGAS[f["esp"]][f["data"]]
            if f["hora"] not in hs:
                return self.enviar(pagina("Erro", "Erro: horário indisponível"))
            hs.remove(f["hora"])
            REGISTRO["marcados"].append({"esp": f["esp"], "data": f["data"], "hora": f["hora"],
                                         "celular": f["celular"], "email": f["email"]})
            return self.enviar(pagina("OK", "<div class=alert>Agendamento realizado com sucesso!</div><a href=/painel>Painel</a>"))
        self.enviar(b"?", status=404)


if __name__ == "__main__":
    ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1]) if len(sys.argv) > 1 else 8765), H).serve_forever()
