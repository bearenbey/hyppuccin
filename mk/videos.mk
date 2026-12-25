# Videos, hyppuccin's own video browser in the terminal, which plays them in mpv
# (videos/videos.vala). It reads a folder as Files does (files/folder.vala, which lists the
# Trash too, so tools/trash.vala comes with it), draws with tools/tui.vala, and its find is
# Notes' one-line field (notes/field.vala on notes/text.vala). videos-test checks it end to
# end, in pseudo-terminals it opens (tests/pty.vala), with a stand-in for mpv.
VIDEOS_APP = videos/videos.vala tools/userdirs.vala tools/leadfile.vala tools/shortcuts.vala files/folder.vala tools/trash.vala $(TUI) notes/text.vala notes/field.vala
$(eval $(call program,videos,$(sort $(VIDEOS_APP)),$(GLIB)))

$(eval $(call checks,videos-test,$(sort tests/videos_test.vala tests/pty.vala $(TUI)),$(GLIB) -X -D_GNU_SOURCE))
