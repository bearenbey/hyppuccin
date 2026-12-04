-- Language servers: install them with Mason (:Mason); every installed server
-- starts on its own (mason-lspconfig). lua_ls and marksman (Markdown: links
-- between notes, headings) are installed on first start. Their keys are Neovim's
-- own: K, grn, gra, grr, gri, grt, gO, Ctrl + S in insert mode, ]d and [d.
local M = {}

function M.setup()
  vim.diagnostic.config({
    severity_sort = true,
    underline = true,
    update_in_insert = false,
    virtual_text = { spacing = 2, prefix = "\u{F09DE}" },
    float = { border = "rounded", source = "if_many" },
    signs = {
      -- the same Material Design glyphs as the statusline
      text = {
        [vim.diagnostic.severity.ERROR] = "\u{F0159}",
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
end

return M
