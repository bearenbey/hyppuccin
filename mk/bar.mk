# The bar and the tray (desktop/bar.vala, desktop/tray.vala): no program of their own,
# desktop-shell builds them in. BAR_SOURCES is what they need besides DESKTOP_KIT and
# tools/toml.vala: the watchers (bard) and every module they follow, the weather too.
# (mk/data2.mk's lists come after this file, so they're spelt out here.) bar-test checks
# both: the bar in hidden test windows, the tray on a session bus of its own.
BAR_SOURCES = desktop/bar.vala desktop/tray.vala desktop/bard.vala desktop/workspaces.vala desktop/media.vala \
              desktop/weather.vala desktop/health.vala desktop/gpu.vala desktop/audio.vala desktop/battery.vala \
              desktop/bluetooth.vala desktop/brightness.vala desktop/idle.vala desktop/nightlight.vala \
              desktop/notif.vala desktop/vault.vala desktop/updates.vala tools/aurweb.vala desktop/wifi.vala
$(eval $(call checks,bar-test,tests/bar_test.vala $(sort $(DESKTOP_KIT) tools/toml.vala) $(BAR_SOURCES),$(GTK)))
