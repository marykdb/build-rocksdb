#!/usr/bin/env bash

#
# buildDependencies.sh
#
# This script downloads, verifies, and builds static libraries
# for zlib, bzip2, zstd, snappy, and lz4 into a specified output directory.
#
# Usage:
#   chmod +x buildDependencies.sh
#   ./buildDependencies.sh [--extra-cflags "FLAGS"] [--extra-cmakeflags "FLAGS"] [--output-dir "/path/to/dir"]
#
# Options:
#   --extra-cflags       Additional CFLAGS to pass to the compiler.
#   --extra-cmakeflags   Additional CFLAGS to pass to the compiler.
#   --output-dir         Directory where libz.a, libbz2.a, libzstd.a, libsnappy.a, and liblz4.a will be placed.
#                        Defaults to the current directory.
#   -h, --help           Display this help message.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"


# shellcheck source=./build-rocksdb-common.sh
source "${SCRIPT_DIR}/build-rocksdb-common.sh"

if [[ -n "${LLVM_MINGW_ROOT:-}" ]]; then
  build_common::prepend_unique_path PATH "${LLVM_MINGW_ROOT}/bin"
fi

# shellcheck source=./scripts/android-ndk.sh
source "${SCRIPT_DIR}/scripts/android-ndk.sh"

# ---------------------------------------------------------
# Default Values
# ---------------------------------------------------------
BUILD_ROOT="${SCRIPT_DIR}/build"
DOWNLOAD_DIR="${BUILD_ROOT}/dependencies"
TOOLCHAIN_FILE=null

# iOS Toolchain
IOS_TOOLCHAIN_URL="https://github.com/leetal/ios-cmake/archive/refs/tags/4.5.0.tar.gz"
IOS_TOOLCHAIN_ARCHIVE="${DOWNLOAD_DIR}/ios-cmake-4.5.0.tar.gz"
IOS_TOOLCHAIN_DIR="${DOWNLOAD_DIR}/ios-toolchain"
IOS_TOOLCHAIN_SHA256="c7f28f14ef4060a93151dbe9ae5591022550be9593afdc30deb0952241df6c03"

# zlib
DEFAULT_ZLIB_VER="1.4"
DEFAULT_ZLIB_SHA256="02dd159783677a749c04adbdd02b55b8a2bcc7e054f51b76b549199a916ad584"
DEFAULT_ZLIB_DOWNLOAD_BASE="https://github.com/madler/zlib/releases/download/v${DEFAULT_ZLIB_VER}"

# bzip2
DEFAULT_BZIP2_VER="1.0.8"
DEFAULT_BZIP2_SHA256="ab5a03176ee106d3f0fa90e381da478ddae405918153cca248e682cd0c4a2269"
DEFAULT_BZIP2_DOWNLOAD_BASE="https://sourceware.org/pub/bzip2"

# zstd
DEFAULT_ZSTD_VER="1.6.0"
DEFAULT_ZSTD_SHA256="2ba599ae2a257976278e7e71e998433a387bfd18aa7b78678229fd5d84f5e9b8"
DEFAULT_ZSTD_DOWNLOAD_BASE="https://github.com/meta/zstd/releases/download/v${DEFAULT_ZSTD_VER}"

# snappy
DEFAULT_SNAPPY_VER="1.3.1"
DEFAULT_SNAPPY_SHA256="893f708a0bf4b5529d555ffcee390e940e932fcf90261f682604475a76cd0247"
DEFAULT_SNAPPY_DOWNLOAD_BASE="https://github.com/google/snappy/archive"

# lz4
DEFAULT_LZ4_VER="1.11.1"
DEFAULT_LZ4_SHA256="683fed08a844ad012196381e40badf80c0bbe4962959761416d41c9e67d77ec7"
DEFAULT_LZ4_DOWNLOAD_BASE="https://github.com/lz4/lz4/archive"


# Build Flags (can be overridden by environment variables)
ARCHFLAG="${ARCHFLAG:-}"
EXTRA_CMAKEFLAGS="${EXTRA_CMAKEFLAGS:-}"
EXTRA_CFLAGS="${EXTRA_CFLAGS:-}"
EXTRA_CXXFLAGS="${EXTRA_CXXFLAGS:-}"
EXTRA_LDFLAGS="${EXTRA_LDFLAGS:-}"
PLATFORM_CMAKE_FLAGS="${PLATFORM_CMAKE_FLAGS:-}"
SNAPPY_MAKE_TARGET="${SNAPPY_MAKE_TARGET:-}"
# CROSS_PREFIX is only set for mingw builds but is referenced unconditionally.
# Provide an empty default to avoid "unbound variable" errors under `set -u`.
CROSS_PREFIX="${CROSS_PREFIX:-}"

# ---------------------------------------------------------
# Minimal size defaults and strippers
# ---------------------------------------------------------
# Prefer size-optimised code and hidden visibility by default; can be overridden via OPT_CFLAGS env
OPT_CFLAGS="${OPT_CFLAGS:--Os -fPIC -fvisibility=hidden -DNDEBUG}"

# Detect a suitable strip tool for static archives (optional)
STRIP_BIN="${STRIP_BIN:-}"
if [[ -z "$STRIP_BIN" ]]; then
  if command -v "${CROSS_PREFIX}strip" >/dev/null 2>&1; then
    STRIP_BIN="${CROSS_PREFIX}strip"
  elif command -v llvm-strip >/dev/null 2>&1; then
    STRIP_BIN="llvm-strip"
  elif command -v strip >/dev/null 2>&1; then
    STRIP_BIN="strip"
  else
    STRIP_BIN=""
  fi
fi

strip_archive() {
  local archive="$1"
  # Stripping Android archives can leave an archive index that LLD cannot read.
  if is_mingw_build || [[ "${OUTPUT_DIR##*/}" == android_* ]]; then
    return 0
  fi
  if [[ -n "$STRIP_BIN" && -f "$archive" ]]; then
    "$STRIP_BIN" -S -x "$archive" || true
  fi
}

apply_android_toolchain_flags() {
  EXTRA_CFLAGS="${EXTRA_CFLAGS:+${EXTRA_CFLAGS} }${ANDROID_TOOLCHAIN_EXTRA_CFLAGS}"
  EXTRA_CXXFLAGS="${EXTRA_CXXFLAGS:+${EXTRA_CXXFLAGS} }${ANDROID_TOOLCHAIN_EXTRA_CXXFLAGS}"
  PLATFORM_CMAKE_FLAGS="${PLATFORM_CMAKE_FLAGS:+${PLATFORM_CMAKE_FLAGS} }${ANDROID_TOOLCHAIN_CMAKE_FLAGS}"
  if [[ -n "${ANDROID_TOOLCHAIN_CMAKE_TOOLCHAIN_FILE}" ]]; then
    TOOLCHAIN_FILE="${ANDROID_TOOLCHAIN_CMAKE_TOOLCHAIN_FILE}"
  fi
}

DEFAULT_OUTPUT_DIR="$(pwd)"

# ---------------------------------------------------------
# Function to Display Help
# ---------------------------------------------------------
usage() {
  cat <<EOF
Usage: $0 [OPTIONS]

Options:
  --extra-cflags "FLAGS"        Additional CFLAGS to pass to the compiler.
  --extra-cmakeflags "FLAGS"    Additional flags to pass to CMAKE.
  --output-dir "/path"          Directory where libz.a, libbz2.a, libzstd.a, libsnappy.a, and liblz4.a will be placed.
                                Defaults to the current directory.
  -h, --help                    Display this help message.

Example:
  ./buildDependencies.sh --extra-cflags "-O3 -march=native" --output-dir "./libs"
EOF
  exit 1
}

# ---------------------------------------------------------
# Parse Command-Line Arguments
# ---------------------------------------------------------
while [[ $# -gt 0 ]]; do
  case "$1" in
    --extra-cflags)
      EXTRA_CFLAGS="$2"
      EXTRA_CXXFLAGS="$2"
      shift 2
      ;;
    --extra-cmakeflags)
      EXTRA_CMAKEFLAGS="$2"
      shift 2
      ;;
    --output-dir)
      OUTPUT_DIR="$2"
      shift 2
      ;;
    -h|--help)
      usage
      ;;
    *)
      echo "Unknown option: $1"
      usage
      ;;
  esac
