#!/usr/bin/env bash
# Copy standard oxlint plugin (16 custom rules + tests), .oxlintrc.json (or an architecture preset),
# and .oxfmtrc.json into a target repository.
set -euo pipefail

TARGET="."
FORCE=0
PRESET="default"

usage() {
  cat <<'EOF'
Usage:
  apply-oxlint.sh [--repo <path>] [--preset <name>] [--force]

Presets:
  default           Base strict config (assets/.oxlintrc.json)
  product-monorepo  Package rings + backend/frontend module layers + vendor boundaries
  library-monorepo  Kernel/adapter/shell rings + src/internal privacy + library entrypoints
  single-app        Single-app layered config (routes/components/hooks/domain + vendor boundaries)

Copies:
  assets/oxlint/           -> <repo>/tooling/oxlint/
  selected .oxlintrc.json  -> <repo>/.oxlintrc.json
  assets/.oxfmtrc.json     -> <repo>/.oxfmtrc.json
EOF
}

while (( $# > 0 )); do
  case "$1" in
    --repo)
      [[ $# -ge 2 ]] || { echo "Error: --repo requires a path." >&2; exit 1; }
      TARGET="$2"
      shift 2
      ;;
    --preset)
      [[ $# -ge 2 ]] || { echo "Error: --preset requires a preset name." >&2; exit 1; }
      PRESET="$2"
      shift 2
      ;;
    --force)
      FORCE=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Error: unknown option '$1'." >&2
      usage >&2
      exit 1
      ;;
  esac
done

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ASSETS_DIR="$(cd "$SCRIPT_DIR/../assets" && pwd)"
TARGET_ROOT="$(cd "$TARGET" && pwd)"

case "$PRESET" in
  default)
    OXLINTRC_SRC="$ASSETS_DIR/.oxlintrc.json"
    ;;
  product-monorepo|library-monorepo|single-app)
    OXLINTRC_SRC="$ASSETS_DIR/presets/$PRESET.oxlintrc.json"
    ;;
  *)
    echo "Error: unknown preset '$PRESET'. Expected: default, product-monorepo, library-monorepo, or single-app." >&2
    exit 1
    ;;
esac

copy_file() {
  local src="$1" dst="$2"
  if [[ -e "$dst" && "$FORCE" -ne 1 ]]; then
    echo "Skipped existing file (pass --force to overwrite): $dst"
    return 0
  fi
  cp "$src" "$dst"
  echo "Copied $dst"
}

if [[ -d "$TARGET_ROOT/tooling/oxlint" && "$FORCE" -ne 1 ]]; then
  echo "Skipped existing directory (pass --force to overwrite): $TARGET_ROOT/tooling/oxlint"
else
  mkdir -p "$TARGET_ROOT/tooling"
  rm -rf "$TARGET_ROOT/tooling/oxlint"
  cp -R "$ASSETS_DIR/oxlint" "$TARGET_ROOT/tooling/oxlint"
  echo "Copied $TARGET_ROOT/tooling/oxlint"
fi

copy_file "$OXLINTRC_SRC" "$TARGET_ROOT/.oxlintrc.json"
copy_file "$ASSETS_DIR/.oxfmtrc.json" "$TARGET_ROOT/.oxfmtrc.json"
