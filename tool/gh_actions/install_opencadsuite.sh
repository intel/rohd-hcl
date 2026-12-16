#!/bin/bash

# Copyright (C) 2023-2024 Intel Corporation
# SPDX-License-Identifier: BSD-3-Clause
#
# install_opencadsuite.sh
# GitHub Actions step: Install project dependencies.
#
# 2023 May 09
# Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

set -euo pipefail

if [[ "$(uname -s)" != Linux || "$(uname -m)" != x86_64 ]]; then
	echo "This OSS CAD Suite installer supports Linux x86-64 only; install Yosys for your platform instead." >&2
	exit 1
fi

sudo apt-get update
sudo apt-get install -y \
	git \
	npm \
	python3-pip

cd /
sudo  wget -O oss-cad-suite-build.tgz https://github.com/YosysHQ/oss-cad-suite-build/releases/download/2025-07-10/oss-cad-suite-linux-x64-20250710.tgz

sudo tar -xzf oss-cad-suite-build.tgz

# Trim if needed
