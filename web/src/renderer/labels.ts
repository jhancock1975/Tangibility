import { CanvasTexture, LinearMipmapLinearFilter, SRGBColorSpace } from 'three/webgpu';

export interface LabelTex { texture: CanvasTexture; aspect: number }

const cache = new Map<string, LabelTex>();
const FONT = '600 120px -apple-system, "SF Pro Display", "Helvetica Neue", Inter, system-ui, sans-serif';

/** Crisp white text on transparent, with a dark halo so it reads on marble and sky alike. White so the material tint colors it. */
export function labelTexture(text: string): LabelTex {
  const hit = cache.get(text);
  if (hit) return hit;
  const lines = text.split('\n');
  const px = 120, lh = px * 1.35, pad = 36;
  const probe = document.createElement('canvas').getContext('2d')!;
  probe.font = FONT;
  const w = Math.ceil(Math.max(...lines.map((l) => probe.measureText(l).width))) + pad * 2;
  const h = Math.ceil(lh * lines.length) + pad;
  const c = document.createElement('canvas');
  c.width = Math.min(w, 4096); c.height = h;
  const g = c.getContext('2d')!;
  const sx = c.width / w;
  g.scale(sx, 1);
  g.font = FONT; g.textAlign = 'center'; g.textBaseline = 'middle';
  g.lineJoin = 'round';
  lines.forEach((l, i) => {
    const y = pad / 2 + lh * (i + 0.5);
    g.lineWidth = 13; g.strokeStyle = 'rgba(20,8,6,0.62)';
    g.strokeText(l, w / 2, y);
    g.fillStyle = '#fff';
    g.fillText(l, w / 2, y);
  });
  const texture = new CanvasTexture(c);
  texture.colorSpace = SRGBColorSpace;
  texture.minFilter = LinearMipmapLinearFilter;
  texture.generateMipmaps = true;
  texture.anisotropy = 8;
  texture.needsUpdate = true;
  const out = { texture, aspect: w / (lh * lines.length + pad) };
  cache.set(text, out);
  return out;
}

export function disposeLabelTextures() {
  for (const t of cache.values()) t.texture.dispose();
  cache.clear();
}
