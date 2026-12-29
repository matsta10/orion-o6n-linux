# Mali-G720 compute through CIX's mali_kbase

The O6N's GPU is a Mali-G720-Immortalis MC10 (arch 12.8). Under ACPI it shows up as `CIXH5000`. Our [patched kernel](../kernel/) recognises that ID and loads Panthor by default. For Vulkan compute, panthor plus Mesa's panvk isn't usable yet (see the main README), so this setup swaps in CIX's closed stack: Arm's GPL kbase kernel driver, built out of tree, plus the r54p1 Vulkan userspace and CSF firmware, which are closed and not in this repo.

## What you need

| Piece | Where from | In this repo? |
|---|---|---|
| kbase r53p0 source (GPL-2.0) | [minisforum-cix-p1-repo/cix_opensource__gpu_kernel](https://github.com/minisforum-cix-p1-repo/cix_opensource__gpu_kernel), branch `a0fb5/5cf6e/cix_p1_mg_dev`, rev `a752e916` | no, link |
| 16 port patches for newer kernels | [ncz-os/meta-cix](https://gitlab.com/ncz-os/meta-cix/-/tree/main/recipes-kernel/cix-modules/cix-gpu-kmd), `recipes-kernel/cix-modules/cix-gpu-kmd/` | no, link |
| 3 fixes for the cixtech 7.3 kernel | `kbase-7.3-fixes.patch` | yes |
| r54p1 userspace (`libmali.so`) and `mali_csffw.bin` (closed) | `cix-gpu-umd_2.0.0_arm64.deb` in [radxa-pkg/cix-prebuilt 26Q2-2607](https://github.com/radxa-pkg/cix-prebuilt/releases/tag/26Q2-2607) | no, download it |
| module load config, devfreq service, ICD file | this folder | yes |

## Build the kernel modules

On the host, with the matching `linux-headers` package installed (see `kernel/`). Starting in the kbase source's `gpu_kernel` folder:

```sh
for p in /path/to/meta-cix/recipes-kernel/cix-modules/cix-gpu-kmd/*.patch; do patch -p1 < "$p"; done
patch -p1 < /path/to/this/repo/gpu/kbase-7.3-fixes.patch
cd ..
make -j8 -f gpu_kernel/gpu.mk gpu \
  CIX_GPU_PATH="$PWD/gpu_kernel" TARGET_OUT_INTERMEDIATES="$PWD/out-$(uname -r)" \
  KERNEL_OUT=/usr/src/linux-headers-$(uname -r) GPU_CROSS_COMPILE= ARCH=arm64 TARGET_KERNEL_ARCH=arm64 clean_build=0
```

The build leaves three modules in its `GPU_OBJ` output folder. You need all three:

- `mali_kbase.ko`
- `memory_group_manager.ko`
- `protected_memory_allocator.ko`

Without the last two, the kbase probe defers forever with "Memory group manager is not ready".

Install them and the firmware:

```sh
K=$(uname -r)
mkdir -p /lib/modules/$K/updates/cix-kbase
cp out-$K/GPU_OBJ/{mali_kbase,memory_group_manager,protected_memory_allocator}.ko /lib/modules/$K/updates/cix-kbase/
dpkg-deb -x cix-gpu-umd_2.0.0_arm64.deb umd
cp umd/usr/lib/firmware/mali_csffw.bin /lib/firmware/
cp cix-kbase.modprobe.conf /etc/modprobe.d/cix-kbase.conf
cp cix-kbase.modules-load.conf /etc/modules-load.d/cix-kbase.conf
cp gpu-performance.service /etc/systemd/system/ && systemctl enable gpu-performance
depmod -a $K && update-initramfs -u -k $K
reboot
```

After the reboot: `lsmod` shows the three modules and no panthor, `/dev/mali0` exists, and `cat /sys/class/devfreq/CIXH5000:00/cur_freq` reads 1000000000.

To have the modules rebuilt for each new kernel, use the DKMS package in [dkms/](dkms/README.md). Otherwise rebuild them by hand after every kernel change.

## What kbase-7.3-fixes.patch does

1. `cix_scmi_register_em()` takes one argument on the cixtech 7.3 kernel, not two. The patch also makes a failure there non-fatal, since the energy model only feeds thermal power accounting.
2. `scmi_device_opp_table_parse()` doesn't exist in this kernel. The SCMI perf genpd attach already fills in the OPPs, so the patch just checks the count.
3. If panthor was loaded first and then removed, its voltage-less OPPs stay on the device and kbase devfreq fails with "duplicate OPPs". The patch removes each one before adding it. That makes a live swap from panthor work, with DVFS (6 OPPs, 72 MHz to 1 GHz).

## The devfreq governor

The lowest OPP is listed as 72 MHz but is really 350 MHz with 2 of the 10 cores enabled. OPPs from 350 MHz up use all 10. With the default governor a short benchmark can spend much of its time there: Qwen3-4B Q4_K_M ran prompt processing at 17.7 t/s idle-clocked against 41.9 at 1 GHz. `gpu-performance.service` pins the governor to `performance`. I haven't checked whether `simple_ondemand` ramps up properly on its own under kbase. More GPU numbers are in [../benchmarks/](../benchmarks/README.md).

## Userspace in the container

Don't install the `cix-gpu-umd` deb into the container. It adds an `ld.so.conf.d` entry that makes the CIX libraries global, plus a graphics-switch service. I copied only the library folder:

```sh
# in the container
dpkg-deb -x cix-gpu-umd_2.0.0_arm64.deb umd
cp -a umd/opt/cixgpu-pro /opt/
cp mali_icd.json /opt/cixgpu-pro/          # from this folder
```

Then every program that should use the GPU needs both of these:

```sh
export VK_DRIVER_FILES=/opt/cixgpu-pro/mali_icd.json
export LD_LIBRARY_PATH=/opt/cixgpu-pro/lib/aarch64-linux-gnu
```

**Trap:** if you forget them, Vulkan picks whatever else it finds (panvk, or llvmpipe) and llama.cpp runs on that without any warning. With Debian 13's Mesa it may even find no device and quietly use the CPU. You get about 10 t/s and a confusing afternoon. Put them in the systemd unit and in every benchmark script, and check llama.cpp's startup line names the Mali device.

## Switching back to Panthor

Reboot when changing GPU drivers. Switching from kbase r54p1 to r53p0 without rebooting caused a kernel panic on my board.

1. Stop GPU workloads. If you use [Proxmox](../proxmox/#passthrough), remove the container's `/dev/mali0` mapping before rebooting.
2. On the host, move `/etc/modprobe.d/cix-kbase.conf` and `/etc/modules-load.d/cix-kbase.conf` out of their directories. Keep them separate as they share a filename.
3. Run `update-initramfs -u -k "$(uname -r)"` and reboot into that kernel.
4. Check that `lsmod` lists `panthor`. Use `ls -l /dev/dri/renderD*` to find the render node before passing it through to the container.

For Mesa, unset `VK_DRIVER_FILES` and remove the CIX library directory from `LD_LIBRARY_PATH` wherever you set them, including service files.
