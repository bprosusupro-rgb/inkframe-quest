Inkframe Offline 0.3.0 is a signed ARM64 APK for Meta Quest 3S. Once the checkpoint is copied to the headset, generation runs on the Quest CPU with Wi‑Fi off.

- Redesigned Godot studio with dedicated Prompt, Checkpoint, and LoRA panels, an animated canvas, and gallery transitions.
- Import and stack local SDXL LoRAs in safetensors format. Each adapter has an enable toggle and its own saved strength.
- Draft, Illustration, and Detail presets, plus manual sampler, scheduler, CFG, seed, and resolution.

Use `adb install -r Inkframe-Offline-Quest.apk` to update an existing Inkframe Offline installation. Read the repository setup guide for first-time installation, model selection, and USB transfer. Checkpoint and LoRA weights are separate.

The APK signature and offline manifest were verified. On Linux, Illustrious XL v2.0 generated images with and without a safetensors LoRA, and the same-seed outputs differed. Installation and performance on a physical Quest 3S remain unverified.
