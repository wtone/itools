#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source_app="${1:?Usage: scripts/test-ui.sh /path/iTools.app [smoke options]}"
shift
"$ROOT/scripts/target-arch.sh" --native "$source_app" >/dev/null
src="$source_app/Contents"
[[ "$(plutil -extract CFBundleIdentifier raw "$src/Info.plist")" == app.itools.mac ]] || {
  echo "Expected an iTools app bundle" >&2
  exit 2
}
env -u HOME -u CFFIXED_USER_HOME codesign --verify --strict "$source_app"
signature="$(codesign -dv "$source_app" 2>&1)"

# Even a direct GUI executable launch can register a bundled Finder extension.
# Copy only the smoke-test host, never PlugIns, login items or URL/file handlers.
mkdir -p "$ROOT/.build"
stage="$(mktemp -d "$ROOT/.build/ui-smoke.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
app="$stage/iTools.app"
dst="$app/Contents"
mkdir -p "$dst/MacOS" "$dst/Helpers"
cp "$src/Info.plist" "$dst/"
plutil -remove CFBundleURLTypes "$dst/Info.plist"
plutil -remove CFBundleDocumentTypes "$dst/Info.plist"
cp "$src/MacOS/ITools" "$dst/MacOS/"
cp "$src/Helpers/7zz" "$dst/Helpers/"
ditto "$src/Resources" "$dst/Resources"

# Preview runs may override HOME. Resolve the signing key outside the test home.
if [[ "$signature" == *Signature=adhoc* ]]; then
  SIGN_IDENTITY=- python3 "$ROOT/scripts/sign.py" --entitlements "$ROOT/Resources/ITools.entitlements" "$app"
else
  env -u HOME -u CFFIXED_USER_HOME python3 "$ROOT/scripts/sign.py" --entitlements "$ROOT/Resources/ITools.entitlements" "$app"
fi
"$dst/MacOS/ITools" --smoke-test "$@"
