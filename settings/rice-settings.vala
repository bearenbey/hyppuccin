/* rice-settings: the desktop's settings app (the bar's button next to the tray).
 *
 *   rice-settings [PAGE]    open (or raise) it on PAGE, or on a tab's first page. Pages:
 *                           appearance thememaker bar launcher weather defaults input
 *                           shortcuts kitty tmux nvim a11y displays graphics nightlight sound
 *                           wifi bluetooth power security repos cleanup health printing user
 *                           about
 *                           Tabs that aren't also a page: desktop network system
 *                           An unknown PAGE prints the usage to stderr and exits 2.
 *   rice-settings --help    the usage, with the pages and tabs there are (window.vala)
 *
 * Most pages edit rice.toml (comments and layout kept) and run `rice apply` a moment
 * after the last change, exactly like editing the file by hand. Displays, Power, Night
 * light, Sound, Wi-Fi and Bluetooth change the live system; their pages reuse the bar
 * drawers' views and state readers (desktop/), and monitor picks are saved by
 * desktop/monitors.vala.
 *
 * This file starts the app; the rest is next to it: core.vala (paths, commands, saving),
 * ui.vala (widgets and stylesheet), window.vala (pages, tabs, the window), pages/. */
namespace RiceSettings {
    /* Started from Hyprland, this app inherits the login console (/dev/tty1) as stdin. A
     * command it runs that touches that terminal gets the whole process group stopped
     * (SIGTTOU/SIGTTIN), which freezes the window. Nothing here reads stdin, so swap a
     * console stdin for /dev/null; a terminal emulator's /dev/pts stays (for debugging). */
    void detach_console () {
        if (!Posix.isatty (0))
            return;
        var name = Posix.ttyname (0);
        if (name != null && name.has_prefix ("/dev/pts/"))
            return;
        var fd = Posix.open ("/dev/null", Posix.O_RDONLY);
        if (fd < 0)
            return;
        Posix.dup2 (fd, 0);
        Posix.close (fd);
    }

    /* The ids as lines of at most 76 characters, two spaces in. */
    string listed (string[] ids) {
        var b = new StringBuilder ();
        var line = "";
        foreach (var id in ids) {
            var next = line == "" ? "  " + id : line + " " + id;
            if (line != "" && next.char_count () > 76) {
                b.append (line + "\n");
                next = "  " + id;
            }
            line = next;
        }
        b.append (line);
        return b.str;
    }

    /* How to run it, with the pages and tabs there are. */
    string usage () {
        string[] pages = {}, tabs = {};
        foreach (var p in Window.PAGES ())
            pages += p.id;
        foreach (var t in Window.TABS ())
            if (!Window.PAGE ().contains (t.id))
                tabs += t.id;
        return "usage: rice-settings [PAGE]\n\nOpens Settings (or brings it to the front) on PAGE:\n"
               + "%s\n\nor on a tab's first page:\n%s\n".printf (listed (pages), listed (tabs));
    }

#if RICE_SETTINGS_MAIN
    public int main (string[] args) {
        var given = args[1:args.length];
        if (given.length > 0 && (given[0] == "-h" || given[0] == "--help")) {
            print ("%s", usage ());
            return 0;
        }
        if (given.length > 0 && (given.length > 1 || (!Window.PAGE ().contains (given[0])
                                                        && !Window.TAB ().contains (given[0])))) {
            printerr ("rice-settings: no page called %s\n\n%s", Toml.py_repr (string.joinv (" ", given).make_valid ()), usage ());
            return 2;
        }
        Panel.toggle ();   // closes an open drawer: only once it's sure to open (--help and a mistake only print)
        detach_console ();
        Common.keep_log ("settings", string.joinv (" ", args[1:args.length]), true);   // Core.LOG
        Theme.load ();
        var app = new Gtk.Application ("rice.settings", ApplicationFlags.HANDLES_COMMAND_LINE);

        app.command_line.connect ((cmd) => {
            var argv = cmd.get_arguments ();
            var page_args = argv.length > 1 ? argv[1:argv.length] : new string[] {};
            var win = (Window.Window?) app.get_active_window ();
            if (win == null) {
                var style = new Gtk.CssProvider ();
                style.load_from_string (Panel.BASE_CSS () + Ui.css ());
                Kit.add_provider_for_display (Gdk.Display.get_default (), style, Gtk.STYLE_PROVIDER_PRIORITY_USER);
                win = new Window.Window (app, style);
                win.show_page (page_args.length > 0 ? page_args[0] : "appearance");
            } else if (page_args.length > 0) {
                win.show_page (page_args[0]);
            }
            win.present ();
            return 0;
        });

        app.shutdown.connect (() => {   // every way out: Esc, close, signals
            Window.cleanup ();
            Common.log_line ("exit");
        });

        int[] sigs = {Posix.Signal.TERM, Posix.Signal.INT, Posix.Signal.HUP};
        string[] names = {"SIGTERM", "SIGINT", "SIGHUP"};
        for (var i = 0; i < sigs.length; i++) {
            var name = names[i];
            Unix.signal_add (sigs[i], () => {
                Common.log_line (name);   // who closed it shows in the log
                app.quit ();
                return GLib.Source.REMOVE;
            });
        }
        return app.run (args);
    }
#endif
}