done

# Set OUTPUT_DIR to DEFAULT_OUTPUT_DIR if not provided
OUTPUT_DIR="${OUTPUT_DIR:-$DEFAULT_OUTPUT_DIR}"

mkdir -p "$OUTPUT_DIR"
OUTPUT_DIR="$(cd "$OUTPUT_DIR" && pwd)"
DEPENDENCY_INCLUDE_DIR="${OUTPUT_DIR}/include"

# watchOS arm64_32 keeps 32-bit pointers, which triggers abundant
# -Wshorten-64-to-32 diagnostics when warnings are treated as errors. Suppress
# them for this target until truncations can be audited individually.
if [[ "$OUTPUT_DIR" == *watchos_arm64_32* ]] || [[ "${EXTRA_CFLAGS}" == *arm64_32* ]] || [[ "${EXTRA_CXXFLAGS}" == *arm64_32* ]]; then
  arm64_32_warning_flag="-Wno-shorten-64-to-32"
  if [[ "${EXTRA_CFLAGS}" != *"${arm64_32_warning_flag}"* ]]; then
    EXTRA_CFLAGS="${EXTRA_CFLAGS:+${EXTRA_CFLAGS} }${arm64_32_warning_flag}"
  fi
  if [[ "${EXTRA_CXXFLAGS}" != *"${arm64_32_warning_flag}"* ]]; then
    EXTRA_CXXFLAGS="${EXTRA_CXXFLAGS:+${EXTRA_CXXFLAGS} }${arm64_32_warning_flag}"
  fi
fi

mkdir -p "$DOWNLOAD_DIR"
DOWNLOAD_DIR="$(cd "$DOWNLOAD_DIR" && pwd)"

mkdir -p "$DEPENDENCY_INCLUDE_DIR"
# ---------------------------------------------------------
# Toolchain configuration based on the requested output
# ---------------------------------------------------------
set +u
if [[ "$OUTPUT_DIR" == *linux_x86_64* ]]; then
  build_common::setup_linux_toolchain x86_64
  EXTRA_CFLAGS="${EXTRA_CFLAGS:+${EXTRA_CFLAGS} }-m64"
  EXTRA_CXXFLAGS="${EXTRA_CXXFLAGS:+${EXTRA_CXXFLAGS} }-m64"
elif [[ "$OUTPUT_DIR" == *linux_arm64* ]]; then
  build_common::setup_linux_toolchain arm64
  EXTRA_CFLAGS="${EXTRA_CFLAGS:+${EXTRA_CFLAGS} }-march=armv8-a -mno-outline-atomics"
  EXTRA_CXXFLAGS="${EXTRA_CXXFLAGS:+${EXTRA_CXXFLAGS} }-march=armv8-a -mno-outline-atomics"
elif [[ "$OUTPUT_DIR" == *android_arm32* ]]; then
  if ! setup_android_ndk_toolchain "android_arm32"; then
    echo "❌ Failed to configure Android NDK toolchain for arm32" >&2
    exit 1
  fi
  apply_android_toolchain_flags
elif [[ "$OUTPUT_DIR" == *android_arm64* ]]; then
  if ! setup_android_ndk_toolchain "android_arm64"; then
    echo "❌ Failed to configure Android NDK toolchain for arm64" >&2
    exit 1
  fi
  apply_android_toolchain_flags
  build_common::append_unique_flag EXTRA_CFLAGS "-mno-outline-atomics"
  build_common::append_unique_flag EXTRA_CXXFLAGS "-mno-outline-atomics"
elif [[ "$OUTPUT_DIR" == *android_x86* ]]; then
  if ! setup_android_ndk_toolchain "android_x86"; then
    echo "❌ Failed to configure Android NDK toolchain for x86" >&2
    exit 1
  fi
  apply_android_toolchain_flags
elif [[ "$OUTPUT_DIR" == *android_x64* ]]; then
  if ! setup_android_ndk_toolchain "android_x64"; then
    echo "❌ Failed to configure Android NDK toolchain for x86_64" >&2
    exit 1
  fi
  apply_android_toolchain_flags
elif [[ "$OUTPUT_DIR" == *macos_x86_64* ]]; then
  export CC="clang"
  export CXX="clang++"
  export MACOSX_DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-11.0}"
elif [[ "$OUTPUT_DIR" == *macos_arm64* ]]; then
  export CC="clang"
  export CXX="clang++"
  export MACOSX_DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-11.0}"
