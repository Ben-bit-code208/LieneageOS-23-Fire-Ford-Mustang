# Build plan: LineageOS for Amazon Fire 7 (`ford` and `mustang`)

Status: **plan + pipeline implemented, first build not yet completed.**

Everything in the "Measured" sections below comes from workflow runs in this
repository. Nothing here is copied from documentation without being marked as
such, and no build result is claimed that has not actually happened.

---

## 1. Which LineageOS version is technically possible

The repository is named `...-23-...`, but LineageOS 23 (Android 16) is not
reachable for either tablet today. This is the evidence:

| Device | SoC | Kernel | 64-bit | Newest public device tree | Realistic target |
|---|---|---|---|---|---|
| `ford` (Fire 7, 5th gen, 2015) | MT8127 | 3.10 | no | `cm14-mt8127/*` @ `cm-14.1` (last push 2022-2023) | **LineageOS 14.1** (Android 7.1.2) |
| `mustang` (Fire 7, 9th gen, 2019) | MT8163 | 4.9.117 | yes (arm64 + arm) | `GuestyMC/android_device_amazon_mustang` @ `main` (2026-08) | **LineageOS 18.1** (Android 11) |

Why not 23/24:

* LineageOS 19 (Android 12) and newer replaced `iptables` with eBPF in AOSP.
  The official LineageOS release post states that "only devices with Linux
  kernel 4.9 or newer have the needed capabilities to make use of eBPF" and
  that kernel 3.18 and older is "the end of the road"
  ([Changelog 26, 2022-04-26](https://lineageos.org/Changelog-26/)).
  `ford` runs kernel 3.10 and is 32-bit only, so it is below that floor by
  four minor versions and by architecture. No `ford` tree newer than 14.1
  exists, and no 4.9+ kernel for MT8127 exists.
* `mustang` meets the kernel floor (4.9.117), but the only public port is
  18.1. Its sibling board `karnak` (same MT8163, Fire HD 8 2018) does have
  trees up to `lineage-22.2`, so a later port is *possible work* — it does not
  exist for `mustang`, and guessing one into a "23" pipeline would be
  fabrication.
* Porting either tablet to Android 16 would mean a new HAL stack, Treble
  conversion and a new kernel. That is a multi-month bring-up project, not a
  CI problem.

Decision: the pipeline builds 14.1 (`ford`) and 18.1 (`mustang`) and the
release notes say so. The repository name is kept for continuity.

---

## 2. Verified platform limits

Measured on `ubuntu-24.04`, runner image `20261129.29.1`
(runs [48609146148](https://github.com/Ben-bit-code208/LieneageOS-23-Fire-Ford-Mustang/actions/runs/48609146148),
[48612355928](https://github.com/Ben-bit-code208/LieneageOS-23-Fire-Ford-Mustang/actions/runs/48612355928)):

| Resource | GitHub documentation | Measured on this repo |
|---|---|---|
| CPU / RAM | 4 vCPU, 16 GB | 4 vCPU, 15 GiB RAM, 3 GiB swap |
| Disk | "14 GB SSD" | **145 GB** root filesystem, 88 GB free at job start, 57 GB used by the image |
| Reclaimable | – | **30.5 GB** (`/usr/local/lib/android` 12G, `/usr/share/dotnet` 6.3G, `/opt/hostedtoolcache` 5.5G, `/.ghcup` 3.7G, `/usr/lib/jvm` 1.5G, …) |
| Disk write | – | 400 MB/s |
| Artifact upload | – | **~70 MB/s** (1 GiB in ~15 s) |
| Artifact download | – | **~31 MB/s** (6.1 GiB in 202 s) |
| Job timeout | 6 h | enforced by the workflow (350 min) |
| Artifact quota | 500 MB on Free | **not enforced for this public repo**: 6 GiB uploaded as 6 artifacts, API reports 7.5 GB active |
| Release assets | 1000 files, <2 GiB/file, unlimited total | same policy used for ROM delivery |

Consequence: the documented 14 GB disk would have made any Android build
impossible. The real 145 GB minus pruning is what makes this feasible, and it
is why the pipeline prunes first.

Source footprint, measured by actually running `repo init`/`repo sync` in the
runner (run [48610247960](https://github.com/Ben-bit-code208/LieneageOS-23-Fire-Ford-Mustang/actions/runs/48610247960)):

| Branch | Total | `.repo` | working tree | files | sync time |
|---|---|---|---|---|---|
| `cm-14.1` | 30 GB | 9.1 GB | 21 GB | 525,540 | 4m11s |
| `lineage-18.1` | 78 GB | 20 GB | 59 GB | 842,309 | 7m57s |

Both branches are synced with `repo init --depth=1`. The first real ford run
(48620048485) used a full-history sync and was still cloning after 10 minutes,
so it was cancelled: the measured 30 GB figure only holds for `--depth=1`, while
a full clone of every AOSP 7.1 project plus LineageOS 14.1 history does not fit
the 145 GB volume. Depth 1 still gives every project one commit, which is all
the build scripts read (`git log -1`, `git describe` fall back to the commit).

Those numbers are for the **upstream** manifest only. The device projects are
deliberately *not* added to it, because they are pinned to commit SHAs and
`repo` cannot shallow-fetch a SHA: it fetches the full history of the fork.
Measured fork sizes (GitHub API `size`, 2026-12):

| Repository | History | Needed snapshot |
|---|---|---|
| `cm14-mt8127/kernel_amazon_mt8127-common` | 669 GB | 144 MB pack + 659 MB tree, **30 s** |
| `GuestyMC/android_kernel_amazon_mustang` | 169 GB | one snapshot |
| `mt8163/android_vendor_amazon_mt8163` | 64 GB | 2.7 MB tree, 317 files |
| `cm14-mt8127/device_amazon_mt8127-common` | 27 GB | one snapshot |
| `cm14-mt8127/vendor_amazon_mt8127-common` | 16 GB | one snapshot |

So `scripts/fetch-projects.sh` fetches each pinned project with
`git fetch --depth 1 origin <sha>` into its final path. The trade-off is
explicit: those directories are plain git checkouts without `repo` bookkeeping,
and every chunk re-fetches them instead of updating them incrementally.

---

## 3. Checkpoint storage

A full build does not fit into one job, so state has to survive between jobs.

* A checkpoint is one `zstd -5 --long=27` tar stream of `out/` (plus the
  target's `state_extra`, e.g. the generated `vendor/amazon` for `mustang`),
  split into 1900 MiB parts named `out-<device>-part-01…12`, each uploaded as
  its own artifact with `compression-level: 0` (the stream is already
  compressed) and retention **1 day**.
* 12 parts = 22.3 GB compressed. A 14.1 `out/` is ~10–15 GB raw, an 18.1
  `out/` (arm64+arm) 30–45 GB; at ~2.5:1 that needs 4–18 GB.
* `scripts/state.sh` refuses to write more than 12 parts, because the workflow
  only has 12 upload steps: a silently truncated checkpoint would corrupt the
  next chunk, a loud failure only costs one chunk.
* Uploads use `overwrite: true`, so chunk *N+1* replaces chunk *N*'s parts
  instead of accumulating storage.
* The `cleanup` job deletes the parts **only when a ROM was produced**. After a
  failure they are kept so the build can be inspected, and expire on their own
  after a day.
* Releases are used only for the final ROM, never as a cache. Cache storage is
  limited to 10 GB per repository and is not used, because it cannot hold a
  build tree and its eviction rules are not deterministic.

---

## 4. Why restoring `out/` is correct (not just plausible)

The checkpoint is a `tar` stream (permissions, symlinks, ownership, mtimes),
not a zip, because Soong/Ninja care about all of those.

What has to stay identical for incremental continuation to be valid:

| Requirement | How it is guaranteed |
|---|---|
| Absolute paths embedded in `build.ninja`, `.ninja_log`, depfiles | source tree is always `/home/runner/android`, mounted at the same path inside the container |
| Toolchain identity | build runs in a pinned container image (`ubuntu:18.04` / `ubuntu:20.04`), never on the moving runner image |
| Source revisions | every device/project revision is a pinned commit SHA; a preflight job re-resolves each SHA from the GitHub API before the build starts |
| File mtimes | `tar` preserves them; after each fresh `repo sync` every source file is reset to `@1600000000`, so restored objects are always newer than their inputs and Ninja does not rebuild the world |
| Permissions / symlinks | `tar` restores them; `out/` is chown'ed back to the runner user afterwards |
| Consistency after a hard stop | the build is killed with `SIGINT` (`timeout -s INT`) so Ninja stops after the current edge instead of leaving truncated objects |

Known limits of this approach, stated openly:

* If the container image, the runner architecture or the source revision
  changes between chunks, the incremental state is stale. The pipeline pins all
  three, so this only happens when someone edits the repo on purpose.
* A checkpoint is not a substitue for a clean build: the final ROM is produced
  by the same Ninja graph that a from-scratch build would use, but the very
  first successful ROM should still be cross-checked against a clean build when
  one becomes affordable.

---

## 5. Pipeline

```
preflight ──► chunk-1 ──► chunk-2 ──► chunk-3 ──► chunk-4 ──► publish ──► cleanup
              (≤5h45)     (only if not built)                 (release)
```

Per chunk (`.github/workflows/_chunk.yml`):

1. verify every pinned SHA still resolves (fails the job instead of inventing sources)
2. prune the runner image (~30.5 GB)
3. `repo init` + `repo sync` upstream only (4–8 min, 30–78 GB)
4. fetch the pinned device projects with `git fetch --depth 1` (seconds to a
   minute; never their history)
5. apply the device tree's own patches (`frameworks/av` for `ford`: MediaTek
   colour format, camera support, microphone fix; verified to apply cleanly to
   the current `cm-14.1` tip, commit `9988512`)
6. make `lunch lineage_ford-userdebug` resolvable: the pinned `ford` tree's
   `AndroidProducts.mk` lists only `full_ford.mk`, so a `lineage_ford.mk`
   wrapper is generated and registered (the alternative would be editing a
   pinned upstream repository)
7. reset source mtimes to a fixed epoch (after patching, so patched files are
   not newer than the restored objects)
8. restore `out/` from the `out-<device>-part-*` artifacts if they exist
9. generate `vendor/amazon/mustang` from the device dump (mustang only)
10. run `mka bacon` under a wall-clock budget inside the container
11. if a flashable zip exists → upload it as `rom-<device>`
    else → zstd-tar `out/` (+`vendor/amazon`) and upload `out-<device>-part-NN`

Budget arithmetic: `chunk_minutes` is per-device data in `targets/<device>.json`
(260 min), so 4 chunks give ~17.3 h of compile time; the job itself is capped
at 350 min so the snapshot and upload still fit inside GitHub's 6 h job limit.

Measured overhead per chunk (run 48621548494, `ford`, real steps, not estimates):

| Step | Duration |
|---|---|
| checkout + preflight verification | 3 s |
| prune runner image (incl. apt for zstd) | 2m05s |
| `repo init` + depth-1 sync of cm-14.1 | 4m43s |
| depth-1 fetch of the 5 pinned projects (incl. the 669 GB kernel fork) | **31 s** |
| product wrapper, mtime normalisation, checkpoint lookup | 5 s |
| compile budget | 260 min |

So a chunk spends ~7.5 min on setup and ~260 min compiling, which is why the
job timeout is 350 min rather than 300.

---

## 6. Source verification

Resolved with the GitHub API and re-checked by `scripts/verify-targets.sh`,
which reads the same `shallow_projects` array in `targets/<device>.json` that
`scripts/fetch-projects.sh` checks out, so pins cannot drift between the two:

### `ford` — LineageOS 14.1

| Path | Repository | Revision |
|---|---|---|
| `device/amazon/ford` | `cm14-mt8127/device_amazon_ford` | `191e6b47a0bb2371fbe063df3a69c0926f1f28ed` |
| `device/amazon/mt8127-common` | `cm14-mt8127/device_amazon_mt8127-common` | `dbc1218b1ebd189d07123c2ac19676c25db9ab8d` |
| `kernel/amazon/mt8127-common` | `cm14-mt8127/kernel_amazon_mt8127-common` | `4045305775d6bbbfaf45fd4f33109937a1eb4057` |
| `vendor/amazon/ford` | `cm14-mt8127/vendor_amazon_ford` | `80afcfc1dd7a68e503762e7e9d21dc6a9cc106c6` |
| `vendor/amazon/mt8127-common` | `cm14-mt8127/vendor_amazon_mt8127-common` | `b0fb3e39a564f3d51a395103184fa9cbccfa7675` |

Blob coverage: the two `proprietary-files.txt` files list 212 required entries
(16 in `ford`, 196 in `mt8127-common`; three MediaTek OMX libraries are listed
twice inside the common file, so there are 209 distinct paths). All of them
exist as real files in the two pinned vendor repositories, and an audit that
resolves every `PRODUCT_COPY_FILES` source and every `LOCAL_SRC_FILES` module
against those trees finds **no dangling references** - the failure mode that
had to be pruned for `mustang` does not exist here.

One caveat that is not a build problem: three Widevine blobs
(`vendor/lib/libwvdrm_L3.so`, `vendor/lib/libWVStreamControlAPI_L3.so`,
`vendor/lib/mediadrm/libwvdrmengine.so`) carry `|sha1` pins in
`proprietary-files.txt` that the committed files do **not** match. Nothing
verifies those hashes at build time (they are only checked by
`extract-files.sh`, which this target does not run), and the files are copied
verbatim, so the build is unaffected - but the committed blobs are not the ones
the device tree was written against, which makes DRM playback a runtime unknown
listed in `INSTALL-ford.md`.

### `mustang` — LineageOS 18.1

| Path | Repository | Revision |
|---|---|---|
| `device/amazon/mustang` | `GuestyMC/android_device_amazon_mustang` | `5d7c567267a8cb6fd53c7ff752c4042c3c3364e7` |
| `kernel/amazon/mustang` | `GuestyMC/android_kernel_amazon_mustang` | `588ffa0eb7044c53e5c7d2834a3e788a257470d5` |
| `vendor/amazon/mt8163` | `mt8163/android_vendor_amazon_mt8163` | `f73011017a54068b28ecfb1fd00177c398a4edc6` |
| `tools/extract-utils` | `LineageOS/android_tools_extract-utils` | `18705c3129dbbf266131408faa4522aafa1ecab7` |
| dump (input for blobs) | `testandroidtests/amazon_mustang_dump` | `4a4947995fedbcf8145efe103349e87008756e84` |

Blob coverage — this is the important finding:

* `device/amazon/mustang/proprietary-files.txt` lists **419 required blobs**.
* `kazunari03/android_vendor_amazon_mustang` (208 files) plus
  `mt8163/android_vendor_amazon_mt8163` (317 files) together satisfy only
  **130 of 419**. Building against them cannot work.
* The dump was actually run through the device tree's own `extract-files.sh`
  (same pinned revisions, patchelf 0.18): it produced **416 files** plus
  `Android.mk`, `Android.bp`, `BoardConfigVendor.mk` and a 56 KB
  `mustang-vendor.mk`. Of the **420 spec entries** (419 required, one marked
  removed) exactly **4 are absent from the dump**:

  | Missing path | Effect |
  |---|---|
  | `vendor/bin/wlan_assistant` | MediaTek WiFi power-save helper; `wpa_supplicant` still provides WiFi, this only removes the OEM helper |
  | `vendor/etc/init/wlan_assistant.rc` | init script for the same helper |
  | `vendor/etc/audio-algorithms/coefs_FilterBank_160.cfg` | one of 11 audio coefficient presets; the other 10 are present |
  | `vendor/lib/libsuspend.so` | the dump only has `system/system/lib/libsuspend.so`; AOSP 11 builds `libsuspend` from source |

  None of the four is a build-time dependency: the extractor simply omits
  them, so nothing references a missing file. Their runtime effect is a
  documented risk (`docs/INSTALL-mustang.md`), not a build blocker.

Therefore `scripts/prepare-vendor.sh` runs the device tree's own
`extract-files.sh` against the dump and generates `vendor/amazon/mustang` at
build time. The generated tree is part of the checkpoint, so this cost is paid
once per run.

`vendor/amazon/mt8163` supplies the MediaTek HAL modules that `device.mk`
requires and that the mustang device tree does not provide. Verified by reading
the makefiles at the pinned commit (`TARGET_BOARD_PLATFORM := mt8163` in the
device's `BoardConfig.mk`, so the `$(TARGET_BOARD_PLATFORM)` forms expand to the
required names):

| Module required by `device.mk` | Defined as | File |
|---|---|---|
| `lights.mt8163` | `lights.mt8163` | `proprietary/hardware/liblights/Android.mk` |
| `android.hardware.light@2.0-impl-mediatek` | same | `proprietary/hardware/liblights/2.0/default/Android.mk` |
| `memtrack.mt8163` | `memtrack.$(TARGET_BOARD_PLATFORM)` | `proprietary/hardware/memtrack/Android.mk` |
| `sensors.mt8163` | `sensors.$(TARGET_BOARD_PLATFORM)` | `proprietary/hardware/sensor/Android.mk` |
| `power.mt8163` | `power.mt8163` | `proprietary/hardware/power/Android.bp` |
| `thermal.mt8163` | `thermal.mt8163` | `proprietary/hardware/thermal/Android.bp` |
| `thermal_manager` | same | `proprietary/external/thermal_manager/Android.bp` |
| `audio.r_submix.mt8163` | `audio.r_submix.$(TARGET_BOARD_PLATFORM)` | `proprietary/hardware/audio_remote_submix/Android.mk` |
| `android.hardware.bluetooth@1.0-impl-mediatek` | same | `proprietary/hardware/interfaces/bluetooth/Android.bp` |

The vendor tree also ships `mt8163-vendor.mk`, which `device.mk` `include`s
unconditionally, and `BoardConfigVendor.mk`.

---

## 7. Risks and kill criteria

| Risk | Impact | Mitigation / kill criterion |
|---|---|---|
| `ford`: Jack server (cm-14.1 compiles with Jack) fails in the container | build stops early | openjdk-8 >= 8u292 disables TLS 1.0/1.1, which Jack 4.8.ALPHA still needs; the Dockerfile re-enables them and `run-build.sh` probes `server-stat` before `mka`, so a broken handshake fails in seconds instead of at 41% |
| `ford`: host tools of AOSP 7.1 do not compile with the Ubuntu 20.04 host gcc | build stops in `out/host` | the failing module is named in the log; fix in the pinned Dockerfile, not in the source tree |
| either: `out/` grows past the 12-part checkpoint limit (22.8 GiB compressed) | checkpoint refused | `state.sh` fails loudly instead of truncating; raise the part count or prune `out/target/product/*/obj/KERNEL_OBJ` |
| `mustang`: `out/` (arm64+arm) does not fit next to the 59 GB tree | disk full ("No space left on device") | `prune_repo: true` removes `.repo` after sync (frees 20 GB); checkpoints live in the same volume but are deleted right after restore |
| `mustang`: dump extraction misses a required blob | build error naming the file | add the file from the vendor repo / mark it optional with a documented reason |
| `mustang`: known hardware bug (microphone, battery-lifetime service) | ROM builds but feature is broken | documented in `docs/INSTALL-mustang.md`; not a build failure |
| GitHub ToS: artifacts used as storage | account risk | checkpoints have 1-day retention, are removed by `cleanup` when a ROM exists, and never host the ROM itself (that is a release) |

Kill criteria: if a target has not produced a flashable zip after 4 chunks, the
chain stops, the checkpoint is kept for inspection and nothing is published.

### Things that already broke once

| Symptom | Cause | Fix |
|---|---|---|
| run 48616835216 failed in 62 s, `chunk-1` never started ("Unexpected value '260' / evaluate reusable workflow inputs") | a `number` input was passed as `${{ inputs.chunk_minutes \|\| 260 }}` from the dispatch form | the input was removed; the budget is read from `targets/<device>.json` |
| run 48617397617 sat in "Sync LineageOS source" for 10+ min after the checkout already covered 500k files, and had to be cancelled | the pinned projects were added as a `repo` local manifest; `repo` cannot shallow-fetch a SHA, so it started downloading the 669 GB/169 GB fork histories | the local manifests were replaced by `shallow_projects` + `git fetch --depth 1 <sha>` (`scripts/fetch-projects.sh`) |
| run 48620048485 was still cloning after 10 min (measured depth-1 sync: 4m11s) | `ford` was configured with `shallow: false`, which downloads full AOSP 7.1 histories | both targets now use `repo init --depth=1`, and `sync-source.sh` refuses to continue below 35 GB free instead of failing mid-build |
| run 48621548494 failed in the build step with `/bin/bash: /.ci/run-build.sh: No such file or directory` (rc=127) | `docker run` does not forward the host environment, so `$WORKSPACE` was empty inside the container | the workspace path is passed with `-e WORKSPACE=...`, the entry point is checked before `timeout` runs, and a missing file now exits 2 with an explicit message |
| after that failure the snapshot step was skipped and the job reported "refusing to snapshot an incomplete tree" | GitHub applies an implicit `success()` to `if:` conditions that contain no status function, so every `if: steps.rom.outputs.built != 'true'` step was skipped once an earlier step failed | all snapshot/upload/fail steps use `!cancelled() && ...`, and `state.sh save` treats a missing `out/` as "nothing to checkpoint" instead of a second error |
| run 48846583089: `chunk-1` built for 49 min, reached 41%, then died at `Ensure Jack server is installed and started` with `SSL error when connecting to the Jack server` (job `150200686505`; `mka` exit 2) | cm-14.1 defaults to `ANDROID_COMPILE_WITH_JACK := true`; openjdk-8 8u292+ disables TLS 1.0/1.1 in `jdk.tls.disabledAlgorithms`, and Jack 4.8.ALPHA only serves TLS 1.0/1.1 | `.ci/Dockerfile.ford` removes `TLSv1, TLSv1.1` from that property (verified against the real focal 8u442 `java.security`) and fails the image build if the property layout changes; `run-build.sh` now probes `server-stat` and dumps the Jack log before starting `mka` |
| same run: checkpoint artifacts were named literally `out-$DEVICE-part-01`, so `artifact-exists.sh` (which asks for `out-ford-part-`) would have reported "no checkpoint" and `chunk-2` would have rebuilt from zero | `with:` values are not shell-expanded; `$DEVICE` only expands inside `run:` blocks | every `name:`/`pattern:` in both workflows now uses `${{ inputs.device }}`; the ROM artifact had the same latent bug (`rom-$DEVICE`) and was fixed too |
| run 48959741540: the new Jack pre-check failed in 1 s with "Jack server installation not found" | `start-server` needs `install-server` first; the Makefile did that much later, and the old best-effort start hid the error | `run-build.sh` installs the server before starting and probing it; verified with a patched JDK: install 0, start 1 s, `server-stat` 0 |
| run 48960773798: at 34%, dexing `core-all` failed with `out/host/linux-x86/bin/jack: line 29: USER: unbound variable` | Docker does not set `USER`; the jack wrapper uses `set -o nounset` and `CLIENT_TMP_DIR=$TMPDIR/jack-$USER` | `run-build.sh` exports `USER` (and `LOGNAME`) inside the container before `mka` |

---

## 8. What is verified, and what is not

Verified by running it:

* runner hardware, disk, network, artifact upload/download behaviour
* LineageOS source checkout size and duration for both branches
* Docker availability, `ubuntu:18.04`/`20.04` apt reachability, JDK 8 +
  Python 2.7 availability
* every pinned repository/commit resolves
* blob coverage of all candidate vendor repositories (file-level comparison)
* every package named in both Dockerfiles exists in the Ubuntu 20.04 archive
  (checked against the `Packages.gz` indexes of `main`, `universe`,
  `restricted`, `multiverse` for amd64 and i386, not against a blog post)
* `patchelf`/`brotli` exist in the Ubuntu 24.04 archive on the runner, which
  `extract-files.sh` needs (its own copy lives in `prebuilts/extract-tools`,
  which is *not* part of the 18.1 manifest, so `scripts/prepare-vendor.sh`
  installs it)
* the dump layout (`vendor/...` at the top level) matches what
  `extract_utils.sh` looks for: it tries `$SRC/$file`, `$SRC/${file#/system}`
  and `$SRC/system/$file`, so the dump root can be used unchanged
* `mt8163/android_vendor_amazon_mt8163` really defines every HAL module that
  `device.mk` requires (table in §6)
* the `ford` vendor audit: all 212 spec entries exist, every
  `PRODUCT_COPY_FILES` source and `LOCAL_SRC_FILES` module resolves, no
  conflicting destinations (§6)
* the three `mt8127` `frameworks/av` patches apply cleanly to `cm-14.1`
  `frameworks/av` `9988512` (`git am`), and a second run detects them as
  already applied instead of failing
* the checkpoint round trip, locally: `state.sh save` → `restore` reproduces
  `out/` and `state_extra` byte-for-byte, a part that is not listed in
  `SHA256SUMS` is refused, and restored root-owned paths are handed back to the
  runner user
* the Jack TLS fix, with the same Jack 4.8.ALPHA jars on a JDK 8 that ships the
  8u292+ policy: stock `jdk.tls.disabledAlgorithms` → `server-stat` exits 255
  with `SSL error when connecting to the Jack server`; with `TLSv1, TLSv1.1`
  removed → `server-stat` exits 0. The Dockerfile's `perl` edit was also run
  against the real focal `openjdk-8-jre-headless` 8u442 package, not a copy
* a real compile: run 48846583089 got through sync, pinned fetch, patches,
  product generation, vendor generation and 49 min of `mka`, reaching
  41% (13,772/33,229 ninja edges) with the kernel and host tools building,
  before the Jack failure stopped it
* the whole pipeline definition passes `actionlint` and all shell code passes
  `shellcheck -S warning`

**Not yet verified:** that `mka bacon` completes for either device on this
runner, and therefore that the produced zip boots. Until a run finishes with a
`rom-<device>` artifact, this repository must not claim a working ROM.

---

## 9. Running it

```bash
gh workflow run build.yml -f device=ford      # 14.1
gh workflow run build.yml -f device=mustang   # 18.1
```

Artifacts per successful run: ROM zip, `boot.img`, `recovery.img`
(where the build produces one), `SHA256SUMS`, and the install notes. The
`publish` job attaches them to a GitHub release named
`<device>-<YYYYMMDD>-<run number>`.
