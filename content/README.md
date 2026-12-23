# Help content: easy mode, manual, demos

Everything a person reads or hears to learn Tangibility lives here, once, and both the web
app and the iPhone app read it. Don't copy this text into either app.

- `guide.json`: tooltips for easy mode and the narrated demo scripts.
- `manual/*.md`: the user manual. Plain Markdown: headings, paragraphs, lists, bold, italics,
  inline code and links. No HTML, no tables, no images (both apps render this small subset).

## guide.json

```json
{
  "version": 1,
  "tips": {
    "<tip id>": { "title": "Short name", "body": "One to three plain sentences.", "manual": "<page>#<anchor>" }
  },
  "demos": {
    "<view>": {
      "title": "Demo title",
      "summary": "One sentence shown on the demo button.",
      "steps": [ { "say": "Narration, spoken and captioned.", "camera": "Overview", "highlight": "<tip id>", "action": { ... }, "hold": 1.5 } ]
    }
  }
}
```

### Tip ids

Ids name concepts, not widgets, so they mean the same thing on both platforms.

| Prefix | Covers | Examples |
|---|---|---|
| `mode.` | the three views | `mode.architecture`, `mode.training`, `mode.inference` |
| `control.` | buttons and steppers | `control.train`, `control.pause`, `control.step`, `control.reset`, `control.blocks`, `control.export`, `control.import`, `control.easyMode`, `control.demo`, `control.manual` |
| `panel.` | panels and sheets | `panel.model`, `panel.inspector`, `panel.loss`, `panel.runs`, `panel.generate` |
| `stat.` | numbers in the top bar | `stat.step`, `stat.loss`, `stat.val`, `stat.tokensPerSecond`, `stat.params` |
| `viewpoint.` | camera jumps | `viewpoint.overview`, `viewpoint.input`, `viewpoint.block`, `viewpoint.output` |
| `kind.` | component kinds, for outline rows, inspector headers and scene objects | one per kind in `TransformerTemplate.Kind`: `kind.transformer`, `kind.embedding`, `kind.pos_embedding`, `kind.block`, `kind.layernorm`, `kind.attention`, `kind.heads`, `kind.mlp`, `kind.linear`, `kind.activation` |
| `param.` | inspector fields | one per param key: `param.n_embd`, `param.block_size`, `param.dropout`, `param.bias`, `param.tie_weights`, `param.norm`, `param.residual_attn`, `param.residual_mlp`, `param.n_head`, `param.mult`, `param.fn`, `param.enabled` |
| `scene.` | things you see in the city | `scene.canal`, `scene.tower`, `scene.heatmap`, `scene.cloud`, `scene.pulse`, `scene.label` |
| `generate.` | inference controls | `generate.prompt`, `generate.temperature`, `generate.go` |
| `fly.` | moving the camera | `fly.keys` (web), `fly.touch` (iPhone) |

A platform that has a control no id covers adds the id here first.

`manual` is `<page file name without .md>#<anchor>`. The anchor is the heading text in lower
case with spaces turned into `-` and anything other than letters, digits and `-` dropped
(GitHub style). `kind.*` and `param.*` tips must have a `manual` link.

### Hall tour

`hallTour` is the guided tour of the life-size hall (iPhone and glasses). Each step has `say` and `stop`
(a standpoint name exactly as `HallLayout` produces it), and optionally `look` (the id of the hall panel the
person should be facing; the app shows which way to turn and waits a few seconds), `action` (`write` or
`learn`) and `hold` (seconds to wait after the narration). Only refer to block 1: people change the number of blocks.

### Demos

One demo per view: `architecture`, `training`, `inference`, plus `tour` (a first flight
around the city). A step's fields, all optional except `say`:

- `say`: narration. Spoken by the platform's on-device speech (Web Speech API in Chrome,
  AVSpeechSynthesizer on iPhone) and shown as a caption. Never fetched from a network.
- `camera`: a viewpoint name exactly as `SceneLayout` produces it (`Overview`, `Input`,
  `Block 1` … `Block N`, `Output`). The camera flies there.
- `highlight`: a tip id. The app outlines that control or scene object and shows its tip.
- `action`: something the demo does, through the same Studio calls a person would use:
  - `{"kind": "mode", "mode": "architecture" | "training" | "inference"}`
  - `{"kind": "select", "id": "h.0.mlp"}` (select and open a component)
  - `{"kind": "edit", "edit": <SpecEdit JSON exactly as the bridge takes it>}`
  - `{"kind": "train", "steps": 60}` (real training, real numbers)
  - `{"kind": "generate", "prompt": "ROMEO:", "tokens": 40}`
  - `{"kind": "loadTemplate", "id": "transformer"}`
- `hold`: seconds to wait after the narration and action finish. Default 1.

The next step starts when the narration has finished, the action has finished, and `hold` has
passed. A demo can be paused, skipped forward a step, or stopped at any time. When a demo
stops, the person keeps whatever model state it left behind; demos that change the
architecture start by saving the current spec and restore it at the end or on stop.

`Tests/TangibilityStudioTests/GuideContentTests.swift` checks this file against the real
template: that every kind and param has a tip, that manual links resolve, and that every
demo action decodes and applies.
