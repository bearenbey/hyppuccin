# The desktop: desktop-shell runs it (the bar, its drawers, the menus, the volume pop-up and
# the screenshots, in one process: desktop/shell.vala), and desktop is the light command the keys and
# scripts call (desktop --help). shell.mk comes after the parts' own mk files (bar.mk,
# drawers.mk, menus.mk), whose lists it builds in.
DESKTOP_SHELL = $(DESKTOP_KIT) desktop/names.vala desktop/osd.vala desktop/screenshot.vala \
                $(MENUS_FILES) $(BAR_SOURCES) $(DRAWERS_DATA) $(DRAWERS_FILES)
$(eval $(call program,desktop-shell,desktop/shell.vala $(DESKTOP_SHELL),$(GTK)))
$(eval $(call program,desktop,desktop/desktop.vala desktop/names.vala,--pkg gio-2.0 --pkg posix))
$(eval $(call checks,desktop-test,tests/desktop_test.vala $(DESKTOP_BASE) desktop/kit.vala desktop/names.vala desktop/osd.vala desktop/screenshot.vala desktop/audio.vala,$(GTK)))
