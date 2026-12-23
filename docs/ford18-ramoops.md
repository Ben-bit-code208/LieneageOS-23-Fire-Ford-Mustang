# ford18: Ramoops/pstore aktivieren (Vorbereitung, kein Build)

Status: Patch-Vorschlag fuer das ford18-Target. Nicht gemerged, nicht gebaut,
nicht auf Hardware getestet.

## Ausgangslage

- Amazon Fire 7 (2015, ford), MT8127, 1 GiB RAM, DRAM-Basis 0x80000000.
- Kernel 3.10.108, Yanny57/kernel_amazon_mt8127-common, in
  targets/ford18.json gepinnt auf 9e38cdd38cba7379d58fe192aec642060cd26f44,
  Pfad kernel/amazon/mt8127-common, TARGET_KERNEL_CONFIG=ford_defconfig.
- Beobachtet: kein /sys/fs/pstore, last_kmsg leer,
  cmdline enthaelt console=ttyMT0,921600.
- Ursache: ford_defconfig hat "# CONFIG_PSTORE is not set" und
  "# CONFIG_IKCONFIG is not set". fs/pstore inkl. ram.c (ramoops) ist
  vorhanden, wird aber nicht gebaut.

## Wie Kernel-Config/Patches im ford18-Target laufen

- targets/ford18.json: shallow_projects pinnen device-, vendor- und
  Kernel-Repos; patches[] listet {dir, repo}. Bisher nur Frameworks/
  System-Patches aus device/amazon/mt8127-common/patches/..., kein
  Kernel-Patch.
- scripts/apply-patches.sh loest dir zuerst im Lineage-Baum, sonst im
  Workspace ($WORKSPACE/$dir), und wendet *.patch per git am auf repo
  an (ford18: patch_fuzz 0). Daher: Patch unter
  patches/ford18/kernel/amazon/mt8127-common/, neuer ford18.json-
  Eintrag {dir: patches/ford18/kernel/amazon/mt8127-common,
  repo: kernel/amazon/mt8127-common}.
- Kernel-Config kommt allein aus ford_defconfig (vollstaendige
  .config-Form). Ein Config-Fragment wird vom Build nicht eingelesen;
  patches/ford18/ford18-ramoops.config ist nur Dokumentation,
  wirksam ist der Defconfig-Teil des Patches.
- Kein DTS: ATAG-Boot, .fixup=mt_fixup, .reserve=mt_reserve
  (arch/arm/mach-mt8127). mt_fixup nimmt CONFIG_CMDLINE als Basis,
  filtert console=/root= aus der LK-Cmdline (cmdline_filter), haengt
  den Rest an; adjust_..._for_console macht ttyMT3 zu ttyMT0.
  Folge: console= ueber BOARD_KERNEL_CMDLINE waere wirkungslos,
  daher stehen console=/ramoops-Parameter in CONFIG_CMDLINE.

## Patch-Inhalt

patches/ford18/kernel/amazon/mt8127-common/
0001-ford-enable-ramoops-pstore-and-ttygs0-console.patch

1. ford_defconfig: CONFIG_PSTORE=y, CONFIG_PSTORE_CONSOLE=y,
   CONFIG_PSTORE_RAM=y, CONFIG_IKCONFIG=y, CONFIG_IKCONFIG_PROC=y.
2. CONFIG_CMDLINE += console=ttyGS0 (vor console=ttyMT3,921600n1,
   damit /dev/console bei ttyMT0 bleibt) und
   ramoops.mem_address=0x84000000 ramoops.mem_size=0x100000
   ramoops.record_size=0x20000 ramoops.console_size=0x80000
   ramoops.ftrace_size=0x0 ramoops.dump_oops=1
   (eingebaute ramoops.*-Parameter aus fs/pstore/ram.c).
3. mt_devs.c mt_reserve(): memblock_reserve(0x84000000, 0x100000)
   unter CONFIG_PSTORE_RAM, nach der MTK-RAM-Console-Reservierung.
   Ohne Reservierung wuerde der Allocator den Bereich vergeben und
   ramoops-Daten ueberschreiben.

