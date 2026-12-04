#!/bin/zsh
# The Omarchy A armv7h root as an 8 GiB ext4 image for the iPad3,3's LwVM partition 3 (2,097,152 4 KiB blocks).
#
# Input: public-root/rootfs.tar.zst (omarchy-a's base root through its release/public_root.build). The filesystem
# follows Orchard's boot/root-image recipe (the same mke2fs.conf features, -m 0, -L root, fully initialised inode
# tables and journal, e2fsck -fn), sized to the partition instead of to the content.
# J2A additions, all local to this image (device-specific, never published):
#   - the unit's BCM4330 firmware (the trx with its NVRAM and MAC) in /usr/lib/firmware/brcm, as in the initramfs;
#   - touch: the kit's z2-boot-j1 with J1.mtprops and the unit's calibration, as j2a-touch.service;
#   - root autologin on the USB serial console (ttyGS0) for bring-up; the root is a RAM overlay anyway;
#   - /etc/orchard/j2a-image.json naming what this is.
# Output: /root.img in the Docker volume omarchy-j2a-stage, its sha256 and the allocated-block map here.
# Does not talk to the iPad.
# J2A_DEBUG=1 (the default for now) adds the measuring boot's userspace: see j2a-debug/ and the block below.
set -euo pipefail
J2A_DEBUG=${J2A_DEBUG:-1}
HERE=${0:A:h}; KIT=${HERE:h}
cd $HERE
[[ -f public-root/rootfs.tar.zst ]] || { echo "no public-root/rootfs.tar.zst"; exit 1; }
[[ -f $KIT/build/initramfs/lib/firmware/brcm/brcmfmac4330.bin ]] || { echo "no initramfs brcm firmware"; exit 1; }
rm -f omarchy-j2a-root.img.sha256 omarchy-j2a-root.map.json
mkdir -p logs
docker volume create omarchy-j2a-stage >/dev/null
docker run --rm -i --platform linux/arm64 -e J2A_DEBUG=$J2A_DEBUG \
  -v omarchy-j2a-stage:/work -v "$HERE/public-root:/inputs:ro" -v "$KIT/build/initramfs/lib/firmware/brcm:/brcm:ro" -v "$KIT/build/initramfs:/initramfs:ro" \
  -v "$KIT/build/gpu-modules:/gpumods:ro" \
  -v "$HERE:/out" debian:trixie-slim bash -s <<'SH' 2>&1 | tee logs/root-image.log
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq >/dev/null && apt-get install -y -qq --no-install-recommends e2fsprogs zstd tar python3 >/dev/null
BLOCK=4096 BLOCKS=2097152          # 8 GiB: LwVM partition 3, sectors 5644294..7741445
rm -rf /work/stage && mkdir -p /work/stage
zstd -dc /inputs/rootfs.tar.zst | tar -x --numeric-owner -p --xattrs --xattrs-include='*' -C /work/stage
S=/work/stage
test -x $S/usr/lib/systemd/systemd && test -L $S/lib
# --- J2A additions ---
install -d -m 0755 $S/usr/lib/firmware/brcm
install -m 0644 /brcm/brcmfmac4330.bin $S/usr/lib/firmware/brcm/brcmfmac4330.bin
# Touch: the kit's Z2 bootloader (static armhf) with the unit's firmware and calibration, as a service that
# stays running (the kernel keeps the digitizer only while it is) and is restarted if it exits.
install -d -m 0755 $S/usr/lib/j2a
install -m 0755 /initramfs/bin/z2-boot-j1 $S/usr/lib/j2a/z2-boot-j1
install -m 0644 /initramfs/lib/firmware/J1.mtprops $S/usr/lib/firmware/J1.mtprops
install -m 0644 /initramfs/lib/firmware/j1-mtcal.bin $S/usr/lib/firmware/j1-mtcal.bin
cat > $S/usr/lib/systemd/system/j2a-touch.service <<'EOF'
[Unit]
Description=J2A: boot the Z2 touch digitizer and keep it (z2-boot-j1)
ConditionPathExists=/dev/hx-touch

[Service]
ExecStart=/usr/lib/j2a/z2-boot-j1
Restart=always
RestartSec=2

[Install]
WantedBy=multi-user.target
EOF
install -d -m 0755 $S/etc/systemd/system/multi-user.target.wants
ln -sf /usr/lib/systemd/system/j2a-touch.service $S/etc/systemd/system/multi-user.target.wants/j2a-touch.service
# SSH: orchard-ssh.service runs /usr/bin/dropbear (-s: no passwords), which public_root.build adds only with Orchard's
# tools bundle. dropbear/bin is Orchard's pinned release (2026.94, sha256 e098034a…) built static on musl armv7 with
# password and PAM logins compiled out; dropbear/authorized_keys is the bring-up key (local to this image).
if [[ -x /out/dropbear/bin/dropbear && -s /out/dropbear/authorized_keys ]]; then
  install -m 0755 /out/dropbear/bin/dropbear /out/dropbear/bin/dropbearkey $S/usr/bin/
  install -d -m 0700 $S/root/.ssh
  install -m 0600 /out/dropbear/authorized_keys $S/root/.ssh/authorized_keys
  echo "dropbear installed, $(wc -l < /out/dropbear/authorized_keys) authorized key(s) for root"
