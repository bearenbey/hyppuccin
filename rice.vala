/* rice draws the desktop's shared settings into every app (bin/rice).
 *
 * In rice's order: the themes and colours, the templates' context and the drawing of
 * every *.tmpl file (tools/template.vala is their language, Jinja2's), reloading what
 * changed, the settings outside the project (GTK, Qt, GNOME, the cursor), the commands
 * and rice check. main () is behind RICE_MAIN, so other programs can build rice in. */
namespace Rice {
    /* rice's help: every subcommand's is this one page */
    public const string DOC = """rice draws the desktop's shared settings into every app.

rice.toml, the lead file, names the theme and holds the shared settings. Every
*.tmpl file in this project is a module template: `rice apply` renders it into
the file next to it (kitty/theme.conf.tmpl → kitty/theme.conf). App configs
import those modules, so they never hold a colour or a shared size of their own.

    rice apply [--verbose]  render all modules, then reload running apps (--verbose lists each file)
    rice theme              list themes (* = active)
    rice theme NAME         switch to themes/NAME.toml and apply
    rice set SECTION.KEY V  set one value in rice.toml, like wallpaper.path, keeping its type
                            (one save at a time, and never half-written)
    rice wallpaper [IMAGE]  set the wallpaper (picker without IMAGE)
    rice check              find colours and sizes typed in by hand (DESIGN.md) outside themes/
                            and modules, themes missing colours and shortcut problems (exit
                            status 1 when it finds something)
    rice plymouth           redraw the boot splash and print its sudo install commands

To check the whole desktop, there's `hyppuccin doctor`. To install the login
screen, `hyppuccin greeter`.

Templates use {{ … }} (Jinja2). In a template:
    {{ c.accent }}          #89b4fa
    {{ c.accent.hex }}      89b4fa
    {{ c.accent.rgb }}      137, 180, 250
    {{ c.accent.ansi }}     137;180;250       (for \e[38;2;…m)
    {{ font.ui }}  {{ font.mono }}  {{ font.size }}  {{ font.weight }}  {{ font.bold }}  {{ shape.radius }}  {{ layout.gaps_in }}
    {{ type.small }} … {{ type.display }}  {{ space.xxs }} … {{ space.xl }}  {{ size.control }}  {{ motion.duration }}
                            the design values (DESIGN.md), in px (duration in s)
    {{ light }} / {{ variant }} (the theme's dark|light)  {{ wallpaper.path }} (with ~)  {{ wallpaper.screen }} (scaled to the monitor)  {{ theme }}
    {{ user.name }} (full name, else hyprlock's $USER)  {{ user.face }} ("~/.face", or "" without a picture)
    {{ generated }}         a "don't edit, generated from …" note
    {{ glyph("F033E") }}     an icon by its code, for files that can't take escapes (DESIGN.md → Icons)
    <% for … %> … <% endfor %>   statements, if ever needed""";

    /* What ends rice early, as main () says it: MESSAGE, its message on stderr and exit
     * status 1; USAGE, a mistake in the arguments (usage ()), exit status 2; STATUS, exit
     * status 1 with nothing more to say (what failed was said already) */
    public errordomain Exit {
        MESSAGE,
        USAGE,
        STATUS
    }

    /* The project folder (rice's own, or HYPPUCCIN_ROOT: the tests' scratch copy) */
    public string ROOT () {
        return Common.root ();
    }

    public string LEAD () {
        return Path.build_filename (ROOT (), "rice.toml");
    }

    public string THEMES () {
        return Path.build_filename (ROOT (), "themes");
    }

    string xdg (string variable, string fallback) {
        return Common.folder_of (variable, fallback);
    }

    public string STATE () {
        return Path.build_filename (xdg ("XDG_STATE_HOME", ".local/state"), "rice");
    }

    public string CACHE () {
        return Path.build_filename (xdg ("XDG_CACHE_HOME", ".cache"), "rice");
    }

    public const string[] SKIP_DIRS = {".git", "__pycache__", "node_modules"};


    // ── Themes and colours ───────────────────────────────────────────────────

    Regex? hex_re = null;

    public Regex HEX () {
        if (hex_re == null) {
            try {
                hex_re = new Regex ("^#[0-9a-fA-F]{6}$");
            } catch (RegexError e) {
                error ("rice: HEX: %s", e.message);
            }
        }
        return hex_re;
    }

    /* A theme colour. Its text is #rrggbb; .hex, .rgb and .ansi give the other formats. */
    public class Color : Template.Str {
        public Color (string value) {
            base (value.down ());
        }
        public override string type_name () {
            return "Color";
        }
        public override string module () {
            return "__main__";
        }

        public int64[] channels () throws Template.Error {
            int64[] out_ch = {};
            foreach (var i in new int[] {1, 3, 5}) {
                var cs = Template.chars_of (v);
                var pair = new StringBuilder ();
                for (var k = i; k < i + 2 && k < cs.length; k++)
                    pair.append_unichar (cs[k]);
                int64 c;
                if (!Template.parse_int (pair.str, 16, out c))
                    throw new Template.Error.VALUE ("invalid literal for int() with base 16: %s".printf (Template.str_repr (pair.str)));
                out_ch += c;
            }
            return out_ch;
        }

        public string hex {
            owned get {
                var cs = Template.chars_of (v);
                var b = new StringBuilder ();
                for (var k = 1; k < cs.length; k++)
                    b.append_unichar (cs[k]);
                return b.str;
            }
        }

        public string rgb () throws Template.Error {
            var ch = channels ();
            return "%lld, %lld, %lld".printf (ch[0], ch[1], ch[2]);
        }

        public string ansi () throws Template.Error {
            var ch = channels ();
            return "%lld;%lld;%lld".printf (ch[0], ch[1], ch[2]);
        }

        /* This colour blended towards `other` by t (0 → self, 1 → other). */
        public Color mix (string other, double t) throws Template.Error {
            var a = channels ();
            var b = new Color (other).channels ();
            var text = "#";
            for (var i = 0; i < 3; i++)
                text += hex2 (Template.round_int (a[i] + (b[i] - a[i]) * t));
            return new Color (text);
        }

        public override Template.Value? attr (string name) throws Template.Error {
            switch (name) {
            case "hex":
                return new Template.Str (hex);
            case "rgb":
                return new Template.Str (rgb ());
            case "ansi":
                return new Template.Str (ansi ());
            case "channels":
                return new Template.Function (name, (a) => {
                    a.limit (name, 0);
                    var l = new Template.List ();
                    foreach (var c in channels ())
                        l.add (new Template.Int (c));
                    return l;
                });
            case "mix":
                return new Template.Function (name, (a) => {
                    a.limit (name, 2, {"other", "t"});
                    var other = a.get (0, "other");
                    var t = a.get (1, "t");
                    if (other == null || t == null)
                        throw new Template.Error.TYPE ("Color.mix() missing required argument");
                    other.check ();
                    if (!(other is Template.Str))
                        throw new Template.Error.TYPE ("descriptor 'lower' for 'str' objects doesn't apply to a '%s' object".printf (other.type_name ()));
                    double d;
                    if (!Template.to_float (t, out d) || t is Template.Str)
                        throw new Template.Error.TYPE ("unsupported operand type(s) for *: 'int' and '%s'".printf (t.type_name ()));
                    return mix (((Template.Str) other).v, d);
                });
            }
            return base.attr (name);
        }
    }

    /* v in hex, two digits at least */
    string hex2 (int64 v) {
        var digits = "%llx".printf (v < 0 ? -v : v);
        var sign = v < 0 ? "-" : "";
        var room = 2 - sign.length - digits.length;
        return sign + (room > 0 ? string.nfill (room, '0') : "") + digits;
    }

    /* n colours spread evenly along the gradient through `stops` (templates:
     * per-letter colours for text, e.g. the hyppuccin wordmark on the lock screen). */
    public Template.List gradient (int64 n, Template.Value[] stops) throws Template.Error {
        var out_list = new Template.List ();
        if (n == 1) {
            out_list.add (stops[0]);
            return out_list;
        }
        var count = stops.length;
        for (int64 i = 0; i < n; i++) {
            var pos = (double) i / (double) (n - 1) * (count - 1);
            var k = int.min ((int) pos, count - 2);
            var from = stops[k < 0 ? k + count : k];
            var to = stops[k + 1 < 0 ? k + 1 + count : k + 1];
            if (!(from is Color))
                throw new Template.Error.TYPE ("'%s' object has no attribute 'mix'".printf (from.type_name ()));
            if (!(to is Template.Str))
                throw new Template.Error.TYPE ("descriptor 'lower' for 'str' objects doesn't apply to a '%s' object".printf (to.type_name ()));
            out_list.add (((Color) from).mix (((Template.Str) to).v, pos - k));
        }
        return out_list;
    }

    /* dict with attribute access, so templates can say font.ui. */
    public class NS : Template.Dict {
        public NS () {
        }
        /* NS (d): a copy of d's keys (a table read from TOML, with from_json) */
        public NS.from (Template.Value d) throws Template.Error {
            if (!(d is Template.Dict))
                throw new Template.Error.TYPE ("'%s' object is not iterable".printf (d.type_name ()));
            update ((Template.Dict) d);
        }
        public override string type_name () {
            return "NS";
        }
        public override string module () {
            return "__main__";
        }
        public override Template.Value? attr (string name) throws Template.Error {
            return base.attr (name) ?? get (name);
        }
    }

    // What to do once a file rice reads is fixed: each command sets it ("run rice apply
    // again" for apply and check); null: "try again"
    string? again_ = null;

    string AGAIN () {
        return again_ ?? "try again";
    }

    /* What to do about a file that didn't read: put back one that's gone, fix the rest */
    string mend (GLib.Error e) {
        return (e is FileError.NOENT) ? "Put it back" : "Fix it";
    }

    /* A TOML file's table. One that doesn't read stops rice, saying where and what's
     * wrong: "rice: themes/x.toml, line 3: …. Fix it, then run rice apply again." */
    public Json.Node load (string path) throws Exit {
        try {
            return Toml.load (path);
        } catch (GLib.Error e) {
            throw new Exit.MESSAGE ("rice: %s %s, then %s.", Toml.said (e, rel (path), path), mend (e), AGAIN ());
        }
    }

    /* rice.toml, every setting it lacks at hyppuccin's default; read as load () reads. */
    public Json.Object settings () throws Exit {
        try {
            return Leadfile.settings (LEAD ());
        } catch (GLib.Error e) {
            throw new Exit.MESSAGE ("rice: %s %s, then %s.", Toml.said (e, "rice.toml", LEAD ()), mend (e), AGAIN ());
        }
    }

    public string[] theme_names () {
        return Common.theme_names (THEMES ());
    }

    /* A file name without its last ".x" */
    string stem (string name) {
        var i = name.last_index_of_char ('.');
        if (i >= 0) {
            var s = name.substring (0, i);
            var only_dots = true;
            for (var k = 0; k < s.length; k++)
                only_dots = only_dots && s[k] == '.';
            if (!only_dots)
                return s;
        }
        return name;
    }

    /* the TOML value at key in a table, as a template value (null if it isn't there) */
    Template.Value? member (Json.Object table, string key) {
        return table.has_member (key) ? Template.from_json (table.get_member (key)) : null;
    }

    Json.Object table_of (Json.Node node) {
        return node.get_node_type () == Json.NodeType.OBJECT ? node.get_object () : new Json.Object ();
    }

    /* An update can take a theme out of themes/ (3.01 kept the best 50), and it keeps a copy of
     * each file it takes. The one you use, or ask for by name, comes back from there, and stays:
     * it's your own file then. */
    bool bring_back (string name) throws GLib.Error {
        var file = name + ".toml";
        var state = Path.build_filename (Common.STATE_DIR (), "rice");
        string? newest = null;
        if (name == "" || "/" in name)
            return false;
        try {
            var dir = Dir.open (state);
            string? one;
            while ((one = dir.read_name ()) != null)
                if (one.has_prefix ("update-") && (newest == null || strcmp (one, newest) > 0)
                    && FileUtils.test (Path.build_filename (state, one, "yours/themes", file), FileTest.IS_REGULAR))
                    newest = one;
        } catch (FileError e) {   // no update yet
            return false;
        }
        if (newest == null)
            return false;
        string text;
        FileUtils.get_contents (Path.build_filename (state, newest, "yours/themes", file), out text);
        Leadfile.write_atomic (Path.build_filename (THEMES (), file), text);
        stdout.printf ("Brought back themes/%s, which an update had taken out\n", file);
        return true;
    }

    public NS load_theme (Template.Value name) throws Exit, GLib.Error {
        var path = Path.build_filename (THEMES (), name.str () + ".toml");
        if (!FileUtils.test (path, FileTest.EXISTS) && !bring_back (name.str ()))
            throw new Exit.MESSAGE ("rice: there's no theme %s. rice theme lists the %d there are.", name.repr (), theme_names ().length);
        var colors = member (table_of (load (path)), "colors") ?? new Template.Dict ();
        var file = Path.get_basename (path);
        var out_ns = new NS ();
        if (!(colors is Template.Dict))
            throw new Exit.MESSAGE ("rice: %s: colors = %s isn't a [colors] section. Fix it in themes/%s, then try again.",
                                    file, colors.repr (), file);
        var d = (Template.Dict) colors;
        for (var i = 0; i < d.keys.length; i++) {
            var v = d.values[i];
            if (!(v is Template.Str) || !HEX ().match (((Template.Str) v).v))
                throw new Exit.MESSAGE ("rice: %s: %s = %s isn't a #rrggbb colour. Fix it in themes/%s, then try again.",
                                        file, d.keys[i].str (), v.repr (), file);
        }
        for (var i = 0; i < d.keys.length; i++)
            out_ns.put (d.keys[i], new Color (((Template.Str) d.values[i]).v));
        return out_ns;
    }

