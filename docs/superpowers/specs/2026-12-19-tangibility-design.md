# Tangibility — design

Date: 2026-12-19
Status: draft, awaiting approval

## Intent

Tangibility is a visual environment for learning and experimenting with
model design, starting with transformers. You build a model by editing its
structure, press **Train**, and fly around a 3D scene of the model while it
trains on-device, watching real tokens and real activations move through it.

It should become a resource for model design and machine-learning education:
the thing you open to *see* what a block, a head, or an MLP actually does.

## Who it's for

People learning how transformers work and people experimenting with
architecture choices at small scale. No ML setup, no GPU, no Python required.

## The user's flow (as decided)

1. **Pick a model template.** For now there is exactly one: a transformer
   (decoder-only GPT, after Karpathy's nanoGPT `model.py`).
2. **Shape the model.** The template has a **block**; the block contains a
   **self-attention** layer and an **MLP** layer. The user can change those,
   or **drill down** into a component (e.g. the MLP) and change its parts,
   and so on down the hierarchy.
3. **Arrange the blocks.** Say how many blocks there are, their order, and
   per-block variations.
4. **Train.** Click *Train model*; training runs on the device.
5. **Observe.** Fly around the 3D scene and watch tokens flow through the
   model, attention form, and loss fall as it learns.

## Platforms and scope, first release

- **Google Chrome on macOS** (web build).
- **iPhone app** (iOS 26+).
- Not in scope yet: Safari, Firefox, Android, iPad-specific layout, Mac app,
  Vision Pro.

## Constraints

- **No PyTorch at runtime.** PyTorch does not run on iPhone. The engine is
  written in **Swift**. It runs natively on iPhone and compiles to
  **WebAssembly** (official swift.org Wasm SDK) for Chrome.
- **Share as much code as possible** between the web and iPhone versions.
- **Training is real.** Every number shown in the scene comes from the actual
  forward/backward pass. No faked animation of learning.
- Follow the conventions of the user's other apps (Flash Chars, Pockterm):
  XcodeGen `project.yml` with the generated project committed, `site/`
  deployed by `scripts/deploy-site`, `scripts/test.sh`, `AGENTS.md`,
  Apache-2.0 + NOTICE, no accounts, no network calls, no tracking.

## Approaches considered

| | Engine | 3D rendering | Trade-off |
|---|---|---|---|
| A | Swift, shared (native + Wasm) | One Three.js scene; iPhone shows it in a WKWebView | Max sharing; iPhone feel is web-in-app |
| **B (chosen)** | **Swift, shared (native + Wasm)** | **RealityKit on iPhone, Three.js in Chrome** | Native feel on iPhone, path to Vision Pro; two renderers |
| C | TypeScript, one web app wrapped in an iOS shell | Three.js | Most sharing, but not Swift — rejected |

PyTorch on a Mac/server streaming to the clients was the original idea and
was rejected because the iPhone must train on its own.

**Chosen: B.** To keep the cost of two renderers down, everything except the
final draw calls is shared Swift — including *scene layout* (see below). Each
renderer is a thin "draw this list of primitives" layer.

## Architecture

```
Tangibility/
  Package.swift                 Swift package, shared by app and web
  Sources/
    TangibilityModel/           model spec: templates, blocks, components (Codable)
    TangibilityEngine/          tensors, autograd, ops, nanoGPT, AdamW, trainer,
                                char tokenizer, activation taps
    TangibilityScene/           pure-Swift scene layout: spec + training frame
                                -> list of primitives (shared by both renderers)
    TangibilityWeb/             Wasm entry point + JS bridge (JavaScriptKit)
  Tests/                        swift test: engine, gradients, layout
  app/                          iPhone app (XcodeGen project.yml)
                                SwiftUI editor + RealityKit renderer
  web/                          Chrome build: Vite + TypeScript
                                HTML editor + Three.js renderer; engine in a Web Worker
  site/                         marketing/docs site, scripts/deploy-site
  scripts/                      test.sh, build-wasm, deploy-site, reference/
  data/                         bundled training text
```

### 1. Model spec (`TangibilityModel`, shared)

A Codable tree that is the single source of truth for "what model is this".
The editor UIs edit it; the engine builds from it; the scene lays it out.
Serialized as JSON so it can be saved, shared as a file/URL later, and
crossed over the Wasm bridge.

Hierarchy (mirrors nanoGPT):

```
Transformer
  config: vocab (from tokenizer), block_size, n_embd, dropout, bias
  token embedding (wte), position embedding (wpe)
  blocks[]  (count and order editable; each block can override defaults)
    LayerNorm (ln_1)
    CausalSelfAttention: n_head, c_attn (QKV), c_proj, dropouts
    LayerNorm (ln_2)
    MLP: c_fc (width = mult × n_embd), activation, c_proj, dropout
  final LayerNorm (ln_f)
  lm_head (weight-tied to wte, toggleable)
```

Editable at first release:

- Model level: number of blocks, n_embd, block_size, dropout, bias, weight tying.
- Block level: add / remove / duplicate / reorder blocks; per-block overrides.
- Attention: n_head (must divide n_embd; the UI enforces it).
- MLP drill-down: hidden multiplier (1–8, default 4), activation
  (GELU / ReLU / SiLU), bias on/off, dropout.
- LayerNorm: on/off and pre-norm vs post-norm placement.
- Residual connections: on/off per sub-layer (so the user can see what breaks).

The spec validates itself and reports human-readable errors
("n_head 3 does not divide n_embd 128").

### 2. Engine (`TangibilityEngine`, shared)

- `Tensor` of Float32, row-major, with reverse-mode autograd (tape).
- Ops needed by nanoGPT: matmul, add/broadcast, mul, embedding lookup,
  LayerNorm, GELU/ReLU/SiLU, softmax, causal mask, dropout, reshape/transpose
  for heads, cross-entropy.
- **Kernel backend protocol** for the hot ops (matmul, softmax, LayerNorm):
  - iPhone: Accelerate (`cblas_sgemm`, vDSP).
  - Wasm: Swift SIMD (Wasm SIMD128).
  - GPU backends (Metal, WebGPU) come later behind the same protocol.
- AdamW, gradient clipping, cosine/linear LR schedule (nanoGPT's defaults,
  scaled down).
- Character-level tokenizer (vocab built from the training text).
- Trainer runs step-by-step so the UI can pause, step, resume, and change
  learning rate between steps. Training runs off the main thread (a background
  Task on iPhone; a Web Worker on the web).
- **Activation taps.** Every N steps (default: every step while the user is
  watching, throttled to the frame rate), the trainer runs one fixed *probe*
  sequence and captures a **TrainingFrame**:
  - step, train loss, val loss (periodic), learning rate, tokens/sec
  - the probe tokens
  - per block: residual stream (T × C), attention weights per head (T × T),
    MLP hidden activations (T × hidden, downsampled for display if large)
  - final logits as top-k next-token predictions per position
  - gradient norms per parameter tensor
- Sampling: generate text from the current model at any time ("what does it
  say now?").

Default model at first launch: 4 blocks, 4 heads, n_embd 128, block_size 64,
char-level Tiny Shakespeare. About 0.8M parameters. Small enough to show
visibly falling loss within about a minute on a recent iPhone.

**Correctness oracle.** A dev-only Python script (`scripts/reference/`) uses
PyTorch on the Mac to run nanoGPT with fixed weights and inputs and writes the
expected outputs and gradients as fixtures. `swift test` checks the Swift
engine against them (forward and backward, within tolerance). Plus
finite-difference gradient checks per op. PyTorch is never shipped.

### 3. Scene layout (`TangibilityScene`, shared)

Pure Swift, no rendering. Input: model spec + latest TrainingFrame + view state
(what is expanded / drilled into, what is selected). Output: a flat list of
**primitives** with stable ids:

- boxes / slabs (layers, weight matrices), instanced cubes or points
  (activation values), lines/tubes (residual stream, connections),
  particles along paths (tokens flowing), billboard text labels,
  heatmap planes (attention maps).
- each with transform, size, color (from a shared colormap), opacity,
  parent id, and a "drill-down target" if tapping it should open it.

Both renderers diff this list by id and animate between frames. Layout rules
(block spacing, how a drilled-into MLP expands in place, colormaps, how token
particles route through attention vs the residual stream) live here once, so
the iPhone and Chrome scenes look and behave the same.

Visual direction: a dark-space 3D scene the user can fly through, like the
3D-visualization posts popular on r/ClaudeAI. The specific reference post
couldn't be fetched (Reddit blocks automated access); see Open questions.

### 4. Renderers (platform-specific, thin)

- **iPhone: RealityKit** in a SwiftUI `RealityView`. Fly controls: one-finger
  drag orbits, two-finger drag pans, pinch moves forward/back, double-tap a
  component to fly to it and drill in.
- **Chrome: Three.js** (WebGL2; WebGPU renderer optional). Fly controls: WASD +
  mouse look (pointer lock), scroll to move, click to fly-to and drill in.
- Both consume the primitive list only. No layout logic in either renderer.

### 5. Editor UI (platform-specific, thin)

- iPhone: SwiftUI. Template picker, then a model tree / block list sheet over
  the 3D view, inspector for the selected component, Train / Pause / Step /
  Reset controls, loss sparkline, sample-text panel.
- Chrome: HTML/TypeScript, same panels as a sidebar beside the 3D view.
- Both edit the same JSON spec. Validation messages come from shared Swift.

### 6. Web build

- `swift build --swift-sdk <wasm32 SDK>` produces the engine/layout module;
  JavaScriptKit exposes a small API: `setSpec(json)`, `train(steps)`,
  `pause()`, `sample(n)`, `layout(viewState)` → primitives, frames posted as
  messages.
- Runs in a Web Worker. Frames go to the main thread as transferable
  Float32Array buffers, not JSON, to keep bandwidth sane.
- Vite bundles TypeScript + Three.js. Static hosting only: no server.

### 7. Website

`site/` gets a landing page that links to the Chrome app, plus the App Store
link once the app ships. Deployed by `scripts/deploy-site` as in the other
projects. Domain is TBD.

## Goals

- Edit a transformer's structure at every level from model to MLP internals.
- Train it for real on an iPhone and in Chrome, with no server.
- See it learn in a 3D scene you can fly through, with real numbers.
- One shared Swift codebase for model, engine and scene layout.

## Non-goals (for now)

- Other templates (CNNs, RNNs, diffusion), which come later via new
  `TangibilityModel` templates.
- GPU training (Metal / WebGPU), planned behind the kernel protocol.
- BPE tokenizers, large models, loading pretrained weights.
- Accounts, cloud sync, sharing designs online, collaboration.
- Browsers other than Chrome; Android.

Likely later: export a design as runnable PyTorch `model.py` (the spec maps
1:1 onto nanoGPT).

## Anti-goals

- A pretty animation that isn't the real computation.
- Anything that needs an account, a server, or tracking.
- Two diverging products: if a feature exists on one platform, its logic
  lives in shared Swift.

## Testing

- `swift test`: ops, gradient checks, PyTorch-fixture parity, spec
  validation, layout determinism.
- iPhone: XCTest + UI tests on a simulator booted by `scripts/test.sh`
  (template → edit → train → loss decreases → drill into MLP).
- Chrome: Playwright or other browser automation against the local Vite build with
  the same flow, plus a check that the Wasm engine's loss curve matches the
  native engine's for the same seed.
- `scripts/test.sh` runs all of it and must be green before commit.

## Decisions made after review (my calls, open to correction)

- **Step zero is a spike** that proves Swift → Wasm works for the engine and
  measures training speed in Chrome vs iPhone. Shared code stays within the
  Swift standard library: no Accelerate, no threads, and no Foundation
  beyond what the Wasm SDK ships. Platform-specific kernels and concurrency
  sit behind protocols. A small C kernel layer is an allowed fallback. If the
  spike shows Swift → Wasm can't work, stop and bring it back to the user
  rather than switching approach silently.
- **Per-platform default model size.** Chrome starts with a smaller default
  (about 2 blocks, n_embd 64, roughly 100k params) if the spike shows Wasm
  is far slower than iPhone. Multi-threaded Wasm (which needs
  SharedArrayBuffer and COOP/COEP headers on a static host) comes after
  the first release.
- **iPhone rendering scale.** Large activation sets use RealityKit
  `LowLevelMesh` / instancing. Shared layout emits a level-of-detail hint,
  and the iPhone may downsample activation points. Same layout, lower
  density is acceptable. Falling back to approach A needs the user's OK.
- **Training data.** Bundle Tiny Shakespeare. The user can also paste their
  own text. Vocab is rebuilt from it.
- **Persistence.** Designs (spec JSON) are saved locally: files in the app,
  IndexedDB in Chrome. Checkpoints are not saved in the first release.
- **Signing.** Same Apple team as Flash Chars, bundle prefix
  `John-Hancock`, bundle id `John-Hancock.tangibility`. Simulator for
  automated tests; a device run for speed checks before release.
- **Domain.** TBD. The site is built but deployed only once a domain is chosen.

## Left to the builder

- Autograd internals, memory reuse, kernel details.
- Exact primitive types and the diff/animation scheme.
- JavaScriptKit vs hand-written exports for the Wasm bridge.
- Colormaps, fonts, camera easing.
- Plain TypeScript vs a light framework for the web editor (keep it small).

## Open questions (user's to answer)

- **Visual reference.** The r/ClaudeAI post (reddit.com/r/ClaudeAI/s/MbycvSRLrR)
  couldn't be read by any tool. A screenshot or description is needed to pin
  down the look (point clouds? glowing wireframes? solid slabs?).

## Decisions, 2026-12-19 (after the user's go-ahead)

- **Approach B** confirmed. The user said to stop asking and build; the
  calls below are mine.
- **Editing scope: fixed variants of the template** (block count and order,
  per-block norm placement and residual toggles, heads, MLP width and
  activation, LayerNorm on/off, model width, context, dropout, bias, weight
  tying), not free rewiring. The spec is a generic `Component` tree with
  template-defined kinds, so other model families (CNN, RNN, ...) plug in as
  new `ModelTemplate`s without changing the engine/scene contracts.
- **Three modes:** *Architecture* (edit from a template, train variants,
  overlay their loss curves and samples to see the effect of each tweak),
  *Training* (watch it learn), *Inference* (type a prompt and watch each
  generated token travel through the model).
- **Visual reference: Atlantis** (github.com/Noniv/atlantis, MIT): a
  flyable WebGPU city of white marble, turquoise light-liquid canals, crystal
  towers, warm low sun, aerial haze, bloom, AgX tone mapping, WASD/QE fly with
  Shift boost and number-key viewpoints. Mapping: the residual stream is a
  glowing canal running along +Z; each block is a marble district; attention
  heads are crystal towers showing their attention maps; MLPs are halls whose
  hidden activations glow as point clouds; tokens are light pulses flowing
  down the canal. Web uses Three.js `WebGPURenderer` with bloom, AgX, fog and
  AO, not a hand-written engine. iPhone uses RealityKit with matching
  materials.
- Shared interfaces live in `Sources/TangibilityModel`: `Spec.swift`,
  `Template.swift`, `TransformerTemplate.swift`, `Frame.swift`,
  `Primitives.swift`.

## Decisions, 2026-12-19 (easy mode, manual, demos)

Asked for: an easy mode that pops up tooltips for everything and links to a user manual, and a
narrated demo for each view.

- One copy of the words: `content/guide.json` (tips and demo scripts) and `content/manual/*.md`
  (the manual), read by both apps. Contract in `content/README.md`.
- Easy mode is a toggle, on for the first launch. Chrome shows tips on hover and focus; iPhone has
  no hover, so easy mode adds small info badges and a long-press shows the tip. Every tip with a
  manual link has a "Learn more" link that opens the manual at that section.
- The manual opens inside the app (web: an in-page reader at `#manual/<page>/<anchor>`; iPhone: a
  sheet). No network.
- Demos: `tour`, `architecture`, `training`, `inference`. Narration uses on-device speech (Web Speech
  API, AVSpeechSynthesizer), always captioned, with pause, next and stop, and a mute switch.
  Demo actions go through the same Studio calls a person uses, so the demo's training is real.
  A demo that edits the architecture saves the spec first and restores it on stop.

## Decisions, 2026-12-23 (room mode)

Asked for: an enormous transformer overlaid on the physical space, with the phone as a window into
it, so that turning shows different parts of the model you are standing in. The calls below are mine.

- **iPhone app only, with ARKit.** Safari on iPhone has no WebXR, so the web build can't do this.
- **It is the way in.** Phones that support world tracking open straight into the room. The flying
  view stays for editing, one tap away.
- **The phone's pose is the camera.** Nothing in the app ever turns the view. Moving to another block
  slides the model under the person and keeps its heading.
- **A hall, not the city.** The first try overlaid the fly-over city. On a phone it failed: blocks were
  14 m long so a few steps changed nothing, nothing surrounded you, and stray pinches shrank it to a toy.
  `HallLayout` is a separate shared layout: life size, 4 m wide, about 6.4 m per block, data on both walls.
- **The model can't be dragged or pinched** in the room. Walking and Back/Next stops move you. A
  hold-to-walk button was tried and dropped: its purpose wasn't clear to the user.
- **Captions follow the gaze.** `SceneGraph.panels` holds each part's box and plain-language text, with
  live values from the frame. No jargon without its plain meaning first.
- **Text in and text out are literal.** Letters fly from the text wall along their own row of the real
  embedding table (`Frame.embeddingTable`) into their column. At the far end every vocabulary entry has a
  lane carrying its logit, then its chance (`Frame.nextScores`), to the pick. A character has the same lane
  at both ends. In writing, the pick flies back to the text wall.
- **Moving without walking.** A stick and turn buttons move the hall around the person
  (`RoomPlacement.move`, `turnRight`), kept inside the walls. Reset goes to the start, straightens the hall,
  or jumps to a stop. They work alongside real walking.
- **The guided tour** (`HallTour`, content in `guide.json` under `hallTour`) never turns the view. It says
  which way to turn, waits up to 8 seconds, then talks.
- **Glasses are an external screen.** VITURE has no iPhone SDK for head tracking (checked 2026-12-23), so
  the phone steers. `SceneRenderer(following:)` draws the hall again from the leader's pose, once, or once
  per eye when the screen is double width (3840x1080). The phone's tilt when the glasses connect counts as
  level. Standalone headsets (Vision Pro, Quest) aren't supported.
- **Temperature is a slider at Chances and The pick.** The scene shows the real logits re-softmaxed as
  writing would (same temperature, same top 20), and writing reads the slider again for every letter.
- **From the storyboard in issue 1:** its explanations were taken (letters move together, blocks only add, heads
  ask separate questions, attention shows where and not why, the text is the only record) and the slider. Not taken:
  hand-set attention weights, since every number has to be real; and the vertical tower, since a phone
  user walks a hall but can't climb.
- **What a letter looks back at.** Each attention bay has the text along both walls under the squares. The letter
  the dot points at (or its row in a square) gets lines to the 5 earlier letters each head weighs most, radius in
  proportion to the real weight. Later letters are greyed out. `SceneGraph.lookBacks` carries the weights and
  `LookBack.primitives(for:)` draws one letter; the renderer keeps these apart from the graph, only for the bay the
  person is in, so pointing never lays the hall out again.
- **It trains on arrival**, since the walls are empty until there is a real frame to show.
- **The room has its own ARView**, created in `.ar` mode. Switching the city's view from `.nonAR` tracked
  the phone but never drew the camera picture.
- **No `BillboardComponent`.** It crashes in CoreRE when one of two ARViews is torn down; the renderer
  turns labels itself.
- `SceneGraph.standpoints` and `RoomPlacement` are shared Swift. The app adds the ARKit session and controls.
- The simulator has no camera: `--room --room-yaw=90 --room-spot="Block 2"` stands in it with a fixed
  pose. On a phone, `--room-log` prints tracking, frame rate and average picture brightness.
