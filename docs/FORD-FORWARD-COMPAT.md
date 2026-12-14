# Ford: Vorwärtskompatibilität (Android 12 bis idealerweise 18)

Status: Planungs-/Checklisten-Dokument, kein Build- und kein Boot-Versprechen.
Gilt für den einen gemeinsamen Device Tree (`ford`) und den in CI gebauten
Kernel mit Treibern/Blobs. Ausgangslage laut `targets/ford18.json` /
`targets/ford19.json`: Kernel 3.10.108, 32-bit ARM (`armeabi-v7a`),
Android 11 (ford18) bzw. Android 12 / LineageOS 19.1 (ford19, Experiment).

Ehrliche Grenze: Jede Android-Version oberhalb von 12 ist ein eigenes
Go/No-Go-Experiment. Android 13-18 sind nur erreichbar, wenn die unten
stehenden Blocker (32-bit, eBPF, HAL/VINTF, SELinux, GPU/WebView,
Blob-Bindung) jeweils nachweislich gelöst oder sauber deaktiviert sind.
„Ideal Android 18“ ist Zielrichtung der Architektur, keine Zusage.

## 1. Leitprinzip: generische, versionsagnostische Shim-/Backport-Schicht

- Ein Tree, ein Kernel, eine Blob-Liste; Android-Version nur als Parameter
  (`targets/fordNN.json`, Config-Fragmente), nicht als Fork des Trees.
  Deshalb zeigt auch `ford19` beim OTA-Updater auf `ota/ford18.json`
  (One-Tree-Entscheidung, ein Update-Kanal).
- Keine verstreuten Versions-`#ifdef` im Gerätecode. Stattdessen eine
  schmale Kompatibilitätsschicht:
  Android-Version -> Compat-Layer (HAL-Shims, Kernel-Backports,
  Blob-Shims, Properties/Config) -> Vendor-HALs/Blobs -> Kernel 3.10.
- Feature-Detection statt Versionsannahme: zur Laufzeit/Buildzeit prüfen,
  ob Kernel/HAL ein Feature wirklich anbietet (Sysfs, `getprop`,
  VINTF-Manifest, Kernel-Config), und per Capability-Flag
  (z. B. `ro.ford.compat.*`) schalten. Fehlt ein Feature: definierter
  Fallback oder Feature aus, nie stiller Crash-Loop.
- Shims als eigene, kleine Bibliotheken (`libshim_*` pro Blob/HAL) mit
  Symbol-Liste und Begründung je Symbol; keine Patches in fremden Blobs.
- Backports als geordnete Patch-Queue mit Herkunft (Upstream-Commit,
  Android-Common, Lineage), Zweck und „kann entfallen, wenn …“-Notiz.
  Patches idempotent und einzeln revertierbar halten; Upstream zuerst.
- Jede neue Android-Version bekommt nur: neues Target-JSON, neues
  Config-Fragment, Einträge in der Matrix unten und Testergebnis.
  Alles andere muss wiederverwendet werden, sonst ist es ein Fork.

## 2. Kernel-Feature-Matrix pro Android-Version

Vor jedem Versionswechsel ausfüllen und am echten Gerät/CI-Log belegen
(Referenz-Kernel = GKI-/Common-Kernel der jeweiligen Android-Version;
17/18 sind Zukunft, Angaben sind Erwartung, keine Fakten):

| Android | Referenz-Kernel (ca.) | Kritische Features prüfen | Ford 3.10 |
|---|---|---|---|
| 11 (ford18) | 5.4 | Basis-Treble, APEX, scoped storage | läuft als Basis |
| 12 (ford19) | 5.10 GKI | eBPF-Netd, PSI, cgroup v2, fscrypt v2, fs-verity, incremental FS, binderfs, 64-bit-Anforderungen | Lücken, einzeln backporten/deaktivieren |
| 13 | 5.15 GKI | eBPF-Programme/APEX, AIDL-HALs, Bluetooth/Wi-Fi HAL-Updates | nur mit 12-Nachweis |
| 14 | 5.15/6.1 GKI | strengere VINTF/SELinux, Credential-/Keystore-HALs, 32-bit weiter zurückgedrängt | hohes Risiko |
| 15 | 6.1/6.6 GKI | neue HAL-Versionen, Kernel-Features für Power/Thermal/Netz | hohes Risiko |
| 16 | 6.6/6.12 (erwartet) | wie 15, plus neue Framework-Kernel-Annahmen | nur Mainline-Alternative realistisch |
| 17/18 | unbekannt | unbekannt; Matrix erst bei Release-Notes füllen | kein Versprechen |

