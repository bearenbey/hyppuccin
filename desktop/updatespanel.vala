/* The updates drawer: pending repo + AUR packages, check
 * again, run the update. Opened by clicking the bar's updates item; again (or Esc)
 * closes it. */
namespace Updatespanel {
    public string SYSUPDATE () {
        return Path.build_filename (Environment.get_home_dir (), ".config/hypr/scripts/sysupdate.sh");
    }

    int checking_ = 0;   // a check is running (its thread sets it back)

    public bool checking () {
        return AtomicInt.get (ref checking_) != 0;
    }

    Json.Node pkgs (GenericArray<Updates.Pkg> list) {
        var a = new Json.Array ();
        foreach (var p in list.data) {
            var o = new Json.Object ();
            o.set_string_member ("name", p.name);
            o.set_string_member ("old", p.old);
            o.set_string_member ("new", p.@new);
            o.set_string_member ("src", p.src);
            a.add_object_element (o);
        }
        return Drawers.array_node (a);
    }

    /* {"data": the last check ({"time", "repo", "aur", "errors"}) or null, "checking"}. */
    public Json.Node? get () throws Error {
        var o = new Json.Object ();
        var data = Updates.load ();
        if (data != null) {
            var d = new Json.Object ();
            d.set_double_member ("time", data.time);
            d.set_member ("repo", pkgs (data.repo));
            d.set_member ("aur", pkgs (data.aur));
            d.set_member ("errors", Drawers.strings (data.errors));
            o.set_object_member ("data", d);
        } else {
            o.set_null_member ("data");
        }
        o.set_boolean_member ("checking", checking ());
        return Drawers.node_of (o);
    }

    public void check () {
        AtomicInt.set (ref checking_, 1);
        Drawers.refresh (0, true);
        Panel.background (() => {
            // its own process: the check still finishes (and updates the bar) if the drawer
            // closes first. It can take minutes (two network checks of up to 120 s each).
            Panel.sh ({Common.root () + "/bin/updates", "check"}, true, 300);
            Panel.sh ({"flock", Updates.LOCK (), "true"}, true, 300);   // the bar's own check was at it already: until that's done
            AtomicInt.set (ref checking_, 0);
            Drawers.refresh (10);
        });
    }

    public void update_now () {
        Panel.popup ("sysupdate", "System update", {SYSUPDATE ()});
    }

    public Gtk.Widget build (Json.Node? d) {
        var data = Drawers.at (d, "data");
        var have = Common.truthy (data);
        var is_checking = Drawers.flag (d, "checking");
        var right = Panel.label (is_checking ? "Checking…" : "", {"muted"}, 1);
        right.ellipsize = Pango.EllipsizeMode.END;
        if (have && !is_checking) {
            var time = Drawers.number (data, "time");
            Drawers.keep_saying (right, () => "Checked " + Updates.ago (time));
        }
        var box = Panel.vbox ({Panel.header (Updates.ICON, "Updates", null, right)});
        if (!have) {
            box.append (Panel.hero ("?", "Not checked yet", Theme.COLORS["muted"]));
        } else {
            var repo = Drawers.items (data, "repo"), aur = Drawers.items (data, "aur"), errors = Drawers.items (data, "errors");
            var n = repo.length + aur.length;
            if (n > 0)
                box.append (Panel.hero (n.to_string (), "Package" + (n != 1 ? "s" : "") + " to update",
                                        n >= 25 ? Theme.COLORS["yellow"] : null));
            else if (errors.length > 0)
                box.append (Panel.hero ("?", "Couldn't check", Theme.COLORS["muted"]));
            else
                box.append (Panel.hero ("Up to date", "Nothing to install", Theme.COLORS["green"]));
            box.append (Drawers.below (Panel.vbox ({Panel.kv ("Official repos", repo.length.to_string ()),
                                                    Panel.kv ("AUR", aur.length.to_string ())}), Panel.S ()));
            foreach (var e in errors)
                box.append (Drawers.wrapped (Panel.label (Drawers.str (e), {"note", "bad"})));
            // the drawer's main action, near the top (DESIGN.md → Keep frequent things close);
            // with nothing waiting it isn't shown, unless the check failed: then an update may be
            if (n > 0 || errors.length > 0)
                box.append (Drawers.below (Panel.pill_row ({Panel.button (Updates.ICON + "  Update now", () => update_now (),
                                                                          {"pill", "primary"})}), Panel.S ()));
            if (n > 0) {
                box.append (Panel.section ("Packages"));
                Gtk.Widget[] rows = {};
                Json.Node[] all = repo;
                foreach (var p in aur)
                    all += p;
                foreach (var p in all) {
                    var src = Drawers.text (p, "src");
                    rows += Panel.item (Kit.glyph (src == "repo" ? 0xF03D3 : 0xF0AB8), Drawers.text (p, "name"),
                                        "%s  →  %s".printf (Drawers.text (p, "old"), Drawers.text (p, "new")),
                                        src == "aur" ? "AUR" : "");
                }
                Theme.load ();
                box.append (Panel.scrolled (Panel.item_list (rows), Theme.SIZE["row"] * 9));
            }
        }
        // the footer: the rare action (the bar checks by itself)
        box.append (Panel.footer ({Panel.button (Kit.glyph (0xF0450) + "  Check now", () => check (), {}, null,
                                                 !is_checking)}));
        return box;
    }

    /* How the desktop opens it (drawers.vala). A check from before may still run: it says so. */
    public Drawers.Spec DRAWER () {
        return new Drawers.Spec () { get = get, build = build, interval = 3000 };
    }
}
