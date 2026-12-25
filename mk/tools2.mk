# The tools in a terminal: Settings' health check (checkup) and home cleanup (cleanup),
# and the one that installs from the AUR (aur, which aur-test checks); tools/shortcuts.vala is every shortcut (rice, Settings, hyppuccin and
# leadfile use it). tools2-test checks the rest.
TOOLS2_BASE    = $(DESKTOP_BASE) tools/term.vala
TOOLS2_SYSINFO = tools/sysinfo.vala desktop/gpu.vala desktop/battery.vala
TOOLS2_CHECKUP = tools/checkup.vala desktop/health.vala desktop/updates.vala tools/aurweb.vala $(TOOLS2_SYSINFO)
TOOLS2_CLEANUP = tools/cleanup.vala tools/trash.vala $(TOOLS2_SYSINFO)
$(eval $(call program,checkup,$(TOOLS2_BASE) $(TOOLS2_CHECKUP),$(GLIB) -D CHECKUP_MAIN))
$(eval $(call program,cleanup,$(TOOLS2_BASE) $(TOOLS2_CLEANUP),$(GLIB) -D CLEANUP_MAIN))
$(eval $(call checks,tools2-test,tests/tools2_test.vala tools/shortcuts.vala $(sort $(TOOLS2_BASE) $(TOOLS2_CHECKUP) $(TOOLS2_CLEANUP)),$(GLIB)))
TOOLS2_AUR     = tools/aur.vala tools/aurweb.vala
$(eval $(call program,aur,$(TOOLS2_BASE) $(TOOLS2_AUR),$(GLIB) -D AUR_MAIN))
$(eval $(call checks,aur-test,$(sort tests/aur_test.vala tests/pty.vala $(TUI) $(TOOLS2_BASE) $(TOOLS2_AUR)),$(GLIB) -X -D_GNU_SOURCE))
