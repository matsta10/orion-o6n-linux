# Linux on the Radxa Orion O6N

I run Proxmox VE on a 32 GB Orion O6N (CIX P1), with the Mali-G720 GPU and video hardware passed through to an unprivileged LXC. These are my patches, config files and build notes for one board.

My [Mali patch](llama.cpp/) took Qwen3.6-35B-A3B from **13.5 to 75.6 tokens/s** on prompts and **11.1 to 16.6 tokens/s** on generation. A 15,000-token prompt took just over 4½ minutes on the GPU, compared with 20 minutes on the CPU.

> **Power:** Use a 12 V barrel-jack supply rated for at least 65 W. On a 30 W USB-C port my board reset under load without logging a thing. See [hardware.md](hardware.md).

## Results

### llama.cpp

![Upstream vs patched Vulkan on the same llama.cpp revision. Qwen3.6 processed prompts 5.6× as fast and generated text 49% faster. MiniCPM5 processed prompts 3.3× as fast and generated text 9% faster.](benchmarks/orion-benchmarks.svg)

With `llama-server`, an 8,000-token prompt took 2 min 2 s on the GPU and 6 min 29 s on eight Cortex-A720 cores. The CPU handled a short prompt faster (1.1 s vs 2.5 s).

[Benchmarks, commands and available logs](benchmarks/) cover the CPU comparison on 2 December and the Vulkan builds on 19 December.

### Hardware video

I compared CIX's FFmpeg 7.1.2 and stock driver with [patched FFmpeg master and amvx](vpu/). Figures are frames per second, best of three.

| Test | CIX | Patched | Gain |
|---|---:|---:|---:|
| H.264 encode, 1080p | 427 | 535 | **+25%** |
| H.264 encode, 4K | 116 | 133 | **+15%** |
| HEVC encode, 1080p | 410 | 475 | **+16%** |
| HEVC encode, 4K | 106 | 117 | **+10%** |
| HEVC decode, 1080p | 765 | 1,037 | **+36%** |
| HEVC decode, 4K | 198 | 225 | **+14%** |

For 4K HEVC to H.264, CIX managed 69 fps but added four extra lines to the picture. The patched setup managed **87 fps** at the right size, with no aborts in 30 runs.

Allow about 10% variation on a busy host. [Encoder defaults and quality results](vpu/) differ between builds.

## What works

| Area | State |
|---|---|
| Kernel | 7.3.6 with CIX's `patches-7.3` and ten Armbian `cix-7.3` patches, booted through ACPI on BIOS 1.3.3. See [kernel/](kernel/) |
| GPU compute | Mali-G720 MC10 through CIX's kbase r53p0 (built out of tree) and the r54p1 Vulkan driver. See [gpu/](gpu/) |
| GPU clocks | devfreq works under kbase: 6 OPPs from 72 MHz to 1 GHz, pinned to `performance` |
| llama.cpp | Vulkan with the [Mali patch](llama.cpp/) |
| Video | Hardware encoding and decoding with [patched amvx and FFmpeg](vpu/) |
| Containers | `/dev/mali0`, `/dev/dma_heap/system` and `/dev/video0`/`video1` in an unprivileged LXC. See [proxmox/](proxmox/) |
| RAM | DDR 6400 set in the BIOS, trains and runs fine |
| Display | DisplayPort out through the `linlon_dp` and `trilin_dpsub` DRM drivers. DP-2 drives a JetKVM over HDMI here |
| Audio | ALSA detects three I2S playback devices on `cix_sky1`. I haven't tested playback |

## Known issues

- **Don't unload the stock `amvx` module.** On my board `rmmod amvx` triggered a kernel oops and `panic_on_oops` rebooted the host. I could unload and reload it safely with the [guard patch](vpu/amvx-rmmod-guard.patch).
- **Load one large model at a time.** GPU allocations don't count towards the LXC memory limit. Loading two models exhausted the host's RAM twice. I now run a [watchdog](proxmox/).
- Rebuild the GPU and VPU modules after each kernel update. Neither uses DKMS.
- For encoding, pair CIX's FFmpeg with the stock driver. Debian's FFmpeg and FFmpeg master need the [patched driver](vpu/).

### Driver notes

On Debian 13 with Mesa 25.0.7, llama.cpp fell back to the CPU. Mesa 26.3.1's PanVK found the G720, but Qwen3-4B generated just 0.7 tokens/s and I saw Panthor timeouts during prompt processing.

I left cooperative matrices off in the [Mali patch](llama.cpp/). Integer dot products were faster in my tests on r54p1.

On ACPI boots the VPU driver loads before the SCMI performance domain is ready, so clock scaling stays off. [Encode speeds](vpu/) matched what I got with the `performance` governor.

I haven't tested the NPU or suspend.

## Quick start

The order I'd do it in on a fresh board:

1. **Power and BIOS.** 12 V barrel supply, BIOS in ACPI mode. [hardware.md](hardware.md)
2. **Kernel.** Build 7.3.6 with the listed patches and `kernel/config-7.3.6-cix3`, install the image and headers debs, and keep the old kernel in GRUB. Beware that `grub-reboot` never clears itself when `/boot` is on LVM. [kernel/](kernel/)
3. **GPU.** Build kbase with the meta-cix patches and `gpu/kbase-7.3-fixes.patch`, install all three modules and `mali_csffw.bin`, blacklist panthor, pin devfreq to `performance`. [gpu/](gpu/)
4. **Container.** Pass the device nodes through and set up the memory watchdog. [proxmox/](proxmox/)
5. **llama.cpp.** Apply `llama.cpp/mali-g720.patch`, build with Vulkan, and always run with `VK_DRIVER_FILES` and `LD_LIBRARY_PATH` pointing at the CIX driver. Check `test-backend-ops` counts after any change. [llama.cpp/](llama.cpp/)
6. **VPU.** Copy the firmware and build amvx and FFmpeg master with the patches in this repo. Never `rmmod` the stock module. [vpu/](vpu/)

## Firmware and userspace drivers

You'll need to download these separately.

- `mali_csffw.bin` (GPU firmware) and the r54p1 userspace (`libmali.so`): `cix-gpu-umd_2.0.0_arm64.deb` from [radxa-pkg/cix-prebuilt, release 26Q2-2607](https://github.com/radxa-pkg/cix-prebuilt/releases/tag/26Q2-2607).
- The VPU firmware (`*.fwb`): `firmware-binaries/` in [cixtech/cix_opensource__vpu_driver](https://github.com/cixtech/cix_opensource__vpu_driver).

For comparison only, I used CIX's FFmpeg 7.1.2 build (`cix-ffmpeg` and the `cix-libav*` packages) from the Debian 13 pool of CIX's apt repo. See the [CIX PPA manual](https://github.com/cixtech/cix-developer-docs/wiki/CIX-PPA-User-Manual-(Open%E2%80%90Source-Driver-Edition)). My copy is the repack in [ncz-os/cix-installer](https://gitlab.com/ncz-os/cix-installer) (`assets/cix-mm/bundle.tgz`), which adds the Debian libraries it needs.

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
