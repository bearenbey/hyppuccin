-- The cheatsheet (Space c h): every shortcut, as cards grouped by what they do.
-- It is built from the keymaps themselves: a mapping whose description reads
-- "Group: What it does" shows up under Group, so new ones appear on their own.
-- q or Esc closes it, / searches it like any buffer.
local M = {}

local ns = vim.api.nvim_create_namespace("hyppuccin.cheatsheet")

-- card order; groups not listed follow A to Z
local ORDER = { "General", "Files", "Search", "Notes", "Code", "Buffer", "Window", "Edit", "Look", "Plugins" }

-- built-in keys worth knowing that have no mapping of their own to read
local BUILTIN = {
  { "Edit", "gcc", "Comment line" },
  { "Edit", "gc", "Comment selection / motion" },
  { "Edit", "u", "Undo" },
  { "Edit", "C-r", "Redo" },
  { "Edit", ".", "Repeat last change" },
  { "Search", "*", "Search this word" },
  { "Search", "n / N", "Next / previous match" },
  { "Code", "grn", "Rename symbol" },
  { "Code", "gra", "Code action" },
  { "Notes", "gx", "Open link" },
}

local function pretty(lhs)
  local leader = vim.g.mapleader or "\\"
  local s = lhs
  if s:sub(1, #leader) == leader then
    s = "Spc " .. s:sub(#leader + 1)
  end
  s = s:gsub("^<[Ss]pace>", "Spc "):gsub("<[Ll]eader>", "Spc ")
  local names = { lt = "<", Space = "Spc", CR = "Enter", BS = "Backspace" }
  s = s:gsub("<([^>]+)>", function(k)
    if names[k] then
      return names[k]
    end
    local mod, key = k:match("^([CMASDcmasd])%-(.+)$")
    if mod then
      mod = ({ c = "C", m = "A", a = "A", s = "S", d = "D" })[mod:lower()]
      return mod .. "-" .. (#key == 1 and key:lower() or key)
    end
    return k
  end)
  return vim.trim(s)
end

-- { group = { {key, desc}, … } }
local function collect(origin)
  local groups, seen = {}, {}
  local function add(group, key, desc)
    local id = group .. "\0" .. key .. "\0" .. desc
    if seen[id] then
      return
    end
    seen[id] = true
    groups[group] = groups[group] or {}
    table.insert(groups[group], { key, desc })
  end
  for _, mode in ipairs({ "n", "x", "i", "t" }) do
    local maps = vim.api.nvim_get_keymap(mode)
    if origin and vim.api.nvim_buf_is_valid(origin) then
      vim.list_extend(maps, vim.api.nvim_buf_get_keymap(origin, mode))
    end
    for _, m in ipairs(maps) do
      local group, desc = (m.desc or ""):match("^(%u[%w ]-): (.+)$")
      if group and #group <= 16 then
        add(group, pretty(m.lhs), desc)
      end
    end
  end
  for _, b in ipairs(BUILTIN) do
    add(b[1], b[2], b[3])
  end
  return groups
end

local function card_order(groups)
  local rank = {}
  for i, g in ipairs(ORDER) do
    rank[g] = i
  end
  local names = vim.tbl_keys(groups)
  table.sort(names, function(a, b)
    local ra, rb = rank[a] or 100, rank[b] or 100
    if ra ~= rb then
      return ra < rb
    end
    return a < b
  end)
  return names
end

local CARD_W = 40
local GAP = 3

local function render(buf, win, origin)
  local width = vim.api.nvim_win_get_width(win)
  local groups = collect(origin)
  local names = card_order(groups)

  -- cards: list of rows { text = "…", marks = { {from, to, group} } }
  local cards = {}
  for _, name in ipairs(names) do
    local items = groups[name]
    table.sort(items, function(a, b)
      return a[2] < b[2]
    end)
    -- the card's caption (DESIGN.md → Type: teal, bold, the only capitals)
    local title = name:upper()
    local head = title .. string.rep(" ", CARD_W - vim.fn.strdisplaywidth(title))
    local rows = { { text = head, marks = { { 0, #title, "HyCheatGroup" } } }, { text = string.rep(" ", CARD_W), marks = {} } }
    for _, it in ipairs(items) do
      local key, desc = it[1], it[2]
      local room = CARD_W - vim.fn.strdisplaywidth(key) - 3
      if vim.fn.strdisplaywidth(desc) > room then
        desc = vim.fn.strcharpart(desc, 0, room - 1) .. "…"
      end
      local dots = CARD_W - vim.fn.strdisplaywidth(desc) - vim.fn.strdisplaywidth(key) - 2
      local text = desc .. " " .. string.rep("·", dots) .. " " .. key
      local d0 = #desc + 1
      local d1 = d0 + #string.rep("·", dots)
      rows[#rows + 1] = {
        text = text,
        marks = { { 0, #desc, "HyCheatDesc" }, { d0, d1, "HyCheatDots" }, { d1 + 1, #text, "HyCheatKey" } },
      }
    end
    rows[#rows + 1] = { text = string.rep(" ", CARD_W), marks = {} }
    cards[#cards + 1] = rows
  end

  -- columns, masonry style: each card goes to the shortest column
  local ncol = math.max(1, math.floor((width - 4 + GAP) / (CARD_W + GAP)))
  local cols, heights = {}, {}
  for i = 1, ncol do
    cols[i], heights[i] = {}, 0
  end
  for _, card in ipairs(cards) do
    local best = 1
    for i = 2, ncol do
      if heights[i] < heights[best] then
        best = i
      end
    end
    vim.list_extend(cols[best], card)
    heights[best] = heights[best] + #card
  end
  local total = math.max(unpack(heights))
  local margin = string.rep(" ", math.max(2, math.floor((width - ncol * CARD_W - (ncol - 1) * GAP) / 2)))
  local blank = string.rep(" ", CARD_W)

  local lines, marks = {}, {}
  local glyph, title = "\u{F030C}", "Cheatsheet" -- keyboard (Material Design)
  local hint = "q close · / search"
  local head = glyph .. "  " .. title
  local tpad = string.rep(" ", math.max(0, math.floor((width - vim.fn.strdisplaywidth(head)) / 2)))
  lines[1] = ""
  lines[2] = tpad .. head
  marks[#marks + 1] = { 1, #tpad, #tpad + #glyph, "HyCheatIcon" }
  marks[#marks + 1] = { 1, #tpad + #head - #title, #tpad + #head, "HyCheatTitle" }
  local hpad = string.rep(" ", math.max(0, math.floor((width - vim.fn.strdisplaywidth(hint)) / 2)))
  lines[3] = hpad .. hint
  marks[#marks + 1] = { 2, #hpad, #hpad + #hint, "HyCheatHint" }
  lines[4] = ""
  for r = 1, total do
    local parts, off = { margin }, #margin
    for c = 1, ncol do
      local row = cols[c][r]
      local text = row and row.text or blank
      if row then
        for _, m in ipairs(row.marks) do
          marks[#marks + 1] = { #lines, off + m[1], off + m[2], m[3] }
        end
      end
      parts[#parts + 1] = text
      off = off + #text
      if c < ncol then
        parts[#parts + 1] = string.rep(" ", GAP)
        off = off + GAP
      end
    end
    lines[#lines + 1] = table.concat(parts)
  end

  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  for _, m in ipairs(marks) do
    local len = #lines[m[1] + 1]
    if m[2] < len then
      vim.api.nvim_buf_set_extmark(buf, ns, m[1], m[2], { end_col = math.min(m[3], len), hl_group = m[4] })
    end
  end
end

function M.open()
  local origin = vim.api.nvim_get_current_buf()
  if vim.bo[origin].filetype == "hycheatsheet" then
    return
  end
  local from_dashboard = vim.bo[origin].filetype == "hydashboard" -- wiped when hidden
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].filetype = "hycheatsheet"
  vim.api.nvim_win_set_buf(0, buf)
  local win = vim.api.nvim_get_current_win()
  local wo = vim.wo[win][0]
  wo.number, wo.relativenumber, wo.cursorline = false, false, false
  wo.signcolumn, wo.list, wo.wrap, wo.colorcolumn = "no", false, false, ""
  local function close()
    if from_dashboard then
      require("hyppuccin.dashboard").open()
    elseif vim.api.nvim_buf_is_valid(origin) and vim.api.nvim_win_is_valid(win) then
      vim.api.nvim_win_set_buf(win, origin)
    else
      vim.cmd.enew()
    end
  end
  vim.keymap.set("n", "q", close, { buffer = buf, nowait = true })
  vim.keymap.set("n", "<Esc>", close, { buffer = buf, nowait = true })
  render(buf, win, origin)
  vim.api.nvim_create_autocmd({ "WinResized", "VimResized" }, {
    buffer = buf,
    callback = function()
      if vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_buf(win) == buf then
        render(buf, win, origin)
      end
    end,
  })
end

return M
