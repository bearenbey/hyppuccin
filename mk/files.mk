# Files, hyppuccin's own two-pane file manager in the terminal. Its core is FILES_CORE:
# a pane's folder, sorted, found and followed on disk (files/folder.vala), the places
# Ctrl + L goes to, drives from udisks2 included (places.vala), the clipboard for files
# (clip.vala), what it remembers (state.vala) and opening a file in its app (open.vala).
# It draws nothing itself: glyphs go through tools/tui.vala's Tui.glyph, so it's built
# with $(TUI). FILES_NEEDS: the one Trash (tools/trash.vala, which lists the Trash
# place), starting apps as Super + E does (tools/launch.vala) and writing state in one
# step (tools/leadfile.vala, with tools/shortcuts.vala, where it reads defaults from).
# files-core-test checks it, on a D-Bus bus of its own (tests/bus.conf), never the
# system's.
FILES_CORE  = files/folder.vala files/places.vala files/clip.vala files/state.vala files/open.vala
FILES_NEEDS = $(TUI) tools/trash.vala tools/launch.vala tools/leadfile.vala tools/shortcuts.vala
# The app itself, bin/files (files/files.vala): the core, its jobs (FILES_JOBS, in
# mk/files-jobs.mk), Notes' fields (notes/field.vala on notes/text.vala) and
# tools/term.vala, for whether its window is on screen. files-test checks it end to
# end, in pseudo-terminals of its own, with stand-ins for the clipboard, the
# notifications, Hyprland and the apps, and a udisks2 of its own on a bus of its own.
FILES_APP = files/files.vala $(FILES_CORE) $(FILES_NEEDS) $(FILES_JOBS) notes/text.vala notes/field.vala tools/term.vala
$(eval $(call program,files,$(sort $(FILES_APP)),$(GLIB)))

$(eval $(call checks,files-core-test,$(sort tests/files_core_test.vala $(FILES_CORE) $(FILES_NEEDS)),$(GLIB)))
$(eval $(call checks,files-test,$(sort tests/files_test.vala $(TUI)),$(GLIB) -X -D_GNU_SOURCE))
