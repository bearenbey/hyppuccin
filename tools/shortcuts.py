"""tools/shortcuts.py — the shortcuts of the desktop (Hyprland), kitty, tmux and
hyppuccin's Neovim commands: their names, their default keys and what they do.

Every default is the app's own key for its own job (DESIGN.md → Stock keys only):
Hyprland's are those of its example config. hyppuccin adds three of its own on the
desktop, the wallpaper picker, the VPN check and the screen reader; its other
actions are here with no key (""), for anyone who wants to give them one. Neovim
keeps its own keys, all of them; hyppuccin's commands there (:Note, :Themes …) and
the plugins' (:Telescope …) have no key until you give one.

rice.toml [shortcuts.desktop], [shortcuts.kitty], [shortcuts.tmux] and
[shortcuts.nvim] hold the keys of each one (name = "keys"); Settings → Shortcuts
changes them there, and `rice apply` draws them into each app: hypr/theme.lua,
kitty/keys.conf, tmux/keys.conf, nvim/lua/hyppuccin/keys.lua. What a desktop
shortcut does lives in hypr/hyprland.lua, which binds them by name; kitty's, tmux's
and Neovim's are here.

Keys are written as people read them (DESIGN.md → Words):
  modifiers and a key, joined by " + "      "Super + Shift + Q", "Ctrl + Alt + Left"
  keys pressed one after another, spaced    "Ctrl + Shift + A M" (kitty), "\\ n" (Neovim)
  more than one for a shortcut: a list      ["XF86AudioPlay", "XF86AudioPause"]
  none, the shortcut is off                 ""
Modifiers are Super, Ctrl, Alt and Shift. A key is a character (Q, 1, /, %, \\) or a
name: Enter, Space, Tab, Esc, Backspace, Delete, Insert, Home, End, PageUp,
PageDown, Left, Right, Up, Down, F1 … F24, Print, Plus; on the desktop also
LeftButton, MiddleButton, RightButton, ScrollUp and ScrollDown. Any other name is
the key's own (XF86AudioMute). On the desktop and in kitty a letter is a key
(Super + Q); in tmux and Neovim it is what it types: R is Shift + r. tmux's keys are
pressed after its prefix; Neovim's work in Normal mode.
"""
import re
import sys
from collections import namedtuple

# name: its key in rice.toml. keys: the default (a tuple when there are several).
# desc: "Group|What it does". do: kitty's action, tmux's command (with bind's options
# first: -r, -T copy-mode), Neovim's command, "drag" for a desktop mouse drag.
Shortcut = namedtuple("Shortcut", "name keys desc do", defaults=("",))
S = Shortcut

APPS = ("desktop", "kitty", "tmux", "nvim")
TITLES = {"desktop": "Desktop", "kitty": "kitty", "tmux": "tmux", "nvim": "Neovim"}

