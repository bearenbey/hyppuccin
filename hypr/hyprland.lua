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
-- ~/.local/state/rice: monitor modes and workspace layouts are read below,
-- keybinds.json is written for Settings → Keyboard.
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
local fileManager = "dolphin"
local menu        = "~/.config/rofi/scripts/launcher.sh"   -- app drawer, in the order from Settings → Launcher


-------------------
---- AUTOSTART ----
-------------------

hl.on("hyprland.start", function()
    hl.exec_cmd("waybar")
    hl.exec_cmd("hyprpaper")
    hl.exec_cmd("hypridle")
    -- via systemd, not a bare exec: waybar's swaync-client D-Bus-activates
    -- swaync.service too, and the two copies raced ("already running", unit failed).
    hl.exec_cmd("systemctl --user start swaync")
    hl.exec_cmd("systemctl --user start hyprpolkitagent")
    hl.exec_cmd("swayosd-server")   -- volume pop-up (swayosd/, media keys below)
    -- Clipboard history (SUPER+SHIFT+V): wiped at every login and capped at 100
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

-- cursor: the theme from rice.toml [input] cursor_theme (Settings → Keyboard & mouse →
-- Input devices), the size from [accessibility] cursor_size (Settings → Accessibility)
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
    if (theme.graphics or {}).video_decoding ~= false then   -- rice.toml [graphics]
        hl.env("LIBVA_DRIVER_NAME", "nvidia")
        hl.env("NVD_BACKEND", "direct")      -- libva-nvidia-driver: hardware video decoding
    end
end
hl.env("ELECTRON_OZONE_PLATFORM_HINT", "auto")


-----------------------
---- LOOK AND FEEL ----
-----------------------

-- Refer to https://wiki.hypr.land/configuring/core/config-options/
hl.config({
    general = {
        gaps_in  = theme.gaps_in,
        gaps_out = theme.gaps_out,

        border_size = theme.border_size,

        col = {
            -- rice.toml shape.border_opacity: softer outlines make big rounded corners look smoother
            active_border   = { colors = { theme.rgba("accent", theme.border_opacity or 1),
                                           theme.rgba("selection", theme.border_opacity or 1) }, angle = 45 },
            inactive_border = theme.rgba("hover", 0.8 * (theme.border_opacity or 1)),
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

        shadow = {
            enabled      = true,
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
            font_size   = 12,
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

local mainMod = "SUPER"
local scripts = "~/.config/hypr/scripts/"
local waybar_scripts = "~/.config/waybar/scripts/"

-- Every bind carries a description "Category|What it does": SUPER+/ shows them
-- all (scripts/keybinds.sh reads them live from `hyprctl binds`).
-- The keys written below are the defaults; Settings → Keyboard saves your changes
-- in rice.toml [keybinds] (default keys → new keys, "" = off), which reach this
-- file as theme.keybinds.
local custom_keys = theme.keybinds or {}
local bind_list = {}   -- every bind, for Settings → Keyboard (written out below)
local function bind(keys, action, desc, opts)
    local new = custom_keys[keys]
    bind_list[#bind_list + 1] = {
        default = keys,
        desc    = desc,
        -- mouse drags and switches (the lid) can't be given other keys
        fixed   = (opts ~= nil and opts.mouse == true) or keys:find("^switch:") ~= nil,
    }
    if new == "" then return end
    opts = opts or {}
    opts.description = desc
    hl.bind(new or keys, action, opts)
end

-- See https://wiki.hypr.land/configuring/core/binds/

-- Apps
bind(mainMod .. " + Return", hl.dsp.exec_cmd(terminal),    "Apps|Terminal")
bind(mainMod .. " + space",  hl.dsp.exec_cmd(menu),        "Apps|App drawer")
bind(mainMod .. " + E",      hl.dsp.exec_cmd(fileManager), "Apps|File manager")
-- The Claude apps (ai/) are optional (./install.sh --with-ai): bound only when linked
local function linked(name)   -- is ~/.local/bin/NAME there
    local f = io.open(home .. "/.local/bin/" .. name, "r")
    if f then f:close() end
    return f ~= nil
end
if linked("claude-chat") then
    bind(mainMod .. " + A", hl.dsp.exec_cmd("~/.local/bin/claude-chat"), "Apps|Claude (chat, claude.ai)")
end
if linked("claude-code") then
    bind(mainMod .. " + SHIFT + A", hl.dsp.exec_cmd("~/.local/bin/claude-code"), "Apps|Claude Code (pick a project)")
end

-- Windows
bind(mainMod .. " + Q", hl.dsp.window.close(),                   "Windows|Close window")
bind(mainMod .. " + F", hl.dsp.window.fullscreen(),              "Windows|Fullscreen")
bind(mainMod .. " + V", hl.dsp.window.float({ action = "toggle" }), "Windows|Float / tile")
bind(mainMod .. " + P", hl.dsp.window.pseudo(),                  "Windows|Pseudo-tile")
bind(mainMod .. " + T", hl.dsp.exec_cmd(waybar_scripts .. "workspaces.py next"), "Windows|Next tiling layout (dwindle → master → scrolling)")

-- SUPER+J: the main move of the workspace's layout
local layout_action = {
    dwindle   = "togglesplit",       -- swap the split direction
    master    = "swapwithmaster",    -- swap the focused window with the master
    scrolling = "colresize +conf",   -- next column width (scrolling.explicit_column_widths)
}
bind(mainMod .. " + J", function()
    local ws  = hl.get_active_workspace()
    local msg = ws and layout_action[ws.tiled_layout]
    if msg then hl.dispatch(hl.dsp.layout(msg)) end
end, "Windows|Layout action: swap split / swap with master / column width")
bind("ALT + Tab", hl.dsp.exec_cmd("rofi -show window"), "Windows|Window switcher")

-- Move focus with mainMod + arrow keys
bind(mainMod .. " + left",  hl.dsp.focus({ direction = "left" }),  "Windows|Focus left")
bind(mainMod .. " + right", hl.dsp.focus({ direction = "right" }), "Windows|Focus right")
bind(mainMod .. " + up",    hl.dsp.focus({ direction = "up" }),    "Windows|Focus up")
bind(mainMod .. " + down",  hl.dsp.focus({ direction = "down" }),  "Windows|Focus down")

-- Move windows with mainMod + SHIFT + arrow keys
bind(mainMod .. " + SHIFT + left",  hl.dsp.window.move({ direction = "left" }),  "Windows|Move window left")
bind(mainMod .. " + SHIFT + right", hl.dsp.window.move({ direction = "right" }), "Windows|Move window right")
bind(mainMod .. " + SHIFT + up",    hl.dsp.window.move({ direction = "up" }),    "Windows|Move window up")
bind(mainMod .. " + SHIFT + down",  hl.dsp.window.move({ direction = "down" }),  "Windows|Move window down")

-- Resize windows with mainMod + CTRL + arrow keys (hold to repeat)
bind(mainMod .. " + CTRL + left",  hl.dsp.window.resize({ x = -40, y = 0,   relative = true }), "Windows|Narrower", { repeating = true })
bind(mainMod .. " + CTRL + right", hl.dsp.window.resize({ x = 40,  y = 0,   relative = true }), "Windows|Wider",    { repeating = true })
bind(mainMod .. " + CTRL + up",    hl.dsp.window.resize({ x = 0,   y = -40, relative = true }), "Windows|Shorter",  { repeating = true })
bind(mainMod .. " + CTRL + down",  hl.dsp.window.resize({ x = 0,   y = 40,  relative = true }), "Windows|Taller",   { repeating = true })

-- Move/resize windows with mainMod + LMB/RMB and dragging
bind(mainMod .. " + mouse:272", hl.dsp.window.drag(),   "Windows|Drag to move",   { mouse = true })
bind(mainMod .. " + mouse:273", hl.dsp.window.resize(), "Windows|Drag to resize", { mouse = true })

-- Workspaces: mainMod + [0-9] to switch, + SHIFT to move the window there
for i = 1, 10 do
    local key = i % 10 -- 10 maps to key 0
    bind(mainMod .. " + " .. key,         hl.dsp.focus({ workspace = i }),       "Workspaces|Go to workspace " .. i)
    bind(mainMod .. " + SHIFT + " .. key, hl.dsp.window.move({ workspace = i }), "Workspaces|Move window to workspace " .. i)
end

-- Cycle workspaces in a loop with mainMod + Tab: 1 → 2 → … → 5 (or the highest
-- one with windows) → 1; SHIFT goes back
bind(mainMod .. " + Tab",         hl.dsp.exec_cmd(scripts .. "workspace-cycle.sh next"), "Workspaces|Next workspace (loops)")
bind(mainMod .. " + SHIFT + Tab", hl.dsp.exec_cmd(scripts .. "workspace-cycle.sh prev"), "Workspaces|Previous workspace (loops)")

-- Scroll through existing workspaces with mainMod + scroll
bind(mainMod .. " + mouse_down", hl.dsp.focus({ workspace = "e+1" }), "Workspaces|Next workspace with windows")
bind(mainMod .. " + mouse_up",   hl.dsp.focus({ workspace = "e-1" }), "Workspaces|Previous workspace with windows")

-- Special workspace (scratchpad)
bind(mainMod .. " + S",         hl.dsp.workspace.toggle_special("magic"),         "Workspaces|Show / hide scratchpad")
bind(mainMod .. " + SHIFT + S", hl.dsp.window.move({ workspace = "special:magic" }), "Workspaces|Move window to scratchpad")

-- Tools (rofi menus); results are copied to the clipboard
bind(mainMod .. " + SHIFT + V", hl.dsp.exec_cmd("cliphist list | rofi -dmenu -display-columns 2 -theme ~/.config/rofi/clipboard.rasi | cliphist decode | wl-copy"), "Tools|Clipboard history")
bind(mainMod .. " + period", hl.dsp.exec_cmd("rofi -modi emoji -show emoji -emoji-mode copy -theme ~/.config/rofi/emoji.rasi"), "Tools|Emoji picker")
bind(mainMod .. " + equal",  hl.dsp.exec_cmd("rofi -modi calc -show calc -no-show-match -no-sort -calc-command \"echo -n '{result}' | wl-copy\" -theme ~/.config/rofi/calc.rasi"), "Tools|Calculator")
bind(mainMod .. " + W",      hl.dsp.exec_cmd(scripts .. "setwall.sh"), "Tools|Wallpaper picker")
bind(mainMod .. " + slash",  hl.dsp.exec_cmd(scripts .. "keybinds.sh"), "Tools|This cheatsheet")

-- Quick note: floating editor, appended to ~/Notes/quicknotes.md (window rule "quicknote")
bind(mainMod .. " + SHIFT + N", hl.dsp.exec_cmd(scripts .. "quicknote.sh"), "Tools|Quick note")

-- VPN + DNS leak check, in a floating kitty window (popup.sh, window rule "vpncheck")
bind(mainMod .. " + D", hl.dsp.exec_cmd(scripts .. "popup.sh vpncheck 'VPN check' " .. scripts .. "vpncheck.sh --popup"), "Tools|VPN + DNS leak check")

-- System update (pacman + AUR via paru) in a floating kitty; Waybar shows the count
bind(mainMod .. " + U", hl.dsp.exec_cmd(scripts .. "popup.sh sysupdate 'System update' " .. scripts .. "sysupdate.sh"), "Tools|Update system")

-- Accessibility: zoom around the pointer (step: rice.toml [accessibility] zoom_step)
local function zoom(dir)
    return function()
        local z = hl.get_config("cursor.zoom_factor") or 1
        z = dir == 0 and 1 or math.max(1, math.min(10, z + dir * theme.a11y.zoom_step))
        hl.config({ cursor = { zoom_factor = z } })
    end
end
bind(mainMod .. " + ALT + equal", zoom(1),  "Accessibility|Zoom in",  { repeating = true })
bind(mainMod .. " + ALT + minus", zoom(-1), "Accessibility|Zoom out", { repeating = true })
bind(mainMod .. " + ALT + 0",     zoom(0),  "Accessibility|Zoom off")
bind(mainMod .. " + ALT + S", hl.dsp.exec_cmd(scripts .. "a11y.sh reader"),   "Accessibility|Screen reader on / off")
bind(mainMod .. " + ALT + K", hl.dsp.exec_cmd(scripts .. "a11y.sh keyboard"), "Accessibility|On-screen keyboard: show / hide")

-- Session
bind(mainMod .. " + N",      hl.dsp.exec_cmd("swaync-client -t -sw"),              "Session|Notification center")
bind(mainMod .. " + C",      hl.dsp.exec_cmd("~/.local/bin/rice-settings"),        "Session|Settings")
bind(mainMod .. " + Z",      hl.dsp.exec_cmd(scripts .. "focus.sh"),               "Session|Focus mode (no bar, gaps, notifications)")
bind(mainMod .. " + L",      hl.dsp.exec_cmd(scripts .. "lock.sh"),                 "Session|Lock screen")
bind(mainMod .. " + ESCAPE", hl.dsp.exec_cmd("~/.config/rofi/scripts/powermenu.sh"), "Session|Power menu (log out, reboot…)")

-- Screenshots (hyprshot): saved to ~/Pictures/Screenshots and copied to clipboard
local shot = "hyprshot -o ~/Pictures/Screenshots "
bind("Print",         hl.dsp.exec_cmd(shot .. "-m region"),                   "Screenshots|Region")
bind("SHIFT + Print", hl.dsp.exec_cmd(shot .. "-m window"),                   "Screenshots|Window (click it)")
bind("CTRL + Print",  hl.dsp.exec_cmd(shot .. "-m active -m output"),         "Screenshots|Whole monitor")
bind("ALT + Print",   hl.dsp.exec_cmd("hyprshot -m region --clipboard-only"), "Screenshots|Region, clipboard only")
-- satty (satty/config.toml): draw on it, Enter copies + saves, Esc discards
bind(mainMod .. " + Print", hl.dsp.exec_cmd("hyprshot -m region --raw | satty --filename -"), "Screenshots|Region, annotate")

-- Volume and media keys
-- swayosd-client changes the value and shows the pop-up (swayosd/style.css);
-- the ceiling is max_volume in swayosd/config.toml
local osd = "swayosd-client --monitor \"$(hyprctl activeworkspace -j | jq -r .monitor)\" "
bind("XF86AudioRaiseVolume", hl.dsp.exec_cmd(osd .. "--output-volume raise"),       "Media|Volume up",   { locked = true, repeating = true })
bind("XF86AudioLowerVolume", hl.dsp.exec_cmd(osd .. "--output-volume lower"),       "Media|Volume down", { locked = true, repeating = true })
bind("XF86AudioMute",        hl.dsp.exec_cmd(osd .. "--output-volume mute-toggle"), "Media|Mute",        { locked = true })
bind("XF86AudioMicMute",     hl.dsp.exec_cmd(osd .. "--input-volume mute-toggle"),  "Media|Mute mic",    { locked = true })
bind("XF86AudioNext",  hl.dsp.exec_cmd("playerctl next"),       "Media|Next track",   { locked = true })
bind("XF86AudioPause", hl.dsp.exec_cmd("playerctl play-pause"), "Media|Play / pause", { locked = true })
bind("XF86AudioPlay",  hl.dsp.exec_cmd("playerctl play-pause"), "Media|Play / pause", { locked = true })
bind("XF86AudioPrev",  hl.dsp.exec_cmd("playerctl previous"),   "Media|Previous track", { locked = true })

-- Brightness of the screen in use (waybar/scripts/brightness.py: an external one over
-- DDC/CI, or the laptop backlight)
local brightness = waybar_scripts .. "brightness.py "
bind("XF86MonBrightnessUp",   hl.dsp.exec_cmd(brightness .. "up"),   "Media|Brightness up",   { locked = true, repeating = true })
bind("XF86MonBrightnessDown", hl.dsp.exec_cmd(brightness .. "down"), "Media|Brightness down", { locked = true, repeating = true })

-- Lid and sleep key: logind leaves both to Hyprland (logind/rice.conf). Suspend is a
-- setting, off unless turned on (rice.toml [power], Settings → Power), because on some
-- computers (often with NVIDIA, or a dock) the screen stays black after waking. Off,
-- closing the lid locks (lock.sh, which also works after a logout) and the sleep key
-- does nothing. On, both suspend, hypridle locking first; the lid only locks while
-- another screen is connected (lid.sh).
local suspend = (theme.power or {}).suspend == true
if suspend then
    bind("switch:on:Lid Switch", hl.dsp.exec_cmd(scripts .. "lid.sh suspend"), "System|Lid closed: suspend", { locked = true })
    bind("XF86Sleep", hl.dsp.exec_cmd("systemctl suspend"), "System|Suspend", { locked = true })
else
    bind("switch:on:Lid Switch", hl.dsp.exec_cmd(scripts .. "lock.sh"), "System|Lid closed: lock", { locked = true })
end

-- Settings → Keyboard: the list of binds with their default keys
-- (~/.local/state/rice/keybinds.json, rewritten on every config load; written
-- to a temporary file and renamed, so Settings never reads half a list) …
do
    local function q(s) return '"' .. (tostring(s):gsub('[\\"]', '\\%0')) .. '"' end
    local out = {}
    for _, b in ipairs(bind_list) do
        out[#out + 1] = string.format('{"default": %s, "desc": %s, "fixed": %s}', q(b.default), q(b.desc), tostring(b.fixed))
    end
    local path = state_dir .. "/keybinds.json"
    local f = io.open(path .. ".tmp", "w")
    if f then
        f:write("[\n" .. table.concat(out, ",\n") .. "\n]\n")
        f:close()
        os.rename(path .. ".tmp", path)
    end
end
-- … and an empty submap it switches to while you press a new shortcut, so the
-- keys reach the Settings window instead of running their binds.
-- (A submap needs at least one bind to exist.)
-- SUPER+CTRL+ALT+Escape leaves it by hand, should Settings ever die mid-capture.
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
              class = "negative:^(brave-browser|firefox|chromium|kitty)$" },
    float  = true,
    center = true,
})

-- Windows that float, centred: the portal's file pickers and the password dialog,
-- and our own windows at a size that suits each (popup.sh and quicknote.sh give
-- their kittys these classes).
for _, w in ipairs({
    -- rule name              class                    size
    { "float-portal-pickers", "^(xdg-desktop-portal-gtk|hyprpolkitagent)$" },
    { "vpncheck",             "^vpncheck$",            "760 560" },    -- VPN check (SUPER+D)
    -- screenshot annotation (SUPER+Print): its toolbars float over the image,
    -- so small regions get room around them
    { "satty",                "^com.gabm.satty$",      min_size = "1000 600" },
    { "quicknote",            "^quicknote$",           "720 420" },    -- quick note (SUPER+SHIFT+N)
    { "sysupdate",            "^sysupdate$",           "980 640" },    -- system update (SUPER+U, Waybar)
    { "rice-popup",           "^rice-popup$",          "900 560" },    -- Settings' sudo commands, passwd, virus scan
    { "claude-popup",         "^claude-popup$",        "900 560" },    -- Claude Code login / update / doctor (Settings → AI)
    { "rice-settings",        "^rice\\.settings$",     "1000 700" },   -- the Settings app
    { "health-popups",        "^(sysmon|healthlog)$",  "1200 760" },   -- health drawer: btop, errors, failed services
}) do
    hl.window_rule({ name = w[1], match = { class = w[2] }, float = true, center = true,
                     size = w[3], min_size = w.min_size })
end
