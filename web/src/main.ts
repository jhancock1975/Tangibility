// Tangibility web app: shell around the 3D renderer and the Wasm engine worker.
import './ui/style.css';
import { SceneRenderer } from './renderer';
import { Engine } from './engine/bridge';
import type {
  AppMode, Inspector, OutlineRow, ParamDef, ParamField, ParamValue, Request, Response, RunSummary, SpecEdit,
  Status, TemplateInfo, Timing,
} from './engine/protocol';
import { fmt, fmtInt, h, replace } from './ui/dom';
import { lossChart, runColor } from './ui/chart';
import { isEasy, onEasyChange, setEasy, showTip, hideTip, tipFor } from './ui/guide';
import { openManual, onManualOpen } from './ui/manual';
import { DemoPlayer } from './ui/demo';

const clock = () => Date.now() / 1000 - 1.7e9; // same clock as the worker, so pulses line up
const SPEC_KEY = 'tangibility.spec';
const ALL = ['status', 'outline', 'inspector', 'scene', 'runs'];

const canvas = document.getElementById('view') as HTMLCanvasElement;
const root = document.getElementById('app')!;
const renderer = new SceneRenderer(canvas);
const engine = new Engine();
(window as any).tangibility = { renderer, engine };

// ------------------------------------------------------------------ state
const S = {
  status: undefined as Status | undefined,
  outline: [] as OutlineRow[],
  inspector: undefined as Inspector | undefined,
  runs: [] as RunSummary[],
  timing: undefined as Timing | undefined,
  sceneBytesMs: 0,
  training: false,
  generating: false,
  text: '',
  newToken: '' as string | undefined,
  prompt: 'ROMEO:\n',
  temperature: 0.8,
  inApp: false,
};

// ------------------------------------------------------------------ shell
const topEl = h('div.glass#top');
const leftEl = h('div.glass#left');
const rightEl = h('div.glass#right');
const dockEl = h('div.glass#dock');
const vpsEl = h('div.glass#vps');
const perfEl = h('div#perf.mono');
const toastEl = h('div#toast');
const helpEl = h('div.glass#help', { 'data-tip': 'fly.keys' },
  h('b', null, 'Fly'), ': click empty water to capture the mouse, ', h('kbd', null, 'W A S D'), ' move, ',
  h('kbd', null, 'Q'), '/', h('kbd', null, 'E'), ' down/up, ', h('kbd', null, 'Shift'), ' x8, wheel = speed, ', h('kbd', null, 'Esc'), ' releases. ',
  h('br'), h('b', null, 'Look'), ': drag to look, click a component to select it (glass towers drill in). ',
  h('kbd', null, '1'), '-', h('kbd', null, '9'), ' jump to viewpoints.');
const helpBtn = h('button.btn.sm#helpbtn', { 'data-tip': 'fly.keys', onclick: () => { helpEl.style.display = helpEl.style.display === 'block' ? 'none' : 'block'; } }, '? Controls');
const loading = h('div#loading', null, 'Loading engine…');
root.append(topEl, leftEl, rightEl, dockEl, vpsEl, helpEl, helpBtn, perfEl, toastEl, loading);
for (const e of [topEl, leftEl, rightEl, dockEl, vpsEl, helpBtn, perfEl]) e.style.display = 'none';

let toastTimer = 0;
function toast(msg: string) {
  toastEl.textContent = msg; toastEl.style.display = 'block';
  clearTimeout(toastTimer); toastTimer = window.setTimeout(() => (toastEl.style.display = 'none'), 5000);
}

// ------------------------------------------------------------------ engine plumbing
async function cmd(req: Request): Promise<Response> {
  req.want ??= ALL;
  if (req.want.includes('scene')) req.time = clock();
  const t0 = performance.now();
  const res = await engine.call(req);
  const dt = performance.now() - t0;
  if (res.scene) S.sceneBytesMs = dt;
  if (!res.ok && res.error) toast(res.error);
  apply(res);
  return res;
}

