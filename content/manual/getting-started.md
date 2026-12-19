# Getting started

## Pick a model

When the app opens you choose a template. For now there is one, the Transformer, a decoder-only GPT like GPT-2. It starts with 4 blocks, 4 heads, a width of 128 and a context of 64 characters. If you used the app before, you can resume your last model instead.

## The three views

The mode switch at the top has three views.

- **Architecture**: edit the model. See [Editing the architecture](architecture.md).
- **Training**: watch the model learn. See [Training](training.md).
- **Inference**: make the model write. See [Inference](inference.md).

## The top bar

The top bar has the Train, Pause, Step and Reset buttons and the numbers for the current run. The numbers are the step count, the loss, the validation loss, the speed in characters per second and the parameter count. Before you train they are blank. See the [glossary](glossary.md) for what each one means.

## Your first run

1. Press Train. The model starts with random weights and trains on Tiny Shakespeare.
2. Watch the loss fall. It starts near 4 and drops quickly at first.
3. Fly around the city while it trains. See [Flying around](flying.md).
4. Press Pause, switch to Inference and press Generate to see what it writes.
5. Go back to Architecture, change one setting, and train again. The Runs panel compares the two runs.

## Help inside the app

Turn on easy mode for tooltips on everything, and use the Demo button for a narrated tour of each view. See [Easy mode and demos](easy-mode-and-demos.md).
