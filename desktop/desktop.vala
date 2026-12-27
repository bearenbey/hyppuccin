/* desktop runs hyppuccin's own desktop pieces, and is the keys' way to them. The
 * pieces live in one process, desktop-shell, which Hyprland starts at login through
 * this; other programs reach it on the session bus, as org.hyppuccin.Desktop. This
 * half loads no GTK, so a held volume key stays quick. */

const string HELP = """desktop runs hyppuccin's own desktop pieces: the bar, its drawers, the
volume pop-up, the menus and the screenshots. Other programs reach it on the session
bus, as org.hyppuccin.Desktop.

  desktop                 run it (one at a time: a second one stops at once)
  desktop show volume     show the volume pop-up (the volume keys, after wpctl)
  desktop show mic        show the microphone's (the mic mute key)
  desktop show MENU       open a menu, or close it if it's open: apps, power,
                          logout, windows, wallpapers, clipboard, emoji, calculator
  desktop show DRAWER     open a drawer, or close it if it's open: audio, battery,
                          bright, bt, clock, health, idle, media, net, night,
                          updates, vault, weather
  desktop screenshot region   drag over a region: it's saved as a PNG in
                              Pictures/Screenshots, and copied (Esc: no picture)
  desktop screenshot window   click a window: the same
  desktop screenshot screen   the screen in use: the same
  desktop hide bar        hide the bar and give its room to the windows (focus mode)
  desktop show bar        bring it back
  desktop hide drawer     close the open drawer, if there is one
  desktop reload          start it again from what's on disk (rice apply)""";

/* Call the running desktop. → null if it answered, else why not: "" when it isn't
 * running, its own words when it is but couldn't. */
string? call (string method, string? what) {
    try {
        var conn = Bus.get_sync (BusType.SESSION);
        conn.call_sync (Names.BUS, Names.OBJECT, Names.BUS, method, what == null ? null : new Variant ("(s)", what),
                        null, DBusCallFlags.NONE, 2000);
        return null;
    } catch (DBusError.SERVICE_UNKNOWN e) {
        return "";
    } catch (DBusError.NAME_HAS_NO_OWNER e) {
        return "";
    } catch (Error e) {
        DBusError.strip_remote_error (e);
        return e.message;
    }
}

/* Done, or the reason it wasn't: `not_running` when nothing answered. */
int answer (string? why, string not_running) {
    if (why == null)
        return 0;
    return fail (why == "" ? not_running : why);
}

int fail (string why) {
    printerr ("desktop: %s\n", why);
    return 1;
}

int main (string[] argv) {
    var args = argv[1:argv.length];
    if (args.length == 0) {   // the resident half, next to this program
        try {
            var here = Path.get_dirname (FileUtils.read_link ("/proc/self/exe"));
            Posix.execv (Path.build_filename (here, "desktop-shell"), {"desktop-shell"});
        } catch (FileError e) {
        }
        return fail ("desktop-shell didn't start. Run make in the project folder, then log in again.");
    }
    var cmd = string.joinv (" ", args);
    if (cmd == "-h" || cmd == "--help") {
        print ("%s\n", HELP);
        return 0;
    }
    if (args.length == 2 && args[0] == "show" && Names.shows (args[1]))
        return answer (call ("Show", args[1]), "it isn't running, so nothing showed.");
    if (args.length == 2 && (args[0] == "show" || args[0] == "hide") && args[1] == "bar")
        return answer (call (args[0] == "show" ? "Show" : "Hide", "bar"),
                       "it isn't running, so there's no bar to %s.".printf (args[0]));
    if (args.length == 2 && args[0] == "screenshot" && args[1] in Names.SCREENSHOTS)
        return answer (call ("Screenshot", args[1]), "it isn't running, so there's no screenshot.");
    if (cmd == "hide drawer")
        return answer (call ("Hide", "drawer"), "it isn't running, so there's no drawer to close.");
    if (cmd == "reload")
        return answer (call ("Reload", null), "it isn't running, so there's nothing to reload.");
    printerr ("desktop: unknown option %s. See desktop --help.\n", cmd);
    return 2;
}
