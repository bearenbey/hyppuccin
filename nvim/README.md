# hyppuccin Neovim

`~/.config/nvim` links here (install.sh). Every key is Neovim's own, and its
plugins' (DESIGN.md → Stock keys only): hyppuccin's parts open with commands,
which have no key until you give one in Settings → Shortcuts → Neovim (rice.toml
`[shortcuts.nvim]`, drawn into `lua/hyppuccin/keys.lua`; an open Neovim follows at
once). **`:Cheatsheet`** lists them, with Neovim's keys worth knowing, and shows a
key you gave a command in its place.

## What's in it

| | |
|---|---|
| Colours | hyppuccin's own scheme, made from the desktop theme's colour roles (`themes/*.toml`). Neovim follows the desktop: `rice theme`, the bar or Settings restyle every open Neovim. With the desktop's theme the background is see-through, so kitty's frosted glass shows |
| Theme picker | all themes, shown live as you move; Enter picks one, Esc goes back. **`:Themes`** picks Neovim's own (saved as `[nvim] theme` in `rice.toml`), and its "Follow the desktop" undoes that. **`:Themes!`** picks the whole desktop's, and Neovim follows it |
| Statusline | mode · file · git branch · todos done in a Markdown file · LSP progress · diagnostics · language server · folder · position |
| Dashboard | the mug, and buttons with their commands; j/k and Enter. **`:Dashboard`** brings it back |
| Cheatsheet | **`:Cheatsheet`**: hyppuccin's commands, and the Neovim keys worth knowing |
| Files | nvim-tree (**`:NvimTreeToggle`**, q closes it); `nvim FOLDER` opens the tree. Buffers: `]b` / `[b` |
| Search | Telescope: **`:Telescope find_files`**, `live_grep`, `oldfiles`, `buffers`, `help_tags` |
| Code | Neovim's own keys: K, grn, gra, grr, gri, gO, `]d` / `[d`, Ctrl + W d |
| Clipboard | Neovim's own: `y` and `p` use its registers, and `"+y` / `"+p` copy to and paste from the desktop clipboard |
| Language servers | Mason (**`:Mason`**); every server installed there starts by itself. lua_ls and marksman are installed on first start. Completion: blink.cmp with Neovim's own keys (Ctrl + N / Ctrl + P to move, Ctrl + Y to take, Ctrl + E to close) |
| Syntax | treesitter; a missing parser is built in the background the first time a file type needs one |

## Markdown

Long lines wrap, and headings, todos, tables and code are drawn in place; the line
you're on and insert mode show the raw text. `:RenderMarkdown toggle` switches it off
and on. **gf** on the file's name in `[text](file.md)` opens it, and **gx** opens a URL
in the browser.

Your notes have an app of their own: Notes, in the app drawer.

## Files

```
init.lua                    loads options.lua, lazy.nvim, then the modules below
lua/hyppuccin/options.lua   Neovim's options: look, editing, the statusline
colors/hyppuccin.lua        :colorscheme hyppuccin
lua/hyppuccin/rice.lua      reads rice.toml and themes/, runs `rice`
lua/hyppuccin/theme.lua     loads the theme, preview/choose, watches for changes
lua/hyppuccin/highlights.lua  colour roles → highlight groups (editor, syntax, plugins, hyppuccin's own pieces)
lua/hyppuccin/statusline.lua, dashboard.lua, cheatsheet.lua, themepicker.lua
lua/hyppuccin/lsp.lua       diagnostics, language servers
lua/hyppuccin/autocmds.lua  what happens on its own, and the commands (:Dashboard, :Themes …)
lua/hyppuccin/shortcuts.lua the keys you gave the commands (keys.lua, drawn from keys.lua.tmpl)
lua/hyppuccin/plugins.lua   telescope, nvim-tree, mason, blink.cmp, treesitter, render-markdown
lazy-lock.json              plugin versions (`:Lazy` → update, restore)
```

Like the rest of hyppuccin, nothing here contains a colour value: `rice check`
checks these files too.

Needs `ripgrep` (search in files), `fd` (find files), `tree-sitter-cli`
(parsers) and `unzip` (Mason); install.sh installs them.