fi
install -d -m 0755 $S/etc/systemd/system/serial-getty@ttyGS0.service.d
cat > $S/etc/systemd/system/serial-getty@ttyGS0.service.d/10-j2a-autologin.conf <<'EOF'
# J2A bring-up: root on the USB serial console without a password. Only the USB cable reaches ttyGS0,
# and the root is a RAM overlay over a read-only partition. Remove this file to require a login.
[Service]
ExecStart=
ExecStart=-/sbin/agetty -o '-p -f -- \\u' --noclear --autologin root - $TERM
EOF
# The root is read-only with a RAM overlay, so whatever a boot builds into /etc or /var is gone at power-off.
#  - omarchy-pacman-init rebuilt pacman's keyring on every boot: 4 min 13 s of CPU on the A5X (2026-12-02).
#    Masked: pacman cannot install onto the read-only root anyway.
#  - ConditionNeedsUpdate units (ldconfig 21 s, hwdb, journal catalog...) ran on every boot because /etc/.updated
#    and /var/.updated never persist. Stamp them as systemd-update-done does: /usr's mtime as TIMESTAMP_NSEC, and
#    as the files' own mtime.
ln -sf /dev/null $S/etc/systemd/system/omarchy-pacman-init.service
rm -f $S/etc/systemd/system/multi-user.target.wants/omarchy-pacman-init.service
python3 - "$S" <<'PY'
import os, sys
root = sys.argv[1]
ns = os.stat(os.path.join(root, "usr")).st_mtime_ns
for d in ("etc", "var"):
    f = os.path.join(root, d, ".updated")
    with open(f, "w") as out:
        out.write("# This file was created by systemd-update-done. Its only purpose is to hold a\n"
                  "# timestamp of the time this directory was updated. See man:systemd-update-done.service(8).\n"
                  f"TIMESTAMP_NSEC={ns}\n")
    os.utime(f, ns=(ns, ns))
print("stamped /etc/.updated and /var/.updated with /usr's mtime", ns)
PY
# The shell on two 1 GHz Cortex-A9s with no GPU (measured on the device, 2026-12-02):
#  - Commons/Style.qml turns animations off for CPU-rendered machines only through `hyprctl -j getoption
#    animations:enabled`; under labwc hyprctl is missing and every animation was rasterised in software.
#    Default reduceMotion to true (tested live: the control and notification centres became usable).
#  - omarchy-picker-process confirmed a new picker with `qs ipc … ping` every 0.1 s, each a new Qt process at
#    about 45 % CPU for a second or more, which starved the picker it waited for. Wait for the instance's IPC
#    socket first (a file test), then ping at most every 0.5 s. The picker keeps llvmpipe: its masks need OpenGL.
#  - omarchy-auto-brightness status/available is a Python program (3.5 s of CPU a call) that three shell views run.
#    With no IIO light sensor (in_illuminance_input or _raw, what it looks for) there is none to find: answer as it
#    does, without starting Python. (The accelerometer is an IIO device too, since the rotation work.)
python3 - "$S" <<'PY'
import os, sys
from pathlib import Path
root = Path(sys.argv[1])
def patch(rel, a, b):
    p = root / rel
    s = p.read_text()
    assert s.count(a) == 1, (rel, s.count(a), a[:60])
    p.write_text(s.replace(a, b))
    print("patched", rel)
patch("usr/share/omarchy/shell/Commons/Style.qml",
      "  property bool reduceMotion: false\n",
      "  // J2A: no GPU and no Hyprland to ask (animationsProc), so off from the start.\n"
      "  property bool reduceMotion: true\n")
patch("usr/share/omarchy/bin/omarchy-picker-process",
      """for ((i=0; i<60; i++)); do
  if picker_alive; then ready=true; break; fi
  if ! kill -0 "$child" 2>/dev/null; then break; fi
  sleep 0.1
done""",
      """# J2A: each picker_alive is a whole Qt process; wait for the instance's socket, then ping every 0.5 s.
ipc_sock=$runtime/quickshell/by-pid/$child/ipc.sock
for ((i=0; i<240; i++)); do
  if ! kill -0 "$child" 2>/dev/null; then break; fi
  if [[ -S $ipc_sock ]] && picker_alive; then ready=true; break; fi
  sleep 0.5
done""")
p = root / "usr/bin/omarchy-auto-brightness"
while p.is_symlink():          # absolute links point into the stage, not the container
    t = Path(os.readlink(p))
    p = root / t.relative_to("/") if t.is_absolute() else p.parent / t
