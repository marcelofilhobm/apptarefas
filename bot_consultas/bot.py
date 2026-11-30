"""Vigia as vagas de consulta e marca sozinho quando aparece uma que serve.

Uso:
    python bot.py                 # fica rodando até marcar tudo (Ctrl+C para parar)
    python bot.py --uma-vez       # olha uma vez só e sai (bom para testar)
    python bot.py --testar-aviso  # só manda um aviso de teste para o celular
"""
from __future__ import annotations

import argparse
import time

from playwright.sync_api import sync_playwright

import comum as c


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--config")
    ap.add_argument("--uma-vez", action="store_true")
    ap.add_argument("--testar-aviso", action="store_true")
    args = ap.parse_args()
    cfg = c.carregar_config(args.config)

    if args.testar_aviso:
        c.avisar(cfg, "Teste do bot de consultas", "Se você recebeu isto, os avisos estão funcionando.")
        return
    if not cfg["pedidos"]:
        raise SystemExit("Nenhum [[pedido]] no config.toml.")

    estado = c.carregar_estado()
    ja_avisadas: dict[str, float] = {}
    modo = "MARCA SOZINHO" if cfg["bot"]["marcar_automaticamente"] else "SÓ AVISA (modo teste)"
    c.log(f"Bot iniciado - {modo}. Pedidos:")
    for p in cfg["pedidos"]:
        feito = " (já marcado)" if p.chave in estado["marcados"] else ""
        c.log(f"  - {p.chave}: {','.join(p.dias_semana) or 'qualquer dia'} {p.horario_de}-{p.horario_ate}{feito}")

    with sync_playwright() as pw:
        visivel = bool(cfg["bot"]["mostrar_navegador"])
        ctx, pagina = c.abrir_navegador(pw, visivel)
        erros_seguidos = 0
        try:
            while True:
                pendentes = [p for p in cfg["pedidos"] if p.chave not in estado["marcados"]]
                if not pendentes:
                    c.avisar(cfg, "Bot de consultas: tudo marcado", "Todos os pedidos foram marcados. Bot parou.")
                    break
                try:
                    for pedido in pendentes:
                        verificar(pagina, pedido, cfg, estado, ja_avisadas)
                    erros_seguidos = 0
                except c.PrecisaLogin:
                    ctx, pagina, visivel = pedir_login(pw, ctx, pagina, visivel, cfg)
                    continue
                except Exception as e:  # noqa: BLE001
                    erros_seguidos += 1
                    c.log(f"Erro: {type(e).__name__}: {str(e)[:300]}")
                    c.foto(pagina, "erro")
                    if erros_seguidos in (3, 10) or erros_seguidos % 30 == 0:
                        c.avisar(cfg, "Bot de consultas com problema",
                                 f"{erros_seguidos} erros seguidos. Último: {str(e)[:200]}", urgente=False)
                if args.uma_vez:
                    break
                espera = c.intervalo(cfg)
                c.log(f"Próxima olhada em {espera:.0f}s.")
                time.sleep(espera)
        except KeyboardInterrupt:
            c.log("Parado por você (Ctrl+C).")
        finally:
            ctx.close()


def verificar(pagina, pedido: c.Pedido, cfg: dict, estado: dict, ja_avisadas: dict) -> None:
    excluidas: set[str] = set()
    for _tentativa in range(3):
        resultado = {"tentou": None}

        def na_tela(pg, contexto: list[str]) -> bool:
            vagas = c.achar_vagas(pg, cfg, contexto)
            onde = f" ({' / '.join(contexto)})" if contexto else ""
            if not vagas:
                c.log(f"{pedido.chave}{onde}: nenhuma vaga na tela.")
                return False
            boas, talvez = [], []
            for v in vagas:
                chave_vaga = f"{pedido.chave}|{v.descricao()}|{v.contexto[:80]}"
                if chave_vaga in excluidas:
                    continue
                nota, motivo = c.avaliar(v, pedido)
                (boas if nota == "sim" else talvez if nota == "talvez" else []).append(v)
            c.log(f"{pedido.chave}{onde}: {len(vagas)} horário(s) na tela - "
                  + ", ".join(v.descricao() for v in vagas[:15]) + (" ..." if len(vagas) > 15 else "")
                  + f" | servem: {len(boas)}")
            novas = [v for v in boas + talvez if _nova(ja_avisadas, pedido, v)]
            if not boas:
                if novas:
                    c.avisar(cfg, f"Vaga? {pedido.especialidade}",
                             f"{pedido.paciente}: apareceu horário mas não consegui ler a data: "
                             + "; ".join(v.descricao() + " " + v.contexto[:60] for v in novas[:5])
                             + ". Confira no site!")
                return False
            boas.sort(key=lambda v: (v.data or c.dt.date.max, v.hora))
            vaga = boas[0]
            if not cfg["bot"]["marcar_automaticamente"]:
                if novas:
                    c.avisar(cfg, f"VAGA: {pedido.especialidade}",
                             f"{pedido.paciente}: " + "; ".join(v.descricao() for v in boas[:6])
                             + ". (modo teste: não marquei - corra lá!)")
                return True
            c.log(f">>> Marcando {pedido.chave} em {vaga.descricao()} ...")
            resultado["tentou"] = vaga
            ok, msg = c.marcar(pg, vaga, pedido, cfg)
            if ok:
                estado["marcados"][pedido.chave] = {"quando": vaga.descricao(), "detalhe": vaga.contexto[:200],
                                                    "marcado_em": c.agora()}
                c.salvar_estado(estado)
                c.avisar(cfg, f"MARCADO: {pedido.especialidade}",
                         f"{pedido.paciente}: {vaga.descricao()} - {vaga.contexto[:120]}. Confira no site.")
            else:
                excluidas.add(f"{pedido.chave}|{vaga.descricao()}|{vaga.contexto[:80]}")
                c.avisar(cfg, f"Tentei marcar e falhou: {pedido.especialidade}",
                         f"{pedido.paciente} {vaga.descricao()}: {msg}. Vou tentar de novo.")
            resultado["ok"] = ok
            return True

        c.percorrer(pagina, pedido, cfg, na_tela)
        if not resultado["tentou"] or resultado.get("ok"):
            return
        c.log("Tentando de novo logo em seguida (pode ter outra vaga)...")


def _nova(ja_avisadas: dict, pedido: c.Pedido, v: c.Vaga) -> bool:
    chave = f"{pedido.chave}|{v.descricao()}"
    agora = time.time()
    if agora - ja_avisadas.get(chave, 0) < 15 * 60:   # não repete o mesmo aviso por 15 min
        return False
    ja_avisadas[chave] = agora
    return True


def pedir_login(pw, ctx, pagina, visivel: bool, cfg: dict):
    """A sessão caiu e não deu para logar sozinho: abre a janela e espera você logar."""
    if not visivel:
        ctx.close()
        ctx, pagina = c.abrir_navegador(pw, True)
        visivel = True
    pagina.goto(cfg["conta"]["url_painel"])
    c.avisar(cfg, "Bot de consultas: faça login",
             "A sessão no site caiu. Faça login na janela do navegador que o bot abriu no computador.")
    fim = time.time() + 30 * 60
    while time.time() < fim:
        pagina.wait_for_timeout(5000)
        try:
            if not c.precisa_login(pagina):
                c.log("Login detectado, voltando a vigiar.")
                return ctx, pagina, visivel
        except Exception:  # noqa: BLE001
            pass
    c.log("Ninguém logou em 30 minutos; tento de novo.")
    return ctx, pagina, visivel


if __name__ == "__main__":
    main()
