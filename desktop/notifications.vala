/* bin/notifications shows what apps have to tell, on screen for a moment
 * (popups.vala), then in the notification centre (centre.vala) until it's dismissed.
 * Apps reach it on the session bus as org.freedesktop.Notifications, and the bar's bell
 * and focus mode at /org/hyppuccin/Notifications there. systemd runs it
 * (hyppuccin-notifications.service), from login on, or when the first app has
 * something to say. DOC below says how to run it. */
namespace Notifications {
    public const string DOC = """notifications shows what apps have to tell, on screen and in the notification centre.

  notifications                      run it (one at a time: a second one stops at once)
  notifications show                 open the notification centre, or close it if it's open
  notifications hide                 close it
  notifications dnd on|off|toggle    do not disturb: they go straight to the centre, but
                                     for critical ones. It's remembered
  notifications quiet on|off         the same while focus mode is on, until the next login
  notifications reload               start it again from what's on disk (rice apply), with
                                     its notifications
  notifications --help               this text

Each one shows on screen for a moment, then waits in the centre until it's dismissed.
Apps reach it on the session bus as org.freedesktop.Notifications, and the bar's bell
and focus mode at /org/hyppuccin/Notifications there. systemd runs it
(hyppuccin-notifications.service), from login on, or when the first app has something
to say.""";

    public const string BUS = "org.freedesktop.Notifications";
    public const string PATH = "/org/freedesktop/Notifications";
    public const string OWN = "org.hyppuccin.Notifications";
    public const string OWN_PATH = "/org/hyppuccin/Notifications";

    // The interfaces, as notifications offers them: only the tests read these, and hold
    // Spec and Ours below to them
    public const string SPEC = """<node><interface name="org.freedesktop.Notifications">
  <method name="Notify">
    <arg name="app_name" type="s" direction="in"/><arg name="replaces_id" type="u" direction="in"/>
    <arg name="app_icon" type="s" direction="in"/><arg name="summary" type="s" direction="in"/>
    <arg name="body" type="s" direction="in"/><arg name="actions" type="as" direction="in"/>
    <arg name="hints" type="a{sv}" direction="in"/><arg name="expire_timeout" type="i" direction="in"/>
    <arg name="id" type="u" direction="out"/>
  </method>
  <method name="CloseNotification"><arg name="id" type="u" direction="in"/></method>
  <method name="GetCapabilities"><arg name="capabilities" type="as" direction="out"/></method>
  <method name="GetServerInformation">
    <arg name="name" type="s" direction="out"/><arg name="vendor" type="s" direction="out"/>
    <arg name="version" type="s" direction="out"/><arg name="spec_version" type="s" direction="out"/>
  </method>
  <signal name="NotificationClosed"><arg name="id" type="u"/><arg name="reason" type="u"/></signal>
  <signal name="ActionInvoked"><arg name="id" type="u"/><arg name="action_key" type="s"/></signal>
  <signal name="ActivationToken"><arg name="id" type="u"/><arg name="activation_token" type="s"/></signal>
</interface></node>""";
    public const string OURS = """<node><interface name="org.hyppuccin.Notifications">
  <method name="Show"/><method name="Hide"/><method name="Reload"/>
  <method name="Dnd"><arg name="state" type="s" direction="in"/></method>
  <method name="Quiet"><arg name="state" type="s" direction="in"/></method>
  <method name="State"><arg name="count" type="u" direction="out"/><arg name="dnd" type="b" direction="out"/></method>
  <signal name="Changed"><arg name="count" type="u"/><arg name="dnd" type="b"/></signal>
</interface></node>""";
    public const string[] CAPABILITIES = {"actions", "body", "body-hyperlinks", "body-images", "body-markup",
                                          "icon-static", "persistence", "private-synchronous", "synchronous",
                                          "x-canonical-private-synchronous"};

    public string VERSION () {
        return Path.build_filename (Common.root (), "VERSION");
    }

    /* The words dnd and quiet take; null for the others. */
    public string[]? WORDS (string what) {
        if (what == "dnd")
            return {"on", "off", "toggle"};
        if (what == "quiet")
            return {"on", "off"};
        return null;
    }

