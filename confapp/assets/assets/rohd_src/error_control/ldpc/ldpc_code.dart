// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ldpc_code.dart
// Implementation of Ldpc Code.
//
// 2026 September 19
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:meta/meta.dart';
import 'package:rohd_hcl/src/binary_math/algebra/binary_matrix.dart';
import 'package:rohd_hcl/src/exceptions.dart';

/// One edge in an LDPC Tanner graph.
typedef LdpcEdge = ({int check, int variable});

/// Software result from min-sum LDPC decoding.
@immutable
class LdpcDecodeResult {
  /// Best decoded codeword.
  final BigInt codeword;

  /// Systematic message extracted from [codeword].
  final BigInt message;

  /// Final parity-check syndrome.
  final BigInt syndrome;

  /// Whether the received hard decisions initially violated a parity check.
  final bool inputHadError;

  /// Whether decoding ended at a valid codeword.
  final bool converged;

  /// Number of min-sum iterations performed.
  final int iterationsUsed;

  /// Whether an initially invalid word converged to a valid codeword.
  bool get corrected => inputHadError && converged;

  /// Whether decoding exhausted its iteration budget without convergence.
  bool get uncorrectable => inputHadError && !converged;

  /// Creates an immutable LDPC decode result.
  const LdpcDecodeResult({
    required this.codeword,
    required this.message,
    required this.syndrome,
    required this.inputHadError,
    required this.converged,
    required this.iterationsUsed,
  });
}

/// A binary LDPC code described by a full-rank parity-check matrix.
///
/// Matrix bit `column` in row `check` connects one codeword variable to one
/// parity check. [parityColumns] selects a square invertible submatrix used to
/// solve systematic parity during encoding. When omitted, the first
/// independent columns found by Gaussian elimination are selected. Message
/// bits occupy the remaining columns in ascending column order.
///
/// The descriptor provides pure-Dart reference operations and precomputes the
/// constant generator transform used by the hardware encoder. It does not
/// prescribe a decoder schedule or message quantization.
/// {@category Error Control}
class LdpcCode {
  /// Binary parity-check matrix.
  final BinaryMatrix parityCheckMatrix;

  /// Codeword columns solved as parity during systematic encoding.
  final List<int> parityColumns;

  /// Codeword columns carrying message bits, in message-bit order.
  late final List<int> messageColumns;

  /// Constant systematic transform from message bits to codeword bits.
  late final BinaryMatrix generatorMatrix;

  /// Tanner-graph edges in check-major, variable-minor order.
  late final List<LdpcEdge> edges;

  /// Edge indices incident on each parity check.
  late final List<List<int>> checkEdges;

  /// Edge indices incident on each codeword variable.
  late final List<List<int>> variableEdges;

  /// Number of codeword bits.
  int get length => parityCheckMatrix.columnCount;

  /// Number of independent parity checks and parity bits.
  int get parityBits => parityCheckMatrix.rowCount;

  /// Number of systematic message bits.
  int get messageBits => length - parityBits;

  /// Number of Tanner-graph edges.
  int get edgeCount => edges.length;

  /// Number of variable neighbors for each parity check.
  late final List<int> checkDegrees = List<int>.unmodifiable(
    checkEdges.map((neighbors) => neighbors.length),
  );

  /// Number of check neighbors for each codeword variable.
  late final List<int> variableDegrees = List<int>.unmodifiable(
    variableEdges.map((neighbors) => neighbors.length),
  );

  /// Fraction of parity-check matrix entries that are set.
  double get density => edgeCount / (length * parityBits);

  /// Stable matrix and layout signature for generated definition names.
  String get configurationSignature =>
      '${parityCheckMatrix.configurationSignature}_'
      'P${_indexListSignature(parityColumns)}';

