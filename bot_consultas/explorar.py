"""Abre o site num navegador para você logar e mostrar o caminho até as vagas.

1. Rode:  python explorar.py
2. Faça login na janela que abrir (o login fica salvo para o bot usar).
3. Vá até a tela de marcar consulta, escolha paciente e especialidade,
   pesquise os horários. Se tiver vaga, clique nela e vá até o formulário,
   mas NÃO confirme.
4. Em cada tela, volte aqui no terminal e aperte ENTER para salvar uma captura
   (as trocas de página também são salvas sozinhas).
5. Digite  fim  e ENTER para terminar.

Fica tudo na pasta "capturas". Os arquivos resumo.md e rede.txt são texto e
já saem com CPF e senha escondidos: é isso que serve para ajustar o bot.
"""
from __future__ import annotations

import queue
import re
import shutil
import threading
import time
from pathlib import Path

from playwright.sync_api import sync_playwright

import comum as c

SAIDA = c.PASTA / "capturas"

JS_RESUMO = r"""
() => {
  const visivel = el => { const r = el.getBoundingClientRect(); return r.width > 0 && r.height > 0; };
  const rot = el => (el.labels && el.labels[0] && el.labels[0].innerText.trim()) || el.getAttribute('aria-label') || el.placeholder || '';
  const linhas = [];
  linhas.push(`URL: ${location.href}`);
  linhas.push(`Título: ${document.title}`);
  const frames = [...document.querySelectorAll('iframe')].map(f => f.src).filter(Boolean);
  if (frames.length) linhas.push(`Iframes: ${frames.join(' , ')}`);
  if (document.querySelector('.g-recaptcha, .h-captcha, .cf-turnstile, iframe[src*=recaptcha], iframe[src*=hcaptcha], img[src*=captcha i]')) linhas.push('** TEM CAPTCHA **');
  linhas.push(`jQuery: ${!!window.jQuery}  select2: ${!!document.querySelector('.select2')}  modal aberto: ${!!document.querySelector('.modal.show, .modal.in, [role=dialog]')}`);
  document.querySelectorAll('form').forEach((f, i) => {
    linhas.push(`\n### Formulário ${i}: method=${f.method} action=${f.getAttribute('action')} id=${f.id} class=${f.className}`);
  });
  linhas.push('\n### Listas (select)');
  document.querySelectorAll('select').forEach(s => {
    const ops = [...s.options].map(o => `${o.text.trim()}${o.disabled ? ' (desabilitada)' : ''}${o.selected ? ' [ESCOLHIDA]' : ''}`);
    linhas.push(`- name=${s.name} id=${s.id} rótulo="${rot(s)}" visível=${visivel(s)} desabilitado=${s.disabled} (${ops.length} opções): ${ops.slice(0, 80).join(' | ')}`);
  });
  linhas.push('\n### Campos');
  document.querySelectorAll('input, textarea').forEach(el => {
    if (el.type === 'hidden') { linhas.push(`- hidden name=${el.name} id=${el.id}`); return; }
    linhas.push(`- ${el.tagName.toLowerCase()} type=${el.type} name=${el.name} id=${el.id} rótulo="${rot(el)}" visível=${visivel(el)} desabilitado=${el.disabled} somente-leitura=${el.readOnly} ${el.type === 'radio' || el.type === 'checkbox' ? 'marcado=' + el.checked + ' valor=' + el.value : ''}`);
  });
  linhas.push('\n### Botões e links visíveis');
  document.querySelectorAll('button, a, input[type=submit], input[type=button], [role=button], [onclick]').forEach(el => {
    if (!visivel(el)) return;
    const t = (el.innerText || el.value || el.getAttribute('aria-label') || el.title || '').trim().replace(/\s+/g, ' ').slice(0, 80);
    const extra = [el.getAttribute('href'), el.getAttribute('onclick'), el.getAttribute('data-toggle') || el.getAttribute('data-bs-toggle'), el.className].filter(Boolean).join(' ; ').slice(0, 160);
    linhas.push(`- <${el.tagName.toLowerCase()}> "${t}" ${el.disabled ? '(desabilitado)' : ''} ${extra}`);
  });
  linhas.push('\n### Texto da tela');
  linhas.push((document.body ? document.body.innerText : '').slice(0, 6000));
  return linhas.join('\n');
}
"""


