-- hyppuccin Neovim. Colours come from the desktop's theme (rice.toml + themes/),
-- and follow it when it changes. Space c h lists every shortcut.
vim.g.mapleader = " "
vim.g.maplocalleader = " "

require("hyppuccin.options")

-- lazy.nvim, fetched on first start
local lazypath = vim.fn.stdpath("data") .. "/lazy/lazy.nvim"
if not vim.uv.fs_stat(lazypath) then
  local out = vim.fn.system({
    "git", "clone", "--filter=blob:none", "--branch=stable",
    "https://github.com/folke/lazy.nvim.git", lazypath,
  })
  if vim.v.shell_error ~= 0 then
    vim.api.nvim_echo({ { "Couldn't download lazy.nvim. Check the connection and start Neovim again.\n" .. out, "ErrorMsg" } }, true, {})
  end
end
vim.opt.rtp:prepend(lazypath)

local ok, lazy = pcall(require, "lazy")
if ok then
  lazy.setup({ { import = "hyppuccin.plugins" } }, {
    defaults = { lazy = true },
    install = { colorscheme = { "hyppuccin" } },
    checker = { enabled = false },
    change_detection = { notify = false },
    rocks = { enabled = false },
    ui = {
      border = "rounded",
      backdrop = 100,
      icons = { loaded = "\u{F05E0}", not_loaded = "\u{F0766}", lazy = "\u{F04B2} " }, -- Material Design
    },
    performance = {
      rtp = {
        disabled_plugins = { "gzip", "netrwPlugin", "tarPlugin", "tohtml", "tutor", "zipPlugin" },
      },
    },
  })
end

vim.cmd.colorscheme("hyppuccin")
require("hyppuccin.theme").watch()
require("hyppuccin.statusline").setup()
require("hyppuccin.autocmds")
require("hyppuccin.keymaps")
require("hyppuccin.lsp").setup()
