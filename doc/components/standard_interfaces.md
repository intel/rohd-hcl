# Standard Interfaces

Use a standard interface to declare and connect protocol signals. An interface
is a port bundle, not a controller. Use an RTL endpoint to implement a
transaction in hardware or a bus functional model (BFM) to drive one in a
testbench.

| Need | Use |
| --- | --- |
| Connect AMBA memory-mapped, coherent, or streaming ports | [AXI, AXI-Lite, ACE, and AXI-Stream](amba/axi.md) |
| Connect LTI request, response, and credit pins | [`LtiCluster` or an LTI channel interface](amba/lti.md) |
| Expose control/status registers over APB | [`ApbCsrCompleter`](amba/apb.md#apb-completer-hw) |
| Transfer words to or from a serial peripheral | [SPI main and subordinate endpoints](spi_gaskets.md) |

## Module Registration Helpers

Register interfaces on a module with ROHD's `Module` registration methods rather
than calling `connectIO` or `pairConnectIO` directly:

- `addInterfacePorts` clones an `Interface`, registers selected tag directions,
  and returns the module-local clone.
- `addPairInterfacePorts` does the same for a selected `PairRole`.
- `addInterfaceFrom` and `addPairInterfaceFrom` register an intentionally
  different concrete target against a source and return that target. Ready/valid
  retyping accepts a width-compatible plain packed payload bridge and rejects
  mismatched widths or incompatible declared structures.

These methods preserve specialized `connectIO` behavior, including typed
ready/valid payload ports, and keep module code independent of how interface
ports are laid out.

## Modeling Versus RTL

RTL endpoints act on the interface's signals. Agents, drivers, and monitors
are testbench components and are not synthesizable. To replace a supported
hardware module rather than drive its ports from a testbench, use a
[port-compatible behavioral model](behavioral_models.md).

## APB

[`ApbInterface`](https://intel.github.io/rohd-hcl/rohd_hcl/ApbInterface-class.html)
declares the AMBA APB signals. Choose a [versioned APB interface](amba/apb.md#choose-an-apb-revision)
before connecting an endpoint or testbench agent.

## SPI

[`SpiInterface`](https://intel.github.io/rohd-hcl/rohd_hcl/SpiInterface-class.html)
connects the serial clock, select, and data signals. Use
[`SpiMain` or `SpiSub`](spi_gaskets.md) to shift a parallel word over them,
or an [SPI agent](spi_bfm.md) to exercise them in simulation.
