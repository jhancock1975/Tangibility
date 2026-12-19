import {
  AgXToneMapping, BoxGeometry, BufferGeometry, CatmullRomCurve3, Color, CylinderGeometry,
  DataTexture, DirectionalLight, FogExp2, HemisphereLight, IcosahedronGeometry, InstancedMesh, Matrix4, Mesh,
  MeshBasicNodeMaterial, NearestFilter, Object3D, PerspectiveCamera, PlaneGeometry, PMREMGenerator, Quaternion,
  Raycaster, RenderPipeline, RGBAFormat, Scene, SphereGeometry, Sprite, SRGBColorSpace, TubeGeometry,
  UnsignedByteType, Vector2, Vector3, WebGPURenderer, PCFShadowMap,
} from 'three/webgpu';
import {
  convertToTexture, float, mix, mrt, saturation, uniform, uv, normalView, output, pass, vec4,
  velocity as velocityNode,
} from 'three/tsl';
import { bloom } from 'three/addons/tsl/display/BloomNode.js';
import { ao } from 'three/addons/tsl/display/GTAONode.js';
import { traa } from 'three/addons/tsl/display/TRAANode.js';

import { FlyControls } from './controls';
import { sequential } from './colormap';
import { labelTexture, disposeLabelTextures } from './labels';
import { makeHeatmapMaterial, makeMaterial, makeSpriteMaterial, type PrimMaterial } from './materials';
import { Sky } from './sky';
import { shapeKind, type Primitive, type Pulse, type RGBA, type SceneGraph, type ShapeKind, type Viewpoint } from './types';

export type PickCallback = (componentID: string | null, drillTarget: string | null, primitiveID: string | null) => void;

export interface RendererOptions {
  /** Screen-space ambient occlusion (GTAO). Default true. */
  ao?: boolean;
  /** Temporal anti-aliasing. Default true. */
  taa?: boolean;
  /** Bloom. Default true. */
  bloom?: boolean;
  /** Shadows. Default true. */
  shadows?: boolean;
  /** Max device pixel ratio. Default 2. */
  maxPixelRatio?: number;
}

/** Tween time constant: ~300 ms to settle visually. */
const TAU = 0.085;

interface Entry {
  prim: Primitive;
  kind: ShapeKind;
  obj: Object3D;
  mat?: PrimMaterial;
  spriteMat?: ReturnType<typeof makeSpriteMaterial>;
  heatMat?: MeshBasicNodeMaterial;
  tex?: DataTexture;
  cloudCount?: number;
  aspect: number;
  pos: Vector3; posT: Vector3;
  scl: Vector3; sclT: Vector3;
  col: RGBA; colT: RGBA;
  em: number; emT: number;
  boost: number; boostT: number;
  appear: number; appearT: number;
  removing: boolean;
  dirty: boolean;
}

interface PulseState {
  def: Pulse;
  curve: CatmullRomCurve3;
  group: Object3D;
  head: Mesh;
  trail: InstancedMesh;
  mat: MeshBasicNodeMaterial;
  label?: Sprite;
  labelMat?: ReturnType<typeof makeSpriteMaterial>;
}

const TRAIL = 12;
const v3 = (v: { x: number; y: number; z: number }) => new Vector3(v.x, v.y, v.z);
const lin2srgb = (c: number) => (c <= 0.0031308 ? c * 12.92 : 1.055 * Math.pow(c, 1 / 2.4) - 0.055);
const clamp01 = (x: number) => Math.max(0, Math.min(1, x));

function sameNums(a: ArrayLike<number> | null | undefined, b: ArrayLike<number> | null | undefined) {
  if (a === b) return true;
  if (!a || !b || a.length !== b.length) return false;
  for (let i = 0; i < a.length; i++) if (a[i] !== b[i]) return false;
  return true;
}
function samePath(a?: { x: number; y: number; z: number }[] | null, b?: { x: number; y: number; z: number }[] | null) {
  if (a === b) return true;
  if (!a || !b || a.length !== b.length) return false;
  for (let i = 0; i < a.length; i++) if (a[i].x !== b[i].x || a[i].y !== b[i].y || a[i].z !== b[i].z) return false;
  return true;
}

export class SceneRenderer {
  readonly canvas: HTMLCanvasElement;
  /** Resolves once WebGPU is initialised and the first frame can draw. */
  readonly ready: Promise<void>;
  readonly scene = new Scene();
  readonly camera = new PerspectiveCamera(55, 1, 0.1, 2200);
  controls: FlyControls;

