# Linux on the Radxa Orion O6N

I wanted to get my Orion O6N closer to mainline Linux and run llama.cpp on the Mali-G720. When I started, the latest stable [Radxa OS image](https://github.com/radxa-build/radxa-orion-cix-p1/releases/tag/rsdk-r1) dated from December 2025 and shipped with [Linux 6.6.89](https://github.com/radxa-build/radxa-orion-cix-p1/releases/download/rsdk-r1/radxa-orion-cix-p1_bookworm_gnome_r1.manifest). The last [Sky1 Linux](https://github.com/orgs/Sky1-Linux/repositories) updates I could find were from March 2026.

I found newer drivers and patches scattered across GitHub and the Radxa forums. These are the ones I got working together on Linux 7.3.6, along with my changes to llama.cpp and FFmpeg.

> **Power:** [Radxa recommends at least 65 W](https://docs.radxa.com/en/orion/o6n). My board [reset under load](hardware.md) on a 30 W USB-C port with a 12 V trigger cable. A dedicated 12 V barrel supply fixed it.

## Results

### llama.cpp

Qwen3.6-35B-A3B Q4_0 on the Mali-G720, 23 December: the patched build processed a 512-token prompt at **78.7 tokens/s** and generated at **16.1 tokens/s**. Upstream Vulkan managed 5.51 and 10.9 tokens/s. These are short-context `llama-bench` numbers. GPU runs set `VK_DRIVER_FILES` and `LD_LIBRARY_PATH` for the CIX driver; the model files and full environment are in the [23 December results](benchmarks/#23-december-2026).

```sh
llama-bench -m model.gguf -ngl 99 -fa 1 -p 512 -n 128 -r 3         # GPU
llama-bench -m model.gguf -ngl 99 -fa 1 -p 1024 -n 0 -d 8192 -r 3   # GPU, 8k context
taskset -c 0,1,6-11 llama-bench -m model.gguf -ngl 0 -t 8 -fa 1 -p 512 -n 128 -r 3   # CPU, eight A720 cores
```

![Qwen3.6 and MiniCPM5 on the Orion O6N. The patched GPU processed prompts 14.3× and 11.0× faster than the 23 December upstream Vulkan build. Generation improved by 48% and 3%.](benchmarks/orion-benchmarks.svg)

The upstream figure is stock llama.cpp with its default cooperative matrix (coopmat) path, which makes MoE prompt processing about 2.5× slower on this Mali. With `GGML_VK_DISABLE_COOPMAT=1` the same upstream build (stock Vulkan code, plus the Qwen loader fix) reaches [13.67 tokens/s on Qwen3.6](benchmarks/raw/2026-12-26-coopmat/), so against that the patched build is about 5.8× faster. The [19 December 13.49](benchmarks/#upstream-master-vs-the-mali-patch-19-december) was measured with coopmat off, not a regression. [Open PR #34771](https://github.com/ggml-org/llama.cpp/pull/34771) tunes coopmat for Mali.

On Qwen3.6, the Mali-G720 processed a 512-token prompt **17% faster than eight Cortex-A720 cores** and generated text **10% faster**. At 8k context the gap narrowed, and the CPU pulled ahead on MiniCPM5. [Results and raw logs](benchmarks/#23-december-2026)

In `llama-server`, the production GPU build processed a 14,719-token prompt in **4 min 29 s**. The 23 December CPU build took **4 min 52 s**, down from 19 min 11 s on the production build. The CPU was quicker on a short chat prompt (1.4 s vs 4.7 s).

[Boiling Steam](https://boilingsteam.com/radxa-orion-o6n-review/) saw 8–9 tokens/s in Vulkan chat. I measured 16.1 tokens/s in `llama-bench` with the Mali patch. The workloads differ.

### Hardware video

I compared CIX's FFmpeg 7.1.2 and stock driver with [patched FFmpeg master and amvx](vpu/#mainline-ffmpeg-vs-cixs-ffmpeg). Figures are frames per second, best of three.

| Test | CIX | Patched | Change |
|---|---:|---:|---:|
| H.264 encode, 1080p | 427 | 535 | **+25%** |
| H.264 encode, 4K | 116 | 133 | **+15%** |
| HEVC encode, 1080p | 410 | 475 | **+16%** |
| HEVC encode, 4K | 106 | 117 | **+10%** |
| H.264 decode, 1080p | 719 | 887 | **+23%** |
| H.264 decode, 4K | 178 | 175 | −2% |
| HEVC decode, 1080p | 765 | 1,037 | **+36%** |
| HEVC decode, 4K | 198 | 225 | **+14%** |

When transcoding 4K HEVC to H.264, CIX produced 3840×2164 video at 69 fps. The patched build kept the original 3840×2160 at **87 fps** and completed 30 runs without aborting.

Allow about 10% variation on a busy host. [Encoder defaults and quality results](vpu/) differ between builds.

## My setup

I run Proxmox VE on the 32 GB O6N (CIX P1). I ran the LLM and video tests in an unprivileged Debian 13 container.

| Area | State |
|---|---|
| Boot | BIOS 1.3.3 in ACPI mode |
| Kernel | Linux 7.3.6 with [89 CIX patches and 15 Armbian patches](kernel/#sources) |
| GPU compute | Mali-G720 MC10 through CIX's kbase r53p0 (built out of tree) and the r54p1 Vulkan driver |
| GPU clocks | 1 GHz during benchmarks with the [`performance` governor](gpu/#the-devfreq-governor) |
| RAM | 32 GB at 6400 MT/s for the 23 December benchmarks |
| Display | DisplayPort out through the `linlon_dp` and `trilin_dpsub` DRM drivers. DP-2 drives a JetKVM over HDMI here |
| Audio | ALSA detects three I2S playback devices on `cix_sky1` |
| NPU | Tested YOLOv8n and MobileNetV2 with CIX's INT8 models |
| Untested | Audio playback and suspend |

## Known issues

- **Don't unload the stock `amvx` module.** On my board `rmmod amvx` triggered a kernel oops and `panic_on_oops` rebooted the host. I could unload and reload it safely with the [guard patch](vpu/amvx-rmmod-guard.patch).
- **Load one large model at a time.** On this setup, [Mali allocations bypass the LXC memory limit](proxmox/#gpu-memory-ignores-the-containers-memory-limit). Loading two models exhausted the host's RAM twice. I now run a [watchdog](proxmox/).
- For automatic rebuilds after kernel updates, set up DKMS for the [GPU](gpu/dkms/) and [VPU](vpu/dkms/). Otherwise rebuild both by hand.
- Use [patched FFmpeg master](vpu/) with the patched `amvx` driver. [CIX's FFmpeg 7.1.2 produced corrupt video](benchmarks/#stock-vs-gonciarzs-patches-23-december) with the patched driver.

### Driver notes

On Debian 13 with Mesa 25.0.7, llama.cpp fell back to the CPU. Mesa 26.3.1's PanVK found the G720, but [Qwen3-4B generated just 0.7 tokens/s](benchmarks/#qwen3-4b-panvk-vs-cix-blob-vs-patched-1-december) and I saw Panthor timeouts during prompt processing.

I left cooperative matrices off in the [Mali patch](llama.cpp/). Integer dot products were faster in my tests on r54p1.

On ACPI boots the VPU driver loads before the SCMI performance domain is ready, so clock scaling stays off. [Encode speeds](benchmarks/#vpu-dvfs-governors-23-december) matched what I got with the `performance` governor.

## Quick start

1. [Set the BIOS to ACPI mode](hardware.md).
2. [Build the kernel](kernel/) with `kernel/config-7.3.6-cix4`. Install the image and headers, and keep the old kernel in GRUB. If `/boot` is on LVM, check the [GRUB fallback notes](kernel/#grub-on-lvm-grub-reboot-doesnt-fall-back) before rebooting.
3. [Install the GPU driver](gpu/) and firmware on the host. Blacklist Panthor and set the GPU governor to `performance`.
4. [Build the patched VPU driver](vpu/) and install its firmware on the host.
5. [Pass the GPU and VPU devices through to the container](proxmox/) and set up the memory watchdog.
6. [Build llama.cpp with Vulkan](llama.cpp/) and [build FFmpeg with the video patches](vpu/) in the container. Set `VK_DRIVER_FILES` and `LD_LIBRARY_PATH` for the CIX driver and check the `test-backend-ops` pass counts.

## Firmware and userspace drivers

You'll need to download these separately.

- `mali_csffw.bin` (GPU firmware) and the r54p1 userspace (`libmali.so`): `cix-gpu-umd_2.0.0_arm64.deb` from [radxa-pkg/cix-prebuilt, release 26Q2-2607](https://github.com/radxa-pkg/cix-prebuilt/releases/tag/26Q2-2607).
- The VPU firmware (`*.fwb`): `firmware-binaries/` in [cixtech/cix_opensource__vpu_driver](https://github.com/cixtech/cix_opensource__vpu_driver).

## Upstream

The llama.cpp maintainers [merged one of my Mali optimisations](https://github.com/ggml-org/llama.cpp/pull/33704). The [local patch](llama.cpp/) targets a November 2026 build. On newer revisions, drop the `mmvq_mode` change and rebase the rest.

[CIX's mainline roadmap](https://github.com/cixtech/linux-mainline/wiki) lists the VPU under “Won't do”, so this build uses the out-of-tree [amvx driver](vpu/).

I [submitted the amvx unload fix](https://github.com/cixtech/cix_opensource__vpu_driver/pull/16) and [posted my test results](https://github.com/cixtech/cix_opensource__vpu_driver/issues/12#issuecomment-7992338716). I also [posted a stride fix](https://github.com/gonciarz/gentoo-radxa-orion-o6n/issues/3) for video widths that aren't multiples of 64 and [flagged it with CIX](https://github.com/cixtech/cix_opensource__vpu_driver/issues/13#issuecomment-7995905822).

I submitted [four patches](vpu/ffmpeg-patches/) for 10-bit P010 output and V4L2 decoder fixes in [FFmpeg PR #27168](https://code.ffmpeg.org/FFmpeg/FFmpeg/pulls/27168). I also [asked CIX for its FFmpeg 7.1.2 source](https://github.com/cixtech/cix_ffmpeg/issues/1).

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

The kernel module patches (`gpu/kbase-7.3-fixes.patch`, `vpu/amvx-rmmod-guard.patch`) are GPL-2.0, like the drivers they patch. The kernel configs in `kernel/` are under the kernel's GPL-2.0. `llama.cpp/mali-g720.patch` is MIT, like llama.cpp. Everything else (scripts, service files, docs) is MIT, see `LICENSE`.
