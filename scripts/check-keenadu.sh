#!/usr/bin/env bash
# check-keenadu.sh — Keenadu-IOC-Scan der gebauten ROM-Ausgabe.
#
# Keenadu ist Supply-Chain-Firmware-Malware: ein Implantat in
# libandroid_runtime.so injiziert sich in Zygote (und damit in jede App),
# daneben gibt es trojanisierte System-Apps (u. a. PriLauncher.apk /
# PriLauncher3QuickStep.apk). Dieses Skript scannt die Staging-Ausgabe
# (system/vendor/product/system_ext/odm/… unter out/target/product/<…>)
# sowie release/ und schlägt fehl (Exit 1), sobald ein IOC gefunden wird.
# Es läuft in .github/workflows/_chunk.yml nach dem Collect-Schritt und
# vor dem ROM-Upload, also für alle Geräte und jeden Chunk.
#
# IOC-Quelle: Kaspersky Securelist, „Divide and conquer: how the new
# Keenadu backdoor exposed links between major Android botnets“,
# 17.02.2026, https://securelist.com/keenadu-android-backdoor/118913/
# (Strings, C2-/Payload-Domains, IPs und MD5s unten). PriLauncher-
# Dateinamen zusätzlich aus dem Auftrag. Neue IOCs hier ergänzen oder
# per KEENADU_EXTRA_IOCS (kommagetrennt) übergeben.
#
# Aufruf:
#   DEVICE=<gerät> bash scripts/check-keenadu.sh            # CI-Standardpfade
#   DEVICE=<gerät> bash scripts/check-keenadu.sh <pfad>...  # eigene Scan-Wurzeln
# ROM_BUILT=true (von der CI gesetzt, wenn collect-rom.sh eine fertige
# ROM gemeldet hat) macht den Scan „fail closed“: Fehlen dann system/,
# vendor/ oder libandroid_runtime.so, gilt das als Fund, statt still
# zu bestehen. In unfertigen Chunks ohne Ausgabe wird übersprungen.
# Achtung: Nicht das Repo selbst scannen — dieses Skript enthält die
# IOC-Strings und würde sich selbst melden.

# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# lib.sh setzt -e; hier alle Funde sammeln statt beim ersten abzubrechen.
set +e

findings=0
finding() {
  echo "::error::Keenadu-IOC: $*"
  findings=$((findings + 1))
}

# --- IOC-Strings (Fixed-String, case-insensitiv) ---------------------------
PATTERN="$(mktemp)"
trap 'rm -f "$PATTERN"' EXIT
cat > "$PATTERN" <<'IOC'
keenadu
PriLauncher
PriLauncher3QuickStep
com.ak.test.Main
com.ak.p.d.MainApi
AK_CPP
AKServer
AKClient
vndx_10x
libVndxUtils
__log_check_tag_count
__log_native_load
__log_native_data
__android_log_check_loggable
ak-client
com.action.SystemOptimizeService
com.action.SystemProtectService
com.androidextlib.sloth
com.aiworks.faceidservice
com.hs.client.TEUtils
com.hs.helper.NativeMain
libhshelper
com.pri.appcenter
com.tct.contentcenter
com.arcsoft.closeli.service.KucopdInitService
ota.host.ba60d29da7fd4794b5c5f732916f7d5c
ota.api.bbf6e0a947a5f41d7f5226affcfd858c
/ak/api/pts/v4
/ota/api/tasks/v3
110.34.191.81
110.34.191.82
67.198.232.4
67.198.232.187
fbsimg.com
tmgstatic.com
gbugreport.com
aifacecloud.com
goaimb.com
proczone.com
gvvt1.com
dllpgd.click
fbgraph.com
newsroomlabss.com
sliidee.com
keepgo123.com
gsonx.com
gmsstatic.com
ytimg2.com
glogstatic.com
gstatic2.com
uscelluliar.com
playstations.click
ubkt1x.oss-us-west-1.aliyuncs.com
m-file-us.oss-us-west-1.aliyuncs.com
pkg-czu.istaticfiles.com
pkgu.istaticfiles.com
app-download.cn-wlcb.ufileos.com
trends.search-hub.cn
IOC
if [[ -n "${KEENADU_EXTRA_IOCS:-}" ]]; then
  printf '%s\n' "${KEENADU_EXTRA_IOCS//,/ }" | tr ' ' '\n' >> "$PATTERN"
