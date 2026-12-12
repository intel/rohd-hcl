#!/usr/bin/env bash
# Copyright (C) 2026 Intel Corporation
# SPDX-License-Identifier: BSD-3-Clause
#
# confapp_web_wasm.sh
# Builds and serves the experimental Confapp WASM release.
#
# 2026 September 28
# Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

set -euo pipefail

repo_root="$(cd "$(dirname "$0")/.." && pwd)"
port="${CONFAPP_WASM_WEB_PORT:-8081}"
flutter_bin="${CONFAPP_FLUTTER_BIN:-flutter}"

if [[ "$#" -ne 0 ]]; then
  echo "Usage: $0" >&2
  echo "Select dependency sources separately with tool/confapp_dev_mode.sh." >&2
  exit 2
fi

flutter_bin="$(command -v "$flutter_bin")" || {
  echo "Flutter executable is unavailable." >&2
  exit 1
}

cd "$repo_root"
dart pub get
(cd "$repo_root/confapp" && "$flutter_bin" pub get)
bash "$repo_root/tool/generate_confapp_assets.sh"
cd build/confapp
exec "$flutter_bin" run \
  --wasm \
  --release \
  --no-pub \
  -d web-server \
  --web-hostname=127.0.0.1 \
  --web-port="$port"