  private renderer: WebGPURenderer;
  private pipeline!: RenderPipeline;
  private shift = uniform(new Vector2(0, 0));
  private sky = new Sky();
  private envSky = new Sky();
  private sun = new DirectionalLight(0xffb464, 6.5);
  private hemi = new HemisphereLight(0x5f9ae0, 0x8a5a30, 0.34);
  private fogColor = new Color(1, 0.82, 0.62);
  private pmrem?: PMREMGenerator;

  private entries = new Map<string, Entry>();
  private pulses = new Map<string, PulseState>();
  private graph?: SceneGraph;
  private pending?: SceneGraph;
  private viewpoints: Viewpoint[] = [];
  private time = 0;
  private highlight: string | null = null;
  private maxLod = 99;
  private pickCb: PickCallback = () => {};
  private raycaster = new Raycaster();
  private initialised = false;
  private framed = false;
  private disposed = false;
  private resizeObs: ResizeObserver;
  private last = performance.now();
  private fpsAcc = 0;
  private fpsFrames = 0;
  private opts: Required<RendererOptions>;
  private envKey = '';

  /** Smoothed frames per second, and last-frame draw call count. */
  fps = 0;
  drawCalls = 0;

  private static geo: Record<string, BufferGeometry> | null = null;
  private static geos() {
    return (SceneRenderer.geo ??= {
      box: new BoxGeometry(1, 1, 1),
      cylinder: new CylinderGeometry(0.5, 0.5, 1, 40, 1),
      sphere: new SphereGeometry(0.5, 40, 20),
      heatmap: new PlaneGeometry(1, 1),
      cloud: new IcosahedronGeometry(0.5, 1),
      pulse: new SphereGeometry(0.5, 24, 12),
    });
  }

  constructor(canvas: HTMLCanvasElement, options: RendererOptions = {}) {
    this.canvas = canvas;
    this.opts = {
      ao: true, taa: true, bloom: true, shadows: true, maxPixelRatio: 2,
      ...Object.fromEntries(Object.entries(options).filter(([, v]) => v !== undefined)),
    };
    this.renderer = new WebGPURenderer({ canvas, antialias: false, powerPreference: 'high-performance' });
    this.renderer.toneMapping = AgXToneMapping;
    this.renderer.toneMappingExposure = 1.15;
    this.renderer.shadowMap.enabled = this.opts.shadows;
    this.renderer.shadowMap.type = PCFShadowMap;

    this.camera.position.set(46, 40, -22);
    this.controls = new FlyControls(this.camera, canvas);
    this.controls.onViewpointKey = (i) => this.flyTo(i);
    this.controls.onClick = (x, y, locked) => this.handleClick(x, y, locked);
    canvas.tabIndex = 0;

    this.setupLights();
    this.scene.add(this.sky.mesh);
    const ocean = makeMaterial('ground');
    ocean.apply({ r: 0.8, g: 0.7, b: 0.55, a: 1 }, 0, 0);
    const oceanMesh = new Mesh(new PlaneGeometry(6000, 6000), ocean.material);
    oceanMesh.rotation.x = -Math.PI / 2; oceanMesh.position.y = -0.05; // water takes no shadows: the shadow frustum edge would show as bars
    this.scene.add(oceanMesh);

    this.resizeObs = new ResizeObserver(() => this.resize());
    this.resizeObs.observe(canvas);
    this.ready = this.init();
  }

  // ---------------------------------------------------------------- setup

  private setupLights() {
    this.sun.castShadow = this.opts.shadows;
    this.sun.shadow.mapSize.set(4096, 4096);
    this.sun.shadow.bias = -0.0004;
    this.sun.shadow.normalBias = 0.06;
    this.sun.shadow.radius = 2.5;
    this.scene.add(this.sun, this.sun.target, this.hemi);
    this.scene.environmentIntensity = 0.28;
    this.scene.fog = null;
  }

  private async init() {
    await this.renderer.init();
    if (this.disposed) return;
    this.pmrem = new PMREMGenerator(this.renderer);
    this.buildFog();
    this.buildPipeline();
    this.resize();
    this.initialised = true;
    if (this.pending) { const g = this.pending; this.pending = undefined; this.setScene(g); }
    this.renderer.setAnimationLoop(() => this.frame());
  }

  private buildFog() {
    // Exponential haze; the colour object is shared so updateEnvironment can retint it.
    this.scene.fog = new FogExp2(this.fogColor, 0.0012);
  }

