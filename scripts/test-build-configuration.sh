#!/usr/bin/env bash
set -euo pipefail

repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "${repo_dir}/build.sh"
source "${repo_dir}/scripts/android-ndk.sh"

work="$(mktemp -d)"
trap 'rm -rf -- "$work"' EXIT

[[ "$(HOST_ARCH=x86_64 default_configs_for_host LINUX)" == linuxX64 ]]
[[ "$(HOST_ARCH=aarch64 default_configs_for_host LINUX)" == linuxArm64 ]]

(
  unset CC CXX AR RANLIB
  mkdir "$work/tools"
  cat > "$work/tools/compiler" <<'SH'
#!/usr/bin/env bash
case "${0##*/}" in
  aarch64-*) echo aarch64-linux-gnu ;;
  *) echo x86_64-linux-gnu ;;
esac
SH
  chmod +x "$work/tools/compiler"
  for tool in aarch64-linux-gnu-{gcc,g++,ar,ranlib} host-gcc; do
    ln -s compiler "$work/tools/$tool"
  done
  export PATH="$work/tools:$PATH"
  build_common::setup_linux_toolchain arm64 x86_64
  [[ "$CC" == "$work/tools/aarch64-linux-gnu-gcc" ]]
  [[ "$AR" == "$work/tools/aarch64-linux-gnu-ar" ]]
  if CC="$work/tools/host-gcc" build_common::setup_linux_toolchain arm64 x86_64 > "$work/compiler-error" 2>&1; then
    echo "Expected an x86_64 compiler to be rejected for the ARM64 target" >&2
    exit 1
  fi
  grep -Fq 'targets x86_64-linux-gnu' "$work/compiler-error"
)

(
  export ANDROID_HOME="$work/sdk" ANDROID_SDK_ROOT="$work/sdk"
  export ANDROID_NDK_ROOT="$work/sdk/ndk/26.3.11579264" ANDROID_NDK_HOME="$work/sdk/ndk/26.3.11579264"
  export ANDROID_NDK_REVISION=27.3.13750724
  sdk_ndk="$ANDROID_HOME/ndk/$ANDROID_NDK_REVISION"
  mkdir -p "$ANDROID_NDK_ROOT" "$sdk_ndk"
  printf 'Pkg.Revision = 26.3.11579264\n' > "$ANDROID_NDK_ROOT/source.properties"
  printf 'Pkg.Revision = %s\n' "$ANDROID_NDK_REVISION" > "$sdk_ndk/source.properties"
  [[ "$(android_resolve_ndk_root)" == "$sdk_ndk" ]]

  if ANDROID_NDK_REVISION=999.0.0 android_resolve_ndk_root > "$work/ndk-error" 2>&1; then
    echo "Expected a missing pinned NDK revision to fail without falling back" >&2
    exit 1
  fi
  grep -Fq 'Android NDK 999.0.0 is required' "$work/ndk-error"

  unset ANDROID_NDK_REVISION
  export ANDROID_NDK_VERSION=r26d ANDROID_NDK_CACHE_DIR="$work/ndk-cache"
  mkdir -p "$ANDROID_NDK_CACHE_DIR/android-ndk-r26d"
  [[ "$(android_resolve_ndk_root)" == "$ANDROID_NDK_CACHE_DIR/android-ndk-r26d" ]]
)

if (( BASH_VERSINFO[0] < 4 || (BASH_VERSINFO[0] == 4 && BASH_VERSINFO[1] < 4) )); then
  if HOST_PLATFORM=MAC ensure_valid_config mingwX64 > "$work/bash-error" 2>&1; then
    echo "Expected system Bash to reject MinGW before configuring the build" >&2
    exit 1
  fi
  grep -Fq 'require Bash 4.4 or newer' "$work/bash-error"
else
  build_common::load_mingw_sanitizer
fi

echo 'Build configuration tests passed.'
