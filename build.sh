#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$SCRIPT_DIR"

# shellcheck source=./build-rocksdb-common.sh
source "${PROJECT_ROOT}/build-rocksdb-common.sh"

usage() {
  cat <<'USAGE'
Usage: ./build.sh [OPTIONS] [CONFIG ...]

Builds RocksDB artifacts using the repository's shell scripts.
When no CONFIG values are provided, all configurations for the current host are built.

Options:
  --list                     List available build configurations and exit.
  -h, --help                 Show this help message and exit.

Configs:
  linuxX64, linuxArm64, mingwX64, mingwArm64,
  macosX64, macosArm64, iosArm64, iosSimulatorArm64,
  watchosArm64, watchosDeviceArm64, watchosSimulatorArm64,
  tvosArm64, tvosSimulatorArm64,  androidNativeArm32, androidNativeArm64,
  androidNativeX86, androidNativeX64
USAGE
}

fail() {
  printf '%b\n' "$*" >&2
  exit 1
}

resolve_host() {
  local uname_s
  uname_s="$(uname -s)"
  case "$uname_s" in
    Linux*) echo "LINUX" ;;
    Darwin*) echo "MAC" ;;
    MINGW*|MSYS*|CYGWIN*) echo "WINDOWS" ;;
    *) fail "Unsupported host platform: $uname_s" ;;
  esac
}

HOST_PLATFORM="$(resolve_host)"
HOST_ARCH="$(uname -m | tr '[:upper:]' '[:lower:]')"

MINIMUM_CMAKE_VERSION="3.12.0"
BOOTSTRAP_CMAKE_VERSION="3.27.9"

