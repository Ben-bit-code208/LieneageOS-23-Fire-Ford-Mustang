# ford18 Debug: Fail-Stop statt Logger (Display + Shell, kein Reboot)

Status: Debug-Build-Verhalten fuer das ford18-Target. Kein Service-/
Cache-Logger mehr: der fruehere persistente Logger nach /cache
(ford_persist_log) ist entfernt, bootlogcat wird gestoppt.

## Prinzip

Bei einem kritischen Fehler sofort stoppen, den Fehler gross auf dem
Display zeigen und eine Shell freigeben - nicht rebooten und nichts
in /cache schreiben.

## Kernel (patches/ford18/kernel/amazon/mt8127-common/)

- 0001: Ramoops/pstore (1 MiB bei 0x84000000, memblock-reserviert in
  mt_reserve()), IKCONFIG. Bleibt als letzte Sicherung bestehen.
- 0002 Fail-Stop-Display-Console:
  - CONFIG_VT=y, CONFIG_VT_CONSOLE=y, CONFIG_FRAMEBUFFER_CONSOLE=y:
    VT war aus, console=tty0 existierte also gar nicht. FB und
    FONT_8x16 waren schon y.
  - CONFIG_CMDLINE: console=ttyMT3,921600n1 console=ttyGS0
    fbcon=defer statt console=tty0 (Build 82: fbcon-Takeover von mtkfb haengt bei ~5.35s, DDP mutex3_mod; kein USB/Userspace). 0003 registriert fbcon nur, Bind erst im Fail-Stop nach USB ACM/ADB, dann /dev/tty0. 3.10 hat kein DEFERRED_TAKEOVER.
    panic=0 panic_on_oops=1 (stoppen statt rebooten),
    loglevel=8 ignore_loglevel printk.time=1 (printk alles),
    consoleblank=0 (Fehler bleibt sichtbar),
    sysrq_always_enabled=1.
  - CONFIG_MTK_WD_KICKER aus: mtk_wdt_probe() deaktiviert dann den
    MTK-Watchdog (g_wdt_enable=0), kein HW-Reset. CONFIG_WATCHDOG
    war schon aus.
  - console= steht in CONFIG_CMDLINE, weil mt_fixup console= aus der
    LK-/Boot-Image-Cmdline filtert.
  - ttyGS0 bekommt kein printk: u_serial.c hat in diesem 3.10-Tree
    keinen Console-Treiber, und CONFIG_USB_G_SERIAL wuerde per
    Kconfig-Choice adb/MTP verdraengen. ttyGS0 ist die USB-ACM-Shell.

## Init (patches/ford18/device/amazon/mt8127-common/0002-...)

- early-init: panic=0, panic_on_oops=1, printk 8 8 8 8, sysrq=1,
  dmesg_restrict/kptr_restrict=0, hung_task_panic=0, panic_on_oom=0,
  mtprintk=1. Auf on boot wird mtprintk nicht mehr abgeschaltet und
  der console-Service nicht mehr gestoppt.
- Trigger: init.svc.<dienst>=restarting fuer zygote, surfaceflinger,
  servicemanager, hwservicemanager, vold, netd; manuell per
  setprop ford.failstop.trigger=1; oder Boot nach 600 s nicht
  abgeschlossen (ford_failstop_watch, nur Zeitpruefung, kein Logger).
- ford-fail-stop.sh: stoppt bootanim/surfaceflinger/zygote, schaltet
  das Legacy-USB-Gadget auf acm,adb, bindet die Framebuffer-Console,
  druckt Grund + dmesg-/logcat-Ende auf /dev/tty0, /dev/console,
  /dev/ttyMT3, /dev/ttyGS0 und /dev/kmsg und startet Root-Shells
  auf tty0 (Display, Tastatur noetig) und /dev/ttyGS0 (USB ACM,
  am PC als serielles Geraet, z. B. /dev/ttyACM0).

## Grenzen (ehrlich)

- Nach einer Kernel-Panic laeuft kein Userspace mehr: es gibt dann
  keine Shell, nur die Panic-Ausgabe auf tty0/UART, SysRq und
  Ramoops. Die Shell gibt es bei Init-/Userspace-Fehlern.
- Ob fbcon das MTK-Display sauber uebernimmt, ist erst auf Hardware
  zu sehen; UART (ttyMT3) und USB-ACM sind die Rueckfallebenen.
- Der 600-s-Boot-Watch kann beim allerersten Boot (Dexopt) zu frueh
  ausloesen; dann steht der Grund boot-timeout-600s auf dem Display.

## Config-Fragment

patches/ford18/ford18-ramoops.config ist nur Dokumentation (der
Build merged keine Fragmente); wirksam sind die Defconfig-Patches.
