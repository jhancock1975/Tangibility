// Owns the Wasm Studio. All engine calls happen here so the UI thread never blocks on training.
import { wasiImports } from './wasi';
import type { FromWorker, Request, Response, ToWorker } from './protocol';

let ex: any;
let memory: WebAssembly.Memory;
const enc = new TextEncoder(), dec = new TextDecoder();
const post = (m: FromWorker) => (self as any).postMessage(m);
/** Shared scene clock: wall-clock seconds, so main and worker agree without messaging. */
const clock = () => Date.now() / 1000 - 1.7e9;

function call(req: Request): Response {
  const b = enc.encode(JSON.stringify(req));
  const p = ex.tg_alloc(b.length);
  new Uint8Array(memory.buffer, p, b.length).set(b);
  const n = ex.tg_call(p, b.length);
  ex.tg_free(p);
  return JSON.parse(dec.decode(new Uint8Array(memory.buffer, ex.tg_result_ptr(), n)));
}

async function boot() {
  const [wasmBytes, corpus] = await Promise.all([
    fetch(`${import.meta.env.BASE_URL}engine/tangibility.wasm`).then((r) => r.arrayBuffer()),
    fetch(`${import.meta.env.BASE_URL}engine/tinyshakespeare.txt`).then((r) => r.text()),
  ]);
  const mod = await WebAssembly.compile(wasmBytes);
  const inst = await WebAssembly.instantiate(mod, wasiImports(mod, () => memory));
  ex = inst.exports;
  memory = ex.memory;
  ex._initialize();
  const r = call({ cmd: 'init', corpus, want: ['status'] });
  if (!r.ok) throw new Error(r.error);
  post({ type: 'ready' });
}

// ---- loops -------------------------------------------------------------------------------------

let training = false, generating = false, loopToken = 0;
let steps = 1; // adaptive: aim for ~150 ms per train call
let lastScene = 0, lastRuns = 0;
const SCENE_EVERY = 250, RUNS_EVERY = 900, TARGET_MS = 150;

const sleep = () => new Promise<void>((r) => setTimeout(r, 0)); // lets queued messages (edits, picks) run
const announce = () => post({ type: 'state', training, generating });

async function trainLoop(single: boolean) {
  const token = ++loopToken;
  training = true; generating = false; announce();
  do {
    const now = performance.now();
    const wantScene = single || now - lastScene >= SCENE_EVERY;
    const wantRuns = single || now - lastRuns >= RUNS_EVERY;
    const want = ['status', 'inspector', ...(wantScene ? ['scene', 'outline'] : []), ...(wantRuns ? ['runs'] : [])];
    const t0 = performance.now();
    // Train first without the scene so call time is measured on its own.
    const k = single ? 1 : steps;
    const r = call({ cmd: 'train', steps: k, want: ['status'] });
    const callMs = performance.now() - t0;
    if (!r.ok) { post({ type: 'tick', res: r, timing: { callMs, sceneMs: 0, steps: k } }); break; }
    let sceneMs = 0;
    let res = r;
    if (wantScene || wantRuns) {
      const t1 = performance.now();
      res = call({ cmd: 'get', time: clock(), want });
      sceneMs = performance.now() - t1;
      if (wantScene) lastScene = performance.now();
      if (wantRuns) lastRuns = performance.now();
    } else {
      res = call({ cmd: 'get', want: ['status', 'inspector'] });
    }
    post({ type: 'tick', res, timing: { callMs, sceneMs, steps: k } });
    if (!single) steps = Math.max(1, Math.min(64, Math.round(steps * (TARGET_MS / Math.max(callMs, 1)))));
    await sleep();
  } while (!single && training && token === loopToken);
  if (token === loopToken) { training = false; announce(); }
}

async function generateLoop(prompt: string, temperature: number, maxTokens: number) {
  const token = ++loopToken;
  generating = true; training = false; announce();
  let text = prompt;
  for (let i = 0; i < maxTokens && generating && token === loopToken; i++) {
    const t0 = performance.now();
    const r = call({ cmd: 'generate', prompt: text, maxNewTokens: 1, temperature, want: ['status'] });
    const callMs = performance.now() - t0;
    if (!r.ok) { post({ type: 'tick', res: r, timing: { callMs, sceneMs: 0, steps: 1 } }); break; }
    text = r.text ?? text;
    const t1 = performance.now();
    const res = call({ cmd: 'get', time: clock(), want: ['status', 'scene', 'inspector', 'runs'] });
    const sceneMs = performance.now() - t1;
    res.text = text; res.newToken = r.newToken;
    post({ type: 'tick', res, timing: { callMs, sceneMs, steps: 1 } });
    // let each token's pulse travel before producing the next
    await new Promise((resolve) => setTimeout(resolve, 650));
  }
  if (token === loopToken) { generating = false; announce(); }
}

self.onmessage = (ev: MessageEvent<ToWorker>) => {
  const m = ev.data;
  try {
    switch (m.type) {
      case 'rpc': {
        // Editing, picking or resetting interrupts any running loop.
        if (['edit', 'setSpec', 'loadTemplate', 'resetRun', 'removeRun', 'startRun'].includes(m.req.cmd)) {
          loopToken++; training = false; generating = false; announce();
        }
        if (m.req.want?.includes('scene') && m.req.time === undefined) m.req.time = clock();
        const res = call(m.req);
        post({ type: 'rpc', id: m.id, res });
        break;
      }
      case 'train':
        if (m.action === 'pause') { loopToken++; training = false; announce(); }
        else if (m.action === 'step') { loopToken++; void trainLoop(true); }
        else if (!training) { steps = 1; lastScene = 0; lastRuns = 0; void trainLoop(false); }
        break;
      case 'generate':
        if (m.action === 'stop') { loopToken++; generating = false; announce(); }
        else void generateLoop(m.prompt, m.temperature, m.maxTokens);
        break;
    }
  } catch (e) {
    if (m.type === 'rpc') post({ type: 'rpc', id: m.id, error: String(e) });
    else console.error(e);
  }
};

boot().catch((e) => { console.error(e); setTimeout(() => { throw e; }); });
