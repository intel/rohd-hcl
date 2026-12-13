#!/bin/bash

# Copyright (C) 2022-2026 Intel Corporation
# SPDX-License-Identifier: BSD-3-Clause
#
# install_dependencies.sh
# Installs dependencies for the root rohd_hcl package.
#
# 2022 October 7
# Author: Chykon

set -euo pipefail

dart pub get