version_ge() {
  local lhs="$1"
  local rhs="$2"
  IFS='.' read -r -a lhs_parts <<<"${lhs}"
  IFS='.' read -r -a rhs_parts <<<"${rhs}"
  local length=${#lhs_parts[@]}
  if (( ${#rhs_parts[@]} > length )); then
    length=${#rhs_parts[@]}
  fi
  for ((i = 0; i < length; ++i)); do
    local lhs_val="${lhs_parts[i]:-0}"
    local rhs_val="${rhs_parts[i]:-0}"
    if (( lhs_val > rhs_val )); then
      return 0
    fi
    if (( lhs_val < rhs_val )); then
      return 1
    fi
  done
  return 0
}

detect_cmake_version() {
  if ! command -v cmake >/dev/null 2>&1; then
    printf ''
    return
  fi
  local version_line
  version_line="$(cmake --version 2>/dev/null | head -n 1 || true)"
  printf '%s' "${version_line##* }"
}

ensure_modern_cmake() {
  local current_version
  current_version="$(detect_cmake_version)"
  if [[ -n "$current_version" ]] && version_ge "$current_version" "$MINIMUM_CMAKE_VERSION"; then
    return
  fi

  if [[ -n "$current_version" ]]; then
    echo "Detected CMake ${current_version}, which is older than required ${MINIMUM_CMAKE_VERSION}." >&2
  else
    echo "CMake executable not found in PATH." >&2
  fi

  local bootstrap_dir="${PROJECT_ROOT}/build/tools"
  local install_dir="${bootstrap_dir}/cmake-${BOOTSTRAP_CMAKE_VERSION}"
  local cmake_bin="${install_dir}/bin/cmake"
  if [[ -x "$cmake_bin" ]]; then
    export PATH="${install_dir}/bin:${PATH}"
    return
  fi

  mkdir -p "$bootstrap_dir"

  if [[ "$HOST_PLATFORM" != "LINUX" ]]; then
    fail "CMake >= ${MINIMUM_CMAKE_VERSION} is required. Please install a modern CMake before running build.sh."
  fi

  local arch bundle archive sha url
  arch="$(uname -m | tr '[:upper:]' '[:lower:]')"
  case "$arch" in
    x86_64|amd64)
      bundle="linux-x86_64"
      archive="cmake-${BOOTSTRAP_CMAKE_VERSION}-${bundle}.tar.gz"
      sha="72b01478eeb312bf1a0136208957784fe55a7b587f8d9f9142a7fc9b0b9e9a28"
      ;;
    aarch64|arm64)
      bundle="linux-aarch64"
      archive="cmake-${BOOTSTRAP_CMAKE_VERSION}-${bundle}.tar.gz"
      sha="11bf3d30697df465cdf43664a9473a586f010c528376a966fd310a3a22082461"
      ;;
    *)
      fail "Unsupported Linux architecture '${arch}' for bundled CMake. Install CMake >= ${MINIMUM_CMAKE_VERSION} manually."
      ;;
  esac

  url="https://github.com/Kitware/CMake/releases/download/v${BOOTSTRAP_CMAKE_VERSION}/${archive}"
  local download_path="${bootstrap_dir}/${archive}"
  echo "Bootstrapping CMake ${BOOTSTRAP_CMAKE_VERSION} (${bundle}) from ${url}" >&2
  curl --fail --location --silent --show-error "$url" --output "$download_path"
  echo "${sha}  ${download_path}" | sha256sum --check --status

  local extract_dir
  extract_dir="${bootstrap_dir}/cmake-${BOOTSTRAP_CMAKE_VERSION}-${bundle}"
  rm -rf "$extract_dir" "$install_dir"
  tar -C "$bootstrap_dir" -xzf "$download_path"
  mv "${bootstrap_dir}/cmake-${BOOTSTRAP_CMAKE_VERSION}-${bundle}" "$install_dir"
  rm -f "$download_path"

  export PATH="${install_dir}/bin:${PATH}"
}

declare -a CONFIG_IDS=()
declare -a CONFIG_KEYS=()
declare -a CONFIG_VALUES=()

register_config() {
  local id="$1"
  shift
  CONFIG_IDS+=("$id")
  while [[ $# -gt 0 ]]; do
    local field="$1"
    local value="$2"
    CONFIG_KEYS+=("$id:$field")
    CONFIG_VALUES+=("$value")
    shift 2
  done
}

register_config \
  linuxX64 \
  host LINUX \
  output_dir linux_x86_64 \
  build_script buildRocksdbLinux.sh \
  build_args "--arch=x86_64" \
  artifact "rocksdb-linux-x86_64.zip" \
  extra_cflags "-m64"

register_config \
  linuxArm64 \
  host LINUX \
  output_dir linux_arm64 \
  build_script buildRocksdbLinux.sh \
  build_args "--arch=arm64" \
  artifact "rocksdb-linux-arm64.zip" \
  extra_cflags "-march=armv8-a"

register_config \
  mingwX64 \
  host "LINUX|WINDOWS|MAC" \
  output_dir mingw_x86_64 \
  build_script buildRocksdbMinGW.sh \
  build_args "--arch=x86_64" \
  artifact "rocksdb-mingw-x86_64.zip" \
  cmake_flags "-DCMAKE_SYSTEM_NAME=Windows -DCMAKE_SYSTEM_PROCESSOR=x86_64" \

register_config \
  mingwArm64 \
  host "LINUX|WINDOWS|MAC" \
  output_dir mingw_arm64 \
  build_script buildRocksdbMinGW.sh \
  build_args "--arch=arm64" \
  artifact "rocksdb-mingw-arm64.zip" \
  cmake_flags "-DCMAKE_SYSTEM_NAME=Windows -DCMAKE_SYSTEM_PROCESSOR=ARM64" \

macos_min_version="$(build_common::apple_deployment_target macos)"
ios_min_version="$(build_common::apple_deployment_target ios)"
tvos_min_version="$(build_common::apple_deployment_target tvos)"
watchos_min_version="$(build_common::apple_deployment_target watchos arm64_32)"
watchos_device_min_version="$(build_common::apple_deployment_target watchos arm64)"

register_config \
  macosX64 \
  host MAC \
  output_dir macos_x86_64 \
  build_script buildRocksdbApple.sh \
  build_args "--platform=macos --arch=x86_64" \
  artifact "rocksdb-macos-x86_64.zip" \
  apple_arch x86_64 \
  apple_target "x86_64-apple-macos${macos_min_version}" \
  cmake_flags "-DPLATFORM=OS64 -DCMAKE_OSX_DEPLOYMENT_TARGET=${macos_min_version}" \

register_config \
  macosArm64 \
  host MAC \
  output_dir macos_arm64 \
  build_script buildRocksdbApple.sh \
  build_args "--platform=macos --arch=arm64" \
  artifact "rocksdb-macos-arm64.zip" \
  apple_arch arm64 \
  apple_target "arm64-apple-macos${macos_min_version}" \
  cmake_flags "-DPLATFORM=MAC -DCMAKE_OSX_DEPLOYMENT_TARGET=${macos_min_version}" \

register_config \
  iosArm64 \
  host MAC \
  output_dir ios_arm64 \
  build_script buildRocksdbApple.sh \
  build_args "--platform=ios --arch=arm64" \
  artifact "rocksdb-ios-arm64.zip" \
  apple_arch arm64 \
  apple_target "arm64-apple-ios${ios_min_version}" \
  apple_sdk iphoneos \
  cmake_flags "-DPLATFORM=OS64 -DDEPLOYMENT_TARGET=${ios_min_version}" \

register_config \
  iosSimulatorArm64 \
  host MAC \
  output_dir ios_simulator_arm64 \
  build_script buildRocksdbApple.sh \
  build_args "--platform=ios --simulator --arch=arm64" \
  artifact "rocksdb-ios-simulator-arm64.zip" \
  apple_arch arm64 \
  apple_target "arm64-apple-ios${ios_min_version}-simulator" \
  apple_sdk iphonesimulator \
  cmake_flags "-DPLATFORM=SIMULATORARM64 -DDEPLOYMENT_TARGET=${ios_min_version}" \

register_config \
  watchosArm64 \
  host MAC \
  output_dir watchos_arm64_32 \
  build_script buildRocksdbApple.sh \
  build_args "--platform=watchos --arch=arm64_32" \
  artifact "rocksdb-watchos-arm64.zip" \
  apple_arch arm64_32 \
  apple_target "arm64_32-apple-watchos${watchos_min_version}" \
  apple_sdk watchos \
  cmake_flags "-DPLATFORM=WATCHOS -DARCHS=arm64_32 -DDEPLOYMENT_TARGET=${watchos_min_version}" \

register_config \
  watchosDeviceArm64 \
  host MAC \
  output_dir watchos_arm64 \
  build_script buildRocksdbApple.sh \
  build_args "--platform=watchos --arch=arm64" \
  artifact "rocksdb-watchos-device-arm64.zip" \
  apple_arch arm64 \
  apple_target "arm64-apple-watchos${watchos_device_min_version}" \
  apple_sdk watchos \
  cmake_flags "-DPLATFORM=WATCHOS -DARCHS=arm64 -DDEPLOYMENT_TARGET=${watchos_device_min_version}" \

register_config \
  watchosSimulatorArm64 \
  host MAC \
  output_dir watchos_simulator_arm64 \
  build_script buildRocksdbApple.sh \
  build_args "--platform=watchos --simulator --arch=arm64" \
  artifact "rocksdb-watchos-simulator-arm64.zip" \
  apple_arch arm64 \
  apple_target "arm64-apple-watchos${watchos_min_version}-simulator" \
  apple_sdk watchsimulator \
  cmake_flags "-DPLATFORM=SIMULATORARM64_WATCHOS -DARCHS=arm64 -DDEPLOYMENT_TARGET=${watchos_min_version}" \

register_config \
  tvosArm64 \
  host MAC \
  output_dir tvos_arm64 \
  build_script buildRocksdbApple.sh \
  build_args "--platform=tvos --arch=arm64" \
  artifact "rocksdb-tvos-arm64.zip" \
  apple_arch arm64 \
  apple_target "arm64-apple-tvos${tvos_min_version}" \
  apple_sdk appletvos \
  cmake_flags "-DPLATFORM=TVOS -DARCHS=arm64 -DDEPLOYMENT_TARGET=${tvos_min_version}" \

register_config \
  tvosSimulatorArm64 \
  host MAC \
  output_dir tvos_simulator_arm64 \
  build_script buildRocksdbApple.sh \
  build_args "--platform=tvos --simulator --arch=arm64" \
  artifact "rocksdb-tvos-simulator-arm64.zip" \
  apple_arch arm64 \
  apple_target "arm64-apple-tvos${tvos_min_version}-simulator" \
  apple_sdk appletvsimulator \
  cmake_flags "-DPLATFORM=SIMULATORARM64_TVOS -DARCHS=arm64 -DDEPLOYMENT_TARGET=${tvos_min_version}" \

register_config \
  androidNativeArm32 \
  host "LINUX|MAC" \
  output_dir android_arm32 \
  build_script buildRocksdbAndroid.sh \
  build_args "--arch=arm32" \
  artifact "rocksdb-android-arm32.zip" \

register_config \
  androidNativeArm64 \
  host "LINUX|MAC" \
  output_dir android_arm64 \
  build_script buildRocksdbAndroid.sh \
  build_args "--arch=arm64" \
  artifact "rocksdb-android-arm64.zip" \

register_config \
  androidNativeX86 \
  host "LINUX|MAC" \
  output_dir android_x86 \
  build_script buildRocksdbAndroid.sh \
  build_args "--arch=x86" \
  artifact "rocksdb-android-x86.zip" \

register_config \
  androidNativeX64 \
  host "LINUX|MAC" \
  output_dir android_x64 \
  build_script buildRocksdbAndroid.sh \
  build_args "--arch=x64" \
  artifact "rocksdb-android-x64.zip" \

default_configs_for_host() {
  case "$1" in
    LINUX)
      case "$HOST_ARCH" in
        x86_64|amd64) echo "linuxX64" ;;
        aarch64|arm64) echo "linuxArm64" ;;
      esac
      ;;
    MAC) echo "macosX64 macosArm64 iosArm64 iosSimulatorArm64 watchosArm64 watchosDeviceArm64 watchosSimulatorArm64 tvosArm64 tvosSimulatorArm64" ;;
    WINDOWS) echo "mingwX64 mingwArm64" ;;
    *) echo "" ;;
  esac
}

