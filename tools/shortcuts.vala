/* tools/shortcuts.vala — the shortcuts of the desktop (Hyprland), kitty, tmux and
 * hyppuccin's Neovim commands: their names, their default keys and what they do.
 *
 * Every default is the app's own key for its own job (DESIGN.md → Stock keys only):
 * Hyprland's are those of its example config. hyppuccin adds three of its own on the
 * desktop, the wallpaper picker, the VPN check and the screen reader; its other
 * actions are here with no key (""), for anyone who wants to give them one. Neovim
 * keeps its own keys, all of them; hyppuccin's commands there (:Dashboard, :Themes …) and
 * the plugins' (:Telescope …) have no key until you give one.
 *
 * rice.toml [shortcuts.desktop], [shortcuts.kitty], [shortcuts.tmux] and
 * [shortcuts.nvim] hold the keys of each one (name = "keys"); Settings → Shortcuts
 * changes them there, and `rice apply` draws them into each app: hypr/theme.lua,
 * kitty/keys.conf, tmux/keys.conf, nvim/lua/hyppuccin/keys.lua. What a desktop
 * shortcut does lives in hypr/hyprland.lua, which binds them by name; kitty's, tmux's
 * and Neovim's are here.
 *
 * Keys are written as people read them (DESIGN.md → Words):
 *   modifiers and a key, joined by " + "      "Super + Shift + Q", "Ctrl + Alt + Left"
 *   keys pressed one after another, spaced    "Ctrl + Shift + A M" (kitty), "\ n" (Neovim)
 *   more than one for a shortcut: a list      ["XF86AudioPlay", "XF86AudioPause"]
 *   none, the shortcut is off                 ""
 * Modifiers are Super, Ctrl, Alt and Shift. A key is a character (Q, 1, /, %, \) or a
 * name: Enter, Space, Tab, Esc, Backspace, Delete, Insert, Home, End, PageUp,
 * PageDown, Left, Right, Up, Down, F1 … F24, Print, Plus; on the desktop also
 * LeftButton, MiddleButton, RightButton, ScrollUp and ScrollDown. Any other name is
 * the key's own (XF86AudioMute). On the desktop and in kitty a letter is a key
 * (Super + Q); in tmux and Neovim it is what it types: R is Shift + r. tmux's keys are
 * pressed after its prefix; Neovim's work in Normal mode. */
namespace Shortcuts {
    /* Keys that aren't keys: the message says why. */
    public errordomain ValueError {
        INVALID
    }

    /* name: its key in rice.toml. keys: the defaults (none, one or several). desc:
     * "Group|What it does". do: kitty's action, tmux's command (with bind's options
     * first: -r, -T copy-mode), Neovim's command, "drag" for a desktop mouse drag. */
    public class Shortcut : Object {
        public string name;
        public string[] keys;
        public string desc;
        [CCode (cname = "do_")]
        public string @do;

        public Shortcut (string name, string[] keys, string desc, string @do = "") {
            this.name = name;
            this.keys = keys;
            this.desc = desc;
            this.@do = @do;
        }
    }

    /* One key pressed with its modifiers ("Ctrl + Shift + A"): mods in MODS' order. */
    public class Step : Object {
        public string[] mods;
        public string key;

        public Step (string[] mods, string key) {
            this.mods = mods;
            this.key = key;
        }

        public bool equal (Step other) {
            if (key != other.key || mods.length != other.mods.length)
                return false;
            for (var i = 0; i < mods.length; i++)
                if (mods[i] != other.mods[i])
                    return false;
            return true;
        }
    }

    /* A group of shortcuts ("Windows") and its entries, in their order (grouped ()). */
    public class Group : Object {
        public string name;
        public GenericArray<Shortcut> entries = new GenericArray<Shortcut> ();

        public Group (string name) {
            this.name = name;
        }
    }

    Shortcut S (string name, string keys, string desc, string @do = "") {
        return new Shortcut (name, keys == "" ? new string[] {} : new string[] {keys}, desc, @do);
    }

    public const string[] APPS = {"desktop", "kitty", "tmux", "nvim"};

    HashTable<string, string>? titles = null;
    public HashTable<string, string> TITLES () {
        if (titles == null)
            titles = table ({"desktop", "Desktop", "kitty", "kitty", "tmux", "tmux", "nvim", "Neovim"});
        return titles;
    }

    /* A table from its pairs: {k1, v1, k2, v2, …}, added to into when it's given; a later
     * pair wins. */
    HashTable<string, string> table (string[] pairs, HashTable<string, string>? into = null) {
        var t = into ?? new HashTable<string, string> (str_hash, str_equal);
        for (var i = 0; i + 1 < pairs.length; i += 2)
            t[pairs[i]] = pairs[i + 1];
        return t;
    }

