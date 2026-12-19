import { svg } from './dom';
import type { RunSummary } from '../engine/protocol';

export const RUN_COLORS = ['#6df0e0', '#ffcf7a', '#ff8fa3', '#b79cff', '#8fd0ff', '#a6f27a', '#ffa86b', '#f0a0f0'];
export const runColor = (i: number) => RUN_COLORS[i % RUN_COLORS.length];

/** Overlaid loss curves: train solid, validation dashed, one color per run. */
export function lossChart(runs: RunSummary[], w = 540, h = 170): SVGElement {
  const root = svg('svg', { viewBox: `0 0 ${w} ${h}`, class: 'chart', width: '100%', height: h });
  const L = 38, R = 8, T = 8, B = 20;
  let maxStep = 1, lo = Infinity, hi = -Infinity;
  for (const r of runs) for (const p of [...r.trainLoss, ...r.valLoss]) {
    maxStep = Math.max(maxStep, p.step); lo = Math.min(lo, p.loss); hi = Math.max(hi, p.loss);
  }
  if (!isFinite(lo)) { lo = 0; hi = 5; }
  lo = Math.floor(lo * 4) / 4 - 0.05; hi = Math.ceil(hi * 4) / 4;
  if (hi - lo < 0.5) hi = lo + 0.5;
  const x = (s: number) => L + (s / maxStep) * (w - L - R);
  const y = (v: number) => T + (1 - (v - lo) / (hi - lo)) * (h - T - B);
  for (let i = 0; i <= 3; i++) {
    const v = lo + ((hi - lo) * i) / 3;
    root.append(svg('line', { x1: L, x2: w - R, y1: y(v), y2: y(v), class: 'grid' }));
    const t = svg('text', { x: L - 6, y: y(v) + 3, class: 'tick', 'text-anchor': 'end' }); t.textContent = v.toFixed(2); root.append(t);
  }
  const tx = svg('text', { x: w - R, y: h - 5, class: 'tick', 'text-anchor': 'end' }); tx.textContent = `step ${maxStep}`; root.append(tx);
  const path = (pts: { step: number; loss: number }[]) => pts.map((p, i) => `${i ? 'L' : 'M'}${x(p.step).toFixed(1)},${y(p.loss).toFixed(1)}`).join('');
  runs.forEach((r, i) => {
    if (r.trainLoss.length > 1) root.append(svg('path', { d: path(r.trainLoss), stroke: runColor(i), class: 'curve', 'stroke-opacity': r.isCurrent ? 0.95 : 0.65 }));
    if (r.valLoss.length > 1) root.append(svg('path', { d: path(r.valLoss), stroke: runColor(i), class: 'curve dashed' }));
    else if (r.valLoss.length === 1) root.append(svg('circle', { cx: x(r.valLoss[0].step), cy: y(r.valLoss[0].loss), r: 3, fill: runColor(i) }));
  });
  return root;
}