  /// Creates a validated binary LDPC code descriptor.
  LdpcCode({
    required this.parityCheckMatrix,
    List<int>? parityColumns,
  }) : parityColumns = List<int>.unmodifiable(
          parityColumns ?? _selectIndependentColumns(parityCheckMatrix),
        ) {
    if (parityBits >= length) {
      throw RohdHclException(
        'An LDPC code must contain at least one message column.',
      );
    }
    if (parityCheckMatrix.rank != parityBits) {
      throw RohdHclException(
        'The LDPC parity-check matrix must have full row rank.',
      );
    }
    if (this.parityColumns.length != parityBits ||
        this.parityColumns.toSet().length != parityBits ||
        this.parityColumns.any((column) => column < 0 || column >= length)) {
      throw RohdHclException(
        'parityColumns must contain one unique in-range column per check.',
      );
    }
    messageColumns = List<int>.unmodifiable([
      for (var column = 0; column < length; column++)
        if (!this.parityColumns.contains(column)) column,
    ]);

    final edgeList = <LdpcEdge>[];
    final perCheck = List.generate(parityBits, (_) => <int>[]);
    final perVariable = List.generate(length, (_) => <int>[]);
    for (var check = 0; check < parityBits; check++) {
      for (var variable = 0; variable < length; variable++) {
        if (!parityCheckMatrix.entry(check, variable)) {
          continue;
        }
        final edgeIndex = edgeList.length;
        edgeList.add((check: check, variable: variable));
        perCheck[check].add(edgeIndex);
        perVariable[variable].add(edgeIndex);
      }
    }
    if (perCheck.any((neighbors) => neighbors.length < 2)) {
      throw RohdHclException(
        'Every LDPC parity check must connect at least two variables.',
      );
    }
    if (perVariable.any((neighbors) => neighbors.isEmpty)) {
      throw RohdHclException(
        'Every LDPC codeword variable must participate in a parity check.',
      );
    }
    edges = List<LdpcEdge>.unmodifiable(edgeList);
    checkEdges = List<List<int>>.unmodifiable(
      perCheck.map(List<int>.unmodifiable),
    );
    variableEdges = List<List<int>>.unmodifiable(
      perVariable.map(List<int>.unmodifiable),
    );
    generatorMatrix = _buildGeneratorMatrix();

    for (var messageBit = 0; messageBit < messageBits; messageBit++) {
      final basisCodeword =
          generatorMatrix.multiplyVector(BigInt.one << messageBit);
      if (syndrome(basisCodeword) != BigInt.zero) {
        throw StateError(
          'Generated LDPC basis vector $messageBit violates parity checks.',
        );
      }
    }
  }

  /// Encodes one systematic message.
  BigInt encode(BigInt message) {
    _validatePackedValue(message, messageBits, 'message');
    return generatorMatrix.multiplyVector(message);
  }

  /// Computes the parity-check syndrome of [codeword].
  BigInt syndrome(BigInt codeword) {
    _validatePackedValue(codeword, length, 'codeword');
    return parityCheckMatrix.multiplyVector(codeword);
  }

  /// Whether [codeword] satisfies every parity check.
  bool isCodeword(BigInt codeword) => syndrome(codeword) == BigInt.zero;

  /// Extracts systematic message bits from [codeword].
  BigInt extractMessage(BigInt codeword) {
    _validatePackedValue(codeword, length, 'codeword');
    var message = BigInt.zero;
    for (var index = 0; index < messageColumns.length; index++) {
      if (((codeword >> messageColumns[index]) & BigInt.one) != BigInt.zero) {
        message |= BigInt.one << index;
      }
    }
    return message;
  }

