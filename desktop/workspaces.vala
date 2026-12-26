/* The bar's workspace buttons, which show and switch each
 * workspace's tiling layout.
 *
 *   workspaces           the buttons as they are now, once (bard follows Hyprland's
 *                        event socket: run ())
 *   workspaces click N   another workspace: go there. The active one: move it to the
 *                        next layout in rice.toml [tiling.colors] and save it.
 *   workspaces next      move the active workspace to its next layout
 *   workspaces special   show / hide the scratchpad (special:magic) */
namespace Workspaces {
    public const string DOC = """workspaces prints the bar's workspace buttons, which show and switch each workspace's layout.

  workspaces              print the buttons once, as the bar shows them: one JSON line
  workspaces click N      go to workspace N. On the active one: move it to the next
                          layout in rice.toml [tiling.colors], and keep that
  workspaces next         move the active workspace to its next layout
  workspaces special      show or hide the scratchpad (special:magic)
  workspaces --help       this text

A button's classes are its layout's name, and active, occupied or empty: the bar
colours it by its layout. Picks are kept as "<workspace> <layout>" lines in
$XDG_STATE_HOME/rice/workspace-layouts. hyprland.lua reads them into its workspace
rules, so they survive reloads and logins.""";

    public string STATE () {
        return Path.build_filename (Common.STATE_DIR (), "rice", "workspace-layouts");
    }

    public const int[] ALWAYS = {1, 2, 3, 4, 5};    // shown even when empty
    public const int[] ALL = {1, 2, 3, 4, 5, 6, 7, 8, 9, 10};
    public const string SPECIAL = "magic";
    public const string SPECIAL_ICON = "\xf3\xb0\xa0\xb1";   // U+F0831
    public const string[] EVENTS = {"workspace", "workspacev2", "focusedmon", "focusedmonv2", "createworkspace",
                                    "createworkspacev2", "destroyworkspace", "destroyworkspacev2", "moveworkspace",
                                    "moveworkspacev2", "openwindow", "closewindow", "movewindow", "movewindowv2",
                                    "activespecial", "activespecialv2", "configreloaded", "urgent"};

    /* A button as it is now: its text (empty: hidden), its classes (none: hidden), and
     * its tooltip. */
    public class Button : Object {
        public string text;
        public string[]? classes;
        public string? tooltip;

        public Button (string text, string[]? classes = null, string? tooltip = null) {
            this.text = text;
            this.classes = classes;
            this.tooltip = tooltip;
        }
    }

    /* Told when another screen is the one in use (bard: its brightness is the bar's then). */
    public delegate void OtherScreen ();
    public OtherScreen? other_screen = null;

    /* Told the class of the window in use, "" for none (bard: the bar names its app). */
    public delegate void InFront (string cls);
    public InFront? in_front = null;

    /* An event line, activewindow>>CLASS,TITLE: its class goes to cls. → whether it was one */
    bool class_in (string line, ref string cls) {
        if (!line.has_prefix ("activewindow>>"))
            return false;
        var rest = line.substring ("activewindow>>".length);
        var comma = rest.index_of (",");
        cls = comma >= 0 ? rest.substring (0, comma) : rest;
        return true;
    }

    /* run ()'s show: the buttons, "1".."10" and "special". */
    public delegate void Show (HashTable<string, Button> buttons);

    /* `hyprctl ARGS -j` decoded, or null. */
    public Json.Node? hypr (string[] args) {
        string[] argv = {"hyprctl"};
        foreach (var a in args)
            argv += a;
        argv += "-j";
        var text = Common.cmd_out (argv, 3);
        try {
            var parser = new Json.Parser ();
            parser.load_from_data (text != "" ? text : "null");
            var root = parser.get_root ();
            return root == null || root.is_null () ? null : root.copy ();
        } catch (Error e) {
            return null;
        }
    }

