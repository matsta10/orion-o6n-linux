# Linux on the Radxa Orion O6N

My working setup for a Radxa Orion O6N (CIX P1, 32 GB) as a Proxmox VE host: a 7.3.6 kernel with CIX's and Armbian's patches, the Mali-G720 GPU running llama.cpp through CIX's kbase driver, and hardware video encoding through the amvx VPU driver, both passed into an LXC container.

These are notes, patches and config files, not an installer. Everything here has been tested on one board. Treat it as a hobby project.

## Before anything else: power

Run the board from a 12 V barrel-jack supply of 65 W or more. On a 30 W USB-C PD port it warm-resets under all-core load with nothing in the logs, which looks exactly like a kernel or memory bug. Details in [hardware.md](hardware.md).

## What works

| Area | State |
|---|---|
| Kernel | 7.3.6 with CIX's `patches-7.3` and ten Armbian `cix-7.3` patches, booted through ACPI on BIOS 1.3.3. See [kernel/](kernel/) |
| GPU compute | Mali-G720 MC10 through CIX's kbase r53p0 (built out of tree) and the r54p1 Vulkan driver. See [gpu/](gpu/) |
| GPU clocks | devfreq works under kbase: 6 OPPs from 72 MHz to 1 GHz, pinned to `performance` |
| llama.cpp | Vulkan with a Mali patch. Qwen3.6-35B-A3B Q4_0: pp512 74.6 t/s, tg128 14.1 t/s; 3 to 4 times faster than the CPU on long prompts. See [llama.cpp/](llama.cpp/) |
| Video | amvx driver with gonciarz's and this repo's patches, plus FFmpeg master with this repo's patches: faster than CIX's FFmpeg, decode bit-exact. See [vpu/](vpu/) |
| Containers | `/dev/mali0`, `/dev/dma_heap/system` and `/dev/video0`/`video1` in an unprivileged LXC. See [proxmox/](proxmox/) |
| RAM | DDR 6400 set in the BIOS, trains and runs fine |
| Display | DisplayPort out through the `linlon_dp` and `trilin_dpsub` DRM drivers. DP-2 drives a JetKVM over HDMI here |
| Audio | ALSA detects the onboard `cix_sky1` card (the `snd_soc_sky1_sound_card` ASoC driver, three I2S playback devices). Detected, playback not tested |

Before and after numbers for all of this, with commands and raw output, are in [benchmarks/](benchmarks/).

## Results

Qwen3.6-35B-A3B (Q4_0) on the O6N's Mali-G720, llama.cpp Vulkan. Higher is better.

