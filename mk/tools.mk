# The command-line tools' foundation: TOML (tools/toml.vala), safe rice.toml edits
# (tools/leadfile.vala, which takes every shortcut's default from tools/shortcuts.vala)
# and the terminal's look (tools/term.vala) are TOOLS_BASE, with DESKTOP_BASE: Term and
# the others find the project folder with Common.root (). Where hyppuccin comes from
# (tools/source.vala) and the theme maths (tools/themekit.vala) are TOOLS_KIT.
# tools-test checks them all.
TOOLS_KIT  = tools/source.vala tools/themekit.vala
$(eval $(call checks,tools-test,$(sort tests/tools_test.vala $(TOOLS_BASE) $(TOOLS_KIT)),$(GLIB)))