print("omarchy-auto-brightness is", p.relative_to(root))
s = p.read_text()
assert s.startswith("#!/bin/sh\n") and s.rstrip().endswith('exec /usr/libexec/arch-ipad-auto-brightness "$@"'), s[:200]
s = s.rstrip()[:-len('exec /usr/libexec/arch-ipad-auto-brightness "$@"')] + '''# J2A: no IIO light sensor: answer status and available as the daemon would, without Python.
j2a_iio=
for j2a_dev in /sys/bus/iio/devices/iio:device*/in_illuminance_input /sys/bus/iio/devices/iio:device*/in_illuminance_raw; do
  [ -e "$j2a_dev" ] && j2a_iio=1
done
if [ -z "$j2a_iio" ]; then
  case "${1:-}" in
    available) exit 1 ;;
    status) echo 'auto-brightness: off | daemon: not running'; exit 1 ;;
  esac
fi
exec /usr/libexec/arch-ipad-auto-brightness "$@"
'''
p.write_text(s)
print("patched usr/bin/omarchy-auto-brightness")
PY
# Process storms measured on the debug boot (2026-12-03, 9,899 execs in 17.5 min; see the case's debug/ session1):
#  - plugins/panels/power/Status.qml ran omarchy-battery-status (0.54 s each) every second, from each instance:
#    2,701 runs. Linux has no battery driver on this board (no /sys/class/power_supply): once a minute.
#  - plugins/menu/Menu.qml evaluates every item's when:/checked: guard in one `bash -lc` per menu (re)load; each load
#    ran the login profile and dozens of checks (omarchy-hw-x86, toggles, a Dell XPS touchpad match, the default
#    browser). Keep the results for 60 s per guard script.
#  - the autostart's udiskie watcher (`sleep 2` forever) and udisks2 (6.5 s of boot): this board has no USB storage.
#  - systemd-tmpfiles-clean (5.8 s): nothing on a RAM overlay lives long enough to need it.
python3 - "$S" <<'STORM'
import sys
from pathlib import Path
root = Path(sys.argv[1])
def patch(rel, pairs):
    p = root / rel
    s = p.read_text()
    for a, b in pairs:
        assert s.count(a) == 1, (rel, s.count(a), a[:60])
        s = s.replace(a, b)
    p.write_text(s)
    print("storm: patched", rel)
patch("usr/share/omarchy/shell/plugins/panels/power/Status.qml", [(
    "  Timer {\n    interval: 1000\n    running: true\n    repeat: true\n    triggeredOnStart: true\n    onTriggered: root.refresh()",
    "  Timer {\n    // J2A: no battery driver; each run is a 0.5 s script on this CPU.\n"
    "    interval: 60000\n    running: true\n    repeat: true\n    triggeredOnStart: true\n    onTriggered: root.refresh()")])
patch("usr/share/omarchy/shell/plugins/menu/Menu.qml", [
    ("  property bool guardsPending: false\n",
     "  property bool guardsPending: false\n"
     "  // J2A: a guard batch costs dozens of processes on a 1 GHz Cortex-A9; reuse its answers for 60 s.\n"
     "  property var guardCache: ({})\n"),
    ("    guardProc.collected = \"\"\n    guardProc.command = [\"bash\", \"-lc\", script]\n",
     "    var cached = root.guardCache[script]\n"
     "    if (cached && Date.now() - cached.at < 60000) {\n"
     "      root.whenResults = cached.when\n"
     "      root.checkedResults = cached.checked\n"
     "      root.disabledResults = cached.disabled\n"
     "      if (root.opened) root.rebuildDisplay()\n"
     "      return\n"
     "    }\n"
     "    guardProc.script = script\n"
     "    guardProc.collected = \"\"\n    guardProc.command = [\"bash\", \"-lc\", script]\n"),
    ("    id: guardProc\n    property string collected: \"\"\n",
     "    id: guardProc\n    property string collected: \"\"\n    property string script: \"\"\n"),
    ("      root.disabledResults = nextDisabled\n      if (root.opened) root.rebuildDisplay()\n",
     "      root.disabledResults = nextDisabled\n"
     "      root.guardCache[guardProc.script] = { at: Date.now(), when: nextWhen, checked: nextChecked, disabled: nextDisabled }\n"
     "      if (root.opened) root.rebuildDisplay()\n"),
])
patch("usr/share/omarchy/default/labwc/autostart", [(
    'for _usb_hub in /sys/bus/usb/devices/usb*; do\n  if [ -e "$_usb_hub" ]; then',
    '# J2A: no USB storage (usb1 is the Wi-Fi chip\'s HSIC port); no udiskie and no `sleep 2` watcher.\n'
    'for _usb_hub in /sys/bus/usb/devices/usb*; do\n  if false && [ -e "$_usb_hub" ]; then')])
