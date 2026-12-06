# RocksDB native builds for Maryk

This repository builds and publishes static RocksDB bundles for Kotlin/Native.
Each ZIP contains the RocksDB headers under `include/`, plus the engine and
compression libraries under `lib/`. The headers and libraries come from the
same build and should be used together.

## Use a published bundle

Choose the archive for your target OS, architecture and ABI. For Apple
platforms, use the archive for the device or simulator you are linking for.
The watchOS `watchosArm64` configuration uses the `arm64_32` ABI.
The `watchosDeviceArm64` configuration uses `arm64`.
From RocksDB 11.14, the iOS and tvOS bundles target version 15 or later.
The watchOS minimum is version 8 for `arm64_32` and the simulator, and version 9
for `watchosDeviceArm64`.
File names, available targets and SHA-256 digests are listed with each release.
See the [published bundles](https://github.com/marykdb/build-rocksdb/releases).

RocksDB Multiplatform selects and verifies the bundles through its Native
Gradle configuration. JVM and Android JNI dependencies have their own artifact
versions. See the [RocksDB Multiplatform project](https://github.com/marykdb/rocksdb-multiplatform).

## Build locally

From the repository root, initialize the RocksDB source and list the build
configurations with their supported hosts.

```bash
git submodule update --init --recursive
./build.sh --list
```

Pass a configuration to build just that target. On macOS, install CMake and
Ninja and make sure `xcrun` can find the macOS SDK from the Apple developer
tools. For example, build the macOS ARM64 bundle with the following command.

```bash
./build.sh macosArm64
```

Running `./build.sh` without a target selects the defaults for your host.
On Linux, this builds the host architecture. For a Linux cross-build, select
the target explicitly and install its compiler and archive tools first.
The build script compiles the codec dependencies, runs the platform build and
writes the bundle to `build/archives/`. The release workflow shows the build
commands and checks used for each published target. See the
[build and release workflow](.github/workflows/build-rocksdb.yml).

## Maintainer guides

- [RocksDB fork and release compatibility](docs/rocksdb-fork.md) explains what
  the submodule pins and how to verify an update.
- [C wrappers for the common Kotlin API](docs/common-api-c-wrappers.md)
  describes the C bridge, its ownership rules and how to maintain it.
- [Windows builds with MinGW](docs/mingw-build-options.md) covers toolchain
  compatibility, linker checks and Unicode paths.
