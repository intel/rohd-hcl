// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_request_response_fabric.dart
// Ready/valid attachments for a non-coherent request/response fabric.
//
// 2026 December 11
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Ready/valid shell for a single-beat [RequestResponseFabric].
///
/// Client ports carry local tags. Manager ports carry the tag and client
/// index together in a [ResourceTransaction]. Requests and responses have
/// stable output offers under backpressure. This shell does not implement a
/// standard bus, coherence, or multi-beat transactions.
///
/// Managers may reply in any order. For one target that always replies in
/// request order, [ReadyValidRequestResponseRouter] needs no tags.
/// {@category Interconnect}
class ReadyValidRequestResponseFabric<RequestType extends Logic,
    ResponseType extends Logic> extends Module {
  /// Registered request channels from clients.
  late final List<ReadyValidInterface<Tagged<RequestType>>> clientRequests;

  /// Registered reply channels to clients.
  late final List<ReadyValidInterface<Tagged<FabricResponse<ResponseType>>>>
      clientResponses;

  /// Registered request channels to managers.
  late final List<ReadyValidInterface<ResourceTransaction<RequestType>>>
      managerRequests;

  /// Registered reply channels from managers.
  late final List<ReadyValidInterface<ResourceTransaction<ResponseType>>>
      managerResponses;

  /// Shared protocol-neutral routing and ownership implementation.
  late final RequestResponseFabric<RequestType, ResponseType> core;

  /// One bit per manager whose accepted reply did not match issued ownership.
  Logic get invalidResponse => output('invalidResponse');

  /// Connects client and manager channels using a disjoint [addressMap].
  ReadyValidRequestResponseFabric({
    required Logic clk,
    required Logic reset,
    required List<ReadyValidInterface<Tagged<RequestType>>> clientRequests,
    required List<ReadyValidInterface<Tagged<FabricResponse<ResponseType>>>>
        clientResponses,
    required List<ReadyValidInterface<ResourceTransaction<RequestType>>>
        managerRequests,
    required List<ReadyValidInterface<ResourceTransaction<ResponseType>>>
        managerResponses,
    required TransactionKeyGenerator<RequestType> addressOf,
    required String addressOfName,
    required List<RouteTableEntry> addressMap,
    super.name = 'ready_valid_request_response_fabric',
  }) : super(
          definitionName: widthQualifiedDefinitionName(
            'ReadyValidRequestResponseFabric_C${clientRequests.length}_'
            'M${managerRequests.length}_A${addressOfName}_',
            [
              for (final port in clientRequests) port.data,
              for (final port in clientResponses) port.data,
              for (final port in managerRequests) port.data,
              for (final port in managerResponses) port.data,
            ],
          ),
        ) {
    final clientCount = clientRequests.length;
    final managerCount = managerRequests.length;
    if (clientCount == 0 ||
        managerCount == 0 ||
        clientResponses.length != clientCount ||
        managerResponses.length != managerCount) {
      throw ArgumentError(
        'Provide nonempty paired request and reply lists for both sides.',
      );
    }
    final tagWidth = clientRequests.first.data.tagWidth;
    if (clientResponses.any((port) => port.data.tagWidth != tagWidth) ||
        managerRequests.any(
          (port) =>
              port.data.tagWidth != tagWidth ||
              port.data.resourceCount != clientCount,
        )) {
      throw ArgumentError(
        'All tag widths must match, and manager requests must have '
        'one selectable resource per client.',
      );
    }
    if (!rohdPayloadsCompatible([
          for (final port in clientRequests) port.data.data,
          for (final port in managerRequests) port.data.data,
        ], allowRenamedClones: true) ||
        !rohdPayloadsCompatible([
          for (final port in managerResponses) port.data.data,
          for (final port in clientResponses) port.data.data.data,
        ], allowRenamedClones: true)) {
      throw ArgumentError('Request or reply payload shapes are incompatible.');
    }
    List<ReadyValidInterface<T>> register<T extends Logic>(
      List<ReadyValidInterface<T>> ports,
      PairRole role,
      String prefix,
    ) =>
        List.unmodifiable([
          for (final (index, port) in ports.indexed)
            addPairInterface(
              port,
              role,
              uniquify: (original) => '${prefix}_${index}_$original',
            ),
        ]);
    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    this.clientRequests = register(
      clientRequests,
      PairRole.consumer,
      'client_req',
    );
    this.clientResponses = register(
      clientResponses,
      PairRole.provider,
      'client_rsp',
    );
    this.managerRequests = register(
      managerRequests,
      PairRole.provider,
      'manager_req',
    );
    this.managerResponses = register(
      managerResponses,
      PairRole.consumer,
      'manager_rsp',
    );

    List<FabricOffer<T>> prepare<T extends Logic>(
      List<ReadyValidInterface<T>> ports,
      String role,
    ) {
      for (final port in ports) {
        port.requireProviderComposableWith(
          ReadyValidContract.validThenReady,
          consumerName: '$name $role',
        );
      }
      return [
        for (final port in ports)
          (valid: Logic(), payload: cloneTypedPayload(port.data)),
      ];
    }

    final requests = prepare(this.clientRequests, 'client requests');
    final responses = prepare(this.managerResponses, 'manager replies');
    final requestServices = List.generate(managerCount, (_) => Logic());
    final responseServices = List.generate(clientCount, (_) => Logic());
    core = RequestResponseFabric(
      clk: localClk,
      reset: localReset,
      clientRequests: requests,
      clientResponseServices: responseServices.rconcat(),
      managerResponses: responses,
      managerRequestServices: requestServices.rconcat(),
      addressOf: addressOf,
      addressOfName: addressOfName,
      addressMap: addressMap,
      name: 'core',
    );
    addOutput('invalidResponse', width: managerCount) <= core.invalidResponse;

    void attachIngress<T extends Logic>(
      List<ReadyValidInterface<T>> ports,
      List<FabricOffer<T>> offers,
      Logic accepted,
    ) {
      final policy = ReadyValidIngressAttachmentPolicy<T>(
        supportsSameCycleReplacement: true,
        coreGatesAccept: true,
      );
      for (final (index, port) in ports.indexed) {
        policy.attach(
          upstream: port,
          canAccept: accepted[index],
          accept: offers[index].valid,
          payload: offers[index].payload,
        );
      }
    }

    void attachEgress<T extends Logic>(
      List<ReadyValidInterface<T>> ports,
      List<FabricOffer<T>> offers,
      List<Logic> services,
    ) {
      final policy = ReadyValidEgressAttachmentPolicy<T>(
        coreGatesTransfer: true,
      );
      for (final (index, port) in ports.indexed) {
        // The data field inside the typed envelope may be a packed bridge.
        final payload = cloneTypedPayload(port.data)
          ..gets(offers[index].payload);
        policy.attach(
          downstream: port,
          offerValid: offers[index].valid,
          payload: payload,
          transfer: services[index],
        );
      }
    }

    attachIngress(this.clientRequests, requests, core.clientRequestAccepted);
    attachIngress(
      this.managerResponses,
      responses,
      core.managerResponseAccepted,
    );
    attachEgress(this.managerRequests, core.requestOffers, requestServices);
    attachEgress(this.clientResponses, core.clientResponses, responseServices);
  }
}
