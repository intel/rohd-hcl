// Copyright (C) 2025-2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// axi5_mixin_structures.dart
// Packet substructures corresponding to all AXI-5 mixins.
//
// 2025 December 19
// Author: Josh Kimmel <joshua1.kimmel@intel.com>

int _legacyInt(BigInt value, String replacement) {
  final narrowed = value.toInt();
  if (BigInt.from(narrowed) != value) {
    throw StateError('Value does not fit in int. Read $replacement instead.');
  }
  return narrowed;
}

/// Request-side signal values shared by AXI5 channel mixins.
class Axi5RequestSignalsStruct {
  /// The address of the first transfer in a transaction.
  /// Width is equal to addrWidth.
  final BigInt address;

  /// Integer view of [address], throwing if the value cannot fit exactly.
  @Deprecated('Use address for the full-width value.')
  int get addr => _legacyInt(address, 'address');

  /// Length, the exact number of data transfers in a transaction.
  /// Width is equal to lenWidth.
  final int? len;

  /// Size, the number of bytes in each data transfer in a transaction.
  /// Width is equal to sizeWidth.
  final int? size;

  /// Burst type, indicates how address changes between each transfer in a
  /// transaction. Width is equal to burstWidth.
  final int? burst;

  /// Quality of service identifier for a transaction.
  /// Width is equal to qosWidth.
  final int? qos;

  /// Creates a request using an address already representable as an [int].
  Axi5RequestSignalsStruct({
    required int addr,
    int? len,
    int? size,
    int? burst,
    int? qos,
  }) : this.wide(
          addr: BigInt.from(addr),
          len: len,
          size: size,
          burst: burst,
          qos: qos,
        );

  /// Creates a request without narrowing its address to an [int].
  Axi5RequestSignalsStruct.wide({
    required BigInt addr,
    this.len,
    this.size,
    this.burst,
    this.qos,
  }) : address = addr;

  /// Creates a copy of this struct.
  Axi5RequestSignalsStruct clone() => Axi5RequestSignalsStruct.wide(
        addr: address,
        len: len,
        size: size,
        burst: burst,
        qos: qos,
      );
}

/// Credit selection for an AXI5 transfer.
///
/// A null [sharedCredit] lets the driver prefer a dedicated credit and fall
/// back to a shared credit. Monitors record the actual choice as a boolean.
/// {@category Models}
class Axi5CreditSelection {
  /// Resource plane carrying the transfer, independent of the credit pool.
  final int resourcePlane;

  /// Whether to require a shared credit, a dedicated credit, or either.
  final bool? sharedCredit;

  /// Selects a resource plane and optional credit source.
  const Axi5CreditSelection({this.resourcePlane = 0, this.sharedCredit});
}

/// This corresponds to mixin Axi5DataSignals from axi5_mixins.dart.
/// {@category Models}
class Axi5DataSignalsStruct {
  /// Per-beat credit selection, overriding the packet default when present.
  final Axi5CreditSelection? credit;

  /// Transaction data.
  /// Width is equal to dataWidth.
  final BigInt data;

  /// Indicates whether this is the last data transfer in a transaction.
  /// Width is always 1.
  final bool? last;

  /// Write strobes, indicate which byte lanes hold valid data.
  /// Width is equal to strbWidth.
  final BigInt? strobes;

  /// Integer view of [strobes], throwing if the value cannot fit exactly.
  @Deprecated('Use strobes for the full-width value.')
  int? get strb {
    final value = strobes;
    return value == null ? null : _legacyInt(value, 'strobes');
  }

  /// Indicator of data corruption on a given chunk.
  /// Width is equal to ceil(dataWidth/64).
  final int? poison;

  /// Optional per-beat response on AXI5 R, overriding the packet default.
  final Axi5ResponseSignalsStruct? response;

  /// Creates a data beat with an optional integer strobe mask.
  Axi5DataSignalsStruct({
    required BigInt data,
    Axi5CreditSelection? credit,
    bool? last,
    int? strb,
    int? poison,
    Axi5ResponseSignalsStruct? response,
  }) : this.wide(
          data: data,
          credit: credit,
          last: last,
          strb: strb == null ? null : BigInt.from(strb),
          poison: poison,
          response: response,
        );

  /// Creates a data beat with a full-width strobe mask.
  Axi5DataSignalsStruct.wide({
    required this.data,
    this.credit,
    this.last,
    BigInt? strb,
    this.poison,
    this.response,
  }) : strobes = strb;

