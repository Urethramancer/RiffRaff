#!/usr/bin/env bash
set -euo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo"

build="$repo/.build/screenshots"
log="$repo/.build/screenshots.log"
output="$repo/docs/screenshots"
staging="$(mktemp -d "${TMPDIR:-/tmp}/riffraff-screenshots.XXXXXX")"
trap 'rm -rf -- "$staging"' EXIT

mkdir -p "$build"
if ! TEST_RUNNER_RIFFRAFF_SCREENSHOT_DIR="$staging" xcodebuild \
	-project RiffRaff.xcodeproj -scheme RiffRaff -configuration Debug \
	-destination 'platform=macOS' -derivedDataPath "$build" \
	"SYMROOT=$build/Products" "OBJROOT=$build/Intermediates" \
	-parallel-testing-enabled NO \
	-only-testing:RiffRaffTests/DocumentationScreenshotsTests test >"$log" 2>&1; then
	printf 'Screenshot capture failed. See %s\n' "$log" >&2
	exit 1
fi

images=(workflows.png colour.png http-preview.png)
for image in "${images[@]}"; do
	if [[ ! -s "$staging/$image" ]]; then
		printf 'Screenshot capture did not produce %s. See %s\n' "$image" "$log" >&2
		exit 1
	fi
done

mkdir -p "$output"
for image in "${images[@]}"; do
	cp "$staging/$image" "$output/$image"
done
printf 'Captured %d screenshots in docs/screenshots.\n' "${#images[@]}"