| Setup | Prompt, pp512 (t/s) | Long prompt, pp1024 at 8k context (t/s) | Generation, tg128 (t/s) |
|---|---|---|---|
| [Boiling Steam's O6N review](https://boilingsteam.com/radxa-orion-o6n-review/), stock Vulkan | "dozens" | | 8 to 9 |
| Upstream llama.cpp master, Vulkan | 13.5 | too slow to finish | 11.1 |
| CPU, 8x Cortex-A720 | 61.6 | 10.9 | 14.3 |
| **This repo: master + Mali patch** | **75.6** | **49.6** | **16.6** |
| This repo + MTP speculative decoding (llama-server) | | | **17.6** |

That's 5.6 times upstream on prompts and 4.6 times the CPU on long prompts, with generation ahead of both. A second model, MiniCPM5, goes from 30.0 to 98.7 t/s on prompts with the same patch.

What that means for real requests through `llama-server`:

| Request | CPU | GPU, this repo |
|---|---|---|
| Summarise an 8k-token document: time to first token | 389 s | **122 s** |
| Question about a 15k-token document: time to first token | 1214 s (20 min) | **275 s** (under 5 min) |
| Generation speed on the 15k-token document | 7.7 t/s | **9.2 t/s** |

Hardware video, FFmpeg master with this repo's patches against CIX's own FFmpeg build:

| | CIX FFmpeg 7.1.2 | **FFmpeg master + this repo** |
|---|---|---|
| H.264 encode 1080p / 4K | 427 / 116 fps | **535 / 133 fps** |
| HEVC encode 1080p / 4K | 410 / 106 fps | **475 / 117 fps** |
| HEVC decode 1080p / 4K | 765 / 198 fps | **1037 / 225 fps** |
| 4K HEVC to H.264 transcode | 69 fps, wrong output size | **87 fps**, correct |

Debian's own FFmpeg can't encode at all on the stock driver (PSNR 9.3 dB). And `vpu/amvx-rmmod-guard.patch` stops `rmmod amvx` from crashing the host. Details in [vpu/](vpu/).

Every number, with dates, versions, commands and raw logs, is in [benchmarks/](benchmarks/). The CPU and real-request rows are from 2 December, and the upstream and patched rows from 19 December, on the same board and model file.

## What doesn't work, or is untested

- **Mesa's panvk for compute.** Debian 13's Mesa 25.0 doesn't know the G720, and llama.cpp quietly falls back to the CPU. Mesa 26.3 finds the GPU but runs at under 1 t/s with panthor job timeouts. Hence the closed driver.
- **Cooperative matrix** on the r54p1 driver: correct with valid tile shapes but 40% slower than the int-dot path, so the patch turns it off.
- **GPU memory isn't charged to the container's memory limit.** A big model can take the whole host down with a global OOM. See [proxmox/](proxmox/) for the watchdog.
- **CIX's FFmpeg build only works with the unpatched VPU driver**, and Debian's or mainline FFmpeg only encode correctly with the patched one, so you pick one setup. I recommend the patched driver with FFmpeg master. See [vpu/](vpu/).
- **VPU DVFS never starts at boot** because the VPU probes before the SCMI perf domain exists. It makes no difference to speed: the VPU already runs flat out without it.
- **Unloading the stock amvx module oopses**, and with `panic_on_oops` that reboots the host. `vpu/amvx-rmmod-guard.patch` fixes it (tested: clean unload and reload, with and without DVFS running).
- **Nothing is DKMS.** After every kernel change, rebuild the GPU and VPU modules by hand or lose both without any error.
- The NPU and suspend haven't been tried.
- Audio is detected but playback hasn't been tested.

## Quick start

The order I'd do it in on a fresh board:

1. **Power and BIOS.** 12 V barrel supply, BIOS in ACPI mode. [hardware.md](hardware.md)
2. **Kernel.** Build 7.3.6 with the listed patches and `kernel/config-7.3.6-cix3`, install the image and headers debs, and keep the old kernel in GRUB. Beware that `grub-reboot` never clears itself when `/boot` is on LVM. [kernel/](kernel/)
3. **GPU.** Build kbase with the meta-cix patches and `gpu/kbase-7.3-fixes.patch`, install all three modules and `mali_csffw.bin`, blacklist panthor, pin devfreq to `performance`. [gpu/](gpu/)
4. **Container.** Pass the device nodes through and set up the memory watchdog. [proxmox/](proxmox/)
5. **llama.cpp.** Apply `llama.cpp/mali-g720.patch`, build with Vulkan, and always run with `VK_DRIVER_FILES` and `LD_LIBRARY_PATH` pointing at the CIX driver. Check `test-backend-ops` counts after any change. [llama.cpp/](llama.cpp/)
6. **VPU.** Build amvx, copy the firmware, and use CIX's FFmpeg. Never `rmmod` the stock module. [vpu/](vpu/)

## Closed parts you need, not included here

This repo has no CIX or Arm binaries. Get them yourself:

- `mali_csffw.bin` (GPU firmware) and the r54p1 userspace (`libmali.so`): `cix-gpu-umd_2.0.0_arm64.deb` from [radxa-pkg/cix-prebuilt, release 26Q2-2607](https://github.com/radxa-pkg/cix-prebuilt/releases/tag/26Q2-2607).
- The VPU firmware (`*.fwb`): `firmware-binaries/` in [cixtech/cix_opensource__vpu_driver](https://github.com/cixtech/cix_opensource__vpu_driver).
- CIX's FFmpeg 7.1.2 build (`cix-ffmpeg` and the `cix-libav*` packages) from the Debian 13 pool of CIX's apt repo, see the [CIX PPA manual](https://github.com/cixtech/cix-developer-docs/wiki/CIX-PPA-User-Manual-(Open%E2%80%90Source-Driver-Edition)). My copy is the repack in [ncz-os/cix-installer](https://gitlab.com/ncz-os/cix-installer) (`assets/cix-mm/bundle.tgz`), which adds the Debian libraries it needs.

## Repository layout

| Path | What |
|---|---|
| `hardware.md` | power supply, BIOS settings, memory bandwidth |
| `benchmarks/` | before and after results for llama.cpp, the CPU, memory bandwidth and the VPU, with raw output |
| `kernel/` | sources, patch list, build steps, the full `.config`, the GRUB on LVM gotcha |
| `gpu/` | kbase build, `kbase-7.3-fixes.patch`, modprobe and module-load config, devfreq service, Vulkan ICD file |
| `llama.cpp/` | the Mali patch, benchmark numbers, the `test-backend-ops` lesson |
| `vpu/` | amvx build, the rmmod guard patch, FFmpeg notes, encode and decode speeds |
| `proxmox/` | LXC device lines, GPU memory and OOM notes, the host watchdog |

## Credits

- [cixtech/cix-linux-main](https://github.com/cixtech/cix-linux-main): CIX's patches for mainline Linux.
- [Armbian](https://github.com/armbian/build): the `cix-7.3` fixes, by Igor Pecovnik and jbuck2005 among others.
- [minisforum-cix-p1-repo/cix_opensource__gpu_kernel](https://github.com/minisforum-cix-p1-repo/cix_opensource__gpu_kernel): the kbase source.
- [ncz-os/meta-cix](https://gitlab.com/ncz-os/meta-cix) and [ncz-os/cix-installer](https://gitlab.com/ncz-os/cix-installer): the kbase port patches for newer kernels and the VPU driver source I built from.
- [cixtech/cix_opensource__vpu_driver](https://github.com/cixtech/cix_opensource__vpu_driver): the amvx driver.
- gonciarz, for the amvx patches in [gonciarz/gentoo-radxa-orion-o6n](https://github.com/gonciarz/gentoo-radxa-orion-o6n) and the [forum thread](https://forum.radxa.com/t/patches-for-cixs-vpu-driver/31938).
- [radxa-pkg/cix-prebuilt](https://github.com/radxa-pkg/cix-prebuilt): the GPU userspace and firmware packages.
- The CIX engineer's tile tips in the Radxa forum ["does Vulkan work" thread](https://forum.radxa.com/t/does-vulkan-work/27130/26), and [llama.cpp#17783](https://github.com/ggml-org/llama.cpp/issues/17783).
- willy on the Radxa forum, for the [memory bandwidth numbers](https://forum.radxa.com/t/llama-cpp-benchmarks/27813/11).
- [llama.cpp](https://github.com/ggml-org/llama.cpp), and [bartowski](https://huggingface.co/bartowski) for the Qwen3.6 GGUF.

## Licence

The kernel module patches (`gpu/kbase-7.3-fixes.patch`, `vpu/amvx-rmmod-guard.patch`) are GPL-2.0, like the drivers they patch. `kernel/config-7.3.6-cix3` is a kernel config file, under the kernel's GPL-2.0. `llama.cpp/mali-g720.patch` is MIT, like llama.cpp. Everything else (scripts, service files, docs) is MIT, see `LICENSE`.
