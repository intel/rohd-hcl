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
#include <cstdint>
#include <cstdlib>
#include <fstream>
#include <iostream>
#include <limits>
#include <sys/resource.h>
#include <sys/select.h>
#include <sys/wait.h>
#include <unistd.h>

#ifdef __APPLE__
#include <libproc.h>
#include <sys/proc.h>
#include <sys/proc_info.h>
#include <vector>

namespace {
volatile sig_atomic_t terminated = 0;

void onTerminate(int) { terminated = 1; }
void onChild(int) {}

bool groupRss(pid_t group, uint64_t& bytes) {
  std::vector<pid_t> pids(128);
  int count;
  for (;;) {
    count = proc_listpids(PROC_PGRP_ONLY, group, pids.data(),
                          static_cast<int>(pids.size() * sizeof(pid_t)));
    if (count < 0) {
      perror("proc_listpids");
      return false;
    }
    if (static_cast<size_t>(count) < pids.size() * sizeof(pid_t)) break;
    pids.resize(pids.size() * 2);
  }
  bytes = 0;
  for (int i = 0; i < count / static_cast<int>(sizeof(pid_t)); ++i) {
    if (pids[i] == 0) continue;
    proc_taskinfo info{};
    errno = 0;
    if (proc_pidinfo(pids[i], PROC_PIDTASKINFO, 0, &info, sizeof(info)) !=
        sizeof(info)) {
      const int taskError = errno;
      if (taskError == ESRCH) continue;
      proc_bsdinfo process{};
      const int processInfo = proc_pidinfo(pids[i], PROC_PIDTBSDINFO, 0,
                                           &process, sizeof(process));
      if (processInfo == sizeof(process) && process.pbi_status == SZOMB) continue;
      if (kill(pids[i], 0) < 0 && errno == ESRCH) continue;
      std::cerr << "Cannot inspect benchmark process " << pids[i]
                << " (task errno " << taskError << ", process info "
                << processInfo << ", status " << process.pbi_status << ")\n";
      return false;
    }
    bytes += info.pti_resident_size;
  }
  return true;
}
}  // namespace
#endif

// Keep launcher overhead out of sub-millisecond native process measurements.
int main(int argc, char** argv) {
  if (argc < 3) {
    std::cerr << "usage: measure metrics.json [--rss-limit-mib MiB] "
                 "command [arguments...]\n";
    return 2;
  }
  int command = 2;
#ifdef __APPLE__
  uint64_t rssLimit = 0;
  if (std::string(argv[command]) == "--rss-limit-mib") {
    if (argc < 5) {
      std::cerr << "Missing RSS limit or command\n";
      return 2;
    }
    char* end;
    errno = 0;
    const auto mib = std::strtoull(argv[3], &end, 10);
    if (errno || *end || end == argv[3] || mib == 0 ||
        mib > std::numeric_limits<uint64_t>::max() / (1024 * 1024)) {
      std::cerr << "Invalid RSS limit\n";
      return 2;
    }
    rssLimit = mib * 1024 * 1024;
    command = 4;
  }
  sigset_t oldMask;
  if (rssLimit) {
    sigset_t mask;
    sigemptyset(&mask);
    sigaddset(&mask, SIGCHLD);
    if (sigprocmask(SIG_BLOCK, &mask, &oldMask) < 0) {
      perror("sigprocmask");
      return 2;
    }
    std::signal(SIGCHLD, onChild);
    std::signal(SIGTERM, onTerminate);
  }
#endif
  const auto start = std::chrono::steady_clock::now();
  const pid_t child = fork();
  if (child < 0) {
    perror("fork");
    return 2;
  }
  if (child == 0) {
#ifdef __APPLE__
    if (rssLimit &&
        (setpgid(0, 0) < 0 || sigprocmask(SIG_SETMASK, &oldMask, nullptr) < 0)) {
      perror("benchmark child setup");
      _exit(127);
    }
#endif
    execvp(argv[command], argv + command);
    perror("execvp");
    _exit(127);
  }
  // timeout signals the process group. Reap the terminated child so even a
  // censored run retains CPU time and its observed peak RSS.
  #ifdef __APPLE__
  if (!rssLimit) std::signal(SIGTERM, +[](int) {});
  if (rssLimit && setpgid(child, child) < 0 && errno != EACCES && errno != ESRCH) {
    perror("setpgid");
    kill(child, SIGKILL);
    waitpid(child, nullptr, 0);
    return 2;
  }
  #else
  std::signal(SIGTERM, +[](int) {});
  #endif
  int status;
  rusage usage{};
  pid_t waited;
#ifdef __APPLE__
  bool exceeded = false;
  bool monitorFailed = false;
  bool sentTerm = false;
  auto terminationTime = start;
  if (rssLimit) {
    for (;;) {
      waited = wait4(child, &status, WNOHANG, &usage);
      if (waited == child || (waited < 0 && errno != EINTR)) break;
      if (terminated && !sentTerm) {
        kill(-child, SIGTERM);
        sentTerm = true;
        terminationTime = std::chrono::steady_clock::now();
      }
      if (sentTerm && std::chrono::steady_clock::now() - terminationTime >=
                          std::chrono::seconds(1)) {
        kill(-child, SIGKILL);
      }
      uint64_t rss;
      if (!groupRss(child, rss)) {
        monitorFailed = true;
        kill(-child, SIGKILL);
      } else if (rss > rssLimit) {
        exceeded = true;
        std::cerr << "Benchmark process-group RSS exceeded " << rssLimit
                  << " bytes (sampled " << rss << " bytes)\n";
        kill(-child, SIGKILL);
      }
      const timespec interval{0, 25000000};
      if (pselect(0, nullptr, nullptr, nullptr, &interval, &oldMask) < 0 &&
          errno != EINTR) {
        perror("pselect");
        monitorFailed = true;
        kill(-child, SIGKILL);
      }
    }
  } else
#endif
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
  auto peakRssKiB = usage.ru_maxrss;
#ifdef __APPLE__
  peakRssKiB /= 1024;
#endif
  out << "{\"wall_s\":" << wall
      << ",\"user_s\":"
      << usage.ru_utime.tv_sec + usage.ru_utime.tv_usec / 1e6
      << ",\"system_s\":"
      << usage.ru_stime.tv_sec + usage.ru_stime.tv_usec / 1e6
      << ",\"peak_rss_kib\":" << peakRssKiB
#ifdef __APPLE__
      << ",\"memory_limit_exceeded\":" << (exceeded ? "true" : "false")
#endif
      << "}\n";
#ifdef __APPLE__
  if (monitorFailed) return 2;
  if (exceeded) return 125;
#endif
  return WIFEXITED(status) ? WEXITSTATUS(status)
                          : 128 + WTERMSIG(status);
}
