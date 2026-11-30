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
    """A sessão caiu e o bot não consegue entrar sozinho (captcha "não sou um robô").

    Abre a janela, deixa usuário e senha preenchidos e avisa no celular, repetindo
    a cada 5 min. Assim que uma pessoa clica no "não sou um robô" (no PC ou pelo
    acesso remoto), o bot aperta Entrar sozinho e volta a vigiar.
    """
    if not visivel:
        ctx.close()
        ctx, pagina = c.abrir_navegador(pw, True)
        visivel = True
    pagina.goto(cfg["conta"]["url_painel"])
    c.esperar(pagina)
    tem_senha = bool(cfg["conta"].get("usuario") and cfg["conta"].get("senha"))
    pedido = ("Só falta clicar no 'não sou um robô' na janela do bot (pelo acesso remoto); o resto ele faz."
              if tem_senha else "Faça login na janela do navegador que o bot abriu no computador.")
    proximo_aviso = 0.0
    avisos = 0
    while True:
        try:
            if not c.precisa_login(pagina):
                c.log("Login feito, voltando a vigiar.")
                if avisos:
                    c.avisar(cfg, "Bot de consultas: logado de novo", "Voltei a vigiar as vagas.", urgente=False)
                return ctx, pagina, visivel
            c.preencher_login(pagina, cfg)
            if tem_senha and c.captcha_resolvido(pagina):
                c.log("'Não sou um robô' resolvido, entrando...")
                c.enviar_login(pagina)
                pagina.wait_for_timeout(3000)
                continue
        except Exception as e:  # noqa: BLE001
            c.log(f"(esperando login: {str(e)[:120]})")
        if time.time() >= proximo_aviso:
            avisos += 1
            c.avisar(cfg, "Bot de consultas: preciso de você", f"A sessão do site caiu. {pedido}",
                     urgente=avisos <= 6)   # depois de 30 min, para de tocar alto (mas segue avisando)
            proximo_aviso = time.time() + 5 * 60
        pagina.wait_for_timeout(2000)


if __name__ == "__main__":
    main()