    // Hyprland's example config (/usr/share/hypr/hyprland.lua), hyppuccin's three, and
    // hyppuccin's actions with no key ("": the tools are in the app drawer too)
    Shortcut[]? desktop = null;
    public Shortcut[] DESKTOP () {
        if (desktop != null)
            return desktop;
        Shortcut[] l = {
            S ("terminal", "Super + Q", "Apps|Terminal"),
            S ("app_drawer", "Super + R", "Apps|App drawer"),
            S ("file_manager", "Super + E", "Apps|File manager"),
            S ("settings", "", "Apps|Settings"),
            S ("notifications", "", "Apps|Notification centre"),

            S ("close_window", "Super + C", "Windows|Close window"),
            S ("float", "Super + V", "Windows|Float / tile"),
            S ("pseudo_tile", "Super + P", "Windows|Pseudo-tile"),
            S ("toggle_split", "Super + J", "Windows|Toggle split"),
            S ("focus_left", "Super + Left", "Windows|Focus left"),
            S ("focus_right", "Super + Right", "Windows|Focus right"),
            S ("focus_up", "Super + Up", "Windows|Focus up"),
            S ("focus_down", "Super + Down", "Windows|Focus down"),
            S ("drag_move", "Super + LeftButton", "Windows|Drag to move", "drag"),
            S ("drag_resize", "Super + RightButton", "Windows|Drag to resize", "drag"),
            S ("fullscreen", "", "Windows|Fullscreen"),
            S ("window_switcher", "", "Windows|Window switcher"),
            S ("move_window_left", "", "Windows|Move window left"),
            S ("move_window_right", "", "Windows|Move window right"),
            S ("move_window_up", "", "Windows|Move window up"),
            S ("move_window_down", "", "Windows|Move window down"),
            S ("narrower", "", "Windows|Narrower"),
            S ("wider", "", "Windows|Wider"),
            S ("shorter", "", "Windows|Shorter"),
            S ("taller", "", "Windows|Taller")
        };
        for (var i = 1; i <= 10; i++)
            l += S (@"workspace_$i", @"Super + $(i % 10)", @"Workspaces|Go to workspace $i");
        for (var i = 1; i <= 10; i++)
            l += S (@"move_to_workspace_$i", @"Super + Shift + $(i % 10)", @"Workspaces|Move window to workspace $i");
        Shortcut[] rest = {
            S ("scroll_next_workspace", "Super + ScrollDown", "Workspaces|Next workspace with windows"),
            S ("scroll_previous_workspace", "Super + ScrollUp", "Workspaces|Previous workspace with windows"),
            S ("scratchpad", "Super + S", "Workspaces|Show / hide scratchpad"),
            S ("move_to_scratchpad", "Super + Shift + S", "Workspaces|Move window to scratchpad"),

            S ("wallpaper", "Super + W", "Tools|Wallpaper picker"),
            S ("vpn_check", "Super + D", "Tools|VPN + DNS leak check"),
            S ("screenshot_region", "", "Tools|Region screenshot"),
            S ("screenshot_window", "", "Tools|Window screenshot"),
            S ("screenshot_screen", "", "Tools|Full screenshot"),
            S ("screenshot_draw", "", "Tools|Draw on screenshot"),
            S ("clipboard_history", "", "Tools|Clipboard history"),
            S ("emoji", "", "Tools|Emoji"),
            S ("calculator", "", "Tools|Calculator"),
            S ("notes", "", "Tools|Notes"),
            S ("files", "", "Tools|Files"),
            S ("music", "", "Tools|Music"),
            S ("videos", "", "Tools|Videos"),
            S ("logs", "", "Tools|Logs"),
            S ("quick_note", "", "Tools|Quick note"),
            S ("focus_mode", "", "Tools|Focus mode"),

            S ("screen_reader", "Super + Alt + S", "Accessibility|Screen reader on / off"),
            S ("on_screen_keyboard", "", "Accessibility|On-screen keyboard: show / hide"),

            S ("lock", "", "Session|Lock"),
            S ("power_menu", "", "Session|Power menu"),
            S ("log_out", "Super + M", "Session|Log out (asks first)"),

            S ("volume_up", "XF86AudioRaiseVolume", "Media|Volume up"),
            S ("volume_down", "XF86AudioLowerVolume", "Media|Volume down"),
            S ("mute", "XF86AudioMute", "Media|Mute"),
            S ("mute_mic", "XF86AudioMicMute", "Media|Mute mic"),
            new Shortcut ("play_pause", {"XF86AudioPlay", "XF86AudioPause"}, "Media|Play / pause"),
            S ("next_track", "XF86AudioNext", "Media|Next track"),
            S ("previous_track", "XF86AudioPrev", "Media|Previous track"),
            S ("brightness_up", "XF86MonBrightnessUp", "Media|Brightness up"),
            S ("brightness_down", "XF86MonBrightnessDown", "Media|Brightness down")
        };
        foreach (var s in rest)
            l += s;
        desktop = l;
        return desktop;
    }

    // kitty's own keys (kitty maps them itself: only a moved one is written)
    Shortcut[]? kitty_entries = null;
    public Shortcut[] KITTY () {
        if (kitty_entries != null)
            return kitty_entries;
        kitty_entries = {
            S ("copy", "Ctrl + Shift + C", "Clipboard|Copy", "copy_to_clipboard"),
            S ("paste", "Ctrl + Shift + V", "Clipboard|Paste", "paste_from_clipboard"),

            S ("new_split", "Ctrl + Shift + Enter", "Splits|New split", "new_window"),
            S ("close_split", "Ctrl + Shift + W", "Splits|Close split", "close_window"),
            S ("next_split", "Ctrl + Shift + ]", "Splits|Next split", "next_window"),
            S ("previous_split", "Ctrl + Shift + [", "Splits|Previous split", "previous_window"),
            S ("move_split_forward", "Ctrl + Shift + F", "Splits|Move split forward", "move_window_forward"),
            S ("move_split_backward", "Ctrl + Shift + B", "Splits|Move split backward", "move_window_backward"),
            S ("pick_split", "Ctrl + Shift + F7", "Splits|Pick a split", "focus_visible_window"),
            S ("swap_split", "Ctrl + Shift + F8", "Splits|Swap with a split", "swap_with_window"),
            S ("resize_split", "Ctrl + Shift + R", "Splits|Resize split", "start_resizing_window"),
            S ("next_layout", "Ctrl + Shift + L", "Splits|Next layout", "next_layout"),

            S ("new_tab", "Ctrl + Shift + T", "Tabs|New tab", "new_tab"),
            S ("close_tab", "Ctrl + Shift + Q", "Tabs|Close tab", "close_tab"),
            S ("next_tab", "Ctrl + Shift + Right", "Tabs|Next tab", "next_tab"),
            S ("previous_tab", "Ctrl + Shift + Left", "Tabs|Previous tab", "previous_tab"),
            S ("move_tab_forward", "Ctrl + Shift + .", "Tabs|Move tab forward", "move_tab_forward"),
            S ("move_tab_backward", "Ctrl + Shift + ,", "Tabs|Move tab backward", "move_tab_backward"),
            S ("rename_tab", "Ctrl + Shift + Alt + T", "Tabs|Rename tab", "set_tab_title"),

            S ("new_os_window", "Ctrl + Shift + N", "Windows|New kitty window", "new_os_window"),
            S ("fullscreen", "Ctrl + Shift + F11", "Windows|Fullscreen", "toggle_fullscreen"),

            S ("font_bigger", "Ctrl + Shift + =", "Text|Bigger text", "change_font_size all +2.0"),
            S ("font_smaller", "Ctrl + Shift + -", "Text|Smaller text", "change_font_size all -2.0"),
            S ("font_reset", "Ctrl + Shift + Backspace", "Text|Text size back to normal", "change_font_size all 0"),
            S ("opacity_more", "Ctrl + Shift + A M", "Text|More opaque", "set_background_opacity +0.1"),
            S ("opacity_less", "Ctrl + Shift + A L", "Text|Less opaque", "set_background_opacity -0.1"),
            S ("opacity_full", "Ctrl + Shift + A 1", "Text|Fully opaque", "set_background_opacity 1"),
            S ("opacity_default", "Ctrl + Shift + A D", "Text|Opacity back to normal", "set_background_opacity default"),

            S ("scroll_line_up", "Ctrl + Shift + Up", "Scrolling|Line up", "scroll_line_up smooth"),
            S ("scroll_line_down", "Ctrl + Shift + Down", "Scrolling|Line down", "scroll_line_down smooth"),
            S ("scroll_page_up", "Ctrl + Shift + PageUp", "Scrolling|Page up", "scroll_page_up"),
            S ("scroll_page_down", "Ctrl + Shift + PageDown", "Scrolling|Page down", "scroll_page_down"),
            S ("scroll_top", "Ctrl + Shift + Home", "Scrolling|To the top", "scroll_home"),
            S ("scroll_bottom", "Ctrl + Shift + End", "Scrolling|To the bottom", "scroll_end"),
            S ("previous_prompt", "Ctrl + Shift + Z", "Scrolling|Previous prompt", "scroll_to_prompt -1"),
            S ("next_prompt", "Ctrl + Shift + X", "Scrolling|Next prompt", "scroll_to_prompt 1"),
            S ("search_scrollback", "Ctrl + Shift + /", "Scrolling|Search the scrollback", "search_scrollback"),
            S ("scrollback", "Ctrl + Shift + H", "Scrolling|Scrollback in a pager", "show_scrollback"),
            S ("last_output", "Ctrl + Shift + G", "Scrolling|Last command's output", "show_last_command_output"),

            S ("open_url", "Ctrl + Shift + E", "Hints|Open a link", "open_url_with_hints"),
            S ("pick_path", "Ctrl + Shift + P F", "Hints|Pick a path", "kitten hints --type path --program -"),
            S ("pick_hash", "Ctrl + Shift + P H", "Hints|Pick a hash", "kitten hints --type hash --program -"),
            S ("pick_line", "Ctrl + Shift + P L", "Hints|Pick a line", "kitten hints --type line --program -"),

            S ("command_palette", "Ctrl + Shift + F3", "kitty|Command palette", "command_palette"),
            S ("reload_config", "Ctrl + Shift + F5", "kitty|Reload kitty.conf", "load_config_file"),
            S ("edit_config", "Ctrl + Shift + F2", "kitty|Edit kitty.conf", "edit_config_file"),
            S ("kitty_shell", "Ctrl + Shift + Esc", "kitty|kitty shell", "kitty_shell window"),
            S ("unicode_input", "Ctrl + Shift + U", "kitty|Type a Unicode character", "kitten unicode_input"),
            S ("reset_terminal", "Ctrl + Shift + Delete", "kitty|Reset the terminal", "clear_terminal reset active")
        };
        return kitty_entries;
    }