    [DBus (name = "org.hyppuccin.Notifications.Error")]
    public errordomain BusError {
        UNKNOWN
    }

    public delegate void Exec (string path, string[] args);
    public delegate void Started (Service it);

    // The tests' seams: reload's exec (noted only), and what runs once it has the name
    // and has read the ones from before
    public Exec? start_again = null;
    public Started? loaded = null;

    string exe;        // this program, from where it was started (after `make`, /proc/self/exe is the old file)
    string[] args;

    /* org.freedesktop.Notifications, as the specification (1.3) has it. Its signals are
     * here for the bus to list; Service.tell says them. */
    [DBus (name = "org.freedesktop.Notifications")]
    public class Spec : Object {
        unowned Service it;

        public Spec (Service it) {
            this.it = it;
        }

        [DBus (name = "Notify")]
        public void take (string app_name, uint replaces_id, string app_icon, string summary, string body,
                          string[] actions, [DBus (signature = "a{sv}")] Variant hints, int expire_timeout,
                          out uint id) throws Error {
            var params = new Variant.tuple ({new Variant.string (app_name), new Variant.uint32 (replaces_id),
                                             new Variant.string (app_icon), new Variant.string (summary),
                                             new Variant.string (body), new Variant.strv (actions), hints,
                                             new Variant.int32 (expire_timeout)});
            uint replaces;
            var n = Notice.read (params, out replaces);
            id = it.store.notify (n, replaces);
        }

        public void close_notification (uint id) throws Error {
            it.store.close (id, Store.CLOSED);
        }

        public void get_capabilities (out string[] capabilities) throws Error {
            capabilities = CAPABILITIES;
        }

        public void get_server_information (out string name, out string vendor, out string version,
                                            out string spec_version) throws Error {
            name = "hyppuccin";
            vendor = "hyppuccin";
            version = Common.read (VERSION ()) ?? "";
            spec_version = "1.3";
        }

        public signal void notification_closed (uint id, uint reason);
        public signal void action_invoked (uint id, string action_key);
        public signal void activation_token (uint id, string activation_token);
    }

    /* org.hyppuccin.Notifications: the bar's bell, focus mode, and this program's own
     * commands. */
    [DBus (name = "org.hyppuccin.Notifications")]
    public class Ours : Object {
        unowned Service it;

        public Ours (Service it) {
            this.it = it;
        }

        public void show () throws Error {
            // one drawer at a time: the bar's closes, in its own process
            var conn = it.conn;
            conn.call.begin ("org.hyppuccin.Desktop", "/org/hyppuccin/Desktop", "org.hyppuccin.Desktop", "Hide",
                             new Variant ("(s)", "drawer"), null, DBusCallFlags.NO_AUTO_START, 2000, null, (o, res) => {
                try {
                    conn.call.end (res);
                } catch (Error e) {
                }
            });
            it.store.toggle ();
        }

        public void hide () throws Error {
            it.store.centre.close ();
        }

        public void reload () throws Error {
            Idle.add (() => {   // once the answer is on its way
                it.reload ();
                return Source.REMOVE;
            });
        }

        public void dnd (string state) throws Error {
            if (!(state in WORDS ("dnd")))
                throw new BusError.UNKNOWN ("%s isn't on or off.", state);
            it.store.set_dnd (state == "toggle" ? !it.store.dnd : state == "on");
        }

        public void quiet (string state) throws Error {
            if (!(state in WORDS ("quiet")))
                throw new BusError.UNKNOWN ("%s isn't on or off.", state);
            it.store.set_quiet (state == "on");
        }

        public void state (out uint count, out bool dnd) throws Error {
            var now = it.store.state ();
            count = now.get_child_value (0).get_uint32 ();
            dnd = now.get_child_value (1).get_boolean ();
        }

        public signal void changed (uint count, bool dnd);
    }

    /* The running program (serve ()'s state): its store, its bus. */
    public class Service : Object {
        public Gtk.Application app;
        public Store.Store? store = null;
        public DBusConnection? conn = null;
        public bool bus = false;   // whether it has the name
        public string? why = null;

        public Service (Gtk.Application app) {
            this.app = app;
        }

