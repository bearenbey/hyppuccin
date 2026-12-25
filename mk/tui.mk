# The apps' terminal kit (tools/tui.vala, TUI in the Makefile): keys from kitty, tmux and the
# Linux console, a screen of cells drawn by difference, the theme's colours (live), the
# terminal's modes (always given back) and the pieces. tui-test checks it in
# pseudo-terminals it opens itself (posix_openpt: _GNU_SOURCE), and in a tmux server of
# its own where tmux is installed.
$(eval $(call checks,tui-test,$(sort tests/tui_test.vala $(TUI)),$(GLIB) -X -D_GNU_SOURCE))