  /// Decodes quantized two's-complement LLRs with flooding min-sum.
  ///
  /// Positive LLRs favor zero and negative LLRs favor one. The optional
  /// normalization factor is `normalizationNumerator / 2^normalizationShift`.
  /// [offset] is subtracted from each normalized check-node magnitude with a
  /// floor at zero. The result reports convergence, not a bounded-distance
  /// correction guarantee.
  LdpcDecodeResult decodeMinSum(
    List<int> logLikelihoodRatios, {
    required int llrWidth,
    required int maxIterations,
    int normalizationNumerator = 1,
    int normalizationShift = 0,
    int offset = 0,
  }) {
    _validateMinSumConfiguration(
      llrWidth: llrWidth,
      maxIterations: maxIterations,
      normalizationNumerator: normalizationNumerator,
      normalizationShift: normalizationShift,
      offset: offset,
    );
    if (logLikelihoodRatios.length != length) {
      throw ArgumentError.value(
        logLikelihoodRatios,
        'logLikelihoodRatios',
        'Expected one LLR per codeword variable.',
      );
    }
    final minimum = -(1 << (llrWidth - 1));
    final maximum = (1 << (llrWidth - 1)) - 1;
    if (logLikelihoodRatios
        .any((value) => value < minimum || value > maximum)) {
      throw ArgumentError.value(
        logLikelihoodRatios,
        'logLikelihoodRatios',
        "Every LLR must fit in $llrWidth-bit two's-complement.",
      );
    }

    var hardCodeword = _hardDecision(logLikelihoodRatios);
    final inputSyndrome = syndrome(hardCodeword);
    if (inputSyndrome == BigInt.zero) {
      return LdpcDecodeResult(
        codeword: hardCodeword,
        message: extractMessage(hardCodeword),
        syndrome: BigInt.zero,
        inputHadError: false,
        converged: true,
        iterationsUsed: 0,
      );
    }

    var variableToCheck = [
      for (final edge in edges) logLikelihoodRatios[edge.variable],
    ];
    var finalSyndrome = inputSyndrome;
    for (var iteration = 1; iteration <= maxIterations; iteration++) {
      final checkToVariable = List<int>.filled(edgeCount, 0);
      for (var check = 0; check < parityBits; check++) {
        final incident = checkEdges[check];
        for (final edgeIndex in incident) {
          var negative = false;
          var minimumMagnitude = 1 << (llrWidth - 1);
          for (final otherEdge in incident) {
            if (otherEdge == edgeIndex) {
              continue;
            }
            final value = variableToCheck[otherEdge];
            negative ^= value < 0;
            minimumMagnitude = min(minimumMagnitude, value.abs());
          }
          final normalized =
              (minimumMagnitude * normalizationNumerator) >> normalizationShift;
          final magnitude = max(0, normalized - offset);
          checkToVariable[edgeIndex] = negative ? -magnitude : magnitude;
        }
      }

      final nextVariableToCheck = List<int>.filled(edgeCount, 0);
      final posterior = List<int>.filled(length, 0);
      for (var variable = 0; variable < length; variable++) {
        final incident = variableEdges[variable];
        posterior[variable] = _saturateSigned(
          logLikelihoodRatios[variable] +
              incident.fold(
                0,
                (sum, edgeIndex) => sum + checkToVariable[edgeIndex],
              ),
          llrWidth,
        );
        for (final edgeIndex in incident) {
          nextVariableToCheck[edgeIndex] = _saturateSigned(
            logLikelihoodRatios[variable] +
                incident.where((otherEdge) => otherEdge != edgeIndex).fold(
                      0,
                      (sum, otherEdge) => sum + checkToVariable[otherEdge],
                    ),
            llrWidth,
          );
        }
      }
      hardCodeword = _hardDecision(posterior);
      finalSyndrome = syndrome(hardCodeword);
      if (finalSyndrome == BigInt.zero) {
        return LdpcDecodeResult(
          codeword: hardCodeword,
          message: extractMessage(hardCodeword),
          syndrome: BigInt.zero,
          inputHadError: true,
          converged: true,
          iterationsUsed: iteration,
        );
      }
      variableToCheck = nextVariableToCheck;
    }

    return LdpcDecodeResult(
      codeword: hardCodeword,
      message: extractMessage(hardCodeword),
      syndrome: finalSyndrome,
      inputHadError: true,
      converged: false,
      iterationsUsed: maxIterations,
    );
  }

