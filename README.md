# LineageOS for Amazon Fire 7 — `ford` and `mustang`

Automated LineageOS build pipeline for the two Amazon Fire 7 tablets, running
entirely on free, standard GitHub-hosted Actions runners.

> **Disclaimer:** Unofficial project, not affiliated with Amazon, MediaTek or
> LineageOS. Flashing firmware can brick your device — use at your own risk,
> without any warranty. Proprietary Amazon/MediaTek blobs and HALs are not
> distributed here; the Linux kernel is GPL-2.0. See [LICENSE](LICENSE).

| Device | Model | SoC | Kernel | Target | Android |
|---|---|---|---|---|---|
| `ford` | Fire 7 (5th gen, 2015) | MT8127 | 3.10 | LineageOS 14.1 (boots; 18.1 next) | 7.1.2 |
| `mustang` | Fire 7 (9th gen, 2019) | MT8163 | 4.9.117 | LineageOS 18.1 (19.1 next) | 11 |

The repository name says "23": LineageOS 23 (Android 16) is the long-term
experiment goal for both tablets, approached in stages. For `ford`, an
unofficial LineageOS 18.1 port (Android 11, kernel 3.10.108 with backports,
repartitioning for a vendor partition) exists since November 2026 and is the
next target. For `mustang`, no device tree newer than 18.1 exists yet, but the
sister device `karnak` (same MT8163) has branches up to lineage-22.2/23.2;
the next target is 19.1, which first needs kernel eBPF enabled.

## Status

