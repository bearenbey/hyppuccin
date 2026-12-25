-- hyppuccin Neovim. Colours come from the desktop's theme (rice.toml + themes/),
-- and follow it when it changes. The keys are all Neovim's own (DESIGN.md → Stock
-- keys only); hyppuccin's parts open with commands (:Dashboard, :Themes …),
-- which have no key until you give one (Settings → Shortcuts → Neovim), and
-- :Cheatsheet lists the keys worth knowing and the commands.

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
      -- Material Design glyphs (DESIGN.md → Icons), for all of lazy.nvim's own
      icons = {
        loaded = "\u{F05E0}", not_loaded = "\u{F0766}", lazy = "\u{F04B2} ", plugin = "\u{F03D6} ",
        cmd = "\u{F018D} ", config = "\u{F0493}", debug = "\u{F09DE} ", event = "\u{F0241} ", favorite = "\u{F04CE} ",
        ft = "\u{F0224} ", import = "\u{F02FA} ", init = "\u{F0493} ", keys = "\u{F030C} ", require = "\u{F08B1} ",
        runtime = "\u{F0493} ", source = "\u{F0174} ", start = "\u{F040A} ", task = "\u{F012C} ",
        list = { "\u{F09DE}", "\u{F0142}", "\u{F04CE}", "\u{F0374}" },
      },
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
require("hyppuccin.shortcuts").setup()
require("hyppuccin.lsp").setup()
