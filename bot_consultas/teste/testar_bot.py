"""Roda o bot contra o site falso e confere se ele marcou certo.

    python teste/testar_bot.py
"""
from __future__ import annotations

import json
import os
import subprocess
import sys
import tempfile
import time
import urllib.request
from pathlib import Path

AQUI = Path(__file__).resolve().parent
BOT = AQUI.parent
PORTA = 8765
URL = f"http://127.0.0.1:{PORTA}"


def registro():
    return json.loads(urllib.request.urlopen(f"{URL}/__registro").read())


def rodar(config: str, dados: Path, *args) -> str:
    cfg = dados / "config.toml"
    cfg.write_text(config, encoding="utf-8")
    env = dict(os.environ, BOT_DADOS=str(dados))
    r = subprocess.run([sys.executable, str(BOT / "bot.py"), "--config", str(cfg), "--uma-vez", *args],
                       capture_output=True, text=True, env=env, timeout=180)
    print(r.stdout, r.stderr)
    return r.stdout + r.stderr


BASE = f"""
[conta]
url_painel = "{URL}/painel"
usuario = "12345678900"
senha = "segredo"
[contato]
telefone = "21988887777"
email = "teste@exemplo.com"
[avisos]
som = false
[site]
passos = [
  {{escolher = "{{paciente}}"}},
  {{escolher = "{{especialidade}}"}},
  {{varrer = "Data"}},
  {{clicar = "Pesquisar"}},
]
"""

PEDIDOS = """
[[pedido]]
paciente = "Maria da Silva"
especialidade = "cardiologia"
dias_semana = ["qua"]
horario_de = "07:00"
horario_ate = "12:00"

[[pedido]]
paciente = "Joao da Silva"
especialidade = "Dermatologia"
"""


def testar_captcha() -> list[str]:
    """Site com "não sou um robô" e sessão que cai no meio da madrugada."""
    global URL
    falhas = []
    porta = PORTA + 1
    URL_ANTIGA, URL = URL, f"http://127.0.0.1:{porta}"
    servidor = subprocess.Popen([sys.executable, str(AQUI / "site_falso.py"), str(porta)],
                                env=dict(os.environ, FALSO_CAPTCHA="1"))
    try:
        time.sleep(1)
        with tempfile.TemporaryDirectory() as tmp:
            dados = Path(tmp)
            config = BASE.replace(URL_ANTIGA, URL) + "[bot]\nintervalo_segundos = 20\nintervalo_madrugada_segundos = 20\n" + PEDIDOS
            (dados / "config.toml").write_text(config, encoding="utf-8")
            env = dict(os.environ, BOT_DADOS=str(dados), BOT_SEM_JANELA="1")
            log = open(dados / "saida.txt", "w")
            bot = subprocess.Popen([sys.executable, str(BOT / "bot.py"), "--config", str(dados / "config.toml")],
                                   stdout=log, stderr=subprocess.STDOUT, env=env)
            def esperar_texto(t, limite):
                fim = time.time() + limite
                while time.time() < fim:
                    if (dados / "saida.txt").read_text().count(t) >= 1:
                        return True
                    time.sleep(1)
                return False
            if not esperar_texto("servem: 1", 90):
                falhas.append("captcha: não entrou depois do 'não sou um robô'")
            n1 = registro()["logins"]
            urllib.request.urlopen(f"{URL}/__deslogar").read()   # sessão expira
            time.sleep(55)
            reg = registro()
            bot.terminate(); bot.wait(10)
            saida = (dados / "saida.txt").read_text()
            print(saida)
            if n1 != 1 or reg["logins"] != 2:
                falhas.append(f"captcha: esperava 2 logins, houve {reg['logins']}")
            if "preciso de você" not in saida:
                falhas.append("captcha: não pediu ajuda no celular")
            if not reg.get("lembrar"):
                falhas.append("captcha: não marcou 'manter conectado'")
            if saida.count("servem: 1") < 2:
                falhas.append("captcha: não voltou a vigiar depois de logar de novo")
    finally:
        servidor.terminate()
        URL = URL_ANTIGA
    return falhas


def main() -> int:
    servidor = subprocess.Popen([sys.executable, str(AQUI / "site_falso.py"), str(PORTA)])
    falhas = []
    try:
        time.sleep(1)
        with tempfile.TemporaryDirectory() as tmp:
            dados = Path(tmp)
            # 1) modo teste: só avisa, não marca
            saida = rodar(BASE + "[bot]\nmarcar_automaticamente = false\n" + PEDIDOS, dados)
            reg = registro()
            if reg["marcados"]:
                falhas.append("marcou em modo teste")
            if reg["logins"] != 1:
                falhas.append("não fez login sozinho")
            if "VAGA: CARDIOLOGIA" not in saida.upper():
                falhas.append("não avisou a vaga em modo teste")
            if "Dermatologia: nenhuma" not in saida:
                falhas.append("não registrou a falta de vaga")
            # 2) marcando de verdade
            saida = rodar(BASE + "[bot]\nmarcar_automaticamente = true\n" + PEDIDOS, dados)
            reg = registro()
            m = reg["marcados"]
            if len(m) != 1 or m[0]["hora"] != "08:20" or m[0]["esp"] != "CARDIOLOGIA":
                falhas.append(f"marcação errada: {m}")
            elif m[0]["celular"] != "21988887777" or m[0]["email"] != "teste@exemplo.com":
                falhas.append(f"campos de contato errados: {m}")
            if reg["cancelados"]:
                falhas.append(f"CLICOU EM CANCELAR: {reg['cancelados']}")
            estado = json.loads((dados / "estado.json").read_text(encoding="utf-8"))
            if "Maria da Silva | cardiologia" not in estado["marcados"]:
                falhas.append("não salvou o pedido como marcado")
            # 3) rodar de novo não pode marcar outra vez a mesma
            rodar(BASE + "[bot]\nmarcar_automaticamente = true\n" + PEDIDOS, dados)
            if len(registro()["marcados"]) != 1:
                falhas.append("marcou duas vezes o mesmo pedido")
    finally:
        servidor.terminate()
    falhas += testar_captcha()
    print("\nRESULTADO:", "OK" if not falhas else "FALHOU")
    for f in falhas:
        print(" -", f)
    return 1 if falhas else 0


if __name__ == "__main__":
    sys.exit(main())