  private buildPipeline() {
    const scenePass = pass(this.scene, this.camera);
    const needAO = this.opts.ao, needTAA = this.opts.taa;
    scenePass.setMRT(mrt({
      output,
      ...(needAO ? { normal: normalView } : {}),
      ...(needTAA ? { velocity: velocityNode } : {}),
    }));
    let color: any = scenePass.getTextureNode('output');
    const depth = scenePass.getTextureNode('depth');

    if (needAO) {
      const aoPass = ao(depth, scenePass.getTextureNode('normal'), this.camera);
      aoPass.radius.value = 1.6;
      aoPass.thickness.value = 2.0;
      aoPass.distanceExponent.value = 1.5;
      aoPass.scale.value = 1.2;
      const aoTex = aoPass.getTextureNode().r;
      color = vec4(color.rgb.mul(mix(float(1), aoTex, 0.9)), color.a);
    }
    color = vec4(saturation(color.rgb, 1.22), color.a); // AgX desaturates; push warm/cool contrast back
    if (needTAA) {
      color = traa(color, depth, scenePass.getTextureNode('velocity'), this.camera);
    }
    let out = color;
    if (this.opts.bloom) {
      const b = bloom(color, 0.85, 0.9, 0.8);
      out = color.add(b);
    }
    // Re-sample so the scene is framed in the area between UI panels (TRAA owns camera view offsets).
    this.pipeline = new RenderPipeline(this.renderer, convertToTexture(out).sample(uv().add(this.shift)));
  }

  private resize() {
    const dpr = Math.min(window.devicePixelRatio || 1, this.opts.maxPixelRatio);
    const w = Math.max(1, this.canvas.clientWidth), h = Math.max(1, this.canvas.clientHeight);
    this.renderer.setPixelRatio(dpr);
    this.renderer.setSize(w, h, false);
    this.camera.aspect = w / h;
    this.camera.updateProjectionMatrix();
  }

  private updateEnvironment(g: SceneGraph) {
    const sunDir = new Vector3(g.sunDirection.x, g.sunDirection.y, g.sunDirection.z).normalize();
    this.fogColor.setRGB(g.hazeColor.r * 1.0, g.hazeColor.g * 0.74, g.hazeColor.b * 0.46); // golden-hour amber
    this.sky.set(sunDir, this.fogColor);
    const key = [sunDir.x, sunDir.y, sunDir.z, this.fogColor.r, this.fogColor.g, this.fogColor.b].map((n) => n.toFixed(3)).join(',');
    if (key !== this.envKey && this.pmrem) {
      this.envKey = key;
      this.envSky.set(sunDir, this.fogColor);
      const envScene = new Scene();
      envScene.add(this.envSky.mesh);
      const rt = this.pmrem.fromScene(envScene, 0, 1, 2500);
      this.scene.environment = rt.texture;
    }
    // Sun light: warm, low, shadow frustum fitted to the scene bounds.
    const mn = v3(g.boundsMin), mx = v3(g.boundsMax);
    const center = mn.clone().add(mx).multiplyScalar(0.5);
    const radius = mx.clone().sub(mn).length() * 0.5 + 10;
    this.sun.position.copy(center).addScaledVector(sunDir, radius + 40);
    this.sun.target.position.copy(center);
    this.sun.lookAt(center);
    this.sun.updateMatrixWorld(); this.sun.target.updateMatrixWorld();
    const inv = new Matrix4().copy(this.sun.matrixWorld).invert();
    let l = Infinity, r = -Infinity, b = Infinity, t = -Infinity, n = Infinity, f = -Infinity;
    const p = new Vector3();
    for (const x of [mn.x - 12, mx.x + 12]) for (const y of [-1, mx.y + 4]) for (const z of [mn.z - 12, mx.z + 12]) {
      p.set(x, y, z).applyMatrix4(inv);
      l = Math.min(l, p.x); r = Math.max(r, p.x); b = Math.min(b, p.y); t = Math.max(t, p.y);
      n = Math.min(n, -p.z); f = Math.max(f, -p.z);
    }
    const cam = this.sun.shadow.camera;
    cam.left = l; cam.right = r; cam.bottom = b; cam.top = t; cam.near = Math.max(0.5, n - 20); cam.far = f + 20;
    cam.updateProjectionMatrix();
  }

  // ---------------------------------------------------------------- public API

  onPick(cb: PickCallback) { this.pickCb = cb; }

  /** Hide primitives whose lod exceeds `level` (weak devices). */
  setLodLevel(level: number) { this.maxLod = level; this.entries.forEach((e) => this.applyVisibility(e)); }

  setTime(t: number) { this.time = t; }

