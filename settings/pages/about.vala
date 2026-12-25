/* About: the project, and this machine's system and hardware. */
namespace PageAbout {
    public const string NAME = "hyppuccin";
    public const string TAGLINE = "A soft, frosted Hyprland desktop. One rice.toml themes it all.";
    public const string DEVELOPER = "Eren Öğrül";
    public const string EMAIL = "eren@posteo.nl";

    /* the bar's mug, drawn from the theme by plymouth/build for the lock screen */
    public string LOGO () {
        return Path.build_filename (Core.ROOT (), "hypr/lock-mug.png");
    }

    /* The Memory row's size, and how much is in use and the swap (sub: null for none). */
    public string memory (out string? sub) {
        var m = Sysinfo.memory ();
        if (m == null || m.length < 3) {
            sub = null;
            return "?";
        }
        sub = "%s in use".printf (Sysinfo.gib (m[1])) + (m[2] != 0 ? " · %s swap".printf (Sysinfo.gib (m[2])) : "");
        return Sysinfo.gib (m[0]);
    }

    /* When the last pacman upgrade that changed packages was, from pacman.log (sub: the
     * detail, or null). */
    public string last_upgrade (out string? sub) {
        sub = null;
        string? when = null;
        var count = 0;
        string text;
        size_t size;   // a power cut can leave NULs in it: the text goes on after them
        try {
            FileUtils.get_contents (global::Cleanup.LOG, out text, out size);
        } catch (FileError e) {
            return "?";
        }
        text = text.make_valid ((ssize_t) size);
        bool starts = false, said_start = false;   // pacman says where a transaction starts; a log cut short may not
        foreach (var line in text.split ("\n")) {
            if (line.contains ("] [ALPM] transaction started"))
                starts = said_start = true;
            if (!line.contains ("] [ALPM] upgraded "))
                continue;
            var end = line.index_of ("]");
            if (end < 1)
                continue;
            var stamp = line.substring (1, end - 1);
            if (said_start ? starts : head (stamp, 16) != head (when ?? "", 16))
                count = 0;
            starts = false;
            when = stamp;
            count++;
        }
        if (when == null)
            return "Never";
        var t = parse_stamp (head (when, 19));
        if (t == null)
            return when;
        var said = "%s · %s".printf (ago (t, new DateTime.now_local ()), Core.plural (count, "package"));
        var cache = Updates.load ();   // the bar's last update check
        if (cache != null) {
            var pending = cache.repo.length + cache.aur.length;
            said += pending > 0 ? " · %u pending".printf (pending)
                    : cache.errors.length > 0 ? " · couldn't check for updates" : " · up to date";
        }
        sub = said;
        return "%s, %s".printf (t.format ("%-d %b %Y"), Core.time_of_day ((double) t.to_unix ()));
    }

    /* How many days before now t was, by the calendar (last night is Yesterday), in
     * sentence case: it starts the subtitle. */
    public string ago (DateTime t, DateTime now) {
        var a = Date (), b = Date ();
        a.set_dmy ((DateDay) t.get_day_of_month (), (DateMonth) t.get_month (), (DateYear) t.get_year ());
        b.set_dmy ((DateDay) now.get_day_of_month (), (DateMonth) now.get_month (), (DateYear) now.get_year ());
        var days = a.days_between (b);
        return days <= 0 ? "Today" : days == 1 ? "Yesterday" : "%s days ago".printf (days.to_string ());
    }

    string head (string s, int n) {
        return s.length > n ? s.substring (0, n) : s;
    }

    /* pacman.log's time ("2026-12-06T10:47:16"), taken as local time, or null. */
    DateTime? parse_stamp (string s) {
        int y = 0, mo = 0, d = 0, h = 0, mi = 0, se = 0;
        if (s.length != 19 || s.scanf ("%4d-%2d-%2dT%2d:%2d:%2d", &y, &mo, &d, &h, &mi, &se) != 6)
            return null;
        return new DateTime.local (y, mo, d, h, mi, se);   // null for a day or a time that can't be
    }

