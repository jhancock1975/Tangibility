# The city

The city maps the model onto buildings. The model's flow runs along the canal from the plaza to the output tower, so the order of the forward pass in model.py is the order you meet things as you fly away from the plaza.

## The plaza

Input characters appear as glowing tiles on the plaza, each labelled with its character. The newest generated character glows brighter. Next to the plaza stand two buildings, the token embedding on the left and the position embedding on the right. Their size follows the model width and the context length. A cloud above each shows the vectors it produced.

## The residual canal

The glowing channel along the middle is the residual stream, the running state of each character as it moves through the model. In model.py it is the variable `x` that each block updates with `x = x + attn(...)` and `x = x + mlp(...)`. Each layer adds to the canal, which is why it is drawn as one channel with side streams that rejoin it. A small glowing cube on the canal marks each add. If you turn a residual off, its bypass channel disappears.

## Blocks

Each block is a marble district with a label, such as Block 1 and its norm placement. Open a block to see a glass hull with a short explanation. Inside, attention is on the left and the MLP on the right.

## Attention towers

Each attention head is a crystal tower, in a row beside the attention layer. A heatmap in front of each shows what that head is doing. The Q K V projection and the output projection are glass slabs before and after the towers.

## MLP halls

The MLP is a marble hall on the right. Open it to see three parts: the expand layer, the activation and the project-back layer. The activation is drawn as crystal, the linear layers as glass. The hall's height follows the hidden size, which is the MLP multiplier times the width.

## Gates

A LayerNorm is a gate across the canal or across its side stream. If LayerNorm is switched off, the gate turns to clear glass. With pre norm, the gates sit on the side streams before attention and the MLP. With post norm, they sit on the canal after each add.

## Glowing clouds

Clouds show activation values from the real model. Each point is one value. Gold points are positive and indigo points are negative. Bigger and brighter means a larger absolute value. Clouds are on the embeddings, the attention projections, each MLP layer and above each block for its output. Clouds only appear after the model has run at least once. Devices that are short of power may draw fewer points.

## Heatmaps

A heatmap shows one head's attention. Rows are the characters doing the looking and columns are the characters being looked at. Brighter means more attention. The upper right is empty, because a character cannot look at later ones.

## Light pulses

A pulse is a character travelling through the model, along the canal and through the side streets. In inference you can follow the newest character from the plaza to the output tower.

## The output tower

At the far end, the final LayerNorm gate leads to the output head, a tall tower with a crystal cap. Next to it, glowing bars show the model's top five guesses for the next character, with the probability of the best one. If weights are tied, a thin glowing tube runs from the token embedding to the output head.

## Labels

Text floats above the main parts. Minor labels, such as head numbers, can be dropped on slower devices.