  /// Decodes quantized two's-complement LLRs with layered min-sum.
  ///
  /// Checks are processed in matrix-row order. Each new check-to-variable
  /// message immediately updates the associated variable belief, so later
  /// checks in the same iteration observe the refined value. This ordering
  /// matches [QcLdpcLayerSchedule] for a quasi-cyclic code because checks in
  /// each parallel schedule step update disjoint variables.
  LdpcDecodeResult decodeLayeredMinSum(
    List<int> logLikelihoodRatios, {
    required int llrWidth,
    required int maxIterations,
    int normalizationNumerator = 1,
    int normalizationShift = 0,
    int offset = 0,
  }) {
    _validateMinSumConfiguration(
      llrWidth: llrWidth,
      maxIterations: maxIterations,
      normalizationNumerator: normalizationNumerator,
      normalizationShift: normalizationShift,
      offset: offset,
    );
    if (logLikelihoodRatios.length != length) {
      throw ArgumentError.value(
        logLikelihoodRatios,
        'logLikelihoodRatios',
        'Expected one LLR per codeword variable.',
      );
    }
    final minimum = -(1 << (llrWidth - 1));
    final maximum = (1 << (llrWidth - 1)) - 1;
    if (logLikelihoodRatios
        .any((value) => value < minimum || value > maximum)) {
      throw ArgumentError.value(
        logLikelihoodRatios,
        'logLikelihoodRatios',
        "Every LLR must fit in $llrWidth-bit two's-complement.",
      );
    }

    final beliefs = List<int>.of(logLikelihoodRatios);
    final checkMessages = List<int>.filled(edgeCount, 0);
    var hardCodeword = _hardDecision(beliefs);
    final inputSyndrome = syndrome(hardCodeword);
    if (inputSyndrome == BigInt.zero) {
      return LdpcDecodeResult(
        codeword: hardCodeword,
        message: extractMessage(hardCodeword),
        syndrome: BigInt.zero,
        inputHadError: false,
        converged: true,
        iterationsUsed: 0,
      );
    }

    var finalSyndrome = inputSyndrome;
    for (var iteration = 1; iteration <= maxIterations; iteration++) {
      for (var check = 0; check < parityBits; check++) {
        final incident = checkEdges[check];
        final extrinsic = [
          for (final edgeIndex in incident)
            _saturateSigned(
              beliefs[edges[edgeIndex].variable] - checkMessages[edgeIndex],
              llrWidth,
            ),
        ];
        final magnitudes = [
          for (final value in extrinsic) value.abs(),
        ];
        var minimumMagnitude = 1 << llrWidth;
        var secondMinimumMagnitude = 1 << llrWidth;
        var minimumIndex = 0;
        var totalNegative = false;
        for (var index = 0; index < extrinsic.length; index++) {
          totalNegative ^= extrinsic[index] < 0;
          if (magnitudes[index] < minimumMagnitude) {
            secondMinimumMagnitude = minimumMagnitude;
            minimumMagnitude = magnitudes[index];
            minimumIndex = index;
          } else if (magnitudes[index] < secondMinimumMagnitude) {
            secondMinimumMagnitude = magnitudes[index];
          }
        }

        final nextMessages = List<int>.filled(incident.length, 0);
        for (var index = 0; index < incident.length; index++) {
          final selectedMagnitude =
              index == minimumIndex ? secondMinimumMagnitude : minimumMagnitude;
          final normalized = (selectedMagnitude * normalizationNumerator) >>
              normalizationShift;
          final magnitude = max(0, normalized - offset);
          final negative = totalNegative ^ (extrinsic[index] < 0);
          final signedMagnitude =
              negative ? -magnitude : min(magnitude, maximum);
          nextMessages[index] = signedMagnitude;
        }
        for (var index = 0; index < incident.length; index++) {
          final edgeIndex = incident[index];
          final variable = edges[edgeIndex].variable;
          beliefs[variable] = _saturateSigned(
            extrinsic[index] + nextMessages[index],
            llrWidth,
          );
          checkMessages[edgeIndex] = nextMessages[index];
        }
      }

      hardCodeword = _hardDecision(beliefs);
      finalSyndrome = syndrome(hardCodeword);
      if (finalSyndrome == BigInt.zero) {
        return LdpcDecodeResult(
          codeword: hardCodeword,
          message: extractMessage(hardCodeword),
          syndrome: BigInt.zero,
          inputHadError: true,
          converged: true,
          iterationsUsed: iteration,
        );
      }
    }

    return LdpcDecodeResult(
      codeword: hardCodeword,
      message: extractMessage(hardCodeword),
      syndrome: finalSyndrome,
      inputHadError: true,
      converged: false,
      iterationsUsed: maxIterations,
    );
  }

  BinaryMatrix _buildGeneratorMatrix() {
    final parityRows = [
      for (var check = 0; check < parityBits; check++)
        _selectColumns(parityCheckMatrix.row(check), parityColumns),
    ];
    final inverse = BinaryMatrix(
      _invertSquareMatrix(parityRows, parityBits),
      columnCount: parityBits,
    );
    final generatorRows = List<BigInt>.filled(length, BigInt.zero);

    for (var messageBit = 0; messageBit < messageBits; messageBit++) {
      final messageColumn = messageColumns[messageBit];
      generatorRows[messageColumn] |= BigInt.one << messageBit;

      var checkContribution = BigInt.zero;
      for (var check = 0; check < parityBits; check++) {
        if (parityCheckMatrix.entry(check, messageColumn)) {
          checkContribution |= BigInt.one << check;
        }
      }
      final parityValue = inverse.multiplyVector(checkContribution);
      for (var parityBit = 0; parityBit < parityBits; parityBit++) {
        if (((parityValue >> parityBit) & BigInt.one) != BigInt.zero) {
          generatorRows[parityColumns[parityBit]] |= BigInt.one << messageBit;
        }
      }
    }
    return BinaryMatrix(generatorRows, columnCount: messageBits);
  }

