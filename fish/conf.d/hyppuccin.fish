# hyppuccin's fish setup: the starship prompt and the desktop theme's colours.
# install.sh links this file into ~/.config/fish/conf.d/; it lives in
# ~/.hyppuccin/fish/. Your own settings go in ~/.config/fish/config.fish.
#
#   editor   Neovim, as $EDITOR
#   prompt   starship; its look is ~/.config/starship.toml (from ~/.hyppuccin/starship/)
#   colours  ~/.hyppuccin/fish/theme.fish, made by `rice apply` from the theme.
#            Open shells follow `rice theme` at their next prompt.
#            Your own colours instead: set -U hyppuccin_fish_colors off
#            (and `set -e hyppuccin_fish_colors` for the theme's again)

# The editor other programs open (git, sudoedit, fish's own Alt + E): Neovim, unless you
# chose one. Yours goes in config.fish: set -gx EDITOR nano
if not set -q EDITOR; and type -q nvim
    set -gx EDITOR nvim
end

if status is-interactive
    set -g fish_greeting   # no welcome text

    if type -q starship
        starship init fish | source
    end

    # theme.fish sits next to the conf.d folder this file is linked from
    set -g __hyppuccin_theme (path dirname (path dirname (path resolve (status filename))))/theme.fish

    # before each prompt: load the colours when theme.fish is new or has changed
    function __hyppuccin_colors --on-event fish_prompt
        test "$hyppuccin_fish_colors" = off; and return
        set -l stamp (path mtime $__hyppuccin_theme)
        test "$stamp" = "$__hyppuccin_stamp"; and return
        set -g __hyppuccin_stamp $stamp
        source $__hyppuccin_theme
    end
end
