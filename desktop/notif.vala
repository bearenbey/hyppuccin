/* The bar's notifications item: bard follows it, and `notif`
 * prints it once.
 *
 * notifications says on the session bus how many are waiting and whether do not
 * disturb is on, each time that changes, so the bell follows at once. Like every status
 * item it has no tooltip: the text slides out on hover, and a click opens the
 * notification centre. */
namespace Notif {
    public const string DOC = """notif prints the bar's notifications item: the bell.

  notif           print it once, as the bar shows it: one JSON line
  notif --help    this text

notifications says on the session bus how many are waiting, and whether do not
disturb is on, each time that changes. So the bell follows at once, and a click on
it opens the notification centre.""";

    public const string BELL = "\xf3\xb0\x82\x9a";   // U+F009A
    public const string NEW = "\xf3\xb1\x85\xab";    // U+F116B
    public const string DND = "\xf3\xb0\x82\x9b";    // U+F009B
    public const string BUS = "org.freedesktop.Notifications";
    public const string PATH = "/org/hyppuccin/Notifications";
    public const string OURS = "org.hyppuccin.Notifications";

    /* {icon, text, class} for how many are waiting, and whether do not disturb is on. */
    public string[] view (uint count, bool dnd) {
        var state = (dnd ? "dnd-" : "") + (count > 0 ? "notification" : "none");
        if (dnd)
            return {DND, count > 0 ? @"$count new" : "Silenced", state};
        return count > 0 ? new string[] {NEW, @"$count new", state} : new string[] {BELL, "None", state};
    }

    /* view () as it is now, or null while notifications isn't running. */
    public string[]? asked (DBusConnection conn) {
        try {
            var r = conn.call_sync (BUS, PATH, OURS, "State", null, new VariantType ("(ub)"),
                                    DBusCallFlags.NO_AUTO_START, 2000, null);
            return view (r.get_child_value (0).get_uint32 (), r.get_child_value (1).get_boolean ());
        } catch (Error e) {
            return null;
        }
    }

    /* bard: show (view (...)) now, at every change, and when notifications starts
     * again. Its signals come to this thread, through a main loop of its own. */
    public void run (Common.Show show) throws Error {
        var context = new MainContext ();
        context.push_thread_default ();
        try {
            var conn = Bus.get_sync (BusType.SESSION);
            conn.signal_subscribe (BUS, OURS, "Changed", PATH, null, DBusSignalFlags.NONE,
                (c, sender, path, iface, name, state) => {
                    if (state.is_of_type (new VariantType ("(ub)")))
                        show (view (state.get_child_value (0).get_uint32 (), state.get_child_value (1).get_boolean ()));
                });
            Bus.watch_name_on_connection (conn, BUS, BusNameWatcherFlags.NONE, () => {
                var now = asked (conn);
                if (now != null)
                    show (now);
            }, null);
            new MainLoop (context).run ();   // for ever: it ends with the program
        } finally {
            context.pop_thread_default ();
        }
    }

#if NOTIF_MAIN
    int main (string[] args) {
        Common.command (args, DOC);
        string[]? now = null;
        try {
            now = asked (Bus.get_sync (BusType.SESSION));
        } catch (Error e) {
        }
        if (now == null) {
            printerr ("notif: notifications isn't running. Start it (systemctl --user start "
                      + "hyppuccin-notifications), then try again.\n");
            return 1;
        }
        Common.print_view (now);
        return 0;
    }
#endif
}