    /* "dark" or "light": the theme file's top-level `variant` (default dark). */
    public string theme_variant (Template.Value name) throws Exit, GLib.Error {
        var v = member (table_of (load (Path.build_filename (THEMES (), name.str () + ".toml"))), "variant")
                ?? new Template.Str ("dark");
        if (!(v is Template.Str) || (((Template.Str) v).v != "dark" && ((Template.Str) v).v != "light"))
            throw new Exit.MESSAGE ("rice: themes/%s.toml has variant = %s. Set it to \"dark\" or \"light\", then try again.",
                                    name.str (), v.repr ());
        return ((Template.Str) v).v;
    }


    // ── The template context ─────────────────────────────────────────────────

    // rice.toml sections templates get as they are
    public const string[] PLAIN_SECTIONS = {"shape", "layout", "tiling", "glass", "bar", "weather", "idle"};

    /* The five text sizes (DESIGN.md → Type), in px, from rice.toml font.size (times
     * [accessibility] text_scale). */
    public NS type_steps (double size) throws Template.Error {
        var s = Template.round_int (size);
        var steps = new NS ();
        steps["small"] = new Template.Int (s - 1);
        steps["body"] = new Template.Int (s);
        steps["large"] = new Template.Int (s + 2);
        steps["title"] = new Template.Int (Template.round_int (s * 1.5));
        steps["display"] = new Template.Int (s * 2);
        return steps;
    }

    /* The names Hyprland gives an input device called `name`: lower case with dashes,
     * and -1, -2 … when several of its interfaces share the name (which one gets the
     * suffix can change between boots, so a rule covers them all). */
    public string[] hypr_device_names (string name) {
        var words = new GenericArray<string> ();
        var cs = Template.chars_of (name.down ());
        var word = new StringBuilder ();
        foreach (var c in cs) {
            if (Template.py_isspace (c)) {
                if (word.len > 0)
                    words.add (word.str);
                word.truncate ();
            } else {
                word.append_unichar (c);
            }
        }
        if (word.len > 0)
            words.add (word.str);
        var base_name = string.joinv ("-", words.data);
        return {base_name, base_name + "-1", base_name + "-2"};
    }

    Template.Value need (Template.Dict d, string key) throws Template.Error {
        var v = d[key];
        if (v == null)
            throw new Template.Error.UNDEFINED ("'%s'", key);
        return v;
    }

    /* [input] (+ [input.touchpad], [input.mice]) with defaults, plus Hyprland's kb_*
     * strings: layouts = ["us", "tr:f"] → kb_layout "us,tr", kb_variant ",f". */
    public NS input_ctx (Json.Object lead) throws Template.Error {
        var i = (Template.Dict) Template.from_json (lead.get_member ("input"));
        var tp = i.pop ("touchpad");
        if (tp == null)
            throw new Template.Error.UNDEFINED ("'touchpad'");
        // mice with their own speed/acceleration: one Hyprland device rule per name
        var mice = new Template.List ();
        var all_mice = i.pop ("mice") ?? new Template.Dict ();
        if (!(all_mice is Template.Dict))
            throw new Template.Error.TYPE ("'%s' object has no attribute 'items'", all_mice.type_name ());
        var md = (Template.Dict) all_mice;
        for (var n = 0; n < md.keys.length; n++) {
            if (!(md.values[n] is Template.Dict))
                throw new Template.Error.TYPE ("'%s' object has no attribute 'get'", md.values[n].type_name ());
            var m = (Template.Dict) md.values[n];
            double sensitivity;
            var sv = m["sensitivity"] ?? new Template.Float (0.0);
            if (!Template.to_float (sv, out sensitivity))
                throw new Template.Error.VALUE ("could not convert %s to float: %s", sv.type_name (), sv.repr ());
            var devices = new Template.List ();
            var names = m["names"] ?? new Template.List ();
            foreach (var nm in names.iter ().data)
                foreach (var d in hypr_device_names (nm.str ()))
                    devices.add (new Template.Str (d));
            var mouse = new NS ();
            mouse["model"] = md.keys[n];
            mouse["sensitivity"] = new Template.Float (sensitivity);
            mouse["accel"] = m["accel"] ?? new Template.Str ("adaptive");
            mouse["devices"] = devices;
            mice.add (mouse);
        }
        var layouts = need (i, "layouts");
        var given = layouts.truth () ? layouts.iter () : new GenericArray<Template.Value> ();
        if (given.length == 0)
            given.add (new Template.Str ("us"));
        string[] kb_layout = {}, kb_variant = {};
        foreach (var layout in given.data) {
            var text = layout.str ();
            var colon = text.index_of_char (':');
            kb_layout += colon < 0 ? text : text.substring (0, colon);
            kb_variant += colon < 0 ? "" : text.substring (colon + 1);
        }
        i["kb_layout"] = new Template.Str (string.joinv (",", kb_layout));
        i["kb_variant"] = new Template.Str (string.joinv (",", kb_variant));
        var sw = need (i, "switch");
        Template.Value[] opts = {need (i, "caps")};
        if (given.length > 1 && sw.truth ())
            opts += sw;
        string[] kept = {};
        foreach (var o in opts) {
            if (!o.truth ())
                continue;
            if (!(o is Template.Str))
                throw new Template.Error.TYPE ("sequence item %d: expected str instance, %s found", kept.length, o.type_name ());
            kept += ((Template.Str) o).v;
        }
        i["kb_options"] = new Template.Str (string.joinv (",", kept));
        i["touchpad"] = new NS.from (tp);
        i["mice"] = mice;
        return new NS.from (i);
    }

    /* Who's logged in, for the lock screen: the full name (Settings → User sets it in
     * /etc/passwd), else hyprlock's own $USER; "~/.face" if there's a picture, else "". */
    public NS user_ctx () {
        unowned Posix.Passwd? pw = Posix.getpwuid (Posix.getuid ());
        var gecos = pw != null && pw.pw_gecos != null ? pw.pw_gecos : "";
        var comma = gecos.index_of_char (',');
        var full = Template.py_strip (comma < 0 ? gecos : gecos.substring (0, comma), true, true);
        var face = Path.build_filename (pw != null ? pw.pw_dir : "", ".face");
        var user = new NS ();
        user["name"] = new Template.Str (full != "" ? full : "$USER");
        user["face"] = new Template.Str (FileUtils.test (face, FileTest.IS_REGULAR) ? "~/.face" : "");
        return user;
    }

    /* Hyprland's monitors (hyprctl monitors -j), or [] outside a Hyprland session. */
    public Json.Array monitors () {
        var out_text = Common.cmd_out ({"hyprctl", "monitors", "-j"}, 3);
        var parser = new Json.Parser ();
        try {
            parser.load_from_data (out_text != "" ? out_text : "[]");
        } catch (GLib.Error e) {
            return new Json.Array ();
        }
        var root = parser.get_root ();
        if (root == null || root.get_node_type () != Json.NodeType.ARRAY)
            return new Json.Array ();
        return root.get_array ();
    }

    /* When a file last changed, in seconds */
    double mtime (string path) throws FileError {
        Posix.Stat st;
        if (Posix.stat (path, out st) != 0)
            throw new FileError.FAILED ("%s.", Common.couldnt ("read", shown (path), Posix.errno));
        return (double) st.st_mtim.tv_sec + st.st_mtim.tv_nsec * 1e-9;
    }

    /* (width, height) of an image; ffprobe only once per file version (cached). */
    public int64[] image_size (string src) throws GLib.Error {
        var memo = Path.build_filename (CACHE (), "image-sizes.json");
        var key = "%s:%s".printf (src, Common.float_repr (mtime (src)));
        var sizes = new Template.Dict ();
        try {
            string text;
            FileUtils.get_contents (memo, out text);
            var parser = new Json.Parser ();
            parser.load_from_data (text);
            var v = Template.from_json (parser.get_root ());
            if (v is Template.Dict)
                sizes = (Template.Dict) v;
        } catch (GLib.Error e) {
        }
        if (sizes[key] == null) {
            var out_text = Template.py_strip (Common.cmd_out ({"ffprobe", "-v", "error", "-select_streams", "v:0",
                                                               "-show_entries", "stream=width,height", "-of", "csv=p=0", src}, 10),
                                              true, true);
            var size = new Template.List ();
            // no answer (not a picture) stops here, on "", before anything is kept
            var parts = out_text == "" ? new string[] {""} : out_text.split (",");
            for (var i = 0; i < parts.length && i < 2; i++) {
                int64 n;
                if (!Template.parse_int (parts[i], 10, out n))
                    throw new Template.Error.VALUE ("invalid literal for int() with base 10: %s", Template.str_repr (parts[i]));
                size.add (new Template.Int (n));
            }
            var kept = new Template.Dict ();
            for (var i = 0; i < sizes.keys.length; i++)
                if (!sizes.keys[i].to_text ().has_prefix (src + ":"))
                    kept.put (sizes.keys[i], sizes.values[i]);
            sizes = kept;
            sizes[key] = size;
            DirUtils.create_with_parents (Path.get_dirname (memo), 0777);
            Leadfile.write_atomic (memo, Template.json_dumps (sizes));
        }
        int64[] wh = {};
        foreach (var x in sizes[key].iter ().data) {
            if (!(x is Template.Int))
                throw new Template.Error.TYPE ("not a size");
            wh += ((Template.Int) x).v;
        }
        return wh;
    }

    /* A path with its ~ or ~user as that home */
    string expanduser (string path) {
        if (!path.has_prefix ("~"))
            return path;
        var i = path.index_of_char ('/', 1);
        if (i < 0)
            i = path.length;
        string? home;
        if (i == 1) {
            home = Environment.get_variable ("HOME");
            if (home == null) {
                unowned Posix.Passwd? pw = Posix.getpwuid (Posix.getuid ());
                if (pw == null)
                    return path;
                home = pw.pw_dir;
            }
        } else {
            unowned Posix.Passwd? pw = Posix.getpwnam (path.substring (1, i - 1));
            if (pw == null)
                return path;
            home = pw.pw_dir;
        }
        while (home.has_suffix ("/"))
            home = home.substring (0, home.length - 1);
        var expanded = home + path.substring (i);
        return expanded != "" ? expanded : "/";
    }

    /* a command's exit status, its output thrown away;
     * -1 if it couldn't start or ran past `timeout` s (then it's killed) */
    int run_quietly (string[] argv, int timeout) {
        Pid pid;
        int out_fd, err_fd;
        try {
            Process.spawn_async_with_pipes (null, argv, null,
                SpawnFlags.SEARCH_PATH | SpawnFlags.DO_NOT_REAP_CHILD,
                null, out pid, null, out out_fd, out err_fd);
        } catch (SpawnError e) {
            return -1;
        }
        var end = get_monotonic_time () + timeout * TimeSpan.SECOND;
        var buf = new uint8[4096];
        var open_fds = 2;
        Posix.pollfd[] fds = {Posix.pollfd () { fd = out_fd, events = Posix.POLLIN },
                              Posix.pollfd () { fd = err_fd, events = Posix.POLLIN }};
        var late = false;
        while (open_fds > 0) {   // drain both pipes, so it never blocks on a full one
            var left = (int) ((end - get_monotonic_time ()) / 1000);
            if (left <= 0) {
                late = true;
                break;
            }
            var ready = Posix.poll (fds, left);
            if (ready < 0 && Posix.errno == Posix.EINTR)
                continue;
            if (ready <= 0) {
                late = ready == 0;
                break;
            }
            for (var k = 0; k < fds.length; k++) {
                if (fds[k].fd >= 0 && fds[k].revents != 0) {
                    var n = Posix.read (fds[k].fd, buf, buf.length);
                    if (n <= 0 && !(n < 0 && Posix.errno == Posix.EINTR)) {
                        Posix.close (fds[k].fd);
                        fds[k].fd = -1;
                        open_fds--;
                    }
                }
            }
        }
        foreach (var f in fds)
            if (f.fd >= 0)
                Posix.close (f.fd);
        if (late)
            Posix.kill (pid, Posix.Signal.KILL);
        int status = 0;
        while (Posix.waitpid (pid, out status, 0) < 0 && Posix.errno == Posix.EINTR) {
        }
        Process.close_pid (pid);
        if (late || !Process.if_exited (status))
            return -1;
        return Process.exit_status (status);
    }

    /* The wallpaper scaled to the biggest connected monitor, cached in
     * ~/.cache/rice/wallpaper/. hyprpaper and hyprlock keep the decoded image in
     * memory: a 4K PNG is 33 MB of pixels, a 1080p copy 8 MB, and the screen shows
     * the same. Falls back to the original when it's no bigger than the screen or
     * when Hyprland/ffmpeg can't be asked (a TTY, the greeter). */
    public string screen_wallpaper (string path) throws GLib.Error {
        var its = scaled_wallpaper (path);
        if (!its.contains (","))
            return its;
        // hyprctl takes SCREEN,PATH,FIT: a comma in the path would end it there, so a link stands in for it
        var ending = its.substring (its.last_index_of_char ('.') + 1);
        var at = Path.build_filename (CACHE (), "wallpaper", "%s-link%s".printf (
            Checksum.compute_for_string (ChecksumType.SHA1, its).substring (0, 8),
            ending.contains (",") || ending.contains ("/") ? "" : "." + ending));
        DirUtils.create_with_parents (Path.get_dirname (at), 0777);
        FileUtils.unlink (at);
        return FileUtils.symlink (its, at) == 0 ? at : its;
    }

