# hyppuccin's programs, in Vala. `make` builds what changed: the programs into bin/, the
# C that valac writes into build/. `make test` builds the tests' programs too (build/tests/),
# and `make clean` removes both folders. Nothing here is drawn by rice: a theme or a
# setting is read as the programs run, so `rice apply` never builds.
#
# Each part of hyppuccin lists its programs in mk/<part>.mk with the two calls below.

VALAC  = valac
VFLAGS = -X -O2 -X -w   # -w: warnings in the C valac writes aren't ours to fix; Vala's still show

# Libraries. gtk4-layer-shell comes first: it must load before libwayland-client.
GLIB = --pkg gio-2.0 --pkg gio-unix-2.0 --pkg json-glib-1.0 --pkg posix -X -lm
GTK  = --pkg gtk4-layer-shell-0 --pkg gtk4 $(GLIB)

# What many programs share (one namespace per file, named after it). A file named twice
# in a program's sources is built once.
DESKTOP_BASE = desktop/common.vala desktop/theme.vala tools/toml.vala
DESKTOP_KIT  = $(DESKTOP_BASE) desktop/kit.vala desktop/panel.vala
TOOLS_BASE   = $(DESKTOP_BASE) tools/term.vala tools/leadfile.vala tools/shortcuts.vala
TESTS_LIB    = $(sort tests/lib.vala rice.vala tools/template.vala $(TOOLS_BASE) tools/toml.vala tools/shortcuts.vala)
TUI          = $(DESKTOP_BASE) tools/tui.vala   # the kit in terminal cells (Notes, Files, Music, Videos, Logs)

PROGRAMS :=
TESTS    :=

# `make` on its own builds the programs, not the first rule mk/*.mk happens to hold
.DEFAULT_GOAL := all

# $(call program,NAME,SOURCES,LIBRARIES) → bin/NAME, built again when its sources, this
# file or a mk/*.mk change (one can take its list of sources from another)
define program
PROGRAMS += bin/$(1)
bin/$(1): $(sort $(2)) Makefile $$(wildcard mk/*.mk)
	@mkdir -p bin build/$(1)
	@echo "  valac  bin/$(1)"
	@$$(VALAC) $$(VFLAGS) $(3) -d build/$(1) -o "$$(CURDIR)/bin/$(1)" $(sort $(2))
endef

# $(call checks,NAME,SOURCES,LIBRARIES) → build/tests/NAME: a program that prints one
# line per check, "PASS name" or "FAIL name<TAB>detail" (tests/runner.vala reads them)
define checks
TESTS += build/tests/$(1)
build/tests/$(1): $(sort $(2)) Makefile $$(wildcard mk/*.mk)
	@mkdir -p build/tests/$(1).c
	@echo "  valac  build/tests/$(1)"
	@$$(VALAC) $$(VFLAGS) $(3) -d build/tests/$(1).c -o "$$(CURDIR)/build/tests/$(1)" $(sort $(2))
endef

include $(sort $(wildcard mk/*.mk))

all: $(PROGRAMS)

test: $(PROGRAMS) $(TESTS)

clean:
	rm -rf bin build

.PHONY: all test clean
