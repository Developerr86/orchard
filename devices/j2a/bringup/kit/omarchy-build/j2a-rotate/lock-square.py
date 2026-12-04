#!/usr/bin/python3
"""J2A: the lock screen's wallpaper decoded once for both orientations.

python3 lock-square.py ROOT. The lock service keeps the wallpaper decoded ahead of a lock, at the screen's width and
height (plugins/lock/Service.qml), and the lock view asks for the same size so the decode is shared. Turning the
screen swaps width and height, and the hidden copy decoded the WebP again: 5.5 s of the image loader's CPU per turn
on the A5X (measured 2026-12-04). On a tablet (OMARCHY_TOUCH_MODE=1, as the desktop wallpaper already does) both
ask for a square of the longer edge instead.
"""
import sys
from pathlib import Path

lock = Path(sys.argv[1]) / "usr/share/omarchy/shell/plugins/lock"
p = lock / "Service.qml"
s = p.read_text()
a = """      sourceSize.width: modelData.width
      sourceSize.height: modelData.height
      fillMode: Image.PreserveAspectCrop
      asynchronous: true
      cache: true"""
b = """      // J2A: on a tablet one square decode serves both orientations, so turning the screen does not decode the
      // wallpaper again (LockView asks for the same size).
      readonly property int squareEdge: Quickshell.env("OMARCHY_TOUCH_MODE") === "1" ? Math.max(modelData.width, modelData.height) : 0
      sourceSize.width: squareEdge || modelData.width
      sourceSize.height: squareEdge || modelData.height
      fillMode: Image.PreserveAspectCrop
      asynchronous: true
      cache: true"""
assert s.count(a) == 1, "Service.qml"
p.write_text(s.replace(a, b))
p = lock / "LockView.qml"
s = p.read_text()
a = "      decodeSize: Qt.size(width, height)\n"
b = ("      // J2A: the lock service's square decode on a tablet (plugins/lock/Service.qml), either way up.\n"
     "      decodeSize: Quickshell.env(\"OMARCHY_TOUCH_MODE\") === \"1\" ? Qt.size(Math.max(width, height), Math.max(width, height)) : Qt.size(width, height)\n")
assert s.count(a) == 1, "LockView.qml"
p.write_text(s.replace(a, b))
print("lock-square: patched", lock)