config_exists() {
  local config="$1"
  [[ -n "$(config_field "$config" host)" ]]
}

config_field() {
  local search_key="$1:$2"
  local idx
  for idx in "${!CONFIG_KEYS[@]}"; do
    if [[ "${CONFIG_KEYS[$idx]}" == "$search_key" ]]; then
      echo "${CONFIG_VALUES[$idx]}"
      return
    fi
  done
  echo ""
}

config_hosts_field() {
  config_field "$1" host
}

config_supports_host() {
  local config="$1"
  local host="$2"
  local field
  field="$(config_hosts_field "$config")"
  if [[ -z "$field" ]]; then
    echo "false"
    return
  fi
  if [[ "$field" == "ANY" ]]; then
    echo "true"
    return
  fi
  IFS='|' read -r -a allowed <<< "$field"
  for value in "${allowed[@]}"; do
    if [[ "$value" == "$host" ]]; then
      echo "true"
      return
    fi
  done
  echo "false"
}

list_configs() {
  echo "Available configurations:"
  for config in "${CONFIG_IDS[@]}"; do
    printf "  %-18s (host: %s)\n" "$config" "$(config_field "$config" host)"
  done
}

ensure_valid_config() {
  local config="$1"
  if ! config_exists "$config"; then
    fail "Unknown configuration: $config"
  fi
  if [[ "$(config_supports_host "$config" "$HOST_PLATFORM")" != "true" ]]; then
    fail "Skipping $config because it requires host $(config_host "$config")"
  fi
  case "$config" in
    linuxX64) (build_common::setup_linux_toolchain x86_64 "$HOST_ARCH") ;;
    linuxArm64) (build_common::setup_linux_toolchain arm64 "$HOST_ARCH") ;;
    mingw*) build_common::require_mingw_bash ;;
  esac
}

