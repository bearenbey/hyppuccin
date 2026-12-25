/* The now-playing drawer (playerctl): cover art, seek bar,
 * controls, volume, player picker. Opened by clicking the bar's media item; again (or
 * Esc) closes it. */
namespace Mediapanel {
    public string ART_DIR () {
        return Path.build_filename (Common.CACHE_DIR (), "rice", "media-art");
    }

    public const int ART_KEEP = 40;   // downloaded covers kept; older ones are deleted

    /* Media.FIELDS and the cover's address. */
    public string[] FIELDS () {
        string[] f = Media.FIELDS;
        f += "mpris:artUrl";
        return f;
    }

    // The player picked in the list (else Media's choice), the cover on show (decoded
    // once) and the covers asked for: being downloaded, or not to be had (asked for again
    // when the drawer opens). The reading thread and GTK's share them.
    string? chosen_ = null;
    string? cover_key = null;
    Gdk.Texture? cover_tex = null;
    GenericSet<string>? asked_ = null;
    Mutex guard;

    public string? chosen () {
        guard.lock ();
        var c = chosen_;
        guard.unlock ();
        return c;
    }

    public void choose (string? player) {
        guard.lock ();
        chosen_ = player;
        guard.unlock ();
    }

    /* A web address's picture, up to 5 MB: curl, a redirect followed, an HTTP error no
     * answer. */
    public void download (string url, string path) {
        var tmp = path + ".tmp";
        try {
            var proc = new Subprocess.newv ({"curl", "-sfL", "-m", "5", "-A", "Mozilla/5.0", url},
                                            SubprocessFlags.STDOUT_PIPE | SubprocessFlags.STDERR_SILENCE);
            Bytes body;
            proc.communicate (null, null, out body, null);
            if (!proc.get_if_exited () || proc.get_exit_status () != 0)
                throw new IOError.FAILED ("no answer");
            unowned uint8[]? data = body.get_data ();
            if (data == null || data.length == 0 || !ContentType.guess (null, data, null).has_prefix ("image/"))
                throw new IOError.FAILED ("no picture");   // a hotel's login page
            if (data.length > 5000000)
                throw new IOError.FAILED ("too big");
            FileUtils.set_data (tmp, data);
            FileUtils.rename (tmp, path);
            prune ();
            guard.lock ();
            asked_.remove (url);
            guard.unlock ();
        } catch (Error e) {   // offline, gone, not an image …: the placeholder stays
            Common.remove (tmp);
        }
    }

    /* Keep the newest ART_KEEP covers, so the cache doesn't grow forever. */
    public void prune () {
        string[] names = {};
        int64[] times = {};
        try {
            var dir = Dir.open (ART_DIR ());
            string? n;
            while ((n = dir.read_name ()) != null) {
                Posix.Stat st;
                if (Posix.stat (Path.build_filename (ART_DIR (), n), out st) != 0)
                    continue;
                names += n;
                times += (int64) st.st_mtime;
            }
        } catch (FileError e) {
            return;
        }
        // newest first
        for (var i = 1; i < names.length; i++) {
            var name = names[i];
            var t = times[i];
            var j = i - 1;
            while (j >= 0 && times[j] < t) {
                names[j + 1] = names[j];
                times[j + 1] = times[j];
                j--;
            }
            names[j + 1] = name;
            times[j + 1] = t;
        }
        for (var i = ART_KEEP; i < names.length; i++)
            Common.remove (Path.build_filename (ART_DIR (), names[i]));
    }

    /* Local path for an mpris:artUrl. http(s) art is downloaded once into a cache, in the
     * background: until it's there the drawer shows the placeholder (never waits). */
    public string? art_file (string url) {
        if (url.has_prefix ("file://")) {
            var raw = url.substring (7);
            var p = Uri.unescape_string (raw) ?? raw;
            return FileUtils.test (p, FileTest.EXISTS) ? p : null;
        }
        if (url.has_prefix ("http://") || url.has_prefix ("https://")) {
            DirUtils.create_with_parents (ART_DIR (), 0777);
            var p = Path.build_filename (ART_DIR (), Checksum.compute_for_string (ChecksumType.SHA1, url));
            if (FileUtils.test (p, FileTest.EXISTS))
                return p;
            guard.lock ();
            if (asked_ == null)
                asked_ = new GenericSet<string> (str_hash, str_equal);
            var start = !asked_.contains (url);
            if (start)
                asked_.add (url);
            guard.unlock ();
            if (start)
                Panel.background (() => download (url, p));
        }
        return null;
    }