    /* The first most bytes of name, without half a letter at the end, and no comma (screen_wallpaper ()). */
    string short_name (string name, int most) {
        var end = int.min (name.length, most);
        while (end > 0 && end < name.length && ((uchar) name[end] & 0xc0) == 0x80)
            end--;
        return name.substring (0, end).replace (",", "_");
    }

    string scaled_wallpaper (string path) throws GLib.Error {
        var src = expanduser (path);
        var mons = Template.from_json (array_node (monitors ()));
        Template.Value? w = null, h = null;
        int64 sw, sh;
        try {
            foreach (var m in mons.iter ().data) {
                var transform = (m is Template.Dict) ? ((Template.Dict) m)["transform"] ?? new Template.Int (0) : null;
                if (transform == null)
                    throw new Template.Error.TYPE ("not a monitor");
                // transforms 1/3/5/7 are 90°/270° rotations: the panel is taller than wide
                var turned = Template.binary ("%", transform, new Template.Int (2)).truth ();
                var mw = need ((Template.Dict) m, turned ? "height" : "width");
                var mh = need ((Template.Dict) m, turned ? "width" : "height");
                if (w == null || Template.compare (mw, w, ">"))
                    w = mw;
                if (h == null || Template.compare (mh, h, ">"))
                    h = mh;
            }
            if (w == null)
                throw new Template.Error.VALUE ("max() iterable argument is empty");
            var size = image_size (src);
            if (size.length != 2)
                throw new Template.Error.VALUE ("not enough values to unpack");
            sw = size[0];
            sh = size[1];
        } catch (GLib.Error e) {   // no monitors, no ffprobe, not an image: use it as it is
            return src;
        }
        if (Template.compare (new Template.Int (sw), w, "<=") && Template.compare (new Template.Int (sh), h, "<="))
            return src;
        // named by the whole path, not only the name: sky.png and sky.jpg, or two folders'
        // sky.png, must never share a copy
        var tag = Checksum.compute_for_string (ChecksumType.SHA1, src).substring (0, 8);
        var size_text = "%sx%s".printf (w.str (), h.str ());
        var name = Path.get_basename (src.has_suffix ("/") && src != "/" ? src.substring (0, src.length - 1) : src);
        var folder = Path.build_filename (CACHE (), "wallpaper");
        // …and by when the picture is from: another one put in its place, older or newer, gets a
        // copy of its own, and a new path is what tells hyprpaper
        var made = "%s-%s-".printf (short_name (stem (name), 180), tag);   // the whole name can be 255 bytes at most
        var out_path = Path.build_filename (folder, "%s%llx-%s.png".printf (made, (int64) (mtime (src) * 1000), size_text));
        if (!FileUtils.test (out_path, FileTest.EXISTS)) {
            DirUtils.create_with_parents (folder, 0777);
            // without the wallpaper's name: ffmpeg reads a % in it as a numbered series
            var tmp = Path.build_filename (folder, "%s-%s.tmp.png".printf (tag, size_text));
            var ok = run_quietly ({"ffmpeg", "-loglevel", "error", "-y", "-i", src, "-vf",
                                   "scale=%s:%s:force_original_aspect_ratio=increase:flags=lanczos,crop=%s:%s".printf (
                                       w.str (), h.str (), w.str (), h.str ()),
                                   "-frames:v", "1", tmp}, 60) == 0;
            if (!ok || !FileUtils.test (tmp, FileTest.EXISTS)) {
                FileUtils.unlink (tmp);
                return src;
            }
            if (FileUtils.rename (tmp, out_path) != 0) {
                var why = Posix.errno;
                FileUtils.unlink (tmp);
                throw new FileError.FAILED ("%s.", Common.couldnt ("save", shown (out_path), why));
            }
        }
        // copies made for other screen sizes, of a picture this one replaced, and ones named
        // before the tag (each wallpaper keeps its one for this size): remove_old_copies ()
        // is for when nothing drawn names them any more
        old_copies = new GenericArray<string> ();
        var mine = new Regex ("-[0-9a-f]{8}-[0-9a-f]+-" + Regex.escape_string (size_text) + "\\.png$");
        var dir = Dir.open (folder);
        string? f;
        while ((f = dir.read_name ()) != null)
            if (f.has_suffix (".png") && f != Path.get_basename (out_path) && (!mine.match (f) || f.has_prefix (made)))
                old_copies.add (Path.build_filename (folder, f));
        return out_path;
    }

    GenericArray<string>? old_copies = null;   // screen_wallpaper ()'s

    public void remove_old_copies () {
        if (old_copies != null)
            foreach (var o in old_copies.data)
                FileUtils.unlink (o);
        old_copies = null;
    }

    Json.Node array_node (Json.Array a) {
        var node = new Json.Node (Json.NodeType.ARRAY);
        node.set_array (a);
        return node;
    }

    NS ns_of (Json.Object lead, string section) throws Template.Error {
        if (!lead.has_member (section))
            throw new Template.Error.UNDEFINED ("'%s'", section);
        return new NS.from (Template.from_json (lead.get_member (section)));
    }

    /* What a value is, as rice.toml's reader would call it */
    string kind_of (Json.Node v) {
        switch (v.get_node_type ()) {
        case Json.NodeType.OBJECT:
            return "a section";
        case Json.NodeType.ARRAY:
            return "a list";
        default:
            var t = v.get_value_type ();
            return t == typeof (bool) ? "true or false" : t == typeof (string) ? "text in quotes" : "a number";
        }
    }

    /* The first value in `have` (rice.toml's table at `prefix`) whose kind isn't its
     * default's in `want`: "rice.toml: font.size = "big" isn't a number.", or null. */
    string? kind_off (Json.Object have, Json.Object want, string prefix) {
        foreach (var k in want.get_members ()) {
            if (!have.has_member (k) || (prefix == "" && k == "shortcuts"))   // shortcuts say their own
                continue;
            var h = have.get_member (k);
            var w = want.get_member (k);
            var name = prefix + Leadfile.toml_key (k);
            if (kind_of (h) != kind_of (w))
                return "rice.toml: %s = %s isn't %s.".printf (name, Leadfile.toml_value (h), kind_of (w));
            if (w.get_node_type () == Json.NodeType.OBJECT) {
                var deeper = kind_off (h.get_object (), w.get_object (), name + ".");
                if (deeper != null)
                    return deeper;
            }
        }
        return null;
    }

    /* Which value in rice.toml stopped the drawing, when one has the wrong kind: a
     * default's, or one of your mice ([input.mice.NAME], which have none). */
    string wrong_kind (Json.Object lead) {
        var off = kind_off (lead, Leadfile.DEFAULTS (), "");
        if (off != null)
            return off;
        var input = lead.get_member ("input");
        var mice = input != null && input.get_node_type () == Json.NodeType.OBJECT
                   ? input.get_object ().get_member ("mice") : null;
        if (mice != null && mice.get_node_type () != Json.NodeType.OBJECT)
            return "rice.toml: input.mice = %s isn't a section.".printf (Leadfile.toml_value (mice));
        if (mice != null) {
            foreach (var model in mice.get_object ().get_members ()) {
                var m = mice.get_object ().get_member (model);
                var name = "input.mice." + Leadfile.toml_key (model);
                if (m.get_node_type () != Json.NodeType.OBJECT)
                    return "rice.toml: %s = %s isn't a section.".printf (name, Leadfile.toml_value (m));
                string[] want = {"sensitivity", "a number", "names", "a list", "accel", "text in quotes"};
                for (var i = 0; i < want.length; i += 2) {
                    var v = m.get_object ().get_member (want[i]);
                    if (v != null && kind_of (v) != want[i + 1])
                        return "rice.toml: %s.%s = %s isn't %s.".printf (name, want[i], Leadfile.toml_value (v), want[i + 1]);
                }
            }
        }
        return "rice.toml has a value that isn't the kind it should be.";
    }

    /* The templates' context, from rice.toml and the theme. A value of the wrong kind
     * in rice.toml stops it, saying which. */
    public Template.Dict context () throws Exit, GLib.Error {
        var lead = settings ();   // a setting rice.toml lacks is at hyppuccin's default
        try {
            return context_of (lead);
        } catch (Template.Error e) {
            throw new Exit.MESSAGE ("rice: %s Fix it, then %s.", wrong_kind (lead), AGAIN ());
        }
    }

    Template.Dict context_of (Json.Object lead) throws Exit, GLib.Error {
        var name = member (lead, "theme");
        var colors = load_theme (name);   // first: exits with a clear message if the theme is missing
        var variant = theme_variant (name);
        var editor = member (table_of (lead.get_member ("nvim") ?? new Json.Node (Json.NodeType.NULL)), "theme");
        if (editor is Template.Str && !FileUtils.test (Path.build_filename (THEMES (), editor.str () + ".toml"), FileTest.EXISTS))
            bring_back (editor.str ());   // Neovim's own, when it has one
        var wallpaper = ns_of (lead, "wallpaper");
        var wp = need (wallpaper, "path");
        var a11y = ns_of (lead, "accessibility");
        var ctx = new Template.Dict ();
        ctx["theme"] = name;
        ctx["c"] = colors;
        ctx["variant"] = new Template.Str (variant);   // dark | light
        ctx["light"] = new Template.Bool (variant == "light");
        foreach (var section in PLAIN_SECTIONS)
            ctx[section] = ns_of (lead, section);
        var font = ns_of (lead, "font");
        font["bold"] = new Template.Int (700);
        ctx["font"] = font;
        // type.small … type.display (px): font.size, times the accessibility text size
        double scale;
        var text_scale = need (a11y, "text_scale");
        if (!Template.to_float (text_scale, out scale))
            throw new Template.Error.VALUE ("could not convert %s to float: %s", text_scale.type_name (), text_scale.repr ());
        var size = Template.binary ("*", need (font, "size"), new Template.Float (scale));
        if (!(size is Template.Int || size is Template.Float))
            throw new Template.Error.TYPE ("type %s doesn't define __round__ method", size.type_name ());
        ctx["type"] = type_steps ((size is Template.Int) ? (double) ((Template.Int) size).v : ((Template.Float) size).v);
        ctx["space"] = ns_of (lead, "space");   // space.xxs … space.xl (px)
        ctx["size"] = ns_of (lead, "size");     // size.control, .row … (px)
        // one duration for every hover and state change; none with reduce_motion
        var motion = ns_of (lead, "motion");
        if (need (a11y, "reduce_motion").truth ())
            motion["duration"] = new Template.Int (0);
        ctx["motion"] = motion;
        // rice.toml [shortcuts.*], in each app's own words (a key that isn't one is left out, and said)
        var shortcuts = new NS ();
        shortcuts["hypr"] = new Template.Str (Shortcuts.hypr_table (lead));
        shortcuts["kitty"] = new Template.Str (Shortcuts.kitty_lines (lead));
        shortcuts["tmux"] = new Template.Str (Shortcuts.tmux_lines (lead));
        shortcuts["nvim"] = new Template.Str (Shortcuts.nvim_lines (lead));
        ctx["shortcuts"] = shortcuts;
        ctx["input"] = input_ctx (lead);
        ctx["a11y"] = a11y;
        ctx["user"] = user_ctx ();
        ctx["displays"] = ns_of (lead, "displays");
        ctx["graphics"] = ns_of (lead, "graphics");
        ctx["power"] = ns_of (lead, "power");
        // path: as written in rice.toml; screen: what hyprpaper/hyprlock load
        wp.check ();
        if (!(wp is Template.Str))
            throw new Template.Error.TYPE ("expected str, bytes or os.PathLike object, not %s", wp.type_name ());
        var paper = new NS ();
        paper["path"] = wp;
        paper["screen"] = new Template.Str (screen_wallpaper (((Template.Str) wp).v));
        ctx["wallpaper"] = paper;
        return ctx;
    }


    // ── Rendering ────────────────────────────────────────────────────────────

    /* Every file in the project, minus SKIP_DIRS (at any depth) and the top-level folders
     * named in `skip` (themes/, not btop/themes/): a folder's own files, then its folders'. */
    public string[] project_files (string[] skip = {}) {
        var root = ROOT ();
        var files = new GenericArray<string> ();
        var stack = new GenericArray<string> ();
        stack.add (root);
        while (stack.length > 0) {
            var top = stack[stack.length - 1];
            stack.remove_index (stack.length - 1);
            Dir dir;
            try {
                dir = Dir.open (top);
            } catch (FileError e) {
                continue;
            }
            var dirs = new GenericArray<string> ();
            string? f;
            while ((f = dir.read_name ()) != null) {
                var p = Path.build_filename (top, f);
                if (FileUtils.test (p, FileTest.IS_DIR)) {
                    if (!(f in SKIP_DIRS) && (!(f in skip) || top != root))
                        dirs.add (f);
                } else {
                    files.add (p);
                }
            }
            for (var i = dirs.length - 1; i >= 0; i--) {
                var p = Path.build_filename (top, dirs[i]);
                if (!FileUtils.test (p, FileTest.IS_SYMLINK))
                    stack.add (p);
            }
        }
        return files.data;
    }