  /// Creates a copy of this struct.
  Axi5DataSignalsStruct clone() => Axi5DataSignalsStruct.wide(
        data: data,
        credit: credit,
        last: last,
        strb: strobes,
        poison: poison,
        response: response?.clone(),
      );
}

/// This corresponds to mixin Axi5ResponseSignals from axi5_mixins.dart.
/// {@category Models}
class Axi5ResponseSignalsStruct {
  /// Read response, indicates the status of a read transfer.
  /// Width is equal to respWidth.
  final int? resp;

  /// Exact two-bit AXI5 busy indicator, when present.
  final int? busyLevel;

  /// Boolean view of [busyLevel] for callers using the original API.
  bool? get busy => busyLevel == null ? null : busyLevel != 0;

  /// Constructor
  Axi5ResponseSignalsStruct({this.resp, bool? busy, int? busyLevel})
      : busyLevel = busyLevel ?? (busy == null ? null : (busy ? 1 : 0)) {
    if (busyLevel != null) {
      if (busy != null) {
        throw ArgumentError('Provide busy or busyLevel, not both.');
      }
      if (busyLevel < 0 || busyLevel > 3) {
        throw ArgumentError.value(busyLevel, 'busyLevel', 'Must be 0 to 3.');
      }
    }
  }

  /// Creates a copy of this struct.
  Axi5ResponseSignalsStruct clone() =>
      Axi5ResponseSignalsStruct(resp: resp, busyLevel: busyLevel);
}

/// This corresponds to mixin Axi5MemoryAttributeSignals from axi5_mixins.dart.
/// {@category Models}
class Axi5MemoryAttributeSignalsStruct {
  /// Indicates how a transaction is required to progress through a system.
  /// Width is equal to cacheWidth.
  final int? cache;

  /// Region indicator for a transaction.
  /// Width is equal to regionWidth.
  final int? region;

  /// Memory encryption ID of transaction.
  /// Width is equal to mecIdWidth.
  final int? mecId;

  /// Constructor
  Axi5MemoryAttributeSignalsStruct({this.cache, this.region, this.mecId});

  /// Creates a copy of this struct.
  Axi5MemoryAttributeSignalsStruct clone() => Axi5MemoryAttributeSignalsStruct(
        cache: cache,
        region: region,
        mecId: mecId,
      );
}

/// This corresponds to mixin Axi5IdSignals from axi5_mixins.dart.
/// {@category Models}
class Axi5IdSignalsStruct {
  /// Identification tag for transaction.
  /// Width is equal to idWidth.
  final int? id;

  /// Coherency barrier.
  /// Width is always 1.
  final bool? idUnq;

  /// Constructor
  Axi5IdSignalsStruct({this.id, this.idUnq});

  /// Creates a copy of this struct.
  Axi5IdSignalsStruct clone() => Axi5IdSignalsStruct(id: id, idUnq: idUnq);
}

/// This corresponds to mixin Axi5ProtSignals from axi5_mixins.dart.
/// {@category Models}
class Axi5ProtSignalsStruct {
  /// Protection attributes of a transaction.
  /// Width is equal to protWidth.
  final int? prot;

  /// Non-Secure Extension.
  /// Width is always 1.
  final bool? nse;

  /// Privileged versus unprivileged access.
  /// Width is always 1.
  final bool? priv;

  /// Instruction versus data access.
  /// Width is always 1.
  final bool? inst;

  /// Physical address space of transaction.
  /// Width is equal to pasWidth.
  final int? pas;

  /// Constructor
  Axi5ProtSignalsStruct({this.prot, this.nse, this.priv, this.inst, this.pas});

  /// Creates a copy of this struct.
  Axi5ProtSignalsStruct clone() => Axi5ProtSignalsStruct(
        prot: prot,
        nse: nse,
        priv: priv,
        inst: inst,
        pas: pas,
      );
}

/// This corresponds to mixin Axi5StashSignals from axi5_mixins.dart.
/// {@category Models}
class Axi5StashSignalsStruct {
  /// Domain for requests.
  /// Width is equal to domainWidth.
  final int? domain;

  /// Stash Node ID.
  /// Width is fixed to be 11 if present.
  final int? stashNid;

  /// Stash Node ID enable.
  /// Width is always 1.
  final bool? stashNidEn;

  /// Stash Logical Processor ID.
  /// Width is fixed to be 5 if present.
  final int? stashLPid;

  /// Stash Logical Processor ID enable.
  /// Width is always 1.
  final bool? stashLPidEn;

