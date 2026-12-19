# Components

Each section describes one kind of part, what it does and where it is in nanoGPT's model.py. The names in code are in parentheses.

## Transformer

The whole model (class `GPT`). Characters go in. For every position it gives a score for each possible next character. It holds the width, the context length, dropout, bias and weight tying, and everything below.

## Token embedding

(`wte`) A table with one learned vector per character. Looking up a character gives the vector that starts its journey through the model. It is the building on the left of the plaza.

## Position embedding

(`wpe`) A table with one learned vector per position, up to the context length. It is added to the token vector so the model knows where each character sits. Without it, attention could not tell the order of characters. It is the building on the right.

## Block

(class `Block`, in the list `h`) One layer of the model. In pre norm form, the block does:

- `x = x + attn(ln_1(x))`
- `x = x + mlp(ln_2(x))`

Attention lets characters share information. The MLP lets each character process what it gathered. Stacking blocks lets the model build up more complex patterns.

## LayerNorm

(`ln_1`, `ln_2`, and the final `ln_f`) For each character's vector, subtracts the mean, divides by the standard deviation, then applies a learned scale and, if bias is on, a learned shift. It keeps values in a steady range. Each block has two, and one more sits after the last block.

## Self-attention

(class `CausalSelfAttention`) Each character produces a query, a key and a value. A character compares its query with the keys of itself and earlier characters, turns the matches into weights that sum to one, and takes a weighted mix of the values. The mask that stops a character seeing later ones is why it is called causal. The result goes through an output projection.

## Attention heads

The attention layer splits its work into several heads, each with its own pattern. The width is divided evenly among them, so the head count must divide the width. In the city each head is a crystal tower with a heatmap of its weights. The outputs of the heads are joined back together before the output projection.

## MLP

(class `MLP`) Two linear layers with an activation between. The first widens each vector to the multiplier times the width (`c_fc`), the activation bends it, and the second shrinks it back (`c_proj`). It works on each character separately.

## Linear layer

(`nn.Linear`: `c_attn`, `c_proj`, `c_fc`, `lm_head`) Multiplies a vector by a learned weight matrix, and adds a learned offset if bias is on. In attention, `c_attn` makes the queries, keys and values together. The output head `lm_head` turns the final vector into one score per character, and shares its weights with the token embedding if tying is on.

## Activation function

(`nn.GELU` in nanoGPT) A fixed curve applied to each value between the MLP's two layers. Without it, two linear layers would be equal to one. You can choose gelu, relu or silu. See [Editing the architecture](architecture.md) for the differences.
