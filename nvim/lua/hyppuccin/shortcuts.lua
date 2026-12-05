-- The keys you gave hyppuccin's commands (Settings → Shortcuts → Neovim): keys.lua,
-- which `rice apply` draws from rice.toml [shortcuts.nvim], mapped in Normal mode.
-- An open Neovim follows a change at once (the folder is watched), and the
-- cheatsheet and the dashboard show a command's key instead of its name.
local M = {}

M.given = {} -- { command = "\ n" }: the keys as people read them, by command
local mapped = {} -- the left-hand sides mapped last time, to take off on a change

-- list: keys.lua's rows, { { lhs = …, cmd = …, desc = …, shown = … }, … }
function M.apply(list)
  for _, lhs in ipairs(mapped) do
    pcall(vim.keymap.del, "n", lhs)
  end
  mapped, M.given = {}, {}
  for _, k in ipairs(list) do
    vim.keymap.set("n", k.lhs, "<Cmd>" .. k.cmd .. "<CR>", { desc = k.desc })
    mapped[#mapped + 1] = k.lhs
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
