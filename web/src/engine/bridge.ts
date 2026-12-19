// Typed async client for the engine worker.
import type { FromWorker, Request, Response, Timing, ToWorker } from './protocol';

export class Engine {
  private worker = new Worker(new URL('./worker.ts', import.meta.url), { type: 'module' });
  private pending = new Map<number, { ok: (r: Response) => void; err: (e: Error) => void }>();
  private nextId = 1;
  readonly ready: Promise<void>;
  training = false;
  generating = false;
  onTick: (res: Response, timing: Timing) => void = () => {};
  onState: (training: boolean, generating: boolean) => void = () => {};

  constructor() {
    this.ready = new Promise((resolve, reject) => {
      this.worker.onerror = (e) => reject(new Error(e.message || 'engine worker failed'));
      this.worker.onmessage = (ev: MessageEvent<FromWorker>) => {
        const m = ev.data;
        switch (m.type) {
          case 'ready': resolve(); break;
          case 'rpc': {
            const p = this.pending.get(m.id); this.pending.delete(m.id);
            if (!p) break;
            if (m.error) p.err(new Error(m.error)); else p.ok(m.res!);
            break;
          }
          case 'tick': this.onTick(m.res, m.timing); break;
          case 'state': this.training = m.training; this.generating = m.generating; this.onState(m.training, m.generating); break;
        }
      };
    });
  }

  private send(m: ToWorker) { this.worker.postMessage(m); }

  call(req: Request): Promise<Response> {
    const id = this.nextId++;
    return new Promise((ok, err) => { this.pending.set(id, { ok, err }); this.send({ type: 'rpc', id, req }); });
  }

  startTraining() { this.send({ type: 'train', action: 'start' }); }
  pause() { this.send({ type: 'train', action: 'pause' }); }
  step() { this.send({ type: 'train', action: 'step' }); }
  generate(prompt: string, temperature: number, maxTokens: number) {
    this.send({ type: 'generate', action: 'start', prompt, temperature, maxTokens });
  }
  stopGenerate() { this.send({ type: 'generate', action: 'stop' }); }
}
