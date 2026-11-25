#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT_DIR"

CONFIG="${1:-Release}"

RAW_TAG="$(git describe --tags --abbrev=0 2>/dev/null || echo "0.1.0")"
VERSION="${RAW_TAG#v}"
BUILD_NUMBER="$(git rev-list --count HEAD 2>/dev/null || echo "1")"

echo "Building RiffRaff ($CONFIG) — version $VERSION (build $BUILD_NUMBER)"

xcodebuild \
	-project RiffRaff.xcodeproj \
	-scheme RiffRaff \
	-configuration "$CONFIG" \
	MARKETING_VERSION="$VERSION" \
	CURRENT_PROJECT_VERSION="$BUILD_NUMBER" \
	build

BUILT_DIR="$(xcodebuild -project RiffRaff.xcodeproj -scheme RiffRaff -configuration "$CONFIG" -showBuildSettings | awk -F ' = ' '/TARGET_BUILD_DIR = / { print $2; exit }')"
echo "App built at: $BUILT_DIR/RiffRaff.app"