config_host() {
  config_field "$1" host
}

config_output_directory() {
  config_field "$1" output_dir
}

config_build_script() {
  config_field "$1" build_script
}

config_build_args() {
  config_field "$1" build_args
}

resolve_sdk_path() {
  local sdk="$1"
  if [[ "$HOST_PLATFORM" != "MAC" ]]; then
    echo ""
    return
  fi
  case "$sdk" in
    iphoneos) xcrun --sdk iphoneos --show-sdk-path ;;
    iphonesimulator) xcrun --sdk iphonesimulator --show-sdk-path ;;
    watchos) xcrun --sdk watchos --show-sdk-path ;;
    watchsimulator) xcrun --sdk watchsimulator --show-sdk-path ;;
    appletvos) xcrun --sdk appletvos --show-sdk-path ;;
    appletvsimulator) xcrun --sdk appletvsimulator --show-sdk-path ;;
    "") echo "" ;;
    *) fail "Unknown SDK: $sdk" ;;
  esac
}

config_extra_cflags() {
  local config="$1"
  local cflags
  cflags="$(config_field "$config" extra_cflags)"
  if [[ -n "$cflags" ]]; then
    echo "$cflags"
    return
  fi

  local apple_arch apple_target apple_sdk
  apple_arch="$(config_field "$config" apple_arch)"
  apple_target="$(config_field "$config" apple_target)"
  apple_sdk="$(config_field "$config" apple_sdk)"

  if [[ -n "$apple_arch" && -n "$apple_target" ]]; then
    local flags="-arch $apple_arch -target $apple_target"
    if [[ -n "$apple_sdk" ]]; then
      local sdk_path
      sdk_path="$(resolve_sdk_path "$apple_sdk")"
      flags+=" -isysroot $sdk_path"
    fi
    echo "$flags"
    return
  fi

  echo ""
}

