# Settings (settings/): bin/rice-settings, the app, from core (paths, rice.toml,
# commands, saving), ui (its pieces and stylesheet), window (pages, tabs, the window) and
# the pages: settings/pages/*.vala, one namespace each (PageStem: window.vala says how).
# The first half's pages are listed here; mk/settings-pages.mk lists the rest as
# SETTINGS_PAGES2 (it's read before this file). Some pages show a drawer's view or read a
# drawer's state (Sound: Audiopanel.get), so the drawers (desktop/drawers.vala, every
# desktop/*panel.vala) and what they read come along. settings-test checks the first
# half's pages, the window, Undo, saving and the words (tests/settings_test.vala, with
# tests/settings_lib.vala: the helpers any Settings check can share).
SETTINGS_CORE    = settings/core.vala settings/ui.vala settings/window.vala
SETTINGS_PAGES1  = settings/pages/a11y.vala settings/pages/about.vala settings/pages/appearance.vala \
                   settings/pages/bar.vala settings/pages/graphics.vala settings/pages/health_check.vala \
                   settings/pages/home_cleanup.vala settings/pages/power.vala settings/pages/printing.vala \
                   settings/pages/sound.vala settings/pages/weather.vala
SETTINGS_DRAWERS = desktop/drawers.vala $(filter-out desktop/panel.vala,$(wildcard desktop/*panel.vala))
SETTINGS_DATA    = desktop/audio.vala desktop/battery.vala desktop/bluetooth.vala desktop/brightness.vala \
                   desktop/idle.vala desktop/media.vala desktop/nightlight.vala \
                   desktop/updates.vala desktop/vault.vala tools/aurweb.vala desktop/wifi.vala desktop/health.vala desktop/gpu.vala desktop/weather.vala \
                   desktop/monitors.vala desktop/profiles.vala desktop/applist.vala
SETTINGS_TOOLS   = tools/sysinfo.vala tools/source.vala tools/checkup.vala tools/cleanup.vala tools/trash.vala
SETTINGS_ALL     = $(sort $(DESKTOP_KIT) $(TOOLS_BASE) tools/toml.vala tools/shortcuts.vala $(SETTINGS_CORE) \
                   $(SETTINGS_PAGES1) $(SETTINGS_PAGES2) $(SETTINGS_DRAWERS) $(SETTINGS_DATA) $(SETTINGS_TOOLS))

$(eval $(call program,rice-settings,settings/rice-settings.vala $(SETTINGS_ALL),$(GTK) -D RICE_SETTINGS_MAIN))
$(eval $(call checks,settings-test,tests/settings_test.vala tests/settings_lib.vala $(SETTINGS_ALL),$(GTK)))