  static BigInt _hardDecision(List<int> logLikelihoodRatios) {
    var value = BigInt.zero;
    for (var variable = 0; variable < logLikelihoodRatios.length; variable++) {
      if (logLikelihoodRatios[variable] < 0) {
        value |= BigInt.one << variable;
      }
    }
    return value;
  }

  static int _saturateSigned(int value, int width) {
    final minimum = -(1 << (width - 1));
    final maximum = (1 << (width - 1)) - 1;
    return value.clamp(minimum, maximum);
  }
}

/// A quasi-cyclic LDPC descriptor expanded from circulant shift values.
///
/// A base-matrix entry of `-1` creates an all-zero submatrix. A non-negative
/// entry `shift` creates a `liftingSize` identity matrix whose set bit in local
/// row `r` is at column `(r + shift) mod liftingSize`.
///
/// [parityBlockColumns], when supplied, must contain one base-matrix column
/// per base row. Every bit column in those blocks becomes a parity column.
/// Omitting it lets [LdpcCode] choose independent parity columns automatically.
/// {@category Error Control}
class QcLdpcCode extends LdpcCode {
  /// Immutable quasi-cyclic base matrix.
  final List<List<int>> baseMatrix;

  /// Circulant dimension.
  final int liftingSize;

  /// Configured parity-block columns, or empty when selected automatically.
  final List<int> parityBlockColumns;

  /// Number of rows in [baseMatrix].
  int get baseRowCount => baseMatrix.length;

  /// Number of columns in [baseMatrix].
  int get baseColumnCount => baseMatrix.first.length;

  /// Number of non-zero circulant blocks in [baseMatrix].
  int get baseConnectionCount =>
      baseMatrix.expand((row) => row).where((shift) => shift >= 0).length;

  /// Creates and expands a quasi-cyclic LDPC code.
  QcLdpcCode({
    required List<List<int>> baseMatrix,
    required this.liftingSize,
    List<int>? parityBlockColumns,
  })  : baseMatrix = _copyBaseMatrix(baseMatrix),
        parityBlockColumns =
            List<int>.unmodifiable(parityBlockColumns ?? const []),
        super(
          parityCheckMatrix: _expandBaseMatrix(baseMatrix, liftingSize),
          parityColumns: parityBlockColumns == null
              ? null
              : _expandParityBlockColumns(
                  baseMatrix,
                  liftingSize,
                  parityBlockColumns,
                ),
        );
}

/// One Tanner-graph edge placed in a QC-LDPC layer schedule.
@immutable
class QcLdpcScheduledEdge {
  /// Edge index in [LdpcCode.edges].
  final int edgeIndex;

  /// Expanded parity-check row.
  final int checkIndex;

  /// Expanded codeword-variable column.
  final int variableIndex;

  /// Base-matrix row containing this edge.
  final int baseRow;

  /// Base-matrix column containing this edge.
  final int baseColumn;

  /// Circulant shift from the base-matrix entry.
  final int circulantShift;

  /// Conflict-free variable-belief bank.
  final int variableBank;

  /// Address within [variableBank].
  final int variableAddress;

  /// Conflict-free check-message bank.
  final int messageBank;

  /// Address within [messageBank].
  final int messageAddress;

  /// Creates one immutable scheduled edge.
  const QcLdpcScheduledEdge({
    required this.edgeIndex,
    required this.checkIndex,
    required this.variableIndex,
    required this.baseRow,
    required this.baseColumn,
    required this.circulantShift,
    required this.variableBank,
    required this.variableAddress,
    required this.messageBank,
    required this.messageAddress,
  });
}

/// One partially parallel QC-LDPC layer step.
@immutable
class QcLdpcLayerStep {
  /// Base-matrix row processed by this step.
  final int baseRow;

  /// Parallel group within the lifted base row.
  final int group;

  /// Tanner edges processed by each parallel check lane.
  final List<List<QcLdpcScheduledEdge>> laneEdges;

  /// Creates one immutable layer step.
  QcLdpcLayerStep({
    required this.baseRow,
    required this.group,
    required Iterable<List<QcLdpcScheduledEdge>> laneEdges,
  }) : laneEdges = List<List<QcLdpcScheduledEdge>>.unmodifiable(
          laneEdges.map(List<QcLdpcScheduledEdge>.unmodifiable),
        );
}

