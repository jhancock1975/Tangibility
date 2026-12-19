# Training

## Starting a run

Press Train. The model starts from random weights and trains on Tiny Shakespeare, a text of about a million characters from Shakespeare's plays. Each step reads a batch of 16 random snippets, each as long as the context length, measures how wrong the model's guesses are, and nudges every weight a little to be less wrong. The optimizer is AdamW with gradient clipping, the same as nanoGPT.

The step count in the top bar counts these updates. Training is real, on your device. The speed shows in characters per second.

If you have changed the model since the last run, pressing Train starts a new run. Otherwise it continues the current one.

## Loss and validation loss

Loss is how surprised the model is by the next character, averaged over a batch. A model guessing at random scores about 4, which is the log of the number of distinct characters.

Validation loss is the same measure on text held out from training. The model measures it every 100 steps. While the model is learning real patterns, loss and validation loss fall together. If validation loss stops falling or rises while loss keeps falling, the model is memorizing the training text. Dropout and a smaller model can help.

The loss chart plots both against step.

## Learning rate schedule

The learning rate is how big each nudge is. It follows nanoGPT's schedule, scaled down. It rises from near zero to 0.001 over the first 100 steps, called warmup. It then follows a cosine curve down to 0.0001 by step 5000 and stays there. Warmup keeps the first, noisy steps from damaging the model.

## What the visuals show

- Glowing clouds are activation values from the latest step. Watch them change as the model learns.
- Heatmaps are attention patterns. At first they are blurry. As the model learns, heads sharpen and focus on useful earlier characters.
- The residual canal's clouds show what each block adds to the stream.
- The inspector shows each part's gradient norm, which is how strongly training is pushing on it.

The scene is drawn from one fixed probe sequence, the same each time, so you can see how the same text is processed differently as the model learns.

## Step, pause and reset

- Train runs until you pause it.
- Pause stops after the current step.
- Step runs exactly one step and stops.
- Reset discards the current run's weights. The next Train starts again from random weights. Earlier runs stay on the Runs panel.

## Training text

On iPhone, Settings lets you train on your own text instead, with at least 200 characters. The set of characters the model knows is rebuilt from that text. You can switch back to Tiny Shakespeare.
