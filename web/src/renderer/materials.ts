import {
  AdditiveBlending, Color, DoubleSide, MeshBasicNodeMaterial, MeshPhysicalNodeMaterial,
  NodeMaterial, SpriteNodeMaterial, NormalBlending,
} from 'three/webgpu';
import {
  abs, dot, float, materialColor, materialEmissive, materialOpacity, mix, mx_noise_float, normalView, positionViewDirection,
  positionWorld, positionView, exp, sin, normalize, transformNormalToView, smoothstep, time, vec3,
} from 'three/tsl';
import type { MaterialKind, RGBA } from './types';

/** A material plus the one function that pushes per-primitive color / emissive into it. */
export interface PrimMaterial {
  material: NodeMaterial;
  /** rgb linear, a = opacity, `emissive` multiplies the self-lit part, `boost` is the selection highlight. */
  apply(c: RGBA, emissive: number, boost: number): void;
}

const gold = new Color(1.0, 0.72, 0.25);
const fresnel = (power: number) =>
  float(1).sub(normalView.dot(positionViewDirection).abs().saturate()).pow(power);

function setTransparency(m: NodeMaterial, a: number, writeDepth: boolean) {
  const t = a < 0.995;
  m.transparent = t;
  m.opacity = a;
  m.depthWrite = writeDepth || !t;
}

function marble(): PrimMaterial {
  const m = new MeshPhysicalNodeMaterial();
  // Large soft clouding plus thin stretched veins, like polished white stone.
  const p = positionWorld;
  const cloud = mx_noise_float(p.mul(0.35)).mul(0.5).add(0.5);
  const fine = mx_noise_float(p.mul(2.3));
  const vein = float(1).sub(smoothstep(0.0, 0.07, abs(mx_noise_float(p.mul(vec3(0.5, 1.3, 0.5)).add(fine.mul(0.25))))));
  m.colorNode = materialColor.mul(float(1).sub(cloud.mul(0.06)).sub(vein.mul(0.07))).mul(vec3(1.0, 0.985, 0.96));
  m.roughnessNode = mix(float(0.16), float(0.5), cloud).add(fine.mul(0.04));
  m.metalness = 0;
  m.clearcoat = 0.35;
  m.clearcoatRoughness = 0.18;
  m.specularIntensity = 0.8;
  const e = new Color();
  return {
    material: m,
    apply(c, em, boost) {
      m.color.setRGB(c.r, c.g, c.b);
      setTransparency(m, c.a, true);
      e.copy(gold).multiplyScalar(boost * 0.35);
      m.emissive.copy(e);
      m.emissive.r += c.r * em * 0.4; m.emissive.g += c.g * em * 0.4; m.emissive.b += c.b * em * 0.4;
    },
  };
}

function ground(): PrimMaterial {
  // The city stands in shallow turquoise water: glossy, rippled, mirroring the sky.
  const m = new MeshPhysicalNodeMaterial();
  const p = positionWorld;
  const t = time.mul(0.35);
  const n1 = mx_noise_float(vec3(p.x.mul(0.9), p.z.mul(0.9), t));
  const n2 = mx_noise_float(vec3(p.x.mul(2.7).add(31.0), p.z.mul(2.3), t.mul(1.7)));
  const n3 = mx_noise_float(vec3(p.x.mul(0.12), p.z.mul(0.12), t.mul(0.2)));
  const calm = exp(positionView.length().mul(-0.012)); // flatten ripples with distance (no grazing-angle artifacts)
  const slope = vec3(n1.mul(0.05).add(n2.mul(0.035)).mul(calm), 1.0, n2.mul(0.05).add(n1.mul(0.035)).mul(calm));
  m.normalNode = transformNormalToView(normalize(slope));
  const deep = vec3(0.002, 0.045, 0.085);
  const shallow = vec3(0.01, 0.2, 0.27);
  m.colorNode = mix(deep, shallow, n3.mul(0.5).add(0.5)).mul(materialColor.mul(0.5).add(0.5));
  m.roughness = 0.07;
  m.metalness = 0.0;
  m.ior = 1.33;
  m.specularIntensity = 1;
  m.clearcoat = 0.0;
  return {
    material: m,
    apply(c) { m.color.setRGB(c.r, c.g, c.b); },
  };
}