    /* Where the JSON value that starts at `pos` ends (more may follow it), or -1. */
    int value_end (string s, int pos) {
        if (pos >= s.length)
            return -1;
        var c = s[pos];
        if (c != '{' && c != '[' && c != '"') {   // a number, true, false, null
            var i = pos;
            while (i < s.length && !s[i].isspace () && s[i] != ',' && s[i] != '}' && s[i] != ']')
                i++;
            return i;
        }
        var depth = 0;
        var in_string = false;
        for (var i = pos; i < s.length; i++) {
            var ch = s[i];
            if (in_string) {
                if (ch == '\\')
                    i++;
                else if (ch == '"') {
                    in_string = false;
                    if (depth == 0)
                        return i + 1;
                }
            } else if (ch == '"') {
                in_string = true;
            } else if (ch == '{' || ch == '[') {
                depth++;
            } else if (ch == '}' || ch == ']') {
                depth--;
                if (depth == 0)
                    return i + 1;
            }
        }
        return -1;
    }

    /* Several `hyprctl -j` queries in one process: {workspaces, activeworkspace, …}, each
     * null where it gave none. */
    public Json.Node?[] hypr_batch (string[] queries) {
        string[] parts = {};
        foreach (var q in queries)
            parts += "j/" + q;
        var out_text = Common.cmd_out ({"hyprctl", "--batch", string.joinv (";", parts)}, 3);
        Json.Node?[] res = {};
        var pos = 0;
        var ok = true;
        while (res.length < queries.length) {
            while (pos < out_text.length && out_text[pos].isspace ())
                pos++;
            var end = value_end (out_text, pos);
            if (end < 0) {
                ok = false;
                break;
            }
            try {
                var parser = new Json.Parser ();
                parser.load_from_data (out_text.substring (pos, end - pos));
                var root = parser.get_root ();
                res += root == null || root.is_null () ? null : root.copy ();
            } catch (Error e) {
                ok = false;
                break;
            }
            pos = end;
        }
        if (ok)
            return res;
        res = {};   // fall back to one call each
        foreach (var q in queries)
            res += hypr ({q});
        return res;
    }

    bool has (string[] list, string s) {
        foreach (var x in list)
            if (x == s)
                return true;
        return false;
    }

    /* {workspace: layout} picked by the user (the others use TILING_DEFAULT). */
    public HashTable<string, string> saved () {
        Theme.load ();
        var out_t = new HashTable<string, string> (str_hash, str_equal);
        foreach (var line in (Common.read (STATE ()) ?? "").split ("\n")) {
            string[] parts = {};
            foreach (var w in line.split_set (" \t\r\f\v"))
                if (w != "")
                    parts += w;
            if (parts.length == 2 && has (Theme.TILINGS, parts[1]))
                out_t[parts[0]] = parts[1];
        }
        return out_t;
    }

    public void save (int ws, string layout) throws FileError {
        Theme.load ();
        var picks = saved ();
        if (layout == Theme.TILING_DEFAULT)
            picks.remove (ws.to_string ());
        else
            picks[ws.to_string ()] = layout;
        var keys = picks.get_keys_as_array ();
        string[] sorted = {};
        foreach (var k in keys)
            sorted += k;
        for (var i = 1; i < sorted.length; i++) {   // by number
            var k = sorted[i];
            var j = i - 1;
            while (j >= 0 && int64.parse (sorted[j], 10) > int64.parse (k, 10)) {
                sorted[j + 1] = sorted[j];
                j--;
            }
            sorted[j + 1] = k;
        }
        var text = new StringBuilder ();
        foreach (var k in sorted)
            text.append (@"$k $(picks[k])\n");
        Common.write_atomic (STATE (), text.str);
    }

    Json.Object? as_object (Json.Node? node) {
        return node != null && node.get_node_type () == Json.NodeType.OBJECT ? node.get_object () : null;
    }

    /* A whole number member, or null. */
    int64? int_member (Json.Object? o, string key) {
        if (o == null || !o.has_member (key))
            return null;
        var n = o.get_member (key);
        if (n.get_node_type () != Json.NodeType.VALUE || n.get_value_type () != typeof (int64))
            return null;
        return n.get_int ();
    }

    string? string_member (Json.Object? o, string key) {
        if (o == null || !o.has_member (key))
            return null;
        var n = o.get_member (key);
        if (n.get_node_type () != Json.NodeType.VALUE || n.get_value_type () != typeof (string))
            return null;
        return n.get_string ();
    }