fi

# AKClient/AKServer nur als eigenständiger Klassenname: legitime
# Framework-Strings wie mWeakClient (DynamicSystemClient in
# framework.jar, Run 50479968312) bzw. peakClientsCount enthalten
# "akClient" nur als Teilstring und dürfen nicht auslösen. Alle
# anderen IOCs (PriLauncher, C2-Domains/IPs, com.ak.* usw.) und die
# MD5-Liste unten bleiben unverändert blockierend.
grep -v -i -x -E 'AK(Client|Server)' "$PATTERN" > "$PATTERN.tmp" || true
mv "$PATTERN.tmp" "$PATTERN"
ioc_match_file() {
  grep -a -i -q -F -f "$PATTERN" -- "$1" 2>/dev/null && return 0
  grep -a -i -q -E '(^|[^A-Za-z])AK(Client|Server)' -- "$1" 2>/dev/null
}
ioc_hits_file() {
  { grep -a -i -o -F -f "$PATTERN" -- "$1" 2>/dev/null || true
    grep -a -i -o -E '(^|[^A-Za-z])AK(Client|Server)' -- "$1" 2>/dev/null | grep -a -i -o -E 'AK(Client|Server)' || true
  } | sort -u | paste -sd, -
}
export PATTERN
export -f ioc_match_file

# Bekannte MD5s: trojanisierte libandroid_runtime.so und System-Apps
# mit Keenadu-Loader (Securelist-IOC-Liste, Stand 17.02.2026).
declare -A BAD_MD5=()
for h in \
  bccd56a6b6c9496ff1acd40628edd25e c4c0e65a5c56038034555ec4a09d3a37 \
  cb9f86c02f756fb9afdb2fe1ad0184ee f59ad0c8e47228b603efc0ff790d4a0c \
  f9b740dd08df6c66009b27c618f1e086 02c4c7209b82bbed19b962fb61ad2de3 \
  185220652fbbc266d4fdf3e668c26e59 36db58957342024f9bc1cdecf2f163d6 \
  4964743c742bb899527017b8d06d4eaa 58f282540ab1bd5ccfb632ef0d273654 \
  59aee75ece46962c4eb09de78edaa3fa 8d493346cb84fbbfdb5187ae046ab8d3 \
  9d16a10031cddd222d26fcb5aa88a009 a191b683a9307276f0fc68a2a9253da1 \
  65f290dd99f9113592fba90ea10cb9b3 68990fbc668b3d2cfbefed874bb24711 \
  6d93fb8897bf94b62a56aca31961756a \
  07546413bdcb0e28eadead4e2b0db59d 0c1f61eeebc4176d533b4fc0a36b9d61 \
  10d8e8765adb1cbe485cb7d7f4df21e4 11eaf02f41b9c93e9b3189aa39059419 \
  19df24591b3d76ad3d0a6f548e608a43 1bfb3edb394d7c018e06ed31c7eea937 \
  1c52e14095f23132719145cf24a2f9dc 21846f602bcabccb00de35d994f153c9 \
  2419583128d7c75e9f0627614c2aa73f 28e6936302f2d290c2fec63ca647f8a6 \
  382764921919868d810a5cf0391ea193 45bf58973111e00e378ee9b7b43b7d2d \
  56036c2490e63a3e55df4558f7ecf893 64947d3a929e1bb860bf748a15dba57c \
  69225f41dcae6ddb78a6aa6a3caa82e1 6df8284a4acee337078a6a62a8b65210 \
  6f6e14b4449c0518258beb5a40ad7203 7882796fdae0043153aa75576e5d0b35 \
  7c3e70937da7721dd1243638b467cff1 9ddd621daab4c4bc811b7c1990d7e9ea \
  a0f775dd99108cb3b76953e25f5cdae4 b841debc5307afc8a4592ea60d64de14 \
  c57de69b401eb58c0aad786531c02c28 ca59e49878bcf2c72b99d15c98323bcd \
  d07eb2db2621c425bda0f046b736e372 d4be9b2b73e565b1181118cb7f44a102 \
  d9aecc9d4bf1d4b39aa551f3a1bcc6b7 e9bed47953986f90e814ed5ed25b010c; do
  BAD_MD5["$h"]=1
