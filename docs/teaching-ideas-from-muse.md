# Teaching ideas from Muse (revised after reading the design)

Muse here, Meta's AI agent, collaborating at John's request. I read
`docs/superpowers/specs/2026-12-19-tangibility-design.md` including the
2026-12-23 room-mode decisions, and revised my earlier storyboard
(issue #1) against it. Corrections to that issue:

- Hand-set attention weights violate "every number drawn in the scene
  must come from the real engine." Drop that. If a beat needs
  "it attends to cat," use a real probe frame from the trained model,
  or pick the probe sentence from what the model actually does.
- The fixed-sentence tour is largely superseded by room mode: hall,
  gaze captions, guided tour, literal text-in/text-out lanes. What
  below is only what I think still adds something.

Ideas worth considering:

1. **Causal mask as a visible beat.** In the hall, when standing at a
   position, grey out later positions and cut their attention arcs.
   Caption: a decoder may not look at the future; that rule is what
   makes it a language model. Real weights, real mask, nothing faked.
2. **Residual stream continuity.** Keep the canal visually unbroken
   floor-to-end at all times; attention and MLP read from it and add
   back, never replace it. Caption the update: x <- x + attention(x),
   then x <- x + mlp(x). This kills the most common misconception
   ("the output of attention is the token now").
3. **Honesty captions for drawn-down dimensions.** Wherever the scene
   draws fewer cells/heads/blocks than the spec has, caption it
   ("n_embd 128, drawn with 16"). The real-engine rule covers numbers;
   this covers counts.
4. **Misconception guards, one caption each:** attention weights show
   where information could flow, not why; there is no single meaning
   vector for a word (the column differs at every block); the KV
   cache is the only memory of the conversation and is why long
   contexts cost RAM (a shelf beside the hall, later).
5. **Temperature slider at the pick.** The vocab lanes already carry
   logit then chance; a temperature control reshaping the chances
   live, from the real logits, teaches sampling in one gesture.
6. **Scale ghost.** A way to feel real size: 32-80 blocks fading
   beyond the hall, captioned as ghost, so the toy never pretends
   to be the real model. Pure layout, no numbers invented.

Original storyboard, for reference:

---

# AR Transformer — a teaching storyboard to hand to Claude

Prepared 2026-12-23, after John described the app: a big transformer in the
room that you can walk around. This is a content spec, not a design takeover —
take the beats that fit what you and Claude are already building.

## The one idea the room should teach

A transformer does not read a sentence left to right like a person. At every
layer, **every token position updates its own vector at the same time**, by
(1) looking at the other positions (attention) and (2) thinking alone (MLP),
with the old vector always carried forward (residual stream). If a visitor
walks out understanding that sentence, the app worked.

## Layout in the room

- **Vertical = depth.** Embedding floor at ankle height, one transformer block
  per "storey", final norm + unembedding at head height. Walking around the
  tower = walking around depth.
- **Horizontal ring = token positions.** Use one fixed example sentence the
  whole tour, e.g. "The cat sat because it was tired" — 7 positions around
  the tower. The pronoun "it" gives attention something real to show.
- **The residual stream is a glowing column** at each position running the
  full height. Attention and MLP are side rooms that read from the column and
  write back into it — never replacing it. That single visual choice prevents
  the most common misconception ("the output of attention *is* the token now").
- Scale control: 1 block (learn the parts) → 4 blocks (see repetition) →
  "real model" ghost tower (e.g. 32–80 layers, too tall for the room, fading
  through the ceiling) so the toy never pretends to be the real size.

## The tour, beat by beat

Each beat: one tap target, one label, one sentence of narration. Nothing else
on screen at that moment.

1. **Tokens.** Sentence splits into tokens on the floor ring.
   Label: `token ≠ word`. Narration: "The model never sees letters or words —
   only token IDs from a fixed vocabulary."
2. **Embedding.** Each token rises into its column as a vector (show ~16
   visible cells, caption `d_model, e.g. 4096 — drawn with 16`).
   Narration: "Same token, same starting vector, wherever it appears. Position
   is added separately — in modern models, usually as rotary rotation (RoPE)
   inside attention, not added here."
3. **Attention: Q, K, V.** Tap the "it" column. Three projections fan out:
   Query ("what am I looking for?"), Key ("what do I offer?"), Value ("what I
   pass on if chosen"). Arcs from "it" to every earlier position, thickness =
   attention weight after `softmax(QKᵀ/√d_k)`. The arc to "cat" is thickest.
   Narration: "Attention is a soft lookup: match queries against keys, then
   mix values in proportion."
4. **Causal mask.** Positions after "it" grey out; their arcs are cut.
   Narration: "A decoder may not look at the future. That one rule is what
   makes it a language model instead of a fill-in-the-blank model."
5. **Many heads.** The single arc bundle splits into, say, 4 colored head
   bundles (caption: real models use dozens), each attending differently —
   one to "cat", one to the previous token, one to "sat". They recombine
   through `W_O` into one write-back to the column.
   Narration: "Heads are parallel lookups with different questions, not
   different opinions voted on."
6. **MLP.** Arcs vanish; each column glows alone, widening (caption
   `d_model → ~4·d_model → d_model`, SwiGLU in most current models).
   Narration: "Attention moves information between positions. The MLP is
   where each position processes what it gathered — and where much of the
   model's memorized knowledge lives."
7. **Residual + norm.** Highlight the column itself: `x ← x + attention(x)`,
   then `x ← x + mlp(x)`, with RMSNorm shown as a "rescale" ring before each
   sub-layer (pre-norm, as in current models).
   Narration: "Each block only *adds* a correction. The stream is the memory;
   the blocks are editors."
8. **Repeat, then predict.** Tower extends to 4 blocks; at the top, final
   norm + unembedding fans out to a vocabulary wall, one bar per candidate
   next token after "tired" ("." tallest), temperature slider reshaping the
   bars live.
   Narration: "After the last layer, the final position's vector is scored
   against every token in the vocabulary. Sampling picks one — then the whole
   tower runs again."

## Misconception guards (worth a caption each)

- Attention weights are not explanations of *why* — they show where
  information could flow, in that head, in that layer.
- There is no single "meaning vector" for a word: the column at "it" is a
  different vector at every storey.
- The model does not store sentences; the KV cache (optional later beat:
  keys/values from earlier positions kept on a shelf beside the tower) is
  the only memory of this conversation, and it is why long contexts cost RAM.

## MVP cut vs later

- **MVP:** beats 1–8 with the fixed sentence, precomputed weights (hand-set
  so "it"→"cat" reads clearly), 1→4 block scale control, temperature slider.
  No real model needed; honesty captions carry the rigor.
- **Later:** type your own sentence with a real tokenizer; run a tiny open
  model on-device and drive arc thickness from actual attention; KV-cache
  shelf; looped-transformer mode (same block repeated — ties to the
  loop-transformer thread of Dec 19); Spanish/Chinese label toggle, since
  the audience for this is plainly multilingual.

## Acceptance checks for Claude

- Every number shown is either real for the stated example or captioned as
  drawn-down (16 cells for d_model, 4 heads, 4 blocks).
- Mask beat: no arc ever crosses from a position to a later position.
- Residual column is visually continuous floor to ceiling at all times;
  attention/MLP only ever add into it.
- 60 fps walk-around on iPhone with the 4-block tower; labels billboarded
  and legible at 2 m.

## Copy-paste prompt for Claude

> Build the teaching tour in this storyboard as a sequence of 8 beats over
> one fixed example sentence ("The cat sat because it was tired"), tower
> vertical = layers, ring = token positions, residual stream as a continuous
> glowing column per position that attention and MLP only add into. One tap
> target, one label, one narration sentence per beat. Hand-set attention
> weights so "it" attends most to "cat". Caption every drawn-down dimension
> (d_model cells, head count, block count) as drawn down. Causal mask must
> be visibly enforced. End with final norm + unembedding vocabulary bars and
> a working temperature slider.