elif [[ "$OUTPUT_DIR" == *mingw_x86_64* ]]; then
  build_common::require_mingw_bash
  TOOLCHAIN_TRIPLE="x86_64-w64-mingw32"
  if command -v "${TOOLCHAIN_TRIPLE}-clang" >/dev/null 2>&1; then
    export CC="${TOOLCHAIN_TRIPLE}-clang"
    if command -v "${TOOLCHAIN_TRIPLE}-clang++" >/dev/null 2>&1; then
      export CXX="${TOOLCHAIN_TRIPLE}-clang++"
    else
      export CXX="${TOOLCHAIN_TRIPLE}-clang"
    fi
  elif command -v "${TOOLCHAIN_TRIPLE}-gcc" >/dev/null 2>&1; then
    export CC="${TOOLCHAIN_TRIPLE}-gcc"
    export CXX="${TOOLCHAIN_TRIPLE}-g++"
  else
    echo "❌ Missing Windows x86_64 MinGW cross compiler (${TOOLCHAIN_TRIPLE}-gcc or ${TOOLCHAIN_TRIPLE}-clang)." >&2
    echo "   Install an x86_64 MinGW toolchain or expose it via LLVM_MINGW_ROOT." >&2
    exit 1
  fi

  build_common::ensure_mingw_environment "${TOOLCHAIN_TRIPLE}" "${CC:-}"
  export MINGW_TRIPLE="${TOOLCHAIN_TRIPLE}"

  local_mingw_uses_clang=0
  if build_common::compiler_is_clang "${CC:-}"; then
    local_mingw_uses_clang=1
  elif build_common::compiler_is_clang "${CXX:-}"; then
    local_mingw_uses_clang=1
  fi
  build_common::guard_mingw_gcc_runtime_compatibility "${TOOLCHAIN_TRIPLE}" "${CXX:-${CC:-}}"
  if (( local_mingw_uses_clang )); then
    build_common::append_unique_flag EXTRA_CFLAGS "--target=${TOOLCHAIN_TRIPLE}"
    build_common::append_unique_flag EXTRA_CXXFLAGS "--target=${TOOLCHAIN_TRIPLE}"
    build_common::append_unique_flag EXTRA_CXXFLAGS "-stdlib=libstdc++"
    build_common::append_unique_flag EXTRA_LDFLAGS "-unwindlib=libgcc"
    if [[ -n "${MINGW_SYSROOT:-}" ]]; then
      mingw_link_dirs=()
      mingw_link_dirs+=("${MINGW_SYSROOT}/lib")
      if [[ -n "${TOOLCHAIN_TRIPLE:-}" ]]; then
        mingw_link_dirs+=("${MINGW_SYSROOT}/${TOOLCHAIN_TRIPLE}/lib")
      fi
      sysroot_parent="$(cd "${MINGW_SYSROOT}/.." 2>/dev/null && pwd 2>/dev/null || true)"
      if [[ -n "$sysroot_parent" && "$sysroot_parent" != "${MINGW_SYSROOT}" ]]; then
        mingw_link_dirs+=("${sysroot_parent}/lib")
        if [[ -n "${TOOLCHAIN_TRIPLE:-}" ]]; then
          mingw_link_dirs+=("${sysroot_parent}/${TOOLCHAIN_TRIPLE}/lib")
        fi
      fi
      for libdir in "${mingw_link_dirs[@]}"; do
        if [[ -d "$libdir" ]]; then
          build_common::prepend_unique_path LIBRARY_PATH "$libdir"
          libdir_tool="$(build_common::to_tool_path "$libdir")"
          if [[ -n "$libdir_tool" ]]; then
            build_common::append_unique_flag EXTRA_LDFLAGS "-L${libdir_tool}"
          fi
        fi
      done
      gcc_search_roots=()
      if [[ -d "${MINGW_SYSROOT}/lib/gcc/${TOOLCHAIN_TRIPLE}" ]]; then
        gcc_search_roots+=("${MINGW_SYSROOT}/lib/gcc/${TOOLCHAIN_TRIPLE}")
      fi
      if [[ -n "$sysroot_parent" && "$sysroot_parent" != "${MINGW_SYSROOT}" ]]; then
        if [[ -d "${sysroot_parent}/lib/gcc/${TOOLCHAIN_TRIPLE}" ]]; then
          gcc_search_roots+=("${sysroot_parent}/lib/gcc/${TOOLCHAIN_TRIPLE}")
        fi
      fi
      for gcc_root in "${gcc_search_roots[@]}"; do
        gcc_version_dir="$(find "$gcc_root" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | sort | tail -n 1)"
        if [[ -n "$gcc_version_dir" && -d "$gcc_version_dir" ]]; then
          build_common::prepend_unique_path LIBRARY_PATH "$gcc_version_dir"
          gcc_version_tool="$(build_common::to_tool_path "$gcc_version_dir")"
          if [[ -n "$gcc_version_tool" ]]; then
            build_common::append_unique_flag EXTRA_LDFLAGS "-L${gcc_version_tool}"
          fi
        fi
      done
      export LIBRARY_PATH
    fi
  fi

  if (( local_mingw_uses_clang )) && [[ -n "${MINGW_SYSROOT:-}" ]]; then
    build_common::apply_mingw_sysroot_flags "${TOOLCHAIN_TRIPLE}" EXTRA_CFLAGS EXTRA_CXXFLAGS EXTRA_CMAKEFLAGS
  fi
  build_common::append_unique_flag EXTRA_CMAKEFLAGS "-DCMAKE_C_COMPILER_TARGET=${TOOLCHAIN_TRIPLE}"
  build_common::append_unique_flag EXTRA_CMAKEFLAGS "-DCMAKE_CXX_COMPILER_TARGET=${TOOLCHAIN_TRIPLE}"

  if command -v "${TOOLCHAIN_TRIPLE}-ar" >/dev/null 2>&1; then
    export AR="${TOOLCHAIN_TRIPLE}-ar"
  elif command -v llvm-ar >/dev/null 2>&1; then
    export AR="llvm-ar"
  fi

  if command -v "${TOOLCHAIN_TRIPLE}-ranlib" >/dev/null 2>&1; then
    export RANLIB="${TOOLCHAIN_TRIPLE}-ranlib"
  elif command -v llvm-ranlib >/dev/null 2>&1; then
    export RANLIB="llvm-ranlib"
  fi

  export uname="mingw32"
  if command -v "${TOOLCHAIN_TRIPLE}-ar" >/dev/null 2>&1 || command -v "${TOOLCHAIN_TRIPLE}-ranlib" >/dev/null 2>&1; then
    export CROSS_PREFIX="${TOOLCHAIN_TRIPLE}-"
  else
    export CROSS_PREFIX=""
  fi

  if command -v "${TOOLCHAIN_TRIPLE}-windres" >/dev/null 2>&1; then
    export RC="${TOOLCHAIN_TRIPLE}-windres"
    build_common::append_unique_flag EXTRA_CMAKEFLAGS "$(build_common::shell_escape "-DCMAKE_RC_COMPILER=${RC}")"
  fi
elif [[ "$OUTPUT_DIR" == *mingw_arm64* ]]; then
  build_common::require_mingw_bash
  TOOLCHAIN_TRIPLE="aarch64-w64-mingw32"
  if command -v "${TOOLCHAIN_TRIPLE}-clang" >/dev/null 2>&1; then
    export CC="${TOOLCHAIN_TRIPLE}-clang"
    if command -v "${TOOLCHAIN_TRIPLE}-clang++" >/dev/null 2>&1; then
      export CXX="${TOOLCHAIN_TRIPLE}-clang++"
    else
      export CXX="${TOOLCHAIN_TRIPLE}-clang"
    fi
  elif command -v "${TOOLCHAIN_TRIPLE}-gcc" >/dev/null 2>&1; then
    export CC="${TOOLCHAIN_TRIPLE}-gcc"
    export CXX="${TOOLCHAIN_TRIPLE}-g++"
  else
    echo "❌ Missing Windows ARM64 cross compiler (${TOOLCHAIN_TRIPLE}-gcc or ${TOOLCHAIN_TRIPLE}-clang)." >&2
    echo "   Install an ARM64 MinGW toolchain or expose it via LLVM_MINGW_ROOT." >&2
    exit 1
  fi

  build_common::ensure_mingw_environment "${TOOLCHAIN_TRIPLE}" "${CC:-}"
  export MINGW_TRIPLE="${TOOLCHAIN_TRIPLE}"

  local_mingw_uses_clang=0
  if build_common::compiler_is_clang "${CC:-}"; then
    local_mingw_uses_clang=1
  elif build_common::compiler_is_clang "${CXX:-}"; then
    local_mingw_uses_clang=1
  fi
  build_common::guard_mingw_gcc_runtime_compatibility "${TOOLCHAIN_TRIPLE}" "${CXX:-${CC:-}}"
  if (( local_mingw_uses_clang )); then
    build_common::append_unique_flag EXTRA_CFLAGS "--target=${TOOLCHAIN_TRIPLE}"
    build_common::append_unique_flag EXTRA_CXXFLAGS "--target=${TOOLCHAIN_TRIPLE}"
    build_common::append_unique_flag EXTRA_CXXFLAGS "-stdlib=libstdc++"
    build_common::append_unique_flag EXTRA_LDFLAGS "-unwindlib=libgcc"
    if [[ -n "${MINGW_SYSROOT:-}" ]]; then
      mingw_link_dirs=()
      mingw_link_dirs+=("${MINGW_SYSROOT}/lib")
      if [[ -n "${TOOLCHAIN_TRIPLE:-}" ]]; then
        mingw_link_dirs+=("${MINGW_SYSROOT}/${TOOLCHAIN_TRIPLE}/lib")
      fi
      sysroot_parent="$(cd "${MINGW_SYSROOT}/.." 2>/dev/null && pwd 2>/dev/null || true)"
      if [[ -n "$sysroot_parent" && "$sysroot_parent" != "${MINGW_SYSROOT}" ]]; then
        mingw_link_dirs+=("${sysroot_parent}/lib")
        if [[ -n "${TOOLCHAIN_TRIPLE:-}" ]]; then
          mingw_link_dirs+=("${sysroot_parent}/${TOOLCHAIN_TRIPLE}/lib")
        fi
      fi
      for libdir in "${mingw_link_dirs[@]}"; do
        if [[ -d "$libdir" ]]; then
          build_common::prepend_unique_path LIBRARY_PATH "$libdir"
          libdir_tool="$(build_common::to_tool_path "$libdir")"
          if [[ -n "$libdir_tool" ]]; then
            build_common::append_unique_flag EXTRA_LDFLAGS "-L${libdir_tool}"
          fi
        fi
      done
      gcc_search_roots=()
      if [[ -d "${MINGW_SYSROOT}/lib/gcc/${TOOLCHAIN_TRIPLE}" ]]; then
        gcc_search_roots+=("${MINGW_SYSROOT}/lib/gcc/${TOOLCHAIN_TRIPLE}")
      fi
      if [[ -n "$sysroot_parent" && "$sysroot_parent" != "${MINGW_SYSROOT}" ]]; then
        if [[ -d "${sysroot_parent}/lib/gcc/${TOOLCHAIN_TRIPLE}" ]]; then
          gcc_search_roots+=("${sysroot_parent}/lib/gcc/${TOOLCHAIN_TRIPLE}")
        fi
      fi
      for gcc_root in "${gcc_search_roots[@]}"; do
        gcc_version_dir="$(find "$gcc_root" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | sort | tail -n 1)"
        if [[ -n "$gcc_version_dir" && -d "$gcc_version_dir" ]]; then
          build_common::prepend_unique_path LIBRARY_PATH "$gcc_version_dir"
          gcc_version_tool="$(build_common::to_tool_path "$gcc_version_dir")"
          if [[ -n "$gcc_version_tool" ]]; then
            build_common::append_unique_flag EXTRA_LDFLAGS "-L${gcc_version_tool}"
          fi
        fi
      done
      export LIBRARY_PATH
    fi
  fi
  if (( local_mingw_uses_clang )) && [[ -n "${MINGW_SYSROOT:-}" ]]; then
    build_common::apply_mingw_sysroot_flags "${TOOLCHAIN_TRIPLE}" EXTRA_CFLAGS EXTRA_CXXFLAGS EXTRA_CMAKEFLAGS
  fi
  build_common::append_unique_flag EXTRA_CMAKEFLAGS "-DCMAKE_C_COMPILER_TARGET=${TOOLCHAIN_TRIPLE}"
  build_common::append_unique_flag EXTRA_CMAKEFLAGS "-DCMAKE_CXX_COMPILER_TARGET=${TOOLCHAIN_TRIPLE}"

  if command -v "${TOOLCHAIN_TRIPLE}-ar" >/dev/null 2>&1; then
    export AR="${TOOLCHAIN_TRIPLE}-ar"
  elif command -v llvm-ar >/dev/null 2>&1; then
    export AR="llvm-ar"
  fi

  if command -v "${TOOLCHAIN_TRIPLE}-ranlib" >/dev/null 2>&1; then
    export RANLIB="${TOOLCHAIN_TRIPLE}-ranlib"
  elif command -v llvm-ranlib >/dev/null 2>&1; then
    export RANLIB="llvm-ranlib"
  fi

  export uname="mingw32"
  if command -v "${TOOLCHAIN_TRIPLE}-ar" >/dev/null 2>&1 || command -v "${TOOLCHAIN_TRIPLE}-ranlib" >/dev/null 2>&1; then
    export CROSS_PREFIX="${TOOLCHAIN_TRIPLE}-"
  else
    export CROSS_PREFIX=""
  fi

  if command -v "${TOOLCHAIN_TRIPLE}-windres" >/dev/null 2>&1; then
    export RC="${TOOLCHAIN_TRIPLE}-windres"
    build_common::append_unique_flag EXTRA_CMAKEFLAGS "$(build_common::shell_escape "-DCMAKE_RC_COMPILER=${RC}")"
  fi
