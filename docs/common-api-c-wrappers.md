# C wrappers for the common Kotlin API

Kotlin/Native calls RocksDB through its C API. The Maryk fork extends that API
where the Kotlin bindings need engine operations, metadata or ownership
behavior beyond the upstream C interface. The C header in the bundle documents
the available functions and how to release their results.

Rebuild C callers and regenerate Kotlin/Native interop from the header shipped
with the bundle when upgrading. Existing bindings may rely on earlier function
signatures or ownership rules. Separate extensions preserve error reporting for
write batches and compaction, support binary column-family names during import,
and expose borrowed table-filter handles.

## Behavior at the C boundary

- **Ranges and statistics.** Operations take binary bounds with explicit
  lengths and use the column family's comparator. Memtable statistics estimate
  data still in memory. Range-filtered table properties describe whole SST
  files that overlap the range. Clipping physically discards data outside the
  range and requires the caller to exclude concurrent updates.
- **Transactions and TTL.** The `*_get_db` wrappers borrow the transaction or
  TTL database itself and preserve its behavior, such as transaction locking
  or TTL encoding and decoding. Release these wrappers with `rocksdb_close`
  before closing the parent database. The `*_get_base_db` accessors bypass the
  transaction or TTL layer. Follow the C header's close rules for those
  handles. Live views of write options and commit-time batches borrow the
  transaction's state and must be released before the transaction is destroyed
  or reused. The database owns recovered prepared transactions and frees them
  at close.
- **Metadata and callbacks.** Some results have their own lifetime. An owned
  table-properties collection, for example, survives closing the database.
  Its individual filename and property views are borrowed from the collection.
  Copy borrowed data before the owner is destroyed or the callback returns.
  Synchronize access to shared state when callbacks can run on RocksDB threads.
- **Options and resources.** Option values may be copied, exposed as a live
  view or backed by a shared resource. Follow the header's ownership contract
  for each handle. Effective option snapshots in the Kotlin API cover a
  portable subset of the engine's settings.

## Maintaining the wrappers

Edit the sources in `rocksdb/tools/c_api_gen/`. Handwritten wrappers live in
the base templates, and repetitive wrappers are described in the generator
specification. The generator README covers toolchain setup, regeneration and
how to check that generated files are up to date. Regenerate the public header
and implementation together. Add C regression coverage for behavior that
callers depend on, such as error handling, binary data and resource lifetimes.
Check the current upstream header and previous fork baseline when changing the
public API. The compatibility check covers function signatures, typedefs,
struct fields and enum values. It accepts intentional migrations that exactly
match upstream. Record upstream removals and their reasons in the allowlist.

JVM RocksJava and Android JNI go through separate bindings. When exposing a
capability in common Kotlin, check its behavior and availability in each
binding. For the release and validation steps, see
[RocksDB fork and release compatibility](rocksdb-fork.md).