    public string[] templates () {
        // web/ and distro/ (the website, the ISO's build) aren't the desktop: their templates are their own
        string[] out_files = {};
        foreach (var p in project_files ({"web", "distro"}))
            if (Path.get_basename (p).has_suffix (".tmpl"))
                out_files += p;
        return out_files;
    }

    public string rel (string p) {
        var root = ROOT ();
        if (p == root)
            return ".";
        return p.has_prefix (root + "/") ? p.substring (root.length + 1) : p;
    }

    /* A path as people know it: from the project's folder (themes/x.toml), else from
     * home (~/.config/kdeglobals). */
    string shown (string p) {
        var r = rel (p);
        return r != p ? r : Common.home_path (p);
    }

    /* text as Lua writes it: like JSON, but for a control character, which is \u{1b} there. */
    string lua_string (string text) {
        var json = Template.json_string (text, false);
        var b = new StringBuilder ();
        for (var i = 0; i < json.length; i++) {
            b.append_c (json[i]);
            if (json[i] != '\\')
                continue;
            b.append_c (json[++i]);
            if (json[i] == 'u') {
                b.append ("{" + json.substring (i + 1, 4) + "}");
                i += 4;
            }
        }
        return b.str;
    }

    /* The templates' environment: rice's settings, its globals and filters */
    public Template.Env environment () {
        var env = new Template.Env ();
        env.add_global ("gradient", new Template.Function ("gradient", (a) => {
            a.limit ("gradient", int.MAX);
            var n = a.need_int (0, "gradient");
            Template.Value[] stops = {};
            for (var i = 1; i < a.pos.length; i++)
                stops += a.pos[i];
            if (stops.length == 0)
                throw new Template.Error.VALUE ("gradient() needs at least one colour");
            return gradient (n, stops);
        }));
        env.add_global ("merge", new Template.Function ("merge", (a) => {
            var d = new Template.Dict ();
            foreach (var x in a.pos.data) {
                x.check ();
                if (!(x is Template.Dict))
                    throw new Template.Error.TYPE ("'%s' object has no attribute 'items'", x.type_name ());
                d.update ((Template.Dict) x);
            }
            return d;
        }));
        // glyph("F033E"): an icon, written as its code (DESIGN.md → Icons)
        env.add_global ("glyph", new Template.Function ("glyph", (a) => {
            a.limit ("glyph", 1);
            var code = a.get (0);
            if (code == null)
                throw new Template.Error.TYPE ("<lambda>() missing 1 required positional argument: 'code'");
            code.check ();
            if (!(code is Template.Str))
                throw new Template.Error.TYPE ("int() can't convert non-string with explicit base");
            int64 n;
            if (!Template.parse_int (((Template.Str) code).v, 16, out n))
                throw new Template.Error.VALUE ("invalid literal for int() with base 16: %s", code.repr ());
            if (n < 0 || n > 0x10ffff)
                throw new Template.Error.VALUE ("chr() arg not in range(0x110000)");
            return new Template.Str (((unichar) n).to_string ());
        }));
        // escapes for text from rice.toml that lands inside generated files
        env.add_filter ("json", (a) => {
            a.limit ("json", 1);
            return new Template.Str (Template.json_dumps (a.get (0), false, false, 2));
        });
        env.add_filter ("lua", (a) => {   // a "quoted" Lua string
            a.limit ("lua", 1);
            return new Template.Str (lua_string (a.get (0).str ()));
        });
        env.add_filter ("hyprlang", (a) => {   // # starts a comment
            a.limit ("hyprlang", 1);
            return new Template.Str (a.get (0).str ().replace ("#", "##").replace ("\n", " "));
        });
        env.add_filter ("markup", (a) => {   // text inside Pango markup
            a.limit ("markup", 1);
            return new Template.Str (a.get (0).str ().replace ("&", "&amp;").replace ("<", "&lt;").replace (">", "&gt;"));
        });
        env.add_filter ("pt", (a) => {   // px → pt, for apps that take points (kitty)
            a.limit ("pt", 1);
            var px = a.get (0);
            double d;
            if (!Template.to_float (px, out d)) {
                if (px is Template.Str)
                    throw new Template.Error.VALUE ("could not convert string to float: %s", px.repr ());
                throw new Template.Error.TYPE ("float() argument must be a string or a real number, not '%s'", px.type_name ());
            }
            return new Template.Str (pt (d));
        });
        return env;
    }

    /* Draw every template; → the files that changed. All are drawn before the first is
     * written, so a template with a mistake leaves the desktop as it was. */
    public string[] render_all (Template.Dict ctx) throws Exit, GLib.Error {
        var env = environment ();
        string[] texts = {};
        var all = templates ();
        var sorted = new GenericArray<string> ();
        foreach (var t in all)
            sorted.add (t);
        sorted.sort (Common.path_cmp);
        foreach (var tmpl in sorted.data) {
            var name = Path.get_basename (tmpl);
            var note = ("Generated by `rice apply` from %s. Edit that, "
                        + "rice.toml or themes/%s.toml instead").printf (name, ctx["theme"].str ());
            string source;
            FileUtils.get_contents (tmpl, out source);
            if (!source.validate ())
                throw new ConvertError.ILLEGAL_SEQUENCE ("%s isn't UTF-8 text. Save it as UTF-8, then %s.", rel (tmpl), AGAIN ());
            string text;
            try {
                var vars = new Template.Dict ();
                vars.update (ctx);
                vars["generated"] = new Template.Str (note);
                text = env.parse (source, rel (tmpl)).render (vars);
            } catch (Template.Error e) {
                throw new Exit.MESSAGE ("rice: %s. Fix the template, then run rice apply again.", e.message);
            }
            texts += text;
        }
        string[] changed = {};
        int[] which = {};
        for (var i = 0; i < texts.length; i++) {
            var out_path = drawn_as (sorted[i]);
            string? old = null;
            try {
                old = read_py (out_path);
            } catch (GLib.Error e) {   // not there yet, or not text any more: it's drawn again
            }
            if (old != texts[i]) {
                changed += rel (out_path);
                which += i;
            }
        }
        if (changed.length > 0)
            keep_to_reload (changed);   // before the first write: a stop after it mustn't lose them
        foreach (var i in which)   // atomic: Hyprland or the desktop must never read a half-written module
            Leadfile.write_atomic (drawn_as (sorted[i]), texts[i], Posix.access (sorted[i], Posix.X_OK) == 0 ? 0755 : 0644);
        return changed;
    }

    string drawn_as (string tmpl) {
        return Path.build_filename (Path.get_dirname (tmpl), stem (Path.get_basename (tmpl)));
    }

    /* ~/.local/state/rice/to-reload: the files drawn that no program was told of yet, one per
     * line. An apply that's cut short leaves it, and the next one, which finds them drawn
     * already, reloads them. */
    string TO_RELOAD () {
        return STATE () + "/to-reload";
    }

    string[] to_reload () {
        string[] files = {};
        foreach (var line in Common.lines (Common.read (TO_RELOAD ()) ?? ""))
            if (line != "")
                files += line;
        return files;
    }

    /* Add changed to the list; only: in place of it. On a full disk it stays as it was. */
    void keep_to_reload (string[] changed, bool only = false) {
        var before = only ? new string[] {} : to_reload ();
        var b = new StringBuilder ();
        foreach (var f in before)
            b.append (f + "\n");
        foreach (var f in changed)
            if (!(f in before))
                b.append (f + "\n");
        try {
            Common.write_atomic (TO_RELOAD (), b.str);
        } catch (FileError e) {   // only the reload after a stop needs it: the drawing goes on
        }
    }


    // ── Text and numbers ─────────────────────────────────────────────────────

    /* A text's lines: \n, \r, \r\n and Unicode's other line ends end one */
    string[] splitlines (string text) {
        string[] lines = {};
        int start = 0, i = 0;
        unichar c;
        while (true) {
            var at = i;
            if (!text.get_next_char (ref i, out c))
                break;
            if (c == '\n' || c == '\r' || c == 0x0b || c == 0x0c || (0x1c <= c <= 0x1e) || c == 0x85
                || c == 0x2028 || c == 0x2029) {
                lines += text.substring (start, at - start);
                if (c == '\r' && i < text.length && text[i] == '\n')
                    i++;
                start = i;
            }
        }
        if (start < text.length)
            lines += text.substring (start);
        return lines;
    }

    /* At most maxsplit + 1 parts: words between runs of white space, the last one the rest */
    string[] split_words (string s, int maxsplit) {
        string[] parts = {};
        int i = 0, n = s.length;
        while (true) {
            unichar c = 0;
            int at = i;
            while (at < n) {   // skip white space
                int next = at;
                s.get_next_char (ref next, out c);
                if (!Template.py_isspace (c))
                    break;
                at = next;
            }
            if (at >= n)
                break;
            if (parts.length == maxsplit) {
                parts += s.substring (at);
                break;
            }
            int word_end = at;
            while (word_end < n) {
                int next = word_end;
                s.get_next_char (ref next, out c);
                if (Template.py_isspace (c))
                    break;
                word_end = next;
            }
            parts += s.substring (at, word_end - at);
            i = word_end;
        }
        return parts;
    }

    /* s without suffix at its end, if it has it */
    string removesuffix (string s, string suffix) {
        return suffix != "" && s.has_suffix (suffix) ? s.substring (0, s.length - suffix.length) : s;
    }

    /* The items with sep between them */
    string joined (string sep, GenericArray<string> items) {
        var b = new StringBuilder ();
        for (var i = 0; i < items.length; i++) {
            if (i > 0)
                b.append (sep);
            b.append (items[i]);
        }
        return b.str;
    }

    /* A file name's last ".x" ("" for .bashrc or a name with none) */
    string suffix_of (string name) {
        return name != stem (name) ? name.substring (stem (name).length) : "";
    }

    /* v as a float (a bool is 1.0 or 0.0, text the number it holds) */
    double py_float (Template.Value v) throws Template.Error {
        double d;
        if (Template.to_float (v, out d))
            return d;
        if (v is Template.Str)
            throw new Template.Error.VALUE ("could not convert string to float: %s", v.repr ());
        throw new Template.Error.TYPE ("float() argument must be a string or a real number, not '%s'", v.type_name ());
    }

    /* v as a whole number: a float loses its fraction */
    int64 py_int (Template.Value v) throws Template.Error {
        v.check ();
        if (v is Template.Int)
            return ((Template.Int) v).v;
        if (v is Template.Float) {
            var d = ((Template.Float) v).v;
            if (d.is_nan ())
                throw new Template.Error.VALUE ("cannot convert float NaN to integer");
            if (d.is_infinity () != 0)
                throw new Template.Error.OVERFLOW ("cannot convert float infinity to integer");
            return (int64) d;
        }
        int64 n;
        if (v is Template.Str) {
            if (Template.parse_int (((Template.Str) v).v, 10, out n))
                return n;
            throw new Template.Error.VALUE ("invalid literal for int() with base 10: %s", v.repr ());
        }
        throw new Template.Error.TYPE ("int() argument must be a string, a bytes-like object or a real number, not '%s'",
                                       v.type_name ());
    }

    /* A pattern to which only "\n" ends a line (what read_py () leaves) */
    Regex re (string pattern, RegexCompileFlags flags = 0) {
        try {
            return new Regex (pattern, flags | RegexCompileFlags.NEWLINE_LF);
        } catch (RegexError e) {
            error ("rice: %s: %s", pattern, e.message);   // a typo here, not in anything read
        }
    }

    /* A text file: UTF-8 (else ConvertError), each "\r\n" and "\r" a "\n". FileError when it
     * can't be read. */
    string read_py (string path) throws FileError, ConvertError {
        uint8[] data;
        FileUtils.get_data (path, out data);
        unowned string raw = (string) data;
        if (!raw.validate (data.length))
            throw new ConvertError.ILLEGAL_SEQUENCE ("%s isn't UTF-8 text. Save it as UTF-8, then %s.", shown (path), AGAIN ());
        var text = data.length > 0 ? raw.substring (0, data.length) : "";
        if (text.contains ("\r"))
            text = text.replace ("\r\n", "\n").replace ("\r", "\n");
        return text;
    }

    /* A file's lines as rice check reads them (read_py, splitlines). A NUL, which would
     * end a Vala string, is read as \x01: neither is a word, a
     * space or a line end to the patterns, and no pattern takes either. */
    string[] check_lines (string path) throws FileError, ConvertError {
        uint8[] data;
        FileUtils.get_data (path, out data);
        for (var i = 0; i < data.length; i++)   // first: validate () with a length refuses a NUL
            if (data[i] == 0)
                data[i] = 1;
        if (!((string) data).validate (data.length))
            throw new ConvertError.ILLEGAL_SEQUENCE ("%s isn't UTF-8 text", shown (path));
        var text = data.length > 0 ? ((string) data).substring (0, data.length) : "";
        if (text.contains ("\r"))
            text = text.replace ("\r\n", "\n").replace ("\r", "\n");
        return splitlines (text);
    }

    Json.Node string_node (string s) {
        var node = new Json.Node (Json.NodeType.VALUE);
        node.set_string (s);
        return node;
    }


    // ── Reloading what changed ───────────────────────────────────────────────

    /* What run () made of a reload command */
    public enum Ran {
        NOTHING,   // there was nothing to do
        DONE,      // it worked
        FAILED     // it failed, and said why on stderr
    }

