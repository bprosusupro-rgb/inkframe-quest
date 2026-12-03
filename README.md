# Inkframe for Meta Quest

Inkframe is a Godot Android app for generating SDXL illustrations on a Quest 3S. The app runs stable-diffusion.cpp directly on the headset's ARM64 CPU. After installation and checkpoint setup, prompts and images stay on the headset. Generation requires no server, router port forwarding, account, or internet connection.

## Install

1. Download the signed `Inkframe-Offline-Quest.apk` from the Releases page.
2. With Developer Mode enabled on your Quest, connect it to your computer over USB and accept the USB debugging prompt. Run `adb install Inkframe-Offline-Quest.apk`.
3. Open **Inkframe Offline** from **Unknown Sources** once so it can create its model folders.

## Load a model

Use an all-in-one **SDXL GGUF checkpoint** built for stable-diffusion.cpp. The checkpoint must contain the UNet, both text encoders, and the VAE. Model weights are a separate download. For Illustrious-style results, you can start with the [Illustrious XL v2.0 Q4_K_S GGUF](https://huggingface.co/off-grid-ai/illustrious-xl-v2.0-GGUF/blob/main/illustrious-xl-v2.0-Q4_K_S.gguf), about 2.8 GB. A ComfyUI GGUF that contains only the UNet is incomplete for this app.

Use **Import GGUF** if your headset opens a file picker. Some Quest system versions may lack a compatible file picker. You can also copy the model over USB during setup.

```sh
adb push illustrious-xl-v2.0-Q4_K_S.gguf /sdcard/Android/data/app.inkframe.offline/files/models/
```

To convert an all-in-one SDXL safetensors checkpoint on your computer, use the stable-diffusion.cpp command-line program.

```sh
sd-cli -M convert -m Illustrious.safetensors -o Illustrious-Q4_0.gguf --type q4_0
```

After copying, tap **Scan for models**, choose the checkpoint, enter a prompt, and tap **Generate image**. Start at 384 × 384 with 12 steps. Higher resolutions and larger checkpoints use more memory. CPU generation may take several minutes or longer, and Quest firmware and running apps affect available RAM. PNG outputs are saved in Inkframe's own gallery.

## Build from source

This project uses Godot 4.7.2, Android NDK r27c, CMake 3.24 or newer, Ninja, and Python 3 for the C++ binding generator. The following commands build the ARM64 extension from pinned dependencies. Set `ANDROID_NDK_HOME` to the root of the installed NDK.

```sh
mkdir -p build
git clone https://github.com/godotengine/godot-cpp.git build/godot-cpp
git -C build/godot-cpp checkout e83fd0904c13356ed1d4c3d09f8bb9132bdc6b77
git clone https://github.com/leejet/stable-diffusion.cpp.git build/stable-diffusion.cpp
git -C build/stable-diffusion.cpp checkout 95bb623c301d6d7ececcc70c474bec8958afe36f
git -C build/stable-diffusion.cpp submodule update --init ggml
git -C build/stable-diffusion.cpp apply "$PWD/native/disable-android-ffmpeg.patch"

cmake -S native -B build/android -G Ninja -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_TOOLCHAIN_FILE="$ANDROID_NDK_HOME/build/cmake/android.toolchain.cmake" \
  -DANDROID_ABI=arm64-v8a -DANDROID_PLATFORM=android-24 -DANDROID_STL=c++_static \
  -DGODOT_CPP_DIR="$PWD/build/godot-cpp" -DSD_CPP_DIR="$PWD/build/stable-diffusion.cpp"
cmake --build build/android --target inkframe --parallel
mkdir -p bin
cp build/android/libinkframe.so bin/libinkframe.so
```

In Godot, install the matching Android export templates, configure the Java and Android SDK paths, and select your signing keystore in the **Quest** export preset. Export the release APK with that preset.

Third-party notices are in [notices](notices).
