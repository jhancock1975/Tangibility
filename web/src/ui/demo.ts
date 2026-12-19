// Narrated demo player. Plays steps from content/guide.json through the same calls the UI uses.
import { h, replace } from './dom';
import { demos, hideTip, showTip, tipFor, type Demo, type DemoAction, type DemoStep } from './guide';
import type { SceneRenderer } from '../renderer';

export interface DemoHost {
  renderer: SceneRenderer;
  mode(): string | undefined;
  step(): number;
  setMode(m: string): Promise<void>;
  select(id: string): Promise<void>;
  edit(e: any): Promise<void>;
  loadTemplate(id: string): Promise<void>;
  getSpec(): Promise<unknown>;
  setSpec(spec: unknown): Promise<void>;
  startTraining(): void;
  pauseTraining(): void;
  isTraining(): boolean;
  generate(prompt: string, tokens: number): Promise<void>;
  outlineIdForKind(kind: string): string | undefined;
}

const MUTE_KEY = 'tangibility.demoMute';
const synth: SpeechSynthesis | undefined = 'speechSynthesis' in window ? window.speechSynthesis : undefined;
let keep: SpeechSynthesisUtterance | undefined; // Chrome drops utterances that get garbage collected mid-speech

function pickVoice(): SpeechSynthesisVoice | undefined {
  const en = (synth?.getVoices() ?? []).filter((v) => v.localService && /^en[-_]/i.test(v.lang));
  const pref = ['premium', 'enhanced', 'samantha', 'ava', 'allison', 'daniel', 'karen', 'moira'];
  for (const p of pref) { const v = en.find((x) => x.name.toLowerCase().includes(p)); if (v) return v; }
  return en.find((v) => /en[-_]US/i.test(v.lang)) ?? en[0];
}
const estimateMs = (text: string) => Math.max(1500, text.split(/\s+/).length * 380);

const caption = h('div#demobar.glass');
caption.style.display = 'none';
const ring = h('div#demoring');
ring.style.display = 'none';
document.body.append(caption, ring);
const menu = h('div#demomenu.glass');
menu.style.display = 'none';
document.body.append(menu);

class Cancelled extends Error {}

export class DemoPlayer {
  private token = 0;
  private active: Demo | null = null;
  private idx = 0;
  private paused = false;
  private muted = localStorage.getItem(MUTE_KEY) === '1';
  private saved: { spec: unknown } | null = null;
  private skip = false;
  private resumeWaiters: (() => void)[] = [];
  private hlEl: HTMLElement | null = null;
  private ringTimer = 0;
  private ringId: string | null = null;
  onActive: (on: boolean) => void = () => {};

  constructor(private host: DemoHost, private beforeStart: () => void) {
    synth?.getVoices();
    // Any direct input on the scene pauses the demo.
    const canvas = host.renderer.canvas;
    const userInput = () => { if (this.active && !this.paused) this.setPaused(true); };
    canvas.addEventListener('pointerdown', userInput);
    canvas.addEventListener('wheel', userInput, { passive: true });
    window.addEventListener('keydown', (e) => {
      if (this.active && /^(KeyW|KeyA|KeyS|KeyD|KeyQ|KeyE|Arrow\w+)$/.test(e.code) && !/^(INPUT|TEXTAREA|SELECT)$/.test((e.target as HTMLElement).tagName)) userInput();
    });
    window.addEventListener('keydown', (e) => { if (e.key === 'Escape' && menu.style.display !== 'none') menu.style.display = 'none'; });
    document.addEventListener('pointerdown', (e) => {
      if (menu.style.display !== 'none' && !(e.target as Element).closest('#demomenu, [data-demo-btn]')) menu.style.display = 'none';
    }, true);
  }

  get running() { return !!this.active; }

  // ---------------------------------------------------------------- menu
  toggleMenu(anchor: HTMLElement) {
    if (this.active) { this.stop(); return; }
    if (menu.style.display !== 'none') { menu.style.display = 'none'; return; }
    const all = demos();
    const keys = Object.keys(all).filter((k) => all[k]?.steps?.length);
    const cur = this.host.mode();
    const order = [cur, 'tour', 'architecture', 'training', 'inference', ...keys].filter((k, i, a): k is string => !!k && keys.includes(k) && a.indexOf(k) === i);
    replace(menu, h('h3', null, 'Narrated demos'),
      ...(order.length ? order.map((k) => h('button.item', { onclick: () => { menu.style.display = 'none'; void this.start(k); } },
        h('b', null, all[k].title), h('span.sub', null, all[k].summary), k === cur ? h('span.cur', null, 'this view') : null))
        : [h('p.sub', null, 'No demos are available yet.')]));
    const r = anchor.getBoundingClientRect();
    menu.style.display = 'block';
    menu.style.left = `${Math.min(innerWidth - 340, r.left)}px`; menu.style.top = `${r.bottom + 8}px`;
  }

