# Deprecation Plan

This lists the deprecated APIs that remain and what the next **breaking**
ROHD-HCL release does with them. Every deprecated name and forwarding library
below is removed at that release unless its section says otherwise.
Completed migrations are recorded in the [changelog](CHANGELOG.md), not here.
Keep each deprecated API and its behavior until its replacement and migration
instructions are ready.

## When to deprecate

- **Unpublished classes** change their API directly; they need no deprecation
  or compatibility wrapper.
- **Published abstract bases** may gain a type parameter bounded by `Logic`,
  as `Memory<LogicType>` and `AssociativeMemory<KeyType>` do. A bare reference
  then means the `Logic` form, so existing code keeps compiling.
- **Published concrete classes** whose API or generated hardware would change
  keep their legacy form in the main barrel, deprecated, while a generic
  same-named class is published from its own entry point.
- **Published defaults that gain scope-dependent behavior** change only when
  the new scope is active, so explicit callers and existing code are
  unaffected and nothing is deprecated. A defaulted parameter becomes nullable
  for this, as `Cache.dataStorage` did; `CsrImplementationScope.current`
  likewise follows a model-backed `MemoryConfigurationScope`.

## Model naming

Behavioral implementations use `<Component>Model` for ROHD/Dart,
`<Component>ModelVerilog` for Verilog, and
`<Component>ModelSystemC` for SystemC. The released names below are deprecated
and retained for compatibility until the next breaking release.
Use only canonical names in new code, internal callers, documentation, and
examples; compatibility tests may exercise deprecated names.

| Deprecated released name | Canonical name |
| --- | --- |
| `AssociativeSoftware*` | `AssociativeModel*` |
| `BehavioralParallelAssociativeMemory`, `BehavioralParallelAssociativeDescription`, `behavioralParallelAssociativeMemoryFunctor` | `ParallelAssociativeMemoryModel`, `ParallelAssociativeMemoryModelDescription`, `parallelAssociativeMemoryModelFunctor` |
| `BehavioralCache`, `BehavioralCacheBlock`, `BehavioralCacheBackingStore`, `BehavioralCacheBackingStoreImage`, `BehavioralCacheReplacement`, `BehavioralCacheRoundRobin`, `BehavioralCacheImage` | Corresponding `CacheModel*` names |
| `SnapshotableBehavioralCacheReplacement` | `SnapshotableCacheModelReplacement` |
| `CacheSchedulerDescription` and `BehavioralFixedPriorityCacheScheduler` | `CacheSchedulerModelDescription` and `FixedPriorityCacheSchedulerModel` |
| `BehavioralReplacement*` | Corresponding `ReplacementPolicyModel*` names |
| `CsrSoftwareModel` and `CsrSoftwareExecutionImage` | `CsrModel` and `CsrModelExecutionImage` |
| `BehavioralModel`, `BehavioralModelDescription`, the `BehavioralModelProvider` interface and every `behavioralModel` getter | `ComponentModel`, `ComponentModelDescription`, `ComponentModelProvider` and `componentModel` |
| `generateBehavioralSystemC`, `generateBehavioralSystemCHierarchy`, `BehavioralSystemCHierarchy`, `BehavioralSystemCSelector` | `generateModelSystemC`, `generateModelSystemCHierarchy`, `ModelSystemCHierarchy`, `ModelSystemCSelector` |
| `CsrImplementation.software`, `CsrImplementationConfiguration.software` | `CsrImplementation.model`, `CsrImplementationConfiguration.model` |
| `CacheDataStorage.behavioral`, `CacheReplacement.behavioral`, `behavioralRegisterFileArray` | `CacheDataStorage.model`, `CacheReplacement.model`, `registerFileModelArray` |
| `MemoryStateAccessCapabilities.softwareModel` | `MemoryStateAccessCapabilities.model` |

`CsrTop.softwareModel` remains deprecated in favor of `CsrTop.model`.
`BehavioralCacheOperation` remains the separately deprecated alias of
`CacheBackingOperation`.
Legacy providers remain discoverable by the new model exporters. Enum names,
model identities and generated default module names now use the new spelling;
the aliases preserve source compatibility but not serialized names.

The following released internal import paths are deprecated forwarding
libraries. Prefer the public `package:rohd_hcl/rohd_hcl.dart` barrel when it
exports the needed declaration; otherwise use the replacement path.

