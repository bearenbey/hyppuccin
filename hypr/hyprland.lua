-- Hyprland config — see https://wiki.hypr.land/configuring/

-- Autologin lock. FIRST, before anything that could fail: a Lua error further
-- down stops the rest of this file, and the lock must not depend on it.
-- greetd (greetd/config.toml) autologins with RICE_AUTOLOGIN=1, and normally
-- also starts Hyprland with --locked-cmd (RICE_LOCKED_CMD=1), so the compositor
-- runs hyprlock itself, even in safe mode after a crash. This is the backstop:
-- if hyprlock hasn't appeared within 3 s, start it here. If hyprlock fails
-- (exits non-zero without an unlock), end the session: autologin must never
-- leave the desktop open. A crash after locking is safe anyway: the screen
-- stays locked (misc.allow_session_lock_restore).
if os.getenv("RICE_AUTOLOGIN") == "1" then
    hl.on("hyprland.start", function()
        local lock = "hyprlock --grace 0 --immediate-render --no-fade-in || hyprctl dispatch 'hl.dsp.exit()'"
        if os.getenv("RICE_LOCKED_CMD") == "1" then
            hl.exec_cmd("for i in $(seq 30); do pidof hyprlock >/dev/null && exit 0; sleep 0.1; done; " .. lock)
        else
            hl.exec_cmd(lock)
        end
    end)
end

