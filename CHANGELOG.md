# Changelog

All notable changes of AgentOS Desktop are listed here. Release tags look like `vX.Y.Z` or `vX.Y.Z-rc.N`.
Downstream builds (see [docs/editions.md](docs/editions.md)) pin one of these tags, so every entry that touches the
edition contract is called out explicitly.

## v1.0.0-rc.2

### Fixed
- Edition contract tests: the "modules add system apps" test counted the built-in apps with whatever edition was active,
  so it failed for a downstream edition that contributes system apps of its own. It now counts them with a module-free
  edition, which makes `test/edition` a real conformance suite for any edition.

### Edition contract
- `kEditionApiVersion` is still `1`. No API changes.

## v1.0.0-rc.1

First open-source release candidate.

- Binaries are plain git files (no Git LFS); third-party components are fetched from upstream releases or built from source.
- Bundled apps, servers and Dart packages live in submodules; `scripts/setup.sh` initialises what a given build needs.
- Product identity is configured in `lib/edition/current_edition.dart`.
