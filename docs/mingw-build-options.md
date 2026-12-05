# Windows builds with MinGW

The MinGW bundles are static Windows libraries for native consumers. The
compiler, C++ runtime and sysroot must be compatible with the consumer's linker.
Use the release workflow as the reference for the Windows toolchain setup.
See the [build and release workflow](../.github/workflows/build-rocksdb.yml).

## Build a bundle

List the available MinGW configurations and hosts with `./build.sh --list`.
Use Bash 4.4 or newer for MinGW builds and archive checks. On macOS, put a
current Bash on `PATH` before running the build with a compatible toolchain.

```bash
./build.sh mingwX64
```

On Windows, the [Windows build script](../rdb-win.sh) prepares the x64 toolchain
and invokes the same target. The build orchestrator packages the engine,
headers and codec libraries together.

## Diagnose linker problems

Some MinGW object files contain `.refptr` sections that hold references to
symbols in other objects. Linking can discard those sections in a way that
leaves broken references at runtime. The build scripts rewrite the affected
sections and check the libraries before packaging. The verification helper
accepts a local library directory or the `lib/` directory from an unpacked
bundle. Pass the target triple that matches the archive.

```bash
./scripts/verify-mingw-refptr.sh build/lib/mingw_x86_64 x86_64-w64-mingw32
```

The section check validates the static archives. The
[packaged Windows smoke test](../scripts/verify-packaged-codecs.sh) also checks
the smoke executable's runtime imports and opens databases on Windows.

## Use UTF-8 filenames

Pass valid UTF-8 to the C API for database and backup paths. The Windows build
converts paths to UTF-16 for the filesystem APIs, independently of the system
code page. The packaged smoke test also covers reopening and restoring a
database under Unicode paths.

When moving from a build that interpreted path bytes in the system code page,
confirm the actual directory name with Unicode-aware tools. Keep a backup and
verify an existing record with create-if-missing disabled before switching the
application. Path encoding changes how the directory is located. The contents
are still stored in RocksDB's database format.