# Hyprland's example config (/usr/share/hypr/hyprland.lua), hyppuccin's three, and
# hyppuccin's actions with no key ("": the tools are in the app drawer too)
DESKTOP = [
    S("terminal", "Super + Q", "Apps|Terminal"),
    S("app_drawer", "Super + R", "Apps|App drawer"),
    S("file_manager", "Super + E", "Apps|File manager"),
    S("settings", "", "Apps|Settings"),
    S("notifications", "", "Apps|Notification centre"),

    S("close_window", "Super + C", "Windows|Close window"),
    S("float", "Super + V", "Windows|Float / tile"),
    S("pseudo_tile", "Super + P", "Windows|Pseudo-tile"),
    S("toggle_split", "Super + J", "Windows|Toggle split"),
    S("focus_left", "Super + Left", "Windows|Focus left"),
    S("focus_right", "Super + Right", "Windows|Focus right"),
    S("focus_up", "Super + Up", "Windows|Focus up"),
    S("focus_down", "Super + Down", "Windows|Focus down"),
    S("drag_move", "Super + LeftButton", "Windows|Drag to move", "drag"),
    S("drag_resize", "Super + RightButton", "Windows|Drag to resize", "drag"),
    S("fullscreen", "", "Windows|Fullscreen"),
    S("window_switcher", "", "Windows|Window switcher"),
    S("move_window_left", "", "Windows|Move window left"),
    S("move_window_right", "", "Windows|Move window right"),
    S("move_window_up", "", "Windows|Move window up"),
    S("move_window_down", "", "Windows|Move window down"),
    S("narrower", "", "Windows|Narrower"),
    S("wider", "", "Windows|Wider"),
    S("shorter", "", "Windows|Shorter"),
    S("taller", "", "Windows|Taller"),

    *[S(f"workspace_{i}", f"Super + {i % 10}", f"Workspaces|Go to workspace {i}") for i in range(1, 11)],
    *[S(f"move_to_workspace_{i}", f"Super + Shift + {i % 10}", f"Workspaces|Move window to workspace {i}")
      for i in range(1, 11)],
    S("scroll_next_workspace", "Super + ScrollDown", "Workspaces|Next workspace with windows"),
    S("scroll_previous_workspace", "Super + ScrollUp", "Workspaces|Previous workspace with windows"),
    S("scratchpad", "Super + S", "Workspaces|Show / hide scratchpad"),
    S("move_to_scratchpad", "Super + Shift + S", "Workspaces|Move window to scratchpad"),

    S("wallpaper", "Super + W", "Tools|Wallpaper picker"),
    S("vpn_check", "Super + D", "Tools|VPN + DNS leak check"),
    S("screenshot_region", "", "Tools|Region screenshot"),
    S("screenshot_window", "", "Tools|Window screenshot"),
    S("screenshot_screen", "", "Tools|Full screenshot"),
    S("screenshot_draw", "", "Tools|Draw on screenshot"),
    S("clipboard_history", "", "Tools|Clipboard history"),
    S("emoji", "", "Tools|Emoji"),
    S("calculator", "", "Tools|Calculator"),
    S("quick_note", "", "Tools|Quick note"),
    S("focus_mode", "", "Tools|Focus mode"),

    S("screen_reader", "Super + Alt + S", "Accessibility|Screen reader on / off"),
    S("on_screen_keyboard", "", "Accessibility|On-screen keyboard: show / hide"),

    S("lock", "", "Session|Lock"),
    S("power_menu", "", "Session|Power menu"),
    S("log_out", "Super + M", "Session|Log out (asks first)"),

    S("volume_up", "XF86AudioRaiseVolume", "Media|Volume up"),
    S("volume_down", "XF86AudioLowerVolume", "Media|Volume down"),
    S("mute", "XF86AudioMute", "Media|Mute"),
    S("mute_mic", "XF86AudioMicMute", "Media|Mute mic"),
    S("play_pause", ("XF86AudioPlay", "XF86AudioPause"), "Media|Play / pause"),
    S("next_track", "XF86AudioNext", "Media|Next track"),
    S("previous_track", "XF86AudioPrev", "Media|Previous track"),
    S("brightness_up", "XF86MonBrightnessUp", "Media|Brightness up"),
    S("brightness_down", "XF86MonBrightnessDown", "Media|Brightness down"),
]

