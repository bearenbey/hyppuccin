-- The cheatsheet (:Cheatsheet): Neovim's own keys worth knowing, and the commands
-- that open hyppuccin's parts and the plugins, as cards grouped by what they do.
-- The keys are all Neovim's (DESIGN.md → Stock keys only); a command you gave a
-- key (Settings → Shortcuts → Neovim) shows that key. Esc closes it, / searches
-- it like any buffer.
local M = {}

local ns = vim.api.nvim_create_namespace("hyppuccin.cheatsheet")

-- card order; groups not listed follow A to Z
local ORDER = { "Commands", "Finding", "Edit", "Search", "Code", "Window", "Buffer", "General", "Plugins" }

-- { group, keys or command, what it does }
local ENTRIES = {
  { "Commands", ":Dashboard", "Start screen" },
  { "Commands", ":Themes", "Neovim theme" },
  { "Commands", ":Themes!", "Desktop theme" },
  { "Commands", ":Cheatsheet", "This cheatsheet" },
  { "Finding", ":Telescope find_files", "Find file" },
  { "Finding", ":Telescope oldfiles", "Recent files" },
  { "Finding", ":Telescope live_grep", "Find word" },
  { "Finding", ":Telescope buffers", "Open buffers" },
  { "Finding", ":Telescope help_tags", "Help pages" },
  { "Finding", ":NvimTreeToggle", "File tree" },
  { "Edit", "gcc", "Comment line" },
  { "Edit", "gc", "Comment selection / motion" },
  { "Edit", "u", "Undo" },
  { "Edit", "Ctrl + R", "Redo" },
  { "Edit", ".", "Repeat last change" },
  { "Edit", '"+y', "Copy to the desktop clipboard" },
  { "Edit", '"+p', "Paste from the desktop clipboard" },
  { "Edit", "Ctrl + N", "Next completion" },
  { "Edit", "Ctrl + P", "Previous completion" },
  { "Edit", "Ctrl + Y", "Take the completion" },
  { "Search", "*", "Search this word" },
  { "Search", "n / N", "Next / previous match" },
  { "Search", "Ctrl + O", "Jump back" },
  { "Search", "Ctrl + I", "Jump forward" },
  { "Code", "K", "Hover documentation" },
  { "Code", "grn", "Rename symbol" },
  { "Code", "gra", "Code action" },
  { "Code", "grr", "References" },
  { "Code", "gri", "Implementations" },
  { "Code", "gO", "Symbols in file" },
  { "Code", "]d / [d", "Next / previous diagnostic" },
  { "Code", "Ctrl + W d", "Diagnostic under the cursor" },
  { "Window", "Ctrl + W v", "Split side by side" },
  { "Window", "Ctrl + W s", "Split stacked" },
  { "Window", "Ctrl + W h/j/k/l", "Focus a split" },
  { "Window", "Ctrl + W q", "Close window" },
  { "Buffer", "]b / [b", "Next / previous buffer" },
  { "General", "gx", "Open web link" },
  { "General", "gf", "Open file under the cursor" },
  { "General", "Ctrl + \\ Ctrl + N", "Leave terminal mode" },
  { "Plugins", ":Mason", "Language servers" },
  { "Plugins", ":Lazy", "Plugin manager" },
}

-- { group = { {keys, desc}, … } }
local function collect()
  local groups = {}
  local given = require("hyppuccin.shortcuts").given
  for _, e in ipairs(ENTRIES) do
    groups[e[1]] = groups[e[1]] or {}
    local key = e[2]:sub(1, 1) == ":" and given[e[2]:sub(2)] or e[2]
    table.insert(groups[e[1]], { key, e[3] })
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

local CARD_W = 40 -- a card, in a window wide enough for one
local GAP = 3

local function render(buf, win)
  local width = vim.api.nvim_win_get_width(win)
  local card_w = math.max(1, math.min(CARD_W, width - 4)) -- narrower in a narrow window, so the keys stay in sight
  local blank = string.rep(" ", card_w) -- an empty card row
  local groups = collect()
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
    local head = title .. string.rep(" ", card_w - vim.fn.strdisplaywidth(title))
    local rows = { { text = head, marks = { { 0, #title, "HyCheatGroup" } } }, { text = blank, marks = {} } }
    for _, it in ipairs(items) do
      local key, desc = it[1], it[2]
      local room = card_w - vim.fn.strdisplaywidth(key) - 3
      if vim.fn.strdisplaywidth(desc) > room then
        desc = vim.fn.strcharpart(desc, 0, room - 1) .. "…"
      end
      local dots = card_w - vim.fn.strdisplaywidth(desc) - vim.fn.strdisplaywidth(key) - 2
      local text = desc .. " " .. string.rep("·", dots) .. " " .. key
      local d0 = #desc + 1
      local d1 = d0 + #string.rep("·", dots)
      rows[#rows + 1] = {
        text = text,
        marks = { { 0, #desc, "HyCheatDesc" }, { d0, d1, "HyCheatDots" }, { d1 + 1, #text, "HyCheatKey" } },
      }
    end
    rows[#rows + 1] = { text = blank, marks = {} }
    cards[#cards + 1] = rows
  end

  -- columns, masonry style: each card goes to the shortest column
  local ncol = math.max(1, math.floor((width - 4 + GAP) / (card_w + GAP)))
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
  local margin = string.rep(" ", math.max(2, math.floor((width - ncol * card_w - (ncol - 1) * GAP) / 2)))

  local lines, marks = {}, {}
  local glyph, title = "\u{F030C}", "Cheatsheet" -- keyboard (Material Design)
  local hint = "Esc close · / search"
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
  if vim.bo.filetype == "NvimTree" then
    vim.cmd.wincmd("p") -- the window beside the file tree, not the tree's own
  end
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
  vim.keymap.set("n", "<Esc>", close, { buffer = buf, nowait = true })
  render(buf, win)
  -- whichever window is in use: opening the file tree beside it narrows this one too
  vim.api.nvim_create_autocmd({ "WinResized", "VimResized" }, {
    callback = function()
      if not vim.api.nvim_buf_is_valid(buf) then
        return true -- closed: this has nothing left to draw
      end
      if vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_buf(win) == buf then
        render(buf, win)
      end
    end,
  })
end

return M
