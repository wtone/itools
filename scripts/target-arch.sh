#!/bin/bash
set -euo pipefail
if [[ -z "${ARCH+x}" ]]; then
  if [[ "$(sysctl -in sysctl.proc_translated 2>/dev/null || true)" == 1 ]]; then
    ARCH=arm64
  else
    ARCH="$(uname -m)"
  fi
fi
case "$ARCH" in
  arm64|x86_64) echo "$ARCH" ;;
  *) echo 'ARCH must be arm64 or x86_64' >&2; exit 2 ;;
esac
