#!/usr/bin/env bash
# Copyright (C) 2026 Intel Corporation
# SPDX-License-Identifier: BSD-3-Clause
#
# confapp_web.sh
# Runs Confapp on a local web server.
#
# 2026 December 14
# Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

set -euo pipefail

usage() {
  echo "Usage: bash confapp/tool/confapp_web.sh [debug|release|wasm]"
  echo "Select dependency sources separately with confapp/tool/confapp_dev_mode.sh."
}

if [[ $# -gt 1 ]]; then
  usage >&2
  exit 2
fi

mode="${1:-debug}"
case "$mode" in
  debug)
    port="${CONFAPP_WEB_PORT:-8080}"
    set --
    ;;
  release)
    port="${CONFAPP_WEB_PORT:-8080}"
    set -- --release
    ;;
  wasm)
    port="${CONFAPP_WASM_WEB_PORT:-8081}"
    set -- --wasm --release
    ;;
  -h|--help)
    usage
    exit 0
    ;;
  *)
    usage >&2
    exit 2
    ;;
esac

repo_root="$(cd "$(dirname "$0")/../.." && pwd)"
flutter_bin="${CONFAPP_FLUTTER_BIN:-flutter}"
flutter_bin="$(command -v "$flutter_bin")" || {
  echo "Flutter executable is unavailable." >&2
  exit 1
}

cd "$repo_root"
dart pub get
(cd "$repo_root/confapp" && "$flutter_bin" pub get)
bash "$repo_root/confapp/tool/generate_confapp_assets.sh"
cd build/confapp
exec "$flutter_bin" run "$@" \
  --no-pub \
  -d web-server \
  --web-hostname=127.0.0.1 \
  --web-port="$port"
