#!/usr/bin/env bash
set -euo pipefail

source "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/build.sh"

PROJECT_ROOT="$(mktemp -d)"
trap 'rm -rf "$PROJECT_ROOT"' EXIT
lib="$PROJECT_ROOT/build/lib/macos_arm64"
include="$PROJECT_ROOT/build/include/rocksdb"
mkdir -p "$lib/rocksdb-build" "$include"
printf 'header\n' > "$include/c.h"
printf 'engine\n' > "$lib/rocksdb-build/librocksdb.a"
for codec in bz2 lz4 z zstd snappy; do
    printf '%s\n' "$codec" > "$lib/lib$codec.a"
done

package_artifacts macosArm64
archive="$PROJECT_ROOT/build/archives/rocksdb-macos-arm64.zip"
test "$(unzip -p "$archive" lib/librocksdb.a)" = engine
check_before="$(shasum -a 256 "$archive")"

rm "$lib/libsnappy.a"
if package_artifacts macosArm64; then
    echo "Packaged an incomplete bundle" >&2
    exit 1
fi
test "$(shasum -a 256 "$archive")" = "$check_before"
echo 'Native package layout tests passed.'
