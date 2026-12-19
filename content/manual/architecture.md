# Editing the architecture

You edit the model in the Architecture view. Every edit changes the city straight away. You edit settings and structure. You cannot rewire the model freely.

## The outline and inspector

The Model panel shows the model as a tree: the embeddings, the blocks, the final LayerNorm and the output head. Open a block to see its parts. Select any part, either in the outline or by clicking it in the city, and the inspector shows what it does and the settings it has. Once a run exists, the inspector also shows live numbers: the size of its gradient, the average size of its output, and the share of its output that is exactly zero, which is the fraction of dead units.

Changing a setting never trains by itself. The next time you press Train, a changed model starts a new run.

## Model settings

These belong to the Transformer at the top of the tree.

### Width

Called `n_embd` in nanoGPT. It is the size of the vector that carries each character, from 16 to 512 in steps of 16. A wider model has more capacity, more parameters and slower training. The width must be divisible by every block's head count.

### Context length

Called `block_size`. It is how many previous characters the model sees, from 8 to 256 in steps of 8. Training and generation both look at no more than this many characters.

### Dropout

Randomly zeroes a fraction of values while training, from 0 to 0.5. It helps against overfitting and is off by default. Dropout is only applied during training, never when generating.

### Bias

Switches the learned offset on or off in linear layers and LayerNorms. Off gives slightly fewer parameters.

### Weight tying

Called `tie_weights`. When on, the output head shares the token embedding's weights, as GPT-2 does. The input lookup and the output scoring then use the same table. A glowing tube joins the two buildings in the city.

## Block settings

Each block has its own copy of these.

### LayerNorm placement

Called `norm`. Pre norm normalizes before attention and before the MLP, as GPT-2 and nanoGPT do. Post norm normalizes after each residual add, as the original Transformer did. Post norm often trains less smoothly in deeper models.

### Residual connections

Two switches, one for attention and one for the MLP. Each adds the layer's output to its input. Turn one off and the bypass channel in the city disappears. With both off, you get a warning that gradients struggle to reach earlier blocks, but the model still builds.

## Attention settings

### Heads

Called `n_head`, from 1 to 16. Each head computes its own attention pattern over a slice of the width. The head count must divide the width. Each head works on width divided by heads numbers, so many heads means each is narrow.

## MLP settings

### MLP size

Called `mult`, from 1 to 8. The hidden layer is this many times the width. The default is 4, as in GPT-2.

### Activation function

Called `fn`. Choose gelu, relu or silu. Gelu is what GPT-2 uses. Relu sets all negative values to zero, which can leave some units permanently dead. Silu is a smooth curve similar to gelu.

## LayerNorm settings

### LayerNorm switch

Each LayerNorm, including the final one, can be switched off. It then passes values through unchanged, and its gate in the city turns to glass. Models without LayerNorm usually train poorly, which you can check for yourself.

## Blocks

Use the block count control to set the number of blocks, from 1 to 12. New blocks copy the last block. Select a block to duplicate it, remove it or move it up or down. Blocks are renumbered after each change, so Block 1 is always the first. You cannot remove the last block, and you cannot go past 12.

## Validation messages

An edit that would break the model is refused and a message says why. These are the ones you may meet.

- A message that heads do not divide the width, such as 3 heads and width 128, means you need a head count that divides the width. Change either one.
- A value outside its range, such as a width of 520, is refused. The message gives the allowed range and step.
- At least one block is required, and at most 12.
- With both residuals off, the model builds but you see a warning.

## Comparing runs

Every time you train after changing the model, a new run starts and the old run is kept. The Runs panel lists them with parameter count, steps, last training loss, best validation loss and a list of what changed from the first run. Charts overlay the loss curves so you can see which edit helped. The first run is the baseline. Runs use the same random seed, so differences come from the architecture, not from luck. Remove a run with its delete button. Reset throws away the current run's weights but keeps its record.

## Saving and loading a spec

Export saves the model description as a JSON file. Import loads one. A spec holds the architecture only, so it does not include learned weights. An imported file that is not valid is refused with a message.
