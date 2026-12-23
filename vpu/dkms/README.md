# DKMS for the patched amvx

`dkms.conf` builds `amvx` from the patched source described in [../README.md](../README.md): CIX's `cix_mainline_dev` (51d1ec0), gonciarz's series, `amvx-rmmod-guard.patch` and `driver-patches/`. It's CIX's own [dkms.conf](https://github.com/cixtech/cix_opensource__vpu_driver/blob/cix_mainline_dev/dkms.conf) with a different package name and an explicit `modules` target.

## Install

```sh
apt install --no-install-recommends dkms
mkdir -p /usr/src/cix-amvx-1.0.1.local
cp -a /path/to/patched/cix-vpu/. /usr/src/cix-amvx-1.0.1.local/   # clean tree, without debian/ and firmware-binaries/
cp dkms.conf /usr/src/cix-amvx-1.0.1.local/
dkms add cix-amvx/1.0.1.local
dkms build cix-amvx/1.0.1.local -k $(uname -r) -j 2
dkms install --force cix-amvx/1.0.1.local -k $(uname -r)
```

The firmware (`.fwb`) isn't part of the package; it stays in `/lib/firmware`.

The install notes in [../../gpu/dkms/README.md](../../gpu/dkms/README.md) apply here too: the module lands in `updates/dkms/`, `--force` archives a hand-installed `amvx.ko` and `dkms uninstall` restores it, and dkms signs the module.

Files with other names, such as a spare `amvx.ko.stock-guard` next to the real one, are left alone. dkms only matches the exact module name.

## Tested

On 7.3.6-cix4 and 7.3.6-cix3 the DKMS build had the same `srcversion` as the hand-built module (`0DEDE8AB816ACD685438196`). I didn't load it during the test. Never `rmmod` an amvx built without the guard patch; see the warning in [../README.md](../README.md).
