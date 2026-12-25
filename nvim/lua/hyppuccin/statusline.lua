-- hyppuccin's statusline: one line for the whole screen, sections split by hairlines
-- like the bar's. Colours follow DESIGN.md: the mode is the current choice (accent
-- fill), icons are teal, text is subtle, the file in use is bright and bold.
--
--   Normal  [icon] init.lua [dot] │ [branch] main │ [todos] 2/5    LSP progress    [errors] 1 │ [server] lua_ls │ [folder] nvim  12:4
local M = {}

-- Material Design glyphs (DESIGN.md → Icons)
local I = {
  file = "\u{F021A}",
  terminal = "\u{F018D}",
  locked = "\u{F033E}",
  branch = "\u{F062C}",
  todos = "\u{F0756}",
  server = "\u{F08D6}",
  folder = "\u{F024B}",
  error = "\u{F0159}",
  warn = "\u{F0026}",
  info = "\u{F02FD}",
  hint = "\u{F0336}",
}
local MODIFIED = "\u{F09DE}" -- a dot (md-circle_medium): unsaved changes

local MODES = {
  n = "Normal",
  no = "Pending",
  nt = "Normal",
  v = "Visual",
  V = "V-line",
  ["\22"] = "V-block",
  s = "Select",
  S = "S-line",
  ["\19"] = "S-block",
  i = "Insert",
  ic = "Insert",
  ix = "Insert",
  R = "Replace",
  Rv = "V-replace",
  c = "Command",
  cv = "Ex",
  r = "Prompt",
  rm = "More",
  ["r?"] = "Confirm",
  ["!"] = "Shell",
  t = "Terminal",
}

-- buffers that aren't files get a name instead of a path
local SPECIAL = {
  NvimTree = { "\u{F0645}", "File tree" },
  hydashboard = { "\u{F056E}", "Dashboard" },
  hycheatsheet = { "\u{F030C}", "Cheatsheet" },
  TelescopePrompt = { "\u{F0349}", "Search" },
  lazy = { "\u{F04B2}", "Plugins" },
  mason = { "\u{F03D6}", "Language servers" },
  help = { "\u{F02D6}", "Help" },
  checkhealth = { "\u{F04D9}", "Health" },
  qf = { "\u{F0068}", "Quickfix" },
}

local function hl(group, text)
  return "%#" .. group .. "#" .. text
end

local function esc(text)
  return (text:gsub("%%", "%%%%"))
end

local SEP = hl("HyStatusSep", " \u{2502} ") -- a hairline

-- an icon (teal) and its text
local function item(glyph, text, text_group)
  return hl("HyStatusIcon", glyph .. " ") .. hl(text_group or "HyStatus", text)
end

-- ── Pieces ───────────────────────────────────────────────────────────────

local function mode()
  local m = vim.api.nvim_get_mode().mode
  local name = MODES[m] or MODES[m:sub(1, 2)] or MODES[m:sub(1, 1)] or m
  return hl("HyStatusMode", " " .. name .. " ")
end

-- the file's glyph by file type: the language's Material Design glyph where there
-- is one, else I.file (DESIGN.md → Icons); teal like the other glyphs
local LANG = {
  lua = "\u{F08B1}", -- language-lua
  python = "\u{F0320}", -- language-python
  javascript = "\u{F031E}", -- language-javascript
  javascriptreact = "\u{F031E}",
  typescript = "\u{F06E6}", -- language-typescript
  typescriptreact = "\u{F06E6}",
  rust = "\u{F1617}", -- language-rust
  go = "\u{F07D3}", -- language-go
  c = "\u{F0671}", -- language-c
  cpp = "\u{F0672}", -- language-cpp
  java = "\u{F0B37}", -- language-java
  kotlin = "\u{F1219}", -- language-kotlin
  ruby = "\u{F0D2D}", -- language-ruby
  php = "\u{F031F}", -- language-php
  swift = "\u{F06E5}", -- language-swift
  haskell = "\u{F0C92}", -- language-haskell
  r = "\u{F07D4}", -- language-r
  markdown = "\u{F0354}", -- language-markdown
  json = "\u{F0626}", -- code-json
  jsonc = "\u{F0626}",
  html = "\u{F031D}", -- language-html5
  css = "\u{F031C}", -- language-css3
  sh = "\u{F018D}", -- console: shell scripts (bash ones too: Neovim calls them sh)
  zsh = "\u{F018D}",
  fish = "\u{F018D}",
}

local function file(buf)
  local ft = vim.bo[buf].filetype
  local special = SPECIAL[ft]
  if special then
    return item(special[1], special[2], "HyStatusFile")
  end
  local path = vim.api.nvim_buf_get_name(buf)
  if vim.bo[buf].buftype == "terminal" then
    return item(I.terminal, esc(vim.fn.fnamemodify(path, ":t")), "HyStatusFile")
  end
  local name = path == "" and "Empty" or vim.fn.fnamemodify(path, ":t")
  local out = item(LANG[ft] or I.file, esc(name), "HyStatusFile")
  if vim.bo[buf].modified then
    out = out .. hl("HyStatusModified", " " .. MODIFIED)
  elseif vim.bo[buf].readonly or not vim.bo[buf].modifiable then
    out = out .. hl("HyStatusModified", " " .. I.locked)
  end
  return out