    /* {"players": [names], "s": Media.state () as JSON, with "art" (a local file or
     * null) and "statuses" (each player's), or null when nothing plays}. */
    public Json.Node? get () throws Error {
        string[] players = {};
        foreach (var w in Common.cmd_out ({"playerctl", "-l"}).split_set (" \t\n\r\x0b\x0c"))
            if (w != "")
                players += w;
        var c = chosen ();
        var p = c != null && c in players ? c : Media.player ();
        var fields = FIELDS ();
        var s = p != null ? Media.state (p, fields) : null;
        var o = new Json.Object ();
        o.set_member ("players", Drawers.strings (players));
        if (s == null) {
            o.set_null_member ("s");
            return Drawers.node_of (o);
        }
        var so = new Json.Object ();
        foreach (var f in fields)
            so.set_string_member (f, s[f]);
        so.set_string_member ("player", s["player"]);
        var art = s["mpris:artUrl"] != "" ? art_file (s["mpris:artUrl"]) : null;
        if (art != null)
            so.set_string_member ("art", art);
        else
            so.set_null_member ("art");
        var statuses = new Json.Object ();
        foreach (var q in players)
            statuses.set_string_member (q, Common.cmd_out ({"playerctl", "-p", q, "status"}).strip ());
        so.set_object_member ("statuses", statuses);
        o.set_object_member ("s", so);
        return Drawers.node_of (o);
    }

    public void ctl (string[] args) {
        // no data yet: nothing to control
        var s = Panel.live != null ? Drawers.at (Panel.live.data, "s") : null;
        if (Common.truthy (s)) {
            string[] cmd = {"playerctl", "-p", Drawers.text (s, "player")};
            foreach (var a in args)
                cmd += a;
            Panel.sh (cmd);
            Drawers.refresh (200);
        }
    }

    /* µs as text → whole seconds (0 when it isn't a number, or is too large for a time: a
     * live stream's length is the largest number there is). */
    public int secs (string us) {
        double v;
        if (!double.try_parse (us.strip (), out v) || !(v.abs () / 1e6 < int.MAX))
            return 0;
        return (int) (v / 1e6);
    }

    /* The cover image as a texture (null if it doesn't load). Only the one on show is
     * kept, and a file rewritten in place (same path, new art) is read again. */
    public Gdk.Texture? cover (string path) {
        Posix.Stat st;
        if (Posix.stat (path, out st) != 0)
            return null;
        var key = "%s\n%s.%09ld".printf (path, ((int64) st.st_mtime).to_string (), (long) st.st_mtim.tv_nsec);
        if (key != cover_key) {
            cover_key = key;
            try {
                cover_tex = Kit.may_open (path) ? Gdk.Texture.from_filename (path) : null;
            } catch (Error e) {
                cover_tex = null;
            }
        }
        return cover_tex;
    }

    public string fmt (int t) {
        return t >= 3600 ? "%d:%02d:%02d".printf (t / 3600, t % 3600 / 60, t % 60) : "%d:%02d".printf (t / 60, t % 60);
    }

    /* The cover (88 px square: a picture's own size), or a placeholder glyph while there is
     * none. The cover lies over an empty square, which alone sets the size: a Gtk.Picture
     * asks for its image's size (a video's still is wider than the drawer), and would widen
     * the drawer. */
    public Gtk.Widget art (Json.Node s) {
        var path = Drawers.text (s, "art");
        var tex = path != "" ? cover (path) : null;
        Gtk.Widget w;
        if (tex != null) {
            var square = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
            square.set_size_request (88, 88);   // own size: a picture
            var o = new Gtk.Overlay ();
            o.child = square;
            var pic = new Gtk.Picture.for_paintable (tex);
            pic.content_fit = Gtk.ContentFit.COVER;
            o.add_overlay (pic);
            o.overflow = Gtk.Overflow.HIDDEN;
            w = o;
        } else {
            w = Panel.label (Kit.glyph (0xF075A), {"icon"}, 0.5f);
            w.set_size_request (88, 88);   // own size: a picture
        }
        w.add_css_class ("picture");
        w.valign = Gtk.Align.START;
        return w;
    }

    /* Slider over the track with the position and length below; null for a stream. */
    public Gtk.Widget? seek_bar (Json.Node s, bool playing) {
        var pos = secs (Drawers.text (s, "position")), length = secs (Drawers.text (s, "mpris:length"));
        if (length <= 0)
            return null;
        var at = Panel.label (fmt (pos), {"text-small", "muted", "mono"});
        var player = Drawers.text (s, "player");
        var sc = Panel.slider (int.min (pos, length), (v) => {
            at.set_label (fmt (v));
            Panel.sh ({"playerctl", "-p", player, "position", v.to_string ()});
        }, 0, length, 1, playing ? new string[] {} : new string[] {"dim"});
        var gap = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
        gap.hexpand = true;
        return Drawers.below (Panel.vbox ({sc, Panel.hbox ({at, gap, Panel.label (fmt (length),
                                                                                   {"text-small", "muted", "mono"})})}),
                              Panel.S ());
    }

