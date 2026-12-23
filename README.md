# Linux on the Radxa Orion O6N

On my Orion O6N, the Mali-G720 beat all eight Cortex-A720 cores on a 15,000-token prompt. Qwen3.6-35B-A3B took **4 min 35 s on the GPU** and **20 min 14 s on the CPU**.

I wanted to stay close to mainline Linux and see how far I could push the GPU. I built Linux 7.3.6 with CIX and Armbian patches, tested newer Mali drivers and [tuned llama.cpp](llama.cpp/).

> **Power:** Use a 12 V barrel-jack supply rated for at least 65 W. On a 30 W USB-C port my board reset under load without logging a thing. See [hardware.md](hardware.md).

## Results

### llama.cpp

![Qwen3.6 prompt processing and generation in tokens/s. CPU 61.6 and 14.3, upstream Vulkan 13.49 and 11.10, patched Vulkan 75.58 and 16.58. MiniCPM5 gained 3.3× on prompts and 9% on generation over upstream Vulkan.](benchmarks/orion-benchmarks.svg)

The CPU still won on a short prompt in `llama-server` (1.1 s vs 2.5 s). The [benchmark notes](benchmarks/) cover both server tests and the different builds and model files used in the chart.

I got 16.6 tokens/s in `llama-bench`, about double the 8–9 tokens/s [Boiling Steam](https://boilingsteam.com/radxa-orion-o6n-review/) saw in a Vulkan chat session.

### Hardware video

I compared CIX's FFmpeg 7.1.2 and stock driver with [patched FFmpeg master and amvx](vpu/). Figures are frames per second, best of three.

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

For 4K HEVC to H.264, CIX managed 69 fps but added four extra lines to the picture. The patched setup managed **87 fps** at the right size, with no aborts in 30 runs.

Allow about 10% variation on a busy host. [Encoder defaults and quality results](vpu/) differ between builds.

## My setup

I run Proxmox VE on the 32 GB board. I ran the LLM and video tests in an unprivileged LXC with the GPU and VPU passed through.

| Area | State |
|---|---|
| Boot | BIOS 1.3.3 in ACPI mode |
| GPU compute | Mali-G720 MC10 through CIX's kbase r53p0 (built out of tree) and the r54p1 Vulkan driver. |
| GPU clocks | devfreq works under kbase: 6 OPPs from 72 MHz to 1 GHz, pinned to `performance` |
| RAM | DDR 6400 in the BIOS. The LLM tests ran at the default memory speed |
| Display | DisplayPort out through the `linlon_dp` and `trilin_dpsub` DRM drivers. DP-2 drives a JetKVM over HDMI here |
| Audio | ALSA detects three I2S playback devices on `cix_sky1` |
| Untested | Audio playback, NPU and suspend |

## Known issues

- **Don't unload the stock `amvx` module.** On my board `rmmod amvx` triggered a kernel oops and `panic_on_oops` rebooted the host. I could unload and reload it safely with the [guard patch](vpu/amvx-rmmod-guard.patch).
- **Load one large model at a time.** GPU allocations don't count towards the LXC memory limit. Loading two models exhausted the host's RAM twice. I now run a [watchdog](proxmox/).
- Rebuild the GPU and VPU modules after each kernel update. Neither uses DKMS.
- For faster encoding I use [patched FFmpeg master and amvx](vpu/). CIX's FFmpeg only encodes correctly with the stock driver.

### Driver notes

On Debian 13 with Mesa 25.0.7, llama.cpp fell back to the CPU. Mesa 26.3.1's PanVK found the G720, but Qwen3-4B generated just 0.7 tokens/s and I saw Panthor timeouts during prompt processing.

I left cooperative matrices off in the [Mali patch](llama.cpp/). Integer dot products were faster in my tests on r54p1.

On ACPI boots the VPU driver loads before the SCMI performance domain is ready, so clock scaling stays off. [Encode speeds](vpu/) matched what I got with the `performance` governor.

## Quick start

1. **BIOS.** [Check the power supply and BIOS settings](hardware.md).
2. **Kernel.** Build the patched kernel with `kernel/config-7.3.6-cix4`, install the image and headers debs, and keep the old kernel in GRUB. Beware that `grub-reboot` never clears itself when `/boot` is on LVM. [kernel/](kernel/)
3. **GPU.** Build kbase with the meta-cix patches and `gpu/kbase-7.3-fixes.patch`, install all three modules and `mali_csffw.bin`, blacklist panthor, pin devfreq to `performance`. [gpu/](gpu/)
4. **Container.** Pass `/dev/mali0`, `/dev/dma_heap/system`, `/dev/video0` and `/dev/video1` through to the LXC. [proxmox/](proxmox/)
5. **llama.cpp.** Apply `llama.cpp/mali-g720.patch`, build with Vulkan, and always run with `VK_DRIVER_FILES` and `LD_LIBRARY_PATH` pointing at the CIX driver. Check `test-backend-ops` counts after any change. [llama.cpp/](llama.cpp/)
6. **VPU.** Copy the firmware and build amvx and FFmpeg master with the patches in this repo. [vpu/](vpu/)

## Firmware and userspace drivers

You'll need to download these separately.

- `mali_csffw.bin` (GPU firmware) and the r54p1 userspace (`libmali.so`): `cix-gpu-umd_2.0.0_arm64.deb` from [radxa-pkg/cix-prebuilt, release 26Q2-2607](https://github.com/radxa-pkg/cix-prebuilt/releases/tag/26Q2-2607).
- The VPU firmware (`*.fwb`): `firmware-binaries/` in [cixtech/cix_opensource__vpu_driver](https://github.com/cixtech/cix_opensource__vpu_driver).

## Upstream

**llama.cpp** merged [my Vulkan optimisation for Mali](https://github.com/ggml-org/llama.cpp/pull/33704). I also [reported an 8-bit storage bug](https://github.com/ggml-org/llama.cpp/issues/35219) on Adreno. My [16-bit fix for `q1_0`](https://github.com/ggml-org/llama.cpp/pull/35220) is open. [wanghqc tested it on three Qualcomm devices](https://github.com/ggml-org/llama.cpp/pull/35220#issuecomment-7977641202).

**VPU.** I [submitted the amvx unload fix](https://github.com/cixtech/cix_opensource__vpu_driver/pull/16) and [posted my test results](https://github.com/cixtech/cix_opensource__vpu_driver/issues/12#issuecomment-7992338716). I also [posted a stride fix](https://github.com/gonciarz/gentoo-radxa-orion-o6n/issues/3) for video widths that aren't multiples of 64 and [flagged it with CIX](https://github.com/cixtech/cix_opensource__vpu_driver/issues/13#issuecomment-7995905822).

**FFmpeg.** I [asked CIX for the source](https://github.com/cixtech/cix_ffmpeg/issues/1) and prepared [four patches](vpu/ffmpeg-patches/) for submission.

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
