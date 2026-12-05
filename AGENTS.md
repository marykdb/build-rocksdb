# Repository guidance

## Documentation

- Use the [README](README.md) to explain what Build RocksDB provides and how to
  get started. Link to focused maintainer guides under `docs/` from there.
- Write guides around the reader's task. Explain why the behavior matters.
  Spell out API distinctions, ownership rules, toolchain prerequisites and
  example commands where they affect the outcome.
- Refer to the build scripts, release workflow, public C header and downstream
  Gradle configuration for details that change with the implementation. Use
  release pages and consumer pins for artifact versions and checksums. Record
  dated test results with the relevant release, pull request or CI run.
- Include version-specific details when they matter for a migration,
  reproduction or diagnosis. When describing a check, state its scope and any
  prerequisites that affect the result. Check affected links and example
  commands against the current sources when updating a guide.
