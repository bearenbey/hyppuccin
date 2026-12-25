-- The theme picker: every hyppuccin theme, shown live as you move; Enter picks
-- it, Esc goes back to what it was.
--   :Themes   Neovim's theme only (saved in rice.toml [nvim] theme). Its first
--             entry, "Follow the desktop", undoes a Neovim-only choice.
--   :Themes!  the whole desktop's theme (`rice theme NAME`), and Neovim follows it
local M = {}

local SAMPLE = {
  "-- hyppuccin",
  "local M = {}",
  "",
  "---@param name string the theme's name",
  "function M.brew(name, cups)",
  "  local mug = { name = name, sugar = false, cups = cups or 2 }",
  "  for i = 1, mug.cups do",
  '    print(("cup %d of %s"):format(i, name))',
  "  end",
  "  if not mug.sugar then",
  "    return vim.tbl_extend('force', mug, { warm = true })",
  "  end",
  "  -- TODO: a second mug",
  "end",
  "",
  "return M",
}

-- desktop: true for :Themes! (the whole desktop's theme), false for Neovim's own
function M.open(desktop)
  local rice = require("hyppuccin.rice")
  local theme = require("hyppuccin.theme")
  local pickers = require("telescope.pickers")
  local finders = require("telescope.finders")
  local previewers = require("telescope.previewers")
  local actions = require("telescope.actions")
  local action_state = require("telescope.actions.state")
  local conf = require("telescope.config").values
  local entry_display = require("telescope.pickers.entry_display")

  local s = rice.settings()
  local current = desktop and s.desktop or s.own -- the theme this picker changes, as it is now
  local items = desktop and {} or { { name = "", label = "Follow the desktop", note = s.desktop } }
  local selected = 1
  for _, name in ipairs(rice.theme_names()) do
    local th = rice.theme(name)
    if th then
      local notes = {}
      if name == s.desktop and not desktop then
        notes[#notes + 1] = "desktop"
      end
      if th.variant == "light" then
        notes[#notes + 1] = "light"
      end
      items[#items + 1] = { name = name, label = name, note = table.concat(notes, " · ") }
      if name == current then
        selected = #items
      end
    end
  end

  local display = entry_display.create({
    separator = " ",
    items = { { width = 2 }, { width = 26 }, { remaining = true } },
  })
  local chosen = false

  local picker = pickers.new({}, {
    prompt_title = desktop and "Desktop theme" or "Neovim theme",
    results_title = desktop and ":Themes for Neovim only" or ":Themes! for the desktop",
    default_selection_index = selected,
    -- the preview is what shows a theme as you move, so it stays in a narrow window too
    layout_config = { horizontal = { preview_cutoff = 1 } },
    sorting_strategy = "ascending",
    finder = finders.new_table({
      results = items,
      entry_maker = function(it)
        local is_current = it.name == current
        return {
          value = it,
          ordinal = it.label,
          display = function()
            return display({
              { is_current and "\u{F09DE}" or " ", "HyPickCurrent" }, -- a dot: the current choice
              it.label,
              { it.note, "TelescopeResultsComment" },
            })
          end,
        }
      end,
    }),
    sorter = conf.generic_sorter({}),
    previewer = previewers.new_buffer_previewer({
      title = "Preview",
      define_preview = function(self, entry)
        local buf = self.state.bufnr
        vim.api.nvim_buf_set_lines(buf, 0, -1, false, SAMPLE)
        pcall(vim.treesitter.start, buf, "lua")
        theme.preview(entry.value.name ~= "" and entry.value.name or s.desktop)
      end,
    }),
    attach_mappings = function(prompt_bufnr)
      local function pick(fn)
        return function()
          local entry = action_state.get_selected_entry()
          chosen = true
          actions.close(prompt_bufnr)
          if entry then
            fn(entry.value.name)
          else
            theme.preview(nil)
          end
        end
      end
      actions.select_default:replace(pick(desktop and theme.choose_desktop or theme.choose))
      -- closed without choosing: back to the saved theme
      vim.api.nvim_create_autocmd("BufWipeout", {
        buffer = prompt_bufnr,
        once = true,
        callback = vim.schedule_wrap(function()
          if not chosen then
            theme.preview(nil)
          end
        end),
      })
      return true
    end,
  })
  picker:find()
end

return M
