#!/usr/bin/env bash
# Build (or continue building) inside the pinned container image.
#
# The container sees exactly the same absolute paths as the host
# (-v $ROOT:$ROOT) so the restored out/ tree stays valid: Soong and Ninja bake
# absolute paths into build.ninja, .ninja_log and the depfiles.
#
# The build runs under `timeout -k 120s -s INT`, i.e. it is interrupted, not killed, so
# Ninja stops after the current edge and leaves a consistent tree to snapshot.
# A build failure is reported through GITHUB_OUTPUT instead of aborting this
# script, because the caller still has to snapshot the state.
source "$(dirname "$0")/lib.sh"

BUDGET_MIN="${1:-$(tgt .chunk_minutes)}"
BUDGET_SEC=$(( BUDGET_MIN * 60 ))
TAG=$(tgt .container_tag)
JOBS=$(tgt .jobs)
LUNCH=$(tgt .lunch)
DOCKERFILE="$WORKSPACE/$(tgt .container)"
BUILD_SCRIPT="$WORKSPACE/.ci/run-build.sh"
[[ -f "$BUILD_SCRIPT" ]] || die "missing build entry point: $BUILD_SCRIPT"

mkdir -p "$LOG_DIR"
log "building container image $TAG from ${DOCKERFILE#"$WORKSPACE"/}"
set +e
docker build -t "$TAG" -f "$DOCKERFILE" "$WORKSPACE/.ci" \
    > "$LOG_DIR/docker-build.log" 2>&1
docker_rc=$?
set -e
if [[ $docker_rc -ne 0 ]]; then
    tail -100 "$LOG_DIR/docker-build.log" >&2 || true
    echo "outcome=setup-failed" >> "${GITHUB_OUTPUT:-/dev/null}"
    echo "rc=$docker_rc" >> "${GITHUB_OUTPUT:-/dev/null}"
    die "container image build failed (rc=$docker_rc, full log: logs/docker-build.log)"
fi
tail -5 "$LOG_DIR/docker-build.log" || true

size=$(docker image inspect "$TAG" --format '{{.Size}}')
log "image size: $((size / 1024 / 1024)) MiB"

log "starting build: lunch=$LUNCH jobs=$JOBS budget=${BUDGET_MIN}min"
BUILD_START=$(date +%s)
set +e
# The container gets the workspace path explicitly: without -e the outer
# WORKSPACE is not visible inside it, which is exactly how run 48621548494
# turned the entry point into "/.ci/run-build.sh" and died with rc=127.
docker run --rm \
    -v "$ROOT:$ROOT" \
    -v "$WORKSPACE:$WORKSPACE" \
    -w "$ROOT" \
    --user 0:0 \
    -e "WORKSPACE=$WORKSPACE" \
    -e "BUILD_SCRIPT=$BUILD_SCRIPT" \
    -e "LUNCH=$LUNCH" \
    -e "DEVICE=$DEVICE" -e "REPART_ONLY=${REPART_ONLY:-0}" \
    -e "JOBS=$JOBS" \
    -e "ALLOW_MISSING_DEPENDENCIES=$(tgt .allow_missing_dependencies)" \
    -e "ROOT=$ROOT" \
    -e "BUDGET_SEC=$BUDGET_SEC" \
    -e "LOG_DIR=$LOG_DIR" \
    "$TAG" \
    /bin/bash -c '[ -f "$BUILD_SCRIPT" ] || { echo "entry point not mounted: $BUILD_SCRIPT"; exit 2; }; exec timeout -k 120 -s INT "$BUDGET_SEC" /bin/bash "$BUILD_SCRIPT"' \
    2>&1 | tee "$LOG_DIR/build.log"
rc=${PIPESTATUS[0]}
set -e

# Whatever happened, give the checked-out tree back to the runner user so the
# snapshot step can read it as root without changing ownership semantics.
# $LOG_DIR too: the container runs as root and copies e.g. the Jack server
# logs (mode 600) into it, and upload-artifact aborts the whole logs zip on
# the first file the runner user cannot read (run 49013738842).
sudo chown -R "$(id -u):$(id -g)" "$ROOT/out" "$LOG_DIR" 2>/dev/null || true
chmod -R a+rX "$LOG_DIR" 2>/dev/null || true

BUILD_ELAPSED=$(( $(date +%s) - BUILD_START ))
case "$rc" in
0)
    log "build finished cleanly"
    outcome=complete
    ;;
124|130)
    log "time budget reached (rc=$rc after ${BUILD_ELAPSED}s): snapshotting and continuing in the next chunk"
    outcome=timeout
    ;;
137)
    # SIGKILL before the budget expired is an OOM kill or a hard kill, not a
    # reached budget: continuing would repeat the same kill in every chunk.
    if (( BUILD_ELAPSED >= BUDGET_SEC )); then
        log "build killed at the time budget (rc=137 after ${BUILD_ELAPSED}s): snapshotting"
        outcome=timeout
    else
        warn "build was killed (rc=137 after ${BUILD_ELAPSED}s, budget ${BUDGET_SEC}s): likely OOM"
        outcome=failed
    fi
    ;;
*)
    warn "build failed with exit code $rc"
    outcome=failed
    ;;
esac

PRODUCT_OUT=$(tgt .product_out)
if [[ "$outcome" == complete && ! -d "$ROOT/out/target/product/$PRODUCT_OUT" ]]; then
    warn "the build reported success but produced no out/target/product/$PRODUCT_OUT"
    outcome=failed
fi

echo "outcome=$outcome" >> "${GITHUB_OUTPUT:-/dev/null}"
echo "rc=$rc" >> "${GITHUB_OUTPUT:-/dev/null}"