  /**
   * Pixels of the canvas covered by UI panels. The view centre shifts into the free area so the
   * scene is framed between the panels instead of behind them.
   */
  setViewInsets(left: number, right: number, top: number, bottom: number) {
    const w = Math.max(1, this.canvas.clientWidth), hgt = Math.max(1, this.canvas.clientHeight);
    // The free area's centre in uv (y down); the image is re-sampled so the scene centre lands there.
    const cx = (left + (w - right)) / 2 / w, cy = (top + (hgt - bottom)) / 2 / hgt;
    this.shift.value.set(0.5 - cx, 0.5 - cy);
  }

  /** Highlights every primitive belonging to this component (null clears). */
  setHighlight(componentID: string | null) {
    this.highlight = componentID;
    this.entries.forEach((e) => {
      e.boostT = componentID && e.prim.componentID === componentID && !e.prim.id.startsWith('sel.') ? 0.5 : 0;
    });
  }

  flyTo(vp: Viewpoint | number) {
    const v = typeof vp === 'number' ? this.viewpoints[vp] : vp;
    if (v) this.controls.flyTo(v);
  }

  setScene(graph: SceneGraph) {
    if (!this.initialised) { this.pending = graph; return; }
    const first = !this.graph;
    this.graph = graph;
    this.viewpoints = graph.viewpoints;
    this.updateEnvironment(graph);

    const seen = new Set<string>();
    for (const p of graph.primitives) {
      seen.add(p.id);
      const e = this.entries.get(p.id);
      if (e) this.updateEntry(e, p, first);
      else this.createEntry(p, first);
    }
    for (const [id, e] of this.entries) {
      if (!seen.has(id) && !e.removing) { e.removing = true; e.appearT = 0; }
    }
    this.syncPulses(graph.pulses);
    if (!this.framed && graph.viewpoints.length) {
      this.framed = true;
      const v = graph.viewpoints[0];
      this.controls.setPose(v3(v.position), v3(v.target));
    }
  }

  dispose() {
    this.disposed = true;
    this.renderer.setAnimationLoop(null);
    this.resizeObs.disconnect();
    this.controls.dispose();
    this.entries.forEach((e) => this.disposeEntry(e));
    this.entries.clear();
    this.pulses.forEach((p) => this.disposePulse(p));
    this.pulses.clear();
    disposeLabelTextures();
    this.scene.environment?.dispose();
    this.pmrem?.dispose();
    this.renderer.dispose();
  }

  // ---------------------------------------------------------------- picking

  private pickEntry(cx: number, cy: number, locked: boolean): Entry | null {
    const rect = this.canvas.getBoundingClientRect();
    const ndc = locked
      ? new Vector2(0, 0)
      : new Vector2(
        ((cx - rect.left) / rect.width + this.shift.value.x) * 2 - 1,
        -(((cy - rect.top) / rect.height + this.shift.value.y) * 2 - 1));
    this.raycaster.setFromCamera(ndc, this.camera);
    const targets: Object3D[] = [];
    for (const e of this.entries.values()) {
      const p = e.prim;
      if (e.removing || !e.obj.visible || e.kind === 'cloud' || p.material === 'ground') continue;
      if (p.id.startsWith('sel.') || !p.componentID) continue;
      targets.push(e.obj);
    }
    const hits = this.raycaster.intersectObjects(targets, false);
    const hit = hits.find((h) => h.object.userData.entryId);
    return hit ? this.entries.get(hit.object.userData.entryId) ?? null : null;
  }

  private handleClick(cx: number, cy: number, locked: boolean) {
    const e = this.pickEntry(cx, cy, locked);
    if (e) {
      this.pickCb(e.prim.componentID ?? null, e.prim.drillTarget ?? null, e.prim.id);
    } else if (!locked) {
      this.pickCb(null, null, null);
      this.controls.lock();
    } else {
      this.pickCb(null, null, null);
    }
  }

  /** What is under the pointer (same raycast as click-select), without selecting it. */
  hoverAt(cx: number, cy: number): { componentID: string; shape: ShapeKind; material: string } | null {
    if (this.controls.locked) return null;
    const e = this.pickEntry(cx, cy, false);
    return e && e.prim.componentID ? { componentID: e.prim.componentID, shape: e.kind, material: e.prim.material } : null;
  }

  get viewpointList(): Viewpoint[] { return this.viewpoints; }
  get flying(): boolean { return this.controls.flying; }

  /** Client-pixel position of a component's centre (null if off screen / behind the camera). */
  screenPointOf(componentID: string): { x: number; y: number } | null {
    const sum = new Vector3(); let n = 0;
    for (const e of this.entries.values()) {
      if (e.prim.componentID !== componentID || e.removing) continue;
      sum.add(e.obj.getWorldPosition(new Vector3())); n++;
    }
    if (!n) return null;
    sum.divideScalar(n).project(this.camera);
    if (sum.z > 1 || sum.z < -1) return null;
    const rect = this.canvas.getBoundingClientRect();
    return {
      x: rect.left + ((sum.x + 1) / 2 - this.shift.value.x) * rect.width,
      y: rect.top + ((1 - sum.y) / 2 - this.shift.value.y) * rect.height,
    };
  }

