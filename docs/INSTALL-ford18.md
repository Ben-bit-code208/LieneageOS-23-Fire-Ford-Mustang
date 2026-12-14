# Install — ford LineageOS 18.1 (unofficial port)

> **Disclaimer:** Unofficial project, not affiliated with Amazon, MediaTek or
> LineageOS. Flashing can brick your device — use at your own risk, without
> any warranty. See [LICENSE](../LICENSE).

This is the Yanny57 LineageOS 18.1 (Android 11) port for the Fire 7 2015
(`ford`, MT8127), kernel 3.10.108 with backports, SELinux permissive.

## Repartitioning required

`ford` has no vendor partition from the factory. Before flashing this ROM
the partition layout must change (system 2048 MiB, vendor 256 MiB,
cache 128 MiB). This **erases system, cache, data and internal storage**.
The author tested only on an 8 GB prototype; the 16 GB path is untested.

Never write `boot.img` via dd/fastboot — always flash ZIPs in TWRP so the
unlocked-bootloader header is applied.

## Steps (summary)

The release ships both repartition ZIPs next to the ROM ZIP (date = build date,
`YYYYMMDD`); all of them are listed in `SHA256SUMS` — verify before flashing:

- `ford-repartition-treble-YYYYMMDD.zip` — creates the Treble layout
  (system 2048 MiB, vendor 256 MiB, cache 128 MiB). **This is the one to flash
  before this ROM.**
- `ford-repartition-stock-YYYYMMDD.zip` — restores the stock layout. **Do not
  flash this before or with this ROM**; keep it only to return to a
  stock-layout ROM (it also erases system, cache, data and internal storage).

1. Back up everything; also download `ford-repartition-stock-YYYYMMDD.zip`
   and keep it ready as the way back to the stock layout.
2. In TWRP, flash `ford-repartition-treble-YYYYMMDD.zip`, then reboot to
   recovery so TWRP sees the new partition layout. Do not reboot to system yet.
3. Flash the ROM ZIP (`lineage-*.zip`, and optionally Android 11 ARM GApps).
4. Wipe Dalvik/cache, reboot. First boot takes several minutes.