    /* Run cmd for `timeout` seconds at most, its output thrown away. null when it ran (then
     * its exit status, or minus the signal that ended it, and its stderr), else why it
     * didn't (Common.not_run's sentence). */
    string? run_status (string[] cmd, int timeout, out int status, out string err) {
        status = 0;
        err = "";
        Pid pid;
        int err_fd;
        try {
            Process.spawn_async_with_pipes (null, cmd, null,
                SpawnFlags.SEARCH_PATH | SpawnFlags.DO_NOT_REAP_CHILD | SpawnFlags.STDOUT_TO_DEV_NULL
                | SpawnFlags.CHILD_INHERITS_STDIN,
                null, out pid, null, null, out err_fd);
        } catch (SpawnError e) {
            return Common.not_run (e, cmd[0]);
        }
        var text = new StringBuilder ();
        var buf = new uint8[4096];
        var end = get_monotonic_time () + timeout * TimeSpan.SECOND;
        var late = false;
        while (true) {   // its stderr to the end
            var left = (int) ((end - get_monotonic_time ()) / 1000);
            Posix.pollfd[] fds = {Posix.pollfd () { fd = err_fd, events = Posix.POLLIN }};
            var ready = left > 0 ? Posix.poll (fds, left) : 0;
            if (ready < 0 && Posix.errno == Posix.EINTR)
                continue;
            if (ready <= 0) {
                late = true;
                break;
            }
            var n = Posix.read (err_fd, buf, buf.length);
            if (n < 0 && Posix.errno == Posix.EINTR)
                continue;
            if (n <= 0)
                break;
            text.append_len ((string) buf, n);
        }
        Posix.close (err_fd);
        var wait = Common.wait_end (pid, end, ref late);
        Process.close_pid (pid);
        if (late)
            return Common.no_answer (cmd[0], timeout);
        status = Process.if_exited (wait) ? Process.exit_status (wait) : -(int) Process.term_sig (wait);
        err = text.str.validate () ? text.str : text.str.make_valid ();
        if (err.contains ("\r"))
            err = err.replace ("\r\n", "\n").replace ("\r", "\n");
        return null;
    }

    /* Run a reload command. → DONE if it worked; NOTHING if there was nothing to do (pkill
     * found no such program running, or a quiet command failed: one that may fail
     * harmlessly); FAILED if it failed, which is reported on stderr. */
    public Ran run (string[] cmd, bool quiet = false) {
        int status;
        string err;
        var why = run_status (cmd, 30, out status, out err);
        if (why != null) {
            if (quiet)
                return Ran.NOTHING;
            stderr.printf ("rice: %s\n", why);
            return Ran.FAILED;
        }
        if (status == 0)
            return Ran.DONE;
        if (quiet || (cmd[0] == "pkill" && status == 1))
            return Ran.NOTHING;
        var said = Common.first_chars (Template.py_strip (err, true, true), 200);
        if (said == "")   // it said nothing itself
            said = status < 0 ? "signal %d ended it".printf (-status) : "exit status %d".printf (status);
        stderr.printf ("rice: %s failed: %s\n", string.joinv (" ", cmd), said);
        return Ran.FAILED;
    }

    // What reads its module only when it starts: (changed path prefix, what to tell)
    public const string[] ON_NEXT_START = {
        "hypr/hyprlock", "hyprlock",
        "hypr/hyprtoolkit", "the password dialog (hyprpolkitagent)",
        "btop/", "btop",
        "gtk-", "GTK apps",
        "qt6ct/", "Qt apps",
    };

    bool touched (string[] changed, string prefix) {
        foreach (var c in changed)
            if (c.has_prefix (prefix))
                return true;
        return false;
    }

    /* the results of the commands that reload name */
    void went (GenericArray<string> done, GenericArray<string> failed, string name, Ran[] results) {
        var any = false;
        foreach (var r in results) {
            if (r == Ran.FAILED) {
                failed.add (name);
                return;
            }
            any = any || r == Ran.DONE;
        }
        if (any)
            done.add (name);
    }

    /* The screens that show another wallpaper than path, by hyprpaper's own word: it takes a moment
     * to put a new one on all of them. */
    string[] still_on_another (string path) {
        string[] names = {};
        var real = Posix.realpath (path) ?? path;   // a link is listed as what it leads to
        for (var look = 0; look < 10; look++) {
            names = {};
            foreach (var line in Common.cmd_out ({"hyprctl", "hyprpaper", "listactive"}).split ("\n")) {
                var at = line.index_of (": ");   // DP-3: /home/you/a wallpaper.png
                if (at > 0 && line.substring (at + 2) != path && line.substring (at + 2) != real)
                    names += line.substring (0, at);
            }
            if (names.length == 0)
                break;
            Thread.usleep (100000);
        }
        return names;
    }

    /* Reload what's running and reads a file that changed. → true if a reload failed
     * (each failure is on stderr). "Reloaded:" names only what did. */
    public bool reload (string[] changed, Template.Dict ctx) throws GLib.Error {
        splash_waits = false;
        // outside a Hyprland session (a chroot, a TTY) nothing of the desktop runs to reload
        var session = (Environment.get_variable ("HYPRLAND_INSTANCE_SIGNATURE") ?? "") != "";
        var done = new GenericArray<string> ();
        var failed = new GenericArray<string> ();

        // only the module hyprland.lua reads: hyprpaper and hypridle have their own reloads
        // below, and hyprlock and the password dialog read theirs when they start
        // (ON_NEXT_START). A full reload resets runtime state (focus mode's look is kept there)
        if (touched (changed, "hypr/theme.lua") && session)
            went (done, failed, "Hyprland", {run ({"hyprctl", "reload"})});
        if (touched (changed, "hypr/hypridle.conf") && session)   // hypridle doesn't reload its config
            went (done, failed, "hypridle", {run ({"pkill", "-x", "hypridle"}),
                                             run ({"hyprctl", "dispatch", "hl.dsp.exec_cmd(\"hypridle\")"})});
        if (touched (changed, "hypr/hyprpaper.conf")) {
            var mons = monitors ();
            if (mons.get_length () > 0) {
                MatchInfo m;
                var conf = read_py (Path.build_filename (ROOT (), "hypr/hyprpaper.conf"));
                var fit = re ("fit_mode\\s*=\\s*(\\S+)").match (conf, 0, out m) ? m.fetch (1) : "cover";
                var screen = ((Template.Dict) ctx["wallpaper"])["screen"].str ();
                Ran[] results = {};
                // no name is every screen, also one that's plugged in later. A screen that was ever told
                // by its name listens only to that, so nobody is, but for those that were before
                results += run ({"hyprctl", "hyprpaper", "wallpaper", ",%s,%s".printf (screen, fit)});
                if (results[0] == Ran.DONE)
                    foreach (var name in still_on_another (screen))
                        results += run ({"hyprctl", "hyprpaper", "wallpaper", "%s,%s,%s".printf (name, screen, fit)});
                went (done, failed, "wallpaper", results);
            } else if (session) {
                stderr.printf ("rice: Hyprland didn't say which screens there are, so the new wallpaper isn't on them. Pick it again with Super + W.\n");
                failed.add ("wallpaper");
            }
        }
        if (touched (changed, "desktop/") && session) {   // its pieces style themselves from desktop/theme.ini;
            // quiet: when it isn't running, there's nothing to reload
            went (done, failed, "desktop", {run ({ROOT () + "/bin/desktop", "reload"}, true)});
            went (done, failed, "notifications", {run ({ROOT () + "/bin/notifications", "reload"}, true)});
        }
        if (touched (changed, "kitty/"))
            went (done, failed, "kitty", {run ({"pkill", "-SIGUSR1", "-x", "kitty"})});
        var tmux_conf = expanduser ("~/.config/tmux/tmux.conf");
        if (touched (changed, "tmux/"))   // quiet: no server, nothing to reload
            went (done, failed, "tmux", {run ({"tmux", "source-file", tmux_conf}, true)});
        if (touched (changed, "nvim/"))   // the keys you gave its commands: an open Neovim watches keys.lua
            done.add ("Neovim");
        if (touched (changed, "plymouth/")) {
            var splash = run ({ROOT () + "/bin/plymouth-build"});
            if (splash == Ran.DONE)
                stdout.printf ("Redrew the boot splash, and `rice plymouth` prints the commands that install it\n");
            else if (splash == Ran.FAILED) {   // logging in again doesn't redraw it: the next apply does
                splash_waits = true;
                stderr.printf ("rice: the boot splash wasn't redrawn: plymouth-build says why above. Fix that, then run rice apply again.\n");
            }
        }
        if (failed.length > 0) {   // each one's reason is above
            string names;
            if (failed.length == 1) {
                names = failed[0];
            } else {
                var all_but_last = new GenericArray<string> ();
                for (var i = 0; i < failed.length - 1; i++)
                    all_but_last.add (failed[i]);
                names = "%s and %s".printf (joined (", ", all_but_last), failed[failed.length - 1]);
            }
            stderr.printf ("rice: %s didn't take the new files. They're drawn, so logging in again picks them up.\n", names);
        }
        if (done.length > 0)
            stdout.printf ("Reloaded: %s\n", joined (", ", done));
        var later = new GenericArray<string> ();
        for (var i = 0; i + 1 < ON_NEXT_START.length; i += 2)
            if (touched (changed, ON_NEXT_START[i]))
                later.add (ON_NEXT_START[i + 1]);
        if (later.length > 0)
            stdout.printf ("Picked up on next start: %s\n", joined (", ", later));
        return failed.length > 0 || splash_waits;
    }

    bool splash_waits = false;   // reload () couldn't redraw it


    // ── Settings outside the project: GTK, Qt, GNOME, the cursor ─────────────
    // The apps own these files and settings; rice only keeps its lines in them in step.

    public const string INTERFACE = "org.gnome.desktop.interface";

    public string[] GTK_INIS () {
        var home = Environment.get_home_dir ();
        return {home + "/.config/gtk-3.0/settings.ini", home + "/.config/gtk-4.0/settings.ini"};
    }

    public string ICON_THEME () {   // tools/icon-folders.sh
        return Environment.get_home_dir () + "/.local/share/icons/Papirus-Crossing/index.theme";
    }

    /* {key: value} of a whole schema in one call (values as gsettings prints them). */
    public HashTable<string, string> gsettings (string schema) {
        var vals = new HashTable<string, string> (str_hash, str_equal);
        // no gsettings / no session bus: nothing to sync
        var out_text = Common.cmd_out ({"gsettings", "list-recursively", schema}, 10);
        foreach (var line in splitlines (out_text)) {
            var parts = split_words (line, 2);
            if (parts.length == 3)
                vals[parts[1]] = parts[2];
        }
        return vals;
    }

    /* Set an org.gnome.desktop.interface string that gsettings has (`have`:
     * gsettings (INTERFACE)) with another value; true if it was set. */
    public bool gset (HashTable<string, string> have, string key, string val) {
        if (!have.contains (key) || Template.py_strip (have[key], true, true, "'") == val)
            return false;
        return run ({"gsettings", "set", INTERFACE, key, val}) == Ran.DONE;
    }

    /* What rewrite () makes of a file's text */
    public delegate string Change (string text) throws GLib.Error;

    /* Rewrite a file as change (text); true if that changed it. A file that isn't
     * there (or can't be read) is left alone. */
    public bool rewrite (string path, Change change) throws GLib.Error {
        string text;
        try {
            text = read_py (path);
        } catch (FileError e) {
            return false;
        }
        var new_text = change (text);
        if (new_text == text)
            return false;
        Leadfile.write_atomic (path, new_text);
        return true;
    }

    /* A change () for rewrite (): each (pattern, replacement) in turn, `subs` in pairs. A
     * replacement is text taken as it is (so a font or theme name is never read as \1 or \n). */
    public Change subst (string[] subs) {
        string[] pairs = subs;
        return (text) => {
            var result = text;
            for (var i = 0; i + 1 < pairs.length; i += 2)
                result = re (pairs[i]).replace_literal (result, -1, 0, pairs[i + 1]);
            return result;
        };
    }

    /* px → pt (toolkits take points; fractional points are fine), e.g. 14 → '10.5'. */
    public string pt (double px) {
        return Template.fmt_double ("%g", Template.py_round (px * 0.75, 1));
    }

    /* QFont strings: "Family,pointSize,pixelSize,…": swap the first two fields, keep the rest
     * (the pattern and its replacement, added to subs) */
    void qfont (GenericArray<string> subs, string key, string fam, string size, bool quote) {
        var q = quote ? "\"" : "";
        subs.add ("(?m)^(%s=%s)[^,\\n]*,[^,\\n]*,".printf (key, q));
        subs.add ("%s=%s%s,%s,".printf (key, q, fam, size));
    }

