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
    /usr/local/share/edge \
    /usr/share/swift \
    /usr/local/share/boost \
    /usr/share/miniconda \
    /opt/mssql-tools18 /opt/mssql-tools \
    /usr/lib/google-cloud-sdk /opt/google-cloud-sdk \
    /home/runner/.rustup /home/runner/.cargo \
    /usr/local/julia* /opt/R /usr/local/lib/R \
    /snap /var/lib/snapd || true
sudo apt-get clean
# Preinstalled docker images are dead weight; the build image is built fresh.
docker system prune -af --volumes >/dev/null 2>&1 || true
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