    public Gtk.Widget about_page (Window.Window win) throws GLib.Error {
        // the mark without the boot splash's gradient, which lives only there and on the lock
        // screen (DESIGN.md → Colour): the bar's mug over the name, a title that leads
        var logo = new Gtk.Image.from_file (LOGO ());
        logo.pixel_size = 96;   // own size: the About logo, as tall as the lock screen's mug (DESIGN.md → Exceptions)
        var tag = Panel.label (TAGLINE, {"subtle"}, 0.5f);
        tag.wrap = true;
        var head_box = Panel.vbox ({logo, Panel.label (NAME, {"text-large", "bold", "bright"}, 0.5f), tag}, Kit.S ());
        head_box.halign = Gtk.Align.CENTER;
        head_box.add_css_class ("about-head");
        var device = Sysinfo.device ();
        string? mem_sub, upd_sub;
        var mem = memory (out mem_sub);
        var upd = last_upgrade (out upd_sub);
        var who = Core.account ();
        var version = Sysinfo.version ();
        var src = Source.current (Core.ROOT ());   // where this copy updates from (hyppuccin source): a fork's, a spin's, or hyppuccin's
        var repo = src != null ? src[1] : Source.REPO;
        var site = Source.web (repo);
        Gtk.Widget?[] hardware = {};
        if (device != "")
            hardware += Ui.row ("Device", null, {Ui.value (device)}, "\xf3\xb0\x8c\xa2");   // U+F0322
        hardware += Ui.row ("Processor", Sysinfo.threads (),
                            {Ui.value (Sysinfo.processor () != "" ? Sysinfo.processor () : "?")}, "\xf3\xb0\xbb\xa0");   // U+F0EE0
        foreach (var g in Sysinfo.gpus ())
            hardware += Ui.row ("Graphics", "Driver: %s".printf (g.driver), {Ui.value (g.name)}, "\xf3\xb0\xa2\xae");   // U+F08AE
        hardware += Ui.row ("Memory", mem_sub, {Ui.value (mem)}, "\xf3\xb0\x8d\x9b");   // U+F035B
        foreach (var d in Sysinfo.disks ())   // a long mount path: cut with …
            hardware += Ui.row ("Storage", d.use, {Ui.value ("%s · %s".printf (d.model, d.size))}, "\xf3\xb0\x8b\x8a",   // U+F02CA
                                null, false, false, true);
        var hypr = Sysinfo.hyprland ();
        return Ui.page ("About", "This desktop, and the system and hardware it runs on.", {
            head_box,
            Ui.group ("Project", {
                Ui.row ("Desktop", "Updated with hyppuccin update", {Ui.value ("%s %s".printf (NAME, version).strip ())},
                        "\xf3\xb0\x85\xb6"),   // U+F0176
                Ui.row ("Source code", "Dotfiles, install script and this app",
                        {site != "" ? (Gtk.Widget) Ui.link_button (Source.short (repo), site) : Ui.value (Source.short (repo))},
                        "\xf3\xb0\x8a\xa4"),   // U+F02A4
                Ui.row ("Theme", null, {Ui.value (Core.text (Core.lead (), "theme"))}, "\xf3\xb0\x8f\x98"),   // U+F03D8
                Ui.row ("Licence", null, {Ui.value ("MIT")}, "\xf3\xb0\x88\x99")   // U+F0219
            }),
            Ui.group ("Developer", {
                Ui.row (DEVELOPER, null, {Ui.link_button (EMAIL, "mailto:" + EMAIL)}, "\xf3\xb0\x80\x84")   // U+F0004
            }),
            Ui.group ("System", {
                Ui.row ("User", null, {Ui.value (who.full_name != "" ? "%s (%s)".printf (who.full_name, who.pw_name)
                                                                    : who.pw_name)}, "\xf3\xb0\x80\x89"),   // U+F0009
                Ui.row ("Operating system", null, {Ui.value (Sysinfo.os_name ())}, "\xf3\xb0\xa3\x87"),   // U+F08C7
                Ui.row ("Kernel", null, {Ui.value (Sysinfo.kernel ())}, "\xf3\xb0\x98\x9a"),   // U+F061A
                Ui.row ("Compositor", null, {Ui.value (hypr != "" ? hypr : "?")}, "\xf3\xb0\x8d\xb9"),   // U+F0379
                Ui.row ("Last update", upd_sub, {Ui.value (upd)}, "\xf3\xb0\x9a\xb0")   // U+F06B0
            }),
            Ui.group ("Hardware", hardware)
        });
    }
}
