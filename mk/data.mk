# The desktop's data, first half: what the bar's items and the drawers read (battery,
# Bluetooth, brightness, keep-awake, media, night light, notifications, updates, the
# network, the app list, the screens). No GTK. Each is also a program of its own
# (bin/brightness up, bin/updates check …); applist is only read by others. A
# program's main is in its own file, behind <STEM>_MAIN, so the bar and the drawers
# can build in every module beside their own.
DATA_BASE  = $(DESKTOP_BASE) tools/toml.vala
DATA_FILES = desktop/battery.vala desktop/bluetooth.vala desktop/brightness.vala desktop/idle.vala \
             desktop/media.vala desktop/nightlight.vala desktop/notif.vala desktop/updates.vala tools/aurweb.vala \
             desktop/wifi.vala desktop/applist.vala desktop/monitors.vala desktop/profiles.vala

$(eval $(call program,battery,desktop/battery.vala $(DATA_BASE),$(GLIB) -D BATTERY_MAIN))
$(eval $(call program,bluetooth,desktop/bluetooth.vala $(DATA_BASE),$(GLIB) -D BLUETOOTH_MAIN))
$(eval $(call program,brightness,desktop/brightness.vala $(DATA_BASE),$(GLIB) -D BRIGHTNESS_MAIN))
$(eval $(call program,idle,desktop/idle.vala $(DATA_BASE),$(GLIB) -D IDLE_MAIN))
$(eval $(call program,media,desktop/media.vala $(DATA_BASE),$(GLIB) -D MEDIA_MAIN))
$(eval $(call program,nightlight,desktop/nightlight.vala $(DATA_BASE),$(GLIB) -D NIGHTLIGHT_MAIN))
$(eval $(call program,notif,desktop/notif.vala $(DATA_BASE),$(GLIB) -D NOTIF_MAIN))
$(eval $(call program,updates,desktop/updates.vala tools/aurweb.vala $(DATA_BASE),$(GLIB) -D UPDATES_MAIN))
$(eval $(call program,wifi,desktop/wifi.vala $(DATA_BASE),$(GLIB) -D WIFI_MAIN))
$(eval $(call program,monitors,desktop/monitors.vala desktop/profiles.vala $(DATA_BASE),$(GLIB) -D MONITORS_MAIN))
$(eval $(call program,vault,desktop/vault.vala $(DATA_BASE),$(GLIB) -D VAULT_MAIN))
$(eval $(call checks,vault-test,tests/vault_test.vala desktop/vault.vala $(DATA_BASE),$(GLIB)))
$(eval $(call checks,data-test,tests/data_test.vala tests/icc_lib.vala $(DATA_BASE) $(DATA_FILES),$(GLIB)))
