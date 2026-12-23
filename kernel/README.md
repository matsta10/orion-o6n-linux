# Kernel 7.3.6-cix4

Mainline 7.3.6 from kernel.org with CIX's patch set and fifteen patches from Armbian's `cix-7.3` series. No local kernel patches: everything below is someone else's work, applied in this order. `config-7.3.6-cix4` is the full `.config` the board runs.

## Sources

| What | Where | Version used |
|---|---|---|
| Kernel | [kernel.org](https://cdn.kernel.org/pub/linux/kernel/v7.x/linux-7.3.6.tar.xz) | 7.3.6 tarball |
| CIX patches | [cixtech/cix-linux-main](https://github.com/cixtech/cix-linux-main), `patches-7.3/` (89 patches) | commit `3d5f823` |
| Armbian patches | [armbian/build](https://github.com/armbian/build/tree/main/patch/kernel/archive/cix-7.3), `patch/kernel/archive/cix-7.3/` | the fifteen listed below, at the commits given |

The Armbian patches, by number:

| Patch | Notes |
|---|---|
| 4001 ACPI thermal: make SSTP optional | |
| 4005 pinctrl ACPI: defer for a missing pin controller | |
| 4006 cpufreq cppc: no energy model without PEFG | |
| 4007 phy cix usb2: defer until the reset controller is ready | USB 2 PHYs stuck in reset. Without it, USB 2 devices (a KVM's keyboard, for one) never enumerate |
| 4008 irqchip sky1-pdc: don't read freed memory on a map error | |
| 4011 PCI sky1: debugfs capability lookup and ECAM high | |
| 4016 PCI sky1-cix: fix AER interrupt storms | v2 (`51b044d79`). v1 restored the Root Error Command into the wrong capability |
| 4017 sched/fair: scan the whole asym capacity domain on wakeup | |
| 4022 PCI sky1: shut the firmware's NVMe down at the ACPI scan | `51b044d79`. Clean NVMe hand-off instead of a reset under a live link. Boot log: `nvme hand-off: firmware's controller (...) shut down in 17 ms`. `sky1_pcie_nvme_handoff=0` turns it off |
| 4024 soc cix: mark the Sky1 GPU as not DMA-coherent under ACPI | adds `CONFIG_CIX_ACPI_GPU_SCAN=y`. See below |
| 4031 ALSA hda cix-ipbloq: take the ACPI DMA pool from memory the driver owns | inert unless `snd_hda_cix_ipbloq` loads; guards against a random panic if it does |
| 4030 usb cdns3 sky1: remove the xHCI host before gating the clocks at shutdown | `3ba167ae9`. Reboot panic with USB storage busy |
| 4032 usb cdns3 cdnsp-plat: re-initialise the xHCI on every system resume | `0ee1a760e`. Suspend only |
| 4033 watchdog sbsa: restore the offset and state the firmware changed across sleep | `0f0cf316f`. Suspend only |
| 4034 phy cix pcie: keep the firmware's setup for a lane split with no sequence | `036714b56`. Inert on this board (no "Invalid Phy Config") |

The commit hashes are armbian/build commits. Armbian later rebased the whole series onto 7.3.8 and then 7.3.10, so on 7.3.6 take each patch as it was at that commit, not from the current tree (4033 at HEAD no longer applies to 7.3.6).

Already covered by the CIX set, so not taken from Armbian: 0033 (ACPI fixed regulator, the 7.3.6 fix is in CIX commit `3d5f823`) and 2005 (the SCMI power-domain cell count, [cix-linux-main PR #68](https://github.com/cixtech/cix-linux-main/pull/68); without it the VPU's devfreq can end up on the GPU's domain). Skipped: 4025 (panthor reports no coherency to userspace). It only matters for panthor, which this setup doesn't use, and it doesn't apply on top of CIX's panthor changes.

### Why 4024 matters for mali_kbase

4024 clears `_CCA` for `CIXH5000` at ACPI scan. The boot log shows `acpi CIXH5000:00: Sky1: GPU _CCA overridden to non-coherent`. It changes the DMA layer for whichever driver binds the GPU, not just panthor.

Under ACPI there is no device tree node, so `kbase_device_coherency_init()` already picks `COHERENCY_NONE`. Before 4024 the DMA layer still believed `_CCA=1` and turned kbase's `dma_sync_*` cache maintenance into no-ops. With 4024 the two agree, so for kbase it's a correctness fix. I saw no regression: decode speed was the same or slightly better and the kernel logged no new warnings.

## Build

On the board itself (about 6 minutes with `-j8`):

```sh
wget https://cdn.kernel.org/pub/linux/kernel/v7.x/linux-7.3.6.tar.xz
tar xf linux-7.3.6.tar.xz
git clone https://github.com/cixtech/cix-linux-main
git -C cix-linux-main checkout 3d5f823
git clone --filter=blob:none --sparse https://github.com/armbian/build armbian
git -C armbian sparse-checkout set patch/kernel/archive/cix-7.3

cd linux-7.3.6
for p in ../cix-linux-main/patches-7.3/*.patch; do patch -p1 < "$p"; done
A=../armbian/patch/kernel/archive/cix-7.3
for n in 4001 4005 4006 4007 4008 4011 4017 4024 4031; do
  patch -p1 < $A/$n-*.patch       # these still apply from the current tree
done
# the rest at the commit they were written against 7.3.6 (see the table)
for c in 51b044d79:4016 51b044d79:4022 3ba167ae9:4030 0ee1a760e:4032 0f0cf316f:4033 036714b56:4034; do
  f=$(git -C ../armbian ls-tree --name-only -r ${c%:*} -- patch/kernel/archive/cix-7.3 | grep "/${c#*:}-")
  git -C ../armbian show ${c%:*}:$f | patch -p1
done
cp ../kernel/config-7.3.6-cix4 .config      # from this repo
make olddefconfig
make -j"$(nproc)" bindeb-pkg KDEB_PKGVERSION=7.3.6-4
dpkg -i ../linux-image-7.3.6-cix4_7.3.6-4_arm64.deb ../linux-headers-7.3.6-cix4_7.3.6-4_arm64.deb
```

The headers package matters: the GPU and VPU modules are built against `/usr/src/linux-headers-7.3.6-cix4`. Install the matching headers for each new kernel. DKMS can then rebuild the [GPU](../gpu/dkms/) and [VPU](../vpu/dkms/) modules if you've registered both packages. Otherwise rebuild them by hand. A new kernel without them boots fine and silently has no GPU compute and no `/dev/video*`.

Kernel command line: CIX's README requires `clk_ignore_unused`. The board must be in ACPI mode (BIOS: Device Manager > O/S Hardware Description Selection > ACPI).

Armbian's series has moved on since (4002 to 4047 now). I only took the ones listed, so the others are untested here.

## GRUB on LVM: grub-reboot doesn't fall back

On a Proxmox install `/boot/grub/grubenv` sits on LVM, and GRUB can't write to it at boot. So `grub-reboot <test kernel>` doesn't clear itself: `next_entry` stays set until something in userspace clears it, and every later reboot goes to the test kernel again. After a test boot:

```sh
grub-editenv /boot/grub/grubenv unset next_entry
```

Keep the previous kernel installed and keep `GRUB_TIMEOUT` above zero, so you can pick it under "Advanced options" on a screen or KVM if the new one doesn't come up. Going back is `grub-set-default` with the old entry's id, or picking it in the menu.