fi
set -u

# Create the output directory if it doesn't exist
# ---------------------------------------------------------
# Versions and checksums
# ---------------------------------------------------------
ZLIB_VER="${ZLIB_VER:-$DEFAULT_ZLIB_VER}"
ZLIB_SHA256="${ZLIB_SHA256:-$DEFAULT_ZLIB_SHA256}"
ZLIB_DOWNLOAD_BASE="${ZLIB_DOWNLOAD_BASE:-$DEFAULT_ZLIB_DOWNLOAD_BASE}"

BZIP2_VER="${BZIP2_VER:-$DEFAULT_BZIP2_VER}"
BZIP2_SHA256="${BZIP2_SHA256:-$DEFAULT_BZIP2_SHA256}"
BZIP2_DOWNLOAD_BASE="${BZIP2_DOWNLOAD_BASE:-$DEFAULT_BZIP2_DOWNLOAD_BASE}"

ZSTD_VER="${ZSTD_VER:-$DEFAULT_ZSTD_VER}"
ZSTD_SHA256="${ZSTD_SHA256:-$DEFAULT_ZSTD_SHA256}"
ZSTD_DOWNLOAD_BASE="${ZSTD_DOWNLOAD_BASE:-$DEFAULT_ZSTD_DOWNLOAD_BASE}"

SNAPPY_VER="${SNAPPY_VER:-$DEFAULT_SNAPPY_VER}"
SNAPPY_SHA256="${SNAPPY_SHA256:-$DEFAULT_SNAPPY_SHA256}"
SNAPPY_DOWNLOAD_BASE="${SNAPPY_DOWNLOAD_BASE:-$DEFAULT_SNAPPY_DOWNLOAD_BASE}"

LZ4_VER="${LZ4_VER:-$DEFAULT_LZ4_VER}"
LZ4_SHA256="${LZ4_SHA256:-$DEFAULT_LZ4_SHA256}"
LZ4_DOWNLOAD_BASE="${LZ4_DOWNLOAD_BASE:-$DEFAULT_LZ4_DOWNLOAD_BASE}"

# Ensure DOWNLOAD_DIR exists (idempotent if already created)
mkdir -p "$DOWNLOAD_DIR"

download_ios_toolchain() {
  mkdir -p "${DOWNLOAD_DIR}"
  if [[ -f "${IOS_TOOLCHAIN_ARCHIVE}" ]] && [[ "$(shasum -a 256 "${IOS_TOOLCHAIN_ARCHIVE}" | awk '{print tolower($1)}')" != "${IOS_TOOLCHAIN_SHA256}" ]]; then
    rm -f "${IOS_TOOLCHAIN_ARCHIVE}"
  fi
  if [[ ! -f "${IOS_TOOLCHAIN_ARCHIVE}" ]] && curl --silent --fail --location -o "${IOS_TOOLCHAIN_ARCHIVE}" "${IOS_TOOLCHAIN_URL}"; then
    echo "✅ Downloaded iOS toolchain successfully."
  elif [[ ! -f "${IOS_TOOLCHAIN_ARCHIVE}" ]]; then
    echo "❌ Error downloading iOS toolchain from ${IOS_TOOLCHAIN_URL}" >&2
    exit 1
  fi
  if [[ "$(shasum -a 256 "${IOS_TOOLCHAIN_ARCHIVE}" | awk '{print tolower($1)}')" != "${IOS_TOOLCHAIN_SHA256}" ]]; then
    echo "❌ iOS toolchain checksum mismatch" >&2
    exit 1
  fi
  if [ -f "${IOS_TOOLCHAIN_DIR}/ios.toolchain.cmake" ]; then
    return
  fi
  mkdir -p "${IOS_TOOLCHAIN_DIR}"
  tar -xzf "${IOS_TOOLCHAIN_ARCHIVE}" -C "${DOWNLOAD_DIR}"
  mv "${DOWNLOAD_DIR}/ios-cmake-4.5.0/ios.toolchain.cmake" "${IOS_TOOLCHAIN_DIR}/"
  rm -rf "${DOWNLOAD_DIR}/ios-cmake-4.5.0"
}

if [[ "${EXTRA_CFLAGS}" == *"-isysroot"* ]]; then
  download_ios_toolchain
  TOOLCHAIN_FILE="${IOS_TOOLCHAIN_DIR}/ios.toolchain.cmake"
fi

# ---------------------------------------------------------
# Helper to compute SHA256 checksums across platforms
# ---------------------------------------------------------
compute_sha256() {
  local file="$1"
  if command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$file" | awk '{print tolower($1)}'
    return
  fi
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$file" | awk '{print tolower($1)}'
    return
  fi
  if command -v certutil >/dev/null 2>&1; then
    local certutil_path="$file"
    if command -v cygpath >/dev/null 2>&1; then
      certutil_path="$(cygpath -w "$file")"
    fi
    certutil -hashfile "$certutil_path" SHA256 2>/dev/null | tr -d '\r' | awk 'NR==2 {gsub(/ /, ""); print tolower($0)}'
    return
  fi
  echo ""
  return 1
}

# ---------------------------------------------------------
# Platform helpers
# ---------------------------------------------------------
is_windows() {
  case "$(uname -s 2>/dev/null || echo unknown)" in
    MINGW*|MSYS*|CYGWIN*) return 0 ;;
    *) return 1 ;;
  esac
}