# kitty's own keys (kitty maps them itself: only a moved one is written)
KITTY = [
    S("copy", "Ctrl + Shift + C", "Clipboard|Copy", "copy_to_clipboard"),
    S("paste", "Ctrl + Shift + V", "Clipboard|Paste", "paste_from_clipboard"),

    S("new_split", "Ctrl + Shift + Enter", "Splits|New split", "new_window"),
    S("close_split", "Ctrl + Shift + W", "Splits|Close split", "close_window"),
    S("next_split", "Ctrl + Shift + ]", "Splits|Next split", "next_window"),
    S("previous_split", "Ctrl + Shift + [", "Splits|Previous split", "previous_window"),
    S("move_split_forward", "Ctrl + Shift + F", "Splits|Move split forward", "move_window_forward"),
    S("move_split_backward", "Ctrl + Shift + B", "Splits|Move split backward", "move_window_backward"),
    S("pick_split", "Ctrl + Shift + F7", "Splits|Pick a split", "focus_visible_window"),
    S("swap_split", "Ctrl + Shift + F8", "Splits|Swap with a split", "swap_with_window"),
    S("resize_split", "Ctrl + Shift + R", "Splits|Resize split", "start_resizing_window"),
    S("next_layout", "Ctrl + Shift + L", "Splits|Next layout", "next_layout"),

    S("new_tab", "Ctrl + Shift + T", "Tabs|New tab", "new_tab"),
    S("close_tab", "Ctrl + Shift + Q", "Tabs|Close tab", "close_tab"),
    S("next_tab", "Ctrl + Shift + Right", "Tabs|Next tab", "next_tab"),
    S("previous_tab", "Ctrl + Shift + Left", "Tabs|Previous tab", "previous_tab"),
    S("move_tab_forward", "Ctrl + Shift + .", "Tabs|Move tab forward", "move_tab_forward"),
    S("move_tab_backward", "Ctrl + Shift + ,", "Tabs|Move tab backward", "move_tab_backward"),
    S("rename_tab", "Ctrl + Shift + Alt + T", "Tabs|Rename tab", "set_tab_title"),

    S("new_os_window", "Ctrl + Shift + N", "Windows|New kitty window", "new_os_window"),
    S("fullscreen", "Ctrl + Shift + F11", "Windows|Fullscreen", "toggle_fullscreen"),

    S("font_bigger", "Ctrl + Shift + =", "Text|Bigger text", "change_font_size all +2.0"),
    S("font_smaller", "Ctrl + Shift + -", "Text|Smaller text", "change_font_size all -2.0"),
    S("font_reset", "Ctrl + Shift + Backspace", "Text|Text size back to normal", "change_font_size all 0"),
    S("opacity_more", "Ctrl + Shift + A M", "Text|More opaque", "set_background_opacity +0.1"),
    S("opacity_less", "Ctrl + Shift + A L", "Text|Less opaque", "set_background_opacity -0.1"),
    S("opacity_full", "Ctrl + Shift + A 1", "Text|Fully opaque", "set_background_opacity 1"),
    S("opacity_default", "Ctrl + Shift + A D", "Text|Opacity back to normal", "set_background_opacity default"),

    S("scroll_line_up", "Ctrl + Shift + Up", "Scrolling|Line up", "scroll_line_up smooth"),
    S("scroll_line_down", "Ctrl + Shift + Down", "Scrolling|Line down", "scroll_line_down smooth"),
    S("scroll_page_up", "Ctrl + Shift + PageUp", "Scrolling|Page up", "scroll_page_up"),
    S("scroll_page_down", "Ctrl + Shift + PageDown", "Scrolling|Page down", "scroll_page_down"),
    S("scroll_top", "Ctrl + Shift + Home", "Scrolling|To the top", "scroll_home"),
    S("scroll_bottom", "Ctrl + Shift + End", "Scrolling|To the bottom", "scroll_end"),
    S("previous_prompt", "Ctrl + Shift + Z", "Scrolling|Previous prompt", "scroll_to_prompt -1"),
    S("next_prompt", "Ctrl + Shift + X", "Scrolling|Next prompt", "scroll_to_prompt 1"),
    S("search_scrollback", "Ctrl + Shift + /", "Scrolling|Search the scrollback", "search_scrollback"),
    S("scrollback", "Ctrl + Shift + H", "Scrolling|Scrollback in a pager", "show_scrollback"),
    S("last_output", "Ctrl + Shift + G", "Scrolling|Last command's output", "show_last_command_output"),

    S("open_url", "Ctrl + Shift + E", "Hints|Open a link", "open_url_with_hints"),
    S("pick_path", "Ctrl + Shift + P F", "Hints|Pick a path", "kitten hints --type path --program -"),
    S("pick_hash", "Ctrl + Shift + P H", "Hints|Pick a hash", "kitten hints --type hash --program -"),
    S("pick_line", "Ctrl + Shift + P L", "Hints|Pick a line", "kitten hints --type line --program -"),

    S("command_palette", "Ctrl + Shift + F3", "kitty|Command palette", "command_palette"),
    S("reload_config", "Ctrl + Shift + F5", "kitty|Reload kitty.conf", "load_config_file"),
    S("edit_config", "Ctrl + Shift + F2", "kitty|Edit kitty.conf", "edit_config_file"),
    S("kitty_shell", "Ctrl + Shift + Esc", "kitty|kitty shell", "kitty_shell window"),
    S("unicode_input", "Ctrl + Shift + U", "kitty|Type a Unicode character", "kitten unicode_input"),
    S("reset_terminal", "Ctrl + Shift + Delete", "kitty|Reset the terminal", "clear_terminal reset active"),
]

