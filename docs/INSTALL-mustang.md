# Installing LineageOS 18.1 on the Fire 7 (2019, `mustang`)

> **Status:** these instructions are written but not yet verified against a
> build produced by this pipeline, because no build has completed yet. Do not
> treat them as tested.

## Requirements

* Fire 7 (9th generation, 2019), codename `mustang`, MT8163
* `amonet`-unlocked bootloader and the amonet-aware TWRP build for `mustang`
* A PC with `adb`

## Steps

1. **Boot TWRP**
   ```bash
   adb reboot recovery
   ```
   or power off, hold **VOL-** while plugging in USB, then
   `fastboot boot recovery.img`.
2. **Wipe data** (required for a first install and for cross-version updates):
   TWRP → Wipe → Factory Reset.
3. **Flash the ROM**
   ```bash
   adb sideload lineage-18.1-*-UNOFFICIAL-mustang.zip
   ```
4. **Flash GApps** (Android 11, **`arm64`**; required after every ROM flash if
   you want Google services) - re-enter sideload mode and flash e.g.
   MindTheGapps 11.0.0 `arm64`. This device builds 64-bit userspace
   (`TARGET_ARCH := arm64`), so the 32-bit `arm` package is the wrong one.
5. **Reboot system.** First boot takes several minutes.

## Known issues of the device port (from the port author, not from this pipeline)

| Feature | Status |
|---|---|
| WiFi, Bluetooth, speaker, display, front camera, screen recording | working |
| Microphone | **not working** — Amazon's blob HAL blocks recording; the kernel path (RT5518 DSP over SPI) is proven, HAL routing is unfinished |
| Battery lifetime service | crash-loops (vendor blob side bug, logs only) |
| SELinux | starts permissive |

## How the vendor blobs are produced

The published vendor repositories only cover ~31% of the blobs the device tree
requires, so this pipeline extracts `vendor/amazon/mustang` from the public
FireOS 7 dump at build time (`scripts/prepare-vendor.sh`). That is why the
build takes a little longer on the first chunk and why the vendor tree is part
of the build checkpoint.

## Checksums

```bash
sha256sum -c SHA256SUMS
```
