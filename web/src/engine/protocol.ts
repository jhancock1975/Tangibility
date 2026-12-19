// Types shared by the worker and the main-thread client. JSON shapes mirror Sources/TangibilityWeb/main.swift.
import type { SceneGraph } from '../renderer';

export type ParamValue = { int: number } | { double: number } | { bool: boolean } | { choice: string };
export type ParamKind =
  | { int: { min: number; max: number; step: number } }
  | { double: { min: number; max: number } }
  | { bool: Record<string, never> }
  | { choice: { _0: string[] } | string[] };
export interface ParamDef { key: string; label: string; kind: ParamKind; defaultValue: ParamValue; help: string }
export interface ParamField { def: ParamDef; value: ParamValue }
export type StructuralEdit = 'duplicate' | 'remove' | 'move';

export type SpecEdit =
  | { setParam: { componentID: string; key: string; value: ParamValue } }
  | { setRepeat: { kind: string; count: number } }
  | { duplicate: { componentID: string } }
  | { remove: { componentID: string } }
  | { move: { componentID: string; toIndex: number } };

export type AppMode = 'architecture' | 'training' | 'inference';

export interface OutlineRow {
  id: string; name: string; kind: string; depth: number; hasChildren: boolean;
  expanded: boolean; selected: boolean; issue?: string;
}
export interface Inspector {
  id: string; name: string; kind: string; explanation: string; fields: ParamField[];
  structuralEdits: StructuralEdit[]; gradNorm?: number; meanAbsActivation?: number; zeroFraction?: number; issues: string[];
}
export interface LossPoint { step: number; loss: number }
export interface RunSummary {
  id: string; label: string; parameterCount: number; steps: number; lastTrainLoss?: number; bestValLoss?: number;
  changes: string[]; isCurrent: boolean; trainLoss: LossPoint[]; valLoss: LossPoint[]; lastSample?: string;
}
export interface Status {
  mode: AppMode; templateID: string; templateTitle: string; parameterCount?: number; step: number;
  loss?: number; valLoss?: number; tokensPerSecond?: number; specChangedSinceRun: boolean;
  errors: string[]; warnings: string[];
}
export interface TemplateInfo { id: string; title: string; summary: string }

export interface Request {
  cmd: string; edit?: SpecEdit; id?: string; drill?: string; mode?: AppMode; steps?: number; prompt?: string;
  maxNewTokens?: number; temperature?: number; time?: number; spec?: unknown; corpus?: string;
  templateID?: string; label?: string; want?: string[];
}
export interface Response {
  ok: boolean; error?: string; status?: Status; outline?: OutlineRow[]; inspector?: Inspector;
  scene?: SceneGraph; runs?: RunSummary[]; spec?: unknown; text?: string; newToken?: string; templates?: TemplateInfo[];
}

export interface Timing { callMs: number; sceneMs: number; steps: number }

// main -> worker
export type ToWorker =
  | { type: 'rpc'; id: number; req: Request }
  | { type: 'train'; action: 'start' | 'pause' | 'step' }
  | { type: 'generate'; action: 'start'; prompt: string; temperature: number; maxTokens: number }
  | { type: 'generate'; action: 'stop' };

// worker -> main
export type FromWorker =
  | { type: 'ready' }
  | { type: 'rpc'; id: number; res?: Response; error?: string }
  | { type: 'tick'; res: Response; timing: Timing }
  | { type: 'state'; training: boolean; generating: boolean };