# tmux's own keys (tmux binds them itself: only a moved one is written)
TMUX = [
    S("prefix", "Ctrl + B", "Prefix|Prefix key"),

    S("split_side", "%", "Panes|Split side by side", "split-window -h"),
    S("split_stacked", '"', "Panes|Split stacked", "split-window"),
    S("pane_left", "Left", "Panes|Go to the pane on the left", "-r select-pane -L"),
    S("pane_right", "Right", "Panes|Go to the pane on the right", "-r select-pane -R"),
    S("pane_up", "Up", "Panes|Go to the pane above", "-r select-pane -U"),
    S("pane_down", "Down", "Panes|Go to the pane below", "-r select-pane -D"),
    S("next_pane", "o", "Panes|Next pane", "select-pane -t :.+"),
    S("last_pane", ";", "Panes|Last pane", "last-pane"),
    S("zoom", "z", "Panes|Zoom pane / back", "resize-pane -Z"),
    S("kill_pane", "x", "Panes|Close pane (asks first)", 'confirm-before -p "kill-pane #P? (y/n)" kill-pane'),
    S("swap_up", "{", "Panes|Swap with the pane before", "swap-pane -U"),
    S("swap_down", "}", "Panes|Swap with the pane after", "swap-pane -D"),
    S("break_pane", "!", "Panes|Pane to its own window", "break-pane"),
    S("pane_numbers", "q", "Panes|Show pane numbers", "display-panes"),
    # as tmux 3.8 has them: a floating pane grows the other way
    S("resize_left", "Ctrl + Left", "Panes|Resize left",
      '-r if-shell -F "#{?floating_pane_flag}" { resize-pane -R -1 } { resize-pane -L -- }'),
    S("resize_right", "Ctrl + Right", "Panes|Resize right", "-r resize-pane -R --"),
    S("resize_up", "Ctrl + Up", "Panes|Resize up",
      '-r if-shell -F "#{?floating_pane_flag}" { resize-pane -D -1 } { resize-pane -U -- }'),
    S("resize_down", "Ctrl + Down", "Panes|Resize down", "-r resize-pane -D --"),
    S("next_layout", "Space", "Panes|Next layout", "next-layout"),

    S("new_window", "c", "Windows|New window", "new-window"),
    S("next_window", "n", "Windows|Next window", "next-window"),
    S("previous_window", "p", "Windows|Previous window", "previous-window"),
    S("last_window", "l", "Windows|Last window", "last-window"),
    *[S(f"window_{i}", str(i), f"Windows|Go to window {i}", f"select-window -t :={i}") for i in range(10)],
    S("rename_window", ",", "Windows|Rename window", 'command-prompt -I "#W" { rename-window "%%" }'),
    S("kill_window", "&", "Windows|Close window (asks first)",
      'confirm-before -p "kill-window #W? (y/n)" kill-window'),
    S("pick_window", "w", "Windows|Pick a window", "choose-tree -Zw"),
    S("find_window", "f", "Windows|Find a window", 'command-prompt { find-window -Z "%%" }'),

    S("detach", "d", "Sessions|Detach", "detach-client"),
    S("pick_session", "s", "Sessions|Pick a session", "choose-tree -Zs"),
    S("rename_session", "$", "Sessions|Rename session", 'command-prompt -I "#S" { rename-session "%%" }'),
    S("next_session", ")", "Sessions|Next session", "switch-client -n"),
    S("previous_session", "(", "Sessions|Previous session", "switch-client -p"),

    S("copy_mode", "[", "Copy and paste|Copy mode", "copy-mode"),
    S("paste", "]", "Copy and paste|Paste", "paste-buffer -p"),

    S("command_prompt", ":", "tmux|Command prompt", "command-prompt"),
    S("list_keys", "?", "tmux|List every key", "list-keys -N"),
]

# hyppuccin's Neovim commands and the plugins' (the cheatsheet's): no key until you
# give one, so every key of Neovim's stays its own (Normal mode)
NVIM = [
    S("dashboard", "", "Commands|Start screen", "Dashboard"),
    S("themes", "", "Commands|Neovim theme", "Themes"),
    S("desktop_theme", "", "Commands|Desktop theme", "Themes!"),
    S("cheatsheet", "", "Commands|Cheatsheet", "Cheatsheet"),

    S("new_note", "", "Notes|New note", "Note"),
    S("today", "", "Notes|Today's note", "Today"),
    S("yesterday", "", "Notes|Yesterday's note", "Yesterday"),
    S("todos", "", "Notes|Open todos", "Todos"),
    S("todo_list", "", "Notes|Todo list", "TodoList"),
    S("find_note", "", "Notes|Find a note", "FindNote"),
    S("search_notes", "", "Notes|Search notes", "SearchNotes"),
    S("quick_notes", "", "Notes|Quick notes", "QuickNotes"),

    S("find_file", "", "Finding|Find file", "Telescope find_files"),
    S("recent_files", "", "Finding|Recent files", "Telescope oldfiles"),
    S("find_word", "", "Finding|Find word", "Telescope live_grep"),
    S("open_buffers", "", "Finding|Open buffers", "Telescope buffers"),
    S("help_pages", "", "Finding|Help pages", "Telescope help_tags"),
    S("file_tree", "", "Finding|File tree", "NvimTreeToggle"),

    S("language_servers", "", "Plugins|Language servers", "Mason"),
    S("plugin_manager", "", "Plugins|Plugin manager", "Lazy"),
]

CATALOGUE = {"desktop": DESKTOP, "kitty": KITTY, "tmux": TMUX, "nvim": NVIM}
BY_NAME = {app: {s.name: s for s in entries} for app, entries in CATALOGUE.items()}


def as_list(keys):
    """A value of rice.toml (a string or a list) → its keys, none for "" (off)."""
    if isinstance(keys, (list, tuple)):
        return [k for k in keys if isinstance(k, str) and k.strip()]
    return [keys] if isinstance(keys, str) and keys.strip() else []


