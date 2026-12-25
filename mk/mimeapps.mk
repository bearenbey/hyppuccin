# Settings → Default apps' core: tools/mimeapps.vala, which app opens each kind of file
# and link (the freedesktop defaults in ~/.config/mimeapps.list, through GIO). mimeapps-test
# checks it in a world of its own (HOME, the XDG folders and stand-in apps in a folder
# under TMPDIR): never your mimeapps.list.
$(eval $(call checks,mimeapps-test,tests/mimeapps_test.vala tools/mimeapps.vala,$(GLIB)))