        /* Say a signal on the bus: Changed is ours, the rest the specification's. */
        public void tell (string signal, Variant values) {
            if (conn == null)
                return;
            var ours = signal == "Changed";
            try {
                conn.emit_signal (null, ours ? OWN_PATH : PATH, ours ? OWN : BUS, signal, values);
            } catch (Error e) {
                printerr ("notifications: couldn't say %s: %s\n", signal, e.message);
            }
        }

        public void activate () {
            var style = new Gtk.CssProvider ();
            style.load_from_string (Kit.base_css () + Kit.notice_css ());
            var display = Gdk.Display.get_default ();
            Kit.add_provider_for_display (display, style, Gtk.STYLE_PROVIDER_PRIORITY_USER);
            store = new Store.Store (tell);
            store.popups = new Popups.Popups (app, store);
            store.centre = new Centre.Centre (app, store);
            Idle.add (() => {   // the icon theme, read before the first one comes
                Gtk.IconTheme.get_for_display (display).has_icon ("dialog-information");
                return Source.REMOVE;
            });
            Bus.own_name (BusType.SESSION, BUS, BusNameOwnerFlags.DO_NOT_QUEUE, offer, (c, name) => named (),
                          (c, name) => lost (c));
        }

        void offer (DBusConnection c, string name) {
            conn = c;
            try {
                c.register_object (PATH, new Spec (this));
                c.register_object (OWN_PATH, new Ours (this));
            } catch (IOError e) {
                printerr ("notifications: %s\n", e.message);
            }
        }

        void named () {
            bus = true;
            store.load ();
            store.changed ();   // the bar's bell hears that it's here
            if (loaded != null)
                loaded (this);
        }

        void lost (DBusConnection? c) {
            if (!bus)
                why = c != null ? "another program shows the notifications already." : "it couldn't reach the session bus.";
            app.quit ();   // or another program took the name: that one shows them now
        }

        /* Start again from what's on disk (rice apply), with the notifications. */
        public void reload () {
            try {
                conn.flush_sync ();   // the answer leaves before this process is replaced
            } catch (Error e) {
            }
            store.centre.close ();
            store.save (true);
            Common.log_line ("starting again");
            if (start_again != null)
                start_again (exe, args);
            else
                Posix.execv (exe, args);
        }
    }

    /* Run it, until SIGTERM or until another program has the name. → its exit status. */
    public int serve () {
        try {
            exe = FileUtils.read_link ("/proc/self/exe");
        } catch (FileError e) {
            exe = Common.argv ()[0];
        }
        args = Common.argv ();
        Common.keep_log ("notifications");
        if (Kit.test_windows ())
            Environment.set_prgname ("rice-test");
        Panel.drawer = true;   // its switch skips the on/off marks (Panel.switch)
        var app = new Gtk.Application (null, ApplicationFlags.DEFAULT_FLAGS);   // no id: the bus name is what keeps it to one
        app.hold ();
        var it = new Service (app);
        app.activate.connect (it.activate);
        Panel.quit_on_term (app);
        app.run (null);
        if (it.bus)
            it.store.save ();
        if (it.why != null) {
            printerr ("notifications: %s\n", it.why);
            Common.log_line ("exit");
            return 1;
        }
        Common.log_line ("exit");
        return 0;
    }

#if NOTIFICATIONS_MAIN
    int main (string[] argv) {
        var given = argv[1:argv.length];
        if (given.length == 1 && (given[0] == "-h" || given[0] == "--help")) {
            print ("%s\n", DOC.strip ());
            return 0;
        }
        if (given.length == 0)
            return serve ();
        var words = WORDS (given[0]);
        if (!(given[0] in new string[] {"show", "hide", "reload"}) && words == null
            || given.length != (words != null ? 2 : 1) || words != null && !(given[1] in words))
            Common.refuse ("it doesn't take %s.".printf (string.joinv (" ", (string?[]) given)));
        var method = Common.upper (given[0].substring (0, 1)) + given[0].substring (1);
        if (!Common.bus_call (BUS, OWN_PATH, "%s.%s".printf (OWN, method), given[1:given.length])) {
            printerr ("notifications: it isn't running. Start it (systemctl --user start hyppuccin-notifications), "
                      + "then try again.\n");
            return 1;
        }
        return 0;
    }
#endif
}
