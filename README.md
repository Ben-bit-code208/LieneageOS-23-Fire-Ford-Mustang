# LineageOS for Amazon Fire 7 — `ford` and `mustang`

Automated LineageOS build pipeline for the two Amazon Fire 7 tablets, running
entirely on free, standard GitHub-hosted Actions runners.

| Device | Model | SoC | Kernel | Target | Android |
|---|---|---|---|---|---|
| `ford` | Fire 7 (5th gen, 2015) | MT8127 | 3.10 | LineageOS 14.1 | 7.1.2 |
| `mustang` | Fire 7 (9th gen, 2019) | MT8163 | 4.9.117 | LineageOS 18.1 | 11 |

The repository name says "23". LineageOS 23 (Android 16) is not buildable for
either tablet: `ford` runs kernel 3.10 and is 32-bit only, below the kernel 4.9
floor LineageOS 19+ needs for eBPF, and no `mustang` device tree newer than
18.1 exists. The reasoning and the sources are in
[`docs/BUILD-PLAN.md`](docs/BUILD-PLAN.md) §1.

## Status

**Pipeline implemented and its environment verified. No build has finished
yet, so no flashable ROM is claimed.** See `docs/BUILD-PLAN.md` §8.

Verified so far (all from real workflow runs in this repository):

* GitHub-hosted runner has 4 vCPU, 15 GiB RAM, **145 GB disk** (not the
  documented 14 GB), ~70 MB/s artifact upload, ~31 MB/s download
* 30.5 GB of the runner image can be reclaimed before the build
* LineageOS 14.1 checkout: 30 GB / 4m11s; LineageOS 18.1: 78 GB / 7m57s
* Legacy toolchain (JDK 8 + Python 2.7) available through Docker
* Every pinned device/kernel/vendor commit resolves
* `mustang` vendor blobs can be produced from the public FireOS dump
  (419 of 420 required files present)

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

Install instructions: [`docs/INSTALL-ford.md`](docs/INSTALL-ford.md),
[`docs/INSTALL-mustang.md`](docs/INSTALL-mustang.md).

## Repository layout

```
.github/workflows/build.yml     entry point (preflight, 4 chunks, publish, cleanup)
.github/workflows/_chunk.yml    reusable single-chunk build
.ci/Dockerfile.ford             Ubuntu 18.04: JDK 8, Python 2, make 4.1
.ci/Dockerfile.mustang          Ubuntu 20.04: AOSP 11 build deps
.ci/run-build.sh                in-container build entry point
scripts/                        prune, sync, mtime, checkpoint, build, package
targets/<device>.json           per-device configuration
targets/local_manifests/        pinned device/kernel/vendor projects
docs/probes/                    the one-off measurement workflows (archive)
```