  // ---------------------------------------------------------------- primitives

  private createEntry(p: Primitive, instant: boolean) {
    const kind = shapeKind(p.shape);
    const G = SceneRenderer.geos();
    let obj: Object3D;
    const e: Partial<Entry> = { prim: p, kind, aspect: 1 };
    switch (kind) {
      case 'heatmap': {
        const m = makeHeatmapMaterial();
        const mesh = new Mesh(G.heatmap, m);
        e.heatMat = m; obj = mesh;
        break;
      }
      case 'cloud': {
        const pm = makeMaterial('glow');
        const count = Math.floor((p.points?.length ?? 0) / 4);
        const im = new InstancedMesh(G.cloud, pm.material, Math.max(1, count));
        im.count = count;
        e.mat = pm; e.cloudCount = count; obj = im;
        break;
      }
      case 'tube': {
        const pm = makeMaterial(p.material);
        obj = new Mesh(new BufferGeometry(), pm.material);
        e.mat = pm;
        break;
      }
      case 'label': {
        const sm = makeSpriteMaterial();
        const s = new Sprite(sm);
        e.spriteMat = sm; obj = s;
        break;
      }
      default: {
        const pm = makeMaterial(p.material);
        const mesh = new Mesh(G[kind], pm.material);
        const lit = p.material === 'marble' || p.material === 'crystal';
        mesh.castShadow = this.opts.shadows && (p.material === 'marble' || p.material === 'crystal');
        mesh.receiveShadow = this.opts.shadows && lit;
        e.mat = pm; obj = mesh;
      }
    }
    obj.userData.entryId = p.id;
    obj.rotation.order = 'YXZ';
    const en = e as Entry;
    en.obj = obj;
    en.pos = v3(p.position); en.posT = v3(p.position);
    en.scl = v3(p.scale); en.sclT = v3(p.scale);
    en.col = { ...p.color }; en.colT = { ...p.color };
    en.em = p.emissive; en.emT = p.emissive;
    en.boost = 0; en.boostT = 0;
    en.appear = instant ? 1 : 0; en.appearT = 1;
    en.removing = false; en.dirty = true;
    if (!instant) en.scl.copy(en.sclT);
    if (this.highlight && p.componentID === this.highlight && !p.id.startsWith('sel.')) en.boostT = 0.5;
    this.fillContent(en, p, true);
    this.scene.add(obj);
    this.entries.set(p.id, en);
    this.applyTransform(en);
    this.applyMaterial(en);
    this.applyVisibility(en);
  }

  private updateEntry(e: Entry, p: Primitive, instant: boolean) {
    const old = e.prim;
    e.prim = p;
    e.removing = false; e.appearT = 1;
    e.posT.set(p.position.x, p.position.y, p.position.z);
    e.sclT.set(p.scale.x, p.scale.y, p.scale.z);
    e.colT = { ...p.color };
    e.emT = p.emissive;
    if (instant) { e.pos.copy(e.posT); e.scl.copy(e.sclT); e.col = { ...p.color }; e.em = p.emissive; }
    e.obj.rotation.set(p.rotation.x, p.rotation.y, p.rotation.z, 'YXZ');
    e.dirty = true;
    const contentChanged =
      shapeKind(old.shape) !== e.kind ||
      old.text !== p.text || old.material !== p.material ||
      !sameNums(old.points, p.points) || !samePath(old.path, p.path) ||
      old.scale.x !== p.scale.x ||
      (old.heatmap?.rows !== p.heatmap?.rows) || (old.heatmap?.cols !== p.heatmap?.cols) ||
      !sameNums(old.heatmap?.data, p.heatmap?.data) ||
      old.color.r !== p.color.r || old.color.g !== p.color.g || old.color.b !== p.color.b;
    if (old.material !== p.material) {
      // Material family changed: swap out the object entirely.
      this.scene.remove(e.obj); this.disposeEntry(e);
      this.entries.delete(p.id);
      this.createEntry(p, true);
      return;
    }
    if (contentChanged) this.fillContent(e, p, false);
    this.applyVisibility(e);
  }

