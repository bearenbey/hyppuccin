# The desktop's GTK foundation: common (no GTK), theme, kit and panel, which the bar, the
# drawers, the menus, the notifications and Settings are built from, and the sound item
# (bin/audio prints it once; its main is behind AUDIO_MAIN, so others
# build audio.vala beside their own). common.vala reads rice.toml, so tools/toml.vala
# goes with it. kit-test checks them all.
KIT_BASE = $(sort $(DESKTOP_BASE) tools/toml.vala)
KIT_ALL  = $(sort $(DESKTOP_KIT) tools/toml.vala)
$(eval $(call program,audio,desktop/audio.vala $(KIT_BASE),$(GLIB) -D AUDIO_MAIN))
$(eval $(call checks,kit-test,tests/kit_test.vala $(KIT_ALL) desktop/audio.vala,$(GTK)))
