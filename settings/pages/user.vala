/* User: your picture (~/.face) and full name, account details,
 * password. */
namespace PageUser {
    const int64 MOST_PIXELS = 200000000;   // 200 megapixels: larger than any camera's photo
    public const int FACE_PX = 256;   // ~/.face is saved this size (square)
    const string DONE = "\xf3\xb0\x84\xac";   // U+F012C

    /* A removed picture's Undo line: made once, it outlives the page's rebuilds (changed ()). */
    Ui.Line? removed_line = null;
    Gtk.Box? removed_row = null;

    /* This user (Core.account ()); the checks give a scratch picture as ~/.face this way. */
    public delegate Sysinfo.Account AccountFunc ();
    public AccountFunc? account = null;

    Sysinfo.Account the_account () {
        return account != null ? account () : Core.account ();
    }

    /* Asks for a picture: the file dialog, unless a check answers (ask). path: null when the
     * file has none (it's on a phone or a server). */
    public delegate void Got (string? path);
    [CCode (has_target = false)]
    public delegate void Ask (Gtk.Window win, owned Got got);
    public Ask? ask = null;

    void ask_picture (Gtk.Window win, owned Got got) {
        if (ask != null) {
            ask (win, (owned) got);
            return;
        }
        var filters = new ListStore (typeof (Gtk.FileFilter));
        filters.append (picture_filter ());
        var dialog = new Gtk.FileDialog ();
        dialog.title = "Choose a picture";
        dialog.filters = filters;
        var pictures = Path.build_filename (Core.HOME (), "Pictures");
        if (FileUtils.test (pictures, FileTest.IS_DIR))
            dialog.initial_folder = File.new_for_path (pictures);
        dialog.open.begin (win, null, (o, res) => {
            string? path;
            try {
                path = dialog.open.end (res).get_path ();
            } catch (GLib.Error e) {   // cancelled
                return;
            }
            got (path);
        });
    }

    /* A square from the middle of the image src, FACE_PX wide, as face (PNG). */
    public void save_face (string src, string face) throws GLib.Error {
        int wide, high;   // a small file can hold a huge picture: its size first
        if (Gdk.Pixbuf.get_file_info (src, out wide, out high) != null && (int64) wide * high > MOST_PIXELS)
            throw new IOError.FAILED ("the picture is larger than %s megapixels", (MOST_PIXELS / 1000000).to_string ());
        var pix = new Gdk.Pixbuf.from_file (src);
        pix = pix.apply_embedded_orientation () ?? pix;   // photos taken sideways
        var w = pix.get_width (), h = pix.get_height ();
        var side = int.min (w, h);
        var square = new Gdk.Pixbuf.subpixbuf (pix, (w - side) / 2, (h - side) / 2, side, side);
        uint8[] png;
        square.scale_simple (FACE_PX, FACE_PX, Gdk.InterpType.HYPER).save_to_bufferv (out png, "png", {}, {});
        write_face (face, png);
    }

    /* The picture chooser's filter: the images save_face can read, asked of GdkPixbuf
     * (GTK's own add_pixbuf_formats () is deprecated since GTK 4.20). */
    public Gtk.FileFilter picture_filter () {
        var images = new Gtk.FileFilter ();
        images.name = "Images";
        foreach (unowned var fmt in Gdk.Pixbuf.get_formats ())
            foreach (var mime in fmt.get_mime_types ())
                images.add_mime_type (mime);
        return images;
    }

    /* data as face, replaced in one step. A link goes, and what it leads to stays: that's a picture of yours. */
    public void write_face (string face, uint8[] data) throws GLib.Error {
        var tmp = Path.build_filename (Path.get_dirname (face), ".face.tmp");
        try {
            FileUtils.set_data (tmp, data);
        } catch (GLib.Error e) {   // a full disk: what's there of it goes
            FileUtils.unlink (tmp);
            throw e;
        }
        FileUtils.chmod (tmp, 0644);   // other apps (a greeter, a lock screen) may read it
        if (FileUtils.rename (tmp, face) != 0) {
            var why = strerror (errno);
            FileUtils.unlink (tmp);
            throw new FileError.FAILED ("%s: %s", face, why);
        }
    }

    /* Who greetd signs in by itself, in words; null when nobody is: a login screen asks. */
    public string? signing_in (string greetd, string login) {
        if (Regex.match_simple ("^user\\s*=\\s*\"" + Regex.escape_string (login) + "\"", greetd, RegexCompileFlags.MULTILINE))
            return "Automatically at boot, straight to the lock screen";
        return Regex.match_simple ("^\\s*\\[initial_session\\]", greetd, RegexCompileFlags.MULTILINE)
               ? "Another user signs in automatically" : null;
    }

    /* Your picture, in the kit's Picture (DESIGN.md → The kit), or its muted account glyph
     * while there's none. */
    public Gtk.Widget face_picture (string face, int size = 72) {   // own size: a picture
        Gtk.Widget inner;
        if (FileUtils.test (face, FileTest.IS_REGULAR)) {
            var pic = new Gtk.Picture.for_filename (face);
            pic.content_fit = Gtk.ContentFit.COVER;
            pic.can_shrink = true;   // its natural size is the file's (256 px)
            inner = pic;
        } else {
            inner = Panel.label ("\xf3\xb0\x80\x84", {"icon"}, 0.5f);   // U+F0004 account
        }
        inner.set_size_request (size, size);
        // fixed size: no expanding child may stretch the square
        var frame = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
        frame.halign = Gtk.Align.START;
        frame.valign = Gtk.Align.CENTER;
        frame.hexpand = false;
        frame.vexpand = false;
        frame.append (inner);
        frame.add_css_class ("picture");
        frame.overflow = Gtk.Overflow.HIDDEN;
        return frame;
    }