  /** Builds geometry, textures or instances for the shape from the primitive payload. */
  private fillContent(e: Entry, p: Primitive, creating: boolean) {
    switch (e.kind) {
      case 'heatmap': this.fillHeatmap(e, p); break;
      case 'cloud': this.fillCloud(e, p, creating); break;
      case 'tube': this.fillTube(e, p); break;
      case 'label': this.fillLabel(e, p); break;
      default: break;
    }
  }

  private fillHeatmap(e: Entry, p: Primitive) {
    const hm = p.heatmap;
    const m = e.heatMat!;
    if (!hm) return;
    const { rows, cols, data } = hm;
    if (!e.tex || e.tex.image.width !== cols || e.tex.image.height !== rows) {
      e.tex?.dispose();
      const t = new DataTexture(new Uint8Array(cols * rows * 4), cols, rows, RGBAFormat, UnsignedByteType);
      t.magFilter = NearestFilter; t.minFilter = NearestFilter;
      t.colorSpace = SRGBColorSpace; t.generateMipmaps = false; t.flipY = false;
      e.tex = t; m.map = t; m.needsUpdate = true;
    }
    const px = e.tex.image.data as Uint8Array;
    for (let r = 0; r < rows; r++) {
      const ty = rows - 1 - r; // row 0 is drawn on top
      for (let c = 0; c < cols; c++) {
        const col = sequential(data[r * cols + c], p.color);
        const i = (ty * cols + c) * 4;
        px[i] = Math.round(255 * lin2srgb(clamp01(col.r)));
        px[i + 1] = Math.round(255 * lin2srgb(clamp01(col.g)));
        px[i + 2] = Math.round(255 * lin2srgb(clamp01(col.b)));
        px[i + 3] = 255;
      }
    }
    e.tex.needsUpdate = true;
  }

  private fillCloud(e: Entry, p: Primitive, creating: boolean) {
    const pts = p.points ?? [];
    const count = Math.floor(pts.length / 4);
    let im = e.obj as InstancedMesh;
    if (count !== e.cloudCount && !creating) {
      // instance count changed: rebuild the instanced mesh in place
      const nim = new InstancedMesh(SceneRenderer.geos().cloud, e.mat!.material, Math.max(1, count));
      nim.userData.entryId = p.id;
      this.scene.remove(im); im.dispose();
      this.scene.add(nim);
      e.obj = nim; im = nim;
      e.cloudCount = count;
      e.dirty = true;
    }
    im.count = count;
    const m = new Matrix4(), q = new Quaternion(), s = new Vector3(), pos = new Vector3(), c = new Color();
    const size = p.scale.x;
    for (let i = 0; i < count; i++) {
      const v = clamp01(pts[i * 4 + 3]);
      pos.set(pts[i * 4], pts[i * 4 + 1], pts[i * 4 + 2]);
      s.setScalar(size * (0.35 + 0.9 * v));
      m.compose(pos, q, s);
      im.setMatrixAt(i, m);
      const k = 0.18 + 0.82 * v;
      c.setRGB(p.color.r * k, p.color.g * k, p.color.b * k);
      im.setColorAt(i, c);
    }
    im.instanceMatrix.needsUpdate = true;
    if (im.instanceColor) im.instanceColor.needsUpdate = true;
    if (count > 0) { im.computeBoundingSphere(); im.computeBoundingBox(); }
    im.frustumCulled = true;
  }

  private fillTube(e: Entry, p: Primitive) {
    const mesh = e.obj as Mesh;
    mesh.geometry.dispose();
    const path = p.path ?? [];
    if (path.length < 2) { mesh.geometry = new BufferGeometry(); return; }
    const curve = new CatmullRomCurve3(path.map(v3), false, 'centripetal');
    const len = curve.getLength();
    const segs = Math.max(8, Math.min(600, Math.round(len / 0.8), path.length * 12));
    mesh.geometry = new TubeGeometry(curve, segs, Math.max(0.005, p.scale.x), 10, false);
    mesh.castShadow = false;
    mesh.frustumCulled = true;
  }

  private fillLabel(e: Entry, p: Primitive) {
    const text = p.text ?? '';
    const lt = labelTexture(text || ' ');
    e.aspect = lt.aspect;
    e.spriteMat!.map = lt.texture;
    e.spriteMat!.needsUpdate = true;
  }

  private applyTransform(e: Entry) {
    const o = e.obj;
    o.position.copy(e.pos);
    switch (e.kind) {
      case 'cloud': o.scale.setScalar(Math.max(1e-4, e.appear)); break;
      case 'tube': o.scale.setScalar(1); o.position.copy(e.pos); break;
      case 'label': {
        const h = e.scl.x * 1.8 * e.appear;
        o.scale.set(h * e.aspect, h, 1);
        break;
      }
      case 'heatmap': o.scale.set(e.scl.x * e.appear, e.scl.y * e.appear, 1); break;
      default: o.scale.copy(e.scl).multiplyScalar(Math.max(1e-4, e.appear));
    }
    if (e.kind !== 'label') o.rotation.set(e.prim.rotation.x, e.prim.rotation.y, e.prim.rotation.z, 'YXZ');
  }

