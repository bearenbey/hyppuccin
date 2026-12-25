-- The keys you gave hyppuccin's commands (Settings → Shortcuts → Neovim): keys.lua,
-- which `rice apply` draws from rice.toml [shortcuts.nvim], mapped in Normal mode.
-- An open Neovim follows a change at once (the folder is watched), and the
-- cheatsheet and the dashboard show a command's key instead of its name.
local M = {}

M.given = {} -- { command = "\ n" }: the keys as people read them, by command
local mapped = {} -- { lhs, what the key did before } of each one mapped last time, to put back on a change

-- what a key does in Normal mode now, for mapset(); nil when nothing maps it
local function map_of(lhs)
  local raw = vim.keycode(lhs)
  for _, m in ipairs(vim.api.nvim_get_keymap("n")) do
    if m.lhsraw == raw or m.lhsrawalt == raw then
      return m
    end
  end
end

-- list: keys.lua's rows, { { lhs = …, cmd = …, desc = …, shown = … }, … }
function M.apply(list)
  for i = #mapped, 1, -1 do
    local lhs, before = mapped[i][1], mapped[i][2]
    pcall(vim.keymap.del, "n", lhs)
    if before then
      vim.fn.mapset("n", false, before) -- one of Neovim's own (]b, gx, grn …) works again
    end
  end
  mapped, M.given = {}, {}
  for _, k in ipairs(list) do
    mapped[#mapped + 1] = { k.lhs, map_of(k.lhs) }
    vim.keymap.set("n", k.lhs, "<Cmd>" .. k.cmd .. "<CR>", { desc = k.desc })
    M.given[k.cmd] = M.given[k.cmd] and (M.given[k.cmd] .. ", " .. k.shown) or k.shown
  end
end

function M.load()
  package.loaded["hyppuccin.keys"] = nil
  local ok, list = pcall(require, "hyppuccin.keys")
  M.apply(ok and type(list) == "table" and list or {})
end

function M.setup()
  M.load()
  local dir = vim.fn.resolve(vim.fn.stdpath("config")) .. "/lua/hyppuccin"
  local w = vim.uv.new_fs_event()
  if not w then
    return
  end
  local pending = false
  w:start(dir, {}, function(err, file)
    if err or file ~= "keys.lua" or pending then
      return
    end
    pending = true -- one reload for the burst of events a write makes
    vim.defer_fn(function()
      pending = false
      M.load()
    end, 100)
  end)
  M.watcher = w
end

return M