    /* [font] ui/mono + gtk_size/qt_size → the files and settings GTK and Qt apps read
     * their font from. GTK: gsettings font-name/monospace-font-name and gtk-font-name in
     * both settings.ini (GTK applies the accessibility text scale itself). Qt: qt6ct.conf
     * (what QT_QPA_PLATFORMTHEME=qt6ct apps use; qt5ct.conf too, where there is one)
     * and kdeglobals (KDE apps); Qt ignores GNOME's text scale, so it is multiplied in
     * here. Only the family and size are touched; the apps own the rest of those files.
     * Returns true when something changed. */
    public bool sync_fonts (Template.Dict font, Template.Dict a11y) throws GLib.Error {
        var ui = need (font, "ui").str ();
        var mono_v = need (font, "mono");
        if (!(mono_v is Template.Str))
            throw new Template.Error.TYPE ("font.mono isn't text");   // cmd_apply says which value
        // toolkits want the family, not the " Mono" variant
        var mono = removesuffix (((Template.Str) mono_v).v, " Mono");
        var gtk_px = py_float (need (font, "gtk_size"));
        var qt_px = py_float (need (font, "qt_size"));
        var scale = py_float (need (a11y, "text_scale"));
        var gtk = pt (gtk_px);
        var qt = pt (qt_px * scale);
        var changed = false;

        var have = gsettings (INTERFACE);
        if (gset (have, "font-name", "%s %s".printf (ui, gtk)))
            changed = true;
        if (gset (have, "monospace-font-name", "%s %s".printf (mono, gtk)))
            changed = true;

        foreach (var ini in GTK_INIS ())
            if (rewrite (ini, subst ({"(?m)^gtk-font-name=.*$", "gtk-font-name=%s %s".printf (ui, gtk)})))
                changed = true;

        var cfg = Environment.get_home_dir () + "/.config";
        var qt_subs = new GenericArray<string> ();
        qfont (qt_subs, "general", ui, qt, true);
        qfont (qt_subs, "fixed", mono, qt, true);
        foreach (var conf in new string[] {cfg + "/qt6ct/qt6ct.conf", cfg + "/qt5ct/qt5ct.conf"})
            if (rewrite (conf, subst (qt_subs.data)))
                changed = true;
        var least = qt_px - 3;   // max (qt_px - 3, 8)
        var small = pt ((8 > least ? 8 : least) * scale);
        var kde_subs = new GenericArray<string> ();
        qfont (kde_subs, "font", ui, qt, false);
        qfont (kde_subs, "menuFont", ui, qt, false);
        qfont (kde_subs, "toolBarFont", ui, qt, false);
        qfont (kde_subs, "fixed", mono, qt, false);
        qfont (kde_subs, "smallestReadableFont", ui, small, false);
        if (rewrite (cfg + "/kdeglobals", subst (kde_subs.data)))
            changed = true;
        return changed;
    }

    /* [input] cursor_theme → everywhere apps look for it: gsettings cursor-theme (GTK4
     * and portal-aware apps follow at once), gtk-cursor-theme-name in both settings.ini
     * (GTK3), ~/.icons/default/index.theme (X11 apps under XWayland, and anything that
     * asks for the "default" theme) and the running Hyprland (hyprctl setcursor);
     * hyprland.lua exports XCURSOR_THEME / HYPRCURSOR_THEME for apps started after it.
     * Returns true when something changed. */
    public bool sync_cursor (Template.Value name_value, Template.Value size) throws GLib.Error {
        var name = name_value.str ();
        var changed = gset (gsettings (INTERFACE), "cursor-theme", name);
        var line = "gtk-cursor-theme-name=" + name;

        foreach (var ini in GTK_INIS ()) {
            if (rewrite (ini, (text) => {   // replace it, or add it
                    var ours = re ("(?m)^gtk-cursor-theme-name=.*$");
                    if (ours.match (text))
                        return ours.replace_literal (text, -1, 0, line);
                    var body = Template.py_strip (text, false, true, "\n");
                    return (re ("(?m)^\\[").match (body) ? body : "[Settings]" + (body != "" ? "\n" : "") + body) + "\n" + line + "\n";
                }))
                changed = true;
        }
        var default_theme = Environment.get_home_dir () + "/.icons/default/index.theme";
        var want = "[Icon Theme]\n# Written by `rice apply` from rice.toml [input] cursor_theme\nInherits=%s\n".printf (name);
        var old = "";   // of a file that's there and can't be read, or isn't text: someone else's
        var none = false;
        try {
            old = read_py (default_theme);
        } catch (FileError.NOENT e) {
            none = true;
        } catch (GLib.Error e) {
        }
        if (none || (old != want && old.contains ("`rice apply`"))) {   // never someone else's file
            DirUtils.create_with_parents (Path.get_dirname (default_theme), 0777);
            Leadfile.write_atomic (default_theme, want, 0644);
            changed = true;
        }
        if (changed)   // quiet: not in a Hyprland session
            run ({"hyprctl", "setcursor", name, py_int (size).to_string ()}, true);
        return changed;
    }

    /* Make GTK, Qt/portal-aware apps and the icon set follow a dark or light theme:
     * gsettings color-scheme + gtk-theme, prefer-dark in the GTK settings.ini files, and
     * which Papirus the Papirus-Crossing icon theme inherits (light glyphs on dark panels
     * or dark ones on light). Returns true when something changed. */
    public bool sync_variant (string variant) throws GLib.Error {
        var dark = variant == "dark";
        var changed = false;
        string[] want = {"color-scheme", dark ? "prefer-dark" : "prefer-light",
                         "gtk-theme", dark ? "Adwaita-dark" : "Adwaita"};
        var have = gsettings (INTERFACE);
        for (var i = 0; i < want.length; i += 2) {
            var cur = Template.py_strip (have[want[i]] ?? "", true, true, "'");
            if (cur != "" && gset (have, want[i], want[i + 1]))
                changed = true;
        }
        foreach (var ini in GTK_INIS ())
            if (rewrite (ini, subst ({
                    "(?m)^gtk-application-prefer-dark-theme=.*$", "gtk-application-prefer-dark-theme=%d".printf (dark ? 1 : 0),
                    "(?m)^gtk-theme-name=Adwaita(-dark)?$", "gtk-theme-name=" + want[3]})))
                changed = true;
        // (left alone while tools/icon-folders.sh hasn't built it)
        var papirus = dark ? "Papirus-Dark,breeze-dark" : "Papirus,breeze";
        if (rewrite (ICON_THEME (), subst ({"(?m)^Inherits=.*$", "Inherits=%s,hicolor".printf (papirus)}))) {
            run ({"gtk-update-icon-cache", "-f", "-q", Path.get_dirname (ICON_THEME ())});
            changed = true;
        }
        return changed;
    }

    /* [accessibility] → the desktop-wide GNOME settings GTK/Qt apps read: text size,
     * cursor size, animations, and whether the screen reader / on-screen keyboard are on.
     * The cursor size is also set in the running Hyprland. Returns true when something changed. */
    public bool sync_a11y (Template.Dict a) throws GLib.Error {
        var apps = "org.gnome.desktop.a11y.applications";
        string[] want = {
            INTERFACE, "text-scaling-factor", Template.fmt_double ("%g", py_float (need (a, "text_scale"))),
            INTERFACE, "cursor-size", py_int (need (a, "cursor_size")).to_string (),
            INTERFACE, "enable-animations", need (a, "reduce_motion").truth () ? "false" : "true",
            INTERFACE, "toolkit-accessibility", need (a, "screen_reader").truth () ? "true" : "false",
            apps, "screen-reader-enabled", need (a, "screen_reader").truth () ? "true" : "false",
            apps, "screen-keyboard-enabled", need (a, "keyboard").truth () ? "true" : "false",
        };
        // Only push values that changed in rice.toml since the last apply, so a toggle made
        // in the session (Super + Alt + S turning Orca on) isn't undone by an unrelated apply.
        var applied_file = STATE () + "/a11y-applied.json";
        Template.Value applied_value = new Template.Dict ();
        try {
            var parser = new Json.Parser ();
            parser.load_from_data (read_py (applied_file));
            if (parser.get_root () != null)   // an empty file isn't JSON
                applied_value = Template.from_json (parser.get_root ());
        } catch (GLib.Error e) {
        }
        var changed = false;
        var have = new HashTable<string, HashTable<string, string>> (str_hash, str_equal);
        foreach (var schema in new string[] {INTERFACE, apps})
            have[schema] = gsettings (schema);
        if (!(applied_value is Template.Dict))   // not a table: it stops here, after the reads
            throw new Exit.MESSAGE ("rice: %s isn't what rice writes there. Delete it, then %s.", shown (applied_file), AGAIN ());
        var applied = (Template.Dict) applied_value;
        for (var i = 0; i < want.length; i += 3) {
            var schema = want[i];
            var key = want[i + 1];
            var val = want[i + 2];
            var was = applied[schema + "." + key];
            if (was is Template.Str && ((Template.Str) was).v == val)
                continue;
            var cur = have[schema][key] ?? "";
            if (cur == "")   // nowhere to set it now: not applied, so the next apply tries again
                continue;
            double x = 0, y = 0;
            var numbers = Template.parse_float (cur, out x) && Template.parse_float (val, out y);
            var same = numbers ? x == y : cur == val;
            if (!same) {
                if (run ({"gsettings", "set", schema, key, val}) != Ran.DONE)
                    continue;
                changed = true;
                if (key == "cursor-size") {
                    var theme = Template.py_strip (have[INTERFACE]["cursor-theme"] ?? "'default'", true, true, "'");
                    // quiet: not in a Hyprland session
                    run ({"hyprctl", "setcursor", theme != "" ? theme : "default", val}, true);
                }
            }
            applied[schema + "." + key] = new Template.Str (val);
        }
        try {
            DirUtils.create_with_parents (STATE (), 0777);
            Leadfile.write_atomic (applied_file, Template.json_dumps (applied));
        } catch (GLib.Error e) {
        }
        return changed;
    }


    // ── Commands ─────────────────────────────────────────────────────────────

    public void cmd_apply (bool verbose = false) throws Exit, GLib.Error {
        again_ = "run rice apply again";
        // One at a time (Settings, setwall and a terminal may overlap): a second apply waits,
        // then renders the newer rice.toml, so no output is left from the older one.
        var held = Leadfile.locked (Leadfile.APPLY_LOCK ());
        var ctx = context ();
        var changed = render_all (ctx);
        remove_old_copies ();
        var n = changed.length;
        var early = false;    // the last apply stopped before its reload
        var splash = false;   // …or couldn't draw the boot splash
        foreach (var f in to_reload ())
            if (!(f in changed)) {
                changed += f;
                if (f.has_prefix ("plymouth/"))
                    splash = true;
                else
                    early = true;
            }
        var a11y = (Template.Dict) ctx["a11y"];
        var input = (Template.Dict) ctx["input"];
        var theme = ctx["theme"].str ();
        // what stops the settings outside the project never stops the reload: the files are
        // drawn, and the next apply would find nothing changed. It's thrown at the end
        GLib.Error? stopped = null;
        try {
            if (sync_fonts ((Template.Dict) ctx["font"], a11y))
                stdout.printf ("Set the app fonts (GTK apps follow now or on restart, Qt apps on restart)\n");
            if (sync_cursor (need (input, "cursor_theme"), need (a11y, "cursor_size")))
                stdout.printf ("Set the cursor theme to %s (GTK4 apps follow now, others when restarted)\n",
                               need (input, "cursor_theme").str ());
            if (sync_variant (ctx["variant"].str ()))
                stdout.printf ("Set GTK, Qt and the icons to %s (open apps pick it up on restart)\n", ctx["variant"].str ());
            if (sync_a11y (a11y))
                stdout.printf ("Applied the accessibility settings (text size, cursor, animations)\n");
        } catch (Template.Error e) {   // a number or text of the wrong kind in rice.toml: say which
            stopped = new Exit.MESSAGE ("rice: %s Fix it, then %s.", wrong_kind (settings ()), AGAIN ());
        } catch (GLib.Error e) {
            stopped = e;
        }
        if (changed.length == 0) {
            if (stopped != null)
                throw stopped;
            stdout.printf ("Everything is up to date (%s).\n", theme);
            return;
        }
        if (early)
            stdout.printf ("The last apply didn't finish. This one goes on with what it left\n");
        else if (splash)
            stdout.printf ("The boot splash wasn't redrawn last time. This apply tries again\n");
        if (n > 0)
            stdout.printf ("Drew %d file%s in %s\n", n, n != 1 ? "s" : "", theme);
        foreach (var c in verbose ? changed : new string[0])
            stdout.printf ("  wrote %s\n", c);
        var failed = reload (changed, ctx);   // what failed is on stderr; "Reloaded:" names the rest
        if (splash_waits)   // the rest is told: only the splash is left for the next apply
            keep_to_reload ({"plymouth/"}, true);
        else
            FileUtils.unlink (TO_RELOAD ());
        if (stopped != null)
            throw stopped;
        if (failed)
            throw new Exit.STATUS ("");
        held.release ();
    }

    public void cmd_theme (string[] args) throws Exit, GLib.Error {
        again_ = null;
        var active = member (settings (), "theme");
        var names = theme_names ();
        string? active_name = (active is Template.Str) ? ((Template.Str) active).v : null;
        if (args.length == 0) {
            foreach (var n in names)
                stdout.printf ("%s%s\n", n == active_name ? "* " : "  ", n);
            return;
        }
        var name = args[0].make_valid ();
        // load_theme validates; compare with the active theme unless its file is gone
        var have = new GenericArray<string> ();
        if (active_name != null && active_name in names) {
            try {
                foreach (var k in load_theme (active).keys.data)
                    have.add (k.str ());
            } catch (GLib.Error e) {   // a broken theme can always be left
            }
        }
        var theirs = new HashTable<string, bool> (str_hash, str_equal);
        foreach (var k in load_theme (new Template.Str (name)).keys.data)
            theirs[k.str ()] = true;
        var missing = new GenericArray<string> ();
        foreach (var k in have.data)
            if (!theirs.contains (k) && !(k in missing.data))
                missing.add (k);
        if (missing.length > 0) {
            missing.sort (strcmp);
            throw new Exit.MESSAGE ("rice: %s is missing colours: %s. Add them to themes/%s.toml, then try again.",
                                    name, joined (", ", missing), name);
        }
        theme_variant (new Template.Str (name));   // before it's saved: every apply would stop at it
        Leadfile.set_key (LEAD (), null, "theme", string_node (name));
        stdout.printf ("Set the theme to %s\n", name);
        cmd_apply ();
    }