-- Colours, fonts, corner radius, gaps and border come from theme.lua, which
-- `rice apply` generates from rice.toml + themes/ (don't hardcode them here).
local home  = os.getenv("HOME")
local theme = dofile(home .. "/.config/hypr/theme.lua")

-- What the desktop saves for itself (Settings, Waybar) lives in
-- ~/.local/state/rice: monitor modes and workspace layouts are read below.
local state_dir = (os.getenv("XDG_STATE_HOME") or (home .. "/.local/state")) .. "/rice"
local function state_lines(name)   -- a state file's lines; none until it's first saved
    local lines, f = {}, io.open(state_dir .. "/" .. name, "r")
    if f then
        for line in f:lines() do lines[#lines + 1] = line end
        f:close()
    end
    return lines
end

local function shell_output(cmd)   -- what a shell command prints; "" if it can't run
    local p = io.popen(cmd)
    if not p then return "" end
    local out = p:read("a") or ""
    p:close()
    return out
end


---------------------------------
---- MONITORS AND WORKSPACES ----
---------------------------------

-- See https://wiki.hypr.land/configuring/core/monitors/
-- Each screen's mode, scale and adaptive sync, as kept in Settings → Displays
-- (waybar/scripts/monitors.py): "desc:<make model serial>" lines follow that
-- monitor to any port, so another monitor in the same port starts fresh; the
-- laptop panel is kept by its port. Older "<port> <mode> <scale> <vrr>" lines
-- still load. Rules go in the file's order, so an old port line and the newer
-- desc: line for the same monitor always apply the same way round.
local saved_monitors, saved_order = {}, {}
for _, line in ipairs(state_lines("monitors")) do
    local screen, mode, scale, vrr = line:match("^([^\t]+)\t(%S+)\t(%S+)\t(%d)$")
    if not screen then screen, mode, scale, vrr = line:match("^(%S+)%s+(%S+)%s+(%S+)%s+(%d)$") end
    if screen then
        if not saved_monitors[screen] then saved_order[#saved_order + 1] = screen end
        saved_monitors[screen] = { mode = mode, scale = scale, vrr = tonumber(vrr) }
    end
end

-- A screen nobody has set up yet: its preferred mode, scaled for its size.
hl.monitor({ output = "", mode = "preferred", position = "auto", scale = "auto" })
for _, screen in ipairs(saved_order) do
    local s = saved_monitors[screen]
    if not screen:match("^eDP") then   -- the laptop panel: below
        hl.monitor({ output = screen, mode = s.mode, position = "auto", scale = s.scale, vrr = s.vrr })
    end
end

-- The laptop panel is off while an external screen is plugged in (unless
-- rice.toml [displays] laptop_screen), so the laptop alone still has a display.
-- The glob matches DP-*/HDMI-* connectors but not eDP-1.
-- With boot autologin Hyprland starts (~5 s) before nvidia-drm has probed DP-2,
-- so the start-up check sees no external screen. DP-2 then arrives as a hotplug,
-- and the handlers below react to external outputs only (reacting to eDP-1's own
-- event while DP-2 is still unprobed would light eDP-1).
local displays = theme.displays or {}
local function external_connected()
    local status = shell_output("cat /sys/class/drm/card*-DP-*/status /sys/class/drm/card*-HDMI-*/status 2>/dev/null")
    return ("\n" .. status):find("\nconnected") ~= nil
end

local function laptop_panel()   -- returns whether the panel is on
    local s = saved_monitors["eDP-1"] or {}
    local off = external_connected() and not displays.laptop_screen
    hl.monitor({
        output   = "eDP-1",
        mode     = s.mode or "preferred",
        position = "auto",
        scale    = s.scale or "auto",
        vrr      = s.vrr,
        disabled = off,
    })
    return not off
end
laptop_panel()

-- Plugged in or out: the laptop panel follows, the bar's brightness looks for the
-- screen in use again, and a notification says what happened
-- (hypr/scripts/display-notify.sh; not at login).
local function hotplug(event)
    return function(m)
        local name = type(m) == "string" and m or (m and m.name) or ""
        -- external outputs only, and only names that are safe in a shell command
        if not (name:match("^DP%-[%w-]*$") or name:match("^HDMI%-[%w-]*$")) then return end
        local laptop = laptop_panel() and "on" or "off"
        hl.exec_cmd("~/.config/waybar/scripts/brightness.py sync")
        hl.exec_cmd("~/.config/hypr/scripts/display-notify.sh " .. event .. " " .. name .. " " .. laptop)
    end
end
hl.on("monitor.added", hotplug("added"))
hl.on("monitor.removed", hotplug("removed"))

-- Workspaces 1-10 belong to the main display (rice.toml [displays] main, picked
-- in Settings → Displays), starting at 1. With boot autologin the laptop panel is
-- briefly the only output and takes 1-5, so a late external hotplug started at 6.
-- These rules move them to the main display when it arrives; without it they
-- stay wherever they are.
-- Each workspace also gets its tiling layout: rice.toml [tiling] default, or the
-- one picked by clicking its number in Waybar (waybar/scripts/workspaces.py saves
-- the picks as "<workspace> <layout>" lines).
local saved_layouts = {}
for _, line in ipairs(state_lines("workspace-layouts")) do
    local ws, layout = line:match("^(%S+)%s+(%S+)$")
    if ws then saved_layouts[ws] = layout end
end

local main_display = displays.main ~= "" and displays.main or nil
for i = 1, 10 do
    local ws = tostring(i)
    hl.workspace_rule({ workspace = ws, monitor = main_display, default = (i == 1),
                        layout = saved_layouts[ws] or theme.tiling })
end


---------------------
---- MY PROGRAMS ----
---------------------

local terminal    = "kitty"
local fileManager = "~/.config/hypr/scripts/files.py"   -- Super + E: the file manager you install (hyppuccin has none), or put its command here
local menu        = "~/.config/rofi/scripts/launcher.sh"   -- app drawer, in the order from Settings → Launcher


-------------------
---- AUTOSTART ----
-------------------

hl.on("hyprland.start", function()
    -- the text setting (ENVIRONMENT VARIABLES below) for what systemd starts: first, and
    -- waited for (~4 ms), as waybar may D-Bus-start swaync before the line below does
    shell_output("systemctl --user import-environment FREETYPE_PROPERTIES")
    hl.exec_cmd("waybar")
    hl.exec_cmd("hyprpaper")
    hl.exec_cmd("hypridle")
    -- via systemd, not a bare exec: waybar's swaync-client D-Bus-activates
    -- swaync.service too, and the two copies raced ("already running", unit failed).
    hl.exec_cmd("systemctl --user start swaync")
    hl.exec_cmd("systemctl --user start hyprpolkitagent")
    hl.exec_cmd("swayosd-server")   -- volume pop-up (swayosd/, media keys below)
    -- Clipboard history (pick.sh clipboard, in the app drawer): wiped at every login and capped at 100
    -- items, so copied passwords don't pile up on disk across reboots.
    hl.exec_cmd("cliphist wipe; wl-paste --type text --watch cliphist -max-items 100 store")
    hl.exec_cmd("sleep 1; wl-paste --type image --watch cliphist -max-items 100 store")
    -- Settings → Accessibility: screen reader and on-screen keyboard, when turned on
    if theme.a11y.screen_reader then hl.exec_cmd("command -v orca && orca --replace") end
    if theme.a11y.keyboard then hl.exec_cmd("command -v squeekboard && squeekboard") end
end)


-------------------------------
---- ENVIRONMENT VARIABLES ----
-------------------------------

-- See https://wiki.hypr.land/configuring/core/environment-variables/

-- hyppuccin's commands live in ~/.local/bin (hyppuccin, rice, rice-settings, setwall),
-- which Arch's login shell doesn't put on the PATH: add it for everything started from
-- the desktop, terminals included. At the end, so it never hides a system command;
-- only once, so a reload doesn't add it again.
do
    local bin = home .. "/.local/bin"
    local path = os.getenv("PATH") or "/usr/local/sbin:/usr/local/bin:/usr/bin"
    if not (":" .. path .. ":"):find(":" .. bin .. ":", 1, true) then
        hl.env("PATH", path .. ":" .. bin)
    end
end

-- cursor: the theme from rice.toml [input] cursor_theme (Settings → Input devices),
-- the size from [accessibility] cursor_size (Settings → Accessibility)
local cursor_theme = theme.input.cursor_theme or "Adwaita"
local cursor_size  = tostring(theme.a11y.cursor_size)
hl.env("XCURSOR_THEME", cursor_theme)
hl.env("HYPRCURSOR_THEME", cursor_theme)
hl.env("XCURSOR_SIZE", cursor_size)
hl.env("HYPRCURSOR_SIZE", cursor_size)

-- Qt apps: theme/fonts/colours from ~/.config/qt6ct (needs the qt6ct package)
hl.env("QT_QPA_PLATFORMTHEME", "qt6ct")
hl.env("QT_QPA_PLATFORM", "wayland;xcb")
hl.env("QT_WAYLAND_DISABLE_WINDOWDECORATION", "1")

-- Text: FreeType's stem darkening thickens thin strokes a little before smoothing,
-- so light text on the dark glass reads fuller at ~90 DPI (GTK, Qt, kitty, browsers).
-- darkening-parameters: stem width → how much darker, in 1/1000 px; a little more than
-- FreeType's own (500,400,1000,275,1667,275,2333,0), for the weight macOS gives text.
-- It needs slight hinting (fonts.conf): with none, FreeType skips the darkening.
-- The services systemd starts (swaync, the password pop-up) get it at login (AUTOSTART).
local darken = "darkening-parameters=500,500,1000,450,1667,400,2333,100"
hl.env("FREETYPE_PROPERTIES", "autofitter:no-stem-darkening=0 cff:no-stem-darkening=0"
    .. " autofitter:" .. darken .. " cff:" .. darken)

-- The graphics card that runs the desktop (the one the boot screen came up on).
-- NVIDIA's own driver needs a few variables, see https://wiki.hypr.land/nvidia/;
-- Mesa (AMD, Intel) finds its own way, so nothing is forced there. Settings → Graphics.
local function desktop_gpu_driver()   -- "nvidia", "amdgpu", "i915", "xe" … or ""
    local drivers = shell_output("for d in /sys/class/drm/card[0-9]*/device; do "
        .. "[ \"$(cat \"$d/boot_vga\" 2>/dev/null)\" = 1 ] && basename \"$(readlink -f \"$d/driver\")\"; done 2>/dev/null")
    return drivers:match("^[^\n]*")   -- the first one
end
if desktop_gpu_driver() == "nvidia" then
    hl.env("__GLX_VENDOR_LIBRARY_NAME", "nvidia")
    -- rice.toml [graphics] video_decoding (Settings → Graphics), at once: `rice apply`
    -- reloads Hyprland, which runs this again, and the apps started after it follow
    if (theme.graphics or {}).video_decoding ~= false then
        hl.env("LIBVA_DRIVER_NAME", "nvidia")
        hl.env("NVD_BACKEND", "direct")      -- libva-nvidia-driver: hardware video decoding
    else   -- a reload can't unset a variable, but an empty driver name stops VA-API: apps decode in software
        hl.env("LIBVA_DRIVER_NAME", "")
    end
end
hl.env("ELECTRON_OZONE_PLATFORM_HINT", "auto")


-----------------------
---- LOOK AND FEEL ----
-----------------------

-- See https://wiki.hypr.land/configuring/core/config-options/
hl.config({
    general = {
        gaps_in  = theme.gaps_in,
        gaps_out = theme.gaps_out,

        border_size = theme.border_size,

        col = {
            -- rice.toml shape.border_opacity: softer outlines make big rounded corners look smoother.
            -- DESIGN.md → Colour: accent for focus, surface for inactive window borders
            active_border   = theme.rgba("accent", theme.border_opacity or 1),
            inactive_border = theme.rgba("surface", theme.border_opacity or 1),
        },

        resize_on_border = false,

        -- See https://wiki.hypr.land/configuring/extra/tearing/ before turning this on
        allow_tearing = false,

        layout = theme.tiling,   -- rice.toml [tiling]; per workspace: see workspace rules above
    },

    decoration = {
        rounding       = theme.radius,
        rounding_power = 3,   -- 2 = quarter circles; 3 eases the curve into the straight edges

        active_opacity   = 1.0,
        inactive_opacity = 1.0,

        -- depth comes from glass and borders; the only shadow is on lock-screen text (DESIGN.md)
        shadow = {
            enabled      = false,
            range        = 4,
            render_power = 3,
            color        = theme.argb("shadow", 0.933),
        },

        blur = {
            enabled    = true,
            size       = theme.glass.blur_size,     -- rice.toml [glass]
            passes     = theme.glass.blur_passes,
            vibrancy   = 0.35,
            brightness = 1.0,
            noise      = 0.02,
        },
    },

    animations = {
        enabled = not theme.a11y.reduce_motion,   -- Settings → Accessibility → Reduce motion
    },
})

-- See https://wiki.hypr.land/configuring/core/animations/
hl.curve("easeOutQuint",   { type = "bezier", points = { {0.23, 1},    {0.32, 1}    } })
hl.curve("linear",         { type = "bezier", points = { {0, 0},       {1, 1}       } })
hl.curve("almostLinear",   { type = "bezier", points = { {0.5, 0.5},   {0.75, 1}    } })
hl.curve("quick",          { type = "bezier", points = { {0.15, 0},    {0.1, 1}     } })

hl.curve("easy",           { type = "spring", mass = 1, stiffness = 238.1191, damping = 24.21279333 })

hl.animation({ leaf = "global",        enabled = true,  speed = 10,   bezier = "default" })
hl.animation({ leaf = "border",        enabled = true,  speed = 5.39, bezier = "easeOutQuint" })
hl.animation({ leaf = "windows",       enabled = true,  speed = 4.79, spring = "easy" })
hl.animation({ leaf = "windowsIn",     enabled = true,  speed = 4.1,  spring = "easy",         style = "popin 87%" })
hl.animation({ leaf = "windowsOut",    enabled = true,  speed = 1.49, bezier = "linear",       style = "popin 87%" })
hl.animation({ leaf = "fadeIn",        enabled = true,  speed = 1.73, bezier = "almostLinear" })
hl.animation({ leaf = "fadeOut",       enabled = true,  speed = 1.46, bezier = "almostLinear" })
hl.animation({ leaf = "fade",          enabled = true,  speed = 3.03, bezier = "quick" })
hl.animation({ leaf = "layers",        enabled = true,  speed = 3.81, bezier = "easeOutQuint" })
hl.animation({ leaf = "layersIn",      enabled = true,  speed = 4,    bezier = "easeOutQuint", style = "fade" })
hl.animation({ leaf = "layersOut",     enabled = true,  speed = 1.5,  bezier = "linear",       style = "fade" })
hl.animation({ leaf = "fadeLayersIn",  enabled = true,  speed = 1.79, bezier = "almostLinear" })
hl.animation({ leaf = "fadeLayersOut", enabled = true,  speed = 1.39, bezier = "almostLinear" })
hl.animation({ leaf = "workspaces",    enabled = true,  speed = 1.94, bezier = "almostLinear", style = "fade" })
hl.animation({ leaf = "workspacesIn",  enabled = true,  speed = 1.21, bezier = "almostLinear", style = "fade" })
hl.animation({ leaf = "workspacesOut", enabled = true,  speed = 1.94, bezier = "almostLinear", style = "fade" })
hl.animation({ leaf = "zoomFactor",    enabled = true,  speed = 7,    bezier = "quick" })


-----------------
---- LAYOUTS ----
-----------------

hl.config({
    dwindle = {
        preserve_split = true,
        default_split_ratio = 1.1,  -- 1.0 = 50/50; >1 makes the left/top window bigger (1.1 ≈ 55/45)
    },
    master = {
        mfact      = 0.55,      -- master window's share of the width
        new_status = "slave",   -- new windows join the stack; the master stays put
    },
    scrolling = {
        column_width             = 0.5,    -- new columns are half the screen wide
        explicit_column_widths   = "0.333, 0.5, 0.667, 1.0",
        fullscreen_on_one_column = true,   -- a lone window fills the screen
        focus_fit_method         = 1,      -- scroll just enough to show the focused column
    },
})


----------------
----  MISC  ----
----------------

hl.config({
    misc = {
        force_default_wallpaper = 0,    -- hyprpaper handles the wallpaper
        disable_hyprland_logo   = true,
        font_family             = theme.font_ui,
        -- If hyprlock dies or hangs (it did when DP-2 dropped out during resume
        -- from suspend), a new hyprlock can take over the lock from a TTY
        -- instead of leaving the "lockscreen crashed" screen up.
        allow_session_lock_restore = true,
    },
    group = {
        groupbar = {
            font_family = theme.font_ui,
            font_size   = theme.type_small,
        },
    },
    layers = {
        allow_new_top_layers_over_existing_fullscreen = true,
    },
    render = {
        -- Don't switch the monitor's HDR/colour mode when a colour-managed app
        -- (Brave/YouTube) goes fullscreen. On the NVIDIA driver that switch hangs
        -- for ~3 s ("nvidia-drm: Flip event timeout") on every enter/exit.
        cm_auto_hdr = 0,
    },
})


---------------
---- INPUT ----
---------------

hl.config({
    -- Keyboard, mouse and touchpad come from rice.toml [input] (Settings → Input devices)
    input = {
        kb_layout    = theme.input.kb_layout,
        kb_variant   = theme.input.kb_variant,
        kb_model     = "",
        kb_options   = theme.input.kb_options,
        kb_rules     = "",
        repeat_rate  = theme.input.repeat_rate,
        repeat_delay = theme.input.repeat_delay,
        numlock_by_default = theme.input.numlock,

        follow_mouse = 1,

        sensitivity    = theme.input.sensitivity,   -- -1.0 … 1.0, 0 = unchanged
        accel_profile  = theme.input.accel,         -- adaptive | flat
        left_handed    = theme.input.left_handed,
        natural_scroll = theme.input.natural_scroll,

        touchpad = {
            natural_scroll       = theme.input.touchpad.natural_scroll,
            tap_to_click         = theme.input.touchpad.tap_to_click,
            disable_while_typing = theme.input.touchpad.disable_while_typing,
            scroll_factor        = theme.input.touchpad.scroll_factor,
        },
    },
})

hl.gesture({
    fingers   = 3,
    direction = "horizontal",
    action    = "workspace",
})

-- Mice with their own speed and acceleration (rice.toml [input.mice], Settings →
-- Input devices); anything they don't set comes from the input block above.
-- See https://wiki.hypr.land/configuring/core/devices/
for _, m in ipairs(theme.input.mice or {}) do
    for _, name in ipairs(m.devices) do
        hl.device({ name = name, sensitivity = m.sensitivity, accel_profile = m.accel })
    end
end


---------------------
---- KEYBINDINGS ----
---------------------

local scripts = "~/.config/hypr/scripts/"
local waybar_scripts = "~/.config/waybar/scripts/"

-- Every shortcut has a name. Its keys and description come from theme.lua:
-- rice.toml [shortcuts.desktop] holds the keys (Settings → Shortcuts),
-- tools/shortcuts.py every name with its default keys and description
-- ("Category|What it does", as `hyprctl binds` shows it).
local shortcuts = theme.shortcuts or {}
local function bind(name, action, opts)
    local s = shortcuts[name]
    if not s then return end   -- a name this theme.lua doesn't have yet: `rice apply` draws it
    for _, keys in ipairs(s.keys) do   -- none: the shortcut is off
        local o = { description = s.desc }
        for k, v in pairs(opts or {}) do o[k] = v end
        hl.bind(keys, action, o)
    end
end

-- See https://wiki.hypr.land/configuring/core/binds/
-- Stock keys only (DESIGN.md): the keys of Hyprland's example config
-- (/usr/share/hypr/hyprland.lua), doing their job there, and three of hyppuccin's:
-- the wallpaper picker, the VPN check and the screen reader. hyppuccin's other
-- actions are bound here with no key (""): Settings → Shortcuts gives them one.

-- Apps
bind("terminal",     hl.dsp.exec_cmd(terminal))
bind("app_drawer",   hl.dsp.exec_cmd(menu))
bind("file_manager", hl.dsp.exec_cmd(fileManager))
-- No key unless you give one: Settings and the notification centre, as the bar's buttons open them
bind("settings",      hl.dsp.exec_cmd("setsid -f ~/.local/bin/rice-settings"))
bind("notifications", hl.dsp.exec_cmd("swaync-client -t -sw"))

-- Windows
bind("close_window", hl.dsp.window.close())
bind("float",        hl.dsp.window.float({ action = "toggle" }))
bind("pseudo_tile",  hl.dsp.window.pseudo())
bind("toggle_split", hl.dsp.layout("togglesplit"))   -- dwindle only
for _, dir in ipairs({ "left", "right", "up", "down" }) do
    bind("focus_" .. dir, hl.dsp.focus({ direction = dir }))
end

-- move and resize with Super + left / right mouse button, dragging
bind("drag_move",   hl.dsp.window.drag(),   { mouse = true })
bind("drag_resize", hl.dsp.window.resize(), { mouse = true })

-- No key unless you give one (Settings → Shortcuts → Desktop → Windows)
bind("fullscreen",      hl.dsp.window.fullscreen())
bind("window_switcher", hl.dsp.exec_cmd("rofi -show window"))
for _, dir in ipairs({ "left", "right", "up", "down" }) do
    bind("move_window_" .. dir, hl.dsp.window.move({ direction = dir }))
end
bind("narrower", hl.dsp.window.resize({ x = -40, y = 0,   relative = true }), { repeating = true })
bind("wider",    hl.dsp.window.resize({ x = 40,  y = 0,   relative = true }), { repeating = true })
bind("shorter",  hl.dsp.window.resize({ x = 0,   y = -40, relative = true }), { repeating = true })
bind("taller",   hl.dsp.window.resize({ x = 0,   y = 40,  relative = true }), { repeating = true })

-- Workspaces: Super + [0-9] to switch, + Shift to move the window there
for i = 1, 10 do
    bind("workspace_" .. i,         hl.dsp.focus({ workspace = i }))
    bind("move_to_workspace_" .. i, hl.dsp.window.move({ workspace = i }))
end

-- Scroll through the workspaces with windows (Super + scroll)
bind("scroll_next_workspace",     hl.dsp.focus({ workspace = "e+1" }))
bind("scroll_previous_workspace", hl.dsp.focus({ workspace = "e-1" }))

-- Special workspace (scratchpad)
bind("scratchpad",         hl.dsp.workspace.toggle_special("magic"))
bind("move_to_scratchpad", hl.dsp.window.move({ workspace = "special:magic" }))

-- hyppuccin's own: the wallpaper picker, and the VPN + DNS leak check in a floating
-- kitty window (popup.sh, window rule "vpncheck")
bind("wallpaper", hl.dsp.exec_cmd(scripts .. "setwall.sh"))
bind("vpn_check", hl.dsp.exec_cmd(scripts .. "popup.sh vpncheck 'VPN check' " .. scripts .. "vpncheck.sh --popup"))

-- The tools: in the app drawer (install.sh writes their entries), no key unless you
-- give one. Screenshots go to ~/Pictures/Screenshots and the clipboard; satty
-- (satty/config.toml) draws on one. The quick note is a floating Neovim, appended to
-- quicknotes.md (window rule "quicknote"); focus mode hides the bar, the gaps and
-- notifications.
local shot = scripts .. "screenshot.sh "
bind("screenshot_region", hl.dsp.exec_cmd(shot .. "region"))
bind("screenshot_window", hl.dsp.exec_cmd(shot .. "window"))
bind("screenshot_screen", hl.dsp.exec_cmd(shot .. "screen"))
bind("screenshot_draw",   hl.dsp.exec_cmd(shot .. "draw"))
bind("clipboard_history", hl.dsp.exec_cmd(scripts .. "pick.sh clipboard"))
bind("emoji",             hl.dsp.exec_cmd(scripts .. "pick.sh emoji"))
bind("calculator",        hl.dsp.exec_cmd(scripts .. "pick.sh calculator"))
bind("quick_note",        hl.dsp.exec_cmd(scripts .. "quicknote.sh"))
bind("focus_mode",        hl.dsp.exec_cmd(scripts .. "focus.sh"))

-- Accessibility (a11y.sh; Settings → Accessibility). The screen reader keeps its key:
-- someone who can't see the screen can't reach the switch in Settings without it.
bind("screen_reader",      hl.dsp.exec_cmd(scripts .. "a11y.sh reader"))
bind("on_screen_keyboard", hl.dsp.exec_cmd(scripts .. "a11y.sh keyboard"))

-- Session: lock and the power menu have no key unless you give one. Log out is the
-- example config's exit key; logging out can't be undone, so it asks first (DESIGN.md)
bind("lock",       hl.dsp.exec_cmd(scripts .. "lock.sh"))
bind("power_menu", hl.dsp.exec_cmd("~/.config/rofi/scripts/powermenu.sh"))
bind("log_out",    hl.dsp.exec_cmd("~/.config/rofi/scripts/powermenu.sh logout"))

-- Volume and media keys
-- swayosd-client changes the value and shows the pop-up (swayosd/style.css);
-- the ceiling is max_volume in swayosd/config.toml
local osd = "swayosd-client --monitor \"$(hyprctl activeworkspace -j | jq -r .monitor)\" "
bind("volume_up",      hl.dsp.exec_cmd(osd .. "--output-volume raise"),       { locked = true, repeating = true })
bind("volume_down",    hl.dsp.exec_cmd(osd .. "--output-volume lower"),       { locked = true, repeating = true })
bind("mute",           hl.dsp.exec_cmd(osd .. "--output-volume mute-toggle"), { locked = true })
bind("mute_mic",       hl.dsp.exec_cmd(osd .. "--input-volume mute-toggle"),  { locked = true })
bind("next_track",     hl.dsp.exec_cmd("playerctl next"),       { locked = true })
bind("play_pause",     hl.dsp.exec_cmd("playerctl play-pause"), { locked = true })
bind("previous_track", hl.dsp.exec_cmd("playerctl previous"),   { locked = true })

-- Brightness of the screen in use (waybar/scripts/brightness.py: an external one over
-- DDC/CI, or the laptop backlight)
local brightness = waybar_scripts .. "brightness.py "
bind("brightness_up",   hl.dsp.exec_cmd(brightness .. "up"),   { locked = true, repeating = true })
bind("brightness_down", hl.dsp.exec_cmd(brightness .. "down"), { locked = true, repeating = true })

-- The lid: logind leaves it to Hyprland (logind/rice.conf). Suspend is a setting, off
-- unless turned on (rice.toml [power], Settings → Power), because on some computers
-- (often with NVIDIA, or a dock) the screen stays black after waking. Off, closing the
-- lid locks (lock.sh, which also works after a logout). On, it suspends, hypridle
-- locking first, and only locks while another screen is connected (lid.sh). It's
-- Power's, not a shortcut, so it has no name. The sleep key does nothing: it isn't in
-- Hyprland's example config (DESIGN.md → Stock keys only), and logind ignores it.
local suspend = (theme.power or {}).suspend == true
if suspend then
    hl.bind("switch:on:Lid Switch", hl.dsp.exec_cmd(scripts .. "lid.sh suspend"), { locked = true, description = "System|Lid closed: suspend" })
else
    hl.bind("switch:on:Lid Switch", hl.dsp.exec_cmd(scripts .. "lock.sh"), { locked = true, description = "System|Lid closed: lock" })
end

-- Settings → Shortcuts switches to this empty submap while you press a
-- new shortcut, so the keys reach the Settings window instead of running their
-- binds. (A submap needs at least one bind to exist.)
-- Super + Ctrl + Alt + Escape leaves it by hand, should Settings ever die mid-capture
-- (DESIGN.md names it: it works only while Settings is waiting for a key).
hl.define_submap("rice-capture", function()
    hl.bind("SUPER + CTRL + ALT + Escape", hl.dsp.submap("reset"))
end)


--------------------------------
---- WINDOW AND LAYER RULES ----
--------------------------------

-- See https://wiki.hypr.land/configuring/core/rules/

-- Frosted layers (rice.toml [glass]): blur what's behind their see-through
-- backgrounds. GTK4 apps (the drawers, swaync, swayosd) don't need a rule:
-- they ask for blur themselves via ext-background-effect, from the
-- `backdrop-filter` in their CSS, and that overrides any layer rule.
hl.layer_rule({
    name         = "glass-waybar",
    match        = { namespace = "^waybar(-islands)?$" },   -- the bar and its end islands
    blur         = true,
    blur_popups  = true,                    -- tooltips and tray menus
    -- Blur only where something is drawn: GTK3 tooltips have an invisible
    -- margin around them, which otherwise shows as a blurred band ("shadow").
    -- Keep it tiny: the bar itself is see-through glass and must stay blurred.
    ignore_alpha = 0.01,
})
hl.layer_rule({
    name         = "glass-rofi",            -- full-screen layer: blur only where the menu draws
    match        = { namespace = "^rofi$" },
    blur         = true,
    ignore_alpha = 0.05,
})

hl.window_rule({
    -- Ignore maximize requests from all apps
    name  = "suppress-maximize-events",
    match = { class = ".*" },

    suppress_event = "maximize",
})

hl.window_rule({
    -- Fix some dragging issues with XWayland
    name  = "fix-xwayland-drags",
    match = {
        class      = "^$",
        title      = "^$",
        xwayland   = true,
        float      = true,
        fullscreen = false,
        pin        = false,
    },

    no_focus = true,
})

-- File pickers, save dialogs and other small dialogs: float, centred.
-- Matched by title, so leave out apps whose main windows carry a page or
-- command as their title (a browser tab named "Import…" isn't a dialog).
hl.window_rule({
    name  = "float-dialogs",
    match = { title = "^(Open|Save|Save As|Open File|Open Folder|Select|Choose|Rename|Export|Import|Upload|File Upload|Properties|Confirm).*",
              class = "negative:^(brave-browser|firefox|chromium|vivaldi-stable|kitty)$" },
    float  = true,
    center = true,
})

-- Windows that float, centred: the portal's file pickers and the password dialog,
-- and our own windows at a size that suits each (popup.sh and quicknote.sh give
-- their kittys these classes).
for _, w in ipairs({
    -- rule name              class                    size (own size: a window's first size)
    { "float-portal-pickers", "^(xdg-desktop-portal-gtk|hyprpolkitagent)$" },
    { "vpncheck",             "^vpncheck$",            "760 560" },    -- VPN check (Super + D)
    -- screenshot annotation: its toolbars float over the image,
    -- so small regions get room around them
    { "satty",                "^com.gabm.satty$",      min_size = "1000 600" },
    { "quicknote",            "^quicknote$",           "720 420" },    -- quick note
    { "sysupdate",            "^sysupdate$",           "980 640" },    -- system update (Waybar)
    { "rice-popup",           "^rice-popup$",          "900 560" },    -- Settings' sudo commands, passwd, virus scan
    { "rice-settings",        "^rice\\.settings$",     "1000 700" },   -- the Settings app
    { "health-popups",        "^(sysmon|healthlog)$",  "1200 760" },   -- health drawer: btop, errors, failed services
}) do
    hl.window_rule({ name = w[1], match = { class = w[2] }, float = true, center = true,
                     size = w[3], min_size = w.min_size })
end
