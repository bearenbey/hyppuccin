# The hyppuccin command (hyppuccin.vala): update, source, greeter, and doctor and fetch
# from tools/ (what mk/tools3.mk calls TOOLS3_HYPPUCCIN: doctor, fetch and sysinfo, with
# the GPU and battery modules sysinfo reads). They're named here, as this file is read
# before tools3.mk. Where it comes from is tools/source.vala. update-test runs `hyppuccin
# update` and `hyppuccin source` against a stand-in GitHub (tests/update_test.vala).
HYPPUCCIN_TOOLS   = tools/doctor.vala tools/fetch.vala tools/sysinfo.vala desktop/gpu.vala desktop/battery.vala
HYPPUCCIN_SOURCES = $(sort hyppuccin.vala tools/source.vala $(TOOLS_BASE) $(HYPPUCCIN_TOOLS))
$(eval $(call program,hyppuccin,$(HYPPUCCIN_SOURCES),$(GLIB) -D HYPPUCCIN_MAIN))
$(eval $(call checks,update-test,$(sort tests/update_test.vala $(HYPPUCCIN_SOURCES) $(DESKTOP_BASE)),$(GLIB)))
