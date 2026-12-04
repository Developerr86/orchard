#!/usr/bin/python3
"""J2A: the side switch locks rotation, as iOS's "Use Side Switch to: Lock Rotation".

python3 side-switch.py ROOT patches ROOT/usr/libexec/omarchy-mute-switch, which follows the side switch (gpio-keys'
KEY_MUTE, held while the switch is on) and mutes the output with it. Here the switch's position sets omarchy's
rotation lock instead: the file omarchy-rotation-lock keeps (~/.config/omarchy/rotation-lock), which the rotation
daemon, the control centre's toggle and the Display page already read. Switch on (orange showing) = locked. A move
shows the OSD; the session's start applies the position quietly. ~/.config/omarchy/side-switch containing "mute"
gives the switch back to the mute. (The user's choice, 2026-12-04. Also: with no PipeWire in this session the mute
failed and was retried every 2 s, a wpctl and its error each time.)
"""
import sys
from pathlib import Path

p = Path(sys.argv[1]) / "usr/libexec/omarchy-mute-switch"
s = p.read_text()
assert "J2A side switch" not in s, "already patched"

code = '''

# --- J2A side switch (j2a-rotate/side-switch.py): rotation lock unless ~/.config/omarchy/side-switch says mute ---
def config_dir():
    return Path(os.environ.get('XDG_CONFIG_HOME', str(Path.home() / '.config'))) / 'omarchy'


def switch_role():
    try:
        return 'mute' if (config_dir() / 'side-switch').read_text().strip() == 'mute' else 'rotation'
    except OSError:
        return 'rotation'


def set_rotation_lock(locked, quiet):
    """Lock or unlock rotation as omarchy-rotation-lock does; with the OSD unless QUIET."""
    lock = config_dir() / 'rotation-lock'
    try:
        if locked:
            lock.parent.mkdir(parents=True, exist_ok=True)
            lock.touch()
        else:
            lock.unlink(missing_ok=True)
    except OSError as error:
        log(f'{lock}: {error}')
        return False
    if not quiet:
        message = 'Rotation locked' if locked else 'Rotation unlocked'
        payload = '{"icon":"\\U000f033e","message":"%s","value":"","progressText":"","max":"100","duration":""}' % message
        try:
            subprocess.Popen(['omarchy-shell', '-q', 'shell', 'summon', 'omarchy.osd', payload],
                             stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        except OSError as error:
            log(f'omarchy-shell: {error}')
    return True


def apply_switch(on, quiet):
    if switch_role() == 'mute':
        return set_mute(on, quiet)
    return set_rotation_lock(on, quiet)
# --- end J2A ---
'''
anchor = "\n\ndef flag_path():"
assert s.count(anchor) == 1
s = s.replace(anchor, code + anchor, 1)
old = """                        if set_mute(*action):
                            follower.done(action[0])
                            log('silent: muted' if action[0] else 'ring: unmuted')"""
new = """                        if apply_switch(*action):
                            follower.done(action[0])
                            log(f"switch {'on' if action[0] else 'off'}: {switch_role()}")"""
assert s.count(old) == 1
s = s.replace(old, new, 1)
p.write_text(s)
print("side-switch: patched", p)