## Adresswahl / Overlap

- MTK-RAM-Console: 0x83F00000 + 0x100000 = 0x83F00000-0x83FFFFFF,
  memblock-reserviert. Ramoops direkt anschliessend:
  0x84000000-0x840FFFFF (1 MiB, aligned wie RAM-Console).


## Persistentes Logging auf eMMC (statt nur Ramoops)

Ramoops liegt in DRAM und ueberlebt einen MTK/HW-Reset nicht. Daher
schreibt `ford_persist_log` (Patch
`patches/ford18/device/amazon/mt8127-common/0002-ford-persistent-cache-log.patch`)
ab `post-fs` (nach `mount_all`, vor /data-Entschluesselung) auf die
ext4-Cache-Partition: `/cache/ford-log/{boot,kernel,logcat}.log`,
Vorgaenger-Boot als `.prev.log`/`.prev2.log`, `sync` alle 5 s.
Kernel-Log via `dmesg -w` (inkl. Ringpuffer ab Boot), dazu
`logcat -b all` und ein pstore-Dump in `boot.log`.
Auslesen: Recovery/TWRP mounten, `/cache/ford-log/` kopieren
(adb pull), oder im laufenden System als root.
Hinweis: Cache-Wipe/OTA loescht die Logs; normaler Reset nicht.
- Kernel/Ramdisk weit darunter (Basis 0x80000000,
  CONFIG_MTK_RAMDISK_OFFSET=0xF00000). Framebuffer wird in mt_fixup
  am Ende der letzten DRAM-Bank (nahe 0xC0000000) abgezogen.
- Kein bekannter fester Verbraucher auf 0x84000000 in den geprueften
  Dateien. Nicht abschliessend verifiziert: mrdump_reserve_memory()
  / mrdump_mini_reserve_memory() (CONFIG_MTK_MRDUMP=y), LK-
  Bootloader (Erhalt beim Warmstart? RAM-Console-Nachbarschaft ist
  ein Indiz, kein Beweis), TWRP-Kernel. Vor erstem Flash
  /proc/iomem sichern und gegen 0x84000000-0x840FFFFF pruefen.

## console=ttyGS0 / USB-Gadget-Serial: Grenzen

- Vorhanden: USB_GADGET=y, USB_G_ANDROID=y, USB_F_ACM=y,
  USB_U_SERIAL=y, USB_F_SERIAL=y, MTK-HDRC-UDC. ttyGS0 entsteht
  erst, wenn Userspace die ACM-Funktion aktiviert (sys.usb.config
  mit acm) und ein Host enumeriert. Frueh (vor init): nichts.
- USB_G_SERIAL=y darf nicht einfach gesetzt werden: G_SERIAL und
  G_ANDROID sind eine Kconfig-Choice; G_SERIAL verdraengt das
  Android-Gadget (adb/MTP).
- drivers/usb/gadget/u_serial.c (3.10) hat keinen Console-Treiber
  (kein struct console/gs_console). console=ttyGS0 allein erzeugt
  daher voraussichtlich keine printk-Ausgabe auf USB, bis ein
  gs_console-Backport ergaenzt wird (eigener riskanter Patch:
  printk-Kontext, USB-Queueing, Panic-Deadlock - hier bewusst
  nicht enthalten). Eintrag steht in der Cmdline fuer einen
  spaeteren Backport und zum Beleg des Ist-Zustands im Test.
- Nutzen heute: pstore/ramoops + ttyMT0; USB-Serial als
  Userspace-TTY nach Boot (/dev/ttyGS0), nicht als Kernel-Log.

## Testplan (nach separatem Build, hier nicht ausgefuehrt)

