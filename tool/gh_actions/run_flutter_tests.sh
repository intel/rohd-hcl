#!/bin/bash

# Copyright (C) 2023-2026 Intel Corporation
# SPDX-License-Identifier: BSD-3-Clause
#
# run_flutter_tests.sh
# Runs tests for the ROHD-HCL static flutter page.
#
# 2023 September 21
# Author: Max Korbel <max.korbel@intel.com>

set -euo pipefail

repo_root="$(cd "$(dirname "$0")/../.." && pwd)"

bash "$repo_root/confapp/tool/generate_confapp_assets.sh"

cd "$repo_root/build/confapp"

flutter test --no-pub

chrome_executable=""
if [[ "${CHROME_EXECUTABLE+x}" ]]; then
  chrome_executable="$(command -v "$CHROME_EXECUTABLE" || true)"
  if [[ -z "$chrome_executable" || ! -f "$chrome_executable" || ! -x "$chrome_executable" ]]; then
    echo "Invalid CHROME_EXECUTABLE: $CHROME_EXECUTABLE" >&2
    exit 1
  fi
elif [[ "$(uname -s)" == "Darwin" && -x "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" ]]; then
  chrome_executable="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
else
  for candidate in google-chrome chromium chromium-browser; do
    chrome_executable="$(command -v "$candidate" || true)"
    if [[ -n "$chrome_executable" && -f "$chrome_executable" && -x "$chrome_executable" ]]; then
      break
    fi
    chrome_executable=""
  done
fi

if [[ -z "$chrome_executable" ]]; then
  if [[ "${CI:-}" == "true" ]]; then
    echo "Chrome is required for Confapp browser tests in CI." >&2
    exit 1
  fi
  echo "Skipping Confapp browser tests: Chrome or Chromium was not found."
  exit 0
fi
export CHROME_EXECUTABLE="$chrome_executable"

flutter_bin_dir="$(dirname "$(readlink -f "$(command -v flutter)")")"
"$flutter_bin_dir/dart" run test:test \
  --platform chrome \
  test/hcl/view/screen/browser_interop_web_test.dart
flutter test --no-pub --platform chrome \
  test/hcl/view/screen/flc_trace_data_test.dart