    /* The type a TOML value has: dict, list, bool, int, float or str; a date or a time
     * (Toml gives their text) is "datetime" */
    string py_type (Json.Node node, bool date = false) {
        switch (node.get_node_type ()) {
        case Json.NodeType.OBJECT:
            return "dict";
        case Json.NodeType.ARRAY:
            return "list";
        case Json.NodeType.NULL:
            return "NoneType";
        default:
            var t = node.get_value_type ();
            if (t == typeof (bool))
                return "bool";
            if (t == typeof (int64))
                return "int";
            if (t == typeof (double))
                return "float";
            return date ? "datetime" : "str";
        }
    }

    /* The date or time TOML read from text, as rice set keeps it:
     * 1979-05-27T07:32:00Z → "1979-05-27 07:32:00+00:00", 07:32:00.5 → "07:32:00.500000" */
    string datetime_str (string text) {
        MatchInfo m;
        if (!re ("^(\\d{4}-\\d{2}-\\d{2})?[Tt ]?(?:(\\d{2}:\\d{2}:\\d{2})(?:\\.(\\d+))?([Zz]|[+-]\\d{2}:\\d{2})?)?$")
                .match (text, 0, out m))
            return text;
        var day = m.fetch (1) ?? "";
        var time = m.fetch (2) ?? "";
        if (time == "")
            return day;
        var micros = m.fetch (3) ?? "";
        micros = (micros + "000000").substring (0, 6);
        var clock = time + (micros != "000000" ? "." + micros : "");
        var zone = m.fetch (4) ?? "";
        if (zone == "Z" || zone == "z")
            zone = "+00:00";
        return day == "" ? clock : "%s %s%s".printf (day, clock, zone);
    }

    /* A `rice set` value in the type the key already has (6, not "6", for a number),
     * or for a new key: a number or true/false if it reads as one, else text. */
    public Json.Node typed (string text, Json.Node? current) throws Exit, Template.Error {
        if (current != null && py_type (current) == "str")
            return string_node (text);
        Json.Node value;
        var date = false;
        try {
            value = Toml.parse ("v = " + text).get_object ().get_member ("v");
            // TOML's strings start with a quote: an unquoted one is a date or a time
            var start = Template.py_strip (text, true, false, " \t");
            if (py_type (value) == "str" && !start.has_prefix ("\"") && !start.has_prefix ("'")) {
                date = true;
                value = string_node (datetime_str (value.get_string ()));
            }
        } catch (Toml.Error e) {
            value = string_node (text);
        }
        if (current == null || py_type (value, date) == py_type (current))
            return value;
        if (py_type (current) == "float" && py_type (value, date) == "int") {
            var f = new Json.Node (Json.NodeType.VALUE);
            f.set_double ((double) value.get_int ());
            return f;
        }
        string kind;
        switch (py_type (current)) {
        case "bool":
            kind = "true or false";
            break;
        case "int":
            kind = "a whole number";
            break;
        case "float":
            kind = "a number";
            break;
        case "list":
            kind = "a list";
            break;
        default:
            kind = "a value";
            break;
        }
        throw new Exit.MESSAGE ("rice: %s isn't %s, as the value it replaces (%s) is. Give %s instead.",
                                Template.str_repr (text), kind, Template.json_dumps (Template.from_json (current)), kind);
    }

    /* Whether [section] (by its dotted name) is a table in `table` */
    bool has_section (Json.Object table, string section) {
        var at = table;
        foreach (var part in section.split (".")) {
            if (!at.has_member (part) || at.get_member (part).get_node_type () != Json.NodeType.OBJECT)
                return false;
            at = at.get_object_member (part);
        }
        return section != "";
    }

    /* rice set SECTION.KEY VALUE: change one value in rice.toml (scripts use it, e.g.
     * setwall), keeping the key's type: `rice set shape.radius 6` writes a number. */
    public void cmd_set (string[] args) throws Exit, GLib.Error {
        again_ = null;
        if (args.length != 2 || !args[0].contains (".") || args[0].has_suffix ("."))
            usage ("use it as rice set SECTION.KEY VALUE.");
        if (!args[1].validate ())   // rice.toml is UTF-8, and a path with other letters in it would name no file
            throw new Exit.MESSAGE ("rice: not saved: the value isn't UTF-8 text. If it's a file's name, rename the file, then try again.");
        var dot = args[0].last_index_of_char ('.');
        var section = args[0].substring (0, dot);
        var key = args[0].substring (dot + 1);
        var table = new Json.Node (Json.NodeType.OBJECT);
        table.set_object (settings ());   // a deleted key keeps its default's type
        // no name before the dot is a section named "", which isn't there (split gives no parts)
        foreach (var part in section == "" ? new string[] {""} : section.split (".")) {
            var empty = new Json.Node (Json.NodeType.OBJECT);
            empty.set_object (new Json.Object ());
            if (table.get_node_type () == Json.NodeType.OBJECT && table.get_object ().has_member (part))
                table = table.get_object ().get_member (part);
            else
                table = empty;
        }
        if (table.get_node_type () != Json.NodeType.OBJECT)   // not a table: nothing can be set in it
            throw new Exit.MESSAGE ("rice: not saved: [%s] in rice.toml is a value, not a section. "
                                    + "Check the section's name, then try again.", section);
        var current = table.get_object ().has_member (key) ? table.get_object ().get_member (key) : null;
        var value = typed (args[1], current);
        try {
            try {
                Leadfile.set_key (LEAD (), section, key, value);
            } catch (Leadfile.KeyError e) {   // a section of hyppuccin's that was deleted is added again
                if (!has_section (Leadfile.DEFAULTS (), section))
                    throw e;
                var entries = new Json.Object ();
                entries.set_member (key, value);
                try {
                    Leadfile.set_section (LEAD (), section, entries);
                } catch (Toml.Error twice) {   // it's there, written another way (font = { … })
                    throw e;
                }
            }
        } catch (Leadfile.KeyError e) {
            throw new Exit.MESSAGE ("rice: not saved: %s. Check the section's name in rice.toml, then try again.", e.message);
        } catch (Toml.Error e) {
            throw new Exit.MESSAGE ("rice: not saved: rice.toml wouldn't read with that value (%s). Check the value, then try again.",
                                    Toml.mistake (e));
        }
    }

    public void cmd_wallpaper (string[] args) throws GLib.Error {
        again_ = null;
        var path = ROOT () + "/hypr/scripts/setwall.sh";
        string[] argv = {"setwall"};
        foreach (var a in args)
            argv += a;
        stdout.flush ();
        Posix.execv (path, argv);   // only past it when it couldn't start
        throw new FileError.FAILED ("%s.", Common.couldnt ("start", rel (path), Posix.errno));
    }

    /* The theme lives in /usr/share and the initramfs, so only print the commands. */
    public void plymouth_hint () throws Exit, GLib.Error {
        int status;
        var held = Leadfile.locked (Leadfile.APPLY_LOCK ());   // not while an apply redraws the same images
        stdout.flush ();
        Process.spawn_sync (null, {ROOT () + "/bin/plymouth-build"}, null,
                            SpawnFlags.CHILD_INHERITS_STDIN, null, null, null, out status);
        held.release ();
        if (!(Process.if_exited (status) && Process.exit_status (status) == 0))
            throw new Exit.MESSAGE ("rice: plymouth-build failed, so there's nothing to install. Fix what it says above, then run rice plymouth again.");
        var src = shell_word (ROOT () + "/plymouth/rice");   // a folder with a space in its name
        stdout.printf ("Boot splash (it needs sudo, and rebuilds the initramfs):\n");
        stdout.printf ("  sudo install -d /usr/share/plymouth/themes/rice\n");
        stdout.printf ("  sudo install -m644 %s/rice.plymouth %s/rice.script %s/*.png /usr/share/plymouth/themes/rice/\n", src, src, src);
        stdout.printf ("  sudo plymouth-set-default-theme -R rice\n");
        stdout.puts (kernel_line ());
    }

    /* The kernel's `splash`, once: nothing when this computer was started with it, and else
     * how to add it where its boot loader keeps the kernel's options. */
    public string kernel_line () {
        string started;
        try {
            FileUtils.get_contents ((system_root ?? "") + "/proc/cmdline", out started);
        } catch (FileError e) {
            started = "";
        }
        if ("splash" in started.make_valid ().strip ().split (" "))
            return "";
        var once = "Kernel command line, once (adds `splash` after `quiet`):\n";
        switch (boot_loader ()) {
        case "grub":
            return once + "  sudo sed -i '/^GRUB_CMDLINE_LINUX_DEFAULT=/{/splash/!s/quiet/quiet splash/}' /etc/default/grub\n"
                   + "  sudo grub-mkconfig -o /boot/grub/grub.cfg\n";
        case "systemd-boot":
            // find, as root: where only root may read /boot, a *.conf typed here would match nothing
            return once + "  sudo find /boot/loader/entries -name '*.conf' -exec sed -i "
                   + "'/^options/{/ splash/!s/ quiet/ quiet splash/}' '{}' +\n";
        default:
            return "Kernel command line, once: add `splash` where your boot loader keeps the kernel's options.\n";
        }
    }

    public string? system_root = null;   // the checks' own /

    /* "systemd-boot", "grub" or "": the one that started this computer says so to UEFI. On
     * BIOS, and where it says nothing, GRUB is known by its settings file. */
    string boot_loader () {
        uint8[] data;
        var name = new StringBuilder ();
        try {
            FileUtils.get_data ((system_root ?? "") + "/sys/firmware/efi/efivars/LoaderInfo-4a67b082-0a4c-41cf-b6c7-440b29bb8c4f", out data);
            for (var i = 4; i < data.length; i += 2)   // four bytes of flags, then UTF-16
                if (data[i] >= 0x20 && data[i] < 0x7f)
                    name.append_c ((char) data[i]);
        } catch (FileError e) {
        }
        if (name.str.has_prefix ("systemd-boot"))
            return "systemd-boot";
        if (name.str.has_prefix ("GRUB") || FileUtils.test ((system_root ?? "") + "/etc/default/grub", FileTest.EXISTS))
            return "grub";
        return FileUtils.test ((system_root ?? "") + "/boot/loader/entries", FileTest.IS_DIR) ? "systemd-boot" : "";
    }

    /* A path as one word of a shell command: in quotes when it needs them */
    string shell_word (string path) {
        return re ("^[\\w@%+=:,./-]+$").match (path) ? path : Shell.quote (path);
    }


    // ── rice check ───────────────────────────────────────────────────────────

    // Colour literals that would bypass the theme: #rgb, #rgba, #rrggbb and #rrggbbaa (Qt:
    // #aarrggbb), rgb()/rgba() with hex, commas or spaces (CSS 4), hsl()/hsla(), oklch(),
    // oklab(), lab(), lch() and hwb(), Hyprland's 0xaarrggbb (0X too: Lua and Python take
    // it), and ANSI truecolour and 256-colour escapes. A terminal's own colours (\033[34m)
    // follow its theme, named colours read as words, and url(#fade) names an SVG part:
    // none of them is matched.
    public Regex COLOR_RE () {
        return re ("(?<![\\w&])(?<!url\\()#(?:[0-9a-fA-F]{6}(?:[0-9a-fA-F]{2})?|[0-9a-fA-F]{3,4})(?![0-9a-fA-F])"
                   + "|rgba?\\((?:[0-9a-fA-F]{6,8}|\\s*\\d{1,3}%?\\s*[,\\s]\\s*\\d{1,3}%?\\s*[,\\s]\\s*\\d{1,3})"
                   + "|\\b(?:hsla?|oklch|oklab|lab|lch|hwb)\\(\\s*[\\d.]"
                   + "|0[xX][0-9a-fA-F]{8}"
                   + "|[34]8;2;\\d{1,3};\\d{1,3};\\d{1,3}|[34]8;5;\\d{1,3}");
    }

    public Regex NEUTRAL () {
        return re ("(?i)#(?:ff)?(?:000000|ffffff)(?:[0-9a-f]{2})?\\b"
                   + "|#(?:000|fff)[0-9a-f]?\\b"
                   + "|rgba?\\((?:000000|ffffff)"
                   + "|rgba?\\(\\s*(?:0\\s*[,\\s]\\s*0\\s*[,\\s]\\s*0|255\\s*[,\\s]\\s*255\\s*[,\\s]\\s*255)\\b"
                   + "|0x[0-9a-f]{2}(?:000000|ffffff)", RegexCompileFlags.ANCHORED);
    }

    // "" = a script with no extension (rice-settings, hyppuccin…); a binary one doesn't read
    // as text. .svg: the bar's mug (desktop/mug.svg.tmpl). .vala: hyppuccin's programs
    public const string[] TEXT_EXT = {".css", ".rasi", ".conf", ".lua", ".py", ".sh", ".fish", ".jsonc", ".json", ".toml",
                                      ".theme", ".ini", ".svg", ".vala", ""};

    Regex? template_value = null;

