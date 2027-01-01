# Benchmarks

Before and after numbers from about four weeks of work on one Radxa Orion O6N (CIX P1, 32 GB, Mali-G720 MC10). Raw output is in [raw/](raw/) where I still had it. Where I didn't keep the raw output, the table says so and the figure comes from my notes made at the time.

Common to everything below unless a table says otherwise:

- **Host:** Proxmox VE 9 on the Orion, BIOS 1.3.3 in ACPI mode. The benchmarks ran in an unprivileged LXC with the GPU or VPU device nodes passed through (see [../proxmox/](../proxmox/)).
- **Load:** the host also runs other, unrelated containers, so none of these runs are on an idle machine. Each table says what else was going on. After 1 December I never had a second model loaded during a benchmark.
- **Memory:** BIOS default memory rate until 20 December, DDR 6400 after that. The 23 December LLM and video tests ran at 6400 MT/s.
- **GPU driver:** CIX kbase r53p0 (built out of tree, see [../gpu/](../gpu/)) with the r54p1 userspace, devfreq pinned to `performance` (1 GHz), `VK_DRIVER_FILES` and `LD_LIBRARY_PATH` pointing at the CIX driver.
- **CPU runs:** 8 threads pinned to the eight A720 cores (`taskset -c 0,1,6-11`, `-t 8`).

## Invalid results

Three sets of numbers from this project turned out to be wrong. They're kept below, struck through or marked INVALID, so nobody quotes them by accident.

1. **216 t/s pp512 on Qwen3-4B (1 December).** An early Mali patch put the 64x64 tile on the large and small matmul pipelines, which dispatch on 128 and 32 grids. The large one skipped part of the output and the small one wrote out of bounds. The same bug gave the 154 t/s Qwen3.6 and 82.9 t/s Gemma 12B figures that day. The model answered "What is: What is: ...".
2. **About 120 t/s pp512 on Qwen3.6 with cooperative matrix on (2 December).** My tile override hardcoded TM/TN/TK, which with coopmat on must match a shape the driver supports. The sweep script grepped for "tests passed", which `test-backend-ops` prints even when tests fail. Run by hand, MUL_MAT had 15 to 32 failures and MUL_MAT_ID about 459. Raw: [raw/llama-gpu/2026-12-02-overnight-coopmat-INVALID.tsv](raw/llama-gpu/2026-12-02-overnight-coopmat-INVALID.tsv).
3. **The first "GPU" results on Debian's Mesa (29 November).** Debian 13's Mesa 25.0 doesn't know the G720, so llama.cpp found no Vulkan device and silently ran on the CPU.

Every GPU number below that isn't marked was checked with `test-backend-ops` counts (both numbers in `X/Y tests passed` equal, and `Backend Vulkan0: OK`).

## llama.cpp on the Mali-G720

### 31 December 2026

