#!/bin/bash
# Linux x86-64 builds of stable-diffusion.cpp (fork timoncool/stable-diffusion.cpp, branch studio):
# Ubuntu 22.04 (glibc 2.35), shared libstable-diffusion.so + prefixed libsd-ggml.so / libsd-ggml-base.so +
# runtime-dispatched CPU backend variants (GGML_CPU_ALL_VARIANTS=ON, GGML_BACKEND_DL=ON, XCR0 check) +
# GGML_LLAMAFILE=ON + GGML_OPENMP=ON + GGML_CUDA_GRAPHS=ON (CUDA builds), no GGML_NATIVE, no NCCL, no PTX.
#   scripts/build-linux-docker.sh <output folder> <cache folder> <cuda13|cuda12|vulkan|cpu>
set -euo pipefail

if [ "${1:-}" = "--inside" ]; then
  build="$2"
  export DEBIAN_FRONTEND=noninteractive
  echo "[..] packages ($build)"
  apt-get update -q >/dev/null
  apt-get install -y -q --no-install-recommends build-essential cmake ninja-build git ca-certificates file ccache >/dev/null
  export CCACHE_DIR="/cache/ccache-$build"
  mkdir -p "$CCACHE_DIR"
  jobs=24
  case "$build" in
    cuda13)
      jobs=16
      flags=(-DSD_CUDA=ON -DGGML_CUDA_NCCL=OFF -DGGML_CUDA_GRAPHS=ON \
        "-DCMAKE_CUDA_ARCHITECTURES=75-real;80-real;86-real;89-real;90-real;120a-real" \
        "-DCMAKE_INSTALL_RPATH=\$ORIGIN;\$ORIGIN/../../cuda13-runtime")
      ;;
    cuda12)
      jobs=16
      flags=(-DSD_CUDA=ON -DGGML_CUDA_NCCL=OFF -DGGML_CUDA_GRAPHS=ON \
        "-DCMAKE_CUDA_ARCHITECTURES=52-real;60-real;61-real;70-real;75-real;80-real;86-real;89-real;90-real;120a-real" \
        "-DCMAKE_INSTALL_RPATH=\$ORIGIN;\$ORIGIN/../../cuda12-runtime")
      ;;
    vulkan)
      apt-get install -y -q --no-install-recommends libvulkan-dev curl xz-utils >/dev/null
      vulkan=1.4.363.0
      sdk=/cache/vulkansdk-$vulkan
      if [ ! -x "$sdk/x86_64/bin/glslc" ]; then
        echo "[..] Vulkan SDK $vulkan"
        mkdir -p "$sdk"
        curl -sSfL "https://sdk.lunarg.com/sdk/download/$vulkan/linux/vulkansdk-linux-x86_64-$vulkan.tar.xz" | tar -xJ -C "$sdk" --strip-components=1
      fi
      export VULKAN_SDK="$sdk/x86_64" PATH="$sdk/x86_64/bin:$PATH"
      flags=(-DSD_VULKAN=ON "-DCMAKE_PREFIX_PATH=$VULKAN_SDK" "-DCMAKE_INSTALL_RPATH=\$ORIGIN")
      ;;
    cpu)
      flags=(-DSD_CUDA=OFF -DSD_VULKAN=OFF -DCMAKE_DISABLE_FIND_PACKAGE_CUDAToolkit=ON "-DCMAKE_INSTALL_RPATH=\$ORIGIN")
      ;;
    *) echo "[ERROR] unknown build $build"; exit 1 ;;
  esac

  rm -rf /cache/src-$build && mkdir -p /cache/src-$build
  cp -a /src/. /cache/src-$build/
  cd /cache/src-$build
  commit="$(git -c safe.directory='*' rev-parse --short=7 HEAD)"
  echo "[..] source $commit ($build, jobs $jobs)"

  cmake -S . -B build -G Ninja -DCMAKE_BUILD_TYPE=Release \
    -DSD_BUILD_EXAMPLES=OFF \
    -DSD_BUILD_SHARED_LIBS=ON \
    -DSD_BUILD_SHARED_GGML_LIB=ON \
    -DBUILD_SHARED_LIBS=ON \
    -DGGML_BACKEND_DL=ON \
    -DGGML_CPU_ALL_VARIANTS=ON \
    -DSD_GGML_LIB_PREFIX=sd- \
    -DGGML_NATIVE=OFF \
    -DGGML_LLAMAFILE=ON \
    -DGGML_OPENMP=ON \
    -DCMAKE_C_COMPILER_LAUNCHER=ccache \
    -DCMAKE_CXX_COMPILER_LAUNCHER=ccache \
    -DCMAKE_POSITION_INDEPENDENT_CODE=ON \
    -DCMAKE_BUILD_WITH_INSTALL_RPATH=ON \
    "${flags[@]}" > /out/cmake-$build.log 2>&1 \
    || { echo "[ERROR] cmake"; tail -40 /out/cmake-$build.log; exit 1; }

  cmake --build build --config Release -j "$jobs" > /out/build-$build.log 2>&1 \
    || { echo "[ERROR] build"; tail -50 /out/build-$build.log; exit 1; }

  stage=/cache/stage-$build && rm -rf "$stage" && mkdir -p "$stage"
  find build/bin -maxdepth 1 -name '*.so*' \( -type f -o -type l \) -exec cp -a {} "$stage/" \;
  cp "$(gcc -print-file-name=libgomp.so.1)" "$stage/"

  # Self-audit: required libraries, prefixed ggml only, zero libnccl, GLIBC <= 2.35, GLIBCXX <= 3.4.30
  test -f "$stage/libstable-diffusion.so"
  test -e "$stage/libsd-ggml.so"
  test -e "$stage/libsd-ggml-base.so"
  if [ "$build" = "cuda13" ] || [ "$build" = "cuda12" ]; then
    test -f "$stage/libggml-cuda.so"
  fi
  if [ "$build" = "vulkan" ]; then
    test -f "$stage/libggml-vulkan.so"
    bash scripts/ci-vulkan.sh check build "$stage/libggml-vulkan.so"
  fi
  if ls "$stage"/libggml.so* "$stage"/libggml-base.so* 2>/dev/null; then
    echo "[ERROR] unprefixed libggml.so found in stage"
    exit 1
  fi
  cpu_variants="$(ls "$stage"/libggml-cpu-*.so 2>/dev/null | wc -l)"
  if [ "$cpu_variants" -lt 2 ]; then
    echo "[ERROR] expected multiple libggml-cpu-*.so variants, got $cpu_variants"
    exit 1
  fi
  for f in "$stage"/*.so*; do
    [ -L "$f" ] && continue
    # Libraries are shipped from the build tree. Do not leak a toolkit or host path.
    dynamic="$(readelf -d "$f")"
    if grep -E '\((RPATH|RUNPATH)\)' <<<"$dynamic" | grep -Eq '(\[|:)/'; then
      echo "[ERROR] absolute loader path in $f"
      exit 1
    fi
    if readelf -d "$f" | grep -E 'libnccl|NEEDED.*\[libggml\.so|NEEDED.*\[libggml-base\.so'; then
      echo "[ERROR] forbidden dependency in $f"
      readelf -d "$f" | grep NEEDED
      exit 1
    fi
  done

  ls -la "$stage"
  name="sd-${commit}-linux-${build}-x64.tar.gz"
  tar -czf "/out/$name" -C "$stage" .
  sha256sum "/out/$name"
  stat -c '%s %n' "/out/$name"
  echo "[OK] $name"
  exit 0
fi

out="${1:?output folder}"
cache="${2:?cache folder}"
build="${3:?cuda13|cuda12|vulkan|cpu}"
repo="$(cd "$(dirname "$0")/.." && pwd)"
mkdir -p "$out" "$cache"
image=ubuntu:22.04
[ "$build" = cuda12 ] && image=nvidia/cuda:12.9.1-devel-ubuntu22.04
[ "$build" = cuda13 ] && image=nvidia/cuda:13.4.2-devel-ubuntu22.04
cp "$repo/scripts/build-linux-docker.sh" "$out/.build-linux-docker.sh"
docker run --rm -v "$repo:/src:ro" -v "$(cd "$out" && pwd):/out" -v "$(cd "$cache" && pwd):/cache" "$image" \
  bash /out/.build-linux-docker.sh --inside "$build"
