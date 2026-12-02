#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
INFO_PLIST="$ROOT_DIR/OneBoard/Resources/Info.plist"
CHANGELOG_FILE="$ROOT_DIR/CHANGELOG.md"
BUILD_DIR="$ROOT_DIR/build"
WORK_DIR="$ROOT_DIR/.build-work"

REPO="WLJDSG/OneBoard-Releases"
VERSION=""
BUILD_NUMBER=""
SKIP_PACKAGE=0

while [ "$#" -gt 0 ]; do
    case "$1" in
        --version)
            VERSION="${2:?missing value for --version}"
            shift 2
            ;;
        --build)
            BUILD_NUMBER="${2:?missing value for --build}"
            shift 2
            ;;
        --repo)
            REPO="${2:?missing value for --repo}"
            shift 2
            ;;
        --skip-package)
            SKIP_PACKAGE=1
            shift
            ;;
        *)
            echo "Unknown option: $1" >&2
            echo "Usage: $0 [--version X.Y.Z] [--build N] [--repo owner/name] [--skip-package]" >&2
            exit 1
            ;;
    esac
done

if [ -n "$VERSION" ]; then
    VERSION="${VERSION#v}"
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString ${VERSION}" "$INFO_PLIST"
else
    VERSION="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$INFO_PLIST")"
fi

if [ -n "$BUILD_NUMBER" ]; then
    /usr/libexec/PlistBuddy -c "Set :CFBundleVersion ${BUILD_NUMBER}" "$INFO_PLIST"
fi

TAG="v${VERSION}"
mkdir -p "$WORK_DIR"
NOTES_FILE="$WORK_DIR/release-notes-${VERSION}.md"
SHA_FILE="$WORK_DIR/OneBoard.dmg.sha256"
MANIFEST_FILE="$WORK_DIR/releases.json"
EXISTING_RELEASES_FILE="$WORK_DIR/existing-releases.json"

python3 "$ROOT_DIR/script/extract_changelog.py" \
    --changelog "$CHANGELOG_FILE" \
    --version "$VERSION" \
    --output "$NOTES_FILE"

if [ "$SKIP_PACKAGE" -eq 0 ]; then
    bash "$ROOT_DIR/script/package_app.sh"
fi

DMG_PATH="$BUILD_DIR/OneBoard.dmg"
if [ ! -f "$DMG_PATH" ]; then
    echo "Error: missing DMG at $DMG_PATH" >&2
    exit 1
fi

SHA_HEX="$(shasum -a 256 "$DMG_PATH" | awk '{print $1}')"
printf '%s  OneBoard.dmg\n' "$SHA_HEX" > "$SHA_FILE"

if ! gh api "repos/$REPO/releases?per_page=30" > "$EXISTING_RELEASES_FILE" 2>/dev/null; then
    rm -f "$EXISTING_RELEASES_FILE"
fi

MANIFEST_ARGS=(
    --changelog "$CHANGELOG_FILE"
    --repo "$REPO"
    --version "$VERSION"
    --dmg-path "$DMG_PATH"
    --sha256-path "$SHA_FILE"
    --output "$MANIFEST_FILE"
)
if [ -f "$EXISTING_RELEASES_FILE" ]; then
    MANIFEST_ARGS+=(--existing-releases "$EXISTING_RELEASES_FILE")
fi
python3 "$ROOT_DIR/script/build_releases_manifest.py" "${MANIFEST_ARGS[@]}"

if gh release view "$TAG" --repo "$REPO" >/dev/null 2>&1; then
    echo "Release $TAG already exists on $REPO; uploading assets and updating notes..."
    gh release edit "$TAG" --repo "$REPO" --title "OneBoard $TAG" --notes-file "$NOTES_FILE"
    gh release upload "$TAG" "$DMG_PATH" "$SHA_FILE" "$MANIFEST_FILE" --repo "$REPO" --clobber
else
    gh release create "$TAG" "$DMG_PATH" "$SHA_FILE" "$MANIFEST_FILE" \
        --repo "$REPO" \
        --title "OneBoard $TAG" \
        --notes-file "$NOTES_FILE"
fi

rm -f "$NOTES_FILE" "$EXISTING_RELEASES_FILE" "$MANIFEST_FILE"
echo "Released OneBoard $TAG to https://github.com/$REPO/releases/tag/$TAG"