function crystal(): PrimMaterial {
  const m = new MeshPhysicalNodeMaterial();
  m.roughness = 0.04;
  m.metalness = 0;
  m.transmission = 0.9;
  m.thickness = 2.0;
  m.ior = 1.7;
  m.dispersion = 0.5;
  m.iridescence = 1;
  m.iridescenceIOR = 1.35;
  m.iridescenceThicknessMinimum = 150; m.iridescenceThicknessMaximum = 600;
  m.attenuationDistance = 4;
  m.specularIntensity = 1;
  const f = fresnel(2.2);
  const em = new Color();
  // Edge-lit core glow, so towers read as lit from within and feed the bloom.
  const spark = mx_noise_float(positionWorld.mul(14.0).add(vec3(0, time.mul(0.7), 0))).max(0).pow(6.0).mul(9.0);
  m.emissiveNode = materialEmissive.mul(float(0.7).add(f.mul(1.8)).add(spark));
  return {
    material: m,
    apply(c, e, boost) {
      m.color.setRGB(c.r, c.g, c.b);
      m.attenuationColor.setRGB(c.r, c.g, c.b);
      em.setRGB(c.r, c.g, c.b).multiplyScalar(e * 1.4 + 0.5 + boost * 1.2);
      m.emissive.copy(em);
      m.transmission = Math.min(0.92, 1.0 - c.a * 0.15);
    },
  };
}

function glass(): PrimMaterial {
  const m = new MeshPhysicalNodeMaterial();
  m.roughness = 0.03;
  m.metalness = 0;
  m.ior = 1.45;
  m.specularIntensity = 1;
  m.transparent = true;
  m.depthWrite = false;
  m.side = DoubleSide;
  m.opacityNode = mix(materialOpacity, float(0.85), fresnel(3.0));
  return {
    material: m,
    apply(c, e, boost) {
      m.color.setRGB(c.r, c.g, c.b);
      m.opacity = c.a;
      m.emissive.setRGB(c.r, c.g, c.b).multiplyScalar(e * 0.5 + boost * 0.8);
    },
  };
}

function lightLiquid(): PrimMaterial {
  const m = new MeshBasicNodeMaterial();
  // Slow bright bands travelling down the canal (+Z), broken up by noise.
  const ph = dot(positionWorld, vec3(0.25, 0.35, 0.9));
  const n = mx_noise_float(positionWorld.mul(0.9).add(vec3(0, 0, time.mul(-1.2))));
  const band = sin(ph.mul(0.9).sub(time.mul(2.4)).add(n.mul(2.0))).mul(0.5).add(0.5).pow(2.0);
  const ripple = sin(ph.mul(3.1).sub(time.mul(5.0))).mul(0.5).add(0.5);
  const glint = float(0.7).add(band.mul(0.7)).add(ripple.mul(0.12));
  m.colorNode = materialColor.mul(glint).add(fresnel(2.0).mul(0.25).mul(materialColor));
  return {
    material: m,
    apply(c, e, boost) {
      const k = Math.max(0.6, e) + boost;
      m.color.setRGB(c.r * k, c.g * k, c.b * k);
      setTransparency(m, c.a, true);
    },
  };
}

function glow(): PrimMaterial {
  const m = new MeshBasicNodeMaterial();
  return {
    material: m,
    apply(c, e, boost) {
      const k = Math.max(0.05, e) + boost;
      m.color.setRGB(c.r * k, c.g * k, c.b * k);
      m.opacity = c.a;
      if (c.a < 0.995) {
        // Translucent glow (selection halos) adds light instead of blending over it.
        m.transparent = true; m.blending = AdditiveBlending; m.depthWrite = false;
      } else { m.transparent = false; m.blending = NormalBlending; m.depthWrite = true; }
    },
  };
}

export function makeMaterial(kind: MaterialKind): PrimMaterial {
  switch (kind) {
    case 'marble': return marble();
    case 'crystal': return crystal();
    case 'lightLiquid': return lightLiquid();
    case 'glass': return glass();
    case 'ground': return ground();
    case 'glow': default: return glow();
  }
}

/** Flat material for heatmaps (texture carries the color). */
export function makeHeatmapMaterial(): MeshBasicNodeMaterial {
  const m = new MeshBasicNodeMaterial();
  m.side = DoubleSide;
  return m;
}

export function makeSpriteMaterial(): SpriteNodeMaterial {
  const m = new SpriteNodeMaterial();
  m.alphaTest = 0.04; // discard empty texels so they never touch the AO/velocity targets
  m.transparent = true;
  m.depthWrite = false;
  return m;
}
