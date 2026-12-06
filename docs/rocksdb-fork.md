# RocksDB fork and release compatibility

Build RocksDB uses the Maryk fork of upstream RocksDB. The fork carries C API
extensions for the Kotlin bindings and portability fixes for the supported
targets. This repository pins the source through the `rocksdb` submodule and
builds the libraries, headers and compression dependencies into target bundles.

## Identify the source

A Build RocksDB release tag points to the producer commit used for packaging.
That commit records the exact RocksDB revision through its submodule entry.
Run this at the producer revision you want to inspect.

```bash
git ls-tree HEAD rocksdb
```

The release workflow derives the engine version from the RocksDB version header.
RocksDB Multiplatform has a separate pin for the published bundle and checksums
for each target. See the [published releases](https://github.com/marykdb/build-rocksdb/releases)
and the [consumer project](https://github.com/marykdb/rocksdb-multiplatform).

## Update the fork and verify a release

When changing the upstream base, review how the upstream changes interact with
Maryk's C signatures, ownership contracts and platform patches. Keep the public
header and implementation in sync with their generator sources. Review gaps
between the upstream and Maryk interfaces before replacing or removing a
wrapper. See the [C wrapper guide](common-api-c-wrappers.md).

Verification follows the path from the engine source to the application.

1. **C API.** The release workflow checks declaration and implementation
   coverage, compares the public C API with upstream and previous fork baselines,
   and runs the C suite with status assertions. The workflow records the
   reference revisions and commands.
2. **Native bundle.** Check the ZIP and its checksum for the intended target.
   The [codec smoke test](../scripts/verify-packaged-codecs.sh) links against
   the packaged libraries and checks that compressed data survives reopen.
   The [transaction recovery test](../scripts/verify-packaged-transactions.sh)
   exercises crash recovery from the write-ahead log. Run smoke tests on a host
   that can execute the target binaries. On macOS, the recovery script runs
   `leaks --atExit`, which requires permission to inspect the test process.
3. **Consumer.** Verify that the downstream build uses the intended bundle and
   test the binding on the affected targets. Use the separately versioned JVM
   or Android JNI artifacts when checking those bindings.

Use the [build and release workflow](../.github/workflows/build-rocksdb.yml) for
the published target matrix and the checks required by each release job.
To reproduce the Android toolchain selection locally, install the workflow's NDK
revision with SDK Manager and set `ANDROID_NDK_REVISION` to that revision.

Android can deny hard links even within an app's private storage. The fork's
Android fallback lets RocksDB copy and sync the files when a hard link is
denied. Checkpoint creation and column-family export use this fallback
automatically. External SST ingestion uses it when the ingestion options allow
falling back to a copy.

In upstream RocksDB 11.14.0, a `SingleDelete` submitted through a write batch
to `TransactionDB` can succeed while another transaction holds the key lock.
The direct `TransactionDB` operation takes the lock.