def main() -> None:
    try:
        cfg = c.carregar_config()
        url = cfg["conta"]["url_painel"]
    except SystemExit:
        url = c.URL_PADRAO
    if SAIDA.exists():
        shutil.rmtree(SAIDA)
    SAIDA.mkdir()
    resumo = open(SAIDA / "resumo.md", "w", encoding="utf-8")
    rede = open(SAIDA / "rede.txt", "w", encoding="utf-8")
    contador = {"n": 0}

    def registrar_rede(resp):
        req = resp.request
        if req.resource_type not in ("document", "xhr", "fetch"):
            return
        corpo_req = c.mascarar(req.post_data or "")
        rede.write(f"\n=== {req.method} {resp.status} [{req.resource_type}] {c.mascarar(req.url)}\n")
        if corpo_req:
            rede.write(f"enviado: {corpo_req[:2000]}\n")
        if req.resource_type in ("xhr", "fetch"):
            try:
                rede.write(f"resposta: {c.mascarar(resp.text())[:3000]}\n")
            except Exception:  # noqa: BLE001
                pass
        rede.flush()

    def capturar(pagina, motivo: str) -> None:
        try:
            c.esperar(pagina, 8)
            contador["n"] += 1
            n = contador["n"]
            nome = re.sub(r"[^a-z0-9]+", "_", c.normalizar(pagina.title() or "pagina"))[:40]
            texto = c.mascarar(pagina.evaluate(JS_RESUMO))
            resumo.write(f"\n\n## Captura {n} ({motivo})\n```\n{texto}\n```\n")
            resumo.flush()
            (SAIDA / f"{n:03d}_{nome}.html").write_text(c.mascarar(pagina.content()), encoding="utf-8")
            pagina.screenshot(path=str(SAIDA / f"{n:03d}_{nome}.png"), full_page=True)
            print(f"  [captura {n} salva: {pagina.url}]", flush=True)
        except Exception as e:  # noqa: BLE001
            print(f"  (não deu para capturar: {e})", flush=True)

    teclado: queue.Queue[str] = queue.Queue()
    threading.Thread(target=lambda: [teclado.put(input()) for _ in iter(int, 1)], daemon=True).start()

    print(__doc__)
    with sync_playwright() as pw:
        ctx, pagina = c.abrir_navegador(pw, visivel=True)
        ctx.on("response", registrar_rede)
        navegou = {"pendente": False}
        def ao_navegar(frame):
            if frame == frame.page.main_frame:
                navegou["pendente"] = True
        ctx.on("page", lambda p: p.on("framenavigated", ao_navegar))
        pagina.on("framenavigated", ao_navegar)
        pagina.goto(url)
        print(">>> Navegador aberto. ENTER = capturar a tela atual | fim + ENTER = terminar\n", flush=True)
        while True:
            try:
                linha = teclado.get_nowait()
            except queue.Empty:
                linha = None
            atual = ctx.pages[-1] if ctx.pages else pagina
            if linha is not None:
                if linha.strip().lower() in ("fim", "sair", "q"):
                    break
                capturar(atual, "ENTER")
            elif navegou["pendente"]:
                navegou["pendente"] = False
                capturar(atual, "página mudou")
            try:
                atual.wait_for_timeout(400)
            except Exception:  # noqa: BLE001
                if not ctx.pages:
                    break
                time.sleep(0.4)
        ctx.close()
    resumo.close()
    rede.close()
    print(f"\nPronto. Capturas em: {SAIDA}")
    print("Mande para o Claude os arquivos resumo.md e rede.txt (texto, com CPF/senha escondidos).")
    print("As imagens .png mostram nomes da família: mande só se quiser.")
    print("O login ficou salvo na pasta perfil_navegador para o bot usar.")


if __name__ == "__main__":
    main()
