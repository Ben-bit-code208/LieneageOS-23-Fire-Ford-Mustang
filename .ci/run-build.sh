#!/bin/bash
# Runs INSIDE the build container. Invoked under `timeout -s INT` by
# scripts/build-in-container.sh, so a SIGINT here means "wrap up": Ninja stops
# after the current edge, gcc/clang delete their half-written outputs, and the
# tree stays consistent for the checkpoint.
set -o pipefail

cd "${ROOT:-/home/runner/android}" || exit 1
: "${LUNCH:?LUNCH must be set}"
: "${JOBS:?JOBS must be set}"
# AOSP/Soong read ALLOW_MISSING_DEPENDENCIES; the workflow passes it
# through the container environment.
export ALLOW_MISSING_DEPENDENCIES="${ALLOW_MISSING_DEPENDENCIES:-false}"
export LC_ALL=C
export USE_CCACHE=1; export CCACHE_DIR="${ROOT:-/home/runner/android}/.ccache"; export CCACHE_MAXSIZE=4G; mkdir -p "$CCACHE_DIR"; if command -v ccache >/dev/null; then ccache -M 4G; echo "ccache: $(command -v ccache) dir=$CCACHE_DIR"; ccache -s || true; else echo "::warning::ccache binary missing in container; restored ccache (266B in build 74) cannot be used"; fi; export CCACHE_EXEC=$(command -v ccache); export CCACHE_COMPRESS=1
# Docker does not set USER/LOGNAME, and prebuilts/sdk/tools/jack runs with
# `set -o nounset` and expands $USER ("USER: unbound variable", run
# 48960773798). Make the container look like a normal login shell for the
# build scripts that make spawns.
export USER="${USER:-root}"
export LOGNAME="${LOGNAME:-$USER}"

# The container is removed after the build, so anything that only lives in
# $HOME (above all the Jack server logs) would be lost. $LOG_DIR is inside
# the mounted workspace and is uploaded as part of the logs-* artifact.
LOG_DIR="${LOG_DIR:-/tmp/logs}"
mkdir -p "$LOG_DIR" 2>/dev/null || true
copy_container_logs() {
    if [ -d "$HOME/.jack-server/logs" ]; then
        mkdir -p "$LOG_DIR/jack-server-logs" 2>/dev/null || true
        cp -r "$HOME/.jack-server/logs/." "$LOG_DIR/jack-server-logs/" 2>/dev/null || true
        # This script runs as root in the container, Jack's outputs.txt is
        # mode 600, and the runner user uploads the logs artifact: one
        # unreadable file makes upload-artifact fail the whole zip
        # (EACCES on logs/jack-server-logs/outputs.txt, run 49013738842).
        chmod -R a+rX "$LOG_DIR/jack-server-logs" 2>/dev/null || true
    fi
}
trap copy_container_logs EXIT

echo "== container =="
# shellcheck disable=SC1091
. /etc/os-release && echo "$PRETTY_NAME"
echo "javac:  $(javac -version 2>&1)"
echo "python: $(python --version 2>&1)"
echo "make:   $(make --version | head -1)"
echo "gcc:    $(gcc --version | head -1)"
echo "target: $LUNCH   jobs: $JOBS   budget: ${BUDGET_SEC}s"
nproc
free -g | head -2

# shellcheck disable=SC1091
source build/envsetup.sh || exit 1
lunch "$LUNCH" || exit 1

# cm-14.1 compiles with Jack. It needs a fixed heap and a writable HOME
# (/root inside the container). start-server exits 0 even when the server is
# unreachable, so probe it the same way the build does (curl + client

# certificate) and fail now instead of ~40% into the build.
if [ -x prebuilts/sdk/tools/jack-admin ]; then
    export JACK_SERVER_VM_ARGUMENTS="-Dfile.encoding=UTF-8 -XX:+TieredCompilation -Xmx4g"
    export ANDROID_JACK_VM_ARGS="$JACK_SERVER_VM_ARGUMENTS"
    echo "== starting jack server =="
    tt=prebuilts/sdk/tools
    # start-server needs an installed server, and the original build only
    # installed it from the Makefile's setup-jack-server target (much later).
    # Mirror that install here so the health probe below is meaningful.
    if [ ! -d "$HOME/.jack-server" ]; then
        "$tt/jack-admin" install-server "$tt/jack-launcher.jar" \
            "$tt/jack-server-4.8.ALPHA.jar" 2>&1 | tail -3 || true
    fi
    "$tt/jack-admin" start-server 2>&1 | tail -5 || true
    if ! "$tt/jack-admin" server-stat >/dev/null 2>&1; then
        echo "::error::jack server is not reachable; see $HOME/.jack-server/logs"
        ls -la "$HOME/.jack-server" 2>/dev/null || true
        tail -50 "$HOME/.jack-server/logs/outputs.txt" 2>/dev/null || true
        exit 1
    fi
    echo "jack server: reachable"
fi

# Build #27: upstream removed cert f459871d.0 between chunks; drop stale
# ca-certificates intermediates so the resumed ninja graph is regenerated.
rm -rf out/soong/.intermediates/system/ca-certificates
# Build #28: same cert error; ninja graph itself stale
rm -f out/soong/build.ninja out/build*.ninja
if [ "${REPART_ONLY:-0}" = "1" ]; then echo "== repartition only (REPART_ONLY=1, skipping mka bacon) =="; else echo "== mka bacon =="; fi
df -h / | tail -1
# ford18 only: kernel build identity for uname -a / /proc/version
# (scripts/mkcompile_h reads KBUILD_BUILD_USER/HOST). Other targets
# keep the container defaults.
if [ "${DEVICE:-}" = "ford18" ]; then
    export KBUILD_BUILD_USER=Ben-bit-code208
    export KBUILD_BUILD_HOST=Github
fi
# Run #29: the runner disk filled during the build, the worker died and no
# checkpoint was saved. Watch free space and interrupt mka gracefully while
# there is still room for the compressed checkpoint snapshot (~10 GB).
(
    while sleep 60; do
        avail=$(df -BG --output=avail / | awk 'NR==2{gsub("G","",$1); print $1}')
        if [ -n "$avail" ] && [ "$avail" -lt 25 ]; then
            echo "::warning::only ${avail} GB free; interrupting build to snapshot checkpoint"
            kill -INT -$$ 2>/dev/null || kill -INT $$ 2>/dev/null || true
            break
        fi
    done
) &
WATCHDOG=$!
if [ "${REPART_ONLY:-0}" = "1" ]; then true; else mka bacon -j"$JOBS"; fi
rc=$?
kill "$WATCHDOG" 2>/dev/null || true
# ford18 only: build the repartition helper and pack the treble + stock-restore
# ZIPs (Yanny57 device_amazon_mt8127-common/repartition/mkzips.sh) into
# out/target/product/ford/, where collect-rom.sh picks them up for the release.
# Runs after a successful bacon, still inside this chunk's timeout budget: if
# it is cut off, rc != 0, the checkpoint is snapshotted and the next chunk
# re-runs bacon (incremental) plus this step, so resume keeps working.
if [ "$rc" -eq 0 ] && [ "${DEVICE:-}" = "ford18" ]; then
    echo "== ford18: m ford_repart + mkzips.sh =="
    rm -f out/target/product/ford/ford-repartition-*.zip
    m ford_repart -j"$JOBS" && device/amazon/mt8127-common/repartition/mkzips.sh
    rc=$?
    echo "ford18 repartition exit code: $rc"
    ls -lh out/target/product/ford/ford-repartition-*.zip || true
fi
echo "mka exit code: $rc"
exit "$rc"
