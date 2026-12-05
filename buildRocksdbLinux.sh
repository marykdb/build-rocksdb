#!/usr/bin/env bash

set -euo pipefail

ARCH=""
for arg in "$@"; do
  case $arg in
    --arch=*)
      ARCH="${arg#*=}"
      ;;
    *)
      echo "Unknown option: $arg" >&2
      exit 1
      ;;
  esac
done

if [[ -z "$ARCH" ]]; then
  echo "Usage: $0 --arch=<arm64|x86_64>" >&2
  exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"
REPO_ROOT="$SCRIPT_DIR"

# shellcheck source=./build-rocksdb-common.sh
source "${REPO_ROOT}/build-rocksdb-common.sh"

HOST_OS="$(uname -s)"
if [[ "$HOST_OS" != "Linux" ]]; then
  echo "Error: buildRocksdbLinux.sh must run on a Linux host." >&2
  exit 1
fi
BUILD_SUBDIR=""
# Enable the codecs built and shipped by buildDependencies.sh. CMake's codec
# options default OFF, so library presence alone does not enable engine support.
EXTRA_C_FLAGS="-fPIC -I${REPO_ROOT}/build/include -DZLIB -DBZIP2 -DSNAPPY -DLZ4 -DZSTD"
CMAKE_SYSTEM_PROCESSOR=""

case "$ARCH" in
  arm64)
    BUILD_SUBDIR="linux_arm64"
    # Keep the archive independent of a newer compiler's outlined atomic runtime.
    EXTRA_C_FLAGS+=" -march=armv8-a -mno-outline-atomics"
    CMAKE_SYSTEM_PROCESSOR="aarch64"
    ;;
  x86_64)
    BUILD_SUBDIR="linux_x86_64"
    EXTRA_C_FLAGS+=" -m64"
    CMAKE_SYSTEM_PROCESSOR="x86_64"
    ;;
  *)
    echo "Unsupported architecture: $ARCH" >&2
    exit 1
    ;;
esac

build_common::setup_linux_toolchain "$ARCH"

BUILD_DIR="${REPO_ROOT}/build/lib/${BUILD_SUBDIR}"
EXTRA_C_FLAGS+=" -I${BUILD_DIR}/include"

if build_common::check_existing_artifacts "$BUILD_DIR"; then
  exit 0
fi

mkdir -p "$BUILD_DIR"

NUM_CORES="$(build_common::default_parallel_jobs)"
if [[ -n "${ROCKSDB_MAKE_JOBS:-}" ]]; then
  NUM_CORES="${ROCKSDB_MAKE_JOBS}"
elif [[ "$ARCH" == "arm64" && "$NUM_CORES" -gt 2 ]]; then
  NUM_CORES=2
fi

cmake_args=(-DCMAKE_SYSTEM_NAME=Linux)
if [[ -n "$CMAKE_SYSTEM_PROCESSOR" ]]; then
  cmake_args+=(-DCMAKE_SYSTEM_PROCESSOR="${CMAKE_SYSTEM_PROCESSOR}")
fi

cmake_args+=(
  -DCMAKE_C_COMPILER="${CC}"
  -DCMAKE_CXX_COMPILER="${CXX}"
  -DCMAKE_AR="${AR}"
  -DCMAKE_RANLIB="${RANLIB}"
)

EXTRA_CXX_FLAGS="$EXTRA_C_FLAGS"

build_common::cmake_configure \
  "$REPO_ROOT" \
  "$BUILD_DIR" \
  "$EXTRA_C_FLAGS" \
  "$EXTRA_CXX_FLAGS" \
  "${cmake_args[@]}"

build_common::run_cmake_build "$BUILD_DIR" "$NUM_CORES"
