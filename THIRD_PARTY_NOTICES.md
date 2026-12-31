# Third-party code

Clear Dive is MIT licensed. Some of its files are adapted from the projects below. Each of those files says so in its first lines, with what was changed.

## Reactor Cookbook, BlueDiver example

Copyright 2026 Reactor Technologies, Inc. [Apache License 2.0](LICENSES/Apache-2.0.txt). <https://github.com/reactor-team/reactor-cookbook>

- `Sources/ClearDive/Permissions.swift`: the check of permissions in a child process.

## FlashCUA

Copyright 2026 FlashCUA contributors. [Apache License 2.0](LICENSES/Apache-2.0.txt). <https://github.com/Pranjal2041/FlashCUA>

- `Sources/ClearDive/Hands.swift`: how fast events can be posted, how modifiers are held, and typing in pieces.

# What the app uses

## FluidAudio

Copyright Fluid Inference. [Apache License 2.0](LICENSES/Apache-2.0.txt). <https://github.com/FluidInference/FluidAudio>

Built into the app to run the speech model.

## Parakeet Unified EN 0.6B

The speech model. The app downloads it at the first start; it is not part of this repository.

- The model is by NVIDIA, under the [NVIDIA Open Model License](https://www.nvidia.com/en-us/agreements/enterprise-software/nvidia-open-model-license/). <https://huggingface.co/nvidia/parakeet-unified-en-0.6b>
- The Core ML version is by Fluid Inference, under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). <https://huggingface.co/FluidInference/parakeet-unified-en-0.6b-coreml>

## Geist and Geist Mono

Copyright 2026 The Geist Project Authors. [SIL Open Font License 1.1](LICENSES/OFL-1.1.txt). <https://github.com/vercel/geist-font>

The typefaces of the notch, in `Fonts/`.
