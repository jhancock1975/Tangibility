// TypeScript mirror of Sources/TangibilityModel/Primitives.swift as encoded by Swift's Codable.
// Colors are linear RGB(A). Meters, +Y up, model flows along +Z.

export interface Vec3 { x: number; y: number; z: number }
export interface RGBA { r: number; g: number; b: number; a: number }

export type MaterialKind = 'marble' | 'crystal' | 'lightLiquid' | 'glass' | 'glow' | 'ground';

// Swift encodes payload-less enum cases with associated-value syntax: {"box":{}}.
export type ShapeKind = 'box' | 'cylinder' | 'sphere' | 'heatmap' | 'cloud' | 'tube' | 'label';
export type PrimitiveShape = Partial<Record<ShapeKind, Record<string, never>>> | ShapeKind;

export interface Matrix { rows: number; cols: number; data: number[] }

export interface Primitive {
  id: string;
  shape: PrimitiveShape;
  material: MaterialKind;
  position: Vec3;
  rotation: Vec3;
  scale: Vec3;
  color: RGBA;
  emissive: number;
  componentID?: string | null;
  drillTarget?: string | null;
  text?: string | null;
  heatmap?: Matrix | null;
  points?: number[] | null;
  path?: Vec3[] | null;
  lod: number;
}

export interface Pulse {
  id: string;
  path: Vec3[];
  color: RGBA;
  size: number;
  startTime: number;
  duration: number;
  text?: string | null;
}

export interface Viewpoint { name: string; position: Vec3; target: Vec3 }

export interface SceneGraph {
  primitives: Primitive[];
  pulses: Pulse[];
  viewpoints: Viewpoint[];
  boundsMin: Vec3;
  boundsMax: Vec3;
  sunDirection: Vec3;
  hazeColor: RGBA;
}

export function shapeKind(s: PrimitiveShape): ShapeKind {
  if (typeof s === 'string') return s;
  return Object.keys(s)[0] as ShapeKind;
}