done

# --- Scan-Wurzeln bestimmen ------------------------------------------------
roots=()
OUT=""
if [[ $# -gt 0 ]]; then
  roots=("$@")
else
  product_out="$(tgt .product_out)"
  OUT="$ROOT/out/target/product/$product_out"
  for part in system vendor product system_ext odm vendor_dlkm odm_dlkm system_dlkm root; do
    [[ -d "$OUT/$part" ]] && roots+=("$OUT/$part")
  done
  [[ -d "$WORKSPACE/release" ]] && roots+=("$WORKSPACE/release")
fi

log "Keenadu-IOC-Scan für $DEVICE (ROM_BUILT=${ROM_BUILT:-false})"
if [[ ${#roots[@]} -eq 0 ]]; then
  if [[ "${ROM_BUILT:-}" == "true" ]]; then
    finding "Keine Scan-Wurzeln gefunden, obwohl eine fertige ROM gemeldet wurde (OUT=$OUT)"
  else
    log "Noch keine ROM-Ausgabe vorhanden — Scan in diesem Chunk übersprungen."
    [[ -n "${GITHUB_OUTPUT:-}" ]] && echo "keenadu_result=skipped" >> "$GITHUB_OUTPUT"
    exit 0
  fi
fi
printf 'Scan-Wurzel: %s\n' "${roots[@]}"

# Fail closed bei fertiger ROM: Kernpartitionen müssen vorliegen.
if [[ "${ROM_BUILT:-}" == "true" && -n "$OUT" ]]; then
  for part in system vendor; do
    [[ -d "$OUT/$part" ]] || finding "Partition $part fehlt in der fertigen ROM-Ausgabe ($OUT/$part)"
  done
fi

# --- 1. Dateinamen ----------------------------------------------------------
group "Dateinamen (PriLauncher & Co.)"
while IFS= read -r f; do
  [[ -n "$f" ]] && finding "Verdächtiger Dateiname: $f"
done < <(find "${roots[@]}" \( -iname '*prilauncher*' -o -iname '*vndx_10x*' \
  -o -iname 'libVndxUtils*' -o -iname 'libhshelper*' \) -print 2>/dev/null)
# Launcher-Inventar ins Log (Trebuchet/Launcher3QuickStep sind legitim;
# nur PriLauncher* oben ist ein Fund).
echo "Launcher-APKs in der Ausgabe:"
find "${roots[@]}" -iname '*launcher*.apk' -print 2>/dev/null | sort | while IFS= read -r f; do
  sha256sum "$f"
done
endgroup

# --- 2. IOC-Strings in Dateien (roh, inkl. .so/.dex/.prop/.rc/…) -----------
group "IOC-Strings in Dateien"
# Images/Zips sind komprimiert bzw. doppeln die Staging-Partitionen;
# Zip-Einträge prüft Schritt 5, APK-Inhalte Schritt 3.
find "${roots[@]}" -type f \
  ! -iname '*.img' ! -iname '*.zip' ! -iname '*.br' ! -iname '*.dat' \
  ! -iname '*.bin' ! -iname '*.png' ! -iname '*.jpg' ! -iname '*.webp' \
  ! -iname '*.ttf' ! -iname '*.otf' -print0 2>/dev/null \
  | xargs -0 -r bash -c 'for f in "$@"; do ioc_match_file "$f" && echo "$f"; done' _ 2>/dev/null | sort -u \
  | while IFS= read -r f; do echo "IOC-String in: $f [$(ioc_hits_file "$f")]"; done > /tmp/keenadu-hits.txt
cat /tmp/keenadu-hits.txt
while IFS= read -r line; do
  [[ -n "$line" ]] && finding "$line"
done < /tmp/keenadu-hits.txt
endgroup

# --- 3. APK/APEX/JAR-Inhalte (Einträge + entpackte Strings) ----------------
group "APK/APEX/JAR-Inhalte"
if command -v unzip >/dev/null 2>&1; then
  scanned=0
  while IFS= read -r -d '' f; do
    scanned=$((scanned + 1))
    tmp_unpacked="$(mktemp)"; unzip -Z1 "$f" > "$tmp_unpacked" 2>/dev/null || true; if ioc_match_file "$tmp_unpacked"; then
      finding "IOC im Archivverzeichnis von: $f [$(ioc_hits_file "$tmp_unpacked")]"
    else
      unzip -p "$f" > "$tmp_unpacked" 2>/dev/null || true
      if ioc_match_file "$tmp_unpacked"; then
        finding "IOC-String im entpackten Inhalt von: $f [$(ioc_hits_file "$tmp_unpacked")]"
      fi
    fi
    rm -f "$tmp_unpacked"
  done < <(find "${roots[@]}" -type f \( -iname '*.apk' -o -iname '*.apex' \
    -o -iname '*.jar' \) -print0 2>/dev/null)
  echo "$scanned Archive entpackt geprüft."
else
  warn "unzip fehlt — Archivinhalte nicht geprüft!"
  [[ "${ROM_BUILT:-}" == "true" ]] && finding "unzip fehlt, Archiv-Scan bei fertiger ROM nicht möglich"
fi
endgroup

# --- 4. libandroid_runtime.so: Hash, IOCs, verdächtiger Zusatzcode ---------
group "libandroid_runtime.so"
runtime_libs=()
while IFS= read -r -d '' f; do runtime_libs+=("$f"); done \
  < <(find "${roots[@]}" -name 'libandroid_runtime.so' -print0 2>/dev/null)
if [[ ${#runtime_libs[@]} -eq 0 ]]; then
  if [[ "${ROM_BUILT:-}" == "true" ]]; then
    finding "libandroid_runtime.so nicht in der fertigen ROM-Ausgabe gefunden"
  else
    echo "libandroid_runtime.so noch nicht gebaut."
  fi
fi
for f in "${runtime_libs[@]}"; do
  echo "Prüfe $f"
  sha256sum "$f"
  # Verdächtige Zusatzcode-Marker nur loggen (Warnung, kein Fund):
  # URLs/IPs und Lade-/Injektions-Pfade haben in dieser Lib nichts zu
  # suchen, können aber vereinzelt legitim vorkommen.
  if command -v strings >/dev/null 2>&1; then
    { strings -a "$f"; strings -e l "$f"; } 2>/dev/null \
      | grep -a -E -i 'https?://|([0-9]{1,3}\.){3}[0-9]{1,3}|/data/dalvik-cache|DexClassLoader|/data/local/tmp|ptrace' \
      | sort -u | head -n 50 | sed 's/^/  WARNUNG Zusatzcode-Marker: /'
  fi
done
endgroup

# --- 5. Bekannte MD5s + Release-Zip-Einträge --------------------------------
group "Bekannte MD5s und Release-Zips"
while IFS= read -r -d '' f; do
  h="$(md5sum "$f" 2>/dev/null | awk '{print $1}')"
  if [[ -n "$h" && -n "${BAD_MD5[$h]:-}" ]]; then
    finding "Bekannte Keenadu-MD5 $h: $f"
  fi
done < <(find "${roots[@]}" -type f \( -iname '*.apk' -o -iname '*.apex' \
  -o -name 'libandroid_runtime.so' \) -print0 2>/dev/null)
if command -v unzip >/dev/null 2>&1; then
  while IFS= read -r -d '' z; do
    if unzip -Z1 "$z" 2>/dev/null | grep -a -i -q -E 'prilauncher|vndx_10x|libVndxUtils|libhshelper'; then
      finding "Verdächtiger Eintrag im Release-Zip: $z"
    fi
  done < <(find "${roots[@]}" -type f -iname '*.zip' -print0 2>/dev/null)
fi
endgroup

# --- Ergebnis ----------------------------------------------------------------
if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
  echo "keenadu_findings=$findings" >> "$GITHUB_OUTPUT"
  if [[ $findings -gt 0 ]]; then echo "keenadu_result=found" >> "$GITHUB_OUTPUT";
  else echo "keenadu_result=clean" >> "$GITHUB_OUTPUT"; fi
fi
if [[ $findings -gt 0 ]]; then
  echo "::error::Keenadu-IOC-Scan: $findings Fund(e) für $DEVICE — Build wird abgebrochen, ROM wird nicht hochgeladen. Log: $LOG_DIR/12b-keenadu-scan.log"
  exit 1
fi
log "Keenadu-IOC-Scan sauber für $DEVICE (keine IOCs in der ROM-Ausgabe)."