  private applyMaterial(e: Entry) {
    const c = e.col;
    if (e.kind === 'heatmap') {
      const k = 0.85 + 0.25 * e.em + e.boost;
      e.heatMat!.color.setRGB(k, k, k);
      return;
    }
    if (e.kind === 'label') {
      const k = Math.max(0.6, e.em) + e.boost;
      e.spriteMat!.color.setRGB(c.r * k, c.g * k, c.b * k);
      return;
    }
    if (e.kind === 'cloud') {
      // instance colors carry the hue; the material carries the emissive scale
      e.mat!.apply({ r: 1, g: 1, b: 1, a: 1 }, Math.max(0.8, e.em * 1.6) + e.boost, 0);
      return;
    }
    e.mat!.apply(c, e.em, e.boost);
  }

  private applyVisibility(e: Entry) {
    e.obj.visible = e.prim.lod <= this.maxLod;
  }

  private disposeEntry(e: Entry) {
    this.scene.remove(e.obj);
    if (e.kind === 'cloud') (e.obj as InstancedMesh).dispose();
    if (e.kind === 'tube') (e.obj as Mesh).geometry.dispose();
    e.mat?.material.dispose();
    e.heatMat?.dispose();
    e.tex?.dispose();
    e.spriteMat?.dispose();
  }

  // ---------------------------------------------------------------- pulses

  private syncPulses(defs: Pulse[]) {
    const seen = new Set<string>();
    for (const d of defs) {
      seen.add(d.id);
      const cur = this.pulses.get(d.id);
      if (cur && samePath(cur.def.path, d.path) && cur.def.size === d.size && cur.def.text === d.text
        && cur.def.color.r === d.color.r && cur.def.color.g === d.color.g && cur.def.color.b === d.color.b) {
        // A pulse that is still travelling keeps its schedule, so periodic scene refreshes don't restart it.
        const running = this.time < cur.def.startTime + cur.def.duration;
        cur.def = running ? { ...d, startTime: cur.def.startTime, duration: cur.def.duration } : d;
        continue;
      }
      if (cur) { this.disposePulse(cur); this.pulses.delete(d.id); }
      if (d.path.length < 2) continue;
      this.pulses.set(d.id, this.makePulse(d));
    }
    for (const [id, p] of this.pulses) if (!seen.has(id)) { this.disposePulse(p); this.pulses.delete(id); }
  }

  private makePulse(d: Pulse): PulseState {
    const G = SceneRenderer.geos();
    const curve = new CatmullRomCurve3(d.path.map(v3), false, 'centripetal');
    curve.arcLengthDivisions = 300;
    const mat = new MeshBasicNodeMaterial();
    mat.color.setRGB(d.color.r * 3.5, d.color.g * 3.5, d.color.b * 3.5);
    const group = new Object3D();
    const head = new Mesh(G.pulse, mat);
    const trail = new InstancedMesh(G.pulse, mat, TRAIL);
    const col = new Color();
    for (let i = 0; i < TRAIL; i++) {
      const k = Math.pow(1 - i / TRAIL, 2) * 0.7;
      col.setRGB(k, k, k);
      trail.setColorAt(i, col);
    }
    trail.frustumCulled = false;
    head.frustumCulled = false;
    group.add(head, trail);
    this.scene.add(group);
    const st: PulseState = { def: d, curve, group, head, trail, mat };
    if (d.text) {
      const lt = labelTexture(d.text);
      const sm = makeSpriteMaterial();
      sm.map = lt.texture;
      sm.color.setRGB(d.color.r * 1.5 + 0.3, d.color.g * 1.5 + 0.3, d.color.b * 1.5 + 0.3);
      const s = new Sprite(sm);
      const h = Math.max(0.5, d.size * 1.1);
      s.scale.set(h * lt.aspect, h, 1);
      group.add(s);
      st.label = s; st.labelMat = sm;
    }
    group.visible = false;
    return st;
  }

  private disposePulse(p: PulseState) {
    this.scene.remove(p.group);
    p.trail.dispose(); p.mat.dispose(); p.labelMat?.dispose();
  }