    /* {{ … }}: a template's value */
    Regex TEMPLATE_VALUE () {
        if (template_value == null)
            template_value = re ("\\{\\{.*?\\}\\}");
        return template_value;
    }

    public int cmd_check () throws Exit, GLib.Error {
        again_ = "run rice check again";
        // themes/ holds the colours; web/ (the website) shows every theme's on purpose;
        // distro/ builds the ISO, and no installed hyppuccin has it
        string[] unchecked = {"themes", "web", "distro"};
        // rice's own help (rice.vala) shows colours; make-themes holds the published
        // palettes the theme files come from
        var root = ROOT ();
        string[] exempt = {LEAD (), Path.build_filename (root, "rice.vala"),
                           Path.build_filename (root, "tools/make-themes.vala")};
        var generated = new HashTable<string, bool> (str_hash, str_equal);
        foreach (var t in templates ())
            generated[Path.build_filename (Path.get_dirname (t), stem (Path.get_basename (t)))] = true;
        var problems = 0;
        var colour = COLOR_RE ();
        var neutral = NEUTRAL ();
        foreach (var p in project_files (unchecked)) {
            if (generated.contains (p) || p in exempt)
                continue;
            var name = Path.get_basename (p);
            var tmpl = suffix_of (name) == ".tmpl";
            if (!(suffix_of (tmpl ? stem (name) : name) in TEXT_EXT))
                continue;
            string[] lines;
            try {
                lines = check_lines (p);
            } catch (GLib.Error e) {
                continue;
            }
            for (var n = 0; n < lines.length; n++) {
                // a template may only take colours from the theme: {{ c.x }}
                var literal = tmpl ? TEMPLATE_VALUE ().replace_literal (lines[n], -1, 0, "") : lines[n];
                MatchInfo m;
                for (var found = colour.match (literal, 0, out m); found; found = m.next ()) {
                    var text = m.fetch (0);
                    if (neutral.match (text))
                        continue;
                    stdout.printf ("  %s:%d: %s\n", rel (p), n + 1, text);
                    problems++;
                }
            }
        }
        // every theme must define the same colours
        var names = theme_names ();
        var sets = new GenericArray<HashTable<string, bool>> ();
        var allkeys = new HashTable<string, bool> (str_hash, str_equal);
        foreach (var n in names) {
            var keys = new HashTable<string, bool> (str_hash, str_equal);
            foreach (var k in load_theme (new Template.Str (n)).keys.data) {
                keys[k.str ()] = true;
                allkeys[k.str ()] = true;
            }
            sets.add (keys);
        }
        for (var i = 0; i < names.length; i++) {
            var lacking = new GenericArray<string> ();
            foreach (var k in allkeys.get_keys ())
                if (!sets[i].contains (k))
                    lacking.add (k);
            if (lacking.length > 0) {
                lacking.sort (strcmp);
                stdout.printf ("  themes/%s.toml is missing: %s\n", names[i], joined (", ", lacking));
                problems++;
            }
        }
        problems += check_sizes (generated);
        // rice.toml [shortcuts.*]: names hyppuccin has, keys that are keys, none shared
        foreach (var p in Shortcuts.problems (settings ())) {
            stdout.printf ("  rice.toml %s\n", p);
            problems++;
        }
        if (problems == 0)
            stdout.printf ("  Nothing typed in by hand, every theme whole, every shortcut fine\n");
        else
            stdout.printf ("  %d problem%s\n", problems, problems != 1 ? "s" : "");
        return problems > 0 ? 1 : 0;
    }

    // Sizes (DESIGN.md): hyppuccin's own UI takes every padding, margin, gap and text
    // size from rice.toml ([space], [size], font.size → type). These are the files that
    // draw it; the lock screen, the boot splash and other people's apps are exceptions.
    public const string[] SIZED = {"desktop/*.vala", "settings/*.vala", "settings/pages/*.vala", "viewer/*.vala", "browser/*.vala",
                                   "desktop/kit.css.tmpl"};

    public Regex PX_RE () {   // 12px (not {{ x }}px or {X}px)
        return re ("(?<![\\w.{-])(\\d+(?:\\.\\d+)?)px");
    }

    public Regex FONT_RE () {   // font-size: 1.3rem
        return re ("font-size:\\s*\\d");
    }

    /* Vala: box.spacing = 8, Object (spacing: 8), { margin_top = 4 }, set_margin_top (4),
     * set_size_request (300, -1) or (-1, 40), set_default_size, new Gtk.Box (…, 8) */
    public Regex VALA_KW_RE () {
        return re ("(?<![:\\w])(?:spacing|margin_(?:top|bottom|start|end)|pixel_size|(?:default|content)_(?:width|height)"
                   + "|(?:width|height)_request)\\s*[:=]\\s*([1-9]\\d*)\\b"
                   + "|\\bset_(?:spacing|margin_\\w+|pixel_size)\\s*\\(\\s*([1-9]\\d*)\\s*\\)"
                   + "|\\bset_(?:size_request|default_size)\\s*\\(\\s*(?:([1-9]\\d*)\\s*[,)]|[^,()]*,\\s*([1-9]\\d*)\\s*\\))"
                   + "|\\bBox\\s*\\(\\s*[\\w.]+\\s*,\\s*([1-9]\\d*)\\s*\\)");
    }

    // a text size typed into Pango markup (size='4000', letter_spacing='2400'), a double
    // quote escaped as in Vala: size=\"x-large\"
    public Regex PANGO_RE () {
        return re ("\\b(?:size|font_size|letter_spacing)=\\\\?([\"'])(?:\\d+(?:pt|px)?|x{0,2}-?(?:small|large)|medium|smaller|larger)\\\\?\\1");
    }

    public const string[] LINES = {"0", "1", "2"};   // px that are lines and marks, not sizes (DESIGN.md → Shape, lines and glass)

    /* ROOT.glob (pattern) for "folder/*.ext" or a plain path: what's there, in no order */
    string[] glob (string pattern) {
        var slash = pattern.last_index_of_char ('/');
        var folder = Path.build_filename (ROOT (), pattern.substring (0, slash));
        var name = pattern.substring (slash + 1);
        var path = Path.build_filename (ROOT (), pattern);
        if (!name.has_prefix ("*"))
            return FileUtils.test (path, FileTest.EXISTS) ? new string[] {path} : new string[0];
        string[] found = {};
        try {
            var dir = Dir.open (folder);
            string? f;
            while ((f = dir.read_name ()) != null)
                if (f.has_suffix (name.substring (1)))
                    found += Path.build_filename (folder, f);
        } catch (FileError e) {
        }
        return found;
    }

    /* A line of Vala without its comments (line comments, and block ones, which may span
     * lines: `state` carries them, and a triple-quoted string that does); strings stay, as
     * they're drawn */
    string vala_code (string line, ref int state) {
        var b = new StringBuilder ();
        int i = 0, n = line.length;
        while (i < n) {
            if (state == 1) {   // in a /* comment */
                var end = line.index_of ("*/", i);
                if (end < 0)
                    return b.str;
                i = end + 2;
                state = 0;
                continue;
            }
            if (state == 2) {   // in a """ string """
                var end = line.index_of ("\"\"\"", i);
                if (end < 0) {
                    b.append (line.substring (i));
                    return b.str;
                }
                b.append (line.substring (i, end + 3 - i));
                i = end + 3;
                state = 0;
                continue;
            }
            var rest = line.offset (i);
            if (rest.has_prefix ("//"))
                return b.str;
            if (rest.has_prefix ("/*")) {
                state = 1;
                i += 2;
                continue;
            }
            if (rest.has_prefix ("\"\"\"")) {
                b.append ("\"\"\"");
                state = 2;
                i += 3;
                continue;
            }
            var c = line[i];
            if (c == '"' || c == '\'') {   // a string or a character, to its end
                var j = i + 1;
                while (j < n && line[j] != c)
                    j += line[j] == '\\' ? 2 : 1;
                j = int.min (j + 1, n);
                b.append (line.substring (i, j - i));
                i = j;
                continue;
            }
            b.append_c (c);
            i++;
        }
        return b.str;
    }

    /* Sizes typed into a file that draws hyppuccin's UI instead of coming from
     * rice.toml (`generated`: the files templates draw, left out). A line saying
     * "own size" is a listed exception (a menu's width, a picture), see DESIGN.md →
     * Exceptions. */
    public int check_sizes (HashTable<string, bool> generated) throws RegexError {
        var problems = 0;
        var seen = new HashTable<string, bool> (str_hash, str_equal);
        var files = new GenericArray<string> ();
        foreach (var pattern in SIZED)
            foreach (var f in glob (pattern))
                if (FileUtils.test (f, FileTest.IS_REGULAR) && !generated.contains (f) && !seen.contains (f)) {
                    seen[f] = true;
                    files.add (f);
                }
        files.sort (Common.path_cmp);
        var css_comment = re ("/\\*.*?\\*/");
        var px_re = PX_RE ();
        var font_re = FONT_RE ();
        var vala_kw_re = VALA_KW_RE ();
        var pango_re = PANGO_RE ();
        foreach (var p in files.data) {
            string[] lines;
            try {
                lines = check_lines (p);
            } catch (GLib.Error e) {
                continue;
            }
            var vala = suffix_of (Path.get_basename (p)) == ".vala";
            var in_comment = false;
            var state = 0;
            for (var n = 0; n < lines.length; n++) {
                if ("own size" in lines[n])
                    continue;
                var code = TEMPLATE_VALUE ().replace_literal (lines[n], -1, 0, "");   // template values
                if (vala) {                                         // Vala comments
                    code = vala_code (code, ref state);
                } else {                                            // CSS comments, also over several lines
                    if (in_comment) {
                        var end = code.index_of ("*/");
                        if (end < 0) {
                            code = "";
                        } else {
                            code = code.substring (end + 2);
                            in_comment = false;
                        }
                    }
                    code = css_comment.replace_literal (code, -1, 0, "");
                    var open = code.index_of ("/*");
                    if (open >= 0) {
                        code = code.substring (0, open);
                        in_comment = true;
                    }
                }
                var found = new GenericArray<string> ();
                MatchInfo m;
                for (var ok = px_re.match (code, 0, out m); ok; ok = m.next ())
                    if (!(m.fetch (1) in LINES))
                        found.add (m.fetch (1));
                for (var ok = font_re.match (code, 0, out m); ok; ok = m.next ())
                    found.add (m.fetch (0));
                if (vala) {
                    for (var ok = vala_kw_re.match (code, 0, out m); ok; ok = m.next ())
                        found.add (m.fetch (0));
                    for (var ok = pango_re.match (code, 0, out m); ok; ok = m.next ())
                        found.add (m.fetch (0));
                }
                foreach (var f in found.data) {
                    stdout.printf ("  %s:%d: %s%s (use a value from rice.toml, DESIGN.md)\n", rel (p), n + 1, f,
                                   f.get_char ().isdigit () ? "px" : "");
                    problems++;
                }
            }
        }
        return problems;
    }

    /* A mistake in the arguments: said on stderr, exit 2, before anything runs (main says it). */
    public void usage (string text) throws Exit {
        throw new Exit.USAGE ("rice: %s See rice --help.", text);
    }

    const string[] SUBCOMMANDS = {"apply", "theme", "set", "wallpaper", "wall", "check", "plymouth"};

    /* rice's command line (without the program's name) → its exit status */
    public int command (string[] args) throws Exit, GLib.Error {
        var cmd = args.length > 0 ? args[0] : "help";
        var rest = args.length > 1 ? args[1:args.length] : new string[0];
        var asks_help = false;
        foreach (var a in rest)
            asks_help = asks_help || a == "-h" || a == "--help";
        if (cmd == "help" || cmd == "-h" || cmd == "--help" || (cmd in SUBCOMMANDS && asks_help)) {
            stdout.printf ("%s\n", DOC);   // every subcommand's help is this one page, as hyppuccin's
            return 0;
        }
        if ((cmd == "check" || cmd == "plymouth") && rest.length > 0)
            usage ("rice %s takes no options.".printf (cmd));
        if (cmd == "theme" && (args.length > 2 || (rest.length > 0 && rest[0].has_prefix ("-"))))
            usage ("use it as rice theme, or rice theme NAME.");
        if (cmd == "apply" && (rest.length == 0 || (rest.length == 1 && (rest[0] == "-v" || rest[0] == "--verbose"))))
            cmd_apply (args.length > 1);
        else if (cmd == "theme")
            cmd_theme (rest);
        else if (cmd == "set")
            cmd_set (rest);
        else if (cmd == "wallpaper" || cmd == "wall")
            cmd_wallpaper (rest);
        else if (cmd == "check")
            return cmd_check ();
        else if (cmd == "plymouth")
            plymouth_hint ();
        else
            usage ("unknown command or option %s.".printf (string.joinv (" ", args)));
        return 0;
    }

#if RICE_MAIN
    public int main (string[] argv) {
        try {
            return command (argv[1:argv.length]);
        } catch (Exit.USAGE e) {
            stderr.printf ("%s\n", e.message);
            return 2;
        } catch (Exit e) {
            if (e.message != "")   // sys.exit (message): said on stderr; sys.exit (1): nothing more to say
                stderr.printf ("%s\n", e.message);
            return 1;
        } catch (GLib.Error e) {   // anything else that stops it: why, what to do, and exit 1
            var why = e.message;
            stderr.printf ("rice: %s\n", why.has_suffix (".") ? why : "%s. Fix that, then %s.".printf (why, AGAIN ()));
            return 1;
        }
    }
#endif
}
