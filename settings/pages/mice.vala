/* Your mice on the Input devices page: each one found by moving it, and
 * its own speed and acceleration if you like (rice.toml [input.mice], one Hyprland device
 * rule per name it shows up as). */
namespace PageMice {
    /* models that have moved the pointer */
    public string MICE_SEEN () {
        return Path.build_filename (Core.STATE_HOME (), "rice/mice-seen.json");
    }

    public const string MOUSE_ICON = "\xf3\xb0\x8d\xbd";   // U+F037D
    public const int EV_REL = 2;
    public const int REL_X = 0;
    public const int REL_Y = 1;
    public const int INPUT_EVENT_SIZE = 24;   // struct input_event "llHHi": timeval, type, code, value
    public const string SPEED_SUB = "-1 slow · 0 normal · 1 fast";
    const string DONE = "\xf3\xb0\x84\xac";   // U+F012C

    public delegate void Pick (string value);

    /* Pointer speed, -1 to 1 (libinput's sensitivity). */
    public Gtk.Box speed_slider (double sensitivity, owned Ui.Number on_change) {
        return Ui.value_slider (sensitivity, -1, 1, 0.05, 100, (v) => {
            var buf = new char[double.DTOSTR_BUF_SIZE];
            return v.format (buf, "%+.2f");
        }, (owned) on_change);
    }

    /* Pointer acceleration on ("adaptive") or off ("flat"): on_change (profile). */
    public Gtk.Switch accel_switch (string accel, owned Pick on_change) {
        return Panel.@switch (accel != "flat", (on) => on_change (on ? "adaptive" : "flat"));
    }

    /* The words between runs of whitespace. */
    string[] words_of (string s) {
        string[] out_words = {};
        foreach (var w in s.split_set (" \t\n\r\x0b\x0c"))
            if (w != "")
                out_words += w;
        return out_words;
    }

    /* One name per mouse: "Acme Acme Glide 2 Mouse" → "Acme Glide 2" (some vendors repeat
     * their name, and a mouse shows up as several interfaces: "… Mouse", "…", and once
     * more per way it's connected). */
    public string mouse_model (string name) {
        var all = words_of (name);
        string[] words = {};
        for (var n = 0; n < all.length; n++)
            if (n == 0 || Common.lower (all[n]) != Common.lower (all[n - 1]))
                words += all[n];
        if (words.length > 1 && Common.lower (words[words.length - 1]) == "mouse")
            words.resize (words.length - 1);
        return string.joinv (" ", words);
    }

    /* A model's device names (a set) and its /dev/input/eventN nodes. */
    public class Device : Object {
        public GenericArray<string> names = new GenericArray<string> ();
        public GenericArray<string> nodes = new GenericArray<string> ();

        public bool has_name (string n) {
            foreach (var x in names)
                if (x == n)
                    return true;
            return false;
        }
    }

    /* {model: Device} for everything that moves a pointer (relative X and Y), touchpads
     * aside: they have their own group. */
    public HashTable<string, Device> pointer_devices () {
        var models = new HashTable<string, Device> (str_hash, str_equal);
        Regex name_re, rel_re, node_re;
        try {
            name_re = new Regex ("^N: Name=\"(.*)\"$", RegexCompileFlags.MULTILINE);
            rel_re = new Regex ("^B: REL=([0-9a-f]+)$", RegexCompileFlags.MULTILINE);
            node_re = new Regex ("^H: Handlers=.*?\\b(event\\d+)\\b", RegexCompileFlags.MULTILINE);
        } catch (RegexError e) {
            return models;
        }
        var text = Core.read_text ("/proc/bus/input/devices");
        foreach (var block in text.split ("\n\n")) {
            MatchInfo? name = null, rel = null, node = null;
            if (!name_re.match (block, 0, out name) || !rel_re.match (block, 0, out rel)
                || !node_re.match (block, 0, out node))
                continue;
            var n = name.fetch (1);
            var bits = rel.fetch (1);
            // the lowest two bits (REL_X, REL_Y) are in the hex number's last digit
            if ((bits[bits.length - 1].xdigit_value () & 3) != 3 || "touchpad" in Common.lower (n))
                continue;
            var model = mouse_model (n);
            var m = models[model];
            if (m == null) {
                m = new Device ();
                models[model] = m;
            }
            if (!m.has_name (n))
                m.names.add (n);
            m.nodes.add ("/dev/input/" + node.fetch (1));
        }
        return models;
    }

