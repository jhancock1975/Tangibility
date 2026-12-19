# Glossary

## Activation

The numbers a layer produces for the input it was given. The clouds in the city show activations.

## Attention

The way each character gathers information from earlier characters, weighted by how relevant they look.

## Batch

The group of text snippets the model learns from in one training step. The default batch is 16 snippets.

## Block

One repeated layer of the model, holding attention and an MLP.

## Context length

How many previous characters the model can see. Also called block size in nanoGPT, which is a different use of the word from a transformer block.

## Dead unit

A value in the MLP that is exactly zero for everything it sees, so it contributes nothing. Relu makes these more likely.

## Embedding

A learned vector that stands for a character or a position.

## Gradient

How much, and in which direction, a weight should change to reduce the loss. The inspector shows its size.

## Head

One independent attention pattern within an attention layer.

## Learning rate

How big each training update is. See [Training](training.md).

## Logits

The raw scores the model gives to each possible next character, before they are turned into probabilities.

## Loss

A number for how wrong the model's predictions are on the training text. Lower is better.

## Overfitting

When a model memorizes the training text instead of learning general patterns. Validation loss rises or stalls while loss keeps falling.

## Parameter

One learned number in the model. The count is shown in the top bar.

## Residual stream

The running vector for each character that every layer adds to. It is the canal in the city.

## Softmax

The step that turns raw scores into probabilities that add up to one.

## Temperature

A setting that makes generation more careful when low and more adventurous when high.

## Token

The unit the model reads and writes. Here a token is a single character.

## Validation loss

Loss measured on text held out from training, used to check that the model is learning general patterns.
