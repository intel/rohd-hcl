# Component reference vectors

These fixtures are examples derived from the Gemmini accelerator's reference
tests. They are checked in so component tests run without an external checkout
or environment variables. Values are decimal; each row represents inputs and
outputs immediately before a rising clock edge.

- `layout/fixtures/systolic_matrix_transpose.csv`: dimension, reset, step,
  packed input, primed, packed output. Dimensions are 1, 2, 4, and 16, with
  8-bit lanes packed least-significant lane first. The default test checks
  dimensions 1, 2, and 4; the 16-dimensional vectors remain available in the
  fixture. Output is checked only when primed. The reference stimulus used
  seed `1981 + dimension`.
- `inference/fixtures/tensor_masked_sram_bank.csv`: reset, read valid, read
  address, read tag, write valid, write address, write data, byte enable,
  response ready, read ready, write ready, response valid, response data,
  response tag. The reference stimulus used seed `7921`; response data and tag
  are checked only when response valid is asserted.
