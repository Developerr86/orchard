#!/usr/bin/python3
"""J2A: the app drawer in one piece, and cheaper frames for labwc (tried live 2026-12-04). Usage: drawer-fast.py ROOT

Measured on the iPad (open/close over IPC, drawerprobe.py), per open: 2.2 s of the shell's main thread -> 0.35 s,
first frame 2.4 s -> 0.6 s, labwc 96 -> 11-15 ticks of CPU.
  1. Layout from the screen, not the window: the drawer's window is unmapped while closed and reported 0, then a part
     size, as it mapped, and every step re-laid all pages and tiles (phone, then pad: 3-4 rebuilds an open).
  2. Software desktop: the drawer's window starts below the bar (a top inset) and is opaque, so labwc draws nothing
     under it (it composited the wallpaper and the desktop under a full-screen translucent surface every frame).
  3. Software desktop: no transparent first frames and no fade: the first frame is the whole drawer; closing unmaps
     at once, without a last emptied frame.
  4. The wallpaper's window is opaque (black under the image): labwc copies it instead of blending it over a
     cleared screen, every frame of the desktop (about 20 % of labwc's time per full-screen frame).
"""
import sys
from pathlib import Path
root = Path(sys.argv[1])
SHELL = root / "usr/share/omarchy/shell"


def rep(rel, a, b):
    p = SHELL / rel
    s = p.read_text()
    assert s.count(a) == 1, (rel, s.count(a), a[:70])
    p.write_text(s.replace(a, b))


L, O, B = "launcher/Launcher.qml", "Ui/OverlayWindow.qml", "plugins/background/Background.qml"
# 1
rep(L, "  readonly property real screenWidth: panel.width\n  readonly property real screenHeight: panel.height\n",
    "  // J2A: the layout follows the screen, not the window. The window is\n"
    "  // unmapped while closed and reports 0, then a part size, as it maps:\n"
    "  // each step re-laid every page and tile (about 1.5 s an open here).\n"
    "  readonly property var layoutScreen: panel.screen || (Quickshell.screens.length > 0 ? Quickshell.screens[0] : null)\n"
    "  readonly property real screenWidth: layoutScreen ? layoutScreen.width : panel.width\n"
    "  readonly property real screenHeight: layoutScreen ? layoutScreen.height - (root.gpu ? 0 : barStrip) : panel.height\n")
# 2
rep(O, "  property bool shown: false\n",
    "  property bool shown: false\n"
    "  // J2A: a window that starts this far below the top (the bar's strip),\n"
    "  // so an opaque one need not leave a hole for the bar.\n"
    "  property int topInset: 0\n"
    "  // Hold the first frames transparent (for Hyprland's late scale). J2A's\n"
    "  // labwc knows the scale up front: a window may show its first frame.\n"
    "  property bool holdFirstFrames: true\n")
rep(O, "    && width === targetScreen.width && height === targetScreen.height\n",
    "    && width === targetScreen.width && height === targetScreen.height - topInset\n")
rep(O, "  anchors { top: true; left: true; bottom: true; right: true }\n",
    "  anchors { top: true; left: true; bottom: true; right: true }\n  margins.top: topInset\n")
rep(O, "    value: window.contentRevealed ? 1 : 0\n",
    "    value: window.contentRevealed || !window.holdFirstFrames ? 1 : 0\n")
rep(L, "  readonly property int barInset: Style.bar.sizeHorizontal\n",
    "  // J2A (software): the window itself starts below the bar (topInset) and is\n"
    "  // opaque, so labwc draws nothing under it; nothing inside is offset.\n"
    "  readonly property int barStrip: Style.bar.sizeHorizontal\n"
    "  readonly property int barInset: root.gpu ? barStrip : 0\n")
rep(L, "    shown: root.mapped\n    WlrLayershell.namespace: \"omarchy-dock-apps\"\n",
    "    shown: root.mapped\n    WlrLayershell.namespace: \"omarchy-dock-apps\"\n"
    "    topInset: root.gpu ? 0 : root.barStrip\n"
    "    holdFirstFrames: root.gpu\n"
    "    color: root.gpu ? \"transparent\" : Commons.Color.menu.background\n")
# 3
rep(L, """    onContentRevealedChanged: if (contentRevealed && root.opened) {
      root.reveal = 0
      // Under a finger the reveal is the finger's (follow()).
      if (!root.following) revealIn.restart()
""", """    onContentRevealedChanged: if (contentRevealed && root.opened) {
      // J2A (software): already shown whole, from the first frame (open()).
      if (root.gpu) {
        root.reveal = 0
        // Under a finger the reveal is the finger's (follow()).
        if (!root.following) revealIn.restart()
      }
""")
rep(L, "    revealOut.stop()\n    root.opened = true\n",
    "    revealOut.stop()\n    root.opened = true\n"
    "    // J2A (software): no fade; the first frame is the whole launcher.\n"
    "    if (!root.gpu && !root.following) root.reveal = 1\n")
rep(L, """    if (root.searching) Qt.inputMethod.hide()
    revealIn.stop()
    revealOut.restart()
""", """    if (root.searching) Qt.inputMethod.hide()
    revealIn.stop()
    // J2A (software): unmap at once, without a last emptied frame.
    if (!root.gpu) {
      revealOut.stop()
      root.reveal = 0
      root.mapped = false
      return
    }
    revealOut.restart()
""")
# 4
rep(B, """      visible: !root.suspended
      anchors { top: true; bottom: true; left: true; right: true }

      color: "transparent"
""", """      visible: !root.suspended
      anchors { top: true; bottom: true; left: true; right: true }

      // J2A: opaque, so labwc copies the wallpaper instead of blending it.
      color: "black"
""")
print("drawer-fast: patched Launcher.qml, OverlayWindow.qml, Background.qml")