    // tmux's own keys (tmux binds them itself: only a moved one is written)
    Shortcut[]? tmux_entries = null;
    public Shortcut[] TMUX () {
        if (tmux_entries != null)
            return tmux_entries;
        Shortcut[] l = {
            S ("prefix", "Ctrl + B", "Prefix|Prefix key"),

            S ("split_side", "%", "Panes|Split side by side", "split-window -h"),
            S ("split_stacked", "\"", "Panes|Split stacked", "split-window"),
            S ("pane_left", "Left", "Panes|Go to the pane on the left", "-r select-pane -L"),
            S ("pane_right", "Right", "Panes|Go to the pane on the right", "-r select-pane -R"),
            S ("pane_up", "Up", "Panes|Go to the pane above", "-r select-pane -U"),
            S ("pane_down", "Down", "Panes|Go to the pane below", "-r select-pane -D"),
            S ("next_pane", "o", "Panes|Next pane", "select-pane -t :.+"),
            S ("last_pane", ";", "Panes|Last pane", "last-pane"),
            S ("zoom", "z", "Panes|Zoom pane / back", "resize-pane -Z"),
            S ("kill_pane", "x", "Panes|Close pane (asks first)", "confirm-before -p \"kill-pane #P? (y/n)\" kill-pane"),
            S ("swap_up", "{", "Panes|Swap with the pane before", "swap-pane -U"),
            S ("swap_down", "}", "Panes|Swap with the pane after", "swap-pane -D"),
            S ("break_pane", "!", "Panes|Pane to its own window", "break-pane"),
            S ("pane_numbers", "q", "Panes|Show pane numbers", "display-panes"),
            // as tmux 3.8 has them: a floating pane grows the other way
            S ("resize_left", "Ctrl + Left", "Panes|Resize left",
               "-r if-shell -F \"#{?floating_pane_flag}\" { resize-pane -R -1 } { resize-pane -L -- }"),
            S ("resize_right", "Ctrl + Right", "Panes|Resize right", "-r resize-pane -R --"),
            S ("resize_up", "Ctrl + Up", "Panes|Resize up",
               "-r if-shell -F \"#{?floating_pane_flag}\" { resize-pane -D -1 } { resize-pane -U -- }"),
            S ("resize_down", "Ctrl + Down", "Panes|Resize down", "-r resize-pane -D --"),
            S ("next_layout", "Space", "Panes|Next layout", "next-layout"),

            S ("new_window", "c", "Windows|New window", "new-window"),
            S ("next_window", "n", "Windows|Next window", "next-window"),
            S ("previous_window", "p", "Windows|Previous window", "previous-window"),
            S ("last_window", "l", "Windows|Last window", "last-window")
        };
        for (var i = 0; i < 10; i++)
            l += S (@"window_$i", i.to_string (), @"Windows|Go to window $i", @"select-window -t :=$i");
        Shortcut[] rest = {
            S ("rename_window", ",", "Windows|Rename window", "command-prompt -I \"#W\" { rename-window \"%%\" }"),
            S ("kill_window", "&", "Windows|Close window (asks first)",
               "confirm-before -p \"kill-window #W? (y/n)\" kill-window"),
            S ("pick_window", "w", "Windows|Pick a window", "choose-tree -Zw"),
            S ("find_window", "f", "Windows|Find a window", "command-prompt { find-window -Z \"%%\" }"),

            S ("detach", "d", "Sessions|Detach", "detach-client"),
            S ("pick_session", "s", "Sessions|Pick a session", "choose-tree -Zs"),
            S ("rename_session", "$", "Sessions|Rename session", "command-prompt -I \"#S\" { rename-session \"%%\" }"),
            S ("next_session", ")", "Sessions|Next session", "switch-client -n"),
            S ("previous_session", "(", "Sessions|Previous session", "switch-client -p"),

            S ("copy_mode", "[", "Copy and paste|Copy mode", "copy-mode"),
            S ("paste", "]", "Copy and paste|Paste", "paste-buffer -p"),

            S ("command_prompt", ":", "tmux|Command prompt", "command-prompt"),
            S ("list_keys", "?", "tmux|List every key", "list-keys -N")
        };
        foreach (var s in rest)
            l += s;
        tmux_entries = l;
        return tmux_entries;
    }

    // hyppuccin's Neovim commands and the plugins' (the cheatsheet's): no key until you
    // give one, so every key of Neovim's stays its own (Normal mode)
    Shortcut[]? nvim_entries = null;
    public Shortcut[] NVIM () {
        if (nvim_entries != null)
            return nvim_entries;
        nvim_entries = {
            S ("dashboard", "", "Commands|Start screen", "Dashboard"),
            S ("themes", "", "Commands|Neovim theme", "Themes"),
            S ("desktop_theme", "", "Commands|Desktop theme", "Themes!"),
            S ("cheatsheet", "", "Commands|Cheatsheet", "Cheatsheet"),

            S ("find_file", "", "Finding|Find file", "Telescope find_files"),
            S ("recent_files", "", "Finding|Recent files", "Telescope oldfiles"),
            S ("find_word", "", "Finding|Find word", "Telescope live_grep"),
            S ("open_buffers", "", "Finding|Open buffers", "Telescope buffers"),
            S ("help_pages", "", "Finding|Help pages", "Telescope help_tags"),
            S ("file_tree", "", "Finding|File tree", "NvimTreeToggle"),

            S ("language_servers", "", "Plugins|Language servers", "Mason"),
            S ("plugin_manager", "", "Plugins|Plugin manager", "Lazy")
        };
        return nvim_entries;
    }