is_mingw_build() {
  local host_uname="${uname:-}"
  if [[ -z "${host_uname}" ]]; then
    host_uname="$(uname -s 2>/dev/null || echo '')"
  fi

  if [[ "${MINGW_TRIPLE:-}" == *-w64-mingw32* ]]; then
    return 0
  fi
  if [[ "${TOOLCHAIN_TRIPLE:-}" == *-w64-mingw32* ]]; then
    return 0
  fi
  if [[ "${CROSS_PREFIX:-}" == *-w64-mingw32* ]]; then
    return 0
  fi
  if [[ "${CC:-}" == *w64-mingw32* ]]; then
    return 0
  fi
  if [[ "$host_uname" == MINGW* || "$host_uname" == MSYS* || "$host_uname" == CYGWIN* || "$host_uname" == mingw32 ]]; then
    return 0
  fi

  return 1
}

# ---------------------------------------------------------
# Function to Download and Verify Tarball
# ---------------------------------------------------------
download_and_verify() {
  local name="$1"
  local version="$2"
  local url_base="$3"
  local sha256="$4"
  local tarball
  if [ "$name" == "snappy" ]; then
    tarball="${version}.tar.gz"
  elif [ "$name" == "lz4" ]; then
    tarball="v${version}.tar.gz"
  else
    tarball="${name}-${version}.tar.gz"
  fi
  local target_path="${DOWNLOAD_DIR}/${name}-${version}.tar.gz"
  local vendor_path="${SCRIPT_DIR}/lib/${name}-${version}.tar.gz"

  if [[ -f "$target_path" && "$(compute_sha256 "$target_path")" == "$sha256" ]]; then
    echo "Using verified cached ${name}-${version}."
    return
  elif [[ -f "$vendor_path" ]]; then
    echo "Using vendored ${name}-${version} from ${vendor_path}";
    cp "$vendor_path" "$target_path"
  else
    echo "Downloading ${name}-${version}..."
    local url="${url_base}/${tarball}"
    if ! curl --silent --show-error --fail --location -o "$target_path" "$url"; then
      case "$url_base" in
        https://github.com/*/releases/download/*)
          # Release assets redirect to expiring URLs. Request a fresh redirect after failure.
          echo "Retrying ${name}-${version} with a fresh GitHub release URL..."
          if ! curl --silent --show-error --fail --location --retry 2 -o "$target_path" \
              "${url}?build-download=$(date +%s)-${RANDOM}"; then
            echo "Error downloading ${name}-${version}!" >&2
            exit 1
          fi
          ;;
        *)
          echo "Error downloading ${name}-${version}!" >&2
          exit 1
          ;;
      esac
    fi
  fi

  echo "Verifying ${name}-${version}..."
  local sha256_actual
  sha256_actual="$(compute_sha256 "${target_path}")"
  if [[ -z "${sha256_actual}" ]]; then
    echo "Error: unable to compute SHA256 for ${tarball} (missing shasum/sha256sum/certutil)" >&2
    exit 1
  fi
  if [[ "${sha256}" != "${sha256_actual}" ]]; then
    echo "Error: ${tarball} checksum mismatch!" >&2
    echo "  expected: ${sha256}" >&2
    echo "  actual:   ${sha256_actual}" >&2
    exit 1
  fi
}

# ---------------------------------------------------------
# Function to Build zlib
# ---------------------------------------------------------
build_zlib() {
  local tarball="${DOWNLOAD_DIR}/zlib-${ZLIB_VER}.tar.gz"
  local src_dir="${DOWNLOAD_DIR}/zlib-${ZLIB_VER}"
  local cflags="${OPT_CFLAGS} -DNO_GZCOMPRESS -DNO_GZIP"
  [[ -n "${EXTRA_CFLAGS:-}" ]] && cflags="${EXTRA_CFLAGS} ${cflags}"

  tar xzf "${tarball}" -C "${DOWNLOAD_DIR}" --no-same-owner --no-same-permissions > /dev/null
  pushd "${src_dir}" > /dev/null

  local -a configure_env=(
    "CC=${CC:-cc}"
    "CFLAGS=${cflags}"
    "CROSS_PREFIX=${CROSS_PREFIX}"
  )
  local -a make_args=("CC=${CC:-cc}")

  if [[ -n "${EXTRA_LDFLAGS:-}" ]]; then
    configure_env+=("LDFLAGS=${EXTRA_LDFLAGS}")
    make_args+=("LDFLAGS=${EXTRA_LDFLAGS}")
  fi

  if [[ -n "${AR:-}" ]]; then
    configure_env+=("AR=${AR}")
    make_args+=("AR=${AR}")
    make_args+=("ARFLAGS=rcs")
    configure_env+=("ARFLAGS=rcs")
  fi
  if [[ -n "${RANLIB:-}" ]]; then
    configure_env+=("RANLIB=${RANLIB}")
    make_args+=("RANLIB=${RANLIB}")
  fi

  if ! env "${configure_env[@]}" ./configure --static; then
    if [[ -f configure.log ]]; then
      echo "⚠️ zlib configure failed, dumping configure.log:" >&2
      cat configure.log >&2
    fi
    return 1
  fi

  make "${make_args[@]}" clean > /dev/null
  make "${make_args[@]}" static

  cp "zlib.h" "zconf.h" "${DEPENDENCY_INCLUDE_DIR}/"
  cp "libz.a" "${OUTPUT_DIR}/"
  strip_archive "${OUTPUT_DIR}/libz.a"
  popd > /dev/null
  echo "✅ Finished building libz.a into ${OUTPUT_DIR}!"
}

# ---------------------------------------------------------
# Function to Build bzip2
# ---------------------------------------------------------
build_bzip2() {
  local tarball="${DOWNLOAD_DIR}/bzip2-${BZIP2_VER}.tar.gz"
  local src_dir="${DOWNLOAD_DIR}/bzip2-${BZIP2_VER}"
  local is_mingw=0
  if is_mingw_build; then
    is_mingw=1
  fi

  local cflags="${OPT_CFLAGS} -D_FILE_OFFSET_BITS=64"
  if (( is_mingw )); then
    cflags="-O2 -fPIC -fvisibility=hidden -DNDEBUG"
  fi
  [[ -n "${EXTRA_CFLAGS:-}" ]] && cflags="${EXTRA_CFLAGS} ${cflags}"

  tar xzf "${tarball}" -C "${DOWNLOAD_DIR}" --no-same-owner --no-same-permissions > /dev/null

  local make_cc="${CC:-cc}"
  local make_ar="${AR:-ar}"
  local make_ranlib="${RANLIB:-ranlib}"
  local using_alt_compiler=0

  if (( is_mingw )) && [[ -n "${BZIP2_GCC_BIN_DIR:-}" ]]; then
    local alt_bin_dir="${BZIP2_GCC_BIN_DIR}"
    local triple="${TOOLCHAIN_TRIPLE:-${MINGW_TRIPLE:-x86_64-w64-mingw32}}"

    local -a cc_candidates=(
      "${alt_bin_dir}/${triple}-gcc"
      "${alt_bin_dir}/${triple}-gcc.exe"
      "${alt_bin_dir}/gcc"
      "${alt_bin_dir}/gcc.exe"
    )
    local -a ar_candidates=(
      "${alt_bin_dir}/${triple}-ar"
      "${alt_bin_dir}/${triple}-ar.exe"
      "${alt_bin_dir}/ar"
      "${alt_bin_dir}/ar.exe"
    )
    local -a ranlib_candidates=(
      "${alt_bin_dir}/${triple}-ranlib"
      "${alt_bin_dir}/${triple}-ranlib.exe"
      "${alt_bin_dir}/ranlib"
      "${alt_bin_dir}/ranlib.exe"
    )

    local candidate
    for candidate in "${cc_candidates[@]}"; do
      if [[ -x "$candidate" ]]; then
        make_cc="$(build_common::to_tool_path "$candidate")"
        using_alt_compiler=1
        break
      fi
    done
    for candidate in "${ar_candidates[@]}"; do
      if [[ -x "$candidate" ]]; then
        make_ar="$(build_common::to_tool_path "$candidate")"
        break
      fi
    done
    for candidate in "${ranlib_candidates[@]}"; do
      if [[ -x "$candidate" ]]; then
        make_ranlib="$(build_common::to_tool_path "$candidate")"
        break
      fi
    done
  fi

  if (( using_alt_compiler )); then
    build_common::remove_matching_flag cflags '--target=*'
  fi

  pushd "${src_dir}" > /dev/null
  make CC="${make_cc}" AR="${make_ar}" RANLIB="${make_ranlib}" clean > /dev/null
  make CC="${make_cc}" AR="${make_ar}" RANLIB="${make_ranlib}" \
    CFLAGS="${cflags}" libbz2.a > /dev/null
  cp "bzlib.h" "${DEPENDENCY_INCLUDE_DIR}/"
  cp "libbz2.a" "${OUTPUT_DIR}/"
  strip_archive "${OUTPUT_DIR}/libbz2.a"
  popd > /dev/null
  echo "✅ Finished building libbz2.a into ${OUTPUT_DIR}!"
}

