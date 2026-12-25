#!/bin/bash
set -euo pipefail

export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT_DIR/script/build_environment.sh"
PLUGINS_DIR="$ROOT_DIR/Plugins"
WORK_DIR="$ROOT_DIR/.build-work/plugins-release"
if [ -f "$HOME/.config/oneboard/oneboard-plugin-signing.key" ]; then
    DEFAULT_KEY_FILE="$HOME/.config/oneboard/oneboard-plugin-signing.key"
else
    DEFAULT_KEY_FILE="$ROOT_DIR/.build-work/oneboard-plugin-signing.key"
fi

REPO="WLJDSG/OneBoard-Plugins"
VERSION=""
KEY_FILE="$DEFAULT_KEY_FILE"
DRY_RUN=0
INITIAL_CATALOG=0
SELECTED_PLUGINS=()
REVOKED_IDS=()
REMOVE_IDS=()
REMOTE_ENDPOINTS_HOSTS=""
REMOTE_ENDPOINTS_VERSION=""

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
        --remote-endpoints-hosts)
            REMOTE_ENDPOINTS_HOSTS="${2:?missing value for --remote-endpoints-hosts}"
            shift 2
            ;;
        --remote-endpoints-version)
            REMOTE_ENDPOINTS_VERSION="${2:?missing value for --remote-endpoints-version}"
            shift 2
            ;;
        --initial-catalog)
            INITIAL_CATALOG=1
            shift
            ;;
        --dry-run)
            DRY_RUN=1
            shift
            ;;
        *)
            echo "Unknown option: $1" >&2
            echo "Usage: $0 --version X.Y.Z [--plugin <dir>]... [--repo owner/name] [--key-file path] [--revoked <id>]... [--remove-plugin <id>]... [--initial-catalog] [--dry-run]" >&2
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

if [ -z "${ONEBOARD_CODESIGN_IDENTITY:-}" ]; then
    INSTALLED_TEAM_ID=""
    if [ -d "/Applications/OneBoard.app" ]; then
        INSTALLED_TEAM_ID="$(/usr/bin/codesign -dv "/Applications/OneBoard.app" 2>&1 | /usr/bin/awk -F= '/^TeamIdentifier=/ && $2 != "not set" && !done { print $2; done=1 }' || true)"
    fi
    CANDIDATE_LINES="$(
        {
            /usr/bin/security find-identity -v -p codesigning | /usr/bin/awk '/Developer ID Application/ { print $2 }'
            /usr/bin/security find-identity -v -p codesigning | /usr/bin/awk '/Apple Development/ { print $2 }'
        } | /usr/bin/awk 'NF && !seen[$0]++'
    )"
    FALLBACK_ID=""
    RESOLVED_IDENTITY=""
    while IFS= read -r CANDIDATE_ID; do
        [ -n "$CANDIDATE_ID" ] || continue
        PROBE_BIN="$(mktemp "$WORK_DIR/plugin-sign-probe.XXXXXX")"
        cp /usr/bin/true "$PROBE_BIN"
        if /usr/bin/codesign --force --sign "$CANDIDATE_ID" "$PROBE_BIN" >/dev/null 2>&1; then
            SPCTL_STATUS="$(/usr/sbin/spctl --assess --type execute -vv "$PROBE_BIN" 2>&1 || true)"
            if ! printf '%s\n' "$SPCTL_STATUS" | /usr/bin/grep -qE 'CSSMERR_TP_CERT_REVOKED|CSSMERR_TP_CERT_EXPIRED'; then
                CANDIDATE_TEAM="$(/usr/bin/codesign -dv "$PROBE_BIN" 2>&1 | /usr/bin/awk -F= '/^TeamIdentifier=/ && $2 != "not set" && !done { print $2; done=1 }' || true)"
                if [ -n "$INSTALLED_TEAM_ID" ] && [ "$CANDIDATE_TEAM" = "$INSTALLED_TEAM_ID" ]; then
                    RESOLVED_IDENTITY="$CANDIDATE_ID"
                    rm -f "$PROBE_BIN"
                    break
                fi
                if [ -z "$FALLBACK_ID" ]; then
                    FALLBACK_ID="$CANDIDATE_ID"
                fi
            fi
        fi
        rm -f "$PROBE_BIN"
    done <<EOF
$CANDIDATE_LINES
EOF
    ONEBOARD_CODESIGN_IDENTITY="${RESOLVED_IDENTITY:-$FALLBACK_ID}"
    if [ -z "$ONEBOARD_CODESIGN_IDENTITY" ]; then
        echo "Error: no valid Apple code signing identity found for official plugins (set ONEBOARD_CODESIGN_IDENTITY to override)" >&2
        exit 1
    fi
fi
export ONEBOARD_CODESIGN_IDENTITY
echo "Using plugin codesign identity: $ONEBOARD_CODESIGN_IDENTITY"

