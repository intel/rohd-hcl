// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// inferred_synchronous_ram.dart
// Inferable RTL backing for a synchronous memory with supplied ports.
//
// 2026 December 16
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// Infers an RTL array from the requested depth, width and read/write ports.
///
/// The memory is a [LogicalSynchronousMemory] with edge-committed writes and
/// no reset on stored words: it simulates as a sparse model and emits an
/// indexed array. A read of a word written in the same cycle returns the
/// stored word, or unknown data in simulation when the request leaves the
/// collision undefined. With a separate read clock, which requires that,
/// the reads are sampled in their own clocked block. The requested read latency
/// includes any extra output stages. Simultaneous writes to one word are
/// dropped. They, and accesses to unused addresses, are reported, to
/// [onViolation] when it is given. The target synthesis flow determines
/// whether this geometry and port combination uses hard RAM or is
/// implemented as flops.
SynchronousMemoryFunctor inferredSynchronousRamFunctor(
        {void Function(String)? onViolation}) =>
    SynchronousMemoryFunctor(
            identity: 'inferred_ram',
            capabilities: const SynchronousMemoryCapabilities.immutable(
                supportsMaskedWrites: true,
                supportedReadUnderWrite: {
                  SynchronousRamReadUnderWrite.readFirst,
                  SynchronousRamReadUnderWrite.undefined,
                },
                supportsSeparateReadClock: true,
                resetBehavior: SynchronousMemoryResetBehavior.none,
                implementationKind: SynchronousMemoryImplementationKind
                    .synthesizable),
            build: (
                    {required clk,
                    required reset,
                    required writePorts,
                    required readPorts,
                    required entryCount,
                    required readLatency,
                    required writeLatency,
                    required readUnderWrite,
                    required name}) =>
                SynchronousMemoryBuildScope.publishContents(
                    LogicalSynchronousMemory<Logic>(
                            clk, reset, writePorts, readPorts,
                            entryCount: entryCount,
                            readLatency: readLatency,
                            readUnderWrite: readUnderWrite,
                            storageReset: SynchronousMemoryResetBehavior.none,
                            request: SynchronousMemoryBuildScope.request,
                            onViolation: onViolation,
                            readClk: SynchronousMemoryBuildScope.readClock,
                            readReset: SynchronousMemoryBuildScope.readReset,
                            name: name)
                        .contents))
        .withDistinctWriteAddresses(onViolation: onViolation);
