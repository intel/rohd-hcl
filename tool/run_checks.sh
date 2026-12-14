#!/bin/bash

# Copyright (C) 2022-2024 Intel Corporation
# SPDX-License-Identifier: BSD-3-Clause
#
# run_checks.sh
# Run project checks.
#
# 2022 October 11
# Author: Chykon

set -euo pipefail

form_bold=''
color_green=''
color_red=''
color_yellow=''
text_reset=''
if [[ -t 1 ]] && tput colors >/dev/null 2>&1; then
  form_bold=$(tput bold)
  color_green=$(tput setaf 2)
  color_red=$(tput setaf 1)
  color_yellow=$(tput setaf 3)
  text_reset=$(tput sgr0)
fi

function print_step {
  printf '\n%s\n' "${color_yellow}Step: ${1}${text_reset}"
}

# Notification when the script fails
function trap_error {
  printf '\n%s\n\n' "${form_bold}${color_yellow}Result: ${color_red}FAILURE${text_reset}"
}

trap trap_error ERR

printf '\n%s\n' "${form_bold}${color_yellow}Running local checks...${text_reset}"

# Install project dependencies
print_step 'Install project dependencies'
dart_only=false
if command -v flutter >/dev/null 2>&1; then
  tool/gh_actions/install_dependencies.sh
elif [[ ! -e pubspec_overrides.yaml ]]; then
  dart_only=true
  dart pub get
else
  echo 'Flutter is unavailable. Move the workspace override aside as' >&2
  echo 'described in CONTRIBUTING.md before running Dart-only checks.' >&2
  exit 1
fi

# Verify project formatting
print_step 'Verify project formatting'
tool/gh_actions/verify_formatting.sh

# Analyze project source
print_step 'Analyze project source'
if [[ "$dart_only" == true ]]; then
  for directory in lib test tool example gen; do
    dart analyze --fatal-infos "$directory"
  done
else
  tool/gh_actions/analyze_source.sh
fi

# Check project documentation
print_step 'Check project documentation'
tool/gh_actions/generate_documentation.sh

# Run project tests
print_step 'Run project tests'
tool/gh_actions/run_tests.sh

# Check temporary test files
print_step 'Check temporary test files'
tool/gh_actions/check_tmp_test.sh

# Successful script execution notification
printf '\n%s\n\n' "${form_bold}${color_yellow}Result: ${color_green}SUCCESS${text_reset}"
