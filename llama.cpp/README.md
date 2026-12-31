# llama.cpp on the Mali-G720 (Vulkan)

## 31 December build

I use [mali-g720-dec31.patch](mali-g720-dec31.patch) with [llama.cpp 532f04bf6](https://github.com/ggml-org/llama.cpp/commit/532f04bf68004eaa515dc6bce28000dec8f8a065) and CIX's r54p1 Vulkan driver. This patch includes the earlier Mali changes, the new Q4_0 expert kernel, the memory fix, a Qwen loader fix and Alan Diaz’s [server scheduling change](https://github.com/ggml-org/llama.cpp/pull/35184). Apply it once to a clean checkout.

Set up the [GPU libraries](../gpu/#userspace-in-the-container) first. I used `glslc` from Shaderc with support for `GL_EXT_integer_dot_product`. Adjust the compiler and patch paths to match your installation.

```sh
git clone https://github.com/ggml-org/llama.cpp
cd llama.cpp
git checkout --detach 532f04bf68004eaa515dc6bce28000dec8f8a065
git apply /path/to/orion-o6n-linux/llama.cpp/mali-g720-dec31.patch
cmake -B build-vk -DGGML_VULKAN=ON -DBUILD_SHARED_LIBS=OFF \
  -DCMAKE_BUILD_TYPE=Release -DGGML_NATIVE=OFF \
  -DGGML_CPU_ARM_ARCH=armv8.2-a+dotprod+fp16 \
  -DLLAMA_CURL=OFF -DLLAMA_OPENSSL=OFF \
  -DVulkan_GLSLC_EXECUTABLE=/opt/shaderc/bin/glslc
cmake --build build-vk -j6 --target llama-bench llama-server test-backend-ops
```

These are the settings I used for the [31 December tests](../benchmarks/#31-december-2026). Set them in the shell or service that starts llama.cpp. Replace `model.gguf` with your model file.

```sh
export VK_DRIVER_FILES=/opt/cixgpu-pro/mali_icd.json
export LD_LIBRARY_PATH=/opt/cixgpu-pro/lib/aarch64-linux-gnu
export GGML_VK_MALI_MMID_REG=4
export GGML_VK_DISABLE_MOE_GATEUP_FUSION=1
export PATH="$PWD/build-vk/bin:$PATH"
llama-bench -m model.gguf -ngl 99 -fa 1 -p 512 -n 128 -r 3
```

Variant 4 processes 16 tokens at a time in the Q4_0 expert kernel. The second switch keeps the gate and up projections separate. Leave `GGML_VK_MALI_MMV_ID_MAX` unset so the memory fix keeps the eight-row limit. The patch disables cooperative matrices on Mali by default.

My local build ID was `a0df840d8`. A patched checkout may report the upstream ID instead. I verified that applying the patch recreates Git tree `ae66b3db5284f65cc3ea61ef45f2c16284da3bf8`.

## Earlier November patch

`mali-g720.patch` tunes llama.cpp's Vulkan backend for Arm Mali (vendor id `0x13B5`) on CIX's r54p1 driver. Every change is behind a vendor check, so other GPUs are unaffected. It's the same patch as in my [gist](https://gist.github.com/matsta10/1bcaa24bad97b84d1170442a03f5a3aa), plus two later additions: a per-shape workgroup size for the decode matvec (about +1%), and an opt-in `llama-quant.cpp` switch described at the end.

The patch is against llama.cpp master from late November 2026. Part of it is upstream now: [#33704](https://github.com/ggml-org/llama.cpp/pull/33704) (merged 8 December 2026) prefers the dequant matvec path over MMVQ on Mali, so on a newer master drop the `mmvq_mode` hunk and expect to rebase the rest by hand.

### Building the earlier patch

In a container or host with the GPU set up as in `gpu/`:

```sh
git clone https://github.com/ggml-org/llama.cpp && cd llama.cpp
git apply /path/to/this/repo/llama.cpp/mali-g720.patch
cmake -B build-vk -DGGML_VULKAN=ON -DCMAKE_BUILD_TYPE=Release
cmake --build build-vk -j"$(nproc)"
```

The int-dot shaders need a `glslc` new enough to support `GL_EXT_integer_dot_product`. Without them the matmul tiles that matter here aren't built and prompt processing is about 5 times slower.

Run it with the CIX driver selected, every time:

```sh
export VK_DRIVER_FILES=/opt/cixgpu-pro/mali_icd.json
export LD_LIBRARY_PATH=/opt/cixgpu-pro/lib/aarch64-linux-gnu
build-vk/bin/llama-bench -m model.gguf -ngl 99 -fa 1 -p 512 -n 128
```

No other environment variables are needed. Cooperative matrix is turned off for Mali in the code, so `GGML_VK_DISABLE_COOPMAT` isn't needed either. Do **not** set `GGML_VK_DISABLE_INTEGER_DOT_PRODUCT`: with coopmat off, that makes matmul about 5 times slower.

## What the patch changes

- **MoE tile.** With 256 experts and top-8 routing, each expert gets about 16 rows of a 512-token batch, so the default 64-wide tile was mostly padding. A tall, narrow int-dot tile `{128,128,16,32,16,16,1,2,1,1,16}` with workgroup denominators `{128,16}` took MUL_MAT_ID from 177 to 360 GFLOPS.
- **Dense int-dot tile** `{256,64,64,32,16,16,1,2,2,1,16}`: 591 to 636 GFLOPS. Only the medium (m_) pipelines are enabled, as for Apple. The large tile spills registers on Mali and the small one was slower. Every sweep said the same thing: fewer registers per thread wins on this GPU.
- **GATED_DELTA_NET** (the linear-attention layers in Qwen3.5 and 3.6): by default each thread held 64 rows of state and spilled. A full-subgroup reduction took it from 355 ms to 30 ms per call at pp512, and splitting each 16-lane subgroup across 2 columns (8 lanes each) added another 5% or so. 4 lanes spills again.
- **Flash attention** caps rows per workgroup at 8 for head sizes above 128, as upstream already does for Qualcomm. Qwen3.6 has head size 256. +72% at pp1024 with 8k of context.
- **Decode:** the int-dot matvec (MMVQ) path is off (+16%), subgroup reductions stay on (+5%, despite a CIX tip to turn them off), 2 rows per workgroup (+2%), and a 64-thread workgroup for long-K matvecs.
- **Cooperative matrix off.** See below.
- The `GGML_VK_MALI_*` variables I used for sweeps are still in the code. Unset, they change nothing.

The tile starting point came from the Radxa forum ["does Vulkan work" thread, post 26](https://forum.radxa.com/t/does-vulkan-work/27130/26) and [llama.cpp#17783](https://github.com/ggml-org/llama.cpp/issues/17783).

## Numbers

Radxa Orion O6N 32 GB, kernel 7.3.6, llama.cpp in a Proxmox LXC. Model: [bartowski's Qwen3.6-35B-A3B Q4_0](https://huggingface.co/bartowski/Qwen_Qwen3.6-35B-A3B-GGUF) with `output.weight` requantised from q6_K to q4_0 (below). CPU runs: 8 threads pinned to the A720 cores, same build, same file. Measured in early December 2026, before the RAM was set to DDR 6400 in the BIOS.

| llama-bench | CPU (8x A720) | GPU, stock llama.cpp | GPU, patched |
|---|---|---|---|
| pp512 | 61.6 | 39.4 | **74.6** |
| pp1024 at 8k context | 10.9 | | **49.7** |
| tg128 | 14.3 | 8.2 | **14.1** |

Real requests through `llama-server`:

| | CPU | GPU |
|---|---|---|
| Short chat: prompt processing time | 1.1 s | 2.5 s |
| Short chat: generation | 12.5 t/s | 13.4 t/s |
| 8k-token document: prompt processing time | 389 s | **122 s** |
| 15k-token document: prompt processing time | 1214 s | **275 s** |
| 15k-token document: generation | 7.7 t/s | 9.2 t/s |

The CPU and GPU generated text at similar speeds in this early build. [The 23 December tests](../benchmarks/#23-december-2026) use newer builds and include MiniCPM5.

Use Q4_0 models on the GPU. K-quants barely benefit from any of this.

Later builds got decode to about 16 to 17.6 t/s with extra patches and MTP speculative decoding. Those patches aren't in this repo yet.

All the numbers, including each change's gain, the invalid results and the raw output, are in [../benchmarks/](../benchmarks/README.md#llamacpp-on-the-mali-g720).

## Check test-backend-ops counts, not "tests passed"

Two of my results on the way here were fast garbage:

1. An early version of the patch put the 64x64 tile on the large and small pipelines too. Those dispatch on 128 and 32 grids, so the large one skipped part of the output and the small one wrote out of bounds. It benchmarked at 216 t/s on a 4B model and answered "What is: What is: ...".
2. Later I turned on cooperative matrix and got pp512 120 t/s. My sweep script said the tests passed. Run by hand, MUL_MAT had 15 to 32 failures and MUL_MAT_ID about 459, a different set every run. My tile override had hardcoded TM/TN/TK, which with coopmat on must match a shape the driver supports (4x8x8 or 16x32x32 here). With valid shapes coopmat passes every test, but pp512 drops to 44.6, so the patch turns it off.

The script was grepping for "tests passed", and `test-backend-ops` prints that line even when tests fail ("2600/2652 tests passed"). After any change to ggml-vulkan, run:

```sh
for op in MUL_MAT MUL_MAT_ID FLASH_ATTN_EXT GATED_DELTA_NET; do
  build-vk/bin/test-backend-ops -b Vulkan0 -o $op 2>&1 | grep -E 'tests passed|Backend Vulkan0'
done
```

and check that both numbers in each `X/Y tests passed` line are equal and that each run ends with `Backend Vulkan0: OK`. With this patch the counts were MUL_MAT 2652/2652, MUL_MAT_ID 1126/1126, FLASH_ATTN_EXT 5860/5860 and GATED_DELTA_NET 98/98. The exact totals change with the llama.cpp version.

## Requantising the output layer

The bartowski Q4_0 keeps `output.weight` (the 248k-vocab output layer) at q6_K: 398 MiB read for every token. Requantising only that tensor to q4_0 (273 MiB) took decode from 13.3 to 14.5 t/s.

A plain `llama-quantize --allow-requantize` turns the file's q8_0, q5_0 and q4_1 tensors into q4_0 as well. To change only the output layer, pass `--tensor-type-file` with one `^name$=type` line per tensor, pinning each to its current type and setting `output.weight` to q4_0. Check with `--dry-run` first that only the output layer changes size.

The patch's `llama-quant.cpp` hunk adds `LLAMA_QUANT_ALLOW_GATE_INP=1`, which lets a type file change the MoE router (`ffn_gate_inp`) too. I used it to store the router at f16 instead of f32. Without the variable, llama-quantize behaves as upstream.

## What didn't help

- Cooperative matrix (above).
- MTP speculative decoding with only this patch: slower at every draft length despite 75 to 95% acceptance, because each token routes to different experts. It took extra matvec fixes, not included here, to make it a win.
- More flash attention row splits, or staging K/V in shared memory (half the speed).
- Larger warp tiles (register spill, half the speed), and other MoE tile widths (BN 8: 60 t/s, BN 32: 68).
- llama.cpp's OpenCL backend refuses Mali ("unsupported GPU").

## Running llama-server

Only one model on the GPU at a time. GPU memory isn't charged to the container's memory limit, and two large models at once took the whole host down with a global OOM twice. After stopping a GPU process, wait until it's gone and `free` shows the memory back before loading the next model. See `proxmox/README.md` for the watchdog I run.