end

-- the git branch, looked up in the background when you enter a buffer or save
local function update_branch(buf)
  local path = vim.api.nvim_buf_get_name(buf)
  if path == "" or vim.bo[buf].buftype ~= "" then
    return
  end
  local dir = vim.fs.dirname(path)
  if not vim.uv.fs_stat(dir) then
    return
  end
  pcall(vim.system, { "git", "-C", dir, "branch", "--show-current" }, { text = true }, function(r)
    vim.schedule(function()
      if vim.api.nvim_buf_is_valid(buf) then
        local branch = r.code == 0 and vim.trim(r.stdout or "") or ""
        if vim.b[buf].hy_branch ~= branch then
          vim.b[buf].hy_branch = branch
          vim.cmd.redrawstatus()
        end
      end
    end)
  end)
end

local function git(buf)
  local branch = vim.b[buf].hy_branch
  if branch and branch ~= "" then
    return SEP .. item(I.branch, esc(branch))
  end
  return ""
end

-- in Markdown: how many of the file's todos are done
local function todos(buf)
  if vim.bo[buf].filetype ~= "markdown" then
    return ""
  end
  local tick = vim.b[buf].changedtick
  local cache = vim.b[buf].hy_todo
  if not cache or cache[1] ~= tick then
    local done, all = 0, 0
    for _, line in ipairs(vim.api.nvim_buf_get_lines(buf, 0, -1, false)) do
      local box = (line .. " "):match("^%s*[-*+] %[(.)%]%s") -- not a link, [1](address)
      if box then
        all = all + 1
        if box == "x" or box == "X" then
          done = done + 1
        end
      end
    end
    cache = { tick, done, all }
    vim.b[buf].hy_todo = cache
  end
  if cache[3] == 0 then
    return ""
  end
  -- the icon turns green when every todo is done
  local done = cache[2] == cache[3]
  return SEP .. hl(done and "HyStatusDone" or "HyStatusIcon", I.todos .. " ") .. hl("HyStatus", cache[2] .. "/" .. cache[3])
end

local function diagnostics(buf)
  local counts = vim.diagnostic.count(buf)
  local s = vim.diagnostic.severity
  local out = {}
  for _, d in ipairs({
    { s.ERROR, "HyStatusError", I.error .. " " },
    { s.WARN, "HyStatusWarn", I.warn .. " " },
    { s.INFO, "HyStatusInfo", I.info .. " " },
    { s.HINT, "HyStatusHint", I.hint .. " " },
  }) do
    local n = counts[d[1]]
    if n and n > 0 then
      out[#out + 1] = hl(d[2], d[3] .. n)
    end
  end
  return #out > 0 and table.concat(out, " ") .. SEP or ""
end

local function lsp(buf)
  local names = {}
  for _, client in ipairs(vim.lsp.get_clients({ bufnr = buf })) do
    names[#names + 1] = client.name
  end
  if #names == 0 then
    return ""
  end
  return item(I.server, esc(table.concat(names, ", "))) .. SEP
end

local function progress()
  local ok, status = pcall(vim.lsp.status)
  if not ok or status == "" then
    return ""
  end
  return hl("HyStatusProgress", esc(vim.fn.strcharpart(status, 0, 60)))
end

-- ── The line ─────────────────────────────────────────────────────────────

function M.render()
  local win = vim.g.statusline_winid or vim.api.nvim_get_current_win()
  local buf = vim.api.nvim_win_get_buf(win)
  local plain = vim.bo[buf].buftype ~= "" or SPECIAL[vim.bo[buf].filetype]
  local left = mode() .. hl("HyStatus", " ") .. file(buf)
  local cwd = vim.fn.getcwd()
  local right = item(I.folder, esc(cwd == "/" and cwd or vim.fn.fnamemodify(cwd, ":t")) .. " ")
  if plain then
    return left .. hl("HyStatus", "%=") .. right
  end
  left = left .. git(buf) .. todos(buf)
  right = diagnostics(buf) .. lsp(buf) .. right .. hl("HyStatusPos", " %l:%c ")
  return left .. hl("HyStatus", "%=") .. progress() .. hl("HyStatus", "%=") .. right
end

function M.setup()
  local group = vim.api.nvim_create_augroup("hyppuccin.statusline", {})
  vim.api.nvim_create_autocmd({ "BufEnter", "BufWritePost", "FocusGained", "DirChanged" }, {
    group = group,
    callback = function(ev)
      update_branch(ev.buf)
    end,
  })
  vim.api.nvim_create_autocmd({ "LspProgress", "LspAttach", "LspDetach", "DiagnosticChanged" }, {
    group = group,
    callback = vim.schedule_wrap(function()
      vim.cmd.redrawstatus()
    end),
  })
end

return M