| Deprecated path under `lib/src/memory/` | Replacement under `lib/src/memory/` |
| --- | --- |
| `associative/associative_software_model.dart` | `associative/associative_model.dart` |
| `associative/associative_software_systemc.dart` | `associative/associative_model_systemc.dart` |
| `associative/behavioral_parallel_systemc.dart` | `associative/parallel_associative_memory_model_systemc.dart` |
| `cache/behavioral_cache.dart` | `cache/cache_model.dart` |
| `cache/behavioral_cache_scheduler.dart` | `cache/cache_scheduler_model.dart` |
| `csr/csr_software_model.dart` | `csr/csr_model.dart` |
| `replacement/behavioral_replacement.dart` | `replacement/replacement_policy_model.dart` |
| `replacement/behavioral_replacement_systemc.dart` | `replacement/replacement_policy_model_systemc.dart` |

At the next breaking release, remove the deprecated names and forwarding
libraries after downstream migration guidance is available; retain only the
canonical names. Unreleased model names and paths change directly without
compatibility aliases or forwarding files.

## Same-named generic components

Each legacy name below is deprecated in the main barrel. Its generic
replacement has the same name in a separate entry point:

| Legacy barrel name | Generic entry point |
| --- | --- |
| `PriorityMux` | `package:rohd_hcl/bit_operations/selection/priority_mux.dart` |
| `AssociativeMatcher` | `package:rohd_hcl/memory/associative/associative_matcher.dart` |
| `AssociativeMatchSelector` | `package:rohd_hcl/memory/associative/associative_match_selector.dart` |
| `ParallelAssociativeMemory` | `package:rohd_hcl/memory/associative/parallel_associative_memory.dart` |
| `SpiMain` | `package:rohd_hcl/interfaces/spi/endpoints/spi_main.dart` |
| `SpiSub` | `package:rohd_hcl/interfaces/spi/endpoints/spi_sub.dart` |
| `SynchronousAssociativeLookupPortInterface` | `package:rohd_hcl/memory/associative/synchronous_associative_lookup_port_interface.dart` |

The legacy forms keep flat ports or packed storage, side reads, and their
existing definition names. Only the packed constructor of
`SynchronousAssociativeLookupPortInterface` is deprecated; the class remains
the base of the generic interface.

### Choosing a form by import

Both forms share a name, so the import decides which one a library sees.
Importing the barrel and an entry point unchanged makes the name ambiguous and
is a compile error.

**Generic form (recommended).** Hide the legacy name from the barrel and
import its entry point:

```dart
import 'package:rohd_hcl/rohd_hcl.dart' hide ParallelAssociativeMemory;
import 'package:rohd_hcl/memory/associative/parallel_associative_memory.dart';

final memory = ParallelAssociativeMemory<Logic>(/* ... */);
```

List several names in one `hide` clause, and import each entry point. When the
type argument cannot be inferred from the arguments, write it explicitly, for
example `PriorityMux<Logic>`; the bare name is the `Logic` form.

**Legacy form.** Import only the barrel. Each use reports a
`deprecated_member_use` warning, which can be suppressed at the use while
migrating:

```dart
import 'package:rohd_hcl/rohd_hcl.dart';

// ignore: deprecated_member_use
final memory = ParallelAssociativeMemory(/* ... */);
```

The `ignore` comment applies to the next line only. If formatting splits an
expression over lines, place the comment directly above the line containing
the deprecated name.

**Both forms in one library.** Import the generic entry point with a prefix,
which leaves the barrel unchanged:

```dart
import 'package:rohd_hcl/memory/associative/parallel_associative_memory.dart'
    as general;
import 'package:rohd_hcl/rohd_hcl.dart';

final typed = general.ParallelAssociativeMemory<Logic>(/* ... */);
// ignore: deprecated_member_use
final packed = ParallelAssociativeMemory(/* ... */);
```

A type test or switch over both forms names each one, for example
`general.ParallelAssociativeMemory() || ParallelAssociativeMemory()`. Avoid
`show` with the deprecated name on a prefixed barrel import: the `show`
clause itself reports the deprecation. Code inside this package reports
`deprecated_member_use_from_same_package` instead of `deprecated_member_use`.
See also the [payload schema guide](doc/components/payload_schemas.md).

At the breaking release:

