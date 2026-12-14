#!/bin/bash

# Copyright (C) 2022-2026 Intel Corporation
# SPDX-License-Identifier: BSD-3-Clause
#
# run_tests.sh
# GitHub Actions step: Run project tests.
#
# 2022 October 10
# Author: Chykon

set -euo pipefail

if [[ "${CI:-}" == "true" ]]; then
  export ROHD_REQUIRE_IVERILOG=1
  export ROHD_REQUIRE_VERILATOR=1
  export ROHD_REQUIRE_SYSTEMC=1
fi

if [[ "${ROHD_REQUIRE_IVERILOG:-0}" == "1" ]]; then
  for executable in iverilog vvp; do
    if ! command -v "$executable" >/dev/null 2>&1; then
      echo "Required Icarus executable not found: $executable" >&2
      exit 1
    fi
  done
  if [[ "${ROHD_SKIP_IVERILOG:-0}" == "1" ]]; then
    echo 'Icarus cannot be skipped when it is required.' >&2
    exit 1
  fi
fi

if [[ "${ROHD_REQUIRE_VERILATOR:-0}" == "1" ]] &&
    ! command -v verilator >/dev/null 2>&1; then
  echo 'Required Verilator executable not found: verilator' >&2
  exit 1
fi

if [[ "${ROHD_REQUIRE_SYSTEMC:-0}" == "1" ]]; then
  dart run test:test tool/gh_actions/prepare_systemc_test.dart --concurrency=1
fi
dart run test:test "$@"