# ---------------------------------------------------------
# Function to Build zstd
# ---------------------------------------------------------
build_zstd() {
  local tarball="${DOWNLOAD_DIR}/zstd-${ZSTD_VER}.tar.gz"
  local src_dir="${DOWNLOAD_DIR}/zstd-${ZSTD_VER}"
  if is_windows; then
    # On Windows, bsdtar/GNU tar may fail creating symlinks inside zstd tests.
    # We don't need tests to build the static library, so exclude them.
    tar xzf "${tarball}" -C "${DOWNLOAD_DIR}" --wildcards --exclude='*/tests/*' --no-same-owner --no-same-permissions > /dev/null
  else
    tar xzf "${tarball}" -C "${DOWNLOAD_DIR}" --no-same-owner --no-same-permissions > /dev/null
  fi
  pushd "${src_dir}/lib" > /dev/null
  local zstd_cflags="${EXTRA_CFLAGS} ${OPT_CFLAGS}"
  local zstd_cppflags="${EXTRA_CFLAGS} -DDEBUGLEVEL=0"

  local make_cc="${CC:-cc}"
  local make_ar="${AR:-ar}"
  local make_ranlib="${RANLIB:-ranlib}"
  local using_alt_compiler=0

  if is_mingw_build && [[ -n "${BZIP2_GCC_BIN_DIR:-}" ]]; then
    local alt_bin_dir="${BZIP2_GCC_BIN_DIR}"
    local triple="${TOOLCHAIN_TRIPLE:-${MINGW_TRIPLE:-x86_64-w64-mingw32}}"

    local -a cc_candidates=(
      "${alt_bin_dir}/${triple}-gcc"
      "${alt_bin_dir}/${triple}-gcc.exe"
      "${alt_bin_dir}/gcc"
      "${alt_bin_dir}/gcc.exe"
    )
    local -a ar_candidates=(
      "${alt_bin_dir}/${triple}-ar"
      "${alt_bin_dir}/${triple}-ar.exe"
      "${alt_bin_dir}/ar"
      "${alt_bin_dir}/ar.exe"
    )
    local -a ranlib_candidates=(
      "${alt_bin_dir}/${triple}-ranlib"
      "${alt_bin_dir}/${triple}-ranlib.exe"
      "${alt_bin_dir}/ranlib"
      "${alt_bin_dir}/ranlib.exe"
    )

    local candidate
    for candidate in "${cc_candidates[@]}"; do
      if [[ -x "$candidate" ]]; then
        make_cc="$(build_common::to_tool_path "$candidate")"
        using_alt_compiler=1
        break
      fi
    done
    for candidate in "${ar_candidates[@]}"; do
      if [[ -x "$candidate" ]]; then
        make_ar="$(build_common::to_tool_path "$candidate")"
        break
      fi
    done
    for candidate in "${ranlib_candidates[@]}"; do
      if [[ -x "$candidate" ]]; then
        make_ranlib="$(build_common::to_tool_path "$candidate")"
        break
      fi
    done
  fi

  if (( using_alt_compiler )); then
    build_common::remove_matching_flag zstd_cflags '--target=*'
    build_common::remove_matching_flag zstd_cppflags '--target=*'
  fi

  make CC="${make_cc}" AR="${make_ar}" RANLIB="${make_ranlib}" clean > /dev/null
  make CC="${make_cc}" AR="${make_ar}" RANLIB="${make_ranlib}" \
    HAVE_PTHREAD=0 ZSTD_LEGACY_SUPPORT=0 \
    CFLAGS="${zstd_cflags}" \
    CPPFLAGS="${zstd_cppflags}" \
    libzstd.a > /dev/null
  popd > /dev/null
  cp "${src_dir}/lib/zstd.h" "${src_dir}/lib/zdict.h" "${src_dir}/lib/zstd_errors.h" "${DEPENDENCY_INCLUDE_DIR}/"
  cp "${src_dir}/lib/libzstd.a" "${OUTPUT_DIR}/"
  strip_archive "${OUTPUT_DIR}/libzstd.a"
  echo "✅ Finished building libzstd.a into ${OUTPUT_DIR}!"
}

