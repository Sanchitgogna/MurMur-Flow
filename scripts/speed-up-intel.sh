#!/bin/bash
# Replaces the Intel half of a whisper.framework with one built for AVX2.
#
# The published framework is compiled for the oldest Intel processors, which makes it about six times
# slower than it needs to be. Every Intel Mac that runs macOS 14 has AVX2, FMA, F16C and BMI2.
#
#   scripts/speed-up-intel.sh path/to/whisper.framework
set -euo pipefail

framework="$(cd "$1" && pwd)"
cd "$(dirname "$0")/.."

# The same release Package.swift uses.
tag=v1.9.2
commit=306c88f4d1286aec1bf96e544632897886af5501

if ! command -v cmake >/dev/null; then
    echo "warning: cmake is not installed, so transcription on Intel will be about 6 times slower."
    echo "         Install it with: brew install cmake"
    exit 0
fi

work=.build/whisper-intel
source="$work/source"
if [[ "$(git -C "$source" rev-parse HEAD 2>/dev/null)" != "$commit" ]]; then
    rm -rf "$source"
    git -c advice.detachedHead=false clone --quiet --depth 1 --branch "$tag" https://github.com/ggml-org/whisper.cpp "$source"
    [[ "$(git -C "$source" rev-parse HEAD)" == "$commit" ]] || { echo "error: $tag is not the expected commit"; exit 1; }
fi

cmake -S "$source" -B "$work/build" -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_OSX_ARCHITECTURES=x86_64 -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0 -DBUILD_SHARED_LIBS=OFF \
    -DGGML_NATIVE=OFF -DGGML_AVX2=ON -DGGML_FMA=ON -DGGML_F16C=ON -DGGML_BMI2=ON \
    -DGGML_METAL=OFF -DGGML_OPENMP=OFF \
    -DWHISPER_BUILD_EXAMPLES=OFF -DWHISPER_BUILD_TESTS=OFF -DWHISPER_BUILD_SERVER=OFF >/dev/null
cmake --build "$work/build" --config Release -j "$(sysctl -n hw.ncpu)" >/dev/null

libraries=()
while IFS= read -r library; do libraries+=("-Wl,-force_load,$library"); done \
    < <(find "$work/build" -name '*.a')
xcrun clang++ -dynamiclib -arch x86_64 -mmacosx-version-min=14.0 -isysroot "$(xcrun --show-sdk-path)" \
    "${libraries[@]}" -framework Foundation -framework Accelerate \
    -install_name @rpath/whisper.framework/Versions/Current/whisper -o "$work/intel"

binary="$framework/Versions/A/whisper"
if lipo "$binary" -verify_arch arm64; then
    lipo "$binary" -thin arm64 -output "$work/apple"
    lipo -create "$work/apple" "$work/intel" -output "$binary"
else
    cp "$work/intel" "$binary"
fi
echo "Rebuilt the Intel half of whisper.framework with AVX2"