  /// Cache maintenance operation.
  /// Width is equal to cmoWidth.
  final int? cmo;

  /// Constructor
  Axi5StashSignalsStruct({
    this.domain,
    this.stashNid,
    this.stashNidEn,
    this.stashLPid,
    this.stashLPidEn,
    this.cmo,
  });

  /// Creates a copy of this struct.
  Axi5StashSignalsStruct clone() => Axi5StashSignalsStruct(
        domain: domain,
        stashNid: stashNid,
        stashNidEn: stashNidEn,
        stashLPid: stashLPid,
        stashLPidEn: stashLPidEn,
        cmo: cmo,
      );
}

/// This corresponds to mixin Axi5MemPartTagSignals from axi5_mixins.dart.
/// {@category Models}
class Axi5MemPartTagSignalsStruct {
  /// Memory system resource partioning and monitoring.
  /// Width is equal to mpamWidth.
  final int? mpam;

  /// Tag operation.
  /// Width is always 2 if present.
  final int? tagOp;

  /// Constructor
  Axi5MemPartTagSignalsStruct({this.mpam, this.tagOp});

  /// Creates a copy of this struct.
  Axi5MemPartTagSignalsStruct clone() =>
      Axi5MemPartTagSignalsStruct(mpam: mpam, tagOp: tagOp);
}

/// This corresponds to mixin Axi5MemRespDataTagSignals from axi5_mixins.dart.
/// {@category Models}
class Axi5MemRespDataTagSignalsStruct {
  /// Tag.
  /// Width is equal to ceil(dataWidth/128)*4.
  final int? tag;

  /// Tags to update.
  /// Width is equal to ceil(dataWidth/128).
  final int? tagUpdate;

  /// Results of tag comparisons.
  /// Width is equal to 2 if present.
  final int? tagMatch;

  /// Completion response.
  /// Width is always 1.
  final bool? comp;

  /// Persist response.
  /// Width is always 1.
  final bool? persist;

  /// Constructor
  Axi5MemRespDataTagSignalsStruct({
    this.tag,
    this.tagUpdate,
    this.tagMatch,
    this.comp,
    this.persist,
  });

  /// Creates a copy of this struct.
  Axi5MemRespDataTagSignalsStruct clone() => Axi5MemRespDataTagSignalsStruct(
        tag: tag,
        tagUpdate: tagUpdate,
        tagMatch: tagMatch,
        comp: comp,
        persist: persist,
      );
}

/// This corresponds to mixin Axi5DebugSignals from axi5_mixins.dart.
/// {@category Models}
class Axi5DebugSignalsStruct {
  /// Trace signal.
  /// Width is always 1.
  final bool? trace;

  /// Loopback signal.
  /// Width is equal to loopWidth.
  final int? loop;

  /// Constructor
  Axi5DebugSignalsStruct({this.trace, this.loop});

  /// Creates a copy of this struct.
  Axi5DebugSignalsStruct clone() =>
      Axi5DebugSignalsStruct(trace: trace, loop: loop);
}

/// This corresponds to mixin Axi5MmuSignals from axi5_mixins.dart.
/// {@category Models}
class Axi5MmuSignalsStruct {
  /// MMU signal qualifier.
  /// Width is always 1.
  final bool? mmuValid;

  /// Secure stream ID.
  /// Width is equal to secSidWidth.
  final int? mmuSecSid;

  /// Stream ID.
  /// Width is equal to sidWidth.
  final int? mmuSid;

  /// Substream ID valid.
  /// Width is always 1.
  final bool? mmuSsidV;

  /// Substream ID.
  /// Width is equal to ssidWidth.
  final int? mmuSsid;

  /// Address translated indicator.
  /// Width is always 1.
  final bool? mmuAtSt;

  /// SMMU flow type.
  /// Width is always 2.
  final int? mmuFlow;

  /// Physical address space unknown.
  /// Width is always 1.
  final bool? mmuPasUnknown;

  /// Protected mode indicator.
  /// Width is always 1.
  final bool? mmuPm;

  /// Constructor
  Axi5MmuSignalsStruct({
    this.mmuValid,
    this.mmuSecSid,
    this.mmuSid,
    this.mmuSsidV,
    this.mmuSsid,
    this.mmuAtSt,
    this.mmuFlow,
    this.mmuPasUnknown,
    this.mmuPm,
  });

