-- The link to the rest of hyppuccin: reads the lead file (rice.toml) and the colour
-- themes (themes/*.toml), so Neovim takes its colours from the same place as the
-- bar, kitty and every other app.
local M = {}

-- ~/.config/nvim is a link to <project>/nvim, so the project is its parent folder
M.root = vim.fs.dirname(vim.fn.resolve(vim.fn.stdpath("config")))
if not vim.uv.fs_stat(M.root .. "/rice.toml") then
  M.root = vim.fs.normalize("~/.hyppuccin")
end
M.lead = M.root .. "/rice.toml"
M.themes = M.root .. "/themes"

-- A small TOML reader for what Neovim needs: [sections] and `key = value` lines
-- holding a string, number or boolean. Arrays and inline tables are skipped.
local function parse_value(raw)
  local s = raw:match('^"(.-)"') or raw:match("^'(.-)'")
  if s then
    return s
  end
  raw = raw:gsub("%s*#.*$", "")
  if raw == "true" or raw == "false" then
    return raw == "true"
  end
  return tonumber(raw)
end

function M.read(path)
  local f = io.open(path, "r")
  if not f then
    return nil
  end
  local data = {}
  local cur = data
  for line in f:lines() do
    local section = line:match("^%s*%[([%w_%.%-]+)%]")
    if section then
      cur = data
      for part in section:gmatch("[^%.]+") do
        cur[part] = type(cur[part]) == "table" and cur[part] or {}
        cur = cur[part]
      end
    else
      local key, raw = line:match("^%s*([%w_%-]+)%s*=%s*(.-)%s*$")
      if key then
        local value = parse_value(raw)
        if value ~= nil then
          cur[key] = value
        end
      end
    end
  end
  f:close()
  return data
end

function M.available()
  return vim.uv.fs_stat(M.lead) ~= nil
end

-- Every theme, A to Z (the names `rice theme` lists)
function M.theme_names()
  local names = {}
  for name, kind in vim.fs.dir(M.themes) do
    if kind == "file" and name:match("%.toml$") then
      names[#names + 1] = name:gsub("%.toml$", "")
    end
  end
  table.sort(names)
  return names
end

-- { name, variant = "dark" | "light", colors = { role = "#rrggbb" } } or nil
function M.theme(name)
  if not name or name == "" then
    return nil
  end
  local data = M.read(M.themes .. "/" .. name .. ".toml")
  if not data or type(data.colors) ~= "table" or not data.colors.base then
    return nil
  end
  return { name = name, variant = data.variant == "light" and "light" or "dark", colors = data.colors }
end

-- What rice.toml says for Neovim:
--   desktop      the desktop's theme (top-level `theme`)
--   own          [nvim] theme as written: "" follows the desktop
--   theme        the theme Neovim shows: [nvim] theme, or the desktop's when that is ""
--   transparent  [nvim] transparent: let kitty's frosted glass show through
--   notes        [nvim] notes: the notes folder
function M.settings()
  local lead = M.read(M.lead) or {}
  local nv = type(lead.nvim) == "table" and lead.nvim or {}
  local desktop = type(lead.theme) == "string" and lead.theme or ""
  local own = type(nv.theme) == "string" and nv.theme or ""
  return {
    desktop = desktop,
    own = own,
    theme = own ~= "" and own or desktop,
    transparent = nv.transparent ~= false,
    notes = vim.fs.normalize(type(nv.notes) == "string" and nv.notes ~= "" and nv.notes or "~/Notes"),
  }
end

-- Run the `rice` tool (rice set …, rice theme …). on_done(ok, message) runs on the
-- main loop; without on_done it waits and returns ok, message.
function M.run(args, on_done)
  local cmd = vim.list_extend({ M.root .. "/rice" }, args)
  local function result(r)
    local msg = vim.trim((r.stderr ~= "" and r.stderr) or r.stdout or "")
    return r.code == 0, msg
  end
  if not on_done then
    local ok, r = pcall(function()
      return vim.system(cmd, { text = true }):wait(15000)
    end)
    if not ok then
      return false, tostring(r)
    end
    return result(r)
  end
  local ok, err = pcall(vim.system, cmd, { text = true, detach = true }, function(r)
    vim.schedule(function()
      on_done(result(r))
    end)
  end)
  if not ok then
    on_done(false, tostring(err))
  end
end

return M