    /* An app's shortcuts; none for an app hyppuccin hasn't. */
    public Shortcut[] CATALOGUE (string app) {
        switch (app) {
            case "desktop": return DESKTOP ();
            case "kitty": return KITTY ();
            case "tmux": return TMUX ();
            case "nvim": return NVIM ();
            default: return {};
        }
    }

    HashTable<string, HashTable<string, Shortcut>>? by_name = null;
    /* {name: shortcut} of an app. */
    public HashTable<string, Shortcut> BY_NAME (string app) {
        if (by_name == null) {
            by_name = new HashTable<string, HashTable<string, Shortcut>> (str_hash, str_equal);
            foreach (var a in APPS) {
                var t = new HashTable<string, Shortcut> (str_hash, str_equal);
                foreach (var s in CATALOGUE (a))
                    t[s.name] = s;
                by_name[a] = t;
            }
        }
        return by_name[app] ?? new HashTable<string, Shortcut> (str_hash, str_equal);
    }

    // ── Small pieces with text ──

    /* The words of a text. A control character parts words too: none is a key. */
    string[] split_ws (string text) {
        string[] out_words = {};
        var word = new StringBuilder ();
        int i = 0;
        unichar c;
        while (text.get_next_char (ref i, out c)) {
            if (c.isspace () || c.iscntrl ()) {
                if (word.len > 0)
                    out_words += word.str;
                word.truncate ();
            } else {
                word.append_unichar (c);
            }
        }
        if (word.len > 0)
            out_words += word.str;
        return out_words;
    }

    /* Whether text is one letter, of any alphabet. */
    bool one_letter (string text) {
        return text.char_count () == 1 && text.get_char ().isalpha ();
    }

    string join (string sep, string[] parts) {
        var b = new StringBuilder ();
        for (var i = 0; i < parts.length; i++) {
            if (i > 0)
                b.append (sep);
            b.append (parts[i]);
        }
        return b.str;
    }

    /* text with spaces after it, width characters at least. */
    string ljust (string text, int width) {
        var n = text.char_count ();
        return n >= width ? text : text + string.nfill (width - n, ' ');
    }

    /* A desc's group, before its "|", and what the shortcut does, after it. */
    string before_bar (string desc) {
        var i = desc.index_of ("|");
        return i < 0 ? desc : desc.substring (0, i);
    }

    string after_bar (string desc) {
        var i = desc.index_of ("|");
        return i < 0 ? "" : desc.substring (i + 1);
    }

    /* A value of rice.toml (a string or a list) → its keys, none for "" (off). */
    public string[] as_list (Json.Node? keys) {
        string[] out_keys = {};
        if (keys == null)
            return out_keys;
        if (keys.get_node_type () == Json.NodeType.ARRAY) {
            foreach (var k in keys.get_array ().get_elements ())
                if (k.get_node_type () == Json.NodeType.VALUE && k.get_value_type () == typeof (string)
                    && k.get_string ().strip () != "")
                    out_keys += k.get_string ();
            return out_keys;
        }
        if (keys.get_node_type () == Json.NodeType.VALUE && keys.get_value_type () == typeof (string)
            && keys.get_string ().strip () != "")
            out_keys += keys.get_string ();
        return out_keys;
    }

    /* Keys → how rice.toml writes them: "" (off), one string, or a list. */
    public Json.Node as_value (string[] keys) {
        var node = new Json.Node (Json.NodeType.VALUE);
        if (keys.length == 0) {
            node.set_string ("");
        } else if (keys.length == 1) {
            node.set_string (keys[0]);
        } else {
            var arr = new Json.Array ();
            foreach (var k in keys)
                arr.add_string_element (k);
            node = new Json.Node (Json.NodeType.ARRAY);
            node.set_array (arr);
        }
        return node;
    }

    /* {app: {name: default keys}}, as rice.toml writes them (one is a text, more a list). */
    public Json.Object defaults () {
        var all = new Json.Object ();
        foreach (var app in APPS) {
            var t = new Json.Object ();
            foreach (var s in CATALOGUE (app))
                t.set_member (s.name, as_value (s.keys));
            all.set_object_member (app, t);
        }
        return all;
    }

    // ── Reading keys ─────────────────────────────────────────────────────────

    public const string[] MODS = {"Super", "Ctrl", "Alt", "Shift"};
    HashTable<string, string>? mod_names = null;
    HashTable<string, string> MOD () {
        if (mod_names == null)
            mod_names = table ({"super", "Super", "ctrl", "Ctrl", "control", "Ctrl", "alt", "Alt", "shift", "Shift"});
        return mod_names;
    }
    public const string[] NAMES = {
        "Enter", "Space", "Tab", "Esc", "Backspace", "Delete", "Insert", "Home", "End", "PageUp", "PageDown",
        "Left", "Right", "Up", "Down", "Print", "Plus",
        "LeftButton", "RightButton", "MiddleButton", "ScrollUp", "ScrollDown",
        "F1", "F2", "F3", "F4", "F5", "F6", "F7", "F8", "F9", "F10", "F11", "F12",
        "F13", "F14", "F15", "F16", "F17", "F18", "F19", "F20", "F21", "F22", "F23", "F24"
    };
    HashTable<string, string>? key_names = null;
    HashTable<string, string> NAME () {
        if (key_names == null) {
            key_names = new HashTable<string, string> (str_hash, str_equal);
            foreach (var n in NAMES)
                key_names[Common.lower (n)] = n;
            table ({"return", "Enter", "escape", "Esc", "del", "Delete", "pgup", "PageUp", "pgdown", "PageDown", "pgdn", "PageDown",
                    "prior", "PageUp", "next", "PageDown", "prtsc", "Print", "←", "Left", "→", "Right", "↑", "Up",
                    "↓", "Down"}, key_names);
        }
        return key_names;
    }
    public const string[] MOUSE = {"LeftButton", "RightButton", "MiddleButton", "ScrollUp", "ScrollDown"};

    Regex? glued = null;

    /* "Ctrl + Shift + A M" → two steps: A with Ctrl and Shift, then M. ValueError when it
     * isn't keys. */
    public Step[] parse (string keys) throws ValueError {
        string text = keys;
        try {
            if (glued == null)
                glued = new Regex ("(?<=[A-Za-z0-9])\\+(?=\\S)");
            text = glued.replace_literal (keys, -1, 0, " + ");   // Ctrl+B and Ctrl+. as well as Ctrl + B
        } catch (RegexError e) {
            assert_not_reached ();
        }
        var steps = new GenericArray<GenericArray<string>> ();
        var glue = false;
        foreach (var tok in split_ws (text)) {
            if (tok == "+") {
                if (steps.length == 0 || glue)
                    throw new ValueError.INVALID (@"“$keys”: a + without keys around it (the + key is Plus)");
                glue = true;
            } else if (glue) {
                steps[steps.length - 1].add (tok);
                glue = false;
            } else {
                var step = new GenericArray<string> ();
                step.add (tok);
                steps.add (step);
            }
        }
        if (glue || steps.length == 0)
            throw new ValueError.INVALID (@"“$keys” isn't keys");
        Step[] out_steps = {};
        foreach (var step in steps) {
            var named = new GenericArray<string> ();
            for (var i = 0; i < step.length - 1; i++) {
                var m = step[i];
                var mod = MOD ()[Common.lower (m)];
                if (mod == null)
                    throw new ValueError.INVALID (@"“$keys”: $m isn't a modifier (Super, Ctrl, Alt or Shift)");
                named.add (mod);
            }
            var key = step[step.length - 1];
            if (key.char_count () > 1)
                key = NAME ()[Common.lower (key)] ?? key;
            string[] mods = {};
            foreach (var m in MODS)
                if (has (named, m))
                    mods += m;
            out_steps += new Step (mods, key);
        }
        return out_steps;
    }

