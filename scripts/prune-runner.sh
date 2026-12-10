#!/usr/bin/env bash
# Reclaim disk space that the GitHub-hosted runner image spends on toolchains
# this build does not use. Measured on ubuntu-24.04 (run 48612355928):
#   /usr/local/lib/android 12G, /usr/share/dotnet 6.3G, /opt/hostedtoolcache 5.5G,
#   /usr/local/.ghcup 3.7G, /usr/lib/jvm 1.5G, /opt/microsoft 865M,
#   /usr/local/share/chromium 685M  ->  ~30.5 GB
source "$(dirname "$0")/lib.sh"

log "free space before pruning"
disk_report

group "removing unused preinstalled toolchains"
sudo rm -rf \
    /usr/local/lib/android \
    /usr/share/dotnet \
    /opt/hostedtoolcache \
    /usr/local/.ghcup \
    /usr/lib/jvm \
    /opt/microsoft \
    /usr/local/share/chromium \
    /usr/local/aws-sam-cli \
    /usr/local/aws-cli \
    /opt/google/chrome \
    /opt/az \
    /usr/local/share/powershell \
    /opt/pipx_bin /opt/pipx \
    /usr/local/go \
    /usr/local/share/edge
sudo apt-get clean
endgroup

group "installing snapshot tools"
if ! command -v zstd >/dev/null; then
    sudo apt-get update -qq
    sudo apt-get install -y -qq --no-install-recommends zstd
fi
zstd --version | sed -n 1p
endgroup

log "free space after pruning"
disk_report
