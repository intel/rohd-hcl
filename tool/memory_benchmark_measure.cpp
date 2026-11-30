// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// memory_benchmark_measure.cpp
// Measures isolated-process runtime and peak resident memory.
//
// 2026 November 13
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

#include <chrono>
#include <cerrno>
#include <csignal>
#include <fstream>
#include <iostream>
#include <sys/resource.h>
#include <sys/wait.h>
#include <unistd.h>

// Keep launcher overhead out of sub-millisecond native process measurements.
int main(int argc, char** argv) {
  if (argc < 3) {
    std::cerr << "usage: measure metrics.json command [arguments...]\n";
    return 2;
  }
  const auto start = std::chrono::steady_clock::now();
  const pid_t child = fork();
  if (child < 0) {
    perror("fork");
    return 2;
  }
  if (child == 0) {
    execvp(argv[2], argv + 2);
    perror("execvp");
    _exit(127);
  }
  // timeout signals the process group. Reap the terminated child so even a
  // censored run retains CPU time and its observed peak RSS.
  std::signal(SIGTERM, +[](int) {});
  int status;
  rusage usage{};
  pid_t waited;
  do {
    waited = wait4(child, &status, 0, &usage);
  } while (waited < 0 && errno == EINTR);
  if (waited < 0) {
    perror("wait4");
    return 2;
  }
  const double wall = std::chrono::duration<double>(
      std::chrono::steady_clock::now() - start).count();
  std::ofstream out(argv[1]);
  if (!out) {
    std::cerr << "Cannot write benchmark metrics\n";
    return 2;
  }
  out.precision(12);
  out << "{\"wall_s\":" << wall
      << ",\"user_s\":"
      << usage.ru_utime.tv_sec + usage.ru_utime.tv_usec / 1e6
      << ",\"system_s\":"
      << usage.ru_stime.tv_sec + usage.ru_stime.tv_usec / 1e6
      << ",\"peak_rss_kib\":" << usage.ru_maxrss << "}\n";
  return WIFEXITED(status) ? WEXITSTATUS(status)
                          : 128 + WTERMSIG(status);
}