1. Normal booten. cat /proc/cmdline (console=ttyGS0,
   console=ttyMT0,921600, ramoops.mem_address=0x84000000);
   zcat /proc/config.gz | grep -E 'PSTORE|IKCONFIG';
   ls -la /sys/fs/pstore/; mount | grep pstore;
   dmesg | grep -iE 'ramoops|pstore'; cat /proc/iomem
   (0x84000000-0x840FFFFF reserviert, kein Overlap);
   cat /proc/consoles (ttyMT0 muss da sein, ttyGS0 erwartet fehlt).
2. Basis: echo test > /dev/kmsg; sync; reboot. Danach
   /sys/fs/pstore/console-ramoops-0 sichern, dann loeschen
   (rm /sys/fs/pstore/*), sonst kein neues Beschreiben.
3. Reboot-Fehler reproduzieren (bekannter Fehler; kontrolliert nur
   auf entbehrlichem Geraet, Datenverlust moeglich). Warmstart
   abwarten, nicht stromlos machen (RAM-Inhalt sonst weg).
4. System: dmesg-ramoops-*/console-ramoops-0 kopieren (adb pull),
   erst danach loeschen.
5. TWRP: mount -t pstore pstore /sys/fs/pstore, Dateien kopieren.
   Voraussetzung: TWRP-Kernel mit PSTORE_RAM und gleicher
   mem_address/Reservierung - offener Punkt; leer dort ist kein
   Gegenbeweis zum System-Kernel.
6. USB: Host anschliessen, sys.usb.config=acm,adb, Host-
   /dev/ttyACM* und Geraet /dev/ttyGS0 pruefen. Kernel-Log auf
   USB wird nicht erwartet, Userspace-TTY schon.
7. Regression: Boot, adb/MTP unveraendert, Display ok, ca. 1 MiB
   weniger freier RAM, keine neue memblock/ramoops-Warnung.

## Offene Risiken

- Kein Build, kein Hardware-Test in dieser PR.
- 0x84000000 gegen mrdump/LK/TWRP nicht abschliessend verifiziert;
  bei Konflikt Adresse in Patch, Cmdline und Fragment gemeinsam
  verschieben.
- RAM-Erhalt ueber Warmstart/LK unbewiesen; Kaltstart = leer.
- record_size/console_size-Aufteilung (ram.c 3.10) beim ersten
  Boot per dmesg verifizieren.
- console=ttyGS0 ohne gs_console wirkungslos (siehe oben).
- IKCONFIG_PROC zeigt Config in /proc/config.gz (Debug; vor
  Release ggf. entfernen).
- Patch-Kontext gegen gepinnte Revision; git am fuzz 0, bei
  Pin-Wechsel Patch neu erzeugen.

## Build-Namen (ford18, kein Build)

- Kernel: .ci/run-build.sh exportiert nur fuer DEVICE=ford18
  vor `mka bacon` KBUILD_BUILD_USER=Ben-bit-code208 und
  KBUILD_BUILD_HOST=Github. scripts/mkcompile_h des Kernels
  liest beide, daher zeigt uname -a / /proc/version
  Ben-bit-code208@Github statt Container-User/Hostname.
  Andere Targets behalten ihre Defaults. Hinweis: bei einem
  inkrementellen Checkpoint ohne Kernel-Neubau bleibt die alte
  compile.h stehen; sichtbar wird es erst nach Kernel-Rebuild.
- Hostname: patches/ford18/device/amazon/ford/
  0001-ford-set-net-hostname.patch (in targets/ford18.json
  als {dir: patches/ford18/device/amazon/ford,
  repo: device/amazon/ford} registriert) setzt in
  lineage_ford.mk per PRODUCT_PROPERTY_OVERRIDES
  net.hostname=Ben-bit-code208. Mit
  BOARD_PROPERTY_OVERRIDES_SPLIT_ENABLED landet das in der
  vendor build.prop; Pruefung nach einem Build:
  getprop net.hostname (erwartet: Ben-bit-code208).
- Oeffentlich steht nur Ben-bit-code208 bzw. Github, kein
  anderer Name. Nicht gemerged, nicht gebaut.