def as_value(keys):
    """Keys → how rice.toml writes them: "" (off), one string, or a list."""
    keys = list(keys)
    return "" if not keys else keys[0] if len(keys) == 1 else keys


def defaults():
    """{app: {name: default keys}}, as rice.toml writes them (lists, not tuples)."""
    return {app: {s.name: list(s.keys) if isinstance(s.keys, tuple) else s.keys for s in entries}
            for app, entries in CATALOGUE.items()}


# ── Reading keys ─────────────────────────────────────────────────────────

MODS = ("Super", "Ctrl", "Alt", "Shift")
_MOD = {"super": "Super", "ctrl": "Ctrl", "control": "Ctrl", "alt": "Alt", "shift": "Shift"}
NAMES = ["Enter", "Space", "Tab", "Esc", "Backspace", "Delete", "Insert", "Home", "End", "PageUp", "PageDown",
         "Left", "Right", "Up", "Down", "Print", "Plus",
         "LeftButton", "RightButton", "MiddleButton", "ScrollUp", "ScrollDown"] + [f"F{i}" for i in range(1, 25)]
_NAME = {n.lower(): n for n in NAMES} | {
    "return": "Enter", "escape": "Esc", "del": "Delete", "pgup": "PageUp", "pgdown": "PageDown",
    "prior": "PageUp", "next": "PageDown", "prtsc": "Print", "←": "Left", "→": "Right", "↑": "Up", "↓": "Down"}
MOUSE = {"LeftButton", "RightButton", "MiddleButton", "ScrollUp", "ScrollDown"}


def parse(keys):
    """"Ctrl + Shift + A M" → [(("Ctrl", "Shift"), "A"), ((), "M")]. ValueError when it
    isn't keys."""
    text = re.sub(r"(?<=[A-Za-z0-9])\+(?=\S)", " + ", keys)   # Ctrl+B and Ctrl+. as well as Ctrl + B
    steps, glue = [], False
    for tok in text.split():
        if tok == "+":
            if not steps or glue:
                raise ValueError(f"“{keys}”: a + without keys around it (the + key is Plus)")
            glue = True
        elif glue:
            steps[-1].append(tok)
            glue = False
        else:
            steps.append([tok])
    if glue or not steps:
        raise ValueError(f"“{keys}” isn't keys")
    out = []
    for *mods, key in steps:
        named = []
        for m in mods:
            if m.lower() not in _MOD:
                raise ValueError(f"“{keys}”: {m} isn't a modifier (Super, Ctrl, Alt or Shift)")
            named.append(_MOD[m.lower()])
        if len(key) > 1:
            key = _NAME.get(key.lower(), key)
        out.append((tuple(m for m in MODS if m in named), key))
    return out


def _canon_step(app, mods, key):
    letter = len(key) == 1 and key.isalpha()
    if app in ("tmux", "nvim"):   # a letter is what it types
        if letter and "Shift" in mods and "Ctrl" not in mods:   # Shift + r types R
            mods, key = tuple(m for m in mods if m != "Shift"), key.upper()
        elif letter and "Ctrl" in mods:
            key = key.upper()
    elif letter:
        key = key.upper()
    return mods, key


def steps_of(app, keys):
    return [_canon_step(app, m, k) for m, k in parse(keys)]


def written(steps):
    """Steps → how rice.toml writes them."""
    return " ".join(" + ".join((*m, k)) for m, k in steps)


def normal(app, keys):
    """keys as rice.toml writes them, whatever their spelling: "ctrl+shift+t" → "Ctrl + Shift + T"."""
    return written(steps_of(app, keys))


def same(app, a, b):
    """Whether two keys are the same keys."""
    try:
        return steps_of(app, a) == steps_of(app, b)
    except ValueError:
        return False


# ── Keys for people (Settings, the cheatsheets) ─────────────────────────

SHOWN = {"Left": "←", "Right": "→", "Up": "↑", "Down": "↓", "Print": "PrtSc", "PageUp": "Page up",
         "PageDown": "Page down", "Plus": "+",
         "LeftButton": "Left drag", "RightButton": "Right drag", "MiddleButton": "Middle click",
         "ScrollUp": "Scroll ↑", "ScrollDown": "Scroll ↓",
         "XF86AudioRaiseVolume": "Vol +", "XF86AudioLowerVolume": "Vol −", "XF86AudioMute": "Mute key",
         "XF86MonBrightnessUp": "Brightness +", "XF86MonBrightnessDown": "Brightness −",
         "XF86AudioMicMute": "Mic mute key", "XF86AudioNext": "Next key", "XF86AudioPrev": "Prev key",
         "XF86AudioPlay": "Play key", "XF86AudioPause": "Pause key", "XF86Sleep": "Sleep key"}


