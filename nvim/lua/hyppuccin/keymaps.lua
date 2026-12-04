-- Shortcuts. Every description reads "Group: What it does": the cheatsheet
-- (Space c h) groups them by that, so a new mapping shows up there on its own.
-- Leader = Space.
local function map(mode, lhs, rhs, desc, opts)
  opts = vim.tbl_extend("force", { desc = desc, silent = true }, opts or {})
  vim.keymap.set(mode, lhs, rhs, opts)
end

local function telescope(picker, args)
  return function()
    require("telescope.builtin")[picker](args or {})
  end
end
local function notes(fn, ...)
  local args = { ... }
  return function()
    require("hyppuccin.notes")[fn](unpack(args))
  end
end

-- General
map("n", ";", ":", "General: Command line", { silent = false })
map("i", "jk", "<Esc>", "General: Leave insert mode")
map("n", "<Esc>", "<cmd>nohlsearch<cr>", "General: Clear search highlight")
map({ "n", "x" }, "<C-s>", "<cmd>write<cr>", "General: Save file")
map("n", "<C-c>", "<cmd>%y+<cr>", "General: Copy whole file")
map("n", "<leader>h", function() require("hyppuccin.dashboard").open() end, "General: Dashboard")
map("n", "<leader>ch", function() require("hyppuccin.cheatsheet").open() end, "General: Cheatsheet")

-- Look
map("n", "<leader>th", function() require("hyppuccin.themepicker").open() end, "Look: Themes")
map("n", "<leader>tw", "<cmd>set wrap!<cr>", "Look: Toggle line wrap")
map("n", "<leader>tn", "<cmd>set relativenumber!<cr>", "Look: Toggle relative numbers")
map("n", "<leader>ts", "<cmd>setlocal spell!<cr>", "Look: Toggle spell check")

-- Files
map("n", "<C-n>", "<cmd>NvimTreeToggle<cr>", "Files: Toggle file tree")
map("n", "<leader>e", "<cmd>NvimTreeFocus<cr>", "Files: Focus file tree")
map("n", "<leader>ff", telescope("find_files"), "Files: Find file")
map("n", "<leader>fa", telescope("find_files", { hidden = true, no_ignore = true, prompt_title = "All files" }),
  "Files: Find all files")
map("n", "<leader>fo", telescope("oldfiles"), "Files: Recent files")
map("n", "<leader>fb", telescope("buffers"), "Files: Open buffers")

-- Search
map("n", "<leader>fw", telescope("live_grep"), "Search: Find word")
map("n", "<leader>fz", telescope("current_buffer_fuzzy_find"), "Search: Find in file")
map("n", "<leader>fh", telescope("help_tags"), "Search: Help pages")
map("n", "<leader>fk", telescope("keymaps"), "Search: Keymaps")
map("n", "<leader>fr", telescope("resume"), "Search: Resume last search")
map("n", "<leader>ma", telescope("marks"), "Search: Marks")
map("n", "<leader>gt", telescope("git_status"), "Search: Git changes")
map("n", "<leader>cm", telescope("git_commits"), "Search: Git commits")

-- Notes (Markdown in ~/Notes)
map("n", "<leader>nn", notes("new"), "Notes: New note")
map("n", "<leader>nd", notes("daily"), "Notes: Today's note")
map("n", "<leader>ny", notes("daily", -1), "Notes: Yesterday's note")
map("n", "<leader>nt", notes("todo_list"), "Notes: Todo list")
map("n", "<leader>no", notes("pick_todos"), "Notes: Open todos")
map("n", "<leader>nf", notes("find"), "Notes: Find note")
map("n", "<leader>ng", notes("grep"), "Notes: Search notes")
map("n", "<leader>nq", notes("quick"), "Notes: Quick notes")

-- Buffer
map("n", "<Tab>", "<cmd>bnext<cr>", "Buffer: Next")
map("n", "<S-Tab>", "<cmd>bprevious<cr>", "Buffer: Previous")
map("n", "<leader>b", "<cmd>enew<cr>", "Buffer: New")
map("n", "<leader>x", function()
  local buf = vim.api.nvim_get_current_buf()
  if #vim.fn.getbufinfo({ buflisted = 1 }) > 1 then
    vim.cmd.bprevious()
  else
    require("hyppuccin.dashboard").open()
  end
  if vim.api.nvim_buf_is_valid(buf) then
    pcall(vim.cmd.bdelete, buf)
  end
end, "Buffer: Close")

-- Window
map("n", "<C-h>", "<C-w>h", "Window: Focus left")
map("n", "<C-j>", "<C-w>j", "Window: Focus down")
map("n", "<C-k>", "<C-w>k", "Window: Focus up")
map("n", "<C-l>", "<C-w>l", "Window: Focus right")
map("n", "<leader>sv", "<cmd>vsplit<cr>", "Window: Split side by side")
map("n", "<leader>sh", "<cmd>split<cr>", "Window: Split above/below")

-- Edit
map("n", "<leader>/", "gcc", "Edit: Toggle comment", { remap = true })
map("x", "<leader>/", "gc", "Edit: Toggle comment", { remap = true })
map("x", "<", "<gv", "Edit: Indent less") -- the selection stays
map("x", ">", ">gv", "Edit: Indent more")
map("x", "J", ":move '>+1<cr>gv=gv", "Edit: Move selection down")
map("x", "K", ":move '<-2<cr>gv=gv", "Edit: Move selection up")

-- Code (the rest arrive with a language server: lua/hyppuccin/lsp.lua)
map("n", "<leader>fm", function() vim.lsp.buf.format({ async = true }) end, "Code: Format file")
map("n", "<leader>ds", telescope("diagnostics"), "Code: All diagnostics")
map("n", "<leader>dl", function() vim.diagnostic.open_float({ border = "rounded" }) end, "Code: Line diagnostics")
-- after a jump, the diagnostic under the cursor in a float (what `float = …` did before Neovim 0.14 dropped it)
local function show_diagnostic(_, bufnr)
  vim.diagnostic.open_float({ bufnr = bufnr, scope = "cursor", focus = false, border = "rounded" })
end
map("n", "]d", function() vim.diagnostic.jump({ count = 1, on_jump = show_diagnostic }) end, "Code: Next diagnostic")
map("n", "[d", function() vim.diagnostic.jump({ count = -1, on_jump = show_diagnostic }) end,
  "Code: Previous diagnostic")

-- Plugins
map("n", "<leader>pm", "<cmd>Mason<cr>", "Plugins: Language servers") -- Mason
map("n", "<leader>pl", "<cmd>Lazy<cr>", "Plugins: Plugin manager") -- lazy.nvim

-- Terminal
map("t", "<C-x>", "<C-\\><C-n>", "General: Leave terminal mode")