let outlineSig = '', vpSig = '', genSeq = 0;
function apply(res: Response) {
  if (res.status) S.status = res.status;
  if (res.outline) S.outline = res.outline;
  if (res.inspector !== undefined || res.outline) S.inspector = res.inspector;
  if (res.runs) S.runs = res.runs;
  if (res.text !== undefined) { S.text = res.text; S.newToken = res.newToken; renderInfer(); }
  if (res.scene) {
    renderer.setScene(res.scene);
    const sig = res.scene.viewpoints.map((v) => v.name).join('|');
    if (sig !== vpSig) {
      vpSig = sig;
      replace(vpsEl, ...res.scene.viewpoints.map((v, i) => h('button', { 'data-tip': 'viewpoint.' + v.name.toLowerCase().replace(/\s*\d+$/, ''), onclick: () => renderer.flyTo(i) }, `${i + 1} ${v.name}`)));
    }
  }
  const osig = JSON.stringify(S.outline);
  if (osig !== outlineSig) { outlineSig = osig; renderOutline(); }
  renderTop(); renderInspector(); renderDock();
}

engine.onTick = (res, timing) => {
  S.timing = timing;
  apply(res);
  perfEl.textContent = `${timing.steps} step${timing.steps === 1 ? '' : 's'}/call · ${timing.callMs.toFixed(0)} ms · scene ${timing.sceneMs.toFixed(0)} ms · ${renderer.fps.toFixed(0)} fps`;
};
engine.onState = (training, generating) => { if (S.generating && !generating) genSeq++; S.training = training; S.generating = generating; renderTop(); renderDock(); renderInfer(); };

function saveSpec(spec: unknown) { if (spec) localStorage.setItem(SPEC_KEY, JSON.stringify(spec)); }

async function edit(e: SpecEdit) {
  const res = await cmd({ cmd: 'edit', edit: e, want: [...ALL, 'spec'] });
  if (res.ok) saveSpec(res.spec);
}

renderer.onPick((component, drill) => {
  if (!component) return;
  void cmd({ cmd: 'pick', id: component, drill: drill ?? undefined });
});

function frame() {
  renderer.setTime(clock());
  requestAnimationFrame(frame);
}
requestAnimationFrame(frame);
function updateInsets() {
  if (!S.inApp) { renderer.setViewInsets(0, 0, 0, 0); return; }
  const r = (e: HTMLElement) => e.getBoundingClientRect();
  renderer.setViewInsets(r(leftEl).right, innerWidth - r(rightEl).left, r(topEl).bottom, innerHeight - r(dockEl).top);
}
window.addEventListener('resize', updateInsets);
setInterval(updateInsets, 400);
setInterval(() => {
  document.getElementById('crosshair')!.style.display = document.pointerLockElement === canvas ? 'block' : 'none';
}, 300);

// ------------------------------------------------------------------ top bar
const modes: [AppMode, string][] = [['architecture', 'Architecture'], ['training', 'Training'], ['inference', 'Inference']];
const stat = (label: string, value: string, tip: string) => h('div.stat', { 'data-tip': tip }, h('b', null, label), h('span.mono', null, value));

async function setMode(m: AppMode) {
  if (S.training) engine.pause();
  if (S.generating) engine.stopGenerate();
  await cmd({ cmd: 'mode', mode: m });
}
async function startTrain() {
  if (S.status && S.status.mode !== 'training') await cmd({ cmd: 'mode', mode: 'training', want: ['status'] });
  engine.startTraining();
}