def shown(app, keys):
    """keys as people read them: "Super + ←", "Ctrl + Shift + A, M"; "Off" for none."""
    if not keys:
        return "Off"
    try:
        steps = steps_of(app, keys)
    except ValueError:
        return keys
    out = []
    for mods, key in steps:
        out.append(" + ".join((*mods, SHOWN.get(key, key))))
    plain = all(not m for m, _ in steps)
    return (" " if plain else ", ").join(out)


# ── Keys for the apps ────────────────────────────────────────────────────

SYMBOLS = {".": "period", ",": "comma", "=": "equal", "-": "minus", "/": "slash", "\\": "backslash",
           ";": "semicolon", "'": "apostrophe", "`": "grave", "[": "bracketleft", "]": "bracketright",
           "!": "exclam", "@": "at", "#": "numbersign", "$": "dollar", "%": "percent", "^": "asciicircum",
           "&": "ampersand", "*": "asterisk", "(": "parenleft", ")": "parenright", "_": "underscore",
           "{": "braceleft", "}": "braceright", "|": "bar", ":": "colon", '"': "quotedbl", "<": "less",
           ">": "greater", "?": "question", "~": "asciitilde", "+": "plus"}
HYPR = {"Enter": "Return", "Space": "space", "Esc": "Escape", "Backspace": "BackSpace", "PageUp": "Prior",
        "PageDown": "Next", "Left": "left", "Right": "right", "Up": "up", "Down": "down", "Plus": "plus",
        "LeftButton": "mouse:272", "RightButton": "mouse:273", "MiddleButton": "mouse:274",
        "ScrollUp": "mouse_up", "ScrollDown": "mouse_down"}
KITTY_KEYS = {"Enter": "enter", "Space": "space", "Tab": "tab", "Esc": "escape", "Backspace": "backspace",
              "Delete": "delete", "Insert": "insert", "Home": "home", "End": "end", "PageUp": "page_up",
              "PageDown": "page_down", "Left": "left", "Right": "right", "Up": "up", "Down": "down",
              "Print": "print_screen", "Plus": "plus", "=": "equal", "-": "minus", "\\": "backslash",
              "'": "apostrophe", ">": "greater", "+": "plus", "#": "numbersign"}
NVIM_KEYS = {"Enter": "CR", "Space": "Space", "Tab": "Tab", "Esc": "Esc", "Backspace": "BS", "Delete": "Del",
             "Insert": "Insert", "Home": "Home", "End": "End", "PageUp": "PageUp", "PageDown": "PageDown",
             "Left": "Left", "Right": "Right", "Up": "Up", "Down": "Down", "Plus": "+",
             "\\": "Bslash", "<": "lt", "|": "Bar"} | {f"F{i}": f"F{i}" for i in range(1, 25)}
TMUX_KEYS = {"Esc": "Escape", "Backspace": "BSpace", "Delete": "DC", "Insert": "IC", "PageUp": "PPage",
             "PageDown": "NPage", "Plus": "+"}


def _one_step(app, keys):
    steps = steps_of(app, keys)
    if len(steps) != 1:
        raise ValueError(f"“{keys}”: {TITLES[app]} takes just one key, with its modifiers")
    return steps[0]


def hypr(keys):
    """"Super + Shift + Q" → "SUPER + SHIFT + Q", as Hyprland's hl.bind takes it."""
    mods, key = _one_step("desktop", keys)
    return " + ".join([m.upper() for m in mods] + [HYPR.get(key, SYMBOLS.get(key, key))])


def from_hypr(keys):
    """Hyprland's "SUPER + SHIFT + left" → "Super + Shift + Left" (rice.toml [keybinds] before 2.1)."""
    back = {v.lower(): k for k, v in HYPR.items()} | {v.lower(): k for k, v in SYMBOLS.items()}
    parts = [p.strip() for p in keys.split("+")] if "+" in keys.strip("+") else [keys.strip()]
    *mods, key = [p for p in parts if p]
    key = back.get(key.lower(), _NAME.get(key.lower(), key if len(key) > 1 else key.upper()))
    names = {"mod4": "Super", "win": "Super", "mod1": "Alt"} | _MOD
    return normal("desktop", " + ".join([names.get(m.lower(), m) for m in mods] + [key]))


def kitty(keys):
    """"Ctrl + Shift + A M" → "ctrl+shift+a>m", as kitty.conf's map takes it."""
    out = []
    for mods, key in steps_of("kitty", keys):
        if key in MOUSE:
            raise ValueError(f"“{keys}”: kitty's shortcuts are keys")
        name = KITTY_KEYS.get(key, key.lower() if len(key) > 1 or key.isalpha() else key)
        out.append("+".join([m.lower() for m in mods] + [name]))
    return ">".join(out)


