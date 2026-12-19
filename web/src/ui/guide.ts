// Shared help content (content/guide.json, content/manual/*.md) and easy-mode tooltips.
import guideJson from '../../../content/guide.json';
import { h } from './dom';

export interface Tip { title: string; body: string; manual?: string }
export interface DemoAction {
  kind: 'mode' | 'select' | 'edit' | 'train' | 'generate' | 'loadTemplate';
  mode?: 'architecture' | 'training' | 'inference'; id?: string; edit?: any; steps?: number; prompt?: string; tokens?: number;
}
export interface DemoStep { say: string; camera?: string; highlight?: string; action?: DemoAction; hold?: number }
export interface Demo { title: string; summary: string; steps: DemoStep[] }

const guide = guideJson as unknown as { tips: Record<string, Tip>; demos: Record<string, Demo> };
// Read at call time so hot-reloaded content is always current.
export const tipFor = (id: string | null | undefined): Tip | undefined => (id ? guide.tips?.[id] : undefined);
export const demos = (): Record<string, Demo> => guide.demos ?? {};

const manualFiles = import.meta.glob('../../../content/manual/*.md', { query: '?raw', import: 'default', eager: true }) as Record<string, string>;
export const manualPages: Record<string, string> = {};
for (const [path, text] of Object.entries(manualFiles)) manualPages[path.split('/').pop()!.replace(/\.md$/, '')] = text;

// ------------------------------------------------------------------ easy mode
const EASY_KEY = 'tangibility.easyMode';
let easy = localStorage.getItem(EASY_KEY) !== 'off';
const easyListeners: (() => void)[] = [];
export const isEasy = () => easy;
export function setEasy(on: boolean) {
  easy = on; localStorage.setItem(EASY_KEY, on ? 'on' : 'off');
  if (!on) hideTip(true);
  easyListeners.forEach((f) => f());
}
export const onEasyChange = (f: () => void) => easyListeners.push(f);

let openManualFn: (page: string, anchor?: string) => void = () => {};
export const bindManualOpener = (f: typeof openManualFn) => { openManualFn = f; };
export function openManualLink(link: string) {
  const [page, anchor] = link.split('#');
  openManualFn(page, anchor);
}

const tipEl = h('div#tip.glass');
tipEl.style.display = 'none';
document.body.append(tipEl);
let showTimer = 0, hideTimer = 0, current: string | null = null;

function fill(id: string, tip: Tip) {
  tipEl.replaceChildren(h('b', null, tip.title), h('div.tb', null, tip.body));
  if (tip.manual) {
    tipEl.append(h('a.more', { href: `#manual/${tip.manual.replace('#', '/')}`, onclick: (e: Event) => {
      e.preventDefault(); hideTip(true); openManualLink(tip.manual!);
    } }, 'Learn more →'));
  }
  current = id;
}

function place(x: number, y: number, rect?: DOMRect) {
  tipEl.style.display = 'block';
  const w = tipEl.offsetWidth, hh = tipEl.offsetHeight;
  let left = rect ? rect.left : x + 16, top = rect ? rect.bottom + 8 : y + 18;
  if (rect && top + hh > innerHeight - 8) top = rect.top - hh - 8;
  left = Math.max(8, Math.min(innerWidth - w - 8, left));
  top = Math.max(8, Math.min(innerHeight - hh - 8, top));
  tipEl.style.left = `${left}px`; tipEl.style.top = `${top}px`;
}

/** Show a tip near an element or a point. Unknown ids show nothing. `force` ignores easy mode (demos). */
export function showTip(id: string, at: HTMLElement | { x: number; y: number }, force = false) {
  clearTimeout(hideTimer);
  const tip = tipFor(id);
  if (!tip || (!easy && !force) || (!force && document.getElementById('demomenu')?.style.display === 'block')) { hideTip(true); return; }
  if (current !== id) fill(id, tip);
  if (at instanceof HTMLElement) place(0, 0, at.getBoundingClientRect()); else place(at.x, at.y);
}
export function hideTip(now = false) {
  clearTimeout(showTimer); clearTimeout(hideTimer);
  const go = () => { tipEl.style.display = 'none'; current = null; };
  if (now) go(); else hideTimer = window.setTimeout(go, 250);
}
tipEl.addEventListener('mouseenter', () => clearTimeout(hideTimer));
tipEl.addEventListener('mouseleave', () => hideTip());

function tipTarget(t: EventTarget | null): HTMLElement | null {
  return t instanceof Element ? (t.closest('[data-tip]') as HTMLElement | null) : null;
}
function consider(el: HTMLElement | null, immediate: boolean) {
  if (!easy || !el || el.closest('#tip') || document.getElementById('demomenu')?.style.display === 'block') return;
  const id = el.dataset.tip!;
  if (!tipFor(id)) return;
  clearTimeout(showTimer); clearTimeout(hideTimer);
  showTimer = window.setTimeout(() => showTip(id, el), immediate ? 0 : 350);
}
document.addEventListener('mouseover', (e) => consider(tipTarget(e.target), false));
document.addEventListener('focusin', (e) => consider(tipTarget(e.target), true));
document.addEventListener('mouseout', (e) => { if (tipTarget(e.target) && !tipTarget(e.relatedTarget)) hideTip(); });
document.addEventListener('focusout', () => hideTip());
document.addEventListener('pointerdown', (e) => { if (!(e.target as Element).closest?.('#tip')) hideTip(true); }, true);
