#!/usr/bin/python3
"""J2A: turn the picture in the kernel's screen copy, not in labwc.

python3 rotate-patch.py ROOT patches ROOT/usr/libexec/arch-ipad-rotate-output (omarchy-a's rotation daemon). The
daemon asks labwc for an output transform, which pixman then applies to every frame: on the A5X each full frame cost
about three times as much (measured 2026-12-04). simpledrm here offers the panel upright (1536x2048, the preferred
mode) and in the scanout's own shape (2048x1536), and its flip parameter turns either a further 180 degrees. So the
daemon picks the mode and the flip instead, labwc keeps transform normal, and the touch digitizer (portrait, like
the upright mode) follows through a libinput calibration matrix in the user's labwc rc.xml.

With the upright copy turned 90 (fbcon's rotate:1), the scanout's own shape unturned has Home on the left: the
tablet turned clockwise from portrait, which iio-sensor-proxy calls left-up.
"""
import sys
from pathlib import Path

p = Path(sys.argv[1]) / "usr/libexec/arch-ipad-rotate-output"
s = p.read_text()
assert "J2A_FLIP" not in s, "already patched"

code = '''
# --- J2A (iPad3,3): the turn in simpledrm's copy, not in labwc (j2a-rotate/rotate-patch.py) ---
J2A_FLIP = Path('/sys/module/simpledrm/parameters/flip')
# orientation -> (the scanout's own shape, flip, libinput calibration matrix for the portrait digitizer)
J2A_TURNS = {
    'normal': (False, False, '1 0 0 0 1 0'),
    'bottom-up': (False, True, '-1 0 1 0 -1 1'),
    'left-up': (True, False, '0 -1 1 1 0 0'),
    'right-up': (True, True, '0 1 0 -1 0 1'),
}
J2A_MARK = '<!-- J2A rotation: the digitizer follows the picture (arch-ipad-rotate-output) -->'


def j2a_touch(matrix):
    rc = Path(os.environ.get('XDG_CONFIG_HOME', str(Path.home() / '.config'))) / 'labwc/rc.xml'
    s = rc.read_text()
    block = (f'  {J2A_MARK}\\n  <libinput>\\n    <device category="touch">\\n'
             f'      <calibrationMatrix>{matrix}</calibrationMatrix>\\n    </device>\\n  </libinput>\\n')
    if J2A_MARK in s:
        start = s.index('  ' + J2A_MARK)
        end = s.index('</libinput>\\n', start) + len('</libinput>\\n')
        new = s[:start] + block + s[end:]
    else:
        end = s.rindex('</labwc_config>')
        new = s[:end] + block + s[end:]
    if new == s:
        return
    staging = rc.with_suffix('.j2a-new')
    staging.write_text(new)
    staging.replace(rc)
    subprocess.run(['labwc', '--reconfigure'], check=True, timeout=5)


def j2a_apply(value):
    """None where simpledrm has no flip or no second shape (then labwc turns the picture, as upstream)."""
    if not J2A_FLIP.exists():
        return None
    outputs = [o for o in json.loads(subprocess.check_output(['wlr-randr', '--json'], text=True, timeout=3))
               if o.get('enabled')]
    name = internal_output([o['name'] for o in outputs])
    output = next((o for o in outputs if o['name'] == name), None)
    if output is None:
        return False
    modes = output.get('modes', [])
    upright = next((m for m in modes if m.get('preferred')), None)
    if upright is None:
        return None
    own = next((m for m in modes if (m['width'], m['height']) == (upright['height'], upright['width'])), None)
    if own is None:
        return None
    shape, flip, matrix = J2A_TURNS[value]
    want = own if shape else upright
    current = next((m for m in modes if m.get('current')), None)
    if current is None or (current['width'], current['height']) != (want['width'], want['height']) \\
            or output.get('transform', 'normal') != 'normal':
        subprocess.run(['wlr-randr', '--output', name, '--mode', f"{want['width']}x{want['height']}",
                        '--transform', 'normal'], check=True, timeout=4)
    J2A_FLIP.write_text('Y\\n' if flip else 'N\\n')
    j2a_touch(matrix)
    print(f"rotation applied: {name} {value} -> {want['width']}x{want['height']}"
          f"{' flipped' if flip else ''}", flush=True)
    return True
# --- end J2A ---

'''
anchor = "\ndef apply(value, speaker_transform=None):\n"
assert s.count(anchor) == 1
s = s.replace(anchor, "\n" + code + anchor.lstrip("\n") +
              "    j2a = j2a_apply(value)\n    if j2a is not None:\n        return j2a\n", 1)
p.write_text(s)
print("patched", p)
