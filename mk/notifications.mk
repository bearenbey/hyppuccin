# The notifications: bin/notifications owns org.freedesktop.Notifications and shows them
# (notice: one notification, store: what's kept, popups: on screen, centre: the
# notification centre). The bar's bell (notif) and updates' ago
# come with it. notifications-test checks them, on a session bus of its own.
NOTIFICATIONS_FILES = desktop/notice.vala desktop/store.vala desktop/popups.vala desktop/centre.vala \
                      desktop/notifications.vala desktop/notif.vala desktop/updates.vala tools/aurweb.vala
NOTIFICATIONS_BASE  = $(sort $(DESKTOP_KIT) tools/toml.vala)

$(eval $(call program,notifications,$(NOTIFICATIONS_FILES) $(NOTIFICATIONS_BASE),$(GTK) -D NOTIFICATIONS_MAIN))
$(eval $(call checks,notifications-test,tests/notifications_test.vala $(NOTIFICATIONS_FILES) $(NOTIFICATIONS_BASE),$(GTK)))