config_extra_cmakeflags() {
  config_field "$1" cmake_flags
}

config_artifact_name() {
  config_field "$1" artifact
}

config_is_mingw() {
  case "$1" in
    mingw*) return 0 ;;
    *) return 1 ;;
  esac
}

config_mingw_triple() {
  case "$1" in
    mingwX64) echo "x86_64-w64-mingw32" ;;
    mingwArm64) echo "aarch64-w64-mingw32" ;;
    *) echo "" ;;
  esac
}

prepare_headers() {
  local include_src="$PROJECT_ROOT/rocksdb/include"
  local include_dest="$PROJECT_ROOT/build/include/rocksdb"
  if [[ ! -d "$include_src" ]]; then
    fail "Missing rocksdb/include directory. Ensure the RocksDB submodule is initialized.\nTry running: git submodule update --init --recursive"
  fi
  rm -rf "$include_dest"
  mkdir -p "$include_dest"
  cp -R "$include_src/." "$include_dest"
}

build_dependencies() {
  local config="$1"
  local output_dir
  output_dir="$(config_output_directory "$config")"
  local extra_cflags extra_cmakeflags
  extra_cflags="$(config_extra_cflags "$config")"
  extra_cmakeflags="$(config_extra_cmakeflags "$config")"

  local -a args=(
    bash "$PROJECT_ROOT/buildDependencies.sh"
    --output-dir "$PROJECT_ROOT/build/lib/${output_dir}"
  )

  if [[ -n "$extra_cflags" ]]; then
    args+=("--extra-cflags" "$extra_cflags")
  fi
  if [[ -n "$extra_cmakeflags" ]]; then
    args+=("--extra-cmakeflags" "$extra_cmakeflags")
  fi

  "${args[@]}"
}

