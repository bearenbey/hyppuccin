local group = vim.api.nvim_create_augroup("hyppuccin", {})
local function au(event, opts)
  opts.group = group
  vim.api.nvim_create_autocmd(event, opts)
end

-- treesitter highlighting wherever a parser exists; a missing one is installed in
-- the background (needs the tree-sitter CLI) and used from then on
local asked = {}
au("FileType", {
  callback = function(ev)
    local lang = vim.treesitter.language.get_lang(ev.match)
    if not lang or vim.bo[ev.buf].buftype ~= "" then
      return
    end
    if pcall(vim.treesitter.start, ev.buf, lang) then
      return
    end
    if asked[lang] or vim.fn.executable("tree-sitter") == 0 then
      return
    end
    asked[lang] = true
    local ok, ts = pcall(require, "nvim-treesitter")
    if not ok or not vim.tbl_contains(ts.get_available(), lang) then
      return
    end
    ts.install({ lang }):await(function(err)
      if err then
        return
      end
      vim.schedule(function()
        for _, buf in ipairs(vim.api.nvim_list_bufs()) do
          if vim.api.nvim_buf_is_loaded(buf) and vim.treesitter.language.get_lang(vim.bo[buf].filetype) == lang then
            pcall(vim.treesitter.start, buf, lang)
          end
        end
      end)
    end)
  end,
})

-- Markdown: notes and todos (lua/hyppuccin/notes.lua)
au("FileType", {
  pattern = "markdown",
  callback = function()
    require("hyppuccin.notes").attach()
  end,
})

-- a short flash on what was yanked
au("TextYankPost", {
  callback = function()
    vim.hl.on_yank({ timeout = 180 })
  end,
})

-- back to where you were in a file
au("BufReadPost", {
  callback = function(ev)
    local mark = vim.api.nvim_buf_get_mark(ev.buf, '"')
    local ft = vim.bo[ev.buf].filetype
    if mark[1] > 1 and mark[1] <= vim.api.nvim_buf_line_count(ev.buf) and ft ~= "gitcommit" then
      pcall(vim.api.nvim_win_set_cursor, 0, mark)
    end
  end,
})

-- start: the dashboard, or for `nvim FOLDER` the dashboard next to the file tree
au("VimEnter", {
  nested = true,
  callback = function()
    local arg = vim.fn.argv(0)
    if vim.fn.argc() == 1 and arg ~= "" and vim.fn.isdirectory(arg) == 1 then
      local dirbuf = vim.api.nvim_get_current_buf()
      vim.cmd.cd(vim.fn.fnameescape(arg))
      require("hyppuccin.dashboard").open()
      pcall(vim.api.nvim_buf_delete, dirbuf, { force = true })
      require("nvim-tree.api").tree.open()
      return
    end
    require("hyppuccin.dashboard").on_start()
  end,
})
au("User", {
  pattern = "LazyVimStarted",
  callback = function()
    require("hyppuccin.dashboard").stats()
  end,
})

-- resize splits with the terminal, in every tab; :tabdo ends on the last tab, so go
-- back to the one in use
au("VimResized", {
  callback = function()
    local tab = vim.api.nvim_get_current_tabpage()
    vim.cmd("tabdo wincmd =")
    vim.api.nvim_set_current_tabpage(tab)
  end,
})

-- hyppuccin's parts open with commands: the keys are all Neovim's own (DESIGN.md →
-- Stock keys only), and a command has a key only when you give it one (Settings →
-- Shortcuts → Neovim; shortcuts.lua). The cheatsheet (cheatsheet.lua) and Settings
-- (tools/shortcuts.py) keep their own lists of them.
local cmd = vim.api.nvim_create_user_command
local function notes(fn, ...)
  local args = { ... }
  return function()
    require("hyppuccin.notes")[fn](unpack(args))
  end
end
cmd("Dashboard", function() require("hyppuccin.dashboard").open() end, { desc = "Start screen" })
cmd("Cheatsheet", function() require("hyppuccin.cheatsheet").open() end, { desc = "Keys and commands" })
cmd("Themes", function(a) require("hyppuccin.themepicker").open(a.bang) end,
  { bang = true, desc = "Neovim theme (! the desktop theme)" })
cmd("Note", function(a) require("hyppuccin.notes").new(a.args) end, { nargs = "?", desc = "New note" })
cmd("Today", notes("daily"), { desc = "Today's note" })
cmd("Yesterday", notes("daily", -1), { desc = "Yesterday's note" })
cmd("Todos", notes("pick_todos"), { desc = "Open todos" })
cmd("TodoList", notes("todo_list"), { desc = "Todo list" })
cmd("FindNote", notes("find"), { desc = "Find a note" })
cmd("SearchNotes", notes("grep"), { desc = "Search notes" })
cmd("QuickNotes", notes("quick"), { desc = "Quick notes" })
