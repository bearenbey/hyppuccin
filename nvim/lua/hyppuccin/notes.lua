-- Notes and todos in plain Markdown files, in the notes folder (~/Notes, or
-- rice.toml [nvim] notes). Quick notes (SUPER+SHIFT+N) land there too.
--
--   - [ ] something to do        a todo
--   - [-] something started      in progress (still counts as open)
--   - [x] something done         done
--
-- Enter on a todo ticks it, Enter on a [[link]] or [text](file.md) opens it, and
-- Enter at the end of a list item starts the next one.
local M = {}

function M.dir()
  return require("hyppuccin.rice").settings().notes
end

local function slug(title)
  return (vim.trim(title):lower():gsub("[/\\:*?\"<>|]", ""):gsub("%s+", "-"))
end

local function open(path, lnum)
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  vim.cmd.edit(vim.fn.fnameescape(path))
  if lnum then
    pcall(vim.api.nvim_win_set_cursor, 0, { lnum, 0 })
    vim.cmd("normal! zz")
  end
end

-- open path; a new file starts as `lines` (written at once, so it shows up in
-- the note finder), with the cursor on its last line
local function open_or_create(path, lines)
  if vim.uv.fs_stat(path) then
    return open(path)
  end
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  vim.fn.writefile(lines, path)
  open(path, #lines)
  vim.cmd("normal! $")
end

-- ── Notes ────────────────────────────────────────────────────────────────

function M.new(title)
  if not title or not title:match("%S") then
    vim.ui.input({ prompt = "New note: " }, function(input)
      if input and input:match("%S") then
        M.new(input)
      end
    end)
    return
  end
  open_or_create(M.dir() .. "/" .. slug(title) .. ".md", { "# " .. vim.trim(title), "", "" })
end

-- today's note (offset in days: -1 = yesterday)
function M.daily(offset)
  local t = os.time() + (offset or 0) * 86400
  local path = string.format("%s/daily/%s.md", M.dir(), os.date("%Y-%m-%d", t))
  open_or_create(path, { "# " .. os.date("%A %-d %B %Y", t), "", "## Notes", "", "", "## Todo", "", "- [ ] " })
end

function M.todo_list()
  open_or_create(M.dir() .. "/todo.md", { "# Todo", "", "- [ ] " })
end

function M.quick()
  open_or_create(M.dir() .. "/quicknotes.md", { "# Quick notes", "" })
end

function M.find()
  require("telescope.builtin").find_files({ cwd = M.dir(), prompt_title = "Notes" })
end

function M.grep()
  require("telescope.builtin").live_grep({ cwd = M.dir(), prompt_title = "Search notes" })
end

-- ── Todos across every note ──────────────────────────────────────────────

-- Open todos ([ ] and [-]) in every note, newest file first:
-- { path, rel, lnum, text, state }
function M.todos(limit)
  local dir = M.dir()
  if not vim.uv.fs_stat(dir) then
    return {}
  end
  local files = {}
  for name, kind in vim.fs.dir(dir, {
    depth = 8,
    skip = function(d) -- d is relative to the notes folder: sub/.git too
      return not vim.fs.basename(d):match("^%.") -- .git, .obsidian …
    end,
  }) do
    if kind == "file" and name:match("%.md$") then
      local path = dir .. "/" .. name
      local st = vim.uv.fs_stat(path)
      if st and st.size < 2 * 1024 * 1024 then
        files[#files + 1] = { path = path, rel = name, mtime = st.mtime.sec }
      end
    end
  end
  table.sort(files, function(a, b)
    return a.mtime > b.mtime
  end)
  local out = {}
  for _, f in ipairs(files) do
    local lnum = 0
    for line in io.lines(f.path) do
      lnum = lnum + 1
      local state, text = line:match("^%s*[-*+] %[([ %-])%]%s+(.-)%s*$")
      if state and text ~= "" then
        out[#out + 1] = { path = f.path, rel = f.rel, lnum = lnum, text = text, state = state }
        if limit and #out >= limit then
          return out
        end
      end
    end
  end
  return out
end

-- a Telescope list of the open todos; Enter jumps to one
function M.pick_todos()
  local pickers = require("telescope.pickers")
  local finders = require("telescope.finders")
  local conf = require("telescope.config").values
  local entry_display = require("telescope.pickers.entry_display")
  local display = entry_display.create({
    separator = " ",
    items = { { width = 2 }, { remaining = true }, { remaining = true } },
  })
  pickers
    .new({}, {
      prompt_title = "Open todos",
      finder = finders.new_table({
        results = M.todos(),
        entry_maker = function(t)
          return {
            value = t,
            ordinal = t.text .. " " .. t.rel,
            filename = t.path,
            lnum = t.lnum,
            display = function()
              return display({
                { t.state == "-" and "\u{F0954}" or "\u{F0131}", "HyNoteTodoBox" }, -- started / open
                t.text,
                { t.rel, "HyNoteTodoFile" },
              })
            end,
          }
        end,
      }),
      sorter = conf.generic_sorter({}),
      previewer = conf.grep_previewer({}),
    })
    :find()
end

-- ── In a Markdown buffer ─────────────────────────────────────────────────

-- tick/untick the todo on a line; a plain line or list item becomes a todo
local function toggle_line(buf, lnum)
  local line = vim.api.nvim_buf_get_lines(buf, lnum - 1, lnum, false)[1]
  if not line then
    return
  end
  local pre, state, post = line:match("^(%s*[-*+] %[)(.)(%].*)$")
  local new
  if pre then
    new = pre .. ((state == " " or state == "-") and "x" or " ") .. post
  else
    local indent, marker, rest = line:match("^(%s*)([-*+]) (.*)$")
    if marker then
      new = indent .. marker .. " [ ] " .. rest
    else
      local ind, text = line:match("^(%s*)(.*)$")
      new = ind .. "- [ ] " .. text
    end
  end
  vim.api.nvim_buf_set_lines(buf, lnum - 1, lnum, false, { new })
end

function M.toggle()
  toggle_line(0, vim.api.nvim_win_get_cursor(0)[1])
end

function M.toggle_range()
  local a, b = vim.fn.line("v"), vim.fn.line(".")
  if a > b then
    a, b = b, a
  end
  for l = a, b do
    toggle_line(0, l)
  end
  vim.api.nvim_feedkeys(vim.keycode("<Esc>"), "n", false)
end

-- a new todo under the cursor, in insert mode
function M.add_todo()
  local lnum = vim.api.nvim_win_get_cursor(0)[1]
  local indent = vim.api.nvim_get_current_line():match("^(%s*)[-*+] ") or ""
  vim.api.nvim_buf_set_lines(0, lnum, lnum, false, { indent .. "- [ ] " })
  vim.api.nvim_win_set_cursor(0, { lnum + 1, 0 })
  vim.cmd("startinsert!")
end

-- the [[wiki link]], [text](target) or URL under the cursor
local function link_at_cursor()
  local line = vim.api.nvim_get_current_line()
  local col = vim.api.nvim_win_get_cursor(0)[2] + 1
  for s, inner, e in line:gmatch("()%[%[([^%]]+)%]%]()") do
    if col >= s and col < e then
      return { wiki = inner }
    end
  end
  for s, target, e in line:gmatch("()%[[^%]]*%]%(([^%)%s]+)[^%)]*%)()") do
    if col >= s and col < e then
      return { target = target }
    end
  end
  for s, url, e in line:gmatch("()(%a[%w+.-]*://[^%s%)>%]]+)()") do
    if col >= s and col < e then
      return { target = url }
    end
  end
end

local function follow(link)
  if link.wiki then
    local name = vim.trim(link.wiki:gsub("|.*$", ""):gsub("#.*$", ""))
    local dir = M.dir()
    local found = vim.fs.find(name .. ".md", { path = dir, type = "file", limit = 1 })[1]
      or vim.fs.find(slug(name) .. ".md", { path = dir, type = "file", limit = 1 })[1]
    if found then
      return open(found)
    end
    return open_or_create(dir .. "/" .. slug(name) .. ".md", { "# " .. name, "", "" })
  end
  local target = link.target
  if target:match("^%a[%w+.-]*://") or target:match("^mailto:") then
    return vim.ui.open(target)
  end
  target = target:gsub("#.*$", "")
  if target == "" then
    return
  end
  local base = vim.fs.dirname(vim.api.nvim_buf_get_name(0))
  local path = vim.fs.normalize(target:match("^[/~]") and target or (base .. "/" .. target))
  if vim.fn.isdirectory(path) == 1 or path:match("%.md$") or not vim.uv.fs_stat(path) then
    return open(path)
  end
  vim.ui.open(path) -- images, PDFs …: the desktop's app for them
end

-- The Enter keys are expression mappings: they return the keys to run (<Cmd> for
-- the edits), so they stay in order with whatever you type after them, also
-- when the completion menu (blink.cmp) hands Enter on to them.
local function call(fn)
  return "<Cmd>lua require('hyppuccin.notes')." .. fn .. "()<CR>"
end

-- Enter in normal mode: tick a todo, open a link, or just go down a line
function M.enter()
  if vim.api.nvim_get_current_line():match("^%s*[-*+] %[.%]") then
    return call("toggle")
  end
  if link_at_cursor() then
    return call("follow_cursor")
  end
  return "<CR>"
end

function M.follow_cursor()
  local link = link_at_cursor()
  if link then
    follow(link)
  end
end

-- Enter in insert mode at the end of a list item: the next item, indented like
-- this one (an empty item ends the list)
function M.insert_enter()
  local line = vim.api.nvim_get_current_line()
  if vim.api.nvim_win_get_cursor(0)[2] < #line then
    return "<CR>"
  end
  local marker, rest = line:match("^%s*([-*+] %[.%]) ?(.*)$")
  local next_marker
  if marker then
    next_marker = marker:sub(1, 1) .. " [ ]"
  else
    marker, rest = line:match("^%s*([-*+]) (.*)$")
    if marker then
      next_marker = marker
    else
      local num, delim
      num, delim, rest = line:match("^%s*(%d+)([.)]) (.*)$")
      if not num then
        return "<CR>"
      end
      next_marker = (tonumber(num) + 1) .. delim
    end
  end
  if vim.trim(rest) == "" then
    return call("end_list")
  end
  return "<CR>" .. next_marker .. " "
end

function M.end_list()
  vim.api.nvim_set_current_line("")
  vim.api.nvim_win_set_cursor(0, { vim.api.nvim_win_get_cursor(0)[1], 0 })
end

function M.attach(buf)
  vim.wo.wrap = true
  vim.wo.conceallevel = 2
  local function map(mode, lhs, rhs, desc, expr)
    vim.keymap.set(mode, lhs, rhs, { buffer = buf, desc = desc, expr = expr })
  end
  map("n", "<CR>", M.enter, "Notes: Tick todo / open link", true)
  map("i", "<CR>", M.insert_enter, "Notes: Next list item", true)
  map("n", "<leader>nx", M.toggle, "Notes: Tick todo")
  map("x", "<leader>nx", M.toggle_range, "Notes: Tick todos")
  map("n", "<leader>na", M.add_todo, "Notes: Add todo below")
  map("n", "<leader>nr", "<cmd>RenderMarkdown toggle<cr>", "Notes: Rendered / raw")
end

return M
