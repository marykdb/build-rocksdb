#!/usr/bin/env bash
set -euo pipefail

repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "${repo_dir}/build.sh"
source "${repo_dir}/scripts/android-ndk.sh"

work="$(mktemp -d)"
trap 'rm -rf -- "$work"' EXIT

[[ "$(HOST_ARCH=x86_64 default_configs_for_host LINUX)" == linuxX64 ]]
[[ "$(HOST_ARCH=aarch64 default_configs_for_host LINUX)" == linuxArm64 ]]

while read -r config triple deployment_target; do
  [[ "$(config_field "$config" apple_target)" == "$triple" ]]
  [[ "$(config_field "$config" cmake_flags)" == *"-DDEPLOYMENT_TARGET=$deployment_target" ]]
done <<'APPLE_TARGETS'
iosArm64 arm64-apple-ios15.0 15.0
iosSimulatorArm64 arm64-apple-ios15.0-simulator 15.0
tvosArm64 arm64-apple-tvos15.0 15.0
tvosSimulatorArm64 arm64-apple-tvos15.0-simulator 15.0
watchosArm64 arm64_32-apple-watchos8.0 8.0
watchosDeviceArm64 arm64-apple-watchos9.0 9.0
watchosSimulatorArm64 arm64-apple-watchos8.0-simulator 8.0
APPLE_TARGETS

(
  BUILD_COMMON_DIR="$work/fingerprint"
  build_dir="$BUILD_COMMON_DIR/build/target"
  mkdir -p "$BUILD_COMMON_DIR/rocksdb" "$build_dir"
  touch "$build_dir/librocksdb.a"

  git() {
    case "$3" in
      rev-parse) printf '%s\n' fake-head ;;
      diff)
        if [[ "$2" == "$BUILD_COMMON_DIR/rocksdb" &&
              "${unreadable_source:-0}" == 1 ]]; then
          return 128
        fi
        ;;
      ls-files) ;;
      *) return 1 ;;
    esac
  }

  build_common::write_build_input_marker "$build_dir"
  build_common::check_existing_artifacts "$build_dir" >/dev/null
  if unreadable_source=1 build_common::check_existing_artifacts "$build_dir" 2>/dev/null; then
    echo "Expected unreadable build inputs to prevent archive reuse" >&2
    exit 1
  fi
  unreadable_source=1 build_common::write_build_input_marker "$build_dir"
  [[ ! -e "$build_dir/.rocksdb-build-input" ]]
)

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
  export HOME="$work/android-home"
  export ANDROID_HOME="$work/sdk" ANDROID_SDK_ROOT="$work/sdk"
  export ANDROID_NDK_ROOT="$work/sdk/ndk/26.3.11579264" ANDROID_NDK_HOME="$work/sdk/ndk/26.3.11579264"
  export ANDROID_NDK_REVISION=27.3.13750724
  sdk_ndk="$ANDROID_HOME/ndk/$ANDROID_NDK_REVISION"
  mkdir -p "$ANDROID_NDK_ROOT" "$sdk_ndk"
  printf 'Pkg.Revision = 26.3.11579264\n' > "$ANDROID_NDK_ROOT/source.properties"
  printf 'Pkg.Revision = %s\n' "$ANDROID_NDK_REVISION" > "$sdk_ndk/source.properties"
  [[ "$(android_resolve_ndk_root)" == "$sdk_ndk" ]]

  # The runner can have the pinned NDK even when sdkmanager is not on PATH.
  sdkmanager="$ANDROID_HOME/cmdline-tools/latest/bin/sdkmanager"
  mkdir -p "${sdkmanager%/*}"
  cat > "$sdkmanager" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
[[ "$#" == 3 && "$1" == "--sdk_root=$ANDROID_HOME" && "$2" == --install && "$3" == "ndk;$ANDROID_NDK_REVISION" ]]
touch "$ANDROID_HOME/sdkmanager-called"
ndk="$ANDROID_HOME/ndk/$ANDROID_NDK_REVISION"
mkdir -p "$ndk"
printf 'Pkg.Revision = %s\n' "${TEST_INSTALLED_NDK_REVISION:-$ANDROID_NDK_REVISION}" > "$ndk/source.properties"
SH
  chmod +x "$sdkmanager"
  [[ "$(android_ensure_pinned_ndk)" == "$sdk_ndk" ]]
  [[ ! -e "$ANDROID_HOME/sdkmanager-called" ]]

  # An installed manager outside PATH can restore a missing pinned revision.
  rm "$sdk_ndk/source.properties"
  [[ "$(PATH=/usr/bin:/bin android_ensure_pinned_ndk)" == "$sdk_ndk" ]]
  [[ -f "$ANDROID_HOME/sdkmanager-called" ]]
  [[ "$(_android_ndk_revision "$sdk_ndk")" == "$ANDROID_NDK_REVISION" ]]

  # SDK Manager can use a version-numbered command-line tools directory.
  mkdir -p "$ANDROID_HOME/cmdline-tools/22.0/bin"
  mv "$sdkmanager" "$ANDROID_HOME/cmdline-tools/22.0/bin/sdkmanager"
  rm "$sdk_ndk/source.properties" "$ANDROID_HOME/sdkmanager-called"
  [[ "$(PATH=/usr/bin:/bin android_ensure_pinned_ndk)" == "$sdk_ndk" ]]
  [[ -f "$ANDROID_HOME/sdkmanager-called" ]]

  rm "$sdk_ndk/source.properties"
  if TEST_INSTALLED_NDK_REVISION=26.3.11579264 android_ensure_pinned_ndk > "$work/ndk-install-error" 2>&1; then
    echo "Expected the install to reject an unexpected NDK revision" >&2
    exit 1
  fi
  grep -Fq "Android NDK $ANDROID_NDK_REVISION is required" "$work/ndk-install-error"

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
