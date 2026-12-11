#!/bin/bash

# Copyright (C) 2025 Intel Corporation
# SPDX-License-Identifier: BSD-3-Clause
#
# pana_source.sh
# GitHub Actions step: execute pana analysis on project source.
#
# 2025 September 26
# Author: Desmond A. Kirkpatrick

set -euo pipefail

repo_root="$(cd "$(dirname "$0")/../.." && pwd)"
export PATH="$HOME/.pub-cache/bin:$PATH"

pana_args=(
  --project-root "$repo_root"
  --exit-code-threshold 0
)

flutter_sdk="${FLUTTER_ROOT:-}"
if [[ -z "$flutter_sdk" ]] && flutter_bin="$(command -v flutter 2>/dev/null)"; then
  flutter_sdk="$(cd "$(dirname "$flutter_bin")/.." && pwd)"
fi
if [[ -n "$flutter_sdk" && -x "$flutter_sdk/bin/flutter" ]]; then
  export PATH="$flutter_sdk/bin:$PATH"
  pana_args+=(--flutter-sdk "$flutter_sdk")
fi

cd "$repo_root"
pana "${pana_args[@]}" .
