-- Notes and todos in plain Markdown files, in the notes folder (~/Notes, or
-- rice.toml [nvim] notes). Quick notes land there too.
--
--   - [ ] something to do        a todo
--   - [-] something started      in progress (still counts as open)
--   - [x] something done         done
--
-- Commands open them (autocmds.lua): :Note, :Today, :Yesterday, :Todos,
-- :TodoList, :FindNote, :SearchNotes, :QuickNotes.
local M = {}

function M.dir()
  return require("hyppuccin.rice").settings().notes
end

local function slug(title)
  return (vim.trim(title):lower():gsub("[/\\:*?\"<>|]", ""):gsub("%s+", "-"))
end

local function open(path, lnum)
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
  -- by the calendar, at midday: a day with a clock change isn't 24 hours long
  local day = os.date("*t")
  day.day, day.hour = day.day + (offset or 0), 12
  local t = os.time(day)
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

function M.attach()
  vim.wo.wrap = true
  vim.wo.conceallevel = 2
end

return M