function renderTop() {
  const st = S.status;
  const variant = !!st?.specChangedSinceRun;
  const blocked = !!st?.errors.length;
  replace(topEl,
    h('span.brand', { onclick: () => showPicker() }, 'Tangibility'),
    h('span.sub', null, st?.templateTitle ?? ''),
    h('div.seg', null, ...modes.map(([m, label]) =>
      h('button', { 'data-tip': 'mode.' + m, class: st?.mode === m ? 'on' : '', onclick: () => setMode(m) }, label))),
    S.training
      ? h('button.btn', { 'data-tip': 'control.pause', onclick: () => engine.pause() }, '⏸ Pause')
      : h('button.btn.primary', { 'data-tip': 'control.train', disabled: blocked || S.generating, onclick: startTrain }, variant ? '▶ Train variant' : '▶ Train'),
    h('button.btn', { 'data-tip': 'control.step', disabled: S.training || blocked, onclick: () => engine.step() }, 'Step'),
    h('button.btn', { 'data-tip': 'control.reset', onclick: () => { if (S.training) engine.pause(); void cmd({ cmd: 'resetRun' }); } }, 'Reset'),
    h('button.btn.sm', { 'data-tip': 'control.demo', 'data-demo-btn': '', onclick: (e: Event) => demo.toggleMenu(e.currentTarget as HTMLElement) }, demo.running ? '■ Stop demo' : '▶ Demo'),
    h('button.btn.sm', { 'data-tip': 'control.manual', onclick: () => openManual('index') }, 'Manual'),
    h('button.btn.sm', { 'data-tip': 'control.easyMode', class: isEasy() ? 'on' : '', onclick: () => setEasy(!isEasy()) }, isEasy() ? 'Easy mode: on' : 'Easy mode: off'),
    h('div.stats', null,
      stat('Step', fmtInt(st?.step), 'stat.step'), stat('Loss', fmt(st?.loss), 'stat.loss'), stat('Val loss', fmt(st?.valLoss), 'stat.val'),
      stat('Tokens/s', fmtInt(st?.tokensPerSecond), 'stat.tokensPerSecond'), stat('Params', fmtInt(st?.parameterCount ?? S.runs.at(-1)?.parameterCount), 'stat.params')));
}

// ------------------------------------------------------------------ outline (left)
const outlineBox = h('div#outline');
const stepperBox = h('div');
function renderOutline() {
  replace(outlineBox, ...S.outline.map((r) => h('div.row', {
    'data-tip': 'kind.' + r.kind,
    class: r.selected ? 'sel' : '',
    style: { paddingLeft: `${6 + r.depth * 14}px` },
    title: r.issue ?? '',
    onclick: () => cmd({ cmd: 'select', id: r.id }),
  },
  h('span.tw', { onclick: (e: Event) => { e.stopPropagation(); if (r.hasChildren) void cmd({ cmd: 'toggle', id: r.id }); } },
    r.hasChildren ? (r.expanded ? '▾' : '▸') : ''),
  h('span.nm', null, r.name),
  r.issue ? h('span.warn', null, '●') : null,
  h('span.k', null, r.kind))));
  const blocks = S.outline.filter((r) => r.kind === 'block').length;
  replace(stepperBox,
    h('div.stepper', { 'data-tip': 'control.blocks' }, h('span.sub', null, 'Blocks'),
      h('button.btn.sm', { disabled: blocks <= 1, onclick: () => edit({ setRepeat: { kind: 'block', count: blocks - 1 } }) }, '−'),
      h('span.n.mono', null, String(blocks)),
      h('button.btn.sm', { onclick: () => edit({ setRepeat: { kind: 'block', count: blocks + 1 } }) }, '+')));
}
const fileInput = h('input', { type: 'file', accept: 'application/json', style: { display: 'none' }, onchange: async () => {
  const f = (fileInput as HTMLInputElement).files?.[0]; if (!f) return;
  try {
    const spec = JSON.parse(await f.text());
    if (S.training) engine.pause();
    const res = await cmd({ cmd: 'setSpec', spec, want: [...ALL, 'spec'] });
    if (res.ok) saveSpec(res.spec);
  } catch (e) { toast(`Could not import: ${e}`); }
  (fileInput as HTMLInputElement).value = '';
} });
leftEl.dataset.tip = 'panel.model'; rightEl.dataset.tip = 'panel.inspector';
leftEl.append(
  h('h3', null, 'Model'), outlineBox, stepperBox,
  h('div.foot', null,
    h('button.btn.sm', { 'data-tip': 'control.export', onclick: async () => {
      const res = await engine.call({ cmd: 'get', want: ['spec'] });
      const a = h('a', { href: URL.createObjectURL(new Blob([JSON.stringify(res.spec, null, 2)], { type: 'application/json' })), download: 'tangibility-spec.json' });
      a.click();
    } }, 'Export spec'),
    h('button.btn.sm', { 'data-tip': 'control.import', onclick: () => (fileInput as HTMLInputElement).click() }, 'Import spec'), fileInput));

