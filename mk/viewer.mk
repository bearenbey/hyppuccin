# The viewer, bin/viewer (viewer/): a picture or a PDF in a window of the kit. Pictures
# come through glycin, PDFs through poppler-glib (install.sh's VIEWER). viewer-test
# checks it: the folder's order, the fit and the zoom, reading each kind and what's
# said when one can't be read, the arguments, and the window itself, out of sight.
VIEWER      = viewer/pictures.vala viewer/load.vala viewer/view.vala viewer/canvas.vala viewer/viewer.vala
VIEWER_LIBS = $(GTK) --pkg poppler-glib --pkg glycin-2 --pkg cairo
$(eval $(call program,viewer,$(sort $(VIEWER) $(DESKTOP_KIT)),$(VIEWER_LIBS) -D VIEWER_MAIN))
$(eval $(call checks,viewer-test,$(sort tests/viewer_test.vala $(VIEWER) $(DESKTOP_KIT) $(TESTS_LIB)),$(VIEWER_LIBS)))
