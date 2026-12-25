# Two small programs for shell scripts: quicknote.sh's notes folder (notesdir: [notes]
# folder in rice.toml; its main is behind NOTESDIR_MAIN, so Notes
# builds Notesdir.folder () in) and plymouth/preview.sh's pseudo-terminal (holdpty,
# which plymouthd runs on).
$(eval $(call program,notesdir,$(sort hypr/scripts/notesdir.vala $(DESKTOP_BASE) tools/leadfile.vala tools/shortcuts.vala),$(GLIB) -D NOTESDIR_MAIN))
$(eval $(call program,holdpty,$(sort plymouth/holdpty.vala $(DESKTOP_BASE)),$(GLIB) -X -D_GNU_SOURCE))