// ------------------------------------------------------------------ inspector (right)
let inspSig = '', inspBusy = false;
const metricsBox = h('div.metrics');
const kindOf = (d: ParamDef) => d.kind;

function fieldControl(insp: Inspector, f: ParamField): HTMLElement {
  const d = f.def, k: any = kindOf(d);
  const send = (value: ParamValue) => edit({ setParam: { componentID: insp.id, key: d.key, value } });
  const shown = h('span.mono');
  let control: HTMLElement;
  if ('int' in k) {
    const cur = (f.value as any).int as number;
    shown.textContent = String(cur);
    control = h('input', { type: 'range', min: k.int.min, max: k.int.max, step: k.int.step, value: cur,
      oninput: (e: Event) => { shown.textContent = (e.target as HTMLInputElement).value; },
      onchange: (e: Event) => send({ int: Number((e.target as HTMLInputElement).value) }) });
  } else if ('double' in k) {
    const cur = (f.value as any).double as number;
    shown.textContent = String(cur);
    control = h('input', { type: 'range', min: k.double.min, max: k.double.max, step: (k.double.max - k.double.min) / 200, value: cur,
      oninput: (e: Event) => { shown.textContent = Number((e.target as HTMLInputElement).value).toFixed(3); },
      onchange: (e: Event) => send({ double: Number((e.target as HTMLInputElement).value) }) });
  } else if ('bool' in k) {
    const on = !!(f.value as any).bool;
    shown.textContent = on ? 'on' : 'off';
    control = h('span.toggle', { class: on ? 'on' : '', onclick: () => send({ bool: !on }) });
  } else {
    const opts: string[] = Array.isArray(k.choice) ? k.choice : k.choice._0;
    const cur = (f.value as any).choice as string;
    shown.textContent = cur;
    control = h('div.seg', null, ...opts.map((o) => h('button', { class: o === cur ? 'on' : '', onclick: () => send({ choice: o }) }, o)));
  }
  return h('div.field', { 'data-tip': 'param.' + d.key }, h('label', null, d.label, shown), control, h('div.help', null, d.help));
}

function updateMetrics(insp: Inspector) {
  replace(metricsBox,
    h('div.metric', null, h('b', null, 'Grad norm'), h('span.mono', null, fmt(insp.gradNorm, 4))),
    h('div.metric', null, h('b', null, 'Mean |act|'), h('span.mono', null, fmt(insp.meanAbsActivation, 3))),
    h('div.metric', null, h('b', null, 'Dead'), h('span.mono', null, insp.zeroFraction === undefined ? '–' : `${(insp.zeroFraction * 100).toFixed(1)}%`)));
}