    /* The workspace's layout: Hyprland's if it exists, else what it will be created with.
     * `workspaces`: Hyprland's list, when it's at hand (else it's asked). */
    public string layout_of (int ws, Json.Node? workspaces = null) {
        Theme.load ();
        var list = workspaces != null ? workspaces : hypr ({"workspaces"});
        foreach (var w in Common.elements (list)) {
            var o = as_object (w);
            if (int_member (o, "id") == ws) {
                var layout = string_member (o, "tiledLayout");
                return layout != null && layout != "" ? layout : Theme.TILING_DEFAULT;
            }
        }
        var picks = saved ();
        return picks[ws.to_string ()] ?? Theme.TILING_DEFAULT;
    }

    /* Each button as it is now: "1".."10" and "special". An empty text hides it. */
    public HashTable<string, Button> buttons () {
        var got = hypr_batch ({"workspaces", "activeworkspace", "monitors"});
        var workspaces = got[0] ?? new Json.Node (Json.NodeType.ARRAY).init_array (new Json.Array ());
        var active = int_member (as_object (got[1]), "id");
        var by_id = new HashTable<int, Json.Object> (direct_hash, direct_equal);
        foreach (var w in Common.elements (workspaces)) {
            var o = as_object (w);
            var id = int_member (o, "id");
            if (id != null)
                by_id[(int) id] = o;
        }
        var special_shown = false;
        foreach (var m in Common.elements (got[2])) {
            var o = as_object (m);
            if (o != null && Common.truthy (o.get_member ("focused"))
                && string_member (as_object (o.get_member ("specialWorkspace")), "name") == "special:" + SPECIAL)
                special_shown = true;
        }
        var files = new HashTable<string, Button> (str_hash, str_equal);
        foreach (var n in ALL) {
            var w = by_id[n];
            var always = false;
            foreach (var a in ALWAYS)
                always = always || a == n;
            if ((w == null || w.get_size () == 0) && !always) {
                files[n.to_string ()] = new Button ("");
                continue;
            }
            var layout = layout_of (n, workspaces);
            var state = n == active ? "active"
                        : w != null && Common.truthy (w.get_member ("windows")) ? "occupied" : "empty";
            files[n.to_string ()] = new Button (n.to_string (), {layout, state});
        }
        files["special"] = special_shown ? new Button (SPECIAL_ICON, {"special"}, "Scratchpad") : new Button ("");
        return files;
    }

    /* The buttons as one JSON object, in the bar's order and words. */
    public string buttons_json (HashTable<string, Button> files) {
        string[] keys = {};
        foreach (var n in ALL)
            keys += n.to_string ();
        keys += "special";
        string[] items = {};
        foreach (var k in keys) {
            var b = files[k];
            if (b == null)
                continue;
            string[] fields = {"\"text\": " + Common.json_string (b.text)};
            if (b.tooltip != null)
                fields += "\"tooltip\": " + Common.json_string (b.tooltip);
            if (b.classes != null) {
                string[] names = {};
                foreach (var c in b.classes)
                    names += Common.json_string (c);
                fields += "\"class\": [" + string.joinv (", ", names) + "]";
            }
            items += "%s: {%s}".printf (Common.json_string (k), string.joinv (", ", fields));
        }
        return "{" + string.joinv (", ", items) + "}";
    }

    /* Whether the socket has more to read within `us` µs (select ()). */
    bool ready (Socket sock, int64 us) {
        try {
            return sock.condition_timed_wait (IOCondition.IN, us);
        } catch (Error e) {   // the time is up
            return false;
        }
    }

