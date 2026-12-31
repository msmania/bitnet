# Patches

Applied to `3rdparty/llama.cpp` (isHuangXin/llama.cpp at `390c3077`, the
submodule of microsoft/BitNet `0b341e5`) during the image build.

## llama.cpp-pr9-i2s-kernels-relu2.patch

[isHuangXin/llama.cpp#9](https://github.com/isHuangXin/llama.cpp/pull/9) at
`0c29b728`, unmodified. Open upstream as of 2026-12-30.

- **ReLU² in the feed-forward block.** The pinned code uses SiLU for every
  BitNet model; b1.58 was trained with squared ReLU. Output is fluent but
  wrong and tends to loop. This is
  [microsoft/BitNet#588](https://github.com/microsoft/BitNet/issues/588) and
  affects every CPU.
- **I2_S kernels on ARM.** Without AVX2 the pinned code decodes the 2-bit
  weights in a different layout from the one the model file uses, so every
  result is wrong. The patch corrects the scalar fallback and adds NEON
  dot-product kernels.
- **GEMV bounds.** The last block no longer reads past the final weight row.

Checked on arm64 by comparing `ggml_vec_dot_i2_i8_s`, `ggml_gemv_i2_i8_s` and
`ggml_gemm_i2_i8_s` with a plain reference on random data:

| Build | Result |
| --- | --- |
| unpatched, generic ARMv8 | every check fails |
| patched, generic ARMv8 | vec_dot and GEMV pass; GEMM with more than one activation column still fails |
| patched, `armv8.2-a+dotprod` | all pass |

That is why the arm64 image is built with `armv8.2-a+dotprod`.

Drop this patch once upstream BitNet pins a llama.cpp that contains the fixes,
and bump `BITNET_REF`. `test/smoke.sh` fails if the model stops answering
correctly.
