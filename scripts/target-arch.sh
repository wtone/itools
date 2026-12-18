#!/bin/bash
set -euo pipefail
host="$(uname -m)"
if [[ "$host" == x86_64 && "$(sysctl -in sysctl.proc_translated 2>/dev/null || true)" == 1 ]]; then
  host=arm64
fi
ARCH="${ARCH-$host}"
case "$ARCH" in
  arm64|x86_64) ;;
  *) echo 'ARCH must be arm64 or x86_64' >&2; exit 2 ;;
esac

# Cross-compilation and static inspection are fine. Never launch a translated test copy.
if [[ "${1:-}" == --native ]]; then
  shift
  if [[ "$ARCH" != "$host" ]]; then
    echo "本机是 ${host}，不能运行 ${ARCH} 版。请在对应芯片的 Mac 或 GitHub Actions 上测试。" >&2
    exit 2
  fi
fi

check_binary() {
  local actual
  actual="$(lipo -archs "$1")"
  if [[ "$actual" != "$ARCH" ]]; then
    echo "架构不匹配，需要 ${ARCH}，实际为 ${actual}（$1）" >&2
    exit 2
  fi
}
for item in "$@"; do
  if [[ -d "$item" ]]; then
    check_binary "$item/Contents/MacOS/ITools"
    check_binary "$item/Contents/PlugIns/IToolsFinder.appex/Contents/MacOS/IToolsFinder"
    check_binary "$item/Contents/Helpers/7zz"
    check_binary "$item/Contents/Helpers/iTools Finder Actions.app/Contents/MacOS/IToolsFinderActions"
    check_binary "$item/Contents/Library/LoginItems/iTools Login.app/Contents/MacOS/IToolsLogin"
  else
    check_binary "$item"
  fi
done
echo "$ARCH"