STORM
ln -sf /dev/null $S/etc/systemd/system/udisks2.service
ln -sf /dev/null $S/etc/systemd/system/systemd-tmpfiles-clean.timer
# The desktop's first-login output, taken from a booted session (home-seed/home.tgz: ~tablet/.cache with the compiled
# QML and the theme thumbnails, .local/state/omarchy with the applied theme and the migration markers, .config): on a
# RAM overlay every boot was a first login, about a minute of CPU. Local to this image.
if [[ -s /out/home-seed/home.tgz ]]; then
  test -d $S/home/tablet
  tar -xzf /out/home-seed/home.tgz -C $S/home/tablet --numeric-owner -p
  chown -R 1000:1000 $S/home/tablet/.cache $S/home/tablet/.local $S/home/tablet/.config
  echo "home seed: $(tar -tzf /out/home-seed/home.tgz | wc -l) entries into /home/tablet"
fi
# Gestures (the user's choice, 2026-12-03, tried live first): one gesture, one result.
#  - A swipe up from the bottom edge, of any length, opens the app drawer. The overview no longer follows it (in the
#    measuring boot labwc's long-swipe hand-over never reached the drawer: 81 swipes, no far command).
#  - Home opens the overview (it opened the drawer; twice opened the overview).
#  - The drawer's shell call waits up to 10 s for a busy shell instead of 2 s.
python3 - "$S" <<'GESTURE'
import os, sys
from pathlib import Path
root = Path(sys.argv[1])
def real(rel):
    p = root / rel
    while p.is_symlink():
        t = Path(os.readlink(p))
        p = root / t.relative_to("/") if t.is_absolute() else p.parent / t
    return p
def patch(rel, a, b, need=True):
    p = real(rel)
    if not p.exists() and not need:
        return
    s = p.read_text()
    assert s.count(a) == 1, (rel, s.count(a), a[:60])
    p.write_text(s.replace(a, b))
    print("gesture: patched", rel)
for rc in ("usr/share/omarchy/config/labwc/rc.xml", "usr/share/omarchy/labwc-rc.xml", "home/tablet/.config/labwc/rc.xml"):
    patch(rc, 'bottomSwipeOverview="yes"', 'bottomSwipeOverview="no"', need=False)
patch("usr/bin/omarchy-bottom-swipe", "\nexec omarchy-keyboard show\n",
      "\n# J2A: the bottom swipe is the app drawer's; the keyboard opens for text fields by itself.\n"
      "OMARCHY_SHELL_IPC_TIMEOUT=10s exec omarchy-shell omarchy.dock openApps\n")
patch("usr/bin/omarchy-home-button", "\nexec omarchy-shell omarchy.dock apps\n",
      "\n# J2A: Home is the overview's (the bottom swipe opens the drawer).\nexec labwc --overview\n")
GESTURE
# Home as on iOS (the user's choice, 2026-12-04, tried live): one press goes home (the app drawer put away and
# every window minimized, through a new shell IPC call, shell minimizeAllWindows), two presses the overview.
python3 - "$S" <<'HOMEIOS'
import sys
from pathlib import Path

root = Path(sys.argv[1])


def patch(rel, a, b):
    p = root / rel
    s = p.read_text()
    assert s.count(a) == 1, (rel, s.count(a), a[:60])
    p.write_text(s.replace(a, b))
    print("home: patched", rel)


patch("usr/share/omarchy/shell/services/AppLibrary.qml",
      "  function toplevelCount() {\n",
      "  // J2A: Home's single press (omarchy-home-button), as iOS's Home: every window out of the way.\n"
      "  function minimizeAllToplevels() {\n"
      "    var windows = ToplevelManager.toplevels.values\n"
      "    for (var i = 0; i < windows.length; i++) windows[i].minimized = true\n"
      "  }\n\n"
      "  function toplevelCount() {\n")
patch("usr/share/omarchy/shell/shell.qml",
      "    function windowCount(): string {\n",
      "    // J2A: Home goes home, as on iOS: every window minimized (an app comes back from the drawer or the overview).\n"
      "    function minimizeAllWindows(): string {\n"
      "      shell.appLibrary.minimizeAllToplevels()\n"
      "      return \"ok\"\n"
      "    }\n\n"
      "    function windowCount(): string {\n")
p = root / "usr/bin/omarchy-home-button"
while p.is_symlink():
    import os
    t = Path(os.readlink(p))
    p = root / t.relative_to("/") if t.is_absolute() else p.parent / t
s = p.read_text()
tails = ["\n# J2A: Home is the overview's (the bottom swipe opens the drawer).\nexec labwc --overview\n",
         "\nexec labwc --overview\n", "\nexec omarchy-shell omarchy.dock apps\n"]
for a in tails:
    if s.endswith(a):
        s = s[: -len(a)] + (
            "\n# J2A, as iOS's Home: one press goes home (the app drawer put away, every window minimized),\n"
            "# two presses the overview (above).\n"
            "omarchy-shell omarchy.dock closeApps >/dev/null 2>&1 &\n"
            "OMARCHY_SHELL_IPC_TIMEOUT=10s exec omarchy-shell shell minimizeAllWindows >/dev/null 2>&1\n")
        break
else:
    raise SystemExit("omarchy-home-button: unexpected ending")
