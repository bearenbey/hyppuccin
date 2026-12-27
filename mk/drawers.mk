# The drawers: desktop/drawers.vala, the desktop's host (one drawer at a time, opened
# under the spot clicked on the bar), and the thirteen drawers (audiopanel … weatherpanel),
# each with the data module it reads. weatherpanel is a program of its own too (Settings
# → Weather's "Open forecast" runs it), its main behind WEATHERPANEL_MAIN. drawers-test
# checks the host and every drawer with stand-in commands (tests/drawers_test.vala).
DRAWERS_DATA  = desktop/audio.vala desktop/battery.vala desktop/bluetooth.vala desktop/brightness.vala \
                desktop/health.vala desktop/gpu.vala desktop/idle.vala desktop/media.vala desktop/nightlight.vala \
                desktop/updates.vala desktop/vault.vala tools/aurweb.vala desktop/weather.vala desktop/wifi.vala
DRAWERS_FILES = desktop/drawers.vala desktop/audiopanel.vala desktop/batterypanel.vala desktop/brightpanel.vala \
                desktop/btpanel.vala desktop/clockpanel.vala desktop/healthpanel.vala desktop/idlepanel.vala \
                desktop/mediapanel.vala desktop/netpanel.vala desktop/nightpanel.vala desktop/updatespanel.vala \
                desktop/vaultpanel.vala \
                desktop/weatherpanel.vala
DRAWERS_ALL   = $(sort $(DESKTOP_KIT) tools/toml.vala $(DRAWERS_DATA) $(DRAWERS_FILES))

$(eval $(call program,weatherpanel,$(DRAWERS_ALL),$(GTK) -D WEATHERPANEL_MAIN))
$(eval $(call checks,drawers-test,tests/drawers_test.vala desktop/names.vala $(DRAWERS_ALL),$(GTK)))
