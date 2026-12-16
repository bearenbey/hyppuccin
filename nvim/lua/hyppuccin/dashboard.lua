-- The start screen: the hyppuccin mug, buttons for its parts, and your open todos.
-- Move with j/k (or the mouse), Enter opens. :Dashboard brings it back.
local M = {}

local ns = vim.api.nvim_create_namespace("hyppuccin.dashboard")

-- the bar's launcher button (waybar/mug.svg) in half blocks: a heart over the mug
local LOGO = {
  { "    ▄███▄███▄          ", "HyDashHeart" },
  { "    █████████          ", "HyDashHeart" },
  { "     ▀█████▀           ", "HyDashHeart" },
  { "       ▀█▀             ", "HyDashHeart" },
  { "██████████████████▄▄▄▄ ", "HyDashMug" },
  { "██████████████████▀▀▀██", "HyDashMug" },
  { "██████████████████   ██", "HyDashMug" },
  { "██████████████████▄▄▄██", "HyDashMug" },
  { "▀████████████████▀▀▀▀▀ ", "HyDashMug" },
  { "  ▀▀██████████▀▀       ", "HyDashMug" },
}

-- { icon, text, command }: Enter runs the command, shown on the right so it can be
-- typed anywhere (the keys are all Neovim's own: DESIGN.md → Stock keys only), or the
-- key you gave it (Settings → Shortcuts → Neovim).
-- Icons are Material Design glyphs (DESIGN.md → Icons).
local BUTTONS = {
  { "\u{F0349}", "Find file", "Telescope find_files" },
  { "\u{F021A}", "Recent files", "Telescope oldfiles" },
  { "\u{F022D}", "Find word", "Telescope live_grep" },
  { "\u{F039E}", "New note", "Note" },
  { "\u{F00ED}", "Today's note", "Today" },
  { "\u{F0756}", "Todo list", "TodoList" },
  { "\u{F03D8}", "Neovim theme", "Themes" },
  { "\u{F03D8}", "Desktop theme", "Themes!" },
  { "\u{F030C}", "Cheatsheet", "Cheatsheet" },
  { "\u{F03D6}", "Language servers", "Mason" },
}
local TODO_OPEN, TODO_STARTED = "\u{F0131}", "\u{F0954}" -- - [ ] and - [-]
local MARK = "\u{258E}" -- the keyboard selection's accent mark, left of the row

local WIDTH = 46 -- of a button row
local TODOS = 5 -- open todos shown

-- extmark priorities: a row's text < the selection < the row's icon and key
local TEXT, SELECTED, KEEP = 100, 150, 200

-- state of the dashboard on screen
local state = { buf = nil, items = {}, footer = "" }

local function render()
  local buf = state.buf
  if not (buf and vim.api.nvim_buf_is_valid(buf)) then
    return
  end
  local win = vim.fn.bufwinid(buf)
  if win == -1 then
    return
  end
  local width = vim.api.nvim_win_get_width(win)
  local height = vim.api.nvim_win_get_height(win)

  local rows = {} -- { text = …, marks = { {col_from, col_to, group, priority} }, item = … }
  local function center(w)
    return string.rep(" ", math.max(0, math.floor((width - w) / 2)))
  end
  local function add(text, marks, item)
    rows[#rows + 1] = { text = text, marks = marks or {}, item = item }
  end

  local logo_w = vim.fn.strdisplaywidth(LOGO[1][1])
  for _, l in ipairs(LOGO) do
    local pad = center(logo_w)
    add(pad .. l[1], { { #pad, #pad + #l[1], l[2] } })
  end
  add("")
  local name = "h y p p u c c i n"
  local pad = center(#name)
  add(pad .. name, { { #pad, #pad + #name, "HyDashName" } })
  add("")
  add("")

  local left = center(WIDTH)
  local function button(icon, text, key, item)
    local head = left .. icon .. "  " .. text
    local fill = WIDTH - vim.fn.strdisplaywidth(icon .. "  " .. text) - vim.fn.strdisplaywidth(key)
    local line = head .. string.rep(" ", math.max(1, fill)) .. key
    local i0 = #left
    add(line, {
      { i0, i0 + #icon, "HyDashIcon", KEEP },
      { i0 + #icon, #head, "HyDashButton" },
      { #line - #key, #line, "HyDashKey", KEEP },
    }, item)
  end
  local given = require("hyppuccin.shortcuts").given
  for _, b in ipairs(BUTTONS) do
    button(b[1], b[2], given[b[3]] or (":" .. b[3]), { cmd = b[3] })
  end

  local todos = require("hyppuccin.notes").todos(TODOS + 1)
  if #todos > 0 then
    add("")
    add("")
    local title = "OPEN TODOS"
    add(left .. title, { { #left, #left + #title, "HyDashSection" } })
    add("")
    for i, t in ipairs(todos) do
      if i > TODOS then
        local more = "… more: " .. (given.Todos or ":Todos")
        add(left .. more, { { #left, #left + #more, "HyDashTodoFile" } })
        break
      end
      local box = t.state == "-" and TODO_STARTED or TODO_OPEN
      local file = vim.fn.fnamemodify(t.rel, ":r")
      local room = WIDTH - 3 - vim.fn.strdisplaywidth(file) - 2
      local text = t.text
      if vim.fn.strdisplaywidth(text) > room then
        text = vim.fn.strcharpart(text, 0, room - 1) .. "…"
      end
      local head = left .. box .. "  " .. text
      local fill = WIDTH - vim.fn.strdisplaywidth(box .. "  " .. text) - vim.fn.strdisplaywidth(file)
      local line = head .. string.rep(" ", math.max(1, fill)) .. file
      add(line, {
        { #left, #left + #box, "HyDashTodoBox", KEEP },
        { #left + #box, #head, "HyDashTodo" },
        { #line - #file, #line, "HyDashTodoFile", KEEP },
      }, { path = t.path, lnum = t.lnum })
    end
  end

  if state.footer ~= "" then
    add("")
    add("")
    local p = center(vim.fn.strdisplaywidth(state.footer))
    add(p .. state.footer, { { #p, #p + #state.footer, "HyDashFooter" } })
  end

  -- vertically centred
  local top = math.max(0, math.floor((height - #rows) / 2))
  local lines, items = {}, {}
  for _ = 1, top do
    lines[#lines + 1] = ""
  end
  for _, r in ipairs(rows) do
    lines[#lines + 1] = r.text
    if r.item then
      r.item.lnum_dash = #lines
      r.item.col = #left
      r.item.line_len = #r.text
      items[#items + 1] = r.item
    end
  end

  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  for i, r in ipairs(rows) do
    for _, m in ipairs(r.marks) do
      vim.api.nvim_buf_set_extmark(buf, ns, top + i - 1, m[1], { end_col = m[2], hl_group = m[3], priority = m[4] or TEXT })
    end
  end
  state.items = items
  M.select(state.index or 1)
end

-- highlight item i and put the cursor on it
function M.select(i)
  local buf = state.buf
  if #state.items == 0 or not (buf and vim.api.nvim_buf_is_valid(buf)) then
    return
  end
  i = math.max(1, math.min(i, #state.items))
  state.index = i
  local it = state.items[i]
  for _, id in ipairs(state.marks or {}) do
    pcall(vim.api.nvim_buf_del_extmark, buf, ns, id)
  end
  -- DESIGN.md's keyboard selection: the selection background, bright text and an
  -- accent mark on the left (in the space before the row)
  local from = math.max(0, it.col - 1)
  state.marks = {
    vim.api.nvim_buf_set_extmark(buf, ns, it.lnum_dash - 1, from, {
      end_col = it.line_len,
      hl_group = "HyDashSelected",
      priority = SELECTED, -- over the row's text, under its icon and key
    }),
  }
  if it.col > 0 then
    state.marks[2] = vim.api.nvim_buf_set_extmark(buf, ns, it.lnum_dash - 1, from, {
      virt_text = { { MARK, "HyDashMark" } },
      virt_text_pos = "overlay",
      priority = KEEP + 1,
    })
  end
  local win = vim.fn.bufwinid(buf)
  if win ~= -1 then
    state.moving = true
    vim.api.nvim_win_set_cursor(win, { it.lnum_dash, it.col })
    state.moving = false
  end
end

local function activate()
  local it = state.items[state.index or 1]
  if not it then
    return
  end
  if it.cmd then
    vim.cmd(it.cmd)
  elseif it.path then
    vim.cmd.edit(vim.fn.fnameescape(it.path))
    pcall(vim.api.nvim_win_set_cursor, 0, { it.lnum, 0 })
    vim.cmd("normal! zz")
  end
end

-- j/k, arrows and the mouse: snap to the nearest item in the direction moved
local function snap()
  if state.moving or #state.items == 0 then
    return
  end
  local lnum = vim.api.nvim_win_get_cursor(0)[1]
  local cur = state.items[state.index or 1]
  local best
  if lnum == cur.lnum_dash then
    return M.select(state.index)
  end
  for i, it in ipairs(state.items) do
    if it.lnum_dash == lnum then
      best = i
      break
    end
  end
  if not best then
    best = (lnum > cur.lnum_dash) and math.min(#state.items, state.index + 1) or math.max(1, state.index - 1)
  end
  M.select(best)
end

function M.open()
  local prev = vim.api.nvim_get_current_buf()
  local buf = vim.api.nvim_create_buf(false, true)
  state.buf, state.index = buf, 1
  vim.api.nvim_win_set_buf(0, buf)
  -- the empty [No Name] buffer Neovim starts with (or left by closing the last file)
  if vim.api.nvim_buf_is_valid(prev) and vim.api.nvim_buf_get_name(prev) == "" and not vim.bo[prev].modified and vim.bo[prev].buftype == ""
    and vim.api.nvim_buf_line_count(prev) == 1 and vim.api.nvim_buf_get_lines(prev, 0, 1, false)[1] == "" then
    pcall(vim.api.nvim_buf_delete, prev, {})
  end
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].swapfile = false
  vim.bo[buf].filetype = "hydashboard"
  local wo = vim.wo[0][0]
  wo.number, wo.relativenumber, wo.cursorline = false, false, false
  wo.signcolumn, wo.foldcolumn, wo.list, wo.wrap = "no", "0", false, false
  wo.colorcolumn, wo.statuscolumn = "", ""

  local function map(lhs, fn)
    vim.keymap.set("n", lhs, fn, { buffer = buf, nowait = true, silent = true })
  end
  map("<CR>", activate)
  map("<2-LeftMouse>", activate)
  map("<Esc>", "<cmd>enew<cr>")
  for _, k in ipairs({ "gg", "<Home>" }) do
    map(k, function() M.select(1) end)
  end
  for _, k in ipairs({ "G", "<End>" }) do
    map(k, function() M.select(#state.items) end)
  end

  local group = vim.api.nvim_create_augroup("hyppuccin.dashboard", {})
  vim.api.nvim_create_autocmd("CursorMoved", { group = group, buffer = buf, callback = snap })
  vim.api.nvim_create_autocmd({ "WinResized", "VimResized" }, {
    group = group,
    callback = function()
      if vim.api.nvim_buf_is_valid(buf) then
        render()
      end
    end,
  })
  vim.api.nvim_create_autocmd("BufWipeout", {
    group = group,
    buffer = buf,
    callback = function()
      -- :Dashboard over a dashboard wipes the old one after open() made the new one
      if state.buf == buf then
        vim.api.nvim_clear_autocmds({ group = group })
        state.buf = nil
      end
    end,
  })
  render()
end

-- the footer line: how many plugins there are, once lazy.nvim knows
function M.stats()
  local ok, lazy = pcall(require, "lazy")
  if not ok then
    return
  end
  local s = lazy.stats()
  state.footer = string.format("%d plugins, %d loaded", s.count, s.loaded)
  render()
end

-- at startup with no file to open
function M.on_start()
  if vim.fn.argc() > 0 or vim.api.nvim_buf_get_name(0) ~= "" or vim.bo.modified then
    return
  end
  if vim.api.nvim_buf_line_count(0) > 1 or vim.api.nvim_get_current_line() ~= "" then
    return -- something was piped in
  end
  M.open()
end

return M