    /* Follow Hyprland's event socket until Hyprland goes away (the caller retries),
     * handing show () the buttons now and after every change. */
    public void run (Show show) throws Error {
        var sig = Environment.get_variable ("HYPRLAND_INSTANCE_SIGNATURE") ?? "";
        var sock = new Socket (SocketFamily.UNIX, SocketType.STREAM, SocketProtocol.DEFAULT);
        try {
            sock.connect (new UnixSocketAddress (@"$(Common.RUNTIME_DIR ())/hypr/$sig/.socket2.sock"));
            show (buttons ());
            if (in_front != null) {
                var now = hypr ({"activewindow"});   // held while its class is read
                var cls = string_member (as_object (now), "class");
                in_front (cls != null ? cls : "");
            }
            var buf = "";
            var chunk = new uint8[65536];
            while (true) {
                var n = sock.receive (chunk);
                if (n <= 0)
                    return;   // Hyprland went away
                buf += ((string) chunk).make_valid (n);   // copied by its length
                // "name>>data" lines; buf keeps a partial one
                var last = buf.last_index_of ("\n");
                var events = last >= 0 ? buf.substring (0, last).split ("\n") : new string[0];
                buf = buf.substring (last + 1);
                var wanted = false, moved = false;
                var front = "";
                var told = false;   // the window in use changed: front is its class
                foreach (var e in events) {
                    if (e == "")
                        continue;
                    var event = e.split (">>", 2)[0].make_valid ();
                    wanted = wanted || has (EVENTS, event);
                    moved = moved || event == "focusedmon";
                    told = class_in (e, ref front) || told;
                }
                if (told && in_front != null)
                    in_front (front);
                told = false;
                if (!wanted)
                    continue;
                // merge a burst into one render, for 0.2 s at most: a title that keeps changing has no end
                var end = get_monotonic_time () + 200000;
                while (get_monotonic_time () < end && ready (sock, 50000)) {
                    var more = sock.receive (chunk);
                    if (more <= 0)
                        return;
                    var text = ((string) chunk).make_valid (more);
                    moved = moved || "focusedmon>>" in text;
                    buf += text;
                    var whole = buf.last_index_of ("\n") + 1;
                    foreach (var e in buf.substring (0, whole).split ("\n"))
                        told = class_in (e, ref front) || told;
                    buf = buf.substring (whole);
                }
                if (told && in_front != null)
                    in_front (front);
                show (buttons ());
                if (moved && other_screen != null)
                    other_screen ();
            }
        } finally {
            try {
                sock.close ();
            } catch (Error e) {
            }
        }
    }

    /* Run a command, its output dropped (hyprctl dispatch …). One that can't start
     * throws SpawnError, saying why ("hyprctl isn't installed. …"). */
    void run_quiet (string[] argv) throws SpawnError {
        int status;
        try {
            Process.spawn_sync (null, argv, null,
                                SpawnFlags.SEARCH_PATH | SpawnFlags.STDOUT_TO_DEV_NULL,
                                null, null, null, out status);
        } catch (SpawnError e) {
            throw new SpawnError.FAILED ("%s", Common.not_run (e, argv[0]));
        }
    }

    public void click (int ws) throws Error {
        var active = int_member (as_object (hypr ({"activeworkspace"})), "id");
        if (active != ws) {
            run_quiet ({"hyprctl", "dispatch", "hl.dsp.focus({ workspace = %d })".printf (ws)});
            return;
        }
        cycle (ws);
    }

    public void cycle (int ws) throws Error {
        Theme.load ();
        if (Theme.TILINGS.length == 0)
            return;
        var cur = layout_of (ws);
        var nxt = Theme.TILINGS[0];
        for (var i = 0; i < Theme.TILINGS.length; i++)
            if (Theme.TILINGS[i] == cur)
                nxt = Theme.TILINGS[(i + 1) % Theme.TILINGS.length];
        save (ws, nxt);
        run_quiet ({"hyprctl", "eval", "hl.workspace_rule({ workspace = \"%d\", layout = \"%s\" })".printf (ws, nxt)});
        Common.bar_signal ();   // no Hyprland event for a layout change: the bar redraws its buttons
    }

#if WORKSPACES_MAIN
    int main (string[] args) {
        var cmd = Common.command (args, DOC, {"click", "next", "special"}, {1, 0, 0});
        try {
            if (cmd == null) {
                print ("{\"buttons\": %s}\n", buttons_json (buttons ()));
            } else if (cmd == "click") {
                var n = Common.to_int (args[2]);
                if (n == null)
                    Common.refuse (@"click takes a workspace's number, and $(args[2]) isn't one.");
                click ((int) n);
            } else if (cmd == "next") {
                var ws = int_member (as_object (hypr ({"activeworkspace"})), "id");
                if (ws != null && ws > 0)   // not on the scratchpad
                    cycle ((int) ws);
            } else if (cmd == "special") {
                run_quiet ({"hyprctl", "dispatch", "hl.dsp.workspace.toggle_special(\"%s\")".printf (SPECIAL)});
            }
        } catch (Error e) {
            printerr ("workspaces: %s\n", e.message);
            return 1;
        }
        return 0;
    }
#endif
}