/// Conflict-free bank and address schedule for a QC-LDPC decoder.
///
/// [parallelism] lifted check rows from one base-matrix row are processed in
/// each [steps] entry. It must divide [QcLdpcCode.liftingSize].
///
/// Variable beliefs are banked by `(baseColumn, localColumn % parallelism)`;
/// edge messages are banked by `(baseConnection, localRow % parallelism)`.
/// Each bank has `liftingSize / parallelism` addresses. Every scheduled step
/// therefore touches each bank at most once and covers every Tanner edge
/// exactly once per complete iteration.
/// {@category Error Control}
@immutable
class QcLdpcLayerSchedule {
  /// Quasi-cyclic code being scheduled.
  final QcLdpcCode code;

  /// Number of expanded check rows processed concurrently.
  final int parallelism;

  /// Number of parallel groups in each base-matrix row.
  late final int groupsPerLayer = code.liftingSize ~/ parallelism;

  /// Number of variable-belief banks.
  late final int variableBankCount = code.baseColumnCount * parallelism;

  /// Number of entries in each variable-belief bank.
  late final int variableBankDepth = code.liftingSize ~/ parallelism;

  /// Number of check-message banks.
  late final int messageBankCount = code.baseConnectionCount * parallelism;

  /// Number of entries in each check-message bank.
  late final int messageBankDepth = code.liftingSize ~/ parallelism;

  /// Ordered base-row/group processing steps.
  late final List<QcLdpcLayerStep> steps = _buildSteps();

  /// Number of cycles in one complete layer sweep.
  int get stepCount => steps.length;

  /// Creates a conflict-free QC-LDPC layer schedule.
  QcLdpcLayerSchedule({
    required this.code,
    required this.parallelism,
  }) {
    if (parallelism < 1 || code.liftingSize % parallelism != 0) {
      throw ArgumentError.value(
        parallelism,
        'parallelism',
        'Must be a positive divisor of the QC lifting size.',
      );
    }
  }

  List<QcLdpcLayerStep> _buildSteps() {
    final edgeByEndpoints = <(int, int), int>{
      for (var edgeIndex = 0; edgeIndex < code.edgeCount; edgeIndex++)
        (
          code.edges[edgeIndex].check,
          code.edges[edgeIndex].variable,
        ): edgeIndex,
    };
    final baseConnectionIndices = <(int, int), int>{};
    var baseConnection = 0;
    for (var baseRow = 0; baseRow < code.baseRowCount; baseRow++) {
      for (var baseColumn = 0;
          baseColumn < code.baseColumnCount;
          baseColumn++) {
        if (code.baseMatrix[baseRow][baseColumn] >= 0) {
          baseConnectionIndices[(baseRow, baseColumn)] = baseConnection++;
        }
      }
    }

    final scheduledEdges = <int>{};
    final result = <QcLdpcLayerStep>[];
    for (var baseRow = 0; baseRow < code.baseRowCount; baseRow++) {
      for (var group = 0; group < groupsPerLayer; group++) {
        final lanes = <List<QcLdpcScheduledEdge>>[];
        for (var lane = 0; lane < parallelism; lane++) {
          final localRow = group * parallelism + lane;
          final checkIndex = baseRow * code.liftingSize + localRow;
          final edges = <QcLdpcScheduledEdge>[];
          for (var baseColumn = 0;
              baseColumn < code.baseColumnCount;
              baseColumn++) {
            final shift = code.baseMatrix[baseRow][baseColumn];
            if (shift < 0) {
              continue;
            }
            final localColumn = (localRow + shift) % code.liftingSize;
            final variableIndex = baseColumn * code.liftingSize + localColumn;
            final edgeIndex = edgeByEndpoints[(checkIndex, variableIndex)];
            if (edgeIndex == null) {
              throw StateError(
                'Expanded QC edge ($checkIndex, $variableIndex) is missing.',
              );
            }
            final connectionIndex =
                baseConnectionIndices[(baseRow, baseColumn)]!;
            edges.add(
              QcLdpcScheduledEdge(
                edgeIndex: edgeIndex,
                checkIndex: checkIndex,
                variableIndex: variableIndex,
                baseRow: baseRow,
                baseColumn: baseColumn,
                circulantShift: shift,
                variableBank:
                    baseColumn * parallelism + localColumn % parallelism,
                variableAddress: localColumn ~/ parallelism,
                messageBank:
                    connectionIndex * parallelism + localRow % parallelism,
                messageAddress: localRow ~/ parallelism,
              ),
            );
            scheduledEdges.add(edgeIndex);
          }
          lanes.add(edges);
        }
        final variableBanks = [
          for (final edge in lanes.expand((laneEdges) => laneEdges))
            edge.variableBank,
        ];
        final messageBanks = [
          for (final edge in lanes.expand((laneEdges) => laneEdges))
            edge.messageBank,
        ];
        if (variableBanks.toSet().length != variableBanks.length ||
            messageBanks.toSet().length != messageBanks.length) {
          throw StateError(
            'QC schedule step ($baseRow, $group) has a bank conflict.',
          );
        }
        result.add(
          QcLdpcLayerStep(
            baseRow: baseRow,
            group: group,
            laneEdges: lanes,
          ),
        );
      }
    }
    if (scheduledEdges.length != code.edgeCount) {
      throw StateError(
        'QC schedule must cover every Tanner edge exactly once.',
      );
    }
    return List<QcLdpcLayerStep>.unmodifiable(result);
  }
}