I ran both builds on the Orion O6N on the same day. Build 13506 (`7fad8f32e` with local changes) was my previous server. Build 13669 (`a0df840d8`) uses the [new Mali patch and settings](../llama.cpp/#31-december-build). I kept the same Qwen3.6 Q4_0 file for both. Both Qwen4 runs used TableFree Q4_0 with Q8_0 hc and indexer weights. In the first file, only `output.weight` uses Q6_K. For the second I quantised the original BF16 `lm_head.weight` directly to Q4_0 with llama.cpp’s `quantize_row_q4_0_ref`. I checked that the other 874 tensors were byte-for-byte identical.

Each figure below is the mean of three `llama-bench` runs in tokens/s. I used Vulkan with flash attention and no draft model. [Benchmark logs](raw/2026-12-31/)

| Model and build | 512-token prompt | 1,024-token prompt after 8,192 tokens | 128 generated tokens |
|---|---:|---:|---:|
| Qwen3.6, 13506 | 78.43 | 49.92 | 16.95 |
| Qwen3.6, 13669 | 96.19 | 56.49 | 16.85 |
| Qwen4 TableFree, Q6_K output, 13669 | 79.45 | 51.09 | 11.95 |
| Qwen4 TableFree, Q4_0 output, 13669 | [79.39](raw/2026-12-31/directshort.txt) | [51.03](raw/2026-12-31/directlong.txt) | 12.91 |

```sh
llama-bench -m model.gguf -ngl 99 -fa 1 -r 3 -p 512 -n 128
llama-bench -m model.gguf -ngl 99 -fa 1 -r 3 -p 1024 -n 0 -d 8192
```

#### Server requests

I used one 8,192-token slot and set both batch sizes to 512. The first column of speeds averages two requests, an explanation and a shell script. The second measures one request to quote a source. All six configurations passed the arithmetic and tool-call checks.

| Model and build | General generation (tokens/s) | Copying text (tokens/s) |
|---|---:|---:|
| [Qwen3.6, 13506](raw/2026-12-31/prod36.srv.txt) | 15.35 | 14.60 |
| [Qwen3.6, 13669](raw/2026-12-31/new36.srv.txt) | 15.51 | 14.60 |
| [Qwen4, Q6_K output, 13669](raw/2026-12-31/new4.srv.txt) | 11.02 | 10.37 |
| [Qwen4, Q6_K output, two-token MTP draft, 13669](raw/2026-12-31/new4mtp.srv.txt) | 12.45 | 13.72 |
| [Qwen4, Q4_0 output, 13669](raw/2026-12-31/direct.srv.txt) | 11.82 | 11.04 |
| [Qwen4, Q4_0 output, two-token MTP draft, 13669](raw/2026-12-31/directmtp.srv.txt) | 13.43 | 13.89 |

#### TableFree output layer

I compared each variant with the original TableFree GGUF on 12 chunks of 512 WikiText-2 tokens. Lower perplexity is better. The last column shows how often each variant predicted the same next token as the original. This small sample tells us how much the predictions changed. It can't tell us which model gives better answers in chat.

| Output layer | Perplexity change | Same top prediction |
|---|---:|---:|
| [Q6_K unchanged](raw/2026-12-31/v1-ppl.txt) | +0.08% | 96.3% |
| [Q6_K converted to Q4_0](raw/2026-12-31/v3-ppl.txt) | +2.64% | 89.7% |
| BF16 converted directly to Q4_0 | +2.15% | 88.5% |

The direct conversion hit a time limit after [seven chunks](raw/2026-12-31/ppl.txt). I ran the [remaining five](raw/2026-12-31/remainder.txt) against the corresponding saved predictions. Each chunk scored 255 positions. I weighted the two log perplexity ratios and agreement rates by chunk count, then exponentiated the combined log ratio.

#### Memory and stability

On 30 December, a 64-token request on an intermediate Mali build [pushed GPU memory from about 20 to 26 GiB](raw/2026-12-31/30-december-64-tokens.txt). The watchdog killed the server. I traced this to the interaction between the Vulkan expert selection change in [llama.cpp #27332](https://github.com/ggml-org/llama.cpp/pull/27332) and my Mali workgroup settings. The new patch keeps the vector path for up to eight rows and uses the tiled path above that.

Build 13669 passed [1,729 expert and 3,680 standard matrix multiplication tests](raw/2026-12-31/backend-checks.txt). I tested Qwen3.6 with four 8,192-token slots (`-c 32768 --parallel 4 -ub 1024 -b 1024`). All 19 prompt lengths passed, including every length from 56 to 68. I then ran a 30-minute soak with 112 rounds of four concurrent requests. All 448 returned the requested 32 tokens. The lowest sampled host memory available after subtracting free CMA pages was 3,238 MiB. [Request log](raw/2026-12-31/soak.txt) and [two-second memory samples](raw/2026-12-31/soak-memory.txt)

The original 66-token title prompt scored 7/7 [alone and with a warm cache](raw/2026-12-31/spike.txt). I [restarted the server](raw/2026-12-31/cold.txt) and got 7/7 again. The [timings](raw/2026-12-31/cold-excerpt.txt) confirm it processed all 66 tokens.

#### Context and concurrency

I ran Qwen3.6 Q4_0 on build `a0df840d8` with a 32,768-token context. For the two-client tests I split the context evenly and started both requests together. Each request used a fresh prompt and generated 16 tokens.

| Prompt tokens per client | [One client](raw/2026-12-31/one.txt) | [Two clients](raw/2026-12-31/two.txt), time for each |
|---:|---:|---:|
| 4,096 | 55 s | 109 s and 111 s |
| 8,192 | 113 s | 230 s and 231 s |
| 16,352 | — | 563 s and 568 s |
| 16,384 | 282 s | — |
| 32,736 | 798 s | — |

Two 16k requests took about as long together as they would have taken one after the other. I ran each case once. Some shorter two-client runs overlapped with model downloads. I filled the context by repeating a passage, so I couldn’t judge how well the model recalled details.

#### Dory and Inkling

**Nemotron Labs Dory 2.0 4B** ran faster on the eight Cortex-A720 cores at Q4_0. At one loop the CPU processed 87.78 prompt tokens/s and generated 10.53 tokens/s. Vulkan managed 5.16 and 5.33 respectively. The CPU also won at two loops. I used [shan18’s fork](https://github.com/shan18/llama.cpp/commit/c7a2009584dce855eb7dece379010e89f1ceb521) with a [patch to set the loop count](raw/2026-12-31/dory-build.patch). [All eight runs, including BF16](raw/2026-12-31/dory.txt).

**Inkling 2 Mini IQ4_NL** averaged [20.93 prompt and 4.46 generated tokens/s](raw/2026-12-31/ink-low-short.log.txt) on Vulkan. I also ran a set of SEO tasks once per configuration with one 16k slot, 512-token batches and temperature 0.2. At low effort, Inkling scored 9/9 on the writing brief against Qwen’s 4/9. It took 8½ times as long to finish the suite.

| Model and reasoning setting | SEO score | Total request time |
|---|---:|---:|
| [Qwen3.6 Q4_0, off](raw/2026-12-31/qwen-none-scores.txt) | 81/93 | 12 min 27 s |
| [Inkling, low](raw/2026-12-31/ink-low-scores.txt) | 89/93 | 1 h 45 min 19 s |
| [Inkling, medium](raw/2026-12-31/ink-medium-scores.txt) | 71/93 | Incomplete |

At medium effort the [watchdog stopped the server](raw/2026-12-31/ink-stop.txt) with 589 MiB of usable memory left during article corrections. The writing brief timed out. The scorer records each error as 0/1. I counted them as 0/10 and 0/9 to keep the same weights across runs.

### 23 December 2026

The [23 December chart](orion-benchmarks.svg) uses the same Q4_0 file for each model across all three builds. Each figure is the mean of three runs in tokens/s unless marked *. Higher is better. [Raw logs](raw/2026-12-23/)

| Model | Test | CPU | Upstream Vulkan | Mali patch |
|---|---|---:|---:|---:|
| Qwen3.6-35B-A3B | 512 prompt tokens | 67.07 | 5.51 | **78.68** |
| Qwen3.6-35B-A3B | 128 generated tokens | 14.69 | 10.90 | **16.14** |
| Qwen3.6-35B-A3B | 1,024 prompt tokens at 8k context | 46.12 | 5.01* | **49.61** |
| MiniCPM5-15B-A2.5B | 512 prompt tokens | 75.67 | 8.58 | **94.24** |
| MiniCPM5-15B-A2.5B | 128 generated tokens | 18.02 | 17.79 | **18.37** |
| MiniCPM5-15B-A2.5B | 1,024 prompt tokens at 8k context | **29.27** | 7.04* | 26.76 |

\* One run for each upstream 8k result. All 12 bars in the chart use three runs.

I used Linux 7.3.6-cix4 and llama.cpp [532f04bf6](https://github.com/ggml-org/llama.cpp/commit/532f04bf68004eaa515dc6bce28000dec8f8a065). CPU and upstream Vulkan used the same binary for each model. Both needed a loader fix for Qwen’s reduced draft vocabulary. The patched build (`cab17c89d`) includes [#35184](https://github.com/ggml-org/llama.cpp/pull/35184) and the rebased Mali changes. All three used flash attention. MiniCPM5 uses bartowski’s Q4_0 here, a different file from 19 December.

The [19 December runs](#upstream-master-vs-the-mali-patch-19-december) gave a smaller gap. On Qwen3.6 the patched build went from 75.58 to 78.68 tokens/s on pp512, while upstream Vulkan fell from 13.49 to 5.51. The cause was coopmat: the 19 December upstream runs had `GGML_VK_DISABLE_COOPMAT=1` set, and 23 December used the default. On 26 December the same 532f04bf6 binary gave 5.49 tokens/s with coopmat on and 13.67 with it off on Qwen3.6, and 8.61 vs 28.01 on MiniCPM5. Generation didn't change. [Raw logs](raw/2026-12-26-coopmat/).

#### Qwen3.6 in llama-server

[workload.py](raw/llama-gpu/workload.py) sends each request once with prompt caching and thinking off. I used a single 32k slot so the long document would fit. The raw logs label the server’s `prompt_ms` as TTFT. It measures prompt processing only.

| Prompt | CPU, production | CPU, 23 Dec | GPU, production |
|---|---:|---:|---:|
| 25 tokens | 1.4 s | 1.4 s | 4.7 s |
| 7,840 tokens | 382.7 s | 131.6 s | 119.7 s |
| 14,719 tokens | 1,150.6 s | 291.5 s | 269.0 s |

The production build (`7fad8f32e` plus local changes) differs from the chart builds. On the longest prompt, it generated 10.35 tokens/s on the GPU and 6.23 on the CPU. The newer CPU build managed 7.01.

Model SHA-256 hashes from the test host

- `qwen36-v2-d2t64.gguf` — `d5390b5ae7f0c081b07d964fdfff8768d9b3447cec38e1a41424aacdbef5d0b7`
- `MiniCPM5-15B-A2.5B-Q4_0.gguf` — `61b70d0e2d66b7c03164c2a82e36f419f6266df713696b0c12d2cb5cc73e3af4`

### Qwen3.6-35B-A3B: CPU vs stock vs patched (2 December)

- Model: [bartowski's Qwen3.6-35B-A3B Q4_0](https://huggingface.co/bartowski/Qwen_Qwen3.6-35B-A3B-GGUF), with `output.weight` requantised from q6_K to q4_0 for the patched GPU and CPU columns (see the decode section). The stock column is the original file.
- Software: kernel 7.3.6-cix2, llama.cpp master `918fe46` (late November 2026) plus [../llama.cpp/mali-g720.patch](../llama.cpp/mali-g720.patch), coopmat off in code.
- Load: other containers running, llama-server stopped.
- Raw: not kept for this exact run; numbers from my notes. The per-op profiles are in [raw/llama-gpu/](raw/llama-gpu/).

```sh
llama-bench -m model.gguf -ngl 99 -fa 1 -p 512 -n 128           # GPU
llama-bench -m model.gguf -ngl 99 -fa 1 -p 1024 -n 0 -d 8192     # GPU, pp1024 at 8k context
taskset -c 0,1,6-11 llama-bench -m model.gguf -t 8 -fa 1 -p 512 -n 128   # CPU
```

| llama-bench, t/s | CPU (8x A720) | GPU, stock llama.cpp | GPU, patched |
|---|---|---|---|
| pp512 | 61.6 | 39.4 | **74.6** |
| pp1024 at 8k context | 10.9 | | **49.7** |
| tg128 | 14.3 | 8.2 | **14.1** |

The "stock" column is the 1 December starting point from my notes: the CIX driver with an early version of the tile patch, before any of the fixes below. Clean upstream master was slower still on 19 December (13.49 / 11.10, see below).

`test-backend-ops -b Vulkan0` on the patched build: MUL_MAT 2652/2652, MUL_MAT_ID 1126/1126, FLASH_ATTN_EXT 5860/5860, GATED_DELTA_NET 98/98.

### Real requests through llama-server (2 December)

Same model, build and load as above. [raw/llama-gpu/workload.py](raw/llama-gpu/workload.py) sends three requests with `cache_prompt: false` and `temperature: 0`: a short chat, a summary of an 8k-token document and a question about a 15k-token one (the documents are prefixes of llama.cpp's own docs). The output of these runs wasn't kept.

```sh
python3 workload.py      # against llama-server on localhost:8080
```

| | CPU | GPU, patched |
|---|---|---|
| Short chat: prompt processing time | 1.1 s | 2.5 s |
| Short chat: generation | 12.5 t/s | 13.4 t/s |
| 8k-token document: prompt processing time | 389 s | **122 s** |
| 15k-token document: prompt processing time | 1214 s | **275 s** |
| 15k-token document: generation | 7.7 t/s | 9.2 t/s |

Before the flash attention and GDN changes, the same script gave 161 s and 400 s prompt processing time on the 8k and 15k documents.

### What each change bought (1 to 3 December)

- Model: Qwen3.6-35B-A3B Q4_0 as above. Hardware, kernel and load as above.
- Software: llama.cpp `918fe46` plus the patch at each stage. Profiles with `GGML_VK_PERF_LOGGER=1`.

| Change | Before | After | Raw |
|---|---|---|---|
| GATED_DELTA_NET: full-subgroup reduction (per call, pp512) | 355 ms | 30 ms | [before](raw/llama-gpu/2026-12-01-pp512-profile-before-gdn.txt), [after](raw/llama-gpu/2026-12-02-pp512-profile-after.txt) |
| MoE tile `{128,128,16,32,16,16,1,2,1,1,16}`, wg_denoms `{128,16}` (MUL_MAT_ID) | 177 GFLOPS | about 300 to 360 GFLOPS | [after](raw/llama-gpu/2026-12-02-pp512-profile-after.txt) |
| Dense int-dot tile `{256,64,64,32,16,16,1,2,2,1,16}` (MUL_MAT q4_0) | 591 GFLOPS | 636 GFLOPS | [after](raw/llama-gpu/2026-12-02-pp512-profile-after.txt) |
| GDN + tile fixes, whole model (pp512 / tg128) | 39.4 / 8.2 t/s | 47.5 / 10.56 t/s | notes |
| All prompt-processing tiles, whole model (pp512 / tg128) | 47.5 / 10.56 t/s | 73.0 / 13.2 t/s | [sweep baseline](raw/llama-gpu/2026-12-02-overnight-sweep.tsv) shows 72.69 / 13.28 |
| Flash attention 8 rows per workgroup (pp1024 at d8192) | 40.2 t/s | 69.1 t/s | [before](raw/llama-gpu/2026-12-02-pp1024-d8192-before-fa.txt) (40.47); after from notes |
| GDN 8 lanes per column, on top of FA 8 rows (pp1024 at d8192) | 69.1 t/s | 72.4 t/s | notes |
| Decode: MMVQ off / subgroups on / 2 rows per workgroup (tg128) | | +16% / +5% / +2% | notes |
| Requantise `output.weight` q6_K to q4_0 (tg128) | 13.3 t/s | 14.5 t/s | notes |

The two flash attention rows were measured with coopmat still on (before I found it gave wrong results), so their absolute values don't match the coopmat-off build. The final coopmat-off build gives 49.7 t/s at pp1024 d8192, against 10.9 on the CPU.

Changes that lost, from the same sweeps: int-dot off for matmul (5x slower), larger warp tiles (register spill, about 2x slower), MoE BN=8 (60 t/s pp512) and BN=32 (68), BK 16 or 64 (no change), large DMMV workgroup (-5%), 4 rows per workgroup (-12%), and coopmat with valid 4x8x8 tiles (44.6 t/s pp512, correct but slower).

### Qwen3-4B: panvk vs CIX blob vs patched (1 December)

- Model: Qwen3-4B-Instruct-2507, Q4_0 and Q4_K_M.
- Software: kernel 7.3.6-cix2, llama.cpp `918fe46`. panvk from Debian's Mesa 25.0.7 and a self-built Mesa 26.3.1.
- Load: other containers running.
- Raw: not kept; numbers from my notes.

```sh
llama-bench -m model.gguf -ngl 99 -p 512 -n 128
```

| Setup | Quant | pp512 t/s | tg128 t/s |
|---|---|---|---|
| CPU, 8x A720 | Q4_0 | 54.7 | 12.3 |
| CPU, 8x A720 | Q4_K_M | 51.6 | 11.1 |
| panvk, Debian Mesa 25.0.7 | any | no device, fell back to the CPU | |
| panvk, Mesa 26.3.1 | Q4_K_M | about 3 (pp512 hits panthor job timeouts) | 0.7 |
| CIX blob, GPU idling at the lowest OPP | Q4_K_M | 17.7 | 3.2 |
| CIX blob, 1 GHz (`performance` governor) | Q4_K_M | 41.9 | 9.0 |
| CIX blob, 1 GHz | Q4_0 | 50.1 | 10.7 |
| ~~CIX blob, 1 GHz, early Mali patch~~ | Q4_0 | ~~216.6~~ **INVALID**, see above | 10.4 |
| CIX blob, 1 GHz, early Mali patch | Q4_K_M | 43.8 | 8.8 |

K-quants don't gain from the patch. Use Q4_0 on the GPU.

### Later decode work: 14 to about 17.6 t/s (3 to 4 December)

- Model: Qwen3.6-35B-A3B Q4_0 with more requantisation ("v2": router, `ssm_alpha` and `ssm_beta` f32 to f16; shared experts, `ssm_out` and `attn_q/k/v` to q4_0). Perplexity on wikitext-2 (40 x 512) went from 5.968 to 6.033.
- Software: kernel 7.3.6-cix2; llama.cpp master plus upstream PRs [#33412](https://github.com/ggml-org/llama.cpp/pull/33412), [#33287](https://github.com/ggml-org/llama.cpp/pull/33287) and [#33286](https://github.com/ggml-org/llama.cpp/pull/33286), the Mali patch and a multi-column matvec fix (rows outer, columns inner, so each block is dequantised once). These extra patches aren't in this repo.
- Load: other containers running.
- Raw: [raw/llama-gpu/2026-12-04-decode-ab.txt](raw/llama-gpu/2026-12-04-decode-ab.txt) for the 4 December A/B runs; the rest from my notes.

| Step | tg t/s before | tg t/s after | Measured with |
|---|---|---|---|
| v2 requant | 14.46 | 15.87 | llama-bench tg128 (pp512 74.7 to 77.2) |
| #33412 epilogue fusion | 15.69 | 16.37 | llama-bench tg128 |
| #33412 + #33287 + #33286 | | 16.53 | llama-bench tg128 (pp512 77.6, pp1024 at d8192 51.4, 25831/25831 tests) |
| MTP speculative decoding, n-max 2, full vocab draft head | 15.0 | 16.4 | llama-server, 3 prompts x 384 tokens, temp 0 |
| MTP n-max 2 with a 64k-token draft head | 15.1 | 17.6 | same |
| Upstream PR A/Bs (#31156, #33288, #30196, #27781, #31750, #33379, #28058, #26651) | 17.47 | 17.34 to 17.78 | same; all within noise, text identical |

MTP output was byte-identical to plain decoding in every run above. Before the multi-column matvec fix, MTP was 30 to 40% slower than no MTP at all.

The upstream part of this, [#33704](https://github.com/ggml-org/llama.cpp/pull/33704) (merged 8 December), was measured on clean master `a4e5552` with `llama-batched-bench -lm none -ngl 99 -fa on -c 4096 -npp 128 -ntg 128 -npl 1,2,3,4`:

| Batch | master | with #33704 |
|---|---|---|
| 1 | 9.03 | 10.61 (+17%) |
| 2 | 10.46 | 12.61 (+21%) |
| 3 | 10.76 | 13.04 (+21%) |
| 4 | 10.88 | 13.27 (+22%) |

### Upstream master vs the Mali patch (19 December)

- Models: Qwen3.6-35B-A3B Q4_0 v2 with the 64k draft head (19.17 GiB), and MiniCPM5-15B-A2.5B Q4_0 (8.01 GiB).
- Software: kernel 7.3.6-cix2. Builds: "production" = the 3 to 4 December build (`925a2e6` plus local diff); "master" = `53e4a1aa6` (19 December); "master + PRs" = master plus #33745, #34011, #34771 and #35184; "master + Mali" = master with the Mali patch ported. Coopmat off unless marked.
- Load: other containers running, every run under a lock so no other GPU job could start.
- Raw: [raw/llama-gpu/2026-12-19/](raw/llama-gpu/2026-12-19/).

```sh
llama-bench -m model.gguf -ngl 99 -fa 1 -t 8 -p 512 -n 128 -r 2
llama-bench -m model.gguf -ngl 99 -fa 1 -t 8 -p 1024 -n 0 -d 8192 -r 1
test-backend-ops test -b Vulkan0 -o MUL_MAT      # and MUL_MAT_ID, FLASH_ATTN_EXT
```

Qwen3.6-35B-A3B:

| Build | pp512 | tg128 | pp1024 at d8192 |
|---|---|---|---|
| production | 77.48 | 16.05 | 49.50 |
| master | 13.49 | 11.10 | cut (too slow) |
| master + PRs | 13.85 | 10.96 | cut |
| master + PRs, coopmat on | 13.92 | 10.97 | cut |
| **master + Mali** | 75.58 | **16.58** | 49.61 |

MiniCPM5-15B-A2.5B:

| Build | pp512 | tg128 | pp1024 at d8192 |
|---|---|---|---|
| master 13 December (`1e9833634`) | 28.34 | 18.31 | 16.94 |
| master | 30.03 | 18.27 | 16.96 |
| master + PRs | 28.87 | 17.66 | 16.49 |
| **master + Mali** | **98.70** | **19.85** | **27.55** |
| master + Mali, coopmat on | 93.79 | 19.83 | |

Almost all of the prompt-processing gap is MUL_MAT_ID. On Qwen3.6 at batch 512, the ffn_up/gate expert matmul took 27.9 ms per call with the Mali MoE tile and 184 to 196 ms without it.

Tests on master + Mali: MUL_MAT 3000/3000, MUL_MAT_ID 1698/1698, FLASH_ATTN_EXT 2254/2254 (filtered to the models' head sizes), all other ops 11319/11319.

Speculative decoding on master + Mali, llama-server, 5 prompts, 256 tokens, temp 0, `-c 4096 -b 256 -ub 256`: no draft 15.32 t/s, MTP n-max 1 **17.75** (+16%, output identical 5/5), DFlash2 Q4_0 n-max 3 17.01 (+11%, identical 5/5). The JSON from these runs wasn't copied here.

## CPU baselines and the power supply

### CPU on a 30 W supply, capped at 2.1 GHz (29 November)

- Hardware: board fed from one port of a USB-C PD charger (30 W per port) through a 12 V trigger cable. A720 cores capped at 2.1 GHz, because the board reset under all-core load without the cap.
- Software: kernel 7.3.6-cix, llama.cpp `918fe46` CPU build with KleidiAI.
- Load: other containers running, about plus or minus 5 to 10%.
- Raw: [raw/cpu/2026-11-29-cpu-capped.txt](raw/cpu/2026-11-29-cpu-capped.txt), with a second run in [raw/cpu/2026-11-29-cpu-capped-run2.txt](raw/cpu/2026-11-29-cpu-capped-run2.txt).

```sh
taskset -c 0,1,6-11 llama-bench -m model.gguf -t 8 -fa 1 -p 512 -n 128 -r 3
```

| Model | Quant | Size | pp512 t/s | tg128 t/s |
|---|---|---|---|---|
| Qwen3-4B-Instruct-2507 | Q4_K_M | 2.32 GiB | 45.69 | 10.89 |
| Qwen3-30B-A3B-Instruct-2507 | UD-Q3_K_XL | 12.88 GiB | 19.14 | 10.32 |
| gemma-4-26B-A4B-it | UD-IQ4_XS | 12.65 GiB | 14.77 | 6.14 |
| Qwen3.6-35B-A3B | UD-Q3_K_S | 14.29 GiB | 24.06 | 8.10 |

### Capped vs uncapped after the power supply fix (30 November)

- Hardware: moved to a dedicated 12 V barrel-jack brick (65 W or more), cpufreq cap removed.
- Software and command as above.
- Load: the gemma runs were done with all guests up on purpose.
- Raw: not kept; numbers from my notes.

| | Capped, 2.1 GHz, 30 W | Uncapped, 12 V brick |
|---|---|---|
| Qwen3-4B Q4_K_M pp512 | 48.5 t/s | **51.6 t/s** (30 runs back to back, no resets) |
| gemma-4-26B-A4B UD-IQ4_XS pp512 / tg128 | 14.77 / 6.14 | 16.8 / 6.8 (10 runs, no resets) |

The resets were the power supply, not the kernel or the RAM. See [../hardware.md](../hardware.md).

## Memory bandwidth and GPU peak (2 December)

- Software: kernel 7.3.6-cix2, CIX r54p1 OpenCL and Vulkan. clpeak and vkpeak built from source.
- Load: other containers running, no model loaded.
- Raw: not kept; numbers from my notes.

| Test | Result |
|---|---|
| clpeak global memory bandwidth, float / float4 / float8 | 39.6 / 44.4 / 48.8 GB/s |
| clpeak image bandwidth | 48.5 GB/s |
| vkpeak fp32 / int8 | 2.59 TFLOPS / 1.88 TOPS |
| Decode on Qwen3.6 (estimated from bytes per token) | about 25 GB/s |

For comparison, willy measured 40 to 46 GB/s from the CPU side on the [Radxa forum](https://forum.radxa.com/t/llama-cpp-benchmarks/27813/11). The spec sheet says 96 GB/s. These are BIOS-default memory rate numbers; I haven't rerun them at DDR 6400.

## VPU (amvx)

All runs: raw NV12 testsrc2 input read from disk (300 frames at 1080p, 120 at 4K), 8 Mb/s, CIX's FFmpeg 7.1.2 unless marked, scripts in [raw/vpu/](raw/vpu/).

```sh
cix-ffmpeg -f rawvideo -pix_fmt nv12 -s 1920x1080 -r 30 -i 1080.nv12 -c:v h264_v4l2m2m -b:v 8M -f h264 out.h264
cix-ffmpeg -c:v h264_v4l2m2m -i 1080.h264.mkv -f null -          # decode speed
```

"Wall fps" is frames divided by the whole command's run time, best of 3. "ffmpeg fps" is ffmpeg's own `speed=` value times 30 from the last run of each test. It leaves out start-up, so it comes out higher than wall fps.

### Stock module baseline (6 December)

- Kernel 7.3.6-cix2, BIOS default memory rate, stock amvx module.
- Load: heavy. Other agents were compiling llama.cpp (load average 20 to 38), so these are low.
- Raw: ffmpeg progress lines in [raw/vpu/2026-12-ffmpeg-progress-lines.txt](raw/vpu/2026-12-ffmpeg-progress-lines.txt) (`out-orig`); the wall fps figures are from my notes.

| cix-ffmpeg, wall fps | 1080p | 4K | Quality |
|---|---|---|---|
| H.264 encode | 344 | 96 | PSNR 45.5 / 38.0 dB |
| HEVC encode | 315 | 91 | PSNR 45.8 / 38.9 dB |
| H.264 decode | 246 | 120 | bit-exact against software decode (after cropping 1084 to 1080) |
| HEVC decode | 298 | 163 | bit-exact |
| H.264 decode, 854x480 | 408 | | bit-exact |
| HEVC 10-bit decode | 255 | | bit-exact |

### Stock vs gonciarz's patches (23 December)

- Kernel 7.3.6-cix3, DDR 6400. "Patched" = the ncz-os amvx source with all of gonciarz's patches plus [../vpu/amvx-rmmod-guard.patch](../vpu/amvx-rmmod-guard.patch), swapped in live.
- Load: freshly rebooted host, no model loaded, other containers running (load average about 3).
- Raw: [raw/vpu/2026-12-23-patched-module.txt](raw/vpu/2026-12-23-patched-module.txt) (patched module, full script output), [raw/vpu/2026-12-ffmpeg-progress-lines.txt](raw/vpu/2026-12-ffmpeg-progress-lines.txt) (both modules), [raw/vpu/2026-12-23-v4l2-formats-stock.txt](raw/vpu/2026-12-23-v4l2-formats-stock.txt) (V4L2 formats). The stock module's wall fps summary lines weren't saved; those figures are from my notes.

Quality:

| | Stock module | Patched module |
|---|---|---|
| CIX FFmpeg encode, H.264 / HEVC 1080p | PSNR 45.5 / 45.8 dB | PSNR 9.3 / 9.3 dB (garbage) |
| CIX FFmpeg decode to rawvideo | bit-exact | segfault |
| Debian ffmpeg 7.1.5 encode, H.264 / HEVC 1080p | PSNR 9.3 dB, `Buffer plane too small` in dmesg | PSNR 44.8 / 45.2 dB |
| Debian ffmpeg decode, H.264 / HEVC | bit-exact | bit-exact |
| Debian ffmpeg decode, HEVC 10-bit | works | works, output identical to the stock module's |
| Decoder TRY_FMT NV12 1920x1080 before streaming | 64x64, 2 planes | 1920x1080, 1 plane |
| Encoder NV12 layout | 2 planes | 1 plane |

Encode speed. The patched module's output is garbage with CIX's FFmpeg, so its speed only shows the hardware isn't slower:

| Encode | Stock, wall fps | Stock, ffmpeg fps | Patched, wall fps | Patched, ffmpeg fps |
|---|---|---|---|---|
| H.264 1080p | 421 | 501 | 410 | 498 |
| HEVC 1080p | 390 | 471 | 396 | 480 |
| H.264 4K | 108 | 125 | 113 | 133 |
| HEVC 4K | 101 | 110 | 103 | 119 |

Decode speed, ffmpeg fps (decode to null):

| Decode | Stock | Patched |
|---|---|---|
| H.264 1080p | 1008 | 1005 |
| HEVC 1080p | 1146 | 1140 |
| H.264 4K | 242 | 240 |
| HEVC 4K | 292 | 278 |
| H.264 854x480 | 3480 | 3720 |
| HEVC 10-bit 1080p | 843 | 882 |

The 6 December decode numbers (246 fps for 1080p H.264) are wall fps on a heavily loaded host and include the framemd5 check, so they aren't comparable with these.

### VPU DVFS governors (23 December)

- Same kernel, memory and load as above. Patched module (it has the rmmod guard, so live reloads are safe). After a live reload the SCMI perf domain exists, so the VPU's devfreq comes up (150 MHz to 1.2 GHz). At boot it never does, because the VPU probes first.
- Raw: [raw/vpu/2026-12-ffmpeg-progress-lines.txt](raw/vpu/2026-12-ffmpeg-progress-lines.txt) (`out-patched-cix3`, `out-patched-dvfs`, `out-patched-perf`).

| Encode, ffmpeg fps (last of 3 runs) | No devfreq (boot case) | `simple_ondemand` | `performance` |
|---|---|---|---|
| H.264 1080p | 498 | 288 (-42%) | 510 |
| HEVC 1080p | 480 | 277 (-42%) | 483 |
| H.264 4K | 133 | 107 (-20%) | 128 |
| HEVC 4K | 119 | 96 (-19%) | 122 |

My notes from the session give about 420 to 134 wall fps for 1080p H.264 under `simple_ondemand`; that run's summary line wasn't saved. Either way, `performance` matches the no-devfreq case, so the probe race only costs power.

For comparison, a Rock 5 (RK3588) does about 504 and 137 fps for H.264 encode at 1080p and 4K.
