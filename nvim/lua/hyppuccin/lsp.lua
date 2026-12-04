-- Language servers: install them with Mason (Space p m); every installed server
-- starts on its own (mason-lspconfig). lua_ls and marksman (Markdown: links
-- between notes, headings) are installed on first start.
local M = {}

function M.setup()
  vim.diagnostic.config({
    severity_sort = true,
    underline = true,
    update_in_insert = false,
    virtual_text = { spacing = 2, prefix = "\u{25CF}" },
    float = { border = "rounded", source = "if_many" },
    signs = {
      -- the same Material Design glyphs as the statusline
      text = {
        [vim.diagnostic.severity.ERROR] = "\u{F015A}",
        [vim.diagnostic.severity.WARN] = "\u{F0026}",
        [vim.diagnostic.severity.INFO] = "\u{F02FD}",
        [vim.diagnostic.severity.HINT] = "\u{F0336}",
      },
    },
  })

  -- this config's Lua: knows `vim` and Neovim's runtime
  vim.lsp.config("lua_ls", {
    settings = {
      Lua = {
        runtime = { version = "LuaJIT" },
        workspace = { checkThirdParty = false, library = { vim.env.VIMRUNTIME } },
        diagnostics = { globals = { "vim" } },
        telemetry = { enable = false },
      },
    },
  })

  vim.api.nvim_create_autocmd("LspAttach", {
    group = vim.api.nvim_create_augroup("hyppuccin.lsp", {}),
    callback = function(ev)
      local function map(mode, lhs, rhs, desc)
        vim.keymap.set(mode, lhs, rhs, { buffer = ev.buf, desc = desc, silent = true })
      end
      local function telescope(picker)
        return function()
          require("telescope.builtin")[picker]()
        end
      end
      map("n", "gd", telescope("lsp_definitions"), "Code: Go to definition")
      map("n", "gD", vim.lsp.buf.declaration, "Code: Go to declaration")
      map("n", "grr", telescope("lsp_references"), "Code: References")
      map("n", "gri", telescope("lsp_implementations"), "Code: Implementations")
      map("n", "grt", telescope("lsp_type_definitions"), "Code: Type definition")
      map("n", "gO", telescope("lsp_document_symbols"), "Code: Symbols in file")
      map("n", "<leader>ws", telescope("lsp_dynamic_workspace_symbols"), "Code: Symbols in project")
      map("n", "<leader>ra", vim.lsp.buf.rename, "Code: Rename symbol")
      map({ "n", "x" }, "<leader>ca", vim.lsp.buf.code_action, "Code: Code action")
      map("n", "K", function()
        vim.lsp.buf.hover({ border = "rounded" })
      end, "Code: Hover documentation")
      map("i", "<C-s>", function()
        vim.lsp.buf.signature_help({ border = "rounded" })
      end, "Code: Signature help")
      map("n", "<leader>ti", function()
        vim.lsp.inlay_hint.enable(not vim.lsp.inlay_hint.is_enabled({ bufnr = ev.buf }), { bufnr = ev.buf })
      end, "Look: Toggle inlay hints")
    end,
  })
end

return M