List<int> _selectIndependentColumns(BinaryMatrix matrix) {
  if (matrix.rowCount >= matrix.columnCount || matrix.rank != matrix.rowCount) {
    throw RohdHclException(
      'The parity-check matrix must be full row rank with fewer rows than '
      'columns.',
    );
  }
  final working = List<BigInt>.of(matrix.rows);
  final selected = <int>[];
  var pivotRow = 0;
  for (var column = 0;
      column < matrix.columnCount && pivotRow < matrix.rowCount;
      column++) {
    var pivot = -1;
    for (var row = pivotRow; row < matrix.rowCount; row++) {
      if (((working[row] >> column) & BigInt.one) != BigInt.zero) {
        pivot = row;
        break;
      }
    }
    if (pivot < 0) {
      continue;
    }
    final temporary = working[pivotRow];
    working[pivotRow] = working[pivot];
    working[pivot] = temporary;
    for (var row = 0; row < matrix.rowCount; row++) {
      if (row != pivotRow &&
          ((working[row] >> column) & BigInt.one) != BigInt.zero) {
        working[row] ^= working[pivotRow];
      }
    }
    selected.add(column);
    pivotRow++;
  }
  if (selected.length != matrix.rowCount) {
    throw RohdHclException(
      'Could not select an invertible parity submatrix.',
    );
  }
  return selected;
}

BigInt _selectColumns(BigInt row, List<int> columns) {
  var selected = BigInt.zero;
  for (var index = 0; index < columns.length; index++) {
    if (((row >> columns[index]) & BigInt.one) != BigInt.zero) {
      selected |= BigInt.one << index;
    }
  }
  return selected;
}

List<BigInt> _invertSquareMatrix(List<BigInt> rows, int size) {
  final mask = (BigInt.one << size) - BigInt.one;
  final working = [
    for (var row = 0; row < size; row++)
      (rows[row] & mask) | (BigInt.one << (size + row)),
  ];
  for (var column = 0; column < size; column++) {
    var pivot = -1;
    for (var row = column; row < size; row++) {
      if (((working[row] >> column) & BigInt.one) != BigInt.zero) {
        pivot = row;
        break;
      }
    }
    if (pivot < 0) {
      throw RohdHclException(
        'Selected LDPC parity columns do not form an invertible matrix.',
      );
    }
    final temporary = working[column];
    working[column] = working[pivot];
    working[pivot] = temporary;
    for (var row = 0; row < size; row++) {
      if (row != column &&
          ((working[row] >> column) & BigInt.one) != BigInt.zero) {
        working[row] ^= working[column];
      }
    }
  }
  return [
    for (var row = 0; row < size; row++) (working[row] >> size) & mask,
  ];
}

List<List<int>> _copyBaseMatrix(List<List<int>> baseMatrix) {
  _validateBaseMatrix(baseMatrix, 1, validateShifts: false);
  return List<List<int>>.unmodifiable(
    baseMatrix.map(List<int>.unmodifiable),
  );
}