function renderInspector() {
  const insp = S.inspector, st = S.status;
  const sig = JSON.stringify([insp?.id, insp?.fields, insp?.issues, insp?.structuralEdits, st?.errors, st?.warnings,
    S.outline.filter((r) => r.kind === 'block').map((r) => r.id)]);
  if (insp) updateMetrics(insp);
  if (sig === inspSig || inspBusy) return;
  inspSig = sig;
  const msgs = [
    ...(st?.errors ?? []).map((m) => h('div.err', null, m)),
    ...(st?.warnings ?? []).map((m) => h('div.warnmsg', null, '⚠ ' + m)),
  ];
  if (!insp) {
    replace(rightEl, h('h3', null, 'Inspector'), h('p.sub', null, 'Select a component in the outline, or click one in the 3D city. Glass towers and halls open when clicked.'), ...msgs);
    return;
  }
  const blocks = S.outline.filter((r) => r.kind === 'block');
  const idx = blocks.findIndex((b) => b.id === insp.id);
  const has = (e: string) => (insp.structuralEdits as string[]).includes(e);
  const actions = insp.structuralEdits.length ? h('div.actions', null,
    has('duplicate') ? h('button.btn.sm', { onclick: () => edit({ duplicate: { componentID: insp.id } }) }, 'Duplicate') : null,
    has('remove') ? h('button.btn.sm.danger', { onclick: () => edit({ remove: { componentID: insp.id } }) }, 'Remove') : null,
    has('move') ? h('button.btn.sm', { disabled: idx <= 0, onclick: () => edit({ move: { componentID: insp.id, toIndex: idx - 1 } }) }, '↑ Up') : null,
    has('move') ? h('button.btn.sm', { disabled: idx < 0 || idx >= blocks.length - 1, onclick: () => edit({ move: { componentID: insp.id, toIndex: idx + 1 } }) }, '↓ Down') : null) : null;
  replace(rightEl,
    h('h3', { 'data-tip': 'kind.' + insp.kind }, insp.kind), h('div', { style: { fontSize: '18px', fontWeight: '700' } }, insp.name),
    h('p.sub', { style: { margin: '4px 0 6px' } }, insp.explanation),
    ...insp.issues.map((m) => h('div.err', null, m)), ...msgs, actions,
    metricsBox,
    ...insp.fields.map((f) => fieldControl(insp, f)),
    insp.fields.length ? null : h('p.sub', null, 'No editable parameters here. Drill into its parts in the outline.'));
}
rightEl.addEventListener('pointerdown', () => { inspBusy = true; });
window.addEventListener('pointerup', () => { setTimeout(() => { inspBusy = false; renderInspector(); }, 60); });

// ------------------------------------------------------------------ dock: run comparison / inference
const inferOut = h('div.out');
const inferWrap = h('div.infer', { 'data-tip': 'panel.generate' });
let inferBuilt = false;
let dockSig = '';

function renderInfer() {
  if (!inferBuilt) return;
  const prompt = S.prompt;
  const full = S.text || prompt;
  const gen = full.startsWith(prompt) ? full.slice(prompt.length) : full;
  const last = gen.slice(-1);
  const body = gen.slice(0, -1);
  replace(inferOut, h('span.prompt', null, full.startsWith(prompt) ? prompt : ''), body,
    last ? h('span.new', null, last === '\n' ? '⏎' : last) : null, last === '\n' ? '\n' : null);
  inferOut.scrollTop = inferOut.scrollHeight;
  const btn = inferWrap.querySelector('button.gen') as HTMLButtonElement | null;
  if (btn) { btn.textContent = S.generating ? '■ Stop' : '✦ Generate'; btn.classList.toggle('primary', !S.generating); }
}

function buildInfer() {
  const ta = h('textarea', { 'data-tip': 'generate.prompt', value: S.prompt, oninput: (e: Event) => { S.prompt = (e.target as HTMLTextAreaElement).value; } });
  const tv = h('span.mono', null, S.temperature.toFixed(2));
  const gen = h('button.btn.primary.gen', { 'data-tip': 'generate.go', onclick: () => {
    if (S.generating) { engine.stopGenerate(); return; }
    if (S.training) engine.pause();
    S.text = S.prompt;
    engine.generate(S.prompt, S.temperature, 240);
  } }, '✦ Generate');
  replace(inferWrap,
    h('h3', null, 'Inference'),
    ta,
    h('div.ctl', null, gen, h('span.sub', { 'data-tip': 'generate.temperature' }, 'Temperature'),
      h('input', { 'data-tip': 'generate.temperature', type: 'range', min: 0.1, max: 1.5, step: 0.05, value: S.temperature,
        oninput: (e: Event) => { S.temperature = Number((e.target as HTMLInputElement).value); tv.textContent = S.temperature.toFixed(2); } }), tv,
      h('span.sub', null, 'Each new character travels through the city as a golden pulse. Train first for readable text.')),
    inferOut);
  inferBuilt = true;
  renderInfer();
}

