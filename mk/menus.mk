# The menus: desktop/menu.vala is the piece every menu is made of (a search field, rows
# or tiles, its keys, a Source that says what it lists and what a pick does), and
# desktop/menus.vala the menus the desktop shows (the app drawer, the power menu, the
# window switcher, the wallpaper picker, the clipboard, emoji and the calculator). The app
# drawer starts apps with tools/launch.vala, as Super + E and Files do.
# desktop-shell builds MENUS_FILES in; menus-test checks them (tests/menus_test.vala:
# the menus, the app drawer's list and tools, and the menus' Design rules).
MENUS_FILES = desktop/applist.vala desktop/menu.vala desktop/menus.vala tools/launch.vala
$(eval $(call checks,menus-test,$(sort tests/menus_test.vala $(DESKTOP_KIT) tools/toml.vala tools/shortcuts.vala desktop/names.vala $(MENUS_FILES)),$(GTK)))
