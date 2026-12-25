# Notes, hyppuccin's own Markdown note editor in the terminal. Its editing core is
# NOTES_CORE: the note's text with its undo and find (notes/text.vala), the one-line
# field built on it (field.vala, Files' fields too), its soft wrap for a width
# (layout.vala), Markdown's and code's styles as Neovim draws them (markdown.vala,
# code.vala) and the notes folder (store.vala). It draws nothing itself: it styles with tools/tui.vala's
# Tui.Style and measures with its widths, so it's built with $(TUI). The store takes the
# folder from Notesdir.folder () (hypr/scripts/notesdir.vala, which reads rice.toml with
# tools/leadfile.vala and tools/shortcuts.vala) and removes notes to hyppuccin's one
# Trash (tools/trash.vala): NOTES_NEEDS. notes-core-test checks it.
NOTES_CORE  = notes/text.vala notes/field.vala notes/layout.vala notes/markdown.vala notes/code.vala notes/store.vala
NOTES_NEEDS = $(TUI) tools/leadfile.vala tools/shortcuts.vala hypr/scripts/notesdir.vala tools/trash.vala
# The app itself, bin/notes (notes/notes.vala): the list and the editor on the core,
# drawn with the kit. notes-test checks it end to end, in pseudo-terminals it opens.
$(eval $(call program,notes,$(sort notes/notes.vala $(NOTES_CORE) $(NOTES_NEEDS)),$(GLIB)))
$(eval $(call checks,notes-core-test,$(sort tests/notes_core_test.vala $(NOTES_CORE) $(NOTES_NEEDS)),$(GLIB)))
$(eval $(call checks,notes-test,$(sort tests/notes_test.vala $(TUI)),$(GLIB) -X -D_GNU_SOURCE))
