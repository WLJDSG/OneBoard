#!/bin/bash
set -euo pipefail

export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
PLUGINS_DIR="$ROOT_DIR/Plugins"
WORK_DIR="$ROOT_DIR/.build-work/plugins-release"
DEFAULT_KEY_FILE="$ROOT_DIR/.build-work/oneboard-plugin-signing.key"

REPO="WLJDSG/OneBoard-Plugins"
VERSION=""
KEY_FILE="$DEFAULT_KEY_FILE"
DRY_RUN=0
SELECTED_PLUGINS=()
REVOKED_IDS=()
REMOVE_IDS=()

while [ "$#" -gt 0 ]; do
    case "$1" in
        --version)
            VERSION="${2:?missing value for --version}"
            shift 2
            ;;
        --plugin)
            SELECTED_PLUGINS+=("${2:?missing value for --plugin}")
            shift 2
            ;;
        --repo)
            REPO="${2:?missing value for --repo}"
            shift 2
            ;;
        --key-file)
            KEY_FILE="${2:?missing value for --key-file}"
            shift 2
            ;;
        --revoked)
            REVOKED_IDS+=("${2:?missing value for --revoked}")
            shift 2
            ;;
        --remove-plugin)
            REMOVE_IDS+=("${2:?missing value for --remove-plugin}")
            shift 2
            ;;
        --dry-run)
            DRY_RUN=1
            shift
            ;;
        *)
            echo "Unknown option: $1" >&2
            echo "Usage: $0 --version X.Y.Z [--plugin <dir>]... [--repo owner/name] [--key-file path] [--revoked <id>]... [--remove-plugin <id>]... [--dry-run]" >&2
            exit 1
            ;;
    esac
done

if [ -z "$VERSION" ]; then
    echo "Error: --version is required (e.g. --version 0.2.0)" >&2
    exit 1
fi

VERSION="${VERSION#v}"
TAG="v${VERSION}"
BASE_URL="https://github.com/${REPO}/releases/download/${TAG}"

rm -rf "$WORK_DIR"
mkdir -p "$WORK_DIR/dist"

EXISTING_CATALOG="$WORK_DIR/existing-catalog.json"
if gh release download --repo "$REPO" --pattern "catalog.json" --output "$EXISTING_CATALOG" >/dev/null 2>&1; then
    echo "Fetched existing catalog.json from latest release of $REPO"
else
    rm -f "$EXISTING_CATALOG"
fi

ARGS=(
    --plugins-dir "$PLUGINS_DIR"
    --output-dir "$WORK_DIR/dist"
    --base-url "$BASE_URL"
    --verified
)

if [ -f "$EXISTING_CATALOG" ]; then
    ARGS+=(--existing-catalog "$EXISTING_CATALOG")
fi

if [ -n "${PLUGIN_SIGNING_PRIVATE_KEY:-}" ]; then
    ARGS+=(--private-key-env PLUGIN_SIGNING_PRIVATE_KEY)
elif [ -f "$KEY_FILE" ]; then
    ARGS+=(--private-key-file "$KEY_FILE")
else
    echo "Error: missing Ed25519 private key (set PLUGIN_SIGNING_PRIVATE_KEY or provide --key-file)" >&2
    exit 1
fi

for plugin in "${SELECTED_PLUGINS[@]+"${SELECTED_PLUGINS[@]}"}"; do
    ARGS+=(--plugin "$plugin")
done
for rev in "${REVOKED_IDS[@]+"${REVOKED_IDS[@]}"}"; do
    ARGS+=(--revoked "$rev")
done
for rem in "${REMOVE_IDS[@]+"${REMOVE_IDS[@]}"}"; do
    ARGS+=(--remove-plugin "$rem")
done

python3 "$ROOT_DIR/script/build_plugin_catalog.py" "${ARGS[@]}"

if [ "$DRY_RUN" -eq 1 ]; then
    echo "Dry run complete. Artifacts staged in $WORK_DIR/dist:"
    ls -la "$WORK_DIR/dist"
    exit 0
fi

ASSETS=()
for file in "$WORK_DIR"/dist/*; do
    [ -e "$file" ] && ASSETS+=("$file")
done

if gh release view "$TAG" --repo "$REPO" >/dev/null 2>&1; then
    echo "Release $TAG already exists on $REPO; uploading assets..."
    gh release upload "$TAG" "${ASSETS[@]}" --repo "$REPO" --clobber
else
    gh release create "$TAG" "${ASSETS[@]}" \
        --repo "$REPO" \
        --title "OneBoard Official Plugins $TAG" \
        --notes "Official OneBoard plugin marketplace release ($TAG)."
fi

echo "Released official plugins $TAG to https://github.com/$REPO/releases/tag/$TAG"
