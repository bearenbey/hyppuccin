# The bar's data, second half: the graphics cards (gpu), health, the weather, the
# workspace buttons, and bard, the bar's daemon side, which runs every watcher. Each
# module is also a program of its own (its main is built with -D STEM_MAIN only).
DATA2_BASE = $(sort $(DESKTOP_BASE) tools/toml.vala)
DATA2_BARD = desktop/bard.vala desktop/health.vala desktop/gpu.vala desktop/workspaces.vala desktop/audio.vala \
             desktop/battery.vala desktop/bluetooth.vala desktop/brightness.vala desktop/idle.vala \
             desktop/media.vala desktop/nightlight.vala desktop/notif.vala desktop/vault.vala desktop/updates.vala tools/aurweb.vala desktop/wifi.vala

$(eval $(call program,gpu,desktop/gpu.vala $(DATA2_BASE),$(GLIB) -D GPU_MAIN))
$(eval $(call program,health,desktop/health.vala desktop/gpu.vala $(DATA2_BASE),$(GLIB) -D HEALTH_MAIN))
$(eval $(call program,weather,desktop/weather.vala $(DATA2_BASE),$(GLIB) -D WEATHER_MAIN))
$(eval $(call program,workspaces,desktop/workspaces.vala $(DATA2_BASE),$(GLIB) -D WORKSPACES_MAIN))
$(eval $(call program,bard,$(DATA2_BARD) $(DATA2_BASE),$(GLIB) -D BARD_MAIN))
$(eval $(call checks,data2-test,tests/data2_test.vala desktop/weather.vala $(DATA2_BARD) $(DATA2_BASE),$(GLIB)))