    /* s with one space between its words, and none around them. */
    string squeeze (string s) {
        string[] words = {};
        foreach (var w in s.split_set (" \t\n\r\x0b\x0c"))
            if (w != "")
                words += w;
        return string.joinv (" ", words);
    }

    [CCode (cname = "getgroups", cheader_filename = "unistd.h")]
    extern int getgroups (int size, [CCode (array_length = false)] Posix.gid_t[]? list);

    /* The names of this user's groups, sorted. */
    string[] group_names (Sysinfo.Account pw) {
        var names = new GenericSet<string> (str_hash, str_equal);
        var n = getgroups (0, null);
        var gids = new Posix.gid_t[int.max (n, 0)];
        if (n > 0)
            n = getgroups (n, gids);
        gids.length = int.max (n, 0);
        Posix.gid_t[] all = {(Posix.gid_t) pw.pw_gid};
        foreach (var g in gids)
            all += g;
        foreach (var g in all) {
            unowned Posix.Group? gr = Posix.getgrgid (g);
            if (gr != null)
                names.add (gr.gr_name);
        }
        string[] out_names = {};
        foreach (var name in names.get_values ())
            out_names += name;
        qsort_with_data<string> (out_names, sizeof (string), (a, b) => strcmp (a, b));
        return out_names;
    }

    public Gtk.Widget user_page (Window.Window win) throws GLib.Error {
        var pw = the_account ();
        var full = pw.full_name;
        var face = pw.face;
        var login = pw.pw_name;
        var groups = group_names (pw);
        var greetd = Core.read_text ("/etc/greetd/config.toml");

        if (removed_row == null) {
            removed_line = Ui.message (0);
            removed_row = Ui.in_place (removed_line);
        }
        var say = removed_line;
        var msg = Ui.message (0);   // under Name and picture: what went wrong there

        Kit.Callback changed = () => {
            Core.applier.soon ();   // the lock screen shows the name and picture
            var here = win.stack.visible_child_name == "user";   // the pop-up can close while another page is shown
            win.forget ("user");
            if (here)
                win.show_page ("user");
        };

        var name = new Gtk.Entry ();
        name.text = full;
        name.placeholder_text = login;
        name.width_chars = 22;

        name.activate.connect (() => {
            var @new = squeeze (name.get_text ());
            if (@new == full)
                return;
            if (":" in @new || "," in @new || "\\" in @new) {   // /etc/passwd's separators
                msg.say ("A name can't have : , or \\ in it.", true);
                return;
            }
            if (@new.char_count () > 64) {
                msg.say ("A name can be at most 64 characters long.", true);
                return;
            }
            msg.say ("");
            var comma = pw.pw_gecos.index_of (",");   // your room and phones, after the name: they stay
            var gecos = @new + (comma >= 0 ? pw.pw_gecos.substring (comma) : "");
            Core.in_popup ("rice-popup", "Your name", "sudo usermod -c %s %s".printf (Common.quote (gecos), Common.quote (login)),
                           () => changed ());
        });

        Kit.Callback choose_picture = () => {
            ask_picture (win, (path) => {
                if (path == null) {
                    msg.say ("That file isn't on this computer. Copy it here, then choose it again.", true);
                    return;
                }
                try {
                    save_face (path, face);
                } catch (GLib.Error e) {
                    msg.say (Core.not_saved (new IOError.FAILED ("%s", e.message)), true);
                    return;
                }
                say.say ("");   // a removed picture's Undo goes with the new one
                changed ();
            });
        };

        // Remove ~/.face; Undo puts the same picture back.
        Kit.Callback remove_picture = () => {
            uint8[] was;
            try {
                FileUtils.get_data (face, out was);
                File.new_for_path (face).delete ();
            } catch (GLib.Error e) {
                msg.say ("Not removed: %s. Fix that, then try again.".printf (e.message), true);
                return;
            }
            changed ();
            say.say (DONE + "  Removed your picture.", false, () => {
                write_face (face, was);
                changed ();   // the picture shows again
                return null;
            });
        };

        var signin = signing_in (greetd, login);
        var hero = Ui.row (full != "" ? full : login, full != "" ? login : "No full name yet", {}, null, null, false, true,
                           false, face_picture (face));
        return Ui.page ("User", "Your account on this computer.", {
            Ui.group ("", {hero}),
            Ui.group ("Name and picture", {
                Ui.row ("Full name", "Lock screen and apps. Asks for your password", {name}),
                Ui.row ("Picture", "The middle square of any image, saved as " + Term.home (face),
                        {Panel.pill ("Choose…", () => choose_picture ()),
                         FileUtils.test (face, FileTest.IS_REGULAR) ? Panel.pill ("Remove", () => remove_picture ()) : null}),
                Ui.reuse (removed_row)
            }),
            msg,
            Ui.group ("Account", {
                Ui.row ("Login name", null, {Ui.value (login)}),
                Ui.row ("Administrator", "Members of wheel can use sudo", {Ui.value ("wheel" in groups ? "Yes" : "No")}),
                Ui.row ("Groups", string.joinv (", ", groups), {}, null, null, false, false, true),   // the system's list, cut with … when long
                Ui.row ("Shell", null, {Ui.value (pw.pw_shell)}),
                Ui.row ("Home folder", null, {Ui.value (pw.pw_dir)}),
                signin != null ? Ui.row ("Signing in", "/etc/greetd/config.toml", {Ui.value (signin)}) : null
            }),
            Ui.group ("Password", {
                Ui.row ("Password", "Your current password, then the new one twice, in a terminal",
                        {Panel.pill ("Change…", () => Core.in_popup ("rice-popup", "Change password", "passwd"))})
            })
        });
    }
}