    public GenericSet<string> mice_seen () {
        var seen = new GenericSet<string> (str_hash, str_equal);
        var data = Core.read_json (MICE_SEEN ());
        if (data != null && data.get_node_type () == Json.NodeType.ARRAY)
            foreach (var e in data.get_array ().get_elements ())
                if (e.get_value_type () == typeof (string))
                    seen.add (e.get_string ());
        return seen;
    }

    string[] sorted (GenericSet<string> set) {
        string[] out_items = {};
        foreach (var s in set.get_values ())
            out_items += s;
        qsort_with_data<string> (out_items, sizeof (string), (a, b) => strcmp (a, b));
        return out_items;
    }

    public void remember_mouse (string model) {
        var seen = mice_seen ();
        seen.add (model);
        string[] quoted = {};
        foreach (var m in sorted (seen))
            quoted += Leadfile.json_dumps (m, true);
        try {
            DirUtils.create_with_parents (Path.get_dirname (MICE_SEEN ()), 0777);
            Leadfile.write_atomic (MICE_SEEN (), "[" + string.joinv (", ", quoted) + "]");
        } catch (GLib.Error e) {
            warning ("%s", e.message);
        }
    }

    public delegate bool Ready ();

    /* A GLib source calling on_ready () when fd can be read (or is gone); it stays while
     * on_ready () returns true. add_watch_full: the source owns on_ready (add_watch would
     * leave it to this call, which frees it on return, and the next read would crash). */
    public uint watch_fd (int fd, owned Ready on_ready) {
        var channel = new IOChannel.unix_new (fd);   // leaves fd open when it goes
        return channel.add_watch_full (Priority.DEFAULT, IOCondition.IN | IOCondition.HUP | IOCondition.ERR,
                                       (src, cond) => on_ready ());
    }

    public delegate void Moved (string model);

    /* Tells real mice from the rest: RGB mouse pads, docks, laptop stands and keyboards'
     * extra keys say they're mice too, but only a mouse moves the pointer. While its page
     * is shown, this reads the pointer devices (relative motion only; needs the `input`
     * group) of models not seen yet, and calls moved (model) the first time one moves. */
    public class MotionWatch : Object {
        public HashTable<string, Device> models;
        public Moved moved;
        HashTable<int, string> fd_model = new HashTable<int, string> (direct_hash, direct_equal);   // fd → model
        HashTable<int, uint> fd_src = new HashTable<int, uint> (direct_hash, direct_equal);   // fd → its source

        public MotionWatch (HashTable<string, Device> models, owned Moved moved) {
            this.models = models;
            this.moved = (owned) moved;
        }

        public void start () {
            var seen = mice_seen ();
            foreach (var model in models.get_keys ()) {
                if (seen.contains (model))
                    continue;
                foreach (var node in models[model].nodes) {
                    var fd = Posix.open (node, Posix.O_RDONLY | Posix.O_NONBLOCK | Posix.O_CLOEXEC);
                    if (fd < 0)
                        continue;
                    fd_model[fd] = model;
                    fd_src[fd] = watch_fd (fd, () => read_events (fd));
                }
            }
        }

        public void stop () {
            foreach (var fd in fd_model.get_keys ())
                close_fd (fd, fd_src[fd]);
        }

        void close_fd (int fd, uint src = 0) {
            if (src != 0)
                GLib.Source.remove (src);
            Posix.close (fd);
            fd_model.remove (fd);
            fd_src.remove (fd);
        }

        bool read_events (int fd) {
            var model = fd_model[fd];
            var data = new uint8[INPUT_EVENT_SIZE * 64];
            var n = Posix.read (fd, data, data.length);
            if (n < 0 && (Posix.errno == Posix.EAGAIN || Posix.errno == Posix.EWOULDBLOCK))
                return GLib.Source.CONTINUE;
            if (n <= 0) {   // gone (unplugged)
                close_fd (fd);
                return GLib.Source.REMOVE;
            }
            var moving = false;
            for (var at = 0; at + INPUT_EVENT_SIZE <= n; at += INPUT_EVENT_SIZE) {
                var type = data[at + 16] | (data[at + 17] << 8);
                var code = data[at + 18] | (data[at + 19] << 8);
                if (type == EV_REL && (code == REL_X || code == REL_Y))
                    moving = true;
            }
            if (!moving)
                return GLib.Source.CONTINUE;
            // found: stop reading this model (this source ends by returning false)
            foreach (var other in fd_model.get_keys ())
                if (fd_model[other] == model)
                    close_fd (other, other == fd ? 0 : fd_src[other]);
            Core.later (() => moved (model));
            return GLib.Source.REMOVE;
        }
    }