p.write_text(s)
print("home: patched", p.relative_to(root))
HOMEIOS
# Power: omarchy-powerd darkens only after a successful lock, and with no lock PIN (no installer ran, so no
# /etc/pam.d/omarchy-lock-password) every lock failed and the screen relit ("Unable to lock"). With nothing to lock,
# go dark as an iPad without a passcode does. (No system suspend here: /sys/power/state is empty, CanSuspend "na",
# so the screen stays dark until Power or Home.)
python3 - "$S" <<'NOLOCK'
import sys
from pathlib import Path
p = Path(sys.argv[1]) / "usr/libexec/omarchy-powerd"
s = p.read_text()
a = "                    locked = user is None or self.lock_session(user)\n"
assert s.count(a) == 1
s = s.replace(a, "                    # J2A: no lock PIN was ever set up (no installer ran): with nothing to lock, going dark\n"
                 "                    # is what an iPad without a passcode does, rather than relighting on a failed lock.\n"
                 "                    locked = (user is None or not Path(\"/etc/pam.d/omarchy-lock-password\").exists()\n"
                 "                              or self.lock_session(user))\n")
p.write_text(s)
print("nolock: patched usr/libexec/omarchy-powerd")
NOLOCK
# Settings' Wi-Fi page rebuilt all its rows on every signal reading (a core with 17 networks in range, 2026-12-03,
# tried live: about 10 % of a core on average after): rebuild on a settled change of the network list or state, and
# refresh the signals every 10 s.
python3 - "$S" <<'WIFIPAGE'
import sys
from pathlib import Path

root = Path(sys.argv[1])
p = root / "usr/share/omarchy/shell/settings/WifiPage.qml"
s = p.read_text()


def rep(a, b):
    global s
    assert s.count(a) == 1, (s.count(a), a[:60])
    s = s.replace(a, b)


rep("""  readonly property var rows: {
    var nets = []""", """  // J2A: as a binding over every network, `rows` was rebuilt, and with it every row of the page, on each signal
  // reading: 17 networks in range kept a 1 GHz Cortex-A9 core busy (2026-12-03). Rebuild when a network
  // appears, goes or changes state (Model.wifiStateKey leaves the signal out) once a scan settles, and refresh
  // the signals every 10 s.
  property var rows: []
  readonly property string rowsKey: NetModel.wifiStateKey(status.wifiNetworkObjects || [])
  // A scan reports networks one by one: rebuild once things settle.
  onRowsKeyChanged: rowsSettle.restart()
  Timer { id: rowsSettle; interval: 2000; onTriggered: page.refreshRows() }
  Timer { interval: 10000; running: page.visible; repeat: true; onTriggered: page.refreshRows() }
  // Never under a password prompt: it is inside its network's row, which a new list rebuilds, taking the
  // field, its text and the keyboard's focus with it (2026-12-03). The list catches up when the prompt closes.
  onAskingSsidChanged: if (page.askingSsid === "") page.refreshRows()
  function refreshRows() {
    if (page.askingSsid !== "") return
    var next = page.computeRows()
    if (JSON.stringify(next) !== JSON.stringify(page.rows)) page.rows = next
  }
  function computeRows() {
    var nets = []""")
rep("  Component.onCompleted: scan(true)\n", "  Component.onCompleted: { scan(true); page.refreshRows() }\n")
p.write_text(s)
print("patched", p.relative_to(root))
WIFIPAGE
# The app drawer took about 9 s to open (2026-12-03): each open rescanned every icon theme (iconIndexScan, `find`)
# and re-ran the menu guards. On a read-only root nothing is installed during a session: one icon scan per session,
# and guard answers kept 5 min (toggle ticks in the drawer's Actions may lag that long). Tried live: about 3 s.
python3 - "$S" <<'DRAWER'
import sys
from pathlib import Path
root = Path(sys.argv[1])
p = root / "usr/share/omarchy/shell/services/AppLibrary.qml"; s = p.read_text()
a = "  function refreshIcons() {\n    if (iconIndexScan.running) root.iconRescanQueued = true\n"
assert s.count(a) == 1
p.write_text(s.replace(a, "  // J2A: a read-only root installs nothing during a session; one icon scan is enough.\n"
                          "  property bool iconsScannedOnce: false\n  function refreshIcons() {\n"
                          "    if (root.iconsScannedOnce) return\n    root.iconsScannedOnce = true\n"
                          "    if (iconIndexScan.running) root.iconRescanQueued = true\n"))
