# Flying around

## Web keys

The web version runs in Chrome on a Mac.

- Click empty space in the scene to capture the mouse. Move the mouse to look around.
- **W A S D** move forward, left, back and right.
- **Q** moves down and **E** moves up.
- Hold **Shift** to move eight times faster.
- The mouse wheel changes your flying speed.
- Press **Esc** to release the mouse.

If you do not capture the mouse, you can still drag in the scene to look around.

## Selecting things

Click a part of the city to select it. The inspector then shows its settings. Glass towers and halls open when you click them, so you can see their insides.

## Viewpoints

Number keys 1 to 9 jump to viewpoints. The list is Overview, Input, one viewpoint per block, and Output. With the default 4 blocks that is 1 for Overview, 2 for Input, 3 to 6 for blocks 1 to 4, and 7 for Output. Opening a part adds a Focus viewpoint for it. The camera flies there smoothly.

## iPhone gestures

- Drag with one finger to orbit the camera around what you are looking at.
- Drag with two fingers to slide the view sideways and up or down.
- Pinch to move forward and back. Spreading your fingers moves you forward.
- Tap a part to select it.
- Double tap a part to fly to it and open it.

## Standing inside the model

On an iPhone the app opens with you standing in a hall inside the model, drawn over your room at life size. The phone is a window: turn around and you see what is behind you, walk and you move down the hall. Point the dot in the middle of the screen at anything and the caption says what it is.

**Next** and **Back** move you one stop at a time, in the order the text goes through:

- **Input**: turn around to see the text, one character per tile. Letters leave the wall one after another.
- **Look-up table**: the embedding table, one row per character. Each letter finds its row, lights it up and takes a copy.
- **Text as numbers**: the copied rows side by side, one column per letter. The other wall says where each letter sits.
- **Attention**, in every block: one square per head, showing which earlier letters each letter looks back at. Under the squares is the text itself. Point the dot at a letter and lines run back to the letters it looks at, one colour per head, thicker for harder. The letters after it are greyed out, because it is never allowed to see them. Pointing at a row of a square picks that letter too.
- **Neurons**, in every block: the MLP's activations on the left, what the block passes on to the right.
- **Scores**: a row for every character the model knows, with its logit.
- **Chances**: the same rows after softmax, as percentages. The **Safe / Daring** slider here is the temperature: it reshapes the chances without changing the scores, and writing uses it from the next letter on.
- **The pick**: the likeliest characters, and the one that was chosen.

**Learn** trains the model on Shakespeare while you watch. **Write** makes it write: each picked letter flies back to the text wall and goes through again. **Edit** leaves for the flying view, where the editing controls are, and **Walk inside** brings you back.

### Moving yourself

You can walk for real, or use the controls at the bottom of the screen. Drag the round stick to walk: up is the way you are facing. Hold a turn button to turn on the spot. The walls stop you.

**Reset**, at the top, has three choices. **Back to the start** returns you to the text wall. **Straighten the hall** lines the hall up with the way you are facing, at the stop nearest you. **Go to** takes you straight to any stop.

### Guided tour

**Tour** walks you through the whole model and explains it out loud. It tells you which way to turn and waits for you. You can pause, go back, skip ahead or mute it, and the words are on the screen too. Near the end it has the model write, so you can watch letters come out.

### Video glasses

Plug in video glasses such as VITURE and the hall moves to them, while the phone keeps the controls. The glasses don't tell the app where your head is, so the phone does the looking: turn it, or use the stick and turn buttons. Hold it however is comfortable, then tap **Reset** and **Straighten the hall** to make that level. If the glasses have a side-by-side 3D mode, turn it on and each eye gets its own picture.

A TV or monitor works the same way.

The model starts learning when you arrive, because an untrained model has nothing to show yet. The camera picture stays on your phone. It is not recorded or sent anywhere.
