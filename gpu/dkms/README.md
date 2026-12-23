# DKMS for the patched kbase

`dkms.conf` builds `mali_kbase`, `memory_group_manager` and `protected_memory_allocator` from the same patched source described in [../README.md](../README.md) (r53p0, the meta-cix port patches and `kbase-7.3-fixes.patch`). It calls the source's own `gpu_kernel/gpu.mk`, so the build matches the manual one.

## Install

On the host, with the headers for each kernel you want to build for:

```sh
apt install --no-install-recommends dkms
mkdir -p /usr/src/cix-kbase-r53p0
cp -a /path/to/patched/gpu_kernel /usr/src/cix-kbase-r53p0/   # clean tree, no .o or .ko files
cp dkms.conf /usr/src/cix-kbase-r53p0/
dkms add cix-kbase/r53p0
dkms build cix-kbase/r53p0 -k $(uname -r) -j 2
dkms install --force cix-kbase/r53p0 -k $(uname -r)
```

After that, a new kernel package triggers the rebuild through `/etc/kernel/postinst.d/dkms`. Debian's dkms ships `autoinstall_all_kernels=yes`, so it also tries every other installed kernel.

## What to expect

- Debian's dkms ignores `DEST_MODULE_LOCATION` and installs to `updates/dkms/`.
- If you already installed the modules by hand, `dkms install` stops with "already installed (unversioned module)". With `--force` it moves the hand-built copies into `/var/lib/dkms/cix-kbase/original_module/` and puts them back on `dkms uninstall`. I checked both directions: the restored files were byte-identical.
- dkms signs the modules with a self-signed key it creates in `/var/lib/dkms/`. The file hash changes, but `srcversion` doesn't. With Secure Boot off and `CONFIG_MODULE_SIG_FORCE` unset (as on my kernel) they load like the unsigned ones.
- The modules aren't in the initramfs on my setup, so there was no need to run `update-initramfs`.

## Tested

On 7.3.6-cix4 (running) and 7.3.6-cix3 (installed, not booted), the DKMS builds had the same `srcversion` as the hand-built modules: `F428754EAC0CB8C8B6BB252` (mali_kbase), `35304548A28E7D11FF4184C` (memory_group_manager) and `BF988BD6327239DDD36B90D` (protected_memory_allocator). I didn't load the DKMS builds or reboot during the test.

CIX ships its own [dkms.conf](https://github.com/cixtech/cix_opensource__gpu_kernel/blob/cix_r54p1-11eac0_dev/dkms.conf) for r54p1. It runs `make all` from a top-level Makefile that the r53p0 tree doesn't have, which is why this one calls `gpu.mk` instead.
