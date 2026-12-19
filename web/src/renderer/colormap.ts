import type { RGBA } from './types';

// Mirrors Sources/TangibilityScene/Colormap.swift (linear RGB).
export const sequentialLow: RGBA = { r: 0.01, g: 0.06, b: 0.08, a: 1 };
export const lightLiquid: RGBA = { r: 0.10, g: 0.85, b: 0.80, a: 1 };

function mix(a: RGBA, b: RGBA, t: number): RGBA {
  t = Math.max(0, Math.min(1, t));
  return { r: a.r + (b.r - a.r) * t, g: a.g + (b.g - a.g) * t, b: a.b + (b.b - a.b) * t, a: a.a + (b.a - a.a) * t };
}

/** Attention ramp, v in [0,1]: sequentialLow -> turquoise -> `high` (primitive color; white in Swift). */
export function sequential(v: number, high: RGBA = { r: 1, g: 1, b: 1, a: 1 }): RGBA {
  v = Math.max(0, Math.min(1, v));
  return v < 0.5 ? mix(sequentialLow, lightLiquid, v * 2) : mix(lightLiquid, high, (v - 0.5) * 2);
}
