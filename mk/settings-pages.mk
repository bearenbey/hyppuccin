# Settings, the second half's pages (settings/pages/*.vala: Displays and Night light,
# Input devices and its mice, Launcher, Default apps, Wi-Fi & VPN and Bluetooth,
# Repositories, Security, the Shortcuts pages, Theme maker, User), and what only they
# read (Theme maker: tools/themekit.vala; Default apps: tools/mimeapps.vala
# and tools/userdirs.vala).
# mk/settings.mk builds them into bin/rice-settings as SETTINGS_PAGES2 (this file is
# read before it). settings2-test checks them
# (tests/settings2_test.vala: the pages, their Undo, saving, shortcuts, keys and words,
# with the helpers of tests/settings_lib.vala), built from everything
# rice-settings is (spelt out here: mk/settings.mk's lists come after this file), and
# the app drawer's list (desktop/menus.vala), which the Launcher page has to agree with.
SETTINGS_PAGES2 = settings/pages/displays.vala settings/pages/input_devices.vala settings/pages/mice.vala \
                  settings/pages/launcher.vala settings/pages/network.vala settings/pages/repos.vala \
                  settings/pages/security.vala settings/pages/shortcuts.vala settings/pages/thememaker.vala \
                  settings/pages/user.vala tools/themekit.vala \
                  settings/pages/default_apps.vala tools/mimeapps.vala tools/userdirs.vala

SETTINGS2_FIRST = settings/core.vala settings/ui.vala settings/window.vala \
                  settings/pages/a11y.vala settings/pages/about.vala settings/pages/appearance.vala \
                  settings/pages/bar.vala settings/pages/graphics.vala settings/pages/health_check.vala \
                  settings/pages/home_cleanup.vala settings/pages/power.vala settings/pages/printing.vala \
                  settings/pages/sound.vala settings/pages/weather.vala
SETTINGS2_DEPS  = desktop/drawers.vala $(filter-out desktop/panel.vala,$(wildcard desktop/*panel.vala)) \
                  desktop/audio.vala desktop/battery.vala desktop/bluetooth.vala desktop/brightness.vala \
                  desktop/idle.vala desktop/media.vala desktop/nightlight.vala \
                  desktop/updates.vala desktop/vault.vala tools/aurweb.vala desktop/wifi.vala desktop/health.vala desktop/gpu.vala desktop/weather.vala \
                  desktop/monitors.vala desktop/profiles.vala desktop/applist.vala \
                  tools/sysinfo.vala tools/source.vala tools/checkup.vala tools/cleanup.vala tools/trash.vala
SETTINGS2_MENUS = desktop/menu.vala desktop/menus.vala tools/launch.vala
SETTINGS2_ALL   = $(sort $(DESKTOP_KIT) $(TOOLS_BASE) tools/toml.vala tools/shortcuts.vala $(SETTINGS2_FIRST) \
                  $(SETTINGS_PAGES2) $(SETTINGS2_DEPS) $(SETTINGS2_MENUS))

$(eval $(call checks,settings2-test,tests/settings2_test.vala tests/settings_lib.vala tests/icc_lib.vala $(SETTINGS2_ALL),$(GTK)))
