# The small tools: Super + E's file manager (file-manager, which starts it with
# tools/launch.vala, as Files opens a file, and knows a file manager by
# tools/mimeapps.vala, as Settings → Default apps does), the emoji menu's list (emoji),
# the boot splash's images (plymouth-build) and plymouth/preview.sh's X access
# (xallow). `hyppuccin doctor` and `hyppuccin fetch` (tools/doctor.vala,
# tools/fetch.vala, with tools/sysinfo.vala) are part of hyppuccin: TOOLS3_HYPPUCCIN
# lists what its build adds for them (with DESKTOP_BASE, TOOLS_BASE and shortcuts,
# which leadfile reads its defaults from). $(sort …): each file once, whatever the
# shared lists come to hold. tools3-test checks ./test itself too, so it builds in
# tests/lib.vala (TESTS_LIB, mk/tests.mk).
TOOLS3_SYSINFO   = tools/sysinfo.vala desktop/gpu.vala desktop/battery.vala
TOOLS3_HYPPUCCIN = tools/doctor.vala tools/fetch.vala $(TOOLS3_SYSINFO)
TOOLS3_LEAD      = $(DESKTOP_BASE) tools/toml.vala tools/leadfile.vala tools/shortcuts.vala

$(eval $(call program,file-manager,hypr/scripts/file-manager.vala tools/launch.vala tools/mimeapps.vala,$(GLIB)))
$(eval $(call program,emoji,$(sort tools/emoji.vala $(DESKTOP_BASE) tools/toml.vala),$(GLIB)))
$(eval $(call program,plymouth-build,$(sort plymouth/build.vala $(TOOLS3_LEAD)),$(GLIB)))
$(eval $(call program,xallow,plymouth/xallow.vala,$(GLIB)))
$(eval $(call checks,tools3-test,$(sort tests/tools3_test.vala $(TOOLS3_LEAD) $(TOOLS_BASE) $(TOOLS3_HYPPUCCIN) $(TESTS_LIB)),$(GLIB) --pkg gdk-pixbuf-2.0))