run_build_script() {
  local config="$1"
  local script
  script="$(config_build_script "$config")"
  if [[ -z "$script" ]]; then
    fail "No build script defined for $config"
  fi
  local args_string
  args_string="$(config_build_args "$config")"
  local -a script_args=()
  if [[ -n "$args_string" ]]; then
    # shellcheck disable=SC2206
    script_args=($args_string)
  fi
  bash "$PROJECT_ROOT/${script}" "${script_args[@]}"
}

package_artifacts() (
  local config="$1"
  local output_dir
  output_dir="$(config_output_directory "$config")"
  local artifact
  artifact="$(config_artifact_name "$config")"
  local include_base="$PROJECT_ROOT/build/include"
  local lib_base="$PROJECT_ROOT/build/lib/${output_dir}"

  [[ -d "$include_base" ]] || fail "Expected include directory $include_base not found"
  [[ -d "$lib_base" ]] || fail "Expected library directory $lib_base not found"

  local engine="$lib_base/librocksdb.a"
  if [[ ! -s "$engine" ]]; then
    engine="$lib_base/rocksdb-build/librocksdb.a"
  fi
  [[ -s "$engine" ]] || fail "RocksDB static library not found in $lib_base"

  if config_is_mingw "$config"; then
    if [[ "${SKIP_MINGW_SANITIZE:-0}" != "1" ]]; then
      build_common::assert_mingw_archives_sanitized "$lib_base" "$(config_mingw_triple "$config")"
    else
      echo "⚠️  Skipping MinGW archive validation because SKIP_MINGW_SANITIZE=${SKIP_MINGW_SANITIZE}" >&2
    fi
  fi

  local archive_dir="$PROJECT_ROOT/build/archives"
  mkdir -p "$archive_dir"
  local staging
  staging="$(mktemp -d "$archive_dir/.rocksdb-package.XXXXXX")"
  trap 'rm -rf "$staging"' EXIT

  mkdir -p "$staging/include" "$staging/lib"

  while IFS= read -r -d '' header; do
    local rel dest
    rel="${header#${include_base}/}"
    dest="$staging/include/${rel}"
    mkdir -p "$(dirname "$dest")"
    cp "$header" "$dest"
  done < <(find "$include_base" -type f \( -name '*.h' -o -name '*.hh' -o -name '*.hpp' -o -name '*.hxx' -o -name '*.inc' -o -name '*.ipp' \) -print0)

  while IFS= read -r -d '' libfile; do
    local rel dest
    rel="${libfile#${lib_base}/}"
    dest="$staging/lib/${rel}"
    mkdir -p "$(dirname "$dest")"
    cp "$libfile" "$dest"
  done < <(find "$lib_base" -maxdepth 1 -type f -name '*.a' ! -name librocksdb.a -print0)

  cp "$engine" "$staging/lib/librocksdb.a"
  local codec
  for codec in bz2 lz4 z zstd snappy; do
    [[ -s "$staging/lib/lib${codec}.a" ]] || fail "Missing or empty lib${codec}.a in $lib_base"
  done
  if [[ ! -s "$staging/include/c.h" && ! -s "$staging/include/rocksdb/c.h" &&
        ! -s "$staging/include/rocksdb/rocksdb/c.h" ]]; then
    fail "RocksDB C header not found in $include_base"
  fi

  case "$config" in
    androidNative*)
      (
        # Kotlin/Native's Android linker predates the producer's C++ runtime.
        # Compile that runtime and the codec archives into one ELF object.
        source "${PROJECT_ROOT}/scripts/android-ndk.sh"
        setup_android_ndk_toolchain "$output_dir" "${ANDROID_API_LEVEL:-21}"
        cd "$staging/lib"
        tools_dir="$(dirname "$CC")"
        cpp_runtime="$("$CXX" -print-file-name=libc++_static.a)"
        cpp_abi="$("$CXX" -print-file-name=libc++abi.a)"
        compiler_runtime="$("$CXX" -print-libgcc-file-name)"
        # Supply newer C++ entry points while keeping Kotlin/Native's existing
        # definitions authoritative for symbols present in both runtimes.
        "$tools_dir/ld.lld" -r --whole-archive "$cpp_runtime" "$cpp_abi" \
          --no-whole-archive -o cpp-runtime-fallback.o
        "$tools_dir/llvm-objcopy" --weaken cpp-runtime-fallback.o
        if [[ "$config" == androidNativeArm32 ]]; then
          # Kotlin/Native also links libgcc on ARM32. Its archive members can
          # define several helpers already supplied by NDK compiler-rt.
          cp "$compiler_runtime" compiler-runtime-fallback.a
          "$tools_dir/llvm-objcopy" --weaken compiler-runtime-fallback.a
          compiler_runtime="compiler-runtime-fallback.a"
        fi
        "$tools_dir/ld.lld" -r --whole-archive \
          librocksdb.a libbz2.a liblz4.a libz.a libzstd.a libsnappy.a \
          --no-whole-archive cpp-runtime-fallback.o "$compiler_runtime" \
          -o rocksdb-with-runtime.o
        "$AR" rcs librocksdb-combined.a rocksdb-with-runtime.o
        mv librocksdb-combined.a librocksdb.a
        rm -f rocksdb-with-runtime.o cpp-runtime-fallback.o compiler-runtime-fallback.a
      )
      ;;
    linux*)
      (
        # Resolve the engine's C++ ABI and any compiler helpers using the
        # same toolchain that built the engine.
        compiler="$(sed -n 's/^CMAKE_CXX_COMPILER:[^=]*=//p' "$lib_base/CMakeCache.txt")"
        archive_tool="$(sed -n 's/^CMAKE_AR:[^=]*=//p' "$lib_base/CMakeCache.txt")"
        cd "$staging/lib"
        cp "$("$compiler" -print-file-name=libstdc++.a)" rocksdb-cxx-runtime.a
        cp "$("$compiler" -print-file-name=libgcc.a)" rocksdb-compiler-runtime.a
        printf '%s\n' 'CREATE librocksdb-combined.a' 'ADDLIB librocksdb.a' \
          'ADDLIB rocksdb-cxx-runtime.a' 'ADDLIB rocksdb-compiler-runtime.a' 'SAVE' 'END' |
          "$archive_tool" -M
        mv librocksdb-combined.a librocksdb.a
        rm rocksdb-cxx-runtime.a rocksdb-compiler-runtime.a
      )
      ;;
  esac

  local archive_path="$archive_dir/$artifact"
  if ! (cd "$staging" && cmake -E tar cf bundle.zip --format=zip include lib); then
    fail "Failed to create archive $archive_path"
  fi
  mv -f "$staging/bundle.zip" "$archive_path"
)

build_config() {
  local config="$1"
  echo "=============================="
  echo "Building configuration: $config"
  echo "=============================="

  build_dependencies "$config"
  run_build_script "$config"
  package_artifacts "$config"
  echo "✅ Completed $config"
}

main() {
  local positional=()
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --list)
        list_configs
        exit 0
        ;;
      -h|--help)
        usage
        exit 0
        ;;
      --*)
        usage >&2
        fail "Unknown option: $1"
        ;;
      *)
        positional+=("$1")
        shift
        ;;
    esac
  done

  if [[ ${#positional[@]} -eq 0 ]]; then
    local defaults
    defaults="$(default_configs_for_host "$HOST_PLATFORM")"
    if [[ -z "$defaults" ]]; then
      fail "No builds are defined for $HOST_PLATFORM hosts"
    fi
    read -r -a positional <<< "$defaults"
  fi

  for config in "${positional[@]}"; do
    ensure_valid_config "$config"
  done

  ensure_modern_cmake
  prepare_headers

  for config in "${positional[@]}"; do
    build_config "$config"
  done
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
fi