p = root / "usr/share/omarchy/shell/plugins/menu/Menu.qml"; s = p.read_text()
a = "Date.now() - cached.at < 60000"
assert s.count(a) == 1
p.write_text(s.replace(a, "Date.now() - cached.at < 300000"))
print("drawer: patched AppLibrary.qml, Menu.qml")
DRAWER
# The drawer in one piece (2026-12-04, tried live): laid out from the screen rather than its unmapped window (which
# re-laid every page 3-4 times an open), opaque below the bar, whole from its first frame; the wallpaper opaque.
# Per open: 2.2 s -> 0.35 s of the shell's main thread, first frame 2.4 s -> 0.6 s, labwc 96 -> ~13 ticks.
python3 /out/j2a-shell/drawer-fast.py $S
# Rotation (2026-12-04): the LIS331DLH on I2C2 feeds iio-sensor-proxy and omarchy-a's rotation daemon, which on this
# board picks simpledrm's mode (upright 1536x2048 or the scanout's own 2048x1536) and flip instead of a labwc
# transform (pixman turning every frame cost ~3x a frame, measured), and turns touch with a libinput matrix.
python3 /out/j2a-rotate/rotate-patch.py $S
# The lock's hidden wallpaper copy was sized to the screen and decoded the WebP again on every turn (5.5 s of the
# image loader's CPU); on a tablet it and the lock view now share one square decode (0.4 s of shell CPU a turn).
python3 /out/j2a-rotate/lock-square.py $S
# The side switch locks rotation (the user's choice, 2026-12-04, tried live), through omarchy-rotation-lock's file;
# ~/.config/omarchy/side-switch = "mute" gives it back to the mute.
python3 /out/j2a-rotate/side-switch.py $S
install -Dm644 /out/j2a-rotate/j2a-rotate.conf $S/usr/lib/tmpfiles.d/j2a-rotate.conf
# --- every J2A image (j2a-base/) ---
#  - j2a-usbnet: 169.254.77.2 on usb0, so the computer on the cable reaches SSH (it takes a 169.254 address itself).
#    orchard-usb-network is masked: it needs Orchard's busybox udhcpd, absent here, and failed on every reconnect.
#  - j2a-usb-indicator: a notification when the USB link comes up or drops (a loose connector is otherwise invisible).
#  - No audio hardware has a driver yet: PipeWire and WirePlumber are masked for the user (wireplumber alone used
#    18 s of CPU in an 11 min session, 2026-12-03).
install -m 0755 /out/j2a-base/j2a-usb-indicator $S/usr/lib/j2a/
install -m 0644 /out/j2a-base/j2a-usbnet.service /out/j2a-base/j2a-usb-indicator.service $S/usr/lib/systemd/system/
for u in j2a-usbnet j2a-usb-indicator; do
  ln -sf /usr/lib/systemd/system/$u.service $S/etc/systemd/system/multi-user.target.wants/$u.service
done
ln -sf /dev/null $S/etc/systemd/system/orchard-usb-network.service
#  - The backlight: omarchy-powerd restores /var/lib/omarchy-powerd/brightness and uses full brightness without it,
#    and the RAM overlay loses it at power-off. Full (2047) cost about 1.5 A from the battery, 5.5 W of heat, and the
#    iPad drained 1.2 A on USB; at 40 % it charged (+0.23 A), measured with the gauge on 2026-12-03. Seed 40 %.
install -d -m 0755 $S/var/lib/omarchy-powerd
echo 819 > $S/var/lib/omarchy-powerd/brightness
install -d -m 0755 $S/etc/systemd/user
for u in pipewire.service pipewire.socket pipewire-pulse.service pipewire-pulse.socket wireplumber.service; do
  ln -sf /dev/null $S/etc/systemd/user/$u
done
#  - The GPU (2026-12-03: the SGX543MP4 runs Apple's iOS 8.4.1 A5 microkernel under apple-sgx; its 2D engine draws):
#    j2a-gpu loads gpu-sched, drm_dma_helper and apple-sgx from the matching kernel build (kit/build/gpu-modules/
#    j2a-omarchy, or j2a-omarchydbg for J2A_DEBUG=1) before the desktop, with the firmware from gpu-seed/ (made by the
#    case's gpu/extract-sgx543.py; Apple's, local to this image). It runs only with j2a.gpu=1 on the command line:
#    the driver keeps the GPU's clocks on and nothing powers it down yet.
#    labwc stays on simpledrm's card0: a client on apple-sgx's card1 makes it refuse to restart its microkernel.
kmods=/gpumods/j2a-omarchy; [[ $J2A_DEBUG == 1 ]] && kmods=/gpumods/j2a-omarchydbg
if [[ -s /out/gpu-seed/sgx543.fw && -f $kmods/apple-sgx.ko ]]; then
  install -d -m 0755 $S/usr/lib/firmware/apple $S/usr/lib/j2a/gpu
  install -m 0644 /out/gpu-seed/sgx543.fw $S/usr/lib/firmware/apple/sgx543.fw
  install -m 0644 $kmods/gpu-sched.ko $kmods/drm_dma_helper.ko $kmods/apple-sgx.ko $S/usr/lib/j2a/gpu/
  install -m 0755 /out/j2a-base/j2a-gpu-load $S/usr/lib/j2a/
  install -m 0644 /out/j2a-base/j2a-gpu.service $S/usr/lib/systemd/system/
  ln -sf /usr/lib/systemd/system/j2a-gpu.service $S/etc/systemd/system/multi-user.target.wants/j2a-gpu.service
  python3 - "$S" <<'GPU'
