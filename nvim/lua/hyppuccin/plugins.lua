-- Plugins (lazy.nvim). The statusline, dashboard, cheatsheet, theme picker,
-- colours and notes are hyppuccin's own (lua/hyppuccin/); these do the rest.
return {
  -- ── Search: files, words, buffers, help … ──────────────────────────────
  {
    "nvim-telescope/telescope.nvim",
    cmd = "Telescope",
    dependencies = { "nvim-lua/plenary.nvim", "nvim-tree/nvim-web-devicons" },
    opts = function()
      local actions = require("telescope.actions")
      return {
        defaults = {
          -- Material Design glyphs (DESIGN.md → Icons); the caret is the selection's accent mark
          prompt_prefix = " \u{F0349}  ",
          selection_caret = "\u{F0142} ",
          entry_prefix = " ",
          multi_icon = "\u{F0132} ",
          sorting_strategy = "ascending",
          layout_strategy = "horizontal",
          layout_config = {
            horizontal = { prompt_position = "top", preview_width = 0.55 },
            width = 0.87,
            height = 0.80,
          },
          borderchars = { "\u{2500}", "\u{2502}", "\u{2500}", "\u{2502}", "\u{256D}", "\u{256E}", "\u{256F}", "\u{2570}" }, -- rounded
          path_display = { "truncate" },
          file_ignore_patterns = { "^%.git/" },
          mappings = {
            i = { ["<C-j>"] = actions.move_selection_next, ["<C-k>"] = actions.move_selection_previous },
            n = { ["q"] = actions.close },
          },
        },
        pickers = {
          find_files = { hidden = true },
          oldfiles = { only_cwd = false },
          buffers = { sort_mru = true, ignore_current_buffer = true },
        },
      }
    end,
  },

  -- ── File tree ──────────────────────────────────────────────────────────
  {
    "nvim-tree/nvim-tree.lua",
    cmd = { "NvimTreeToggle", "NvimTreeFocus", "NvimTreeOpen", "NvimTreeFindFile" },
    dependencies = { "nvim-tree/nvim-web-devicons" },
    opts = {
      disable_netrw = true,
      hijack_cursor = true,
      sync_root_with_cwd = true,
      update_focused_file = { enable = true },
      view = { width = 32, preserve_window_proportions = true },
      filters = { git_ignored = false, custom = { "^%.git$" } },
      renderer = {
        root_folder_label = ":~:s?$?/?",
        highlight_git = "name",
        highlight_opened_files = "name",
        indent_markers = { enable = true },
        icons = {
          git_placement = "after",
          -- Material Design glyphs (DESIGN.md → Icons); file type icons come from nvim-web-devicons
          glyphs = {
            default = "\u{F021A}",
            symlink = "\u{F1177}",
            folder = {
              arrow_closed = "\u{F0142}", arrow_open = "\u{F0140}",
              default = "\u{F024B}", open = "\u{F0770}", empty = "\u{F0256}", empty_open = "\u{F0DCF}",
              symlink = "\u{F19EE}", symlink_open = "\u{F19EE}",
            },
            git = {
              unstaged = "\u{25CF}", staged = "\u{F012C}", unmerged = "\u{F062D}", renamed = "\u{F0054}",
              untracked = "\u{F04CE}", deleted = "\u{F0A7A}", ignored = "\u{25CC}",
            },
          },
        },
      },
    },
  },

  -- ── Language servers ───────────────────────────────────────────────────
  {
    "mason-org/mason.nvim",
    cmd = { "Mason", "MasonInstall", "MasonUninstall", "MasonUpdate", "MasonLog" },
    opts = {
      ui = {
        border = "rounded",
        width = 0.8,
        height = 0.8,
        icons = { package_installed = "\u{F05E0}", package_pending = "\u{F0150}", package_uninstalled = "\u{F0766}" },
      },
    },
  },
  {
    "mason-org/mason-lspconfig.nvim",
    event = { "BufReadPre", "BufNewFile" },
    dependencies = { "mason-org/mason.nvim", "neovim/nvim-lspconfig" },
    opts = {
      ensure_installed = { "lua_ls", "marksman" },
      automatic_enable = true, -- every server installed with Mason starts by itself
    },
  },

  -- ── Completion ─────────────────────────────────────────────────────────
  {
    "saghen/blink.cmp",
    version = "1.*", -- release builds come with the fast matcher prebuilt
    event = { "InsertEnter", "CmdlineEnter" },
    dependencies = { "rafamadriz/friendly-snippets" },
    opts = {
      -- Enter takes the item you moved to with Tab / arrows; nothing is picked for you,
      -- so Enter at the end of a line is still a new line
      keymap = {
        preset = "enter",
        ["<Tab>"] = { "select_next", "snippet_forward", "fallback" },
        ["<S-Tab>"] = { "select_prev", "snippet_backward", "fallback" },
      },
      appearance = { nerd_font_variant = "mono" },
      completion = {
        list = { selection = { preselect = false, auto_insert = true } },
        menu = {
          border = "rounded",
          scrollbar = false,
          draw = { columns = { { "kind_icon" }, { "label", "label_description", gap = 1 }, { "kind" } } },
        },
        documentation = { auto_show = true, auto_show_delay_ms = 300, window = { border = "rounded" } },
      },
      signature = { enabled = true, window = { border = "rounded" } },
      sources = {
        default = { "lsp", "path", "snippets", "buffer" },
        -- writing prose: no word suggestions, only links/paths (marksman) and snippets
        per_filetype = { markdown = { "lsp", "path", "snippets" } },
      },
      fuzzy = { implementation = "prefer_rust_with_warning" },
    },
  },

  -- ── Syntax: treesitter parsers, installed when a file type first needs one ──
  {
    "nvim-treesitter/nvim-treesitter",
    branch = "main",
    lazy = false,
    build = ":TSUpdate",
  },

  -- ── Notes: Markdown drawn in place (headings, todos, tables, code) ─────
  {
    "MeanderingProgrammer/render-markdown.nvim",
    ft = { "markdown" },
    dependencies = { "nvim-tree/nvim-web-devicons" },
    opts = {
      heading = {
        sign = false,
        width = "block",
        left_pad = 1,
        right_pad = 2,
        icons = { "\u{F0CA1} ", "\u{F0CA3} ", "\u{F0CA5} ", "\u{F0CA7} ", "\u{F0CA9} ", "\u{F0CAB} " },
      },
      code = { sign = false, width = "block", left_pad = 1, right_pad = 2, border = "thin" },
      bullet = { icons = { "\u{2022}", "\u{25E6}", "\u{25AA}", "\u{25AB}" } },
      checkbox = {
        unchecked = { icon = "\u{F0131} " },
        checked = { icon = "\u{F0C52} ", scope_highlight = "@markup.strikethrough" },
        -- [-] (started) is built in: U+F0954, a clock
      },
      pipe_table = { preset = "round" },
    },
  },

  { "nvim-tree/nvim-web-devicons", lazy = true },
}