function runCard(r: RunSummary, i: number) {
  return h('div.run', { style: { '--c': runColor(i) } },
    h('div.hd', null, r.label, r.isCurrent ? h('span.cur', null, 'current') : null,
      h('button.x', { title: 'Remove run', onclick: () => { if (S.training) engine.pause(); void cmd({ cmd: 'removeRun', id: r.id }); } }, '×')),
    h('div.mt.mono', null, `${fmtInt(r.parameterCount)} params · ${fmtInt(r.steps)} steps · loss ${fmt(r.lastTrainLoss)} · best val ${fmt(r.bestValLoss)}`),
    i === 0 && !r.changes.length ? h('div.mt', null, 'Baseline') : null,
    ...(r.changes.length ? r.changes.map((c) => h('span.chip', null, c)) : (i > 0 ? [h('span.mt', null, 'Same as baseline')] : [])),
    r.lastSample ? h('div.smp', null, '“' + r.lastSample.slice(-140) + '”') : null);
}

function renderDock() {
  const mode = S.status?.mode;
  if (mode === 'inference') {
    if (dockSig !== 'infer') {
      dockSig = 'infer'; replace(dockEl, inferWrap); buildInfer();
    }
    return;
  }
  const st = S.status;
  const sig = JSON.stringify([S.runs.map((r) => [r.id, r.steps, r.lastTrainLoss, r.bestValLoss, r.changes, r.isCurrent, r.lastSample]), st?.specChangedSinceRun, S.training, st?.errors]);
  if (sig === dockSig) return;
  dockSig = sig;
  const variant = !!st?.specChangedSinceRun;
  replace(dockEl,
    h('div.chartbox', { 'data-tip': 'panel.loss' }, h('h3', null, 'Loss · train solid, validation dashed'),
      S.runs.length ? lossChart(S.runs) : h('p.sub', null, 'Press Train to start the baseline run. Then edit the architecture and train a variant to compare it here.')),
    h('div.runs', { 'data-tip': 'panel.runs' },
      h('h3', null, 'Runs'),
      variant && !S.training ? h('button.btn.primary', { onclick: startTrain }, '▶ Train this variant') : null,
      ...S.runs.map(runCard)));
}

// ------------------------------------------------------------------ template picker
let templates: TemplateInfo[] = [];
const pickerEl = h('div#picker');
root.append(pickerEl);
pickerEl.style.display = 'none';

function showPicker() {
  if (S.training) engine.pause();
  const saved = localStorage.getItem(SPEC_KEY);
  replace(pickerEl,
    h('h1', null, 'Tangibility'),
    h('p', null, 'Choose a model to fly through, edit and train.'),
    h('div.cards', null,
      ...templates.map((t) => h('div.glass.card', { onclick: () => enter(() => cmd({ cmd: 'loadTemplate', templateID: t.id, want: [...ALL, 'spec'] })) },
        h('h2', null, t.title), h('div.sub', null, t.summary), h('div.go', null, 'Start →'))),
      saved ? h('div.glass.card', { onclick: () => enter(async () => {
        const res = await cmd({ cmd: 'setSpec', spec: JSON.parse(saved), want: [...ALL, 'spec'] });
        if (!res.ok) { localStorage.removeItem(SPEC_KEY); return cmd({ cmd: 'loadTemplate', templateID: templates[0].id }); }
        return res;
      }) }, h('h2', null, 'Resume'), h('div.sub', null, 'Pick up the model you were editing last time.'), h('div.go', null, 'Continue →')) : null));
  pickerEl.style.display = 'flex';
}

