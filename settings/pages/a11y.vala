/* Accessibility: text and cursor size, reduce motion, the screen reader and the
 * on-screen keyboard (rice.toml [accessibility], hypr/scripts/a11y.sh). */
namespace PageA11y {
    public bool running (string name) {
        return Common.pids_of (name).length > 0;
    }

    delegate string StepName (double step);

    /* A dropdown of fixed steps; a hand-edited value shows as the nearest one. whole:
     * the steps are whole numbers (saved as such). */
    Gtk.DropDown pick (Json.Object a, string key, double[] options, double def, bool whole, StepName fmt) {
        var have = Core.number (a, key, def);
        var cur = 0;
        for (var i = 1; i < options.length; i++)
            if ((options[i] - have).abs () < (options[cur] - have).abs ())
                cur = i;
        string[] opts = {}, names = {};
        for (var i = 0; i < options.length; i++) {
            opts += i.to_string ();
            names += fmt (options[i]);
        }
        double[] steps = options;
        return Ui.dropdown (opts, cur.to_string (), (v) => {
            var step = steps[int.parse (v)];
            Core.save ("accessibility", key, whole ? Core.int_value ((int64) step) : Core.float_value (step));
        }, names);
    }

    /* A switch that turns it on now and at login (start/stop: argv); without the
     * program, a note saying which package it needs. */
    Gtk.Widget tool (Json.Object a, string key, string title, string sub, string exe, string pkg, string[] start,
                     string[] stop) {
        if (Environment.find_program_in_path (exe) == null) {
            var first = sub;
            if (". " in sub)   // (no ?: here: Vala frees split ()'s array before it copies [0])
                first = sub.split (". ")[0];
            first = Common.no_stop (first);
            return Ui.needs (title, pkg, first + ". ");
        }
        string[] on_cmd = start, off_cmd = stop;
        return Ui.row (title, sub, {Panel.@switch (Core.flag (a, key, false) || running (exe), (on) => {
            Core.save ("accessibility", key, Core.bool_value (on));
            if (on != running (exe))
                Panel.sh (on ? on_cmd : off_cmd);
        })});
    }

    public Gtk.Widget a11y_page (Window.Window win) throws GLib.Error {
        var a = Core.table (Core.lead (), "accessibility");
        var seeing = Ui.group ("Seeing", {
            Ui.row ("Text size", "hyppuccin, kitty and GTK apps at once, Qt apps on restart",
                    {pick (a, "text_scale", {0.8, 0.9, 1.0, 1.1, 1.25, 1.5, 1.75, 2.0}, 1.0, false,
                           (s) => "%d%%".printf ((int) Math.rint (s * 100)))}),
            Ui.row ("Cursor size", null, {pick (a, "cursor_size", {18, 24, 32, 48, 64}, 18, true,
                                                (s) => "%d px".printf ((int) s))}),
            Ui.row ("Reduce motion", "Turns off window and workspace animations, and asks apps to do the same",
                    {Ui.toggle ("accessibility", "reduce_motion", Core.flag (a, "reduce_motion", false))})
        });
        string[] reader_toggle = {Path.build_filename (Core.ROOT (), "hypr/scripts/a11y.sh"), "reader"};
        var key = Core.shortcut_keys ("screen_reader");   // as set in Settings → Shortcuts; none: no sentence about it
        var reader = tool (a, "screen_reader", "Screen reader",
                           "Orca reads the screen aloud." + (key != "" ? " %s turns it on or off.".printf (key) : ""),
                           "orca", "orca", reader_toggle, reader_toggle);
        var osk = tool (a, "keyboard", "On-screen keyboard", "Opens in text fields.", "squeekboard", "squeekboard",
                        {"squeekboard"}, {"pkill", "-x", "squeekboard"});
        return Ui.page ("Accessibility", "Text size, motion, screen reader and on-screen keyboard "
                        + "(rice.toml [accessibility]).",
                        {seeing, Ui.group ("Screen reader", {reader}), Ui.group ("On-screen keyboard", {osk})});
    }
}
