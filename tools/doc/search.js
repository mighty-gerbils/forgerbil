// Finding in the manual, in the browser: as search-pages in src/text/manual.ss does it in the server. window.manual comes from search-text.js.
const form = document.getElementById('search'), found = document.getElementById('found'), text = document.querySelector('article');
const input = form.elements.q, pages = window.manual || [];
form.hidden = pages.length === 0;
if (matchMedia('(max-width: 50rem)').matches) document.querySelector('nav.pages details').open = false;
const add = (to, name, words) => { const e = document.createElement(name); if (words) e.textContent = words; to.append(e); return e; };
function show() {
  const words = input.value.slice(0, 200).toLowerCase().split(/\s+/).filter(Boolean), all = (s) => words.every((w) => s.toLowerCase().includes(w));
  const rank = (p) => all(p.title) ? 0 : p.headings.some(all) ? 1 : all(p.text) ? 2 : 3;
  found.hidden = words.length === 0; text.hidden = !found.hidden; found.replaceChildren();
  if (found.hidden) return;
  const l = pages.map((p) => [rank(p), p]).filter(([r]) => r < 3).sort((a, b) => a[0] - b[0]);
  add(found, 'h1', l.length ? 'Found' : 'Nothing found');
  const list = add(found, 'ul');
  for (const [, p] of l) {
    const li = add(list, 'li'), a = add(li, 'a', p.title); a.href = `${p.id}.html`;
    const at = Math.max(0, p.text.toLowerCase().indexOf(words[0])), from = Math.max(0, at - 60), to = at + 140;
    add(li, 'p', (from ? '…' : '') + p.text.slice(from, to) + (to < p.text.length ? '…' : ''));
  }
}
input.addEventListener('input', show);
form.addEventListener('submit', (e) => { e.preventDefault(); show(); });