  /// Creates a copy of this struct.
  Axi5MmuSignalsStruct clone() => Axi5MmuSignalsStruct(
        mmuValid: mmuValid,
        mmuSecSid: mmuSecSid,
        mmuSid: mmuSid,
        mmuSsidV: mmuSsidV,
        mmuSsid: mmuSsid,
        mmuAtSt: mmuAtSt,
        mmuFlow: mmuFlow,
        mmuPasUnknown: mmuPasUnknown,
        mmuPm: mmuPm,
      );
}

/// This corresponds to mixin Axi5QualifierSignals from axi5_mixins.dart.
/// {@category Models}
class Axi5QualifierSignalsStruct {
  /// Non-secure access ID.
  /// Width is always 4 if present.
  final int? nsaId;

  /// Page based HW attributes.
  /// Width is always 4 if present.
  final int? pbha;

  /// Subsystem ID.
  /// Width is equal to subSysIdWidth.
  final int? subSysId;

  /// Arm Compression Technology valid.
  /// Width is always 1.
  final bool? actV;

  /// Arm Compression Technology.
  /// Width is equal to actWidth.
  final int? act;

  /// Constructor
  Axi5QualifierSignalsStruct({
    this.nsaId,
    this.pbha,
    this.subSysId,
    this.actV,
    this.act,
  });

  /// Creates a copy of this struct.
  Axi5QualifierSignalsStruct clone() => Axi5QualifierSignalsStruct(
        nsaId: nsaId,
        pbha: pbha,
        subSysId: subSysId,
        actV: actV,
        act: act,
      );
}

/// This corresponds to mixin Axi5ChunkSignals from axi5_mixins.dart.
/// {@category Models}
class Axi5ChunkSignalsStruct {
  /// Chunking enabled for this transaction.
  /// Width is always 1.
  final bool? chunkEn;

  /// Indicates that a given data chunk is valid.
  /// Width is always 1.
  final bool? chunkV;

  /// Indicates the chunk number being transferred.
  /// Width is equal to chunkNumWidth.
  final int? chunkNum;

  /// Indicates the chunks that are valid for this transfer.
  /// Width is equal to chunkStrbWidth.
  final int? chunkStrb;

  /// Constructor
  Axi5ChunkSignalsStruct({
    this.chunkEn,
    this.chunkV,
    this.chunkNum,
    this.chunkStrb,
  });

  /// Creates a copy of this struct.
  Axi5ChunkSignalsStruct clone() => Axi5ChunkSignalsStruct(
        chunkEn: chunkEn,
        chunkV: chunkV,
        chunkNum: chunkNum,
        chunkStrb: chunkStrb,
      );
}

/// This corresponds to mixin Axi5AtomicSignals from axi5_mixins.dart.
/// {@category Models}
class Axi5AtomicSignalsStruct {
  /// Provides information about atomic characteristics of a transaction.
  /// Width is always 1.
  final bool? lock;

  /// Atomic operation type for a transaction.
  /// Width is equal to atOpWidth.
  final int? atOp;

  /// Constructor
  Axi5AtomicSignalsStruct({this.lock, this.atOp});

  /// Creates a copy of this struct.
  Axi5AtomicSignalsStruct clone() =>
      Axi5AtomicSignalsStruct(lock: lock, atOp: atOp);
}

/// This corresponds to mixin Axi5OpcodeSignals from axi5_mixins.dart.
/// {@category Models}
class Axi5OpcodeSignalsStruct {
  /// Opcode for snoop requests.
  /// Width is equal to snpWidth.
  final int? snoop;

  /// Constructor
  Axi5OpcodeSignalsStruct({this.snoop});

  /// Creates a copy of this struct.
  Axi5OpcodeSignalsStruct clone() => Axi5OpcodeSignalsStruct(snoop: snoop);
}

/// This corresponds to mixin Axi5UserSignals from axi5_mixins.dart.
/// {@category Models}
class Axi5UserSignalsStruct {
  /// User extension.
  /// Width is equal to userWidth.
  final BigInt? userValue;

  /// Integer view of [userValue], throwing if it cannot fit exactly.
  @Deprecated('Use userValue for the full-width value.')
  int? get user {
    final value = userValue;
    return value == null ? null : _legacyInt(value, 'userValue');
  }

  /// Creates a user extension from an integer value.
  Axi5UserSignalsStruct({int? user})
      : this.wide(user: user == null ? null : BigInt.from(user));

  /// Creates a user extension without narrowing it to an [int].
  Axi5UserSignalsStruct.wide({BigInt? user}) : userValue = user;

  /// Creates a copy of this struct.
  Axi5UserSignalsStruct clone() => Axi5UserSignalsStruct.wide(user: userValue);
}