# ---------------------------------------------------------
# Function to Build snappy
# ---------------------------------------------------------
build_snappy() {
  local tarball="${DOWNLOAD_DIR}/snappy-${SNAPPY_VER}.tar.gz"
  local src_dir="${DOWNLOAD_DIR}/snappy-${SNAPPY_VER}"
  # Install Snappy into the output tree so CMake package files are available
  local install_prefix="${OUTPUT_DIR}/deps/snappy"

  rm -rf "$src_dir"
  rm -rf "${install_prefix}"

  tar xzf "${tarball}" -C "${DOWNLOAD_DIR}" --no-same-owner --no-same-permissions > /dev/null
  pushd "${src_dir}" > /dev/null

  mkdir -p "${install_prefix}"

  local -a snappy_toolchain_args=()
  if [ "${TOOLCHAIN_FILE}" != null ]; then
    snappy_toolchain_args+=( -DCMAKE_TOOLCHAIN_FILE="${TOOLCHAIN_FILE}" )
  else
    local toolchain_file="toolchain.cmake"
    echo "set(CMAKE_C_FLAGS \"\${CMAKE_C_FLAGS} ${EXTRA_CFLAGS}\")" > "${toolchain_file}"
    echo "set(CMAKE_CXX_FLAGS \"\${CMAKE_CXX_FLAGS} ${EXTRA_CXXFLAGS}\")" >> "${toolchain_file}"
    echo "set(CMAKE_POSITION_INDEPENDENT_CODE ON)" >> "${toolchain_file}"
    echo "set(CMAKE_BUILD_TYPE Release)" >> "${toolchain_file}"
    echo "set(CMAKE_C_COMPILER_WORKS ON)" >> "${toolchain_file}"
    echo "set(CMAKE_CXX_COMPILER_WORKS ON)" >> "${toolchain_file}"
    echo "set(CMAKE_16BIT_TYPE \"unsigned short\")" >> "${toolchain_file}"
    if [[ "$OUTPUT_DIR" == *mingw_* ]]; then
      echo "set(CMAKE_C_BYTE_ORDER LITTLE_ENDIAN)" >> "${toolchain_file}"
      echo "set(CMAKE_CXX_BYTE_ORDER LITTLE_ENDIAN)" >> "${toolchain_file}"
    fi
    if [[ -n "${MINGW_INCLUDE_DIRECTORIES:-}" ]]; then
      echo "set(CMAKE_C_STANDARD_INCLUDE_DIRECTORIES \"\${CMAKE_C_STANDARD_INCLUDE_DIRECTORIES};${MINGW_INCLUDE_DIRECTORIES}\")" >> "${toolchain_file}"
      echo "set(CMAKE_CXX_STANDARD_INCLUDE_DIRECTORIES \"\${CMAKE_CXX_STANDARD_INCLUDE_DIRECTORIES};${MINGW_INCLUDE_DIRECTORIES}\")" >> "${toolchain_file}"
      echo "set(CMAKE_REQUIRED_INCLUDES \"${MINGW_INCLUDE_DIRECTORIES}\")" >> "${toolchain_file}"
    fi

    snappy_toolchain_args+=( -DCMAKE_C_COMPILER="${CC}" -DCMAKE_CXX_COMPILER="${CXX}" -DCMAKE_TOOLCHAIN_FILE="${toolchain_file}" )
  fi

  if [[ "$OUTPUT_DIR" == *mingw_* ]]; then
    snappy_toolchain_args+=(
      -DCMAKE_SYSTEM_NAME=Windows
      -DCMAKE_C_BYTE_ORDER=LITTLE_ENDIAN
      -DCMAKE_CXX_BYTE_ORDER=LITTLE_ENDIAN
      -DSNAPPY_IS_BIG_ENDIAN=0
      -DHAVE_SNAPPY_IS_BIG_ENDIAN=1
    )
  fi

  if [[ "$OUTPUT_DIR" == *android_arm32* ]]; then
    snappy_toolchain_args+=( -DSNAPPY_HAVE_NEON=0 )
  fi

  local -a cmake_configure=(
    -G Ninja
    -DCMAKE_POLICY_VERSION_MINIMUM=3.5
    -DCMAKE_POSITION_INDEPENDENT_CODE=ON
    -DBUILD_SHARED_LIBS=OFF
    -DCMAKE_INSTALL_PREFIX="${install_prefix}"
    -DCMAKE_BUILD_TYPE=Release
    -DCMAKE_C_FLAGS="${EXTRA_CFLAGS} ${OPT_CFLAGS}"
    -DCMAKE_CXX_FLAGS="${EXTRA_CXXFLAGS} ${OPT_CFLAGS}"
    -DSNAPPY_BUILD_BENCHMARKS=OFF
    -DSNAPPY_BUILD_TESTS=OFF
    -Wno-dev
  )

  cmake_configure+=( "${snappy_toolchain_args[@]}" )

  if [[ -n "${MINGW_INCLUDE_DIRECTORIES:-}" ]]; then
    cmake_configure+=(
      "-DCMAKE_C_STANDARD_INCLUDE_DIRECTORIES=${MINGW_INCLUDE_DIRECTORIES}"
      "-DCMAKE_CXX_STANDARD_INCLUDE_DIRECTORIES=${MINGW_INCLUDE_DIRECTORIES}"
      "-DCMAKE_REQUIRED_INCLUDES=${MINGW_INCLUDE_DIRECTORIES}"
    )
  fi

  if [[ -n "${MINGW_TRIPLE:-}" ]]; then
    cmake_configure+=( -DCMAKE_C_COMPILER_TARGET="${MINGW_TRIPLE}" -DCMAKE_CXX_COMPILER_TARGET="${MINGW_TRIPLE}" )
  fi
  if [[ -n "${MINGW_SYSROOT:-}" ]]; then
    local cmake_sysroot
    cmake_sysroot="$(build_common::to_tool_path "${MINGW_SYSROOT}")"
    cmake_configure+=( -DCMAKE_SYSROOT="${cmake_sysroot}" )
  fi
  if [[ -n "${RC:-}" ]]; then
    local rc_path
    rc_path="$(command -v "${RC}" 2>/dev/null || true)"
    if [[ -n "${rc_path}" ]]; then
      rc_path="$(build_common::to_tool_path "${rc_path}")"
    else
      rc_path="${RC}"
    fi
    cmake_configure+=( -DCMAKE_RC_COMPILER="${rc_path}" )
  fi
  if [[ -n "${AR:-}" ]]; then
    local ar_path
    ar_path="$(command -v "${AR}" 2>/dev/null || true)"
    if [[ -n "${ar_path}" ]]; then
      ar_path="$(build_common::to_tool_path "${ar_path}")"
    else
      ar_path="${AR}"
    fi
    cmake_configure+=( -DCMAKE_AR="${ar_path}" )
  fi
  if [[ -n "${RANLIB:-}" ]]; then
    local ranlib_path
    ranlib_path="$(command -v "${RANLIB}" 2>/dev/null || true)"
    if [[ -n "${ranlib_path}" ]]; then
      ranlib_path="$(build_common::to_tool_path "${ranlib_path}")"
    else
      ranlib_path="${RANLIB}"
    fi
    cmake_configure+=( -DCMAKE_RANLIB="${ranlib_path}" )
  fi
  if [[ "$OUTPUT_DIR" == *mingw_* ]]; then
    cmake_configure+=(
      -DCMAKE_SYSTEM_NAME=Windows
      -DCMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY
      -DCMAKE_C_BYTE_ORDER=LITTLE_ENDIAN
      -DCMAKE_CXX_BYTE_ORDER=LITTLE_ENDIAN
      -DSNAPPY_IS_BIG_ENDIAN=0
      -DHAVE_SNAPPY_IS_BIG_ENDIAN=1
    )
  fi

  cmake "${cmake_configure[@]}" ${EXTRA_CMAKEFLAGS} ${PLATFORM_CMAKE_FLAGS} .

  cmake --build . --target clean
  # Prefer parallel builds when supported but gracefully fall back to serialized builds on older CMake releases.
  JOBS=2
  if command -v nproc >/dev/null 2>&1; then
    JOBS=$(nproc)
  elif command -v sysctl >/dev/null 2>&1; then
    JOBS=$(sysctl -n hw.ncpu 2>/dev/null || echo 2)
  fi
  if (( JOBS < 1 )); then
    JOBS=1
  fi
  local snappy_multi_config=0
  if build_common::cmake_generator_is_multi_config "."; then
    snappy_multi_config=1
  fi

  local -a snappy_build_cmd=(cmake --build .)
  if (( snappy_multi_config )); then
    snappy_build_cmd+=(--config Release)
  fi
  snappy_build_cmd+=(--target snappy)
  if [[ -n "${JOBS}" ]] && build_common::cmake_supports_parallel; then
    snappy_build_cmd+=(--parallel "${JOBS}")
  elif [[ -z "${BUILD_COMMON_CMAKE_PARALLEL_WARNED:-}" ]]; then
    echo "⚠️  Detected CMake without --parallel support; falling back to serialized builds." >&2
    BUILD_COMMON_CMAKE_PARALLEL_WARNED=1
  fi
  "${snappy_build_cmd[@]}"
  if (( snappy_multi_config )); then
    DESTDIR= cmake --install . --config Release > /dev/null
  else
    DESTDIR= cmake --install . > /dev/null
  fi

  cp -f "${install_prefix}/include/"*.h "${DEPENDENCY_INCLUDE_DIR}/"

  # Copy built static lib into output
  if [[ -f "${install_prefix}/lib/libsnappy.a" ]]; then
    cp "${install_prefix}/lib/libsnappy.a" "${OUTPUT_DIR}/"
    strip_archive "${OUTPUT_DIR}/libsnappy.a"
    built_lib="libsnappy.a"
  elif [[ -f "${install_prefix}/lib/snappy.lib" ]]; then
    if [[ "$OUTPUT_DIR" == *mingw_* ]]; then
      echo "❌ Built MSVC static lib (snappy.lib) instead of MinGW archive (libsnappy.a)." >&2
      exit 1
    fi
    cp "${install_prefix}/lib/snappy.lib" "${OUTPUT_DIR}/"
    built_lib="snappy.lib"
  fi

  # Fallback: copy directly from build tree if install did not produce the library
  if [[ -z "${built_lib:-}" && -f "libsnappy.a" ]]; then
    cp "libsnappy.a" "${OUTPUT_DIR}/"
    strip_archive "${OUTPUT_DIR}/libsnappy.a"
    built_lib="libsnappy.a"
  elif [[ -z "${built_lib:-}" && -f "snappy.lib" ]]; then
    if [[ "$OUTPUT_DIR" == *mingw_* ]]; then
      echo "❌ Built MSVC static lib (snappy.lib) instead of MinGW archive (libsnappy.a)." >&2
      exit 1
    fi
    cp "snappy.lib" "${OUTPUT_DIR}/"
    built_lib="snappy.lib"
  fi
  if [[ -z "${built_lib:-}" ]]; then
    echo "❌ Could not find built snappy static library" >&2
    exit 1
  fi
  popd > /dev/null
  echo "✅ Finished building ${built_lib} into ${OUTPUT_DIR}!"
}