Pro Feature festhalten: benötigt von welchem Dienst, Kernel-Config
(`CONFIG_*`), Backport-Aufwand, Fallback, Test (Boot, Dienst-Start,
CTS/VTS-Ausschnitt, Alltagsfunktion). Beispiele für die Prüfliste:
`memfd`, `pidfd`, `io_uring`, PSI (`/proc/pressure`), cgroup v2,
fscrypt/fs-verity, Incremental FS, binderfs, `landlock`, neue
Netfilter-/Traffic-Control-Features, suspend/thermal-Schnittstellen.

## 3. eBPF

- Moderne Android-Versionen erwarten eBPF u. a. für Netz-Accounting/
  Traffic-Kontrolle (netd), cgroup-Programme und Diagnose; dafür sind
  BPF-Syscall, Verifier, Maps/Programme und passende Kernel-Config nötig.
  Kernel 3.10 hat davon praktisch nichts; ein Verifier-Backport ist
  kein kleiner Patch, sondern ein eigenes Kernel-Projekt mit
  Sicherheitsrisiko.
- Reihenfolge der Optionen: (1) Legacy-Pfad nutzen/deaktivieren, wo
  Android das noch zulässt (z. B. älteres Traffic-Accounting), und
  betroffene Funktionen dokumentiert einschränken; (2) gezielte,
  minimale Backports nur für ein konkret fehlendes Programm;
  (3) neuerer/Mainline-Kernel (Abschnitt 8), wenn eBPF Pflicht wird.
- Niemals eBPF nur „per Config“ vortäuschen: BPF-Programme müssen laden
  und am Gerät verifiziert sein, sonst Fehler in netd/Systemserver.

## 4. 32-bit-Cutoff (Android 12+, APEX)

- Ab Android 12 verlangt Google für neue Geräte 64-bit; 32-bit wird im
  Ökosystem (Apps, GMS/Play, APEX-Module, ART/Bionic, CTS/VTS) laufend
  zurückgedrängt. APEX-/Mainline-Module erscheinen zunehmend nur noch
  als 64-bit oder setzen neuere Kernel-/HAL-Schnittstellen voraus.
- Ford ist 32-bit-only (`armeabi-v7a`): prüfen, ob die jeweilige
  LineageOS-/AOSP-Version überhaupt noch ein bootfähiges 32-bit-System
  baut, welche APEX-Module fehlen und ob Kern-Apps/WebView noch
  32-bit-Builds haben. Das ist voraussichtlich die härteste Decke,
  noch vor einzelnen Kernel-Features.
- Konsequenz: Ab Android 13 ist mit wachsendem Eigen-Fork-Aufwand zu
  rechnen; ab dem Punkt, an dem Framework/ART/APEX 32-bit fallen lassen,
  ist Schluss, unabhängig vom Kernel. Diese Grenze bei jedem Release
  neu belegen statt zu hoffen.

## 5. HAL / VINTF

- Vendor-Manifest und Framework-Matrix (VINTF) je Android-Version
  abgleichen: Ziel-FCM-Version, HIDL- gegen AIDL-HALs, passthrough
  gegen binderized, Versionen von Graphics (Gralloc/HWC), Audio,
  Camera, Bluetooth, Wi-Fi, Sensors, Power, Thermal, Keystore/
  Gatekeeper, DRM, USB, Light, Vibrator.
- Alte HIDL-HALs über generische AIDL-Shims/Adapter kapseln, statt
  Framework-Code zu patchen; jede Abweichung in der Matrix begründen.
- `lshal`/`vintf`-Prüfung und HAL-Start ohne Crash-Loop sind
  Pflicht-Gate vor jedem „bootet“-Claim.

## 6. SELinux

- Policy-Version, `neverallow`-Regeln, Labeling (genfs/file_contexts,
  property_contexts, hwservice_contexts) und Kernel-LSM-Features je
  Android-Version abgleichen; neue Dienste/HALs brauchen eigene
  Domains statt `permissive`.
- Ziel bleibt enforcing. Temporär permissive nur zum Debuggen, nie als
  ausgelieferter Zustand; Denials aus `dmesg`/Logcat systematisch
  abarbeiten und in der Compat-Schicht dokumentieren.

## 7. WebView / GPU (OpenGL ES 2.0)

- GPU kann nur OpenGL ES 2.0 (kein ES 3.x, kein Vulkan): HWUI/Skia,
  SurfaceFlinger/HWC und moderne Apps setzen zunehmend mehr voraus.
  Prüfen: Software-/ANGLE-Pfade, Gralloc-Formate, Fence-Sync,
  HWC-Version, DRM/KMS gegen alten Framebuffer-Pfad.
