# ./test: the runner (tests/runner.vala → build/tests/runner, which tests/test.sh runs
# once make is done) and quick-test (tests/quick_test.vala: ./test quick's install.sh,
# Pop-up quiet, Fixed bugs and Design rules). Both build tests/lib.vala (groups of
# checks, scratch copies and program runs) and rice's drawing (rice.vala, its main left
# out), which draws a scratch copy's generated files.
TESTS_LIB = $(sort tests/lib.vala rice.vala tools/template.vala $(TOOLS_BASE) tools/toml.vala tools/shortcuts.vala)
$(eval $(call checks,runner,tests/runner.vala $(TESTS_LIB),$(GLIB)))
$(eval $(call checks,quick-test,tests/quick_test.vala tools/mimeapps.vala $(TESTS_LIB),$(GLIB)))
