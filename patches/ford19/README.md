# ford19 forward-compat patches

Initial LineageOS 19.1 (Android 12L) bring-up patches for ford/mustang
(MT8127, kernel 3.10, 32-bit). They live in this repo because the
19.1 source trees (system/bpf, system/netd, system/core,
vendor/lineage) are synced by the build, not vendored here.
`scripts/apply-patches.sh` resolves patch dirs first under the synced
source root (existing ford18 device-tree layout) and then under this
workspace, so `targets/ford19.json` can reference `patches/ford19/...`.

| Dir | Target repo | Purpose |
| --- | --- | --- |
| `system_bpf/` | `system/bpf` | bpfloader tolerates missing bpffs, sets `bpf.progs_loaded=1`, no 20s sleep/fail |
| `system_netd/` | `system/netd` | TrafficController `initMaps`/`initPrograms` failure = legacy no-eBPF mode, netd stays up for Connectivity |
| `system_core/` | `system/core` | init keeps SELinux permissive during bring-up |
| `vendor_lineage/` | `vendor/lineage` | keep 32-bit arm, fail early on arm64 |

Notes / risks:

- Contexts were taken from lineage-19.1 / android12L-release sources;
  if a synced tree drifts, `git am` / `git apply --3way` will fail
  loudly in `apply-patches.sh` instead of silently skipping.
- Inherited ford18 device-tree patches in `targets/ford19.json` still
  apply first; these ford19 patches apply after them.
- Permissive SELinux and no-eBPF are bring-up compromises, not a
  release posture. No flashing is implied by a green build.
