#!/bin/bash

# Copyright (C) 2023-2026 Intel Corporation
# SPDX-License-Identifier: BSD-3-Clause
#
# analyze_flutter_source.sh
# GitHub Actions step: Analyze project source for confapp.
#
# 2022 October 9
# Author: Max Korbel <max.korbel@intel.com

set -euo pipefail

repo_root="$(cd "$(dirname "$0")/../.." && pwd)"

dart "$repo_root/confapp/tool/generate_module_source_assets.dart"

cd "$repo_root/confapp"

flutter analyze --fatal-infos
