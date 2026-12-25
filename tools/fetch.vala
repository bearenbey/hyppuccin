/* `hyppuccin fetch`: this desktop and the computer it runs on,
 * beside the mug. hyppuccin builds this in: Fetch.run (args).
 *
 * In a terminal, the bar's mug (desktop/mug.svg) is drawn in half blocks, its cup in
 * accent and its heart in magenta, with the facts beside it (DESIGN.md → Terminal
 * output). In a pipe the mug and the colours stay out, and each fact is one line,
 * "Label: value", for another program to read. */
namespace Fetch {
    // The mug, a pixel to half a cell, so two rows of it make one line of text: the
    // heart (h) rises from the cup (c), as on the bar's launcher.
    public const string[] MUG = {
        ".hhh..hhh.........",
        "hhhhhhhhhh........",
        "hhhhhhhhhh........",
        ".hhhhhhhh.........",
        "..hhhhhh..........",
        "...hhhh...........",
        "....hh............",
        "..................",
        "cccccccccccccc....",
        "cccccccccccccccc..",
        "cccccccccccccccccc",
        "cccccccccccccc..cc",
        "cccccccccccccc..cc",
        "cccccccccccccc..cc",
        "cccccccccccccccccc",
        ".ccccccccccccccc..",
        ".cccccccccccc.....",
        "...cccccccc......."
    };
    public const int GAP = 4;   // spaces between the mug and the facts

    /* The mug's lines: ▀ ▄ █ in the colour of the part they draw. */
    public string[] mug () {
        Term.init ();
        string[] lines = {};
        for (var r = 0; r + 1 < MUG.length; r += 2) {
            var top = MUG[r];
            var low = MUG[r + 1];
            var line = new StringBuilder ();
            for (var i = 0; i < top.length; i++) {
                var t = top[i], b = low[i];
                if (t == b)
                    line.append (t == '.' ? " " : colour (t) + "█");
                else   // the heart and the cup never share a cell
                    line.append (b == '.' ? colour (t) + "▀" : colour (b) + "▄");
            }
            lines += line.str + Term.R;
        }
        return lines;
    }

    string colour (char part) {
        return part == 'h' ? Term.MAGENTA : Term.ACCENT;
    }

    /* A fact: its label ("" between the desktop and the hardware) and value. */
    public class Fact : Object {
        public string label;
        public string value;

        public Fact (string label, string value) {
            this.label = label;
            this.value = value;
        }
    }

    /* The facts in Settings → About's order, an empty label between the desktop and the
     * hardware. A fact that can't be read is left out. */
    public Fact[] facts () {
        string theme;
        try {
            var lead = Leadfile.settings (Sysinfo.ROOT () + "/rice.toml");
            var node = lead.get_member ("theme");
            theme = node != null && node.get_value_type () == typeof (string) ? node.get_string () : "";
        } catch (Error e) {
            theme = "";
        }
        var pkgs = Sysinfo.packages ();
        var mem = Sysinfo.memory ();
        var cpu = Sysinfo.processor ();
        Fact[] all = {
            new Fact ("Desktop", ("hyppuccin " + Sysinfo.version ()).strip ()),
            new Fact ("Theme", theme),
            new Fact ("Operating system", Sysinfo.os_name ()),
            new Fact ("Kernel", Sysinfo.kernel ()),
            new Fact ("Compositor", Sysinfo.hyprland ()),
            new Fact ("Shell", Sysinfo.shell ()),
            new Fact ("Uptime", Sysinfo.uptime ()),
            new Fact ("Packages", pkgs == null ? ""
                      : pkgs[1] != 0 ? "%d · %d from the AUR".printf (pkgs[0], pkgs[1]) : pkgs[0].to_string ()),
            new Fact ("", ""),
            new Fact ("Device", Sysinfo.device ()),
            new Fact ("Processor", cpu != "" ? "%s · %s".printf (cpu, Sysinfo.threads ()) : "")
        };
        foreach (var g in Sysinfo.gpus ())
            all += new Fact ("Graphics", g.name);
        all += new Fact ("Memory", mem == null ? ""
                         : "%s of %s in use".printf (Sysinfo.gib (mem[1]), Sysinfo.gib (mem[0])));
        foreach (var d in Sysinfo.disks ())
            all += new Fact ("Storage", d.use);
        all += new Fact ("Battery", Sysinfo.battery ());
        Fact[] kept = {};
        foreach (var f in all)
            if (f.value != "" || f.label == "")
                kept += f;
        return kept;
    }

    /* `hyppuccin fetch [args]` → the exit status. */
    public int run (string[] args) {
        Term.init ();
        if (args.length > 0)
            Term.die ("Unknown option %s. See hyppuccin --help.".printf (string.joinv (" ", args)), 2);
        var who = Sysinfo.account ().pw_name;
        var u = Posix.utsname ();
        var title = "%s@%s".printf (who, u.nodename);
        var rows = facts ();
        if (!Term.TTY) {   // for another program: one fact to a line
            var text = new StringBuilder (title + "\n");
            foreach (var f in rows)
                if (f.label != "")
                    text.append ("%s: %s\n".printf (f.label, f.value));
            stdout.printf ("%s", text.str);
            return 0;
        }
        var width = 0;
        foreach (var f in rows)
            width = int.max (width, f.label.char_count ());
        width += 2;
        var cols = Term.columns ();
        var pic = mug ();
        var left = MUG[0].length + GAP;
        if (cols < left + width + 24) {   // too narrow for both: the facts alone
            pic = {};
            left = 0;
        }
        var room = int.max (8, cols - left - width - 1);   // a longer value is cut with …
        string[] text = {Term.ACCENT + Term.B + title + Term.R, ""};
        foreach (var f in rows) {
            if (f.label == "") {
                text += "";
                continue;
            }
            var v = f.value.char_count () <= room ? f.value
                    : f.value.substring (0, f.value.index_of_nth_char (room - 1)) + "…";
            var label = f.label + string.nfill (width - f.label.char_count (), ' ');
            text += Term.MUTED + label + Term.R + v;
        }
        var n = int.max (pic.length, text.length);
        var out_text = new StringBuilder ();
        for (var i = 0; i < n; i++) {
            var p = i < pic.length ? pic[i] : "";
            var t = i < text.length ? text[i] : "";
            out_text.append (rstrip ((p != "" ? p + string.nfill (GAP, ' ') : string.nfill (left, ' ')) + t) + "\n");
        }
        stdout.printf ("%s", out_text.str);
        return 0;
    }

    /* s without the white space at its end. */
    string rstrip (string s) {
        var end = s.length;
        while (end > 0 && (s[end - 1] == ' ' || s[end - 1] == '\t' || s[end - 1] == '\n' || s[end - 1] == '\r'
                           || s[end - 1] == '\x0b' || s[end - 1] == '\x0c'))
            end--;
        return s.substring (0, end);
    }
}
