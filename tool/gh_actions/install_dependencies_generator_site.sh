#!/bin/bash

# Copyright (C) 2023-2024 Intel Corporation
# SPDX-License-Identifier: BSD-3-Clause
#
# install_dependencies_generator_site.sh
# GitHub Actions step: Install project dependencies.
#
# 2023 August 01
# Author: Yao Jing Quek <yao.jing.quek@intel.com>
#

set -euo pipefail

repo_root="$(cd "$(dirname "$0")/../.." && pwd)"

(cd "$repo_root" && dart pub get)
(cd "$repo_root/confapp" && flutter pub get)