    bool has (GenericArray<string> list, string item) {
        foreach (var x in list)
            if (x == item)
                return true;
        return false;
    }

    Step canon_step (string app, Step step) {
        string[] mods = step.mods;
        var key = step.key;
        var letter = one_letter (key);
        if (app == "tmux" || app == "nvim") {   // a letter is what it types
            if (letter && "Shift" in mods && !("Ctrl" in mods)) {   // Shift + r types R
                string[] without = {};
                foreach (var m in mods)
                    if (m != "Shift")
                        without += m;
                mods = without;
                key = Common.upper (key);
            } else if (letter && "Ctrl" in mods) {
                key = Common.upper (key);
            }
        } else if (letter) {
            key = Common.upper (key);
        }
        return new Step (mods, key);
    }

    public Step[] steps_of (string app, string keys) throws ValueError {
        Step[] out_steps = {};
        foreach (var step in parse (keys))
            out_steps += canon_step (app, step);
        return out_steps;
    }

    bool same_steps (Step[] a, Step[] b) {
        if (a.length != b.length)
            return false;
        for (var i = 0; i < a.length; i++)
            if (!a[i].equal (b[i]))
                return false;
        return true;
    }

    /* Steps → how rice.toml writes them. */
    public string written (Step[] steps) {
        string[] words = {};
        foreach (var s in steps) {
            string[] parts = s.mods;
            parts += s.key;
            words += join (" + ", parts);
        }
        return join (" ", words);
    }

    /* keys as rice.toml writes them, whatever their spelling: "ctrl+shift+t" → "Ctrl + Shift + T". */
    public string normal (string app, string keys) throws ValueError {
        return written (steps_of (app, keys));
    }

    /* Whether two keys are the same keys. */
    public bool same (string app, string a, string b) {
        try {
            return same_steps (steps_of (app, a), steps_of (app, b));
        } catch (ValueError e) {
            return false;
        }
    }

    /* Whether b's keys in a row begin with all of a's, and go on. */
    public bool begins (string app, string a, string b) {
        try {
            var sa = steps_of (app, a);
            var sb = steps_of (app, b);
            return sa.length < sb.length && same_steps (sa, sb[0:sa.length]);
        } catch (ValueError e) {
            return false;
        }
    }

    // ── Keys for people (Settings, the cheatsheets) ─────────────────────────

    HashTable<string, string>? shown_names = null;
    public HashTable<string, string> SHOWN () {
        if (shown_names == null)
            shown_names = table ({
                "Left", "←", "Right", "→", "Up", "↑", "Down", "↓", "Print", "PrtSc", "PageUp", "Page up",
                "PageDown", "Page down", "Plus", "+",
                "LeftButton", "Left drag", "RightButton", "Right drag", "MiddleButton", "Middle click",
                "ScrollUp", "Scroll ↑", "ScrollDown", "Scroll ↓",
                "XF86AudioRaiseVolume", "Vol +", "XF86AudioLowerVolume", "Vol −", "XF86AudioMute", "Mute key",
                "XF86MonBrightnessUp", "Brightness +", "XF86MonBrightnessDown", "Brightness −",
                "XF86AudioMicMute", "Mic mute key", "XF86AudioNext", "Next key", "XF86AudioPrev", "Prev key",
                "XF86AudioPlay", "Play key", "XF86AudioPause", "Pause key", "XF86Sleep", "Sleep key"});
        return shown_names;
    }

    /* keys as people read them: "Super + ←", "Ctrl + Shift + A, M"; "Off" for none. */
    public string shown (string app, string keys) {
        if (keys == "")
            return "Off";
        Step[] steps;
        try {
            steps = steps_of (app, keys);
        } catch (ValueError e) {
            return keys;
        }
        string[] out_steps = {};
        var plain = true;
        foreach (var s in steps) {
            string[] parts = s.mods;
            parts += SHOWN ()[s.key] ?? s.key;
            out_steps += join (" + ", parts);
            if (s.mods.length > 0)
                plain = false;
        }
        return join (plain ? " " : ", ", out_steps);
    }

    // ── Keys for the apps ────────────────────────────────────────────────────

    HashTable<string, string>? symbols = null;
    public HashTable<string, string> SYMBOLS () {
        if (symbols == null)
            symbols = table ({
                ".", "period", ",", "comma", "=", "equal", "-", "minus", "/", "slash", "\\", "backslash",
                ";", "semicolon", "'", "apostrophe", "`", "grave", "[", "bracketleft", "]", "bracketright",
                "!", "exclam", "@", "at", "#", "numbersign", "$", "dollar", "%", "percent", "^", "asciicircum",
                "&", "ampersand", "*", "asterisk", "(", "parenleft", ")", "parenright", "_", "underscore",
                "{", "braceleft", "}", "braceright", "|", "bar", ":", "colon", "\"", "quotedbl", "<", "less",
                ">", "greater", "?", "question", "~", "asciitilde", "+", "plus"});
        return symbols;
    }
    /* SYMBOLS' keys in their order (a HashTable keeps none). */
    const string[] SYMBOL_ORDER = {
        ".", ",", "=", "-", "/", "\\", ";", "'", "`", "[", "]", "!", "@", "#", "$", "%", "^", "&", "*", "(", ")",
        "_", "{", "}", "|", ":", "\"", "<", ">", "?", "~", "+"
    };

    HashTable<string, string>? hypr_names = null;
    public HashTable<string, string> HYPR () {
        if (hypr_names == null)
            hypr_names = table ({
                "Enter", "Return", "Space", "space", "Esc", "Escape", "Backspace", "BackSpace", "PageUp", "Prior",
                "PageDown", "Next", "Left", "left", "Right", "right", "Up", "up", "Down", "down", "Plus", "plus",
                "LeftButton", "mouse:272", "RightButton", "mouse:273", "MiddleButton", "mouse:274",
                "ScrollUp", "mouse_up", "ScrollDown", "mouse_down"});
        return hypr_names;
    }
    const string[] HYPR_ORDER = {
        "Enter", "Space", "Esc", "Backspace", "PageUp", "PageDown", "Left", "Right", "Up", "Down", "Plus",
        "LeftButton", "RightButton", "MiddleButton", "ScrollUp", "ScrollDown"
    };

