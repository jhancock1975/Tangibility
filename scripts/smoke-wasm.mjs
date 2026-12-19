// Drives the TangibilityWeb reactor like the browser worker does: node scripts/smoke-wasm.mjs file.wasm
import { readFile } from 'node:fs/promises';
import { WASI } from 'node:wasi';
const [file] = process.argv.slice(2);
const wasi = new WASI({ version: 'preview1', args: [], env: {} });
const { instance } = await WebAssembly.instantiate(await readFile(file), wasi.getImportObject());
wasi.initialize(instance);
const ex = instance.exports, enc = new TextEncoder(), dec = new TextDecoder();
function call(req) {
  const b = enc.encode(JSON.stringify(req)), p = ex.tg_alloc(b.length);
  new Uint8Array(ex.memory.buffer, p, b.length).set(b);
  const n = ex.tg_call(p, b.length); ex.tg_free(p);
  return JSON.parse(dec.decode(new Uint8Array(ex.memory.buffer, ex.tg_result_ptr(), n)));
}
const corpus = await readFile(new URL('../data/tinyshakespeare.txt', import.meta.url), 'utf8');
let r = call({ cmd: 'init', corpus, want: ['status', 'templates', 'outline'] });
console.log('init', r.ok, r.templates?.map(t => t.id), r.outline?.length);
let t = Date.now();
for (let i = 0; i < 5; i++) r = call({ cmd: 'train', steps: 10, want: ['status'] });
console.log('50 steps', Date.now() - t, 'ms', 'loss', r.status.loss);
t = Date.now(); r = call({ cmd: 'get', want: ['scene'] });
console.log('scene', r.scene.primitives.length, 'prims', JSON.stringify(r).length, 'bytes', Date.now() - t, 'ms');
r = call({ cmd: 'edit', edit: { setParam: { componentID: 'h.0.attn', key: 'n_head', value: { int: 3 } } } });
console.log('bad edit', r.ok, r.error);
r = call({ cmd: 'generate', prompt: 'ROMEO:', maxNewTokens: 1 });
console.log('gen', r.ok, JSON.stringify(r.text), JSON.stringify(r.newToken));