def tmux(keys):
    """"Ctrl + B" → "C-b", "%" → "%": a key as tmux's bind takes it (unquoted)."""
    mods, key = _one_step("tmux", keys)
    if "Super" in mods or key in MOUSE:
        raise ValueError(f"“{keys}”: tmux doesn't see this key")
    if "Ctrl" in mods and len(key) == 1 and key.isalpha():
        key = key.lower()
    key = TMUX_KEYS.get(key, key)
    return "".join({"Ctrl": "C-", "Alt": "M-", "Shift": "S-"}[m] for m in mods) + key


def nvim(keys):
    """"\\ n" → "<Bslash>n", "Ctrl + P" → "<C-p>": keys as Neovim's keymap takes them."""
    out = []
    for mods, key in steps_of("nvim", keys):
        if "Super" in mods or key in MOUSE:
            raise ValueError(f"“{keys}”: Neovim in a terminal doesn't see this key")
        if len(key) > 1 and key not in NVIM_KEYS:
            raise ValueError(f"“{keys}”: Neovim has no {key} key")
        if "Ctrl" in mods and len(key) == 1 and key.isalpha():
            key = key.lower()   # <C-p> and <C-P> are the same key
        name = NVIM_KEYS.get(key)
        if mods:
            out.append("<" + "".join({"Ctrl": "C-", "Alt": "M-", "Shift": "S-"}[m] for m in mods) + (name or key) + ">")
        else:
            out.append(f"<{name}>" if name and name != "+" else name or key)
    return "".join(out)


def tmux_quoted(key):
    """A tmux key as tmux.conf can read it: quoted unless it's a plain word."""
    if re.fullmatch(r"[\w-]+", key):
        return key
    return f'"{key}"' if "'" in key else f"'{key}'"


# ── What `rice apply` draws ──────────────────────────────────────────────

def values(lead, app):
    """{name: [keys]} of an app, from rice.toml [shortcuts.APP] (a missing one at its default)."""
    mine = ((lead.get("shortcuts") or {}).get(app) or {})
    return {s.name: as_list(mine.get(s.name, s.keys)) for s in CATALOGUE[app]}


def _keep(app, name, keys, convert, warn):
    """keys that convert: the others are left out, and said."""
    out = []
    for k in keys:
        try:
            out.append(convert(k))
        except ValueError as e:
            warn(f"[shortcuts.{app}] {name}: {e}, so that key is left out. Change it in Settings → Shortcuts.")
    return out


def _warn(text):
    print(f"rice: {text}", file=sys.stderr)


def hypr_table(lead, warn=_warn):
    """Lua lines of hypr/theme.lua's M.shortcuts: name = { desc, keys }."""
    vals, lines = values(lead, "desktop"), []
    for s in DESKTOP:
        keys = _keep("desktop", s.name, vals[s.name], hypr, warn)
        lua = ", ".join(_lua(k) for k in keys)
        lines.append(f"    {s.name} = {{ desc = {_lua(s.desc)}, keys = {{ {lua} }} }},")
    return "\n".join(lines)


def _lua(text):
    return '"' + text.replace("\\", "\\\\").replace('"', '\\"') + '"'


def grouped(entries):
    """(group, [entries]) in their order."""
    out = []
    for s in entries:
        g = s.desc.partition("|")[0]
        if not out or out[-1][0] != g:
            out.append((g, []))
        out[-1][1].append(s)
    return out


def kitty_lines(lead, warn=_warn):
    """kitty/keys.conf: a map for every shortcut you moved. Its default key is unmapped,
    so it reaches the program in kitty (unless another shortcut has it now); the others
    are kitty's own, so kitty maps them itself."""
    vals = values(lead, "kitty")
    now = {kitty(k) for keys in vals.values() for k in keys if _ok(kitty, k)}
    lines = []
    freed = [d for s in KITTY for d in as_list(s.keys) if kitty(d) not in now]
    if freed:
        lines += ["", "# kitty's own keys you moved: they reach the program in kitty now"]
        lines += [f"map {kitty(d)}" for d in freed]
    for group, entries in grouped(KITTY):
        maps = []
        for s in entries:
            if same_keys("kitty", vals[s.name], as_list(s.keys)):
                continue   # kitty's own key for its own job: kitty maps it
            maps += [f"map {k:<24} {s.do}" for k in _keep("kitty", s.name, vals[s.name], kitty, warn)]
        if maps:
            lines += ["", f"# {group}"] + maps
    return "\n".join(lines)


def _ok(convert, keys):
    try:
        convert(keys)
        return True
    except ValueError:
        return False


