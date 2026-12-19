# Tangibility manual

## What this is

Tangibility lets you see how a small language model works. The model is a GPT in the style of Andrej Karpathy's nanoGPT, written in Swift. It reads and writes one character at a time, and it trains on Tiny Shakespeare right on your device. Nothing is sent anywhere.

The model is drawn as a 3D city that you fly through. Every number in the city comes from the real model while it runs. Nothing is faked.

## How the pages fit together

- [Getting started](getting-started.md) takes you from opening the app to your first training run.
- [Flying around](flying.md) covers the keys and gestures for moving the camera.
- [The city](the-city.md) explains what every building, light and cloud means.
- [Editing the architecture](architecture.md) lists every setting you can change and what it does.
- [Training](training.md) explains loss, the learning rate and what the scene shows while the model learns.
- [Inference](inference.md) explains how the model writes text.
- [Components](components.md) describes each part of the model and where it lives in nanoGPT's model.py.
- [Easy mode and demos](easy-mode-and-demos.md) covers the tooltips and the narrated walk-throughs.
- [Glossary](glossary.md) defines the terms.

If you are new, read Getting started, then play the Tour demo.
