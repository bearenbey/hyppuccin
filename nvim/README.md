# hyppuccin Neovim

`~/.config/nvim` links here (install.sh). Leader is Space; **Space c h** shows
every shortcut.

## What's in it

| | |
|---|---|
| Colours | hyppuccin's own scheme, made from the desktop theme's colour roles (`themes/*.toml`). Neovim follows the desktop: `rice theme`, the bar or Settings restyle every open Neovim. With the desktop's theme the background is see-through, so kitty's frosted glass shows |
| Theme picker | **Space t h**: all themes, shown live as you move. Enter = Neovim only (saved as `[nvim] theme` in `rice.toml`), Ctrl-a = the whole desktop, Esc = back. "Follow the desktop" undoes a Neovim-only pick |
| Statusline | mode · file · git branch · todos done in this file · LSP progress · diagnostics · language server · folder · position |
| Dashboard | the mug, shortcuts and your open todos; j/k and Enter. **Space h** brings it back |
| Cheatsheet | **Space c h**: built from the keymaps themselves (a description "Group: what it does" files it under Group) |
| Files | nvim-tree (**Ctrl-n**, **Space e**); `nvim FOLDER` opens the tree |
| Search | Telescope: **Space f f** files, **f w** words, **f o** recent, **f b** buffers, **f h** help |
| Language servers | Mason (**Space p m**); every server installed there starts by itself. lua_ls and marksman are installed on first start. Completion: blink.cmp (Tab / Shift-Tab to move, Enter to take) |
| Syntax | treesitter; a missing parser is built in the background the first time a file type needs one |

## Notes and todos

Plain Markdown in `~/Notes` (`[nvim] notes` in `rice.toml`). Quick notes
(SUPER+SHIFT+N) land there too.

| Keys | |
|---|---|
| Space n n | new note (asks for a title) |
| Space n d / n y | today's / yesterday's note (`daily/YYYY-MM-DD.md`) |
| Space n t | the todo list (`todo.md`) |
| Space n o | open todos across every note |
| Space n f / n g | find a note / search inside notes |
| Space n q | quick notes |

In a Markdown file:

- `- [ ]` is a todo, `- [-]` started, `- [x]` done. **Enter** on a todo ticks it
  (Space n x too, also on a selection); **Space n a** adds one below.
- **Enter** at the end of a list item starts the next one (`- [ ]`, `-`, `1.`);
  Enter on an empty item ends the list.
- **Enter** on `[[Note name]]` opens that note (and creates it if it's new), on
  `[text](file.md)` the file, on a URL the browser.
- Notes are drawn in place (headings, todos, tables, code); the line you're on
  and insert mode show the raw text. **Space n r** switches it off and on.

## Files

```
init.lua                    options, lazy.nvim, then the modules below
colors/hyppuccin.lua        :colorscheme hyppuccin
lua/hyppuccin/rice.lua      reads rice.toml and themes/, runs `rice`
lua/hyppuccin/theme.lua     loads the theme, preview/choose, watches for changes
lua/hyppuccin/highlights.lua  colour roles → highlight groups (editor, syntax, plugins, our UI)
lua/hyppuccin/statusline.lua, dashboard.lua, cheatsheet.lua, themepicker.lua, notes.lua
lua/hyppuccin/keymaps.lua   every shortcut, with its cheatsheet group
lua/hyppuccin/lsp.lua       diagnostics, language-server keys
lua/hyppuccin/plugins.lua   telescope, nvim-tree, mason, blink.cmp, treesitter, render-markdown
lazy-lock.json              plugin versions (`:Lazy` → update, restore)
```

Like the rest of hyppuccin, nothing here contains a colour value: `rice check`
checks these files too.

Needs `ripgrep` (search in files), `fd` (find files), `tree-sitter-cli`
(parsers) and `unzip` (Mason); install.sh installs them.