# ---------------------------------------------------------
# Function to Build LZ4
# ---------------------------------------------------------
build_lz4() {
  local tarball="${DOWNLOAD_DIR}/lz4-${LZ4_VER}.tar.gz"
  local src_dir="${DOWNLOAD_DIR}/lz4-${LZ4_VER}"

  echo "Building LZ4 version ${LZ4_VER}..."
  rm -rf "${src_dir}"
  tar xzf "${tarball}" -C "${DOWNLOAD_DIR}" --no-same-owner --no-same-permissions > /dev/null
  local archive="${src_dir}/lib/liblz4.a"
  if [[ "$OUTPUT_DIR" == *mingw_* ]]; then
    # LZ4's Makefile source discovery loses its wildcard quoting with Windows make.
    local build_dir="${src_dir}/build-mingw"
    cmake -S "${src_dir}/build/cmake" -B "$build_dir" -G Ninja \
      -DCMAKE_SYSTEM_NAME=Windows -DCMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY \
      -DCMAKE_C_COMPILER="${CC:-cc}" \
      -DCMAKE_AR="$(build_common::to_tool_path "$(command -v "${AR:-ar}")")" \
      -DCMAKE_RANLIB="$(build_common::to_tool_path "$(command -v "${RANLIB:-ranlib}")")" \
      -DCMAKE_BUILD_TYPE=MinSizeRel -DCMAKE_C_FLAGS_MINSIZEREL="${EXTRA_CFLAGS} ${OPT_CFLAGS}" \
      -DLZ4_BUNDLED_MODE=ON -DLZ4_STATIC_MULTITHREAD=OFF
    cmake --build "$build_dir" --target lz4_static
    archive="${build_dir}/liblz4.a"
  else
    make -C "${src_dir}/lib" CC="${CC:-cc}" clean > /dev/null
    make -C "${src_dir}/lib" CC="${CC:-cc}" AR="${AR:-ar}" RANLIB="${RANLIB:-ranlib}" \
      TARGET_OS=null CFLAGS="${EXTRA_CFLAGS} ${OPT_CFLAGS}" LDFLAGS="${EXTRA_LDFLAGS}" liblz4.a > /dev/null
  fi
  cp "${src_dir}/lib/lz4.h" "${src_dir}/lib/lz4hc.h" "${DEPENDENCY_INCLUDE_DIR}/"
  cp "$archive" "${OUTPUT_DIR}/liblz4.a"
  strip_archive "${OUTPUT_DIR}/liblz4.a"
  echo "✅ Finished building liblz4.a into ${OUTPUT_DIR}!"
}

# ---------------------------------------------------------
# Main Execution Flow
# ---------------------------------------------------------
codec_build_context() {
  local recipe setting tool
  for recipe in buildDependencies.sh build-rocksdb-common.sh; do
    printf '%s=%s\n' "$recipe" "$(compute_sha256 "${SCRIPT_DIR}/${recipe}")"
  done
  for setting in CC CXX AR RANLIB RC STRIP STRIP_BIN CROSS_PREFIX \
      CFLAGS CXXFLAGS CPPFLAGS LDFLAGS OPT_CFLAGS EXTRA_CFLAGS EXTRA_CXXFLAGS EXTRA_LDFLAGS \
      EXTRA_CMAKEFLAGS PLATFORM_CMAKE_FLAGS TOOLCHAIN_FILE SDKROOT MACOSX_DEPLOYMENT_TARGET \
      ANDROID_NDK_ROOT ANDROID_API_LEVEL MINGW_TRIPLE MINGW_SYSROOT MINGW_FALLBACK_SYSROOT \
      MINGW_INCLUDE_DIRECTORIES BZIP2_GCC_BIN_DIR; do
    printf '%s=%s\n' "$setting" "${!setting-}"
  done
  if [[ -f "$TOOLCHAIN_FILE" ]]; then
    printf 'toolchain-file-sha256=%s\n' "$(compute_sha256 "$TOOLCHAIN_FILE")"
  fi
  for tool in "${CC:-cc}" "${CXX:-c++}" "${AR:-ar}" "${RANLIB:-ranlib}" cmake; do
    printf 'tool=%s\n' "$(command -v "$tool" || true)"
    "$tool" --version 2>/dev/null || true
  done
}

codec_outputs_present() {
  local output
  for output in "$@"; do
    [[ -f "$output" && -s "$output" ]] || return 1
  done
}

ensure_codec() {
  local name="$1" version="$2" url="$3" sha256="$4" library="$5" builder="$6"
  shift 6
  local -a outputs=("${OUTPUT_DIR}/${library}" "$@")
  local marker="${OUTPUT_DIR}/.${library}.source"
  local source="${version} ${sha256}"$'\n'"${CODEC_BUILD_CONTEXT}"
  if [[ -f "$marker" && "$(<"$marker")" == "$source" ]] && codec_outputs_present "${outputs[@]}"; then
    echo "${library} already built from ${name}-${version}."
    return
  fi
  download_and_verify "$name" "$version" "$url" "$sha256"
  rm -f -- "$marker" "${outputs[@]}"
  "$builder"
  if ! codec_outputs_present "${outputs[@]}"; then
    echo "Incomplete outputs after building ${name}-${version} in ${OUTPUT_DIR}." >&2
    return 1
  fi
  printf '%s\n' "$source" > "$marker"
}

if is_mingw_build; then
  build_common::require_mingw_bash
fi
CODEC_BUILD_CONTEXT="$(codec_build_context)"

ensure_codec bzip2 "$BZIP2_VER" "$BZIP2_DOWNLOAD_BASE" "$BZIP2_SHA256" libbz2.a build_bzip2 \
  "${DEPENDENCY_INCLUDE_DIR}/bzlib.h"
ensure_codec zlib "$ZLIB_VER" "$ZLIB_DOWNLOAD_BASE" "$ZLIB_SHA256" libz.a build_zlib \
  "${DEPENDENCY_INCLUDE_DIR}/"{zlib,zconf}.h
ensure_codec zstd "$ZSTD_VER" "$ZSTD_DOWNLOAD_BASE" "$ZSTD_SHA256" libzstd.a build_zstd \
  "${DEPENDENCY_INCLUDE_DIR}/"{zstd,zdict,zstd_errors}.h
ensure_codec snappy "$SNAPPY_VER" "$SNAPPY_DOWNLOAD_BASE" "$SNAPPY_SHA256" libsnappy.a build_snappy \
  "${DEPENDENCY_INCLUDE_DIR}/"{snappy,snappy-c,snappy-sinksource,snappy-stubs-public}.h \
  "${OUTPUT_DIR}/deps/snappy/lib/libsnappy.a" \
  "${OUTPUT_DIR}/deps/snappy/lib/cmake/Snappy/"Snappy{Config,ConfigVersion,Targets,Targets-release}.cmake
ensure_codec lz4 "$LZ4_VER" "$LZ4_DOWNLOAD_BASE" "$LZ4_SHA256" liblz4.a build_lz4 \
  "${DEPENDENCY_INCLUDE_DIR}/"{lz4,lz4hc}.h

if is_mingw_build; then
  if [[ "${SKIP_MINGW_SANITIZE:-0}" == "1" ]]; then
    echo "⚠️  Skipping MinGW archive sanitization because SKIP_MINGW_SANITIZE=${SKIP_MINGW_SANITIZE}"
  else
    echo "Sanitizing MinGW archives under ${OUTPUT_DIR}"
    refptr_triple="${TOOLCHAIN_TRIPLE:-${MINGW_TRIPLE:-}}"
    build_common::sanitize_mingw_archives_in_tree "${OUTPUT_DIR}" "$refptr_triple"
    build_common::assert_mingw_archives_sanitized "${OUTPUT_DIR}" "$refptr_triple"
  fi
fi

echo "All dependencies have been successfully built and are located in ${OUTPUT_DIR}!"
