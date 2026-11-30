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
    print("\nRESULTADO:", "OK" if not falhas else "FALHOU")
    for f in falhas:
        print(" -", f)
    return 1 if falhas else 0


if __name__ == "__main__":
    sys.exit(main())