async function enter(load: () => Promise<Response>) {
  const res = await load();
  if (res?.ok === false) return;
  if (res?.spec) saveSpec(res.spec);
  pickerEl.style.display = 'none';
  for (const e of [topEl, leftEl, rightEl, dockEl, vpsEl, helpBtn, perfEl]) e.style.display = '';
  dockSig = ''; inspSig = ''; S.inApp = true;
  renderTop(); renderDock(); renderInspector();
}

// ------------------------------------------------------------------ easy mode: scene hover tips
onEasyChange(renderTop);
let hoverBusy = false, lastHover = '';
canvas.addEventListener('mousemove', (e) => {
  if (!isEasy() || !S.inApp || hoverBusy || document.pointerLockElement === canvas) return;
  hoverBusy = true;
  requestAnimationFrame(() => {
    hoverBusy = false;
    const hit = renderer.hoverAt(e.clientX, e.clientY);
    let id: string | undefined;
    if (hit) {
      const row = S.outline.find((r) => r.id === hit.componentID);
      const seg = hit.componentID.split('.').pop() ?? '';
      const kindGuess = row?.kind ?? (tipFor('kind.' + seg) ? seg : undefined);
      id = hit.shape === 'heatmap' ? 'scene.heatmap' : hit.shape === 'label' ? 'scene.label'
        : hit.material === 'lightLiquid' ? 'scene.canal' : kindGuess ? 'kind.' + kindGuess
        : hit.material === 'crystal' ? 'scene.tower' : undefined;
      if (id && !tipFor(id)) id = undefined;
    }
    if (!id) { if (lastHover) { lastHover = ''; hideTip(); } return; }
    lastHover = id; showTip(id, { x: e.clientX, y: e.clientY });
  });
});
canvas.addEventListener('mouseleave', () => { lastHover = ''; hideTip(); });

// ------------------------------------------------------------------ narrated demos
const demo = new DemoPlayer({
  renderer,
  mode: () => S.status?.mode,
  step: () => S.status?.step ?? 0,
  setMode: async (m) => { await setMode(m as AppMode); },
  select: async (id) => { await cmd({ cmd: 'select', id }); },
  edit: async (e) => { await edit(e); },
  loadTemplate: async (id) => { const r = await cmd({ cmd: 'loadTemplate', templateID: id, want: [...ALL, 'spec'] }); if (r.ok) saveSpec(r.spec); },
  getSpec: async () => (await engine.call({ cmd: 'get', want: ['spec'] })).spec,
  setSpec: async (spec) => { if (S.training) engine.pause(); const r = await cmd({ cmd: 'setSpec', spec, want: [...ALL, 'spec'] }); if (r.ok) saveSpec(r.spec); },
  startTraining: () => { void startTrain(); },
  pauseTraining: () => engine.pause(),
  isTraining: () => S.training,
  generate: async (prompt, tokens) => {
    if (S.training) engine.pause();
    S.prompt = prompt; S.text = prompt;
    const seq = genSeq;
    engine.generate(prompt, S.temperature, tokens);
    renderInfer();
    const t0 = performance.now();
    while (genSeq === seq && performance.now() - t0 < 30000) await new Promise((r) => setTimeout(r, 80));
  },
  outlineIdForKind: (k) => S.outline.find((r) => r.kind === k)?.id,
}, () => { helpEl.style.display = 'none'; });
demo.onActive = () => renderTop();
onManualOpen(() => demo.setPaused(true));

// ------------------------------------------------------------------ boot
if (!('gpu' in navigator)) {
  loading.textContent = 'WebGPU is not available. Tangibility needs Chrome on macOS.';
} else {
  Promise.all([engine.ready, renderer.ready]).then(async () => {
    const r = await engine.call({ cmd: 'get', want: ['templates', 'status'] });
    templates = r.templates ?? [];
    loading.remove();
    showPicker();
    // Make the city visible behind the picker.
    await cmd({ cmd: 'get' });
  }).catch((e) => { console.error(e); loading.textContent = `Failed to start: ${e}`; });
}
