/* Cole no Console do navegador (F12 -> aba Console) com a tela do site aberta.
   Só LÊ a página: monta um resumo (listas, campos, botões, texto), esconde CPF
   e copia para a área de transferência. Depois é só colar (Ctrl+V) no chat. */
(() => {
  const vis = e => { const r = e.getBoundingClientRect(); return r.width > 0 && r.height > 0; };
  const rot = e => (e.labels && e.labels[0] && e.labels[0].innerText.trim()) || e.getAttribute('aria-label') || e.placeholder || '';
  const L = [`URL: ${location.href}`, `Título: ${document.title}`,
    `jQuery: ${!!window.jQuery} | captcha: ${!!document.querySelector('.g-recaptcha,.h-captcha,iframe[src*=recaptcha],iframe[src*=hcaptcha],img[src*=captcha i]')} | iframes: ${[...document.querySelectorAll('iframe')].map(f => f.src).join(' , ')}`];
  document.querySelectorAll('form').forEach((f, i) => L.push(`FORM ${i}: ${f.method} ${f.getAttribute('action')} id=${f.id}`));
  L.push('--- LISTAS');
  document.querySelectorAll('select').forEach(s => L.push(`select name=${s.name} id=${s.id} rótulo="${rot(s)}" vis=${vis(s)} desab=${s.disabled}: ` +
    [...s.options].slice(0, 60).map(o => o.text.trim() + (o.disabled ? '(x)' : '') + (o.selected ? '[*]' : '')).join(' | ')));
  L.push('--- CAMPOS');
  document.querySelectorAll('input,textarea').forEach(e => L.push(`${e.tagName.toLowerCase()} type=${e.type} name=${e.name} id=${e.id} rótulo="${rot(e)}" vis=${vis(e)}` + (e.type === 'radio' || e.type === 'checkbox' ? ` val=${e.value} marc=${e.checked}` : '')));
  L.push('--- BOTÕES/LINKS VISÍVEIS');
  document.querySelectorAll('button,a,input[type=submit],input[type=button],[onclick],[role=button]').forEach(e => {
    if (!vis(e)) return;
    const t = (e.innerText || e.value || e.title || '').trim().replace(/\s+/g, ' ').slice(0, 70);
    L.push(`<${e.tagName.toLowerCase()}> "${t}" ${[e.getAttribute('href'), e.getAttribute('onclick'), e.getAttribute('data-toggle') || e.getAttribute('data-bs-toggle'), e.className].filter(Boolean).join(' ; ').slice(0, 140)}`);
  });
  L.push('--- TEXTO DA TELA', (document.body.innerText || '').slice(0, 5000));
  const txt = L.join('\n').replace(/\b\d{3}\.?\d{3}\.?\d{3}-?\d{2}\b/g, '***CPF***');
  copy(txt);
  console.log(`Copiado (${txt.length} letras). Cole no chat com Ctrl+V.`);
})();