    public Gtk.Widget players (Json.Node d, Json.Node s) {
        Gtk.Widget[] rows = {};
        var player = Drawers.text (s, "player");
        foreach (var pn in Drawers.items (d, "players")) {
            var p = Drawers.str (pn);
            var st = Drawers.text (Drawers.at (s, "statuses"), p);
            var dot = p.index_of (".");
            var short_name = dot >= 0 ? p.substring (0, dot) : p;
            rows += Panel.item (Media.icon_of (short_name), Common.capitalize (short_name), st,   // Playing, Paused
                                "", p == player, () => {
                                    choose (p);
                                    Drawers.refresh (10);
                                });
        }
        return Panel.item_list (rows);
    }

    public Gtk.Widget build (Json.Node? d) {
        var s = Drawers.at (d, "s");
        if (!Common.truthy (s)) {
            var nothing = Panel.label ("Nothing playing", {"empty"}, 0.5f);
            nothing.margin_top = nothing.margin_bottom = Panel.S ();
            return Panel.vbox ({Panel.header (Media.icon_of ("default"), "Media"), nothing});
        }
        var player_name = Drawers.text (s, "playerName");
        var status = Drawers.text (s, "status");
        var playing = status == "Playing";
        var shown_name = Common.capitalize (player_name);
        var box = Panel.vbox ({Panel.header (Media.icon_of (player_name), shown_name != "" ? shown_name : "Media",
                                             playing ? "Playing" : status)});   // playerctl: Paused, Stopped

        var title = Drawers.text (s, "title");
        var name = Drawers.ell (Drawers.wrapped (Panel.label (title != "" ? title : "Unknown title",
                                                              {"text-large", "bold", "bright"})));
        name.lines = 2;
        name.max_width_chars = 28;
        var artist = Drawers.text (s, "artist"), album = Drawers.text (s, "album");
        var titles = Panel.vbox ({name,
                                  artist != "" ? Drawers.ell (Panel.label (artist, {"subtle"})) : null,
                                  album != "" ? Drawers.ell (Panel.label (album, {"text-small", "muted"})) : null},
                                 Panel.XXS ());
        titles.hexpand = true;
        titles.valign = Gtk.Align.CENTER;
        box.append (Panel.hbox ({art (s), titles}, Panel.M ()));
        var bar = seek_bar (s, playing);
        if (bar != null)
            box.append (bar);

        // glyphs alone, so each is named in its tooltip (as on the bar: media.vala)
        var prev = Panel.button (Media.PREV, () => ctl ({"previous"}), {"flat", "big", "icon"}, "Previous");
        var play = Panel.button (playing ? Media.PAUSE : Media.PLAY, () => ctl ({"play-pause"}),
                                 {"flat", "big", "primary", "icon"}, playing ? "Pause" : "Play");
        var next = Panel.button (Media.NEXT, () => ctl ({"next"}), {"flat", "big", "icon"}, "Next");
        var controls = Panel.hbox ({prev, play, next}, Panel.L ());
        controls.halign = Gtk.Align.CENTER;
        box.append (Drawers.below (controls, Panel.XS ()));

        double volume = 0;
        var said = Drawers.text (s, "volume").strip ();
        // a number, or no slider (nan and inf too)
        if (said != "" && double.try_parse (said, out volume) && volume.is_finite ()) {   // paused: the fill is black_hi, as the seek bar's (dim)
            var vol = (int) Math.rint (volume * 100);
            var player = Drawers.text (s, "player");
            box.append (Panel.slider_row (Audio.out_icon (vol), vol,
                                          (v) => Panel.sh ({"playerctl", "-p", player, "volume", Common.fixed (v / 100.0, 2)}),
                                          0, 100, 1, playing ? new string[] {} : new string[] {"dim"}, null, null, null,
                                          null, Theme.COLORS["teal"]));
        }

        if (Drawers.items (d, "players").length > 1) {
            box.append (Panel.section ("Players"));
            box.append (players (d, s));
        }
        return box;
    }

    public bool on_key (uint keyval) {
        if (keyval == Gdk.Key.space)
            ctl ({"play-pause"});
        else if (keyval == Gdk.Key.Left)
            ctl ({"previous"});
        else if (keyval == Gdk.Key.Right)
            ctl ({"next"});
        else
            return false;
        return true;
    }

    /* How the desktop opens it (drawers.vala), afresh: no player picked, no cover kept. */
    public Drawers.Spec DRAWER () {
        choose (null);
        guard.lock ();
        cover_key = null;
        cover_tex = null;
        asked_ = new GenericSet<string> (str_hash, str_equal);
        guard.unlock ();
        return new Drawers.Spec () { get = get, build = build, interval = 1000, on_key = on_key };
    }
}
