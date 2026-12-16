local o = vim.opt

-- netrw off: nvim-tree shows folders (`nvim .` opens the tree)
vim.g.loaded_netrw = 1
vim.g.loaded_netrwPlugin = 1

o.termguicolors = true
o.mouse = "a"
o.undofile = true
o.updatetime = 250
o.timeoutlen = 400
o.confirm = true -- ask to save instead of refusing to quit

-- look
o.number = true
o.numberwidth = 2
o.signcolumn = "yes"
o.cursorline = true
o.cursorlineopt = "number"
o.laststatus = 3 -- one statusline for the whole screen
o.showmode = false -- the statusline shows the mode
o.ruler = false
o.cmdheight = 1
o.fillchars = { eob = " ", fold = " ", foldopen = "\u{F0140}", foldclose = "\u{F0142}", foldsep = " ", diff = "\u{2571}" }
o.shortmess:append("sIcC") -- no intro screen (hyppuccin's dashboard takes its place)
o.pumheight = 12
o.winborder = "rounded" -- every float gets the same rounded edge (DESIGN.md: one radius)
o.guicursor = "n-v-c-sm:block,i-ci-ve:ver25,r-cr-o:hor20,t:block-TermCursor" -- the stock shapes, no blink (DESIGN.md → Motion)
o.scrolloff = 4
o.sidescrolloff = 8
o.wrap = false
o.linebreak = true
o.breakindent = true
o.list = true
o.listchars = { tab = "» ", trail = "·", nbsp = "␣" }

-- editing
o.expandtab = true
o.shiftwidth = 2
o.tabstop = 2
o.softtabstop = 2
o.smartindent = true
o.ignorecase = true
o.smartcase = true
o.inccommand = "split"
o.splitright = true
o.splitbelow = true
o.virtualedit = "block"
o.completeopt = { "menu", "menuone", "noselect", "popup" }
o.spelllang = { "en" }

-- the statusline is hyppuccin's own (lua/hyppuccin/statusline.lua)
o.statusline = "%!v:lua.require'hyppuccin.statusline'.render()"
