# rice, the theme tool: rice.vala (its themes, context and drawing, reloads, the settings
# outside the project, the commands and rice check) and the templates' language
# (tools/template.vala, Jinja2's as far as the *.tmpl files go). rice-test checks the
# language and the drawing (tests/rice_test.vala); ricecmd-test the rest of rice
# (tests/ricecmd_test.vala).
RICE_BASE = rice.vala tools/template.vala tools/toml.vala tools/leadfile.vala tools/shortcuts.vala $(DESKTOP_BASE)
$(eval $(call program,rice,$(RICE_BASE),$(GLIB) -D RICE_MAIN))
$(eval $(call checks,rice-test,tests/rice_test.vala $(RICE_BASE),$(GLIB)))
$(eval $(call checks,ricecmd-test,tests/ricecmd_test.vala $(RICE_BASE),$(GLIB)))
