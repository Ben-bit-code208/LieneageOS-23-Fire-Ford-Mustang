# Installing LineageOS 14.1 on the Fire 7 (2015, `ford`)

> **Status:** these instructions are written but not yet verified against a
> build produced by this pipeline, because no build has completed yet. Do not
> treat them as tested.

## Requirements

* Fire 7 (5th generation, 2015), codename `ford`, MT8127
* Unlocked bootloader + TWRP, normally installed with
  [amonet](https://github.com/amonet-kamakiri/amonet) (the standard unlock for
  this generation); the exact unlock package must match your device variant
  (`ford`, not `mustang`)
* A PC with `adb` and `fastboot`
* The ROM zip and `boot.img` from the release

## Steps

1. **Back up.** The unlock procedure wipes the device.
2. **Boot TWRP:**
   ```bash
   adb reboot bootloader
   fastboot boot twrp-ford.img
   ```
3. **Wipe data** if you come from FireOS or another Android version
   (TWRP → Wipe → Format Data, then Wipe → Advanced → cache, dalvik, system,
   data).
4. **Flash:**
   ```bash
   adb sideload lineage-14.1-*-UNOFFICIAL-ford.zip
   ```
   or push the zip and install it from TWRP's install menu.
5. **Optional:** flash an Android 7.1 GApps package (`arm`, `7.1`, pico/nano)
   immediately after the ROM, before the first boot.
6. **Reboot.** First boot takes several minutes on this hardware.

## Known limitations of this target

* LineageOS 14.1 is from 2017 and no longer receives security patches.
* The device is 32-bit only and non-Treble; that is why 14.1 is the newest
  branch with a complete public device stack (see `BUILD-PLAN.md` §1).
* Everything the device tree supports was written for Android 7.1; do not
  expect Android 11+ behaviour (scoped storage, new HALs) on this build.
* The three committed Widevine L3 blobs do not match the SHA1 pins in the
  device tree's `proprietary-files.txt`. They are copied into the image
  regardless, so DRM-protected playback (Netflix, Play Movies) is untested and
  may fail even though the ROM boots.

## Checksums

Verify before flashing:

```bash
sha256sum -c SHA256SUMS
```