    HashTable<string, string>? kitty_names = null;
    public HashTable<string, string> KITTY_KEYS () {
        if (kitty_names == null)
            kitty_names = table ({
                "Enter", "enter", "Space", "space", "Tab", "tab", "Esc", "escape", "Backspace", "backspace",
                "Delete", "delete", "Insert", "insert", "Home", "home", "End", "end", "PageUp", "page_up",
                "PageDown", "page_down", "Left", "left", "Right", "right", "Up", "up", "Down", "down",
                "Print", "print_screen", "Plus", "plus", "=", "equal", "-", "minus", "\\", "backslash",
                "'", "apostrophe", ">", "greater", "+", "plus", "#", "numbersign"});
        return kitty_names;
    }

    HashTable<string, string>? nvim_names = null;
    public HashTable<string, string> NVIM_KEYS () {
        if (nvim_names == null) {
            nvim_names = table ({
                "Enter", "CR", "Space", "Space", "Tab", "Tab", "Esc", "Esc", "Backspace", "BS", "Delete", "Del",
                "Insert", "Insert", "Home", "Home", "End", "End", "PageUp", "PageUp", "PageDown", "PageDown",
                "Left", "Left", "Right", "Right", "Up", "Up", "Down", "Down", "Plus", "+",
                "\\", "Bslash", "<", "lt", "|", "Bar"});
            for (var i = 1; i <= 24; i++)
                nvim_names[@"F$i"] = @"F$i";
        }
        return nvim_names;
    }

    HashTable<string, string>? tmux_names = null;
    public HashTable<string, string> TMUX_KEYS () {
        if (tmux_names == null)
            tmux_names = table ({
                "Esc", "Escape", "Backspace", "BSpace", "Delete", "DC", "Insert", "IC", "PageUp", "PPage",
                "PageDown", "NPage", "Plus", "+"});
        return tmux_names;
    }

    // The keys tmux knows by name, in hyppuccin's words and in its own (its key-string.c).
    // Any other name would be an error in tmux.conf, each time tmux starts
    const string[] TMUX_KNOWS = {
        "Enter", "Space", "Tab", "Esc", "Backspace", "Delete", "Insert", "Home", "End", "PageUp", "PageDown",
        "Left", "Right", "Up", "Down", "Plus", "F1", "F2", "F3", "F4", "F5", "F6", "F7", "F8", "F9", "F10", "F11",
        "F12", "Escape", "BSpace", "BTab", "DC", "IC", "NPage", "PPage", "PgDn", "PgUp", "KP/", "KP*", "KP-", "KP+",
        "KP.", "KPEnter", "KP0", "KP1", "KP2", "KP3", "KP4", "KP5", "KP6", "KP7", "KP8", "KP9"
    };

    /* tmux's and Neovim's spelling of the modifiers: C-, M-, S- */
    string mod_prefix (string m) {
        switch (m) {
            case "Ctrl": return "C-";
            case "Alt": return "M-";
            case "Shift": return "S-";
            default: return "";   // Super: never reached (refused before)
        }
    }

    Step one_step (string app, string keys) throws ValueError {
        var steps = steps_of (app, keys);
        if (steps.length != 1)
            throw new ValueError.INVALID (@"“$keys”: $(TITLES ()[app]) takes just one key, with its modifiers");
        return steps[0];
    }

    /* "Super + Shift + Q" → "SUPER + SHIFT + Q", as Hyprland's hl.bind takes it. */
    public string hypr (string keys) throws ValueError {
        var step = one_step ("desktop", keys);
        string[] parts = {};
        foreach (var m in step.mods)
            parts += Common.upper (m);
        parts += HYPR ()[step.key] ?? SYMBOLS ()[step.key] ?? step.key;
        return join (" + ", parts);
    }

    /* Hyprland's "SUPER + SHIFT + left" → "Super + Shift + Left" (rice.toml [keybinds] before 2.1). */
    public string from_hypr (string keys) throws ValueError {
        var back = new HashTable<string, string> (str_hash, str_equal);
        foreach (var k in HYPR_ORDER)
            back[Common.lower (HYPR ()[k])] = k;
        foreach (var k in SYMBOL_ORDER)
            if (k != "+")   // Plus, as hyppuccin writes it: the + stands between keys
                back[Common.lower (SYMBOLS ()[k])] = k;
        string[] parts = {};
        if (strip_char (keys, '+').contains ("+")) {
            foreach (var p in keys.split ("+"))
                parts += p.strip ();
        } else {
            parts += keys.strip ();
        }
        string[] kept = {};
        foreach (var p in parts)
            if (p != "")
                kept += p;
        if (kept.length == 0)
            throw new ValueError.INVALID (@"“$keys” has no key");
        var key = kept[kept.length - 1];
        var low = Common.lower (key);
        key = back[low] ?? NAME ()[low] ?? (key.char_count () > 1 ? key : Common.upper (key));
        var names = table ({"mod4", "Super", "win", "Super", "mod1", "Alt"});
        MOD ().foreach ((k, v) => names[k] = v);
        string[] words = {};
        for (var i = 0; i < kept.length - 1; i++)
            words += names[Common.lower (kept[i])] ?? kept[i];
        words += key;
        return normal ("desktop", join (" + ", words));
    }

    /* text without ch at either end. */
    string strip_char (string text, char ch) {
        int start = 0, end = text.length;
        while (start < end && text[start] == ch)
            start++;
        while (end > start && text[end - 1] == ch)
            end--;
        return text.substring (start, end - start);
    }

    /* "Ctrl + Shift + A M" → "ctrl+shift+a>m", as kitty.conf's map takes it. */
    public string kitty (string keys) throws ValueError {
        string[] out_steps = {};
        foreach (var step in steps_of ("kitty", keys)) {
            if (step.key in MOUSE)
                throw new ValueError.INVALID (@"“$keys”: kitty's shortcuts are keys");
            var key = step.key;
            // an XF86 key's name goes as it is: kitty knows it in no other spelling
            var name = key.has_prefix ("XF86") ? key
                       : KITTY_KEYS ()[key] ?? (key.char_count () > 1 || one_letter (key) ? Common.lower (key) : key);
            string[] parts = {};
            foreach (var m in step.mods)
                parts += Common.lower (m);
            parts += name;
            out_steps += join ("+", parts);
        }
        return join (">", out_steps);
    }

    /* "Ctrl + B" → "C-b", "%" → "%": a key as tmux's bind takes it (unquoted). */
    public string tmux (string keys) throws ValueError {
        var step = one_step ("tmux", keys);
        var key = step.key;
        if ("Super" in step.mods || key in MOUSE)
            throw new ValueError.INVALID (@"“$keys”: tmux doesn't see this key");
        if (key.char_count () > 1 && !(key in TMUX_KNOWS))
            throw new ValueError.INVALID (@"“$keys”: tmux has no $key key");
        if ("Ctrl" in step.mods && one_letter (key))
            key = Common.lower (key);
        key = TMUX_KEYS ()[key] ?? key;
        var b = new StringBuilder ();
        foreach (var m in step.mods)
            b.append (mod_prefix (m));
        return b.str + key;
    }

