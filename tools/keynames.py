"""tools/keynames.py — how a key is written for people: the cheatsheet (SUPER+/,
hypr/scripts/keybinds.sh) and Settings → Keyboard both show keys with it."""

KEY_NAMES = {"left": "←", "right": "→", "up": "↑", "down": "↓", "Return": "Enter", "space": "Space",
             "ESCAPE": "Esc", "Escape": "Esc", "period": ".", "comma": ",", "equal": "=", "minus": "-",
             "slash": "/", "backslash": "\\", "semicolon": ";", "apostrophe": "'", "grave": "`",
             "bracketleft": "[", "bracketright": "]", "Print": "PrtSc", "BackSpace": "Backspace",
             "mouse:272": "Left drag", "mouse:273": "Right drag", "mouse_down": "Scroll ↓", "mouse_up": "Scroll ↑",
             "switch:on:Lid Switch": "Lid closed",
             "XF86AudioRaiseVolume": "Vol +", "XF86AudioLowerVolume": "Vol −", "XF86AudioMute": "Mute key",
             "XF86MonBrightnessUp": "Brightness +", "XF86MonBrightnessDown": "Brightness −",
             "XF86AudioMicMute": "Mic mute key", "XF86AudioNext": "Next key", "XF86AudioPrev": "Prev key",
             "XF86AudioPlay": "Play key", "XF86AudioPause": "Pause key", "XF86Sleep": "Sleep key"}


def key_name(key):
    """A key as Hyprland names it ('Return', 'q', 'XF86AudioMute') → as people read it."""
    return KEY_NAMES.get(key, key.upper() if len(key) == 1 else key)