**`ford` LineageOS 14.1 ROM built (run #11) and confirmed booting to the
setup screen on a real device (2026-12-13). `mustang` is not yet built.**
See `docs/BUILD-PLAN.md` §8 for the full verification log.

Verified so far (all from real workflow runs in this repository):

* GitHub-hosted runner has 4 vCPU, 16 GiB RAM, **145 GB disk** (not the
  documented 14 GB), ~70 MB/s artifact upload, ~31 MB/s download
* 30.5 GB of the runner image can be reclaimed before the build
* LineageOS 14.1 checkout: 30 GB / 4m11s; LineageOS 18.1: 78 GB / 7m57s
* pinned device projects fetched in **31 s** even though their fork histories
  are 669 GB / 169 GB / 64 GB, because they are fetched with `--depth 1 <sha>`
* Legacy toolchain (JDK 8 + Python 2.7) builds and runs inside the pinned
  `ubuntu:20.04` container
* Every pinned device/kernel/vendor commit resolves
* `mustang` vendor blobs can be produced from the public FireOS dump: 416 files
  extracted, 4 of 420 spec entries are genuinely unavailable and are pruned with
  a recorded reason
* the mt8127 `frameworks/av` patches apply cleanly to the current `cm-14.1` tip

Runs so far (kept for traceability):

| Run | Result | Cause |
|---|---|---|
| 48616835216 | failed in 62 s | reusable-workflow `number` input rejected by GitHub |
| 48617397617 | cancelled | `repo` was asked to fetch SHA-pinned forks and started downloading 669 GB of history |
| 48620048485 | cancelled | `ford` was configured for full-history sync; depth-1 sync is the measured configuration |
| 48621548494 | failed in build step | container never received `$WORKSPACE`, so the entry point resolved to `/.ci/run-build.sh` (rc=127) |
| 49012183169 | failed | run #9, pre-review-fix stand |
| 49013738842 | failed | run #10: WebView APK was a Git LFS pointer, SignApk ZipException; log artifacts missing (unreadable Jack logs) |
| 49038532962 | **success** | run #11: ford LineageOS 14.1 ROM built, flashed and confirmed booting to setup on a real 16 GB device (2026-12-13) |
| 49098098489 | failed | run #12: ford18 preflight could not verify the GCC 4.8 googlesource pin |
| 49099419278 | failed | run #13: same googlesource preflight check; verification now uses git fetch |
| 49100090422 | failed | run #14: ford18 chunk-1, apply-patches saw frameworks/av dirty in pruned tree 
| 49102346937 | failed | run #15: ensure-product used device name ford18 instead of product_out ford |
| 49104633163 | failed | run #16: signing keys inherited twice, duplicate PRODUCT_DEFAULT_DEV_CERTIFICATE |
| 49107063109 | failed | run #17: missing platform key in lineage-priv key set |
| 49110122360 | failed | run #18: missing testkey in lineage-priv key set |
| 49113108700 | failed | run #20: pk8 in PEM instead of DER, SignApk parse error at 81% |
| 49131077099 | failed | run #26: updater URI exceeds 91 bytes in vendor.prop |
| 49139410369 | failed | run #27: upstream removed cert f459871d.0 between chunks; stale ca-certificates intermediates left the resumed ninja graph referencing it |
| 49142817609 | failed | run #28: same cert error; ninja graph itself stale, now also rm -f out/soong/build.ninja out/build*.ninja before mka |
| 49145328454 | failed | run #29: runner disk full at 82% of resumed build, worker died, no checkpoint; now prune more toolchains/docker/darwin prebuilts and disk watchdog interrupts mka at <12 GB free to snapshot |
 |49154632317 | failed | run #30: reclaim rm of read-only /snap mounts died, exit 1, no build/checkpoint; prune rm now tolerant |
| 49156996146 | cancelled | run #31: cancelled by mistake on stale step view, no checkpoint lost; replaced by run #32 |
| 49158773679 | success | run #32: ford18 ROM built and published, release ford18-20261213-32, signed with release key, OTA JSON updated |

## How it works

A full Android build does not fit in the 6-hour job limit, so the build is
chunked:

1. `preflight` re-resolves every pinned commit SHA.
2. Each `chunk-N` job prunes the runner, syncs the pinned source, restores
   `out/` from the previous chunk's artifact, builds with a 280-minute budget,
   and either uploads the ROM or checkpoints `out/` again.
3. `publish` verifies checksums and attaches the ROM, `boot.img`, recovery
   image and install notes to a GitHub release.
4. `cleanup` deletes the checkpoints.

See [`docs/BUILD-PLAN.md`](docs/BUILD-PLAN.md) for the measured numbers, the
incremental-build argument (mtime normalisation, absolute paths, pinned
container) and the known risks.

## Usage

```bash
gh workflow run build.yml -f device=ford
gh workflow run build.yml -f device=mustang
```

Outputs land in the run's artifacts and in a release tagged
`<device>-<YYYYMMDD>-<run number>`.

Every job also uploads its logs as an artifact, even when it fails:
`logs-preflight-<device>-attempt-<n>`, `logs-<device>-chunk-<n>-attempt-<n>`
(plus an `-after-build` copy taken before the checkpoint upload, so a
snapshot timeout cannot lose the build log) and
`logs-publish-<device>-attempt-<n>`. A chunk log bundle contains one log per
step, the full container build log (`build.log`), the Docker image build log,
the vendor extraction log, Jack server logs and a `diagnostics/` folder with
disk/memory state, known Android/Soong/Ninja logs and the last error lines of
the build. Log artifacts are kept for 14 days.

Install instructions: [`docs/INSTALL-ford.md`](docs/INSTALL-ford.md),
[`docs/INSTALL-mustang.md`](docs/INSTALL-mustang.md).

## Repository layout

```
.github/workflows/build.yml     entry point (preflight, 4 chunks, publish, cleanup)
.github/workflows/_chunk.yml    reusable single-chunk build
.ci/Dockerfile.ford             Ubuntu 20.04: JDK 8, Python 2, make 4.2
.ci/Dockerfile.mustang          Ubuntu 20.04: AOSP 11 build deps
.ci/run-build.sh                in-container build entry point
scripts/                        prune, sync, fetch, mtime, checkpoint, build, package
targets/<device>.json           per-device config + pinned device projects
docs/probes/                    the one-off measurement workflows (archive)
```