- Export the generic classes from the main barrel and remove the legacy forms.
- Migrate internal callers, documentation, examples, and tests, adding
  explicit `<Logic>` type arguments where needed.
- Keep the entry points working, and test that they and the barrel resolve to
  the same declarations.

## Typed associative APIs

These pairs coexist today. At the breaking release, the generic form takes the
unprefixed name and the packed form is removed:

| Packed (deprecated) | Generic |
| --- | --- |
| `AssociativeUpdatePortInterface` and `AssociativeLookupPortInterface` packed constructors | `TypedAssociativeUpdatePortInterface<T>` and `TypedAssociativeLookupPortInterface<T>` |
| `AssociativeIndexedSideReadResponse` | `TypedAssociativeIndexedSideReadResponse<T>` |
| `AssociativeKeyComparator` and `AssociativeMatchPreference` | `TypedAssociativeKeyComparator<T>` and `TypedAssociativeMatchPreference<T>` |

The packed port classes remain valid interface types; use the typed
constructors with `Logic(width: keyWidth)` for packed keys. The side-read
provider interfaces (`AssociativeIndexedSideReadProvider` and
`AssociativeMultiIndexedSideReadProvider`) still return packed responses.
Migrate them and their implementations together with the response type;
`AssociativeMemory.typedSideReadResponses(keySchema)` provides typed views
until then. Do not deprecate the `Typed` names until their unprefixed
replacements exist. See [Associative Memory](doc/components/associative_memory.md).

## Finite fields

The packed constructors and `result` views of `GfConstantMultiplier`,
`GfInverse`, and `GfPolynomialEvaluator` are deprecated in favor of their
field-typed constructors and `gfResult`. Before removal, migrate callers and
settle the final constructor and result names, keeping field validation and
typed port behavior.

## Arithmetic

| Deprecated | Replacement |
| --- | --- |
| `subtractIn` constructor argument and getter of `CompoundAdder` and `OnesComplementAdder` | `subtract` with a 1-bit `Logic`, and `subtractParameter` |
| `FixedPoint` `*` operator | `multiply` |
| `FixedPointValue(...)`, `FixedPointValue.uninitialized`, and `FixedPointValue.populator` | `FixedPointValue.withSignedness`, `uninitializedWithSignedness`, and `populatorWithSignedness` |
| `FixedPointValue.eq` and `neq` | `==` and `!=` |
| `FloatingPointValuePopulator.ofDoubleLegacy` | `ofDouble`, which supports every rounding mode and fixes rounding for formats close to double width |
| `normal` and `subNormal` arguments of `FloatingPointValuePopulator.random` | `genNormal` and `genSubNormal` |

Remove them once internal callers, examples, and tests use the replacements.
`ofDoubleLegacy` rounds differently, so check any golden values that depend on
it before removal.

## CAM and ready/valid FIFO

`Cam`, `TagInterface`, and `ReadyValidFifo` are deprecated with their own
replacements: `CaseAssociativeMemory` reproduces `Cam`'s exact-case lookups
with associative ports, and `ParallelAssociativeMemory` provides conventional
associative semantics. Review their remaining consumers and migration guidance before
scheduling removal; the replacement FIFO does not have identical full-queue
timing.

## Ready/valid BFM

`ReadyValidTransmitterAgent` is deprecated in favor of ROHD-VF's
`ReadyValidChannelSourceAgent` with `LogicValueReadyValidChannelCodec`.
Remove it at the breaking release once internal tests use the replacement.

## Cache backing operations

`BehavioralCacheOperation` is a deprecated alias of `CacheBackingOperation`,
which the RTL `SerializedCache` now shares. Remove the alias at the breaking
release.

## Static or runtime parameters

`BooleanConfig` and `RuntimeConfig` are deprecated in favor of
`StaticOrRuntimeParameter`, and the internal
`lib/src/static_or_runtime_parameter.dart` library in favor of
`lib/src/static_or_runtime_control.dart`, which the main barrel exports.
Remove them once no caller depends on their names.

## Memory configuration names

Memory components use `entryCount` for the number of addressable entries,
`addrWidth` for address width, `writePorts`/`readPorts`,
`updatePorts`/`lookupPorts` and `lookupPorts`/`fillPorts` for port lists,
and `memoryConfiguration` for backing and model selection. FIFOs, shift
registers and other queues keep `depth`. These released names remain as
deprecated forwards; supplying both a name and its former name is an error:

