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

Built into the app to run the speech models.

## Cohere Transcribe 2 Nano

A speech model. The app downloads it at the first start; it is not part of this repository.

By Cohere, turned into Core ML by Fluid Inference. [Apache License 2.0](LICENSES/Apache-2.0.txt). <https://huggingface.co/FluidInference/cohere-transcribe-2.0-nano-coreml>

## Parakeet Ultra

The second speech model. The app downloads it at the first start too.

By Moondream, trained further from Parakeet TDT 0.6B v3 by NVIDIA, and turned into Core ML by Fluid Inference. [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). <https://huggingface.co/FluidInference/parakeet-ultra-coreml>

## Kokoro

Says answers aloud. The app downloads it once somebody has switched on "Listen for “Clear Dive”".

By hexgrad (<https://huggingface.co/hexgrad/Kokoro-82M>), turned into Core ML by Matt Mireles (<https://github.com/mattmireles/kokoro-coreml>) and Fluid Inference. [Apache License 2.0](LICENSES/Apache-2.0.txt). <https://huggingface.co/FluidInference/kokoro-82m-coreml>

## NeMo Text Processing

Turns "$60" and "9:30" into words before they are said. It is built into the app as part of FluidAudio.

By NVIDIA, carried over to Rust by Fluid Inference. [Apache License 2.0](LICENSES/Apache-2.0.txt). <https://github.com/FluidInference/text-processing-rs>

## turn-1-mini

Tells from the sound of a voice whether a sentence is over. It is part of this repository and of the app: `Sources/ClearDive/TurnJudge.mlmodelc`.

Copyright 2026 p99lab (<https://p99lab.com>). [Apache License 2.0](LICENSES/Apache-2.0.txt). <https://huggingface.co/p99lab/turn-1-mini>

Changed: rebuilt in Core ML from the published weights, with the sound's filters inside it, one answer for the last 8.3 seconds of sound, and most weights stored in 8 bits.

This product includes turn-1-mini, an end-of-turn detection model developed by p99lab. The model was trained in part on these recordings, under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). Their authors do not endorse p99lab, the model or this app.

- HarperValleyBank. C. Wu, M. Nafziger, A. Scodary, A. Maas, arXiv:2010.13929.
- LibriSpeech. V. Panayotov, G. Chen, D. Povey, S. Khudanpur, ICASSP 2015.
- AMI Meeting Corpus. J. Carletta et al., MLMI 2005.
- ICSI Meeting Corpus. A. Janin et al., ICASSP 2003.
- otoSpeech, full-duplex and task-oriented, by otoearth.

## Geist and Geist Mono

Copyright 2026 The Geist Project Authors. [SIL Open Font License 1.1](LICENSES/OFL-1.1.txt). <https://github.com/vercel/geist-font>

The typefaces of the notch, in `Fonts/`.
