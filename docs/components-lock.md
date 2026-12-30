# components.lock

`components.lock` is a JSON file committed to the repository root that declares
the prebuilt component archives for every platform. When `setup.sh` (or
`setup.ps1`) runs **without** `--build`, it downloads and verifies these
archives instead of compiling from source.

## Schema (version 1)

```jsonc
{
  "schemaVersion": 1,
  "releaseTag": {
    "darwin-arm64": "components/v<date-or-version>",
    "windows-x64": "components/v<date-or-version>"
  },
  "repository": "<owner>/<repo>",
  "generatedAt": "2026-12-23T00:00:00Z",
  "components": {
    "<component-key>": {
      "<platform>": {
        "file": "<asset-filename>",
        "digest": "sha256:<hex>",
        "size": 12345678,
        "sourceCommit": "<git-sha>"
      }
    }
  }
}
```

### Top-level fields

| Field | Type | Description |
|-------|------|-------------|
| `schemaVersion` | int | Always `1` for this format. |
| `releaseTag` | object | Per-platform release tags (`{"darwin-arm64": "...", "windows-x64": "..."}`). Legacy string format is still accepted for backward compatibility. |
| `repository` | string | The `owner/repo` on GitHub that hosts the release. |
| `generatedAt` | string | ISO 8601 UTC timestamp when the lock was generated. |
| `components` | object | Per-component, per-platform download descriptors. |

### Component keys

| Key pattern | Example | Content |
|-------------|---------|---------|
| `agent_server` | `agent_server` | LiteAgent server binary |
| `opentool-cli` | `opentool-cli` | OpenTool CLI |
| `opentool-daemon` | `opentool-daemon` | OpenTool daemon |
| `harness_server` | `harness_server` | Harness server |
| `bundled_apps` | `bundled_apps` | All bundled apps |
| `opentool-server/<name>` | `opentool-server/file` | A single OpenTool server `.ots` |

### Platform keys

| Key | OS / Architecture |
|-----|-------------------|
| `darwin-arm64` | macOS Apple Silicon |
| `windows-x64` | Windows x86-64 |

### Per-platform fields

| Field | Type | Description |
|-------|------|-------------|
| `file` | string | Filename of the release asset. |
| `digest` | string | `sha256:<hex>` digest of the asset file. |
| `size` | int | Size in bytes. |
| `sourceCommit` | string | Git commit the binary was built from. |

## Download URL construction

```
${GITHUB_PROXY_PREFIX}https://github.com/<repository>/releases/download/<releaseTag>/<file>
```

`GITHUB_PROXY_PREFIX` is optional and is used for networks where github.com is
slow or blocked (same as the existing llama.cpp download).

## Dual lock file strategy

The project maintains two lock files:

| File | Committed | Forge | Purpose |
|------|-----------|-------|---------|
| `components.lock` | Yes | GitHub (`agentos-org/agentos-desktop`) | Default for open-source consumers and CI |
| `components.local.lock` | No (gitignored) | Gitea (internal) | Internal daily development |

### Switching between forges

The forge is controlled by `scripts/.env` (not committed):

```bash
# Use an internal Gitea / Forgejo instance
AGENTOS_FORGE="gitea"
AGENTOS_FORGE_URL="http://<your-gitea-host>:<port>"
AGENTOS_FORGE_REPO="<org>/<repo>"
AGENTOS_FORGE_PREBUILDS_REPO="<org>/<repo>"
GITEA_TOKEN="your-token"
```

Leave `AGENTOS_FORGE` empty (or omit it) to use GitHub defaults. See
`scripts/.env.example` for all available options.

When `AGENTOS_FORGE=gitea`:
- `publish_components.sh` writes to `components.local.lock`
- `setup.sh` prefers `components.local.lock` for downloads

When `AGENTOS_FORGE` is empty (default):
- `publish_components.sh` writes to `components.lock`
- `setup.sh` uses `components.lock` (GitHub releases)

## How it is used

- `scripts/lib/forge_config.sh` (and `.ps1`) centralises the forge configuration
  (GitHub vs Gitea) and lock file selection.
- `scripts/lib/component_download.sh` reads the selected lock file and provides
  `component_download`, `component_up_to_date` and `lock_available` functions.
- `setup.sh` without `--build` calls these functions for each component part;
  `--build` forces compilation from source as before.
- `scripts/publish_components.sh` packages the built assets, uploads them to the
  configured forge release and writes the corresponding lock file.