  // ---------------------------------------------------------------- lifecycle
  async start(key: string) {
    const demo = demos()[key];
    if (!demo?.steps?.length) return;
    if (this.active) await this.stop();
    this.beforeStart();
    const tok = ++this.token;
    this.active = demo; this.idx = 0; this.paused = false; this.skip = false;
    this.onActive(true);
    if (demo.steps.some((s) => s.action && (s.action.kind === 'edit' || s.action.kind === 'loadTemplate'))) {
      this.saved = { spec: await this.host.getSpec() };
    }
    this.drawBar();
    try {
      for (; this.idx < demo.steps.length; this.idx++) {
        this.check(tok);
        this.skip = false;
        this.drawBar();
        await this.runStep(demo.steps[this.idx], tok);
      }
    } catch (e) { if (!(e instanceof Cancelled)) console.error('demo failed', e); else return; }
    if (tok === this.token) await this.stop();
  }

  async stop() {
    if (!this.active) return;
    this.token++; // invalidates every pending callback
    synth?.cancel(); void keep; keep = undefined;
    const saved = this.saved; this.saved = null;
    this.active = null; this.paused = false;
    this.resumeWaiters.splice(0).forEach((f) => f());
    if (this.host.isTraining()) this.host.pauseTraining();
    this.clearHighlight(); hideTip(true);
    caption.style.display = 'none';
    this.onActive(false);
    if (saved) await this.host.setSpec(saved.spec);
  }

  next() { this.skip = true; synth?.cancel(); this.setPaused(false); this.resumeWaiters.splice(0).forEach((f) => f()); }

  setPaused(p: boolean) {
    if (!this.active || p === this.paused) return;
    this.paused = p;
    if (p) synth?.pause(); else { synth?.resume(); this.resumeWaiters.splice(0).forEach((f) => f()); }
    this.drawBar();
  }

  private toggleMute() {
    this.muted = !this.muted; localStorage.setItem(MUTE_KEY, this.muted ? '1' : '0');
    if (this.muted) synth?.cancel();
    this.drawBar();
  }

  // ---------------------------------------------------------------- helpers
  private check(tok: number) { if (tok !== this.token) throw new Cancelled(); }
  private async gate(tok: number) {
    while (this.paused && tok === this.token) await new Promise<void>((r) => this.resumeWaiters.push(r));
    this.check(tok);
  }
  /** Sleep that does not count paused time and ends early on skip. */
  private async sleep(ms: number, tok: number) {
    let left = ms;
    while (left > 0) {
      this.check(tok); await this.gate(tok);
      if (this.skip) return;
      const d = Math.min(100, left);
      await new Promise((r) => setTimeout(r, d)); left -= d;
    }
  }
  /** Poll until `done()` (paused time not counted against the timeout). */
  private async until(done: () => boolean, tok: number, timeoutMs: number) {
    let waited = 0;
    while (!done() && waited < timeoutMs) {
      this.check(tok); await this.gate(tok);
      if (this.skip) return;
      await new Promise((r) => setTimeout(r, 80)); waited += 80;
    }
  }

  private async narrate(text: string, tok: number) {
    if (!this.muted && synth) {
      let ended = false;
      const u = new SpeechSynthesisUtterance(text);
      const v = pickVoice(); if (v) { u.voice = v; u.lang = v.lang; }
      u.rate = 1.0;
      const finish = () => { if (tok === this.token) ended = true; };
      u.onend = finish; u.onerror = finish;
      keep = u;
      synth.cancel();
      synth.speak(u);
      const est = estimateMs(text);
      await this.until(() => ended || this.muted, tok, est * 2 + 4000);
      if (this.skip) return;
      if (this.muted) { synth.cancel(); await this.sleep(est / 2, tok); }
    } else await this.sleep(estimateMs(text), tok);
  }

  private async runStep(step: DemoStep, tok: number) {
    this.clearHighlight();
    const parts: Promise<unknown>[] = [];
    if (step.camera) parts.push(this.fly(step.camera, tok));
    if (step.highlight) this.highlight(step.highlight);
    if (step.action) parts.push(this.act(step.action, tok));
    parts.push(this.narrate(step.say, tok));
    await Promise.all(parts);
    this.check(tok);
    if (!this.skip) await this.sleep((step.hold ?? 1) * 1000, tok);
  }

