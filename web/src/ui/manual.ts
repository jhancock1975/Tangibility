// In-app manual reader: tiny Markdown subset renderer + overlay routed by #manual/<page>/<anchor>.
import { h, replace } from './dom';
import { bindManualOpener, hideTip, manualPages } from './guide';

export const slug = (t: string) => t.toLowerCase().replace(/ /g, '-').replace(/[^a-z0-9-]/g, '');

function inline(text: string, onLink: (href: string) => void): Node[] {
  const out: Node[] = [];
  const re = /`([^`]+)`|\*\*(.+?)\*\*|\*([^*\s][^*]*?)\*|_([^_\s][^_]*?)_|\[([^\]]+)\]\(([^)\s]+)\)/;
  let rest = text;
  for (let m = re.exec(rest); m; m = re.exec(rest)) {
    if (m.index) out.push(document.createTextNode(rest.slice(0, m.index)));
    if (m[1] !== undefined) out.push(h('code', null, m[1]));
    else if (m[2] !== undefined) out.push(h('strong', null, ...inline(m[2], onLink)));
    else if (m[3] !== undefined || m[4] !== undefined) out.push(h('em', null, ...inline((m[3] ?? m[4])!, onLink)));
    else out.push(h('a', { href: m[6], onclick: (e: Event) => { e.preventDefault(); onLink(m![6]); } }, ...inline(m[5], onLink)));
    rest = rest.slice(m.index + m[0].length);
  }
  if (rest) out.push(document.createTextNode(rest));
  return out;
}

export function renderMarkdown(src: string, onLink: (href: string) => void): HTMLElement {
  const root = h('div.md');
  const used = new Map<string, number>();
  const lines = src.replace(/\r/g, '').split('\n');
  let para: string[] = [];
  let list: { el: HTMLElement } | null = null;
  const flush = () => { if (para.length) root.append(h('p', null, ...inline(para.join(' '), onLink))); para = []; };
  for (let i = 0; i < lines.length; i++) {
    const line = lines[i];
    let m: RegExpMatchArray | null;
    if (/^```/.test(line)) {
      flush(); list = null; const code: string[] = [];
      for (i++; i < lines.length && !/^```/.test(lines[i]); i++) code.push(lines[i]);
      root.append(h('pre', null, h('code', null, code.join('\n'))));
    } else if ((m = line.match(/^(#{1,6})\s+(.*?)\s*#*$/))) {
      flush(); list = null;
      const base = slug(m[2]); const n = used.get(base) ?? 0; used.set(base, n + 1);
      root.append(h(`h${m[1].length}`, { id: n ? `${base}-${n}` : base }, ...inline(m[2], onLink)));
    } else if ((m = line.match(/^\s*([-*+]|\d+\.)\s+(.*)$/))) {
      flush();
      const ordered = /\d/.test(m[1]);
      if (!list || (list.el.tagName === 'OL') !== ordered) { list = { el: h(ordered ? 'ol' : 'ul') }; root.append(list.el); }
      list.el.append(h('li', null, ...inline(m[2], onLink)));
    } else if (!line.trim()) { flush(); list = null; }
    else if (list && /^\s+\S/.test(line)) list.el.lastElementChild?.append(' ', ...inline(line.trim(), onLink));
    else { list = null; para.push(line.trim()); }
  }
  flush();
  return root;
}

const pages = () => Object.keys(manualPages).sort((a, b) => (a === 'index' ? -1 : b === 'index' ? 1 : a.localeCompare(b)));
const titleOf = (p: string) => manualPages[p].match(/^#\s+(.*)$/m)?.[1] ?? p;

const listEl = h('nav.mlist');
const bodyEl = h('div.mbody');
const overlay = h('div#manual.glass', null,
  h('div.mhead', null, h('b', null, 'Tangibility manual'),
    h('button.btn.sm', { onclick: () => closeManual() }, '✕ Close')),
  h('div.mcols', null, listEl, bodyEl));
overlay.style.display = 'none';
document.body.append(overlay);

let shown = '';
let beforeOpen: () => void = () => {};
export const onManualOpen = (f: () => void) => { beforeOpen = f; };

function route(href: string, from: string) {
  if (/^https?:/.test(href)) { window.open(href, '_blank', 'noopener'); return; }
  const [pg, anchor] = href.split('#');
  const page = pg ? pg.replace(/\.md$/, '').replace(/^\.\//, '') : from;
  openManual(page, anchor);
}

export function openManual(page: string, anchor?: string) {
  const target = `#manual/${page}${anchor ? '/' + anchor : ''}`;
  if (location.hash !== target) location.hash = target; else sync();
}
export function closeManual() {
  if (location.hash.startsWith('#manual')) history.replaceState(null, '', location.pathname + location.search);
  sync();
}

function sync() {
  const m = location.hash.match(/^#manual(?:\/([^/]*))?(?:\/(.*))?$/);
  if (!m) { overlay.style.display = 'none'; shown = ''; return; }
  const all = pages();
  if (!all.length) { replace(bodyEl, h('p', null, 'The manual is not available yet.')); overlay.style.display = 'flex'; return; }
  const page = m[1] && manualPages[m[1]] ? m[1] : all[0];
  const anchor = m[2] ? decodeURIComponent(m[2]) : '';
  if (overlay.style.display === 'none') { hideTip(true); beforeOpen(); }
  overlay.style.display = 'flex';
  if (shown !== page) {
    shown = page;
    replace(bodyEl, renderMarkdown(manualPages[page], (href) => route(href, page)));
  }
  replace(listEl, ...all.map((p) => h('a', { class: p === page ? 'on' : '', href: `#manual/${p}`, onclick: (e: Event) => { e.preventDefault(); openManual(p); } }, titleOf(p))));
  const target = anchor ? bodyEl.querySelector(`[id="${CSS.escape(anchor)}"]`) : null;
  if (target) target.scrollIntoView({ block: 'start' }); else bodyEl.scrollTop = 0;
}

bindManualOpener(openManual);
window.addEventListener('hashchange', sync);
window.addEventListener('keydown', (e) => { if (e.key === 'Escape' && overlay.style.display !== 'none') { e.preventDefault(); closeManual(); } });
sync();