BinaryMatrix _expandBaseMatrix(List<List<int>> baseMatrix, int liftingSize) {
  _validateBaseMatrix(baseMatrix, liftingSize);
  final baseRows = baseMatrix.length;
  final baseColumns = baseMatrix.first.length;
  final rows = List<BigInt>.filled(baseRows * liftingSize, BigInt.zero);
  for (var baseRow = 0; baseRow < baseRows; baseRow++) {
    for (var baseColumn = 0; baseColumn < baseColumns; baseColumn++) {
      final shift = baseMatrix[baseRow][baseColumn];
      if (shift < 0) {
        continue;
      }
      for (var localRow = 0; localRow < liftingSize; localRow++) {
        final row = baseRow * liftingSize + localRow;
        final column =
            baseColumn * liftingSize + (localRow + shift) % liftingSize;
        rows[row] |= BigInt.one << column;
      }
    }
  }
  return BinaryMatrix(rows, columnCount: baseColumns * liftingSize);
}

List<int> _expandParityBlockColumns(
  List<List<int>> baseMatrix,
  int liftingSize,
  List<int> parityBlockColumns,
) {
  _validateBaseMatrix(baseMatrix, liftingSize);
  final baseColumnCount = baseMatrix.first.length;
  if (parityBlockColumns.length != baseMatrix.length ||
      parityBlockColumns.toSet().length != parityBlockColumns.length ||
      parityBlockColumns
          .any((column) => column < 0 || column >= baseColumnCount)) {
    throw RohdHclException(
      'parityBlockColumns must contain one unique base column per base row.',
    );
  }
  return [
    for (final blockColumn in parityBlockColumns)
      for (var localColumn = 0; localColumn < liftingSize; localColumn++)
        blockColumn * liftingSize + localColumn,
  ];
}

void _validateBaseMatrix(
  List<List<int>> baseMatrix,
  int liftingSize, {
  bool validateShifts = true,
}) {
  if (liftingSize < 1) {
    throw RohdHclException('LDPC lifting size must be positive.');
  }
  if (baseMatrix.isEmpty ||
      baseMatrix.first.isEmpty ||
      baseMatrix.any((row) => row.length != baseMatrix.first.length)) {
    throw RohdHclException(
      'The QC-LDPC base matrix must be non-empty and rectangular.',
    );
  }
  if (baseMatrix.length >= baseMatrix.first.length) {
    throw RohdHclException(
      'The QC-LDPC base matrix must have fewer rows than columns.',
    );
  }
  if (validateShifts &&
      baseMatrix
          .expand((row) => row)
          .any((shift) => shift < -1 || shift >= liftingSize)) {
    throw RohdHclException(
      'QC-LDPC shifts must be -1 or less than the lifting size.',
    );
  }
}

void _validatePackedValue(BigInt value, int width, String name) {
  if (value.isNegative || value >= (BigInt.one << width)) {
    throw ArgumentError.value(value, name, 'Must fit in $width bits.');
  }
}

String _indexListSignature(List<int> values) {
  final prime = BigInt.parse('100000001b3', radix: 16);
  final mask = BigInt.parse('ffffffffffffffff', radix: 16);
  var hash = BigInt.parse('cbf29ce484222325', radix: 16);
  for (final value in values) {
    var remaining = BigInt.from(value);
    do {
      hash ^= remaining & BigInt.from(0xff);
      hash = (hash * prime) & mask;
      remaining >>= 8;
    } while (remaining != BigInt.zero);
    hash ^= BigInt.from(0xff);
    hash = (hash * prime) & mask;
  }
  return hash.toRadixString(16).padLeft(16, '0');
}

void _validateMinSumConfiguration({
  required int llrWidth,
  required int maxIterations,
  required int normalizationNumerator,
  required int normalizationShift,
  required int offset,
}) {
  if (llrWidth < 3) {
    throw ArgumentError.value(
      llrWidth,
      'llrWidth',
      'Must be at least three.',
    );
  }
  if (maxIterations < 1) {
    throw ArgumentError.value(
      maxIterations,
      'maxIterations',
      'Must be positive.',
    );
  }
  if (normalizationShift < 0 ||
      normalizationNumerator < 1 ||
      normalizationNumerator > (1 << normalizationShift)) {
    throw ArgumentError(
      'The normalization factor must be in (0, 1] and represented as '
      'normalizationNumerator / 2^normalizationShift.',
    );
  }
  if (offset < 0 || offset >= (1 << (llrWidth - 1))) {
    throw ArgumentError.value(
      offset,
      'offset',
      'Must fit in the non-negative LLR magnitude range.',
    );
  }
}
