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
