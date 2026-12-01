"""Roda o bot no modo "cbmerj" contra a réplica do site e confere tudo.

    python teste/testar_cbmerj.py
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
PORTA = 8767
URL = f"http://127.0.0.1:{PORTA}"


def registro():
    return json.loads(urllib.request.urlopen(f"{URL}/__registro").read())


def rodar(dados: Path, config: str) -> str:
    (dados / "config.toml").write_text(config, encoding="utf-8")
    env = dict(os.environ, BOT_DADOS=str(dados), BOT_SEM_JANELA="1")
    r = subprocess.run([sys.executable, str(BOT / "bot.py"), "--config", str(dados / "config.toml"), "--uma-vez"],
                       capture_output=True, text=True, env=env, timeout=300)
    print(r.stdout, r.stderr)
    return r.stdout + r.stderr


BASE = f"""
[conta]
url_painel = "{URL}/agendamento/index.php/painel"
usuario = "12345"
senha = "segredo"
[contato]
celular = "(21) 98888-7777"
telefone = "2133334444"
email = "teste@exemplo.com"
[avisos]
som = false
[site]
modo = "cbmerj"
"""

# Cicrano: pediatria só às segundas de manhã -> só existe depois de "Buscar mais horários".
# Fulano: endocrinologia, sem vaga em nenhuma unidade.
PEDIDOS = """
[[pedido]]
paciente = "cicrano"
especialidade = "pediatria"
unidades = ["barra mansa", "campinho"]
dias_semana = ["seg"]
horario_de = "07:00"
horario_ate = "12:00"

[[pedido]]
paciente = "FULANO DE TAL"
especialidade = "ENDOCRINOLOGIA"
"""


def main() -> int:
    servidor = subprocess.Popen([sys.executable, str(AQUI / "site_falso_cbmerj.py"), str(PORTA)])
    falhas = []
    try:
        time.sleep(1)
        with tempfile.TemporaryDirectory() as tmp:
            dados = Path(tmp)
            saida = rodar(dados, BASE + "[bot]\nmarcar_automaticamente = false\n" + PEDIDOS)
            reg = registro()
            if reg["logins"] != 1:
                falhas.append("não entrou depois do 'não sou um robô'")
            if reg["marcados"]:
                falhas.append("marcou em modo teste")
            if "VAGA: pediatria" not in saida:
                falhas.append("não avisou a vaga de segunda (que só aparece em 'Buscar mais horários')")
            if "POSTO MÉDICO - MAMBUCABA): nenhuma vaga" not in saida or "NITERÓI): nenhuma vaga" not in saida:
                falhas.append("não olhou todas as unidades da endocrinologia")
            if "GASTRO" in saida.upper():
                falhas.append("escolheu a especialidade errada")

            saida = rodar(dados, BASE + "[bot]\nmarcar_automaticamente = true\n" + PEDIDOS)
            reg = registro()
            m = reg["marcados"]
            if len(m) != 1 or m[0]["pac"] != "CICRANO SOUZA SILVA" or m[0]["hora"] != "09:00":
                falhas.append(f"marcação errada: {m}")
            elif m[0]["celular"] != "(21) 98888-7777" or m[0]["email"] != "teste@exemplo.com" or m[0]["telefone"] != "2133334444":
                falhas.append(f"contato errado: {m}")
            if reg["cancelados"]:
                falhas.append(f"CLICOU EM CANCELAR: {reg['cancelados']}")
            estado = json.loads((dados / "estado.json").read_text(encoding="utf-8"))
            info = estado["marcados"].get("cicrano | pediatria", {})
            if not info.get("conferido"):
                falhas.append(f"não conferiu na agenda: {info}")
            if "MARCADO: pediatria" not in saida:
                falhas.append("não avisou que marcou")

            rodar(dados, BASE + "[bot]\nmarcar_automaticamente = true\n" + PEDIDOS)
            if len(registro()["marcados"]) != 1:
                falhas.append("marcou duas vezes")
    finally:
        servidor.terminate()
    print("\nRESULTADO:", "OK" if not falhas else "FALHOU")
    for f in falhas:
        print(" -", f)
    return 1 if falhas else 0


if __name__ == "__main__":
    sys.exit(main())
