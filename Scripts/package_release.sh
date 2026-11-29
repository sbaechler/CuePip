#!/bin/bash
# Build only from the exported source and verify the actual downloadable archives.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd -P)
version=$(sed -n 's/^    MARKETING_VERSION: "\([0-9.]*\)"$/\1/p' "$root/project.yml")
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Invalid MARKETING_VERSION in project.yml" >&2; exit 1; }
dist="${RELEASE_DIR:-$root/dist/CuePip}"
mkdir -p "$dist"; dist=$(cd "$dist" && pwd -P)
out="$dist/v$version"
[[ ! -e "$out" ]] || { echo "Already exists: $out (use a fresh RELEASE_DIR)" >&2; exit 1; }
tmp=$(mktemp -d /private/tmp/lingovault-release.XXXXXX)
stage=$(mktemp -d "$dist/.prepare.XXXXXX")
trap 'rm -rf "$tmp" "$stage"' EXIT
name="CuePip-$version"
src="$tmp/$name"
python3 "$root/Scripts/export_source.py" "$src"
cd "$src"
cmp App/Shared/Resources/FSRS-Notice.txt docs/licenses/py-fsrs-LICENSE.txt
archive() { /usr/bin/ditto -c -k --norsrc --noextattr --noqtn --keepParent "$1" "$2"; }
archive "$src" "$stage/$name-source.zip"

Scripts/test.sh
xcodebuild -project LingoVault.xcodeproj -scheme LingoVault-macOS -configuration Release \
  -destination 'generic/platform=macOS' -derivedDataPath "$tmp/build" \
  ONLY_ACTIVE_ARCH=NO ARCHS='arm64 x86_64' CODE_SIGNING_ALLOWED=NO build

app="$tmp/CuePip.app"
ditto --norsrc --noextattr --noqtn "$tmp/build/Build/Products/Release/CuePip.app" "$app"
codesign --force --sign - "$app/Contents/Helpers/lingovault-mcp"
codesign --force --sign - "$app"
archive "$app" "$stage/$name-macOS-universal.zip"
unpacked="$tmp/unpacked"; ditto -x -k "$stage/$name-macOS-universal.zip" "$unpacked"
app="$unpacked/CuePip.app"; helper="$app/Contents/Helpers/lingovault-mcp"
codesign --verify --deep --strict "$app"
for bin in "$app/Contents/MacOS/CuePip" "$helper"; do
  lipo "$bin" -verify_arch arm64 x86_64
done
test "$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")" = "$version"
test -s "$app/Contents/Resources/AppIcon.icns"
cmp LICENSE "$app/Contents/Resources/LICENSE"
cmp NOTICE.md "$app/Contents/Resources/NOTICE.md"
cmp docs/licenses/py-fsrs-LICENSE.txt "$app/Contents/Resources/FSRS-Notice.txt"
test ! -e "$app/Contents/Resources/lingovault-mcp"
# Only handshake and list tools: never launch the app or open a real library.
"$helper" <<'RPC' > "$tmp/replies"
{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","clientInfo":{"name":"release-check","version":"1"},"capabilities":{}}}
{"jsonrpc":"2.0","method":"notifications/initialized"}
{"jsonrpc":"2.0","id":2,"method":"tools/list"}
RPC
python3 - "$tmp/replies" <<'PY'
import json, sys
with open(sys.argv[1]) as f:
    hello, catalog = map(json.loads, f)
if (hello["result"]["serverInfo"]["name"] != "lingovault"
        or "search_cards" not in {t["name"] for t in catalog["result"]["tools"]}):
    raise SystemExit("Unexpected MCP handshake or tool list")
PY
unzip -tq "$stage/$name-source.zip"
cp "docs/releases/v$version.md" "$stage/RELEASE-NOTES.md"
(cd "$stage" && shasum -a 256 "$name-macOS-universal.zip" "$name-source.zip" RELEASE-NOTES.md > SHA256SUMS && shasum -a 256 -c SHA256SUMS)
mv "$stage" "$out"
echo "Ready: $out (ad-hoc signed; not notarized or uploaded)"
