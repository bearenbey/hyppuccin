-- The hyppuccin colour scheme: the active theme's colour roles → Neovim highlight groups.
--
-- Neovim follows the desktop: `rice theme NAME` (or the bar, or Settings) restyles
-- every open Neovim too, because rice.toml is watched. [nvim] theme in rice.toml
-- pins Neovim to another theme; the theme picker (Space t h) sets it.
local rice = require("hyppuccin.rice")

local M = {
  current = nil, -- the theme shown now: { name, variant, colors }
  previewing = nil, -- the theme picker's highlighted theme while it's open
  shown = nil, -- the shown theme's fingerprint: refresh() restyles when it changes
  watchers = nil, -- the folder watchers, once watch() has started them
}

-- ── Colour maths ─────────────────────────────────────────────────────────

local function rgb(hex)
  hex = hex:gsub("^#", "")
  return tonumber(hex:sub(1, 2), 16), tonumber(hex:sub(3, 4), 16), tonumber(hex:sub(5, 6), 16)
end

-- a blended t of the way from colour a to colour b (t = 0 → a, 1 → b)
function M.mix(a, b, t)
  local r1, g1, b1 = rgb(a)
  local r2, g2, b2 = rgb(b)
  local function ch(x, y)
    return math.floor(x + (y - x) * t + 0.5)
  end
  return string.format("#%02x%02x%02x", ch(r1, r2), ch(g1, g2), ch(b1, b2))
end

-- ── Loading ──────────────────────────────────────────────────────────────

-- the theme to show, and whether the background stays see-through (only when it
-- is the desktop's theme: kitty's background is then the same colour)
local function resolve()
  local s = rice.settings()
  local th = rice.theme(M.previewing or s.theme) or rice.theme(s.desktop)
  return th, th ~= nil and s.transparent and th.name == s.desktop
end

local function fingerprint(th, transparent)
  if not th then
    return ""
  end
  local keys = vim.tbl_keys(th.colors)
  table.sort(keys)
  local parts = { th.name, th.variant, tostring(transparent) }
  for _, k in ipairs(keys) do
    parts[#parts + 1] = k .. "=" .. th.colors[k]
  end
  return table.concat(parts, ";")
end

-- Called by colors/hyppuccin.lua
function M.load()
  local th, transparent = resolve()
  if not th then
    vim.notify("hyppuccin: no theme found in " .. rice.themes, vim.log.levels.WARN)
    vim.cmd("hi clear")
    return
  end
  local light = th.variant == "light"
  -- 'background' reloads the active colour scheme when it changes: set it first
  vim.g.colors_name = nil
  local bg = light and "light" or "dark"
  if vim.o.background ~= bg then
    vim.o.background = bg
  end
  vim.cmd("hi clear")
  if vim.fn.exists("syntax_on") == 1 then
    vim.cmd("syntax reset")
  end
  vim.g.colors_name = "hyppuccin"

  local groups = require("hyppuccin.highlights").groups(th.colors, { transparent = transparent, mix = M.mix })
  for name, spec in pairs(groups) do
    vim.api.nvim_set_hl(0, name, spec)
  end
  M.terminal_colors(th.colors, light)
  M.current = th
  M.shown = fingerprint(th, transparent)
end

-- the terminal's 16 colours (:terminal), the same mapping as kitty's
function M.terminal_colors(c, light)
  local ansi = {
    light and c.fg or c.crust, c.red, c.green, c.yellow, c.accent, c.magenta, c.cyan,
    light and c.black_hi or c.subtle,
    light and c.subtle or c.black_hi, c.red_hi, c.green_hi, c.yellow_hi, c.accent_hi, c.magenta_hi, c.cyan_hi,
    light and c.border_hi or c.fg,
  }
  for i, col in ipairs(ansi) do
    vim.g["terminal_color_" .. (i - 1)] = col
  end
end

function M.apply()
  vim.cmd.colorscheme("hyppuccin")
end

-- ── Theme picker hooks ───────────────────────────────────────────────────

-- show a theme without saving it (nil: back to the saved one)
function M.preview(name)
  M.previewing = name
  M.apply()
end

-- Neovim's own theme: a name, or "" to follow the desktop. Saved in rice.toml.
function M.choose(name)
  M.previewing = nil
  local ok, msg = rice.run({ "set", "nvim.theme", name })
  if not ok then
    vim.notify("hyppuccin: theme not saved: " .. msg, vim.log.levels.ERROR)
  end
  M.apply()
end

-- the whole desktop to a theme, with Neovim following it
function M.choose_desktop(name)
  local ok, msg = rice.run({ "set", "nvim.theme", "" })
  if not ok then
    vim.notify("hyppuccin: " .. msg, vim.log.levels.ERROR)
  end
  M.previewing = name -- shown at once; rice.toml catches up when `rice theme` is done
  M.apply()
  vim.notify("Desktop theme: " .. name .. " …")
  rice.run({ "theme", name }, function(done, out)
    M.previewing = nil
    M.apply()
    if not done then
      vim.notify("Couldn't change the desktop theme to " .. name .. ":\n" .. out, vim.log.levels.ERROR)
    end
  end)
end

-- ── Following the desktop ────────────────────────────────────────────────

-- Re-read rice.toml and the theme file; restyle if something changed.
function M.refresh()
  if M.previewing or vim.g.colors_name ~= "hyppuccin" then
    return
  end
  if fingerprint(resolve()) ~= M.shown then
    M.apply()
  end
end

local timer
local function soon()
  if not timer then
    timer = vim.uv.new_timer()
  end
  timer:stop()
  timer:start(150, 0, vim.schedule_wrap(M.refresh))
end

-- rice.toml is replaced on every save (write to a temp file, then rename), so the
-- folders are watched, not the files
function M.watch()
  if M.watchers or not rice.available() then
    return
  end
  M.watchers = {}
  for _, dir in ipairs({ rice.root, rice.themes }) do
    local w = vim.uv.new_fs_event()
    if w then
      local ok = w:start(dir, {}, function(err, file)
        if not err and file and file:match("%.toml$") then
          soon()
        end
      end)
      if ok then
        M.watchers[#M.watchers + 1] = w
      end
    end
  end
  -- a missed event (e.g. Neovim was suspended) is caught when it gets focus back
  vim.api.nvim_create_autocmd("FocusGained", { callback = M.refresh })
end

return M