  // ---------------------------------------------------------------- camera
  private async fly(name: string, tok: number) {
    const i = this.host.renderer.viewpointList.findIndex((v) => v.name.toLowerCase() === name.toLowerCase());
    if (i < 0) return;
    this.host.renderer.flyTo(i);
    await new Promise((r) => setTimeout(r, 60));
    await this.until(() => !this.host.renderer.flying, tok, 5000);
  }

  // ---------------------------------------------------------------- highlight
  private clearHighlight() {
    this.hlEl?.classList.remove('demo-hl'); this.hlEl = null;
    clearInterval(this.ringTimer); ring.style.display = 'none';
    if (this.ringId) { this.host.renderer.setHighlight(null); this.ringId = null; }
  }
  private highlight(tipId: string) {
    const el = [...document.querySelectorAll<HTMLElement>(`[data-tip="${CSS.escape(tipId)}"]`)].find((e) => e.offsetParent !== null);
    if (el) { this.hlEl = el; el.classList.add('demo-hl'); el.scrollIntoView?.({ block: 'nearest' }); showTip(tipId, el, true); return; }
    // A scene object: kind.* maps to the first outline row of that kind.
    const kind = tipId.startsWith('kind.') ? tipId.slice(5) : null;
    const comp = kind ? this.host.outlineIdForKind(kind) : undefined;
    if (comp) { this.ringId = comp; this.host.renderer.setHighlight(comp); }
    const place = () => {
      const p = comp ? this.host.renderer.screenPointOf(comp) : { x: innerWidth / 2, y: innerHeight / 2 };
      if (!p) { ring.style.display = 'none'; return; }
      ring.style.display = comp ? 'block' : 'none';
      ring.style.left = `${p.x}px`; ring.style.top = `${p.y}px`;
      if (tipFor(tipId)) showTip(tipId, { x: p.x + 40, y: p.y + 20 }, true);
    };
    place(); this.ringTimer = window.setInterval(place, 100);
  }

  // ---------------------------------------------------------------- actions
  private async act(a: DemoAction, tok: number) {
    const H = this.host;
    switch (a.kind) {
      case 'mode': if (a.mode) await H.setMode(a.mode); break;
      case 'select': if (a.id) await H.select(a.id); break;
      case 'edit': if (a.edit) await H.edit(a.edit); break;
      case 'loadTemplate': if (a.id) await H.loadTemplate(a.id); break;
      case 'train': {
        if (H.mode() !== 'training') await H.setMode('training');
        const target = H.step() + (a.steps ?? 50);
        H.startTraining();
        let wasPaused = false;
        while (H.step() < target) {
          this.check(tok);
          if (this.paused) { if (H.isTraining()) H.pauseTraining(); wasPaused = true; await this.gate(tok); }
          else if (wasPaused || !H.isTraining()) { wasPaused = false; H.startTraining(); }
          if (this.skip) break;
          await new Promise((r) => setTimeout(r, 80));
        }
        if (H.isTraining()) H.pauseTraining();
        break;
      }
      case 'generate':
        if (H.mode() !== 'inference') await H.setMode('inference');
        await H.generate(a.prompt ?? 'ROMEO:', a.tokens ?? 40);
        break;
    }
  }

  // ---------------------------------------------------------------- caption bar
  private drawBar() {
    const d = this.active; if (!d) return;
    const step = d.steps[this.idx];
    replace(caption,
      h('div.cap', null, h('span.sub', null, `${d.title} · ${this.idx + 1}/${d.steps.length}`), h('div.txt', null, step?.say ?? '')),
      h('div.cbtn', null,
        h('button.btn.sm', { title: this.paused ? 'Resume' : 'Pause', onclick: () => this.setPaused(!this.paused) }, this.paused ? '▶ Resume' : '⏸ Pause'),
        h('button.btn.sm', { title: 'Next step', onclick: () => this.next() }, 'Next ⏭'),
        h('button.btn.sm', { title: this.muted ? 'Unmute narration' : 'Mute narration', onclick: () => this.toggleMute() }, this.muted ? '🔇 Muted' : '🔊 Voice'),
        h('button.btn.sm.danger', { title: 'Stop demo', onclick: () => void this.stop() }, '■ Stop')));
    caption.style.display = 'flex';
  }
}
