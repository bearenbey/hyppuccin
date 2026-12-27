# Browser, bin/browser (browser/): a site in a window of the kit, read and drawn by WebKit
# (install.sh's BROWSER). browser-test checks it: what's typed and where it goes, the names
# downloads get, uBlock Origin's lists as WebKit's rules (ublock-origin), and the window itself, out of sight, on pages it serves itself.
BROWSER      = browser/address.vala browser/rules.vala browser/filters.vala browser/blocker.vala browser/saved.vala \
               browser/panels.vala browser/listpage.vala browser/dark.vala browser/loading.vala browser/browser.vala \
               tools/userdirs.vala tools/leadfile.vala tools/shortcuts.vala
BROWSER_LIBS = $(GTK) --pkg webkitgtk-6.0
# Only where WebKit is: an update builds before install.sh has brought it
ifeq ($(shell pkg-config --exists webkitgtk-6.0 && echo yes),yes)
$(eval $(call program,browser,$(sort $(BROWSER) $(DESKTOP_KIT)),$(BROWSER_LIBS) -D BROWSER_MAIN))
$(eval $(call checks,browser-test,$(sort tests/browser_test.vala $(BROWSER) $(DESKTOP_KIT) $(TESTS_LIB)),$(BROWSER_LIBS)))
endif