def tmux_split(do):
    """A tmux command with bind's options first → (options, command)."""
    opts = []
    words = do.split(" ")
    while words and words[0] in ("-r", "-T"):
        opts.append(words.pop(0))
        if opts[-1] == "-T":
            opts.append(words.pop(0))
    return " ".join(opts), " ".join(words)


def tmux_table(opts):
    """bind's options (tmux_split) → the key table its key goes in: "prefix", or -T's."""
    return opts.split("-T ")[1].split()[0] if "-T " in opts else "prefix"


def tmux_lines(lead, warn=_warn):
    """tmux/keys.conf: the prefix, then a bind for every shortcut you moved, whose
    default key is unbound (the others are tmux's own, so tmux binds them itself). A
    key you used before and moved off again keeps its old job until tmux restarts: a
    reloaded tmux.conf only adds binds."""
    vals = values(lead, "tmux")
    lines = []
    prefix = (_keep("tmux", "prefix", vals.pop("prefix"), tmux, warn) or ["C-b"])[0]
    lines.append(f"set -g prefix {prefix}")
    if prefix != "C-b":
        lines.append("unbind C-b")
    lines.append(f"bind {tmux_quoted(prefix)} send-prefix")
    entries = [s for s in TMUX if s.name != "prefix"]
    now = {(tmux_table(tmux_split(s.do)[0]), tmux(k)) for s in entries for k in vals[s.name] if _ok(tmux, k)}
    freed = []
    for s in entries:
        opts, _ = tmux_split(s.do)
        table = tmux_table(opts)
        for d in as_list(s.keys):
            if (table, tmux(d)) not in now:
                t = "" if table == "prefix" else f"-T {table} "
                key = tmux_quoted(tmux(d))
                freed.append(f"unbind {t}{key}")
    if freed:
        lines += ["", "# default keys you moved"] + freed
    for group, group_entries in grouped(entries):
        binds = []
        for s in group_entries:
            if same_keys("tmux", vals[s.name], as_list(s.keys)):
                continue   # tmux's own key for its own job: tmux binds it
            opts, cmd = tmux_split(s.do)
            for k in _keep("tmux", s.name, vals[s.name], tmux, warn):
                binds.append(" ".join(x for x in ("bind", opts, tmux_quoted(k), cmd) if x))
        if binds:
            lines += ["", f"# {group}"] + binds
    return "\n".join(lines)


def nvim_lines(lead, warn=_warn):
    """nvim/lua/hyppuccin/keys.lua: a Lua table row for every key you gave a command
    (shortcuts.lua maps them in Normal mode); none at the defaults."""
    vals, lines = values(lead, "nvim"), []
    for s in NVIM:
        for k in vals[s.name]:
            try:
                lhs = nvim(k)
            except ValueError as e:
                warn(f"[shortcuts.nvim] {s.name}: {e}, so that key is left out. Change it in Settings → Shortcuts.")
                continue
            lines.append(f"  {{ lhs = {_lua(lhs)}, cmd = {_lua(s.do)}, desc = {_lua(s.desc.partition('|')[2])}, "
                         f"shown = {_lua(shown('nvim', k))} }},")
    return "\n".join(lines)


def same_keys(app, a, b):
    """Whether two lists of keys are the same keys, in the same order."""
    try:
        return [normal(app, k) for k in a] == [normal(app, k) for k in b]
    except ValueError:
        return False


def problems(lead):
    """What's wrong in rice.toml [shortcuts]: names hyppuccin doesn't have, keys that
    aren't keys, and keys two shortcuts of an app share."""
    out = []
    mine = lead.get("shortcuts") or {}
    for app in mine:
        if app not in CATALOGUE:
            out.append(f"[shortcuts.{app}]: hyppuccin has shortcuts for {', '.join(APPS)}")
    convert = {"desktop": hypr, "kitty": kitty, "tmux": tmux, "nvim": nvim}
    for app in APPS:
        table = mine.get(app) or {}
        out += [f"[shortcuts.{app}] {name}: hyppuccin has no shortcut by this name"
                for name in table if name not in BY_NAME[app]]
        seen = []
        vals = values(lead, app)
        for s in CATALOGUE[app]:
            for k in vals[s.name]:
                try:
                    convert[app](k)
                except ValueError as e:
                    out.append(f"[shortcuts.{app}] {s.name}: {e}")
                    continue
                if s.name == "prefix":
                    continue
                where = tmux_table(tmux_split(s.do)[0]) if app == "tmux" else ""
                for other, ok, w in seen:
                    if other != s.name and same(app, k, ok) and w == where:
                        out.append(f"[shortcuts.{app}] {other} and {s.name} both have {k}")
                seen.append((s.name, k, where))
    return out