import sys
from pathlib import Path
p = Path(sys.argv[1]) / "usr/libexec/arch-ipad-login-session"
s = p.read_text()
a = "export WLR_RENDERER=pixman "
assert s.count(a) == 1
p.write_text(s.replace(a, "# J2A: the desktop on simpledrm (card0); apple-sgx's card1 stays free for its microkernel.\n"
                          "export WLR_DRM_DEVICES=/dev/dri/card0\n" + a))
print("gpu: labwc pinned to card0")
GPU
  echo "gpu: firmware $(sha256sum $S/usr/lib/firmware/apple/sgx543.fw | cut -c1-16), modules from $kmods"
fi
# --- the measuring boot (J2A_DEBUG=1): logs for finding where the time goes, pulled over SSH on the USB cable ---
#  - j2a-debugd: CPU per process, pressure, memory, interrupts and the kernel's J2A counters every 5 s, every touch
#    down/up with its delivery lag, and markers (/usr/lib/j2a/mark TEXT), in /run/j2a-debug;
#  - /usr/lib/j2a/debug-bundle: a tar.gz of every log on stdout (tools/pull-debug.sh runs it over SSH);
#  - the shell with Qt's scene-graph timings and QML disk-cache messages; labwc with -d into its own log.
if [[ $J2A_DEBUG == 1 ]]; then
  install -m 0755 /out/j2a-debug/j2a-debugd /out/j2a-debug/debug-bundle /out/j2a-debug/mark $S/usr/lib/j2a/
  install -m 0644 /out/j2a-debug/j2a-debugd.service $S/usr/lib/systemd/system/
  ln -sf /usr/lib/systemd/system/j2a-debugd.service $S/etc/systemd/system/multi-user.target.wants/j2a-debugd.service
  python3 - "$S" <<'DBG'
import sys
from pathlib import Path
root = Path(sys.argv[1])
def patch(rel, a, b):
    p = root / rel
    s = p.read_text()
    assert s.count(a) == 1, (rel, s.count(a), a[:60])
    p.write_text(s.replace(a, b))
    print("debug: patched", rel)
patch("usr/share/omarchy/default/labwc/autostart",
      'qs -p "$OMARCHY_PATH/shell/shell.qml" > "$XDG_RUNTIME_DIR/omarchy-shell.log" 2>&1 &',
      "QSG_RENDER_TIMING=1 QSG_INFO=1 QT_LOGGING_RULES='qt.scenegraph.time.*=true;qt.scenegraph.general=true;"
      "qt.qml.diskcache=true' \\\n  "
      'qs -p "$OMARCHY_PATH/shell/shell.qml" > "$XDG_RUNTIME_DIR/omarchy-shell.log" 2>&1 &')
patch("usr/libexec/arch-ipad-login-session",
      "  /usr/bin/labwc -m || true",
      '  /usr/bin/labwc -m -d 2>"$XDG_RUNTIME_DIR/labwc-debug.log" || true')
DBG
fi
# --- Firefox (2026-12-04, measured on the iPad from launch, 75 s) ---
#  - Defaults for two A9 cores and 1 GB (j2a-firefox/fx-prefs.py, AutoConfig): 70-76 s of CPU and 11 processes on a
#    first start, now 53-56 s and 7, ~280 MiB less resident.
#  - A clean profile (j2a-firefox/fx-seed.tgz, made offline by fx-seed.sh on the iPad, nothing browsed; keys,
#    logins, cookies, session and telemetry state removed) with its startup cache: the RAM overlay made every
#    boot's first Firefox start a new profile. 55 -> 48 s of CPU. Local to this image.
python3 /out/j2a-firefox/fx-prefs.py $S
if [[ -s /out/j2a-firefox/fx-seed.tgz ]]; then
  tar -xzf /out/j2a-firefox/fx-seed.tgz -C $S/home/tablet --numeric-owner
  chown -R 1000:1000 $S/home/tablet/.config/mozilla $S/home/tablet/.cache/mozilla
  echo "firefox seed: $(sed -n 's/^Default=//p' $S/home/tablet/.config/mozilla/firefox/installs.ini)"
