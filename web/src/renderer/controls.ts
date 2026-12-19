import { Euler, PerspectiveCamera, Quaternion, Vector3, Matrix4 } from 'three/webgpu';
import type { Viewpoint } from './types';

const SMOOTH = (t: number) => t * t * t * (t * (t * 6 - 15) + 10);

/**
 * Atlantis-style fly camera. Pointer-locked mouse look when locked, drag-to-look when not.
 * WASD move, Q/E down/up, Shift x8, wheel scales speed, 1-9 jump to viewpoints, Esc releases.
 */
export class FlyControls {
  yaw = 0;
  pitch = 0;
  speed = 14; // m/s
  enabled = true;
  onViewpointKey: (index: number) => void = () => {};
  /** Fired on a click with no drag (screen position in client px, locked = crosshair click). */
  onClick: (clientX: number, clientY: number, locked: boolean) => void = () => {};

  private keys = new Set<string>();
  private dragging = false;
  private dragMoved = 0;
  private lastX = 0;
  private lastY = 0;
  private tween: { t: number; dur: number; p0: Vector3; p1: Vector3; q0: Quaternion; q1: Quaternion } | null = null;
  private readonly tmpE = new Euler(0, 0, 0, 'YXZ');
  private readonly v = new Vector3();
  private readonly disposers: (() => void)[] = [];

  constructor(private camera: PerspectiveCamera, private el: HTMLElement) {
    camera.rotation.order = 'YXZ';
    const on = <K extends keyof WindowEventMap>(t: EventTarget, k: string, f: (e: any) => void, o?: AddEventListenerOptions) => {
      t.addEventListener(k, f, o); this.disposers.push(() => t.removeEventListener(k, f));
    };
    on(window, 'keydown', (e: KeyboardEvent) => this.keyDown(e));
    on(window, 'keyup', (e: KeyboardEvent) => this.keys.delete(e.code));
    on(window, 'blur', () => this.keys.clear());
    on(el, 'mousedown', (e: MouseEvent) => {
      if (document.pointerLockElement === el) return;
      this.dragging = true; this.dragMoved = 0; this.lastX = e.clientX; this.lastY = e.clientY;
    });
    on(window, 'mouseup', (e: MouseEvent) => {
      const wasDrag = this.dragging;
      this.dragging = false;
      if (e.target !== el) return;
      if (document.pointerLockElement === el) { if (e.button === 0) this.onClick(e.clientX, e.clientY, true); return; }
      if (wasDrag && this.dragMoved < 5 && e.button === 0) this.onClick(e.clientX, e.clientY, false);
    });
    on(window, 'mousemove', (e: MouseEvent) => {
      if (document.pointerLockElement === el) { this.look(e.movementX * 0.0022, e.movementY * 0.0022); return; }
      if (!this.dragging) return;
      const dx = e.clientX - this.lastX, dy = e.clientY - this.lastY;
      this.lastX = e.clientX; this.lastY = e.clientY;
      this.dragMoved += Math.abs(dx) + Math.abs(dy);
      if (this.dragMoved >= 5) this.look(dx * 0.0035, dy * 0.0035);
    });
    on(el, 'wheel', (e: WheelEvent) => {
      e.preventDefault();
      this.speed = Math.min(600, Math.max(0.5, this.speed * Math.pow(1.0015, -e.deltaY)));
    }, { passive: false });
    on(el, 'contextmenu', (e: Event) => e.preventDefault());
    on(document, 'pointerlockchange', () => { this.keys.clear(); });
  }

  get flying() { return this.tween !== null; }
  get locked() { return document.pointerLockElement === this.el; }
  lock() { this.el.requestPointerLock?.(); }

  private look(dx: number, dy: number) {
    this.tween = null;
    this.yaw -= dx;
    this.pitch = Math.max(-Math.PI / 2 + 0.01, Math.min(Math.PI / 2 - 0.01, this.pitch - dy));
    this.apply();
  }

  private apply() {
    this.tmpE.set(this.pitch, this.yaw, 0, 'YXZ');
    this.camera.quaternion.setFromEuler(this.tmpE);
  }

  private keyDown(e: KeyboardEvent) {
    const t = e.target as HTMLElement | null;
    if (t && /^(INPUT|SELECT|TEXTAREA)$/.test(t.tagName)) return;
    if (e.metaKey || e.ctrlKey || e.altKey) return;
    if (/^Digit[1-9]$/.test(e.code)) { this.onViewpointKey(Number(e.code.slice(5)) - 1); return; }
    if (/^(KeyW|KeyA|KeyS|KeyD|KeyQ|KeyE|ShiftLeft|ShiftRight|ArrowUp|ArrowDown|ArrowLeft|ArrowRight)$/.test(e.code)) {
      this.keys.add(e.code);
      this.tween = null;
      if (e.code.startsWith('Arrow')) e.preventDefault();
    }
  }

  setPose(position: Vector3, target: Vector3) {
    this.camera.position.copy(position);
    this.camera.lookAt(target);
    this.syncFromCamera();
  }

  private syncFromCamera() {
    this.tmpE.setFromQuaternion(this.camera.quaternion, 'YXZ');
    this.pitch = this.tmpE.x; this.yaw = this.tmpE.y;
  }

  flyTo(vp: Viewpoint, duration?: number) {
    const p1 = new Vector3(vp.position.x, vp.position.y, vp.position.z);
    const tgt = new Vector3(vp.target.x, vp.target.y, vp.target.z);
    const m = new Matrix4().lookAt(p1, tgt, new Vector3(0, 1, 0));
    const q1 = new Quaternion().setFromRotationMatrix(m);
    const dist = this.camera.position.distanceTo(p1);
    this.tween = {
      t: 0, dur: duration ?? Math.min(2.6, Math.max(0.9, 0.5 + dist / 60)),
      p0: this.camera.position.clone(), p1, q0: this.camera.quaternion.clone(), q1,
    };
  }

  update(dt: number) {
    if (this.tween) {
      const tw = this.tween;
      tw.t += dt;
      const k = SMOOTH(Math.min(1, tw.t / tw.dur));
      this.camera.position.lerpVectors(tw.p0, tw.p1, k);
      this.camera.quaternion.slerpQuaternions(tw.q0, tw.q1, k);
      if (tw.t >= tw.dur) { this.tween = null; this.syncFromCamera(); }
      return;
    }
    if (!this.enabled || this.keys.size === 0) return;
    const k = this.keys;
    const boost = k.has('ShiftLeft') || k.has('ShiftRight') ? 8 : 1;
    const f = (k.has('KeyW') || k.has('ArrowUp') ? 1 : 0) - (k.has('KeyS') || k.has('ArrowDown') ? 1 : 0);
    const r = (k.has('KeyD') || k.has('ArrowRight') ? 1 : 0) - (k.has('KeyA') || k.has('ArrowLeft') ? 1 : 0);
    const u = (k.has('KeyE') ? 1 : 0) - (k.has('KeyQ') ? 1 : 0);
    if (!f && !r && !u) return;
    const d = this.v.set(0, 0, 0);
    d.addScaledVector(new Vector3(0, 0, -1).applyQuaternion(this.camera.quaternion), f);
    d.addScaledVector(new Vector3(1, 0, 0).applyQuaternion(this.camera.quaternion), r);
    d.y += u;
    if (d.lengthSq() > 0) d.normalize().multiplyScalar(this.speed * boost * dt);
    this.camera.position.add(d);
  }

  dispose() { this.disposers.forEach((f) => f()); this.disposers.length = 0; }
}