- WebView: Provider-APK muss zur Android-Version und zu 32-bit passen
  und Sicherheitsupdates bekommen; ein veralteter WebView ist ein
  Sicherheitsproblem, kein Schönheitsfehler. Wenn kein gepflegter
  32-bit-WebView mehr verfügbar ist, ist das ein Stop-Kriterium.
- Grafik-Blob ist an Kernel-Treiber (ioctls) gebunden, siehe Abschnitt 8.

## 8. Blob-Bindung an den Kernel und Mainline-Treiberlücken

- Proprietäre Kernel-Module (`.ko`) hängen an Kernel-Version/ABI
  (`vermagic`, Symbol-Versionen) von 3.10; Userspace-Blobs (GPU, Kamera,
  Audio, Wi-Fi, Bluetooth, Sensoren, DRM) hängen an Bionic/HAL-Version
  und an Kernel-ioctls. Sie lassen sich nicht neu kompilieren; Shims
  können nur Symbole/Schnittstellen überbrücken, keine neue Hardware-
  Fähigkeit erfinden. Lizenz/Weitergabe je Blob dokumentieren.
- Deshalb zwei Kernel-Strategien parallel pflegen, aber nur eine
  ausliefern: (A) Vendor-Kernel 3.10 in CI (bekannter Stand, Blobs
  laufen, Feature-Decke); (B) Mainline-/LTS-Port als Experiment
  (eBPF/64-bit-nahe Features, dafür Treiberlücken).
- Mainline-Lücken inventarisieren: Device Tree, Clocks/Resets/Pinctrl,
  Display/Panel, GPU, Audio-Codec, Wi-Fi/Bluetooth, PMIC/Regulatoren,
  Thermal, Suspend/Resume, Touch, Speicher/Storage. Reihenfolge:
  serielle Konsole -> Storage -> Display -> Eingabe -> Netz -> Rest.
  Erst wenn B ohne Blobs bootet und Kernfunktionen hat, lohnt ein Wechsel.

## 9. CI-Kernel-Build-Optionen

- Aktueller Weg bleibt: Kernel in CI bauen, inkl. Treiber/Blobs, mit
  gepinnter Toolchain, fester Defconfig plus versionierten
  Config-Fragmenten je Android-Target und Prüfsummen für Blobs.
- Optionen, in dieser Reihenfolge ausbauen:
  1. Compile-only-Matrix je Target (ford18/ford19/…), ohne Build-Dispatch
     aus Doku-PRs; Artefakte mit Hash, Kernel-Config und `vermagic` sichern.
  2. Config-Drift-Check: CI schlägt fehl, wenn Pflicht-`CONFIG_*` der
     Matrix fehlen oder sich unbemerkt ändern.
  3. Reproduzierbarkeit/Cache: ccache mit sauberem Cache-Key
     (Toolchain + Defconfig + Patch-Queue), keine Blobs im Cache ohne Hash.
  4. Paralleler Mainline-Compile-Job (nur Kompilieren, kein Boot-Claim),
     um Treiberlücken früh zu sehen, ohne den Vendor-Build zu gefährden.
  5. Boot-Image-Parameter (Header-Version, DTB, Ramdisk/APEX-Annahmen)
     je Android-Version als eigenes Fragment, nicht im Kernel versteckt.
- GKI ist für dieses 32-bit-Gerät mit 3.10-Kernel keine Option; nicht
  so tun, als ließe sich ein GKI-Image einfach übernehmen.

## 10. Phasen und Stop-Kriterien

- [ ] Phase 0: Inventar (Blobs, HALs, Kernel-Config, Treiber) vollständig.
- [ ] Phase 1: ford19/Android 12 bootet nachweislich (Log, HALs, SELinux).
- [ ] Phase 2: Shims/Backports in die generische Compat-Schicht ziehen.
- [ ] Phase 3: Kernel-Matrix für nächste Version ausfüllen, Go/No-Go.
- [ ] Phase 4: Mainline-Spike (Konsole/Storage/Display) bewerten.
- [ ] Phase 5: Erst danach Android 13+ als eigenes Experiment starten.

Stop, wenn: kein gepflegter 32-bit-WebView, Framework/APEX ohne
32-bit-Build, eBPF Pflicht ohne tragfähigen Backport/Mainline, oder
HAL/VINTF nur mit permissive SELinux / Crash-Loops „läuft“.
