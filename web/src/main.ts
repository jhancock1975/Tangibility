// Dev page: loads a fixture scene and renders it full-window. Replaced by the real app shell later;
// the renderer module under ./renderer has no dependency on this file.
import { SceneRenderer, type SceneGraph } from './renderer';

const $ = <T extends HTMLElement>(id: string) => document.getElementById(id) as T;
const canvas = $<HTMLCanvasElement>('view');
const select = $<HTMLSelectElement>('fixture');
const picked = $('picked');
const statsEl = $('stats');
const vps = $('vps');
const err = $('err');

const fixtures = import.meta.glob('/fixtures/*.json', { query: '?url', import: 'default', eager: true }) as Record<string, string>;
for (const path of Object.keys(fixtures).sort()) {
  const o = document.createElement('option');
  o.value = fixtures[path];
  o.textContent = path.split('/').pop()!.replace(/\.json$/, '');
  select.appendChild(o);
}

function fail(msg: string) {
  err.style.display = 'block';
  err.textContent = msg;
}

if (!('gpu' in navigator)) fail('WebGPU is not available. Use Chrome on macOS.');

const opts = new URLSearchParams(location.search);
const flag = (k: string) => (opts.has(k) ? opts.get(k) !== '0' : undefined);
const r = new SceneRenderer(canvas, { ao: flag('ao'), taa: flag('taa'), bloom: flag('bloom'), shadows: flag('shadows') });
(window as any).tangibility = r;

let selected: string | null = null;
r.onPick((component, drill, prim) => {
  console.log('pick', { component, drill, prim });
  selected = component === selected ? null : component;
  r.setHighlight(selected);
  picked.style.display = selected ? 'block' : 'none';
  picked.textContent = selected ? `${selected}${drill ? '  (drill: ' + drill + ')' : ''}` : '';
});

async function load(url: string) {
  const g = (await (await fetch(url)).json()) as SceneGraph;
  selected = null; r.setHighlight(null); picked.style.display = 'none';
  r.setScene(g);
  vps.innerHTML = '';
  g.viewpoints.forEach((v, i) => {
    const b = document.createElement('button');
    b.textContent = `${i + 1} ${v.name}`;
    b.onclick = () => { r.flyTo(i); canvas.focus(); };
    vps.appendChild(b);
  });
}

const want = opts.get('f');
if (want) for (const o of Array.from(select.options)) if (o.textContent === want) select.value = o.value;

select.addEventListener('change', () => { load(select.value); select.blur(); });
// pulses run on a looping scene clock for the dev page
const t0 = performance.now();
setInterval(() => r.setTime(((performance.now() - t0) / 1000) % 14), 16);
setInterval(() => {
  statsEl.textContent = `${r.fps.toFixed(0)} fps   ${r.drawCalls} draws`;
  $('crosshair').style.display = document.pointerLockElement === canvas ? 'block' : 'none';
}, 500);
window.addEventListener('keydown', (e) => { if (e.code === 'KeyH') { const h = $('help'); h.style.display = h.style.display === 'none' ? '' : 'none'; } });

r.ready.then(() => load(select.value)).catch((e) => { console.error(e); fail(String(e)); });