    /* "\ n" → "<Bslash>n", "Ctrl + P" → "<C-p>": keys as Neovim's keymap takes them. */
    public string nvim (string keys) throws ValueError {
        var b = new StringBuilder ();
        foreach (var step in steps_of ("nvim", keys)) {
            var key = step.key;
            if ("Super" in step.mods || key in MOUSE)
                throw new ValueError.INVALID (@"“$keys”: Neovim in a terminal doesn't see this key");
            if (key.char_count () > 1 && !NVIM_KEYS ().contains (key))
                throw new ValueError.INVALID (@"“$keys”: Neovim has no $key key");
            if ("Ctrl" in step.mods && one_letter (key))
                key = Common.lower (key);   // <C-p> and <C-P> are the same key
            var name = NVIM_KEYS ()[key];
            if (step.mods.length > 0) {
                b.append ("<");
                foreach (var m in step.mods)
                    b.append (mod_prefix (m));
                b.append ((name ?? "") != "" ? name : key);
                b.append (">");
            } else if (name != null && name != "" && name != "+") {
                b.append (@"<$name>");
            } else {
                b.append ((name ?? "") != "" ? name : key);
            }
        }
        return b.str;
    }

    /* A tmux key as tmux.conf can read it: quoted unless it's a plain word. */
    public string tmux_quoted (string key) {
        var word = key != "";
        int i = 0;
        unichar c;
        while (key.get_next_char (ref i, out c))
            if (!(c.isalnum () || c == '_' || c == '-'))
                word = false;
        if (word)
            return key;
        return key.contains ("'") ? @"\"$key\"" : @"'$key'";
    }

    // ── What `rice apply` draws ──────────────────────────────────────────────

    /* A table's member as an object, or none (anything else is none). */
    Json.Object? object_of (Json.Object? obj, string name) {
        if (obj == null || !obj.has_member (name))
            return null;
        var node = obj.get_member (name);
        return node.get_node_type () == Json.NodeType.OBJECT ? node.get_object () : null;
    }

    /* {name: [keys]} of an app, from rice.toml [shortcuts.APP] (a missing one at its default). */
    public HashTable<string, GenericArray<string>> values (Json.Object lead, string app) {
        var mine = object_of (object_of (lead, "shortcuts"), app);
        var out_vals = new HashTable<string, GenericArray<string>> (str_hash, str_equal);
        foreach (var s in CATALOGUE (app)) {
            var keys = new GenericArray<string> ();
            var given = mine != null && mine.has_member (s.name) ? as_list (mine.get_member (s.name)) : s.keys;
            foreach (var k in given)
                keys.add (k);
            out_vals[s.name] = keys;
        }
        return out_vals;
    }

    /* The keys of a GenericArray as an array. */
    public string[] list_of (GenericArray<string> keys) {
        string[] out_keys = {};
        foreach (var k in keys)
            out_keys += k;
        return out_keys;
    }

    public delegate string Convert (string keys) throws ValueError;
    public delegate void Warn (string text);

    /* keys that convert: the others are left out, and said. */
    string[] keep (string app, string name, string[] keys, Convert convert, Warn? warn) {
        string[] out_keys = {};
        foreach (var k in keys) {
            try {
                out_keys += convert (k);
            } catch (ValueError e) {
                var text = @"[shortcuts.$app] $name: $(e.message), so that key is left out. Change it in Settings → Shortcuts.";
                if (warn != null)
                    warn (text);
                else
                    warn_default (text);
            }
        }
        return out_keys;
    }

    void warn_default (string text) {
        stderr.printf ("rice: %s\n", text);
        stderr.flush ();
    }

    /* Lua lines of hypr/theme.lua's M.shortcuts: name = { desc, keys }. */
    public string hypr_table (Json.Object lead, Warn? warn = null) {
        var vals = values (lead, "desktop");
        string[] lines = {};
        foreach (var s in DESKTOP ()) {
            string[] lua_keys = {};
            foreach (var k in keep ("desktop", s.name, list_of (vals[s.name]), hypr, warn))
                lua_keys += lua (k);
            lines += @"    $(s.name) = { desc = $(lua (s.desc)), keys = { $(join (", ", lua_keys)) } },";
        }
        return join ("\n", lines);
    }

    string lua (string text) {
        return "\"" + text.replace ("\\", "\\\\").replace ("\"", "\\\"") + "\"";
    }

    /* (group, [entries]) in their order. */
    public Group[] grouped (Shortcut[] entries) {
        Group[] out_groups = {};
        foreach (var s in entries) {
            var g = before_bar (s.desc);
            if (out_groups.length == 0 || out_groups[out_groups.length - 1].name != g)
                out_groups += new Group (g);
            out_groups[out_groups.length - 1].entries.add (s);
        }
        return out_groups;
    }

    /* kitty/keys.conf: a map for every shortcut you moved. Its default key is unmapped,
     * so it reaches the program in kitty (unless another shortcut has it now); the others
     * are kitty's own, so kitty maps them itself. */
    public string kitty_lines (Json.Object lead, Warn? warn = null) {
        var vals = values (lead, "kitty");
        var now = new HashTable<string, bool> (str_hash, str_equal);
        foreach (var keys in vals.get_values ())
            foreach (var k in keys)
                if (ok (kitty, k))
                    now[try_convert (kitty, k)] = true;
        string[] lines = {};
        string[] freed = {};
        foreach (var s in KITTY ())
            foreach (var d in s.keys)
                if (!now.contains (try_convert (kitty, d)))
                    freed += d;
        if (freed.length > 0) {
            lines += "";
            lines += "# kitty's own keys you moved: they reach the program in kitty now";
            foreach (var d in freed)
                lines += @"map $(try_convert (kitty, d))";
        }
        foreach (var group in grouped (KITTY ())) {
            string[] maps = {};
            foreach (var s in group.entries) {
                if (same_keys ("kitty", list_of (vals[s.name]), s.keys))
                    continue;   // kitty's own key for its own job: kitty maps it
                foreach (var k in keep ("kitty", s.name, list_of (vals[s.name]), kitty, warn))
                    maps += @"map $(ljust (k, 24)) $(s.@do)";
            }
            if (maps.length > 0) {
                lines += "";
                lines += @"# $(group.name)";
                foreach (var m in maps)
                    lines += m;
            }
        }
        return join ("\n", lines);
    }

    /* A conversion of keys known to be good (the defaults): "" if they weren't. */
    string try_convert (Convert convert, string keys) {
        try {
            return convert (keys);
        } catch (ValueError e) {
            return "";
        }
    }

    bool ok (Convert convert, string keys) {
        try {
            convert (keys);
            return true;
        } catch (ValueError e) {
            return false;
        }
    }

    /* A tmux command with bind's options first → (options, command). */
    public void tmux_split (string @do, out string opts, out string cmd) {
        string[] o = {};
        var words = @do.split (" ");
        var i = 0;
        while (i < words.length && (words[i] == "-r" || words[i] == "-T")) {
            o += words[i++];
            if (o[o.length - 1] == "-T" && i < words.length)
                o += words[i++];
        }
        opts = join (" ", o);
        cmd = join (" ", words[i:words.length]);
    }

