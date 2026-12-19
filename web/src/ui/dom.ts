type Child = Node | string | number | null | undefined | false;
type Attrs = Record<string, any>;

/** Tiny hyperscript helper: h('div.card', {onclick}, 'text', child). */
export function h(tag: string, attrs?: Attrs | null, ...kids: Child[]): HTMLElement {
  const m = tag.match(/^([a-z0-9]*)((?:[.#][\w-]+)*)$/i)!;
  const el = document.createElement(m[1] || 'div');
  for (const part of m[2].match(/[.#][\w-]+/g) ?? []) {
    if (part[0] === '#') el.id = part.slice(1); else el.classList.add(part.slice(1));
  }
  for (const [k, v] of Object.entries(attrs ?? {})) {
    if (v === undefined || v === null || v === false) continue;
    if (k.startsWith('on')) el.addEventListener(k.slice(2), v);
    else if (k === 'class') el.className += ' ' + v;
    else if (k === 'style' && typeof v === 'object') {
      for (const [p, val] of Object.entries(v)) (p.startsWith('--') ? el.style.setProperty(p, String(val)) : ((el.style as any)[p] = val));
    }
    else if (k in el && k !== 'list') (el as any)[k] = v;
    else el.setAttribute(k, v === true ? '' : String(v));
  }
  append(el, kids);
  return el;
}

export function append(el: Element, kids: Child[]) {
  for (const k of kids) {
    if (k === null || k === undefined || k === false) continue;
    el.append(typeof k === 'object' ? k : String(k));
  }
}

export function replace(el: Element, ...kids: Child[]) { el.replaceChildren(); append(el, kids); }

export const fmt = (v: number | undefined | null, d = 3) => (v === undefined || v === null || !isFinite(v) ? '–' : v.toFixed(d));
export const fmtInt = (v: number | undefined | null) => (v === undefined || v === null ? '–' : Math.round(v).toLocaleString('en-US'));

export function svg(tag: string, attrs: Attrs = {}): SVGElement {
  const el = document.createElementNS('http://www.w3.org/2000/svg', tag);
  for (const [k, v] of Object.entries(attrs)) el.setAttribute(k, String(v));
  return el;
}