  private updatePulses() {
    const m = new Matrix4(), q = new Quaternion(), s = new Vector3(), pos = new Vector3();
    for (const p of this.pulses.values()) {
      const d = p.def;
      const u = (this.time - d.startTime) / Math.max(1e-6, d.duration);
      if (u < 0 || u > 1) { p.group.visible = false; continue; }
      p.group.visible = true;
      const fade = Math.min(1, u * 8, (1 - u) * 8);
      const size = d.size * (0.4 + 0.6 * fade);
      p.curve.getPointAt(u, pos);
      p.head.position.copy(pos);
      p.head.scale.setScalar(size);
      const tl = Math.min(0.12, 0.012 * (d.path.length));
      for (let i = 0; i < TRAIL; i++) {
        const uu = Math.max(0, u - (i + 1) * (tl / TRAIL));
        p.curve.getPointAt(uu, pos);
        s.setScalar(size * (1 - (i + 1) / (TRAIL + 2)) * 0.85);
        m.compose(pos, q, s);
        p.trail.setMatrixAt(i, m);
      }
      p.trail.instanceMatrix.needsUpdate = true;
      if (p.label) { p.curve.getPointAt(u, pos); p.label.position.copy(pos).add(new Vector3(0, d.size * 1.4 + 0.5, 0)); }
    }
  }

  // ---------------------------------------------------------------- frame

  private stepEntries(dt: number) {
    const a = 1 - Math.exp(-dt / TAU);
    const eps = 1e-3;
    const camPos = this.camera.position;
    for (const [id, e] of this.entries) {
      if (e.dirty || e.removing) {
        e.pos.lerp(e.posT, a);
        e.scl.lerp(e.sclT, a);
        e.col.r += (e.colT.r - e.col.r) * a; e.col.g += (e.colT.g - e.col.g) * a;
        e.col.b += (e.colT.b - e.col.b) * a; e.col.a += (e.colT.a - e.col.a) * a;
        e.em += (e.emT - e.em) * a;
        e.appear += (e.appearT - e.appear) * Math.min(1, a * 1.3);
        const settled = e.pos.distanceToSquared(e.posT) < eps * eps && e.scl.distanceToSquared(e.sclT) < eps * eps &&
          Math.abs(e.em - e.emT) < eps && Math.abs(e.col.r - e.colT.r) < eps && Math.abs(e.col.g - e.colT.g) < eps &&
          Math.abs(e.col.b - e.colT.b) < eps && Math.abs(e.col.a - e.colT.a) < eps && Math.abs(e.appear - e.appearT) < 0.004;
        if (settled) {
          e.pos.copy(e.posT); e.scl.copy(e.sclT); e.col = { ...e.colT }; e.em = e.emT; e.appear = e.appearT;
        }
        if (e.removing && (e.appear < 0.02 || e.kind === 'tube')) {
          this.disposeEntry(e); this.entries.delete(id); continue;
        }
        e.dirty = !settled || Math.abs(e.boost - e.boostT) > 0.002;
        this.applyTransform(e);
        this.applyMaterial(e);
      }
      if (Math.abs(e.boost - e.boostT) > 0.002) {
        e.boost += (e.boostT - e.boost) * a;
        this.applyMaterial(e);
      } else if (e.boost !== e.boostT) { e.boost = e.boostT; this.applyMaterial(e); }

      if (e.kind === 'label') {
        // Distance culling: fade a label out once it is too small on screen to read.
        const sp = e.obj as Sprite;
        const dist = sp.position.distanceTo(camPos);
        const apparent = (e.scl.x * 1.8) / Math.max(0.01, dist);
        // minor (small or lod>0) labels need to be bigger on screen to survive
        const minor = e.prim.lod > 0 || e.scl.x < 0.7;
        const full = minor ? 0.05 : 0.026;
        const k = clamp01((apparent - full * 0.4) / (full * 0.6));
        sp.visible = e.prim.lod <= this.maxLod && k > 0.01 && dist > 0.5;
        sp.material.opacity = k * Math.min(1, e.appear);
      }
    }
  }

  private frame() {
    if (this.disposed) return;
    const now = performance.now();
    const dt = Math.min(0.1, (now - this.last) / 1000);
    this.last = now;
    this.fpsAcc += dt; this.fpsFrames++;
    if (this.fpsAcc >= 0.5) { this.fps = this.fpsFrames / this.fpsAcc; this.fpsAcc = 0; this.fpsFrames = 0; }

    this.controls.update(dt);
    this.stepEntries(dt);
    this.updatePulses();
    this.sky.mesh.position.copy(this.camera.position);
    this.pipeline.render();
    this.drawCalls = this.renderer.info.render.drawCalls ?? 0;
  }
}