| Deprecated | Replacement |
| --- | --- |
| `numEntries` argument and getter of `RegisterFile`, `MemoryModel.registerFile`, `RegisterFileModelConfiguration`, and `ResettableEntries.makeResetValues` | `entryCount` |
| `updates` and `lookups` arguments of `AssociativeMemory`, `SynchronousAssociativeMemory`, `ParallelAssociativeMemoryModel`, and the legacy `ParallelAssociativeMemory` | `updatePorts` and `lookupPorts` |
| `lookups` and `fills` arguments of `MultiPortCache` | `lookupPorts` and `fillPorts` |
| `addressWidth` argument and getter of `MemoryPortGeometry`, `MemoryModelDescription`, `InferredSramDescription`, `ByteMaskedWriteRequest`, `CacheModelBackingStore`, and `CacheModelBackingStoreImage` | `addrWidth` |
| `addressWidth` argument of `CacheLookupPort`, `CacheFillPort`, `CacheTransactionRequest`, `CacheTransactionEviction`, and `CacheTransactionPort` | `addrWidth` |

The new names are optional parameters while the deprecated forms remain. At
the breaking release, remove the deprecated arguments and getters, make the
new names required where the old ones were, and delete the internal
`resolveRenamedArgument`, `resolveAddrWidth` and
`resolveAssociativePortList` helpers. `Cam` keeps `numEntries` until the
class itself is removed.

Unreleased components adopted these names directly, without aliases:
synchronous, multi-port, true dual-port, banked, read-only and external
memories, `BankAddressMapper`, `SharedStorageQueue` (whose separate
implementation enum and scope were replaced by `memoryConfiguration` and
`behavioralControl`), `CaseAssociativeMemory`, `AssociativeInvalidateMemory`,
and the FIFO model backends.

## Memory model and library imports

- `SparseMemoryStorage.loadMemHex` is deprecated in favor of `loadMemString`.
- The internal `lib/src/gaskets/gaskets.dart` library is deprecated; import
  `package:rohd_hcl/rohd_hcl.dart` instead.

Remove them at the breaking release.

## Payload helpers

HCL's payload helpers in
[`payload_shape.dart`](lib/src/interfaces/payload_shape.dart) are internal;
only `PayloadShapeMetadata` is exported. The comparison helpers deprecated in
0.3.5 are removed. Out-of-tree code that imported them from `lib/src` uses ROHD
0.7.6 directly:

| Removed helper | ROHD replacement |
| --- | --- |
| `samePayloadShape(first, second)` | `sameRohdPayloadShape(first, second)` |
| `compatiblePayloadConnection(target, source)` | `rohdPayloadsCompatible([target, source])` |
| `compatiblePayloadSet(payloads)` | `rohdPayloadsCompatible(payloads)` |
| `samePayloadShapeAllowingRenamedClone(source, other)` | `sameRohdPayloadShape(source, other, allowRenamedClones: true)` |
| `compatiblePayloadConnectionAllowingRenamedClone(target, source)` | `rohdPayloadsCompatible([target, source], allowRenamedClones: true)` |

These helpers remain because they differ from ROHD:

| Helper | ROHD counterpart | Difference |
| --- | --- | --- |
| `cloneTypedPayload`, `cloneInterfacePayload` | `cloneTyped`, `cloneInterfacePort` | A width-changing clone is reported as a `RohdHclException` rather than ROHD's `LogicConstructionException`. |
| `addTypedPayloadOutput` | `Module.addTypedOutput(..., schema:)` | A mismatched output is reported as a `RohdHclException` rather than a `PortTypeException`. |
| `connectTypedPayloadPorts` | `Interface.typedPayloadPorts` | HCL interfaces check payloads under their own protocol rules before registering them. |
| `samePayloadSchemas`, `putPackedLogicValue`, `connectPackedPayload`, and the shape-identity and naming functions | none | HCL-specific list comparison, packed writes, and definition naming. |

Open decisions for the breaking release:

1. Whether HCL constructors should report ROHD's exceptions for malformed
   clones and outputs. If so, replace the first two rows with their ROHD
   counterparts; this changes what callers can catch.
2. Whether HCL interfaces should declare `typedPayloadPorts` and drop
   `connectTypedPayloadPorts`, keeping protocol-specific checks in HCL.