    /* bind's options (tmux_split) → the key table its key goes in: "prefix", or -T's. */
    public string tmux_table (string opts) {
        if (!opts.contains ("-T "))
            return "prefix";
        var after = opts.split ("-T ")[1];
        var words = split_ws (after);
        return words.length > 0 ? words[0] : "";
    }

    string table_of (Shortcut s) {
        string opts, cmd;
        tmux_split (s.@do, out opts, out cmd);
        return tmux_table (opts);
    }

    /* tmux/keys.conf: the prefix, then a bind for every shortcut you moved, whose
     * default key is unbound (the others are tmux's own, so tmux binds them itself). A
     * key you used before and moved off again keeps its old job until tmux restarts: a
     * reloaded tmux.conf only adds binds. */
    public string tmux_lines (Json.Object lead, Warn? warn = null) {
        var vals = values (lead, "tmux");
        string[] lines = {};
        var given = keep ("tmux", "prefix", list_of (vals["prefix"]), tmux, warn);
        vals.remove ("prefix");
        var prefix = given.length > 0 ? given[0] : "C-b";
        lines += @"set -g prefix $(tmux_quoted (prefix))";   // a bare ' would take the rest of the file with it
        if (prefix != "C-b")
            lines += "unbind C-b";
        lines += @"bind $(tmux_quoted (prefix)) send-prefix";
        Shortcut[] entries = {};
        foreach (var s in TMUX ())
            if (s.name != "prefix")
                entries += s;
        var now = new HashTable<string, bool> (str_hash, str_equal);
        now["prefix\n" + prefix] = true;   // the prefix may be a default key that was moved
        foreach (var s in entries)
            foreach (var k in vals[s.name])
                if (ok (tmux, k))
                    now[table_of (s) + "\n" + try_convert (tmux, k)] = true;
        string[] freed = {};
        foreach (var s in entries) {
            var table = table_of (s);
            foreach (var d in s.keys) {
                if (!now.contains (table + "\n" + try_convert (tmux, d))) {
                    var t = table == "prefix" ? "" : @"-T $table ";
                    var key = tmux_quoted (try_convert (tmux, d));
                    freed += @"unbind $t$key";
                }
            }
        }
        if (freed.length > 0) {
            lines += "";
            lines += "# default keys you moved";
            foreach (var f in freed)
                lines += f;
        }
        foreach (var group in grouped (entries)) {
            string[] binds = {};
            foreach (var s in group.entries) {
                if (same_keys ("tmux", list_of (vals[s.name]), s.keys))
                    continue;   // tmux's own key for its own job: tmux binds it
                string opts, cmd;
                tmux_split (s.@do, out opts, out cmd);
                foreach (var k in keep ("tmux", s.name, list_of (vals[s.name]), tmux, warn)) {
                    string[] words = {};
                    foreach (var x in new string[] {"bind", opts, tmux_quoted (k), cmd})
                        if (x != "")
                            words += x;
                    binds += join (" ", words);
                }
            }
            if (binds.length > 0) {
                lines += "";
                lines += @"# $(group.name)";
                foreach (var b in binds)
                    lines += b;
            }
        }
        return join ("\n", lines);
    }

    /* nvim/lua/hyppuccin/keys.lua: a Lua table row for every key you gave a command
     * (shortcuts.lua maps them in Normal mode); none at the defaults. */
    public string nvim_lines (Json.Object lead, Warn? warn = null) {
        var vals = values (lead, "nvim");
        string[] lines = {};
        foreach (var s in NVIM ()) {
            foreach (var k in vals[s.name]) {
                foreach (var lhs in keep ("nvim", s.name, {k}, nvim, warn))
                    lines += @"  { lhs = $(lua (lhs)), cmd = $(lua (s.@do)), desc = $(lua (after_bar (s.desc))), "
                             + @"shown = $(lua (shown ("nvim", k))) },";
            }
        }
        return join ("\n", lines);
    }

    /* Whether two lists of keys are the same keys, in the same order. */
    public bool same_keys (string app, string[] a, string[] b) {
        try {
            string[] na = {}, nb = {};
            foreach (var k in a)
                na += normal (app, k);
            foreach (var k in b)
                nb += normal (app, k);
            if (na.length != nb.length)
                return false;
            for (var i = 0; i < na.length; i++)
                if (na[i] != nb[i])
                    return false;
            return true;
        } catch (ValueError e) {
            return false;
        }
    }

    /* An app's convert: its keys in its own words. */
    public Convert converter (string app) {
        switch (app) {
            case "kitty": return kitty;
            case "tmux": return tmux;
            case "nvim": return nvim;
            default: return hypr;
        }
    }

    /* What's wrong in rice.toml [shortcuts]: names hyppuccin doesn't have, keys that
     * aren't keys, keys two shortcuts of an app share, and in kitty a key that begins
     * another's keys in a row: it only ever sees one of the two. */
    public string[] problems (Json.Object lead) {
        string[] out_lines = {};
        var mine = object_of (lead, "shortcuts");
        if (mine != null)
            foreach (var app in mine.get_members ())
                if (!(app in APPS))
                    out_lines += @"[shortcuts.$app]: hyppuccin has shortcuts for $(join (", ", APPS))";
        foreach (var app in APPS) {
            var table = object_of (mine, app);
            if (table != null)
                foreach (var name in table.get_members ())
                    if (!BY_NAME (app).contains (name))
                        out_lines += @"[shortcuts.$app] $name: hyppuccin has no shortcut by this name";
            string[] seen_names = {}, seen_keys = {}, seen_where = {};
            var vals = values (lead, app);
            var convert = converter (app);
            foreach (var s in CATALOGUE (app)) {
                foreach (var k in vals[s.name]) {
                    try {
                        convert (k);
                    } catch (ValueError e) {
                        out_lines += @"[shortcuts.$app] $(s.name): $(e.message)";
                        continue;
                    }
                    if (s.name == "prefix")
                        continue;
                    var where = app == "tmux" ? table_of (s) : "";
                    for (var i = 0; i < seen_names.length; i++) {
                        if (seen_names[i] == s.name || seen_where[i] != where)
                            continue;
                        if (same (app, k, seen_keys[i]))
                            out_lines += @"[shortcuts.$app] $(seen_names[i]) and $(s.name) both have $k";
                        else if (app == "kitty" && begins (app, k, seen_keys[i]))
                            out_lines += @"[shortcuts.$app] $(s.name) has $k, and $(seen_names[i]) begins with it";
                        else if (app == "kitty" && begins (app, seen_keys[i], k))
                            out_lines += @"[shortcuts.$app] $(seen_names[i]) has $(seen_keys[i]), and $(s.name) begins with it";
                    }
                    seen_names += s.name;
                    seen_keys += k;
                    seen_where += where;
                }
            }
        }
        return out_lines;
    }
}