EXISTING_CATALOG="$WORK_DIR/existing-catalog.json"
if [ "$INITIAL_CATALOG" -eq 1 ]; then
    if [ "${#SELECTED_PLUGINS[@]}" -gt 0 ] || [ "${#REMOVE_IDS[@]}" -gt 0 ]; then
        echo "Initial catalog requires a full build." >&2
        exit 1
    fi
    if [ "$DRY_RUN" -eq 0 ]; then
        COUNT="$(gh release list --repo "$REPO" --limit 1 --json tagName --jq length)"
        if [ "$COUNT" != 0 ]; then
            echo "Initial catalog requires a repository without releases." >&2
            exit 1
        fi
    fi
elif gh release download --repo "$REPO" --pattern "catalog.json" --output "$EXISTING_CATALOG"; then
    test -s "$EXISTING_CATALOG"
    echo "Fetched existing catalog.json from latest release of $REPO"
else
    echo "Cannot preserve previous plugin links and revocations without catalog.json. Release stopped." >&2
    exit 1
fi

ARGS=(
    --plugins-dir "$PLUGINS_DIR"
    --output-dir "$WORK_DIR/dist"
    --base-url "$BASE_URL"
    --verified
    --check-bundles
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

REMOTE_ENDPOINTS_OUT="$WORK_DIR/dist/remote-endpoints.json"
REMOTE_KEY_ARGS=()
if [ -n "${PLUGIN_SIGNING_PRIVATE_KEY:-}" ]; then
    REMOTE_KEY_ARGS+=(--private-key-env PLUGIN_SIGNING_PRIVATE_KEY)
elif [ -f "$KEY_FILE" ]; then
    REMOTE_KEY_ARGS+=(--private-key-file "$KEY_FILE")
fi
if [ -n "$REMOTE_ENDPOINTS_HOSTS" ]; then
    EP_VER="${REMOTE_ENDPOINTS_VERSION:-1}"
    python3 "$ROOT_DIR/script/sign_remote_endpoints.py" \
        --hosts "$REMOTE_ENDPOINTS_HOSTS" \
        --version "$EP_VER" \
        --output "$REMOTE_ENDPOINTS_OUT" \
        --verify-public-key-plist "$ROOT_DIR/OneBoard/Resources/Info.plist" \
        "${REMOTE_KEY_ARGS[@]}"
elif [ "$INITIAL_CATALOG" -eq 0 ] && gh release download --repo "$REPO" --pattern "remote-endpoints.json" --output "$REMOTE_ENDPOINTS_OUT" >/dev/null 2>&1 && test -s "$REMOTE_ENDPOINTS_OUT"; then
    echo "Preserved existing remote-endpoints.json from latest release of $REPO"
else
    EP_VER="${REMOTE_ENDPOINTS_VERSION:-1}"
    python3 "$ROOT_DIR/script/sign_remote_endpoints.py" \
        --hosts "signal.hhdks.top" \
        --version "$EP_VER" \
        --output "$REMOTE_ENDPOINTS_OUT" \
        --verify-public-key-plist "$ROOT_DIR/OneBoard/Resources/Info.plist" \
        "${REMOTE_KEY_ARGS[@]}"
fi

if [ "$DRY_RUN" -eq 1 ]; then
    echo "Dry run complete. Artifacts staged in $WORK_DIR/dist:"
    ls -la "$WORK_DIR/dist"
    exit 0
fi

PLUGIN_NOTES_FILE="$WORK_DIR/plugin-release-notes-${VERSION}.md"
if python3 "$ROOT_DIR/script/extract_changelog.py" \
    --changelog "$PLUGINS_DIR/CHANGELOG.md" \
    --version "$VERSION" \
    --output "$PLUGIN_NOTES_FILE" >/dev/null 2>&1; then
    echo "Extracted plugin release notes for $VERSION from Plugins/CHANGELOG.md"
else
    printf 'Official OneBoard plugin marketplace release (%s).\n' "$TAG" > "$PLUGIN_NOTES_FILE"
fi

ASSETS=()
for file in "$WORK_DIR"/dist/*; do
    [ -e "$file" ] && ASSETS+=("$file")
done

if gh release view "$TAG" --repo "$REPO" >/dev/null 2>&1; then
    echo "Release $TAG already exists on $REPO; uploading assets and updating notes..."
    gh release edit "$TAG" --repo "$REPO" --title "OneBoard Official Plugins $TAG" --notes-file "$PLUGIN_NOTES_FILE"
    gh release upload "$TAG" "${ASSETS[@]}" --repo "$REPO" --clobber
else
    gh release create "$TAG" "${ASSETS[@]}" \
        --repo "$REPO" \
        --title "OneBoard Official Plugins $TAG" \
        --notes-file "$PLUGIN_NOTES_FILE"
fi

echo "Released official plugins $TAG to https://github.com/$REPO/releases/tag/$TAG"