fi
# --- the shell's QML, compiled ahead (2026-12-04) ---
# Quickshell loads its config as qs:@ URLs, which Qt's disk cache refuses ("File has to be a local file."): every
# start compiled ~110 files again, ~8-16 s of the QML loader thread. qs-unitcache (a Qt unit-cache hook, preloaded
# into qs only) serves qmlcachegen's bytecode for every file under the shell (qs:@ and file:// alike), each valid
# while its source keeps the mtime it was compiled with. Shell IPC up 20-29 s -> ~6 s after a restart, on the iPad.
# This runs last among the shell's patches: a file patched after it would just be compiled at run time again.
# Also QS_DISABLE_FILE_WATCHER and QS_NO_RELOAD_POPUP, as omarchy-launch-shell sets them: the root is read-only.
install -d -m 0755 $S/usr/lib/j2a/qs-units
install -m 0755 /out/qs-unitcache/libqs-unitcache.so $S/usr/lib/j2a/libqs-unitcache.so
install -m 0755 /out/qs-unitcache/compile-shell.sh $S/tmp/j2a-compile-shell.sh
QMLC_LOG=/tmp/j2a-qmlcachegen.log chroot $S /bin/bash /tmp/j2a-compile-shell.sh /usr/share/omarchy/shell /usr/lib/j2a/qs-units
rm -f $S/tmp/j2a-compile-shell.sh $S/tmp/j2a-qmlcachegen.log
echo "qs-units: $(find $S/usr/lib/j2a/qs-units -type f | wc -l) files, $(du -sh $S/usr/lib/j2a/qs-units | cut -f1)"
(( $(find $S/usr/lib/j2a/qs-units -type f | wc -l) > 100 ))
python3 - "$S" <<'UNITS'
import sys
from pathlib import Path
p = Path(sys.argv[1]) / "usr/share/omarchy/default/labwc/autostart"
s = p.read_text()
a = 'qs -p "$OMARCHY_PATH/shell/shell.qml" > "$XDG_RUNTIME_DIR/omarchy-shell.log" 2>&1 &'
assert s.count(a) == 1
# Only a prefix: the measuring boot's block may already continue an earlier line into this one.
p.write_text(s.replace(a, "LD_PRELOAD=/usr/lib/j2a/libqs-unitcache.so QS_UNITCACHE_SRC=\"$OMARCHY_PATH/shell\" "
                          "QS_UNITCACHE_DIR=/usr/lib/j2a/qs-units QS_DISABLE_FILE_WATCHER=1 QS_NO_RELOAD_POPUP=1 \\\n  " + a))
print("qs-units: autostart preloads qs-unitcache")
UNITS
install -d -m 0755 $S/etc/orchard
cat > $S/etc/orchard/j2a-image.json <<EOF
{"board": "j2a", "kind": "experimental bring-up root, hand-built (not orchard build)", "debug": $J2A_DEBUG,
 "root": "/dev/applesftl0p3 read-only + tmpfs overlay (initramfs j2a.root=)",
 "source": "omarchy-a base + release/public_root.build, armv7h", "date": "$(date -u +%F)"}
EOF
python3 -c "import json; json.load(open('$S/etc/orchard/j2a-image.json'))"
echo "stage: $(du -sh --apparent-size $S | cut -f1) apparent, $(find $S -xdev | wc -l) entries"
# --- the filesystem, as orchard's boot/root-image recipe makes it ---
cat > /work/mke2fs.conf <<'EOF'
[defaults]
	base_features = sparse_super,large_file,filetype,resize_inode,dir_index,ext_attr
	default_mntopts = acl,user_xattr
	enable_periodic_fsck = 0
	blocksize = 4096
	inode_size = 256
	inode_ratio = 16384
[fs_types]
	ext4 = {
		features = has_journal,extent,huge_file,flex_bg,metadata_csum,metadata_csum_seed,64bit,dir_nlink,extra_isize,orphan_file
	}
EOF
rm -f /work/root.img
MKE2FS_CONFIG=/work/mke2fs.conf mke2fs -q -F -t ext4 -b $BLOCK -m 0 -L root \
  -E nodiscard,lazy_itable_init=0,lazy_journal_init=0 -d $S /work/root.img $BLOCKS
e2fsck -fn /work/root.img
python3 - <<'PY'
import json, re, subprocess
text = subprocess.run(['dumpe2fs', '/work/root.img'], check=True, capture_output=True, text=True).stdout
total = int(re.search(r'^Block count:\s+(\d+)', text, re.M)[1]); free = int(re.search(r'^Free blocks:\s+(\d+)', text, re.M)[1])
frees = []
for line in re.findall(r'^\s+Free blocks: (.*)$', text, re.M):
    for part in filter(None, (p.strip() for p in line.split(','))):
        a, _, b = part.partition('-'); frees.append((int(a), int(b or a)))
frees.sort(); used, at = [], 0
for a, b in frees:
    if a > at: used.append([at, a - at])
    at = b + 1
if at < total: used.append([at, total - at])
n = sum(c for _, c in used)
assert n == total - free, (n, total, free)
json.dump({'format': 1, 'block_size': 4096, 'blocks': total, 'used_blocks': n, 'ranges': used}, open('/out/omarchy-j2a-root.map.json', 'w'))
print(f'blocks {total}, used {n} ({n*4096/2**30:.2f} GiB) in {len(used)} ranges; features:',
      re.search(r'^Filesystem features:\s+(.*)$', text, re.M)[1])
PY
# The image stays in the Docker volume (omarchy-j2a-stage:/root.img): Docker Desktop's file sharing cannot keep it
# sparse on the Mac. kit/omarchy-build/write-root.sh streams its used ranges from there.
sha256sum /work/root.img | sed 's|/work/root.img|omarchy-j2a-root.img|' > /out/omarchy-j2a-root.img.sha256
cat /out/omarchy-j2a-root.img.sha256
rm -rf /work/stage
SH