    delegate Gtk.Widget[] Rows (string model);

    string[] sorted_list (GenericArray<string> list) {
        string[] out_items = {};
        foreach (var s in list)
            out_items += s;
        qsort_with_data<string> (out_items, sizeof (string), (a, b) => strcmp (a, b));
        return out_items;
    }

    /* Your mice, each on the [input] mouse settings (i) or its own speed and acceleration.
     * found: the checks' own mice, in place of this computer's. */
    public Gtk.Widget mice_group (Json.Object i, HashTable<string, Device>? found = null) {
        var connected = found ?? pointer_devices ();
        var own = new Json.Object ();
        var theirs = Core.table (i, "mice");
        foreach (var m in theirs.get_members ()) {
            var cfg = theirs.get_member (m);
            own.set_member (m, cfg.get_node_type () == Json.NodeType.OBJECT ? cfg.copy ()
                                                                            : Drawers.node_of (new Json.Object ()));
        }
        // without the `input` group nothing can be watched: then every pointer device is listed
        var watchable = false;
        foreach (var dev in connected.get_values ())
            foreach (var n in dev.nodes)
                if (Posix.access (n, Posix.R_OK) == 0)
                    watchable = true;
        var box = Panel.vbox ({});
        string? forgot = null;   // a mouse forgotten here, while its Undo line shows in its place
        string? turned_off = null;   // or one put back on All mice: the line shows under it
        var line = Ui.message (0);
        var forgot_row = Ui.in_place (line);

        // One mouse's settings, into [input.mice] as it is in rice.toml now: the others may
        // have been changed there since this page was drawn.
        Commit commit = (model) => {
            Json.Object now;
            try {
                now = Core.table (Core.table (Core.lead (), "input"), "mice");
            } catch (GLib.Error e) {
                var why = Core.not_saved (e);
                Core.applier.show (why, "bad");
                return why;
            }
            if (own.has_member (model))
                now.set_member (model, own.get_member (model).copy ());
            else if (now.has_member (model))
                now.remove_member (model);
            var err = Core.save_section ("input.mice", now);
            if (err != "")
                Core.applier.show (err, "bad");
            return err;
        };

        // a configured mouse plugged in another way (cable instead of receiver): its rule covers that name too
        foreach (var model in connected.get_keys ()) {
            if (!own.has_member (model))
                continue;
            var cfg = own.get_object_member (model);
            var names = new GenericSet<string> (str_hash, str_equal);
            foreach (var n in Core.texts (cfg, "names"))
                names.add (n);
            var all_in = true;
            foreach (var n in connected[model].names)
                if (!names.contains (n))
                    all_in = false;
            if (!all_in) {
                foreach (var n in connected[model].names)
                    names.add (n);
                cfg.set_member ("names", Core.list_value (sorted (names)));
                commit (model);
            }
        }

        Kit.Callback draw = () => {};

        // Another change: the Undo of the one before goes.
        Kit.Callback no_undo = () => {
            line.say ("");
            forgot = null;
            turned_off = null;
        };

        // Put back the settings of a mouse forgotten or turned off here.
        Remember remember = (model, was) => {
            own.set_member (model, was);
            if (commit (model) != "") {
                own.remove_member (model);
                throw new IOError.FAILED ("rice.toml wasn't saved. Fix it, then try again.");
            }
            forgot = null;
            turned_off = null;
            draw ();   // its rows come back in their place
        };

        SetOwn set_own = (model, on) => {
            no_undo ();
            if (on) {
                var all = i;   // All mice as they are now: they're set on this page too
                try {
                    all = Core.table (Core.lead (), "input");
                } catch (GLib.Error e) {   // commit () says it
                }
                var cfg = new Json.Object ();
                cfg.set_member ("sensitivity", Core.float_value (Core.number (all, "sensitivity", 0.0)));
                var accel = Core.get (all, "accel");
                cfg.set_member ("accel", accel != null ? accel.copy () : Core.str_value ("adaptive"));
                cfg.set_member ("names", Core.list_value (sorted_list (connected[model].names)));
                own.set_object_member (model, cfg);
                if (commit (model) != "")
                    own.remove_member (model);
            } else if (own.has_member (model)) {
                var was = own.get_member (model).copy ();
                own.remove_member (model);
                if (commit (model) != "") {
                    own.set_member (model, was);
                    draw ();
                    return;
                }
                turned_off = model;
                line.say (DONE + "  %s uses All mice now.".printf (model), false, () => {
                    remember (model, was);
                    return null;
                });
            }
            draw ();
        };

        SetValue set_value = (model, key, v) => {
            no_undo ();
            var was = Leadfile.deep_copy (own.get_member (model));   // copy () shares the object
            own.get_object_member (model).set_member (key, v);
            if (commit (model) != "") {
                own.set_member (model, was);
                draw ();
            }
        };

        // Drop the settings of a mouse that isn't connected; Undo brings them back.
        Pick forget = (model) => {
            var was = own.get_member (model).copy ();
            own.remove_member (model);
            if (commit (model) != "") {
                own.set_member (model, was);
                return;
            }
            turned_off = null;
            forgot = model;
            line.say (DONE + "  Forgot %s.".printf (model), false, () => {
                remember (model, was);
                return null;
            });
            draw ();
        };

        Rows rows = (model) => {
            var cfg = own.has_member (model) ? own.get_object_member (model) : null;
            if (!connected.contains (model))
                return new Gtk.Widget[] {
                    Ui.row (model, "Not connected · its own settings stay for when it's back",
                            {Panel.pill ("Forget", () => forget (model))}, MOUSE_ICON)
                };
            var on = cfg != null && cfg.get_size () > 0;
            Gtk.Widget[] out_rows = {
                Ui.row (model, on ? "Its own speed and acceleration" : "Uses All mice",
                        {Panel.@switch (on, (to) => set_own (model, to))}, MOUSE_ICON)
            };
            if (on) {
                out_rows += Ui.row ("Pointer speed", SPEED_SUB,
                                    {speed_slider (Core.number (cfg, "sensitivity"),
                                                   (v) => set_value (model, "sensitivity", Core.float_value (v)))});
                out_rows += Ui.row ("Pointer acceleration", "Off: the pointer moves exactly as far as the mouse",
                                    {accel_switch (Core.text (cfg, "accel"),
                                                   (a) => set_value (model, "accel", Core.str_value (a)))});
            }
            return out_rows;
        };

        draw = () => {
            Ui.clear (box);
            var seen = watchable ? mice_seen () : null;
            var shown = new GenericArray<string> ();
            var others = new GenericArray<string> ();
            foreach (var m in connected.get_keys ()) {
                if ((seen == null || seen.contains (m)) || own.has_member (m))
                    shown.add (m);
                else
                    others.add (m);
            }
            var gone = new GenericArray<string> ();
            foreach (var m in own.get_members ())
                if (!connected.contains (m))
                    gone.add (m);
            var left = forgot != null && !own.has_member (forgot) ? forgot : null;
            if (left != null)
                gone.add (left);
            if (shown.length == 0)
                box.append (Ui.empty ("Move your mouse, and it shows up here."));
            string[] listed = sorted_list (shown);
            foreach (var m in sorted_list (gone))
                listed += m;
            foreach (var model in listed) {
                if (model == left) {
                    box.append (Ui.reuse (forgot_row));
                    continue;
                }
                foreach (var r in rows (model))
                    box.append (r);
                if (model == turned_off)
                    box.append (Ui.reuse (forgot_row));
            }
            foreach (var model in others)
                if (model == turned_off)   // it's in the closed list below now; its Undo isn't
                    box.append (Ui.reuse (forgot_row));
            if (others.length > 0) {
                Gtk.Widget?[] more = {};
                foreach (var model in sorted_list (others))
                    foreach (var r in rows (model))
                        more += r;
                box.append (Ui.disclosure ("Other pointer devices (%u)".printf (others.length),
                                           "Mice that haven't moved the pointer yet: move one, and it moves up", more, "mice"));
            }
        };

        var watch = new MotionWatch (connected, (model) => {
            remember_mouse (model);
            draw ();
        });
        box.map.connect (() => watch.start ());     // only while the page is shown
        box.unmap.connect (() => watch.stop ());
        draw ();
        return Ui.group ("Your mice", {box});
    }

    delegate void SetOwn (string model, bool on);
    delegate void SetValue (string model, string key, Json.Node v);
    delegate void Remember (string model, Json.Node was) throws GLib.Error;
    delegate string Commit (string model);   // why it wasn't saved, or ""
}
