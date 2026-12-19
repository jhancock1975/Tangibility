# Inference

Inference means using the model to write. Switch to the Inference view to do it.

## Prompt and temperature

The prompt is the text the model continues. A speaker name such as `ROMEO:` works well with Shakespeare. The model only knows characters that appear in its training text, so others in the prompt are ignored.

Temperature is a slider from 0.1 to 1.5. Before picking a character, the model's scores are divided by the temperature. Low temperature makes the likeliest character win nearly every time, so the text is safe and repetitive. High temperature gives unlikely characters a better chance, so the text is more varied and more often wrong. Around 0.8 is a good start.

If the model has not been trained, the text is noise. Train first.

## How generation works

The model writes one character at a time.

1. It reads the prompt, using at most the last context-length characters.
2. It scores every possible next character, and the output tower shows the best guesses.
3. It keeps only the 20 best-scoring characters, divides the scores by the temperature and turns them into probabilities.
4. It picks one at random according to those probabilities.
5. That character is added to the text, and the model starts again from step 1.

Because each character depends on the ones before it, the model's answer can only be as good as what it has already written.

## What you see while it generates

The new character is a light pulse. It enters at the plaza, runs down the canal through each block, and ends at the output tower. Attention heatmaps show which earlier characters it looked at. The generated text builds up in the Generate panel, with a character count. Stop ends generation early.

Generating uses the current run's weights. If you changed the model since the last run, generating first starts a new, untrained run.
