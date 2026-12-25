# Logs, which shows the logs hyppuccin keeps, in the terminal (logs/logs.vala). It draws
# with tools/tui.vala, reads a log's bytes as tools/term.vala does, and its find is Notes'
# one-line field (notes/field.vala on notes/text.vala). logs-test checks it end to end, in
# pseudo-terminals it opens (tests/pty.vala).
LOGS_APP = logs/logs.vala tools/term.vala $(TUI) notes/text.vala notes/field.vala
$(eval $(call program,logs,$(sort $(LOGS_APP)),$(GLIB) -D LOGS_MAIN))
$(eval $(call checks,logs-test,$(sort tests/logs_test.vala tests/pty.vala $(LOGS_APP)),$(GLIB) -X -D_GNU_SOURCE))
