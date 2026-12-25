# The theme tools: make-themes writes the themes/*.toml that come from published palettes
# (themekit's maths), and wallpaper draws the hyppuccin wallpapers as SVG for rsvg-convert,
# with random numbers that never change (tools/pyrandom.vala), so each picture comes out as
# it always has. themetools-test checks both against what they've always written, and
# their --help and unknown options, and what goes wrong.
THEMETOOLS_BASE = $(DESKTOP_BASE) tools/themekit.vala
$(eval $(call program,make-themes,tools/make-themes.vala $(THEMETOOLS_BASE),$(GLIB)))
$(eval $(call program,wallpaper,tools/wallpaper.vala tools/pyrandom.vala tools/leadfile.vala tools/shortcuts.vala $(THEMETOOLS_BASE),$(GLIB)))
$(eval $(call checks,themetools-test,tests/themetools_test.vala tools/pyrandom.vala $(THEMETOOLS_BASE),$(GLIB)))
