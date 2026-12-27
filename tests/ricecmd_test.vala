/* The rest of rice's checks: its commands (rice.vala, beyond the drawing rice-test
 * checks), for ./test. Each check is a line, "PASS name" or "FAIL name<TAB>detail".
 *
 *   ricecmd-test TREE    TREE: the scratch copy (tests/lib.vala scratch_tree); only read.
 *
 * Defaults: every setting in TREE's rice.toml has a default of its type (Leadfile.DEFAULTS),
 * and the copy's rice.toml holds them. Templates: every *.tmpl drawn in a dark and a light
 * theme, from an empty rice.toml and with reduce motion, each read back as what it is (JSON,
 * TOML, Lua, shell, fish, SVG, CSS, INI, Hyprland's own); kitty's and tmux's are only drawn,
 * as only they can read them. Then rice check, rice set, rice's command line,
 * the edits of rice.toml, rice apply when something is in its way, rice plymouth, the
 * reloads and the settings outside the project (GTK, Qt, GNOME, the cursor).
 *
 * Everything runs in a folder of the test's own: copies of TREE's templates, themes and
 * rice.toml, its own HOME and XDG folders, and stand-ins first on PATH for every command
 * rice runs (hyprctl, pkill, tmux, gsettings, gtk-update-icon-cache, the reloaded
 * programs), so the desktop is never asked and nothing of yours is written. No colour is
 * typed in this file: rice check reads it. */

int failed = 0;

namespace Rice {
    /* run_quietly (), for the checks. */
    public int quietly (string[] argv, int timeout) {
        return run_quietly (argv, timeout);
    }
}

bool check (string name, bool ok, string detail = "") {
    if (ok) {
        print ("PASS %s\n", name);
    } else {
        print ("FAIL %s\t%s\n", name, detail.make_valid ().replace ("\n", "⏎"));
        failed++;
    }
    return ok;
}

string tmp;
string bin;
string fake;

void save (string path, string text, int mode = 0644) {
    DirUtils.create_with_parents (Path.get_dirname (path), 0755);
    try {
        FileUtils.set_contents (path, text);
    } catch (FileError e) {
        error ("ricecmd-test: %s", e.message);
    }
    FileUtils.chmod (path, mode);
}

string text_of (string path) {
    try {
        string text;
        FileUtils.get_contents (path, out text);
        return text;
    } catch (FileError e) {
        return "";
    }
}

/* the first line of a file that starts so ("" if none) */
string line_of (string path, string prefix) {
    foreach (var l in text_of (path).split ("\n"))
        if (l.has_prefix (prefix))
            return l;
    return "";
}

/* what the stand-ins were asked to run since the last call (and forget it) */
string calls () {
    var log = text_of (fake + "/calls.log");
    save (fake + "/calls.log", "");
    return log;
}

/* a folder that holds a copy of TREE's rice.toml and themes, as HYPPUCCIN_ROOT */
string new_root (string tree, string name) {
    var root = Path.build_filename (tmp, name);
    save (root + "/rice.toml", text_of (tree + "/rice.toml"));
    try {
        var dir = Dir.open (tree + "/themes");
        string? f;
        while ((f = dir.read_name ()) != null)
            if (f.has_suffix (".toml"))
                save (Path.build_filename (root, "themes", f), text_of (Path.build_filename (tree, "themes", f)));
    } catch (FileError e) {
        check ("the tree has themes", false, e.message);
    }
    foreach (var program in new string[] {"desktop", "notifications", "plymouth-build"})
        save (Path.build_filename (root, "bin", program), RELOADED, 0755);
    Environment.set_variable ("HYPPUCCIN_ROOT", root, true);
    return root;
}

// ── Running a piece of rice with its output caught ──

delegate void Body () throws GLib.Error;

class Said : Object {
    public string out_text = "";
    public string err_text = "";
    public GLib.Error? error = null;
}

/* body () with stdout and stderr (fds 1 and 2) going to files: what it printed, and the
 * error it threw (rice's Exit: what main would say) */
Said said (Body body) {
    var result = new Said ();
    var out_path = tmp + "/said.out";
    var err_path = tmp + "/said.err";
    stdout.flush ();
    stderr.flush ();
    var saved_out = Posix.dup (1);
    var saved_err = Posix.dup (2);
    var o = Posix.open (out_path, Posix.O_WRONLY | Posix.O_CREAT | Posix.O_TRUNC, 0600);
    var e = Posix.open (err_path, Posix.O_WRONLY | Posix.O_CREAT | Posix.O_TRUNC, 0600);
    Posix.dup2 (o, 1);
    Posix.dup2 (e, 2);
    Posix.close (o);
    Posix.close (e);
    try {
        body ();
    } catch (GLib.Error err) {
        result.error = err;
    }
    stdout.flush ();
    stderr.flush ();
    Posix.dup2 (saved_out, 1);
    Posix.dup2 (saved_err, 2);
    Posix.close (saved_out);
    Posix.close (saved_err);
    result.out_text = text_of (out_path);
    result.err_text = text_of (err_path);
    foreach (var l in result.err_text.split ("\n"))   // GLib's own words are no part of it: ./test looks for them
        if (" CRITICAL **" in l || "-CRITICAL **" in l)
            stderr.puts (l + "\n");
    return result;
}

string message_of (Said s) {
    return s.error == null ? "(none)" : s.error.message;
}

// ── Stand-ins ──

const string RELOADED = """#!/bin/sh
# the test's stand-in for a program rice reloads: noted, its exit status from fake/NAME-status
name=${0##*/}
echo "$name $*" >> "$RICE_FAKE/calls.log"
s=$(cat "$RICE_FAKE/$name-status" 2>/dev/null || echo 0)
[ "$s" != 0 ] && echo "$name: it isn't running, so there's nothing to reload." >&2
exit $s
""";

void stand_ins () {
    save (bin + "/hyprctl", """#!/bin/sh
# the test's stand-in: noted; monitors -j from fake/monitors.json; a subcommand named in fake/hyprctl-fail fails
echo "hyprctl $*" >> "$RICE_FAKE/calls.log"
if [ "$1 $2" = "monitors -j" ]; then
    [ -f "$RICE_FAKE/monitors.json" ] && exec cat "$RICE_FAKE/monitors.json"
    exit 1
fi
[ "$2" = listactive ] && cat "$RICE_FAKE/listactive" 2>/dev/null
if [ -f "$RICE_FAKE/hyprctl-fail" ] && grep -qx "$1" "$RICE_FAKE/hyprctl-fail"; then
    printf '  error: %s went wrong  \n' "$1" >&2; exit 3
fi
exit 0
""", 0755);
    foreach (var name in new string[] {"pkill", "tmux", "gtk-update-icon-cache"})
        save (bin + "/" + name, """#!/bin/sh
# the test's stand-in: noted, its exit status from fake/NAME-status
echo "${0##*/} $*" >> "$RICE_FAKE/calls.log"
exit $(cat "$RICE_FAKE/${0##*/}-status" 2>/dev/null || echo 0)
""", 0755);
    save (bin + "/gsettings", """#!/bin/sh
# the test's stand-in: values in fake/gsettings.state ("schema key value" lines), sets noted
state="$RICE_FAKE/gsettings.state"
case "$1" in
list-recursively)
    out=$(grep "^$2 " "$state" 2>/dev/null)
    [ -z "$out" ] && exit 1
    printf '%s\n' "$out";;
set)
    echo "gsettings $*" >> "$RICE_FAKE/calls.log"
    old=$(grep "^$2 $3 " "$state" | cut -d' ' -f3-)
    case "$old" in "'"*) new="'$4'";; *) new="$4";; esac
    grep -v "^$2 $3 " "$state" > "$state.new"; echo "$2 $3 $new" >> "$state.new"; mv "$state.new" "$state";;
*) exit 1;;
esac
""", 0755);
    save (fake + "/calls.log", "");
    Environment.set_variable ("PATH", bin + ":" + (Environment.get_variable ("PATH") ?? "/usr/bin:/bin"), true);
    Environment.set_variable ("RICE_FAKE", fake, true);
}

/* every command rice runs is a stand-in here: never the real one */
bool stood_in () {
    foreach (var name in new string[] {"hyprctl", "pkill", "tmux", "gsettings", "gtk-update-icon-cache"}) {
        var found = Environment.find_program_in_path (name);
        if (found == null || !found.has_prefix (bin + "/")) {
            check ("every command rice runs is a stand-in", false, "%s is %s".printf (name, found ?? "missing"));
            return false;
        }
    }
    return true;
}

// ── Defaults ──

string kind_of (Json.Node node) {
    switch (node.get_node_type ()) {
    case Json.NodeType.OBJECT:
        return "table";
    case Json.NodeType.ARRAY:
        return "list";
    case Json.NodeType.VALUE:
        var t = node.get_value_type ();
        return t == typeof (bool) ? "bool" : t == typeof (int64) ? "int" : t == typeof (double) ? "float" : "text";
    default:
        return "none";
    }
}

/* Python's ==: numbers by value, lists item by item, tables key by key */
bool same_value (Json.Node a, Json.Node b) {
    var ka = kind_of (a), kb = kind_of (b);
    if ((ka == "int" || ka == "float") && (kb == "int" || kb == "float"))
        return (ka == "int" ? (double) a.get_int () : a.get_double ()) == (kb == "int" ? (double) b.get_int () : b.get_double ());
    if (ka != kb)
        return false;
    switch (ka) {
    case "bool":
        return a.get_boolean () == b.get_boolean ();
    case "text":
        return a.get_string () == b.get_string ();
    case "list":
        var x = a.get_array (), y = b.get_array ();
        if (x.get_length () != y.get_length ())
            return false;
        for (var i = 0; i < x.get_length (); i++)
            if (!same_value (x.get_element (i), y.get_element (i)))
                return false;
        return true;
    case "table":
        var x = a.get_object (), y = b.get_object ();
        if (x.get_size () != y.get_size ())
            return false;
        foreach (var k in x.get_members ())
            if (!y.has_member (k) || !same_value (x.get_member (k), y.get_member (k)))
                return false;
        return true;
    }
    return true;
}

const string[] OWN_TABLES = {"input.mice"};   // tables of your own in rice.toml: no defaults, shipped empty

void walk_defaults (Json.Object table, Json.Object? defaults, string path, GenericArray<string> off) {
    foreach (var k in table.get_members ()) {
        var here = path == "" ? k : path + "." + k;
        if (here in OWN_TABLES)
            continue;
        var v = table.get_member (k);
        var d = defaults != null && defaults.has_member (k) ? defaults.get_member (k) : null;
        if (v.get_node_type () == Json.NodeType.OBJECT) {
            walk_defaults (v.get_object (), d != null && d.get_node_type () == Json.NodeType.OBJECT ? d.get_object () : null,
                           here, off);
            continue;
        }
        var kind = d == null ? "" : kind_of (d);
        var fits = d != null && (kind_of (v) == kind || (kind == "float" && kind_of (v) == "int"));
        check (@"$here has a default", fits,
               d == null ? "add it to DEFAULTS in tools/leadfile.vala" : "it's %s, its default %s".printf (kind_of (v), kind));
        if (d != null && !same_value (v, d))
            off.add (@"$here = $(Leadfile.toml_value (v))");
    }
}

void defaults (string tree) {
    Json.Object shipped;
    try {
        shipped = Toml.load (tree + "/rice.toml").get_object ();
    } catch (GLib.Error e) {
        check ("the copy's rice.toml reads", false, e.message);
        return;
    }
    var off = new GenericArray<string> ();
    walk_defaults (shipped, Leadfile.DEFAULTS (), "", off);
    foreach (var table in OWN_TABLES) {   // [input.mice]: in the file, empty
        Json.Node? t = new Json.Node (Json.NodeType.OBJECT);
        t.set_object (shipped);
        foreach (var k in table.split ("."))
            t = t != null && t.get_node_type () == Json.NodeType.OBJECT && t.get_object ().has_member (k)
                ? t.get_object ().get_member (k) : null;
        if (t != null && t.get_node_type () == Json.NodeType.OBJECT && t.get_object ().get_size () > 0)
            off.add (@"[$table] " + string.joinv (", ", list_strings (t.get_object ().get_members ())));
    }
    check ("the tests' rice.toml has every setting at its default, and your own tables empty", off.length == 0,
           string.joinv ("; ", off.data));
}

string[] list_strings (List<unowned string> l) {
    string[] out_list = {};
    foreach (var s in l)
        out_list += s;
    return out_list;
}

// ── Templates ──

/* CSS and the boot splash's script: comments and strings out, then { and } must pair up. */
string braces (string text) {
    try {
        var plain = new Regex ("/\\*.*?\\*/", RegexCompileFlags.DOTALL).replace_literal (text, -1, 0, "");
        plain = new Regex ("\"(?:\\\\.|[^\"\\\\])*\"").replace_literal (plain, -1, 0, "\"\"");
        var depth = 0;
        for (var i = 0; i < plain.length; i++) {
            depth += plain[i] == '{' ? 1 : plain[i] == '}' ? -1 : 0;
            if (depth < 0)
                return "a } without its {";
        }
        return depth == 0 ? "" : "%d { not closed".printf (depth);
    } catch (RegexError e) {
        return e.message;
    }
}

[CCode (cname = "json_parser_set_strict")]
extern void json_parser_set_strict (Json.Parser parser, bool strict);

/* Hyprland's own (hypr/*.conf): a line's comment out (## is a # in a value), then as CSS */
string hypr_braces (string text) {
    try {
        return braces (new Regex ("(?m)(?<!#)#(?!#).*$").replace_literal (text, -1, 0, ""));
    } catch (RegexError e) {
        return e.message;
    }
}

/* An INI file (qt6ct's colours, desktop/theme.ini, the boot splash's own) */
string ini (string text) {
    try {
        var file = new KeyFile ();
        file.load_from_data (text, -1, KeyFileFlags.NONE);
        return file.get_groups ().length > 0 ? "" : "no sections";
    } catch (GLib.Error e) {
        return e.message;
    }
}

string[] not_installed;   // the reading programs that aren't here

/* a reading program's verdict on text: "" if it read, else its last line of complaint;
 * null when the program isn't installed */
string? reads (string[] argv, string text) {
    if (Environment.find_program_in_path (argv[0]) == null) {
        if (!(argv[0] in not_installed))
            not_installed += argv[0];
        return null;
    }
    try {
        var p = new Subprocess.newv (argv, SubprocessFlags.STDIN_PIPE | SubprocessFlags.STDOUT_PIPE | SubprocessFlags.STDERR_PIPE);
        string o, e;
        p.communicate_utf8 (text, null, out o, out e);
        if (p.get_exit_status () == 0)
            return "";
        var said = e.strip ().split ("\n");
        return said.length > 0 && said[said.length - 1] != "" ? said[said.length - 1] : "doesn't parse";
    } catch (GLib.Error err) {
        return err.message;
    }
}

const string PY_XML = """import sys, xml.etree.ElementTree as ET
try:
    ET.fromstring(sys.stdin.read())
except ET.ParseError as e:
    sys.exit(str(e).splitlines()[0])
""";

/* Why a drawn file isn't what its name says it is, "" when it is, or null when nothing here
 * can read it. */
string? problem (string path) {
    var text = text_of (path);
    var name = Path.get_basename (path);
    var dot = name.last_index_of_char ('.');
    var kind = dot > 0 ? name.substring (dot) : "";
    switch (kind) {
    case ".json":
        var parser = new Json.Parser ();
        json_parser_set_strict (parser, true);
        try {
            parser.load_from_data (text);
            return "";
        } catch (GLib.Error e) {
            return e.message.split ("\n")[0];
        }
    case ".toml":
        try {
            Toml.parse (text);
            return "";
        } catch (Toml.Error e) {
            return e.message;
        }
    case ".svg":
        return reads ({"python3", "-I", "-c", PY_XML}, text);
    case ".css":
        return braces (text);
    case ".lua":
        return reads ({"luac", "-p", "-"}, text);
    case ".ini":
    case ".plymouth":
        return ini (text);
    case ".conf":
        if (path.contains ("/qt6ct/"))
            return ini (text);
        return path.contains ("/hypr/") ? hypr_braces (text) : null;
    case ".script":
        return hypr_braces (text);
    case ".theme":   // btop's: lines of theme[name]="colour", as the shell writes an array
    case ".sh":
        return reads ({"bash", "-n"}, text);
    case ".fish":
        return reads ({"fish", "--no-execute"}, text);
    }
    return null;
}

void templates (string tree) {
    // a scratch copy looks as hyppuccin ships it, whatever your theme and fonts: what the
    // Vala programs read (desktop/theme.ini) is drawn from the shipped rice.toml
    var d = Leadfile.DEFAULTS ();
    var drawn = text_of (tree + "/desktop/theme.ini");
    string[] want = {"(%s)".printf (d.get_string_member ("theme")),
                     "\nui=%s\n".printf (d.get_object_member ("font").get_string_member ("ui")),
                     "\nmono=%s\n".printf (d.get_object_member ("font").get_string_member ("mono"))};
    string[] lacking = {};
    foreach (var w in want)
        if (!(w in drawn))
            lacking += w.strip ();
    check ("a scratch copy's generated files are drawn from the shipped rice.toml", lacking.length == 0,
           string.joinv (", ", lacking));

    // TREE's templates (their modes too), themes and rice.toml, in the test's own folder
    Environment.set_variable ("HYPPUCCIN_ROOT", tree, true);
    var tmpls = Rice.templates ();
    var root = new_root (tree, "draw");
    foreach (var t in tmpls) {
        Posix.Stat st;
        Posix.stat (t, out st);
        var rel = t.substring (tree.length + 1);
        save (Path.build_filename (root, rel), text_of (t), (int) (st.st_mode & 0777));
    }
    var lead = root + "/rice.toml";
    var full = text_of (lead);
    string current, other = "";
    try {
        current = Toml.parse (full).get_object ().get_string_member ("theme");
        var wanted = Rice.theme_variant (new Template.Str (current)) == "dark" ? "light" : "dark";
        foreach (var n in Rice.theme_names ())
            if (other == "" && Rice.theme_variant (new Template.Str (n)) == wanted)
                other = n;
    } catch (GLib.Error e) {
        check ("the copy's rice.toml names a theme", false, e.message);
        return;
    }
    string[] hows = {"in " + current, "in " + other, "from an empty rice.toml", "with reduce motion"};
    string[] texts = new string[4];
    try {
        texts[0] = Leadfile.with_key (full, null, "theme", node_of (current));
        texts[1] = Leadfile.with_key (full, null, "theme", node_of (other));
        texts[2] = "";   // every setting at its default
        var still = new Json.Node (Json.NodeType.VALUE);
        still.set_boolean (true);
        texts[3] = Leadfile.with_key (full, "accessibility", "reduce_motion", still);   // motion.duration 0
    } catch (GLib.Error e) {
        check ("the copy's rice.toml takes a theme", false, e.message);
        return;
    }
    var sorted = new GenericArray<string> ();
    foreach (var t in tmpls)
        sorted.add (t.substring (tree.length + 1));
    sorted.sort (strcmp);
    for (var i = 0; i < 4; i++) {
        save (lead, texts[i]);
        var stopped = "";
        try {
            Rice.render_all (Rice.context ());
        } catch (GLib.Error e) {   // rice reports a template error by exiting
            stopped = e.message;
        }
        if (!check ("every template draws " + hows[i], stopped == "", stopped))
            continue;
        foreach (var t in sorted.data) {
            var out_rel = t.substring (0, t.length - ".tmpl".length);
            var why = problem (Path.build_filename (root, out_rel));
            if (why != null)
                check (@"$out_rel $(hows[i])", why == "", why);
        }
    }
    // the note at the top of each is in sentence case, as all text (DESIGN.md → Words)
    string[] notes = {}, loud = {};
    try {
        var note = new Regex ("(?i)generated by `rice apply` from \\S+");
        foreach (var t in sorted.data) {
            var text = text_of (Path.build_filename (root, t.substring (0, t.length - ".tmpl".length)));
            MatchInfo m;
            if (note.match (text, 0, out m)) {
                var n = m.fetch (0);
                notes += n;
                if (!n.has_prefix ("Generated by `rice apply` from "))
                    loud += n;
            }
        }
    } catch (RegexError e) {
        loud += e.message;
    }
    check ("the note in each generated file is in sentence case", notes.length > 0 && loud.length == 0,
           notes.length == 0 ? "no notes" : string.joinv (", ", loud));
    check ("every template drawn, in a dark and a light theme", sorted.length > 20 && other != "" && current != other,
           "%d templates, %s and %s".printf (sorted.length, current, other));
}

Json.Node node_of (string s) {
    var n = new Json.Node (Json.NodeType.VALUE);
    n.set_string (s);
    return n;
}

// ── rice check ──

/* the lines of rice check's output that name path, as line numbers */
int[] flagged (string output, string path) {
    int[] lines = {};
    foreach (var l in output.split ("\n")) {
        var prefix = "  " + path + ":";
        if (l.has_prefix (prefix))
            lines += int.parse (l.substring (prefix.length).split (":")[0]);   // atoi: base 10
    }
    return lines;
}

/* the line numbers in text whose line ends with the marker */
int[] marked (string text, string marker) {
    int[] lines = {};
    var all = text.split ("\n");
    for (var i = 0; i < all.length; i++)
        if (all[i].strip ().has_suffix (marker))
            lines += i + 1;
    return lines;
}

string numbers (int[] l) {
    var b = new StringBuilder ();
    foreach (var n in l)
        b.append_printf ("%d ", n);
    return b.str.strip ();
}

/* Vala a file that draws hyppuccin's UI might hold: each line ending in FIND has a size
 * typed by hand (and "C1", "C2": colours, put in as the test runs; TQ: a verbatim string's
 * three quotes); none of the others has. */
const string PLANTED_VALA = """/* A planted file. */
namespace Planted {
    void build () {
        var a = new Gtk.Box (Gtk.Orientation.VERTICAL, 8);   // FIND
        var b = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
        var c = new Box (Orientation.HORIZONTAL, Panel.S ());
        a.spacing = 6;   // FIND
        a.margin_top = 4;   // FIND
        a.margin_start = 0;
        a.set_margin_bottom (3);   // FIND
        a.set_size_request (300, -1);   // FIND
        a.set_size_request (-1, 40);   // FIND
        a.set_size_request (Theme.SIZE["drawer"], -1);
        set_default_size (900, 560);   // FIND
        image.pixel_size = 16;   // FIND
        image.set_pixel_size (24);   // FIND
        square.width_request = 88;   // FIND
        square.height_request = 88;   // own size: a picture
        Object (orientation: Gtk.Orientation.VERTICAL, spacing: 12);   // FIND
        Object (orientation: Gtk.Orientation.VERTICAL, spacing: Panel.M ());
        label.set_markup ("<span size=\"x-large\">big</span>");   // FIND
        label.set_markup ("<span size='4000'>big</span>");   // FIND
        label.set_markup ("<span foreground=\"%s\">x</span>".printf (Theme.COLORS["teal"]));
        var css = "padding: 12px; border: 1px solid; font-size: 1.3rem";   // FIND
        var fc = ":spacing=100";
        var x = 3;   // 12px in a line comment, and spacing = 8
        /* 16px in a block comment, set_size_request (300, -1) */
        /* a block comment
           over lines: 20px, margin_top = 4
           ends here */ var y = "8px";   // FIND
        var url = "https://example.org/a"; var z = "10px";   // FIND
        var q = '"'; var w = "6px";   // FIND
        var doc = TQa verbatim string
    with 14px in itTQ;   // FIND
        var colour = "C1";   // COLOUR
        var hypr = "C2";   // COLOUR
        var white = "#ffffff";
        var glyph = 0xF075F;
    }
}
""";

/* The kit's CSS, the same way: lines and marks may be 1px and 2px, a template's value is
 * no size typed by hand. */
const string PLANTED_CSS = """.a { border: 1px solid; padding: {{ space.s }}px 3px; }   /* FIND */
.b { outline-offset: 2px; margin: {{ space.m }}px; }
.c { font-size: 1.3rem; }   /* FIND */
/* 16px in a comment
   over lines: 20px */ .d { min-height: 9px; }   /* FIND */
.e { min-width: 88px; }   /* own size: a picture */
""";

void rice_check (string tree) {
    var root = new_root (tree, "check");
    var colour = "#" + "89b4fa";   // never typed here: rice check reads this file
    var hypr = "0x" + "ff89b4fa";

    var clean = said (() => { exit_status = Rice.cmd_check (); });
    check ("rice check: nothing typed in by hand in a copy of the themes and rice.toml (exit status 0)",
           clean.out_text == "  Nothing typed in by hand, every theme whole, every shortcut fine\n" && exit_status == 0
           && clean.error == null, clean.out_text + message_of (clean));

    // every colour form (tests/colour-forms.txt), planted in a .py and a .vala file
    string[] found = {}, passing = {};
    foreach (var l in text_of (tree + "/tests/colour-forms.txt").split ("\n")) {
        if (l.has_prefix ("find "))
            found += l.substring (5);
        else if (l.has_prefix ("pass "))
            passing += l.substring (5);
    }
    var py = new StringBuilder ();
    var vala = new StringBuilder ();
    foreach (var c in found) {
        py.append_printf ("x = '%s'\n", c.replace ("\\", "\\\\"));
        vala.append_printf ("var x = \"%s\";\n", c.replace ("\\", "\\\\"));
    }
    foreach (var c in passing) {
        py.append_printf ("x = '%s'\n", c.replace ("\\", "\\\\"));
        vala.append_printf ("var x = \"%s\";\n", c.replace ("\\", "\\\\"));
    }
    save (root + "/tools/planted.py", py.str);
    save (root + "/tools/planted.vala", vala.str);
    var forms = said (() => { exit_status = Rice.cmd_check (); });
    foreach (var file in new string[] {"tools/planted.py", "tools/planted.vala"}) {
        var lines = flagged (forms.out_text, file);
        string[] missed = {}, wrong = {};
        for (var n = 1; n <= found.length; n++)
            if (!(n in lines))
                missed += found[n - 1];
        for (var n = found.length + 1; n <= found.length + passing.length; n++)
            if (n in lines)
                wrong += passing[n - found.length - 1];
        check (@"rice check finds a colour typed in any form in $file, and lets black, white and the terminal's own pass (Colour)",
               found.length > 10 && passing.length > 5 && missed.length == 0 && wrong.length == 0,
               "missed: %s; flagged: %s".printf (string.joinv (" ", missed), string.joinv (" ", wrong)));
    }
    check ("rice check: a problem is exit status 1, and counted", exit_status == 1
           && Regex.match_simple ("\n  [0-9]+ problems\n$", forms.out_text), forms.out_text.substring (int.max (0, forms.out_text.length - 80)));
    FileUtils.unlink (root + "/tools/planted.py");
    FileUtils.unlink (root + "/tools/planted.vala");

    // sizes typed into a file that draws the UI: Vala (desktop/, settings/ and its pages,
    // viewer/, browser/), the kit's CSS; in tools/ only the colours count
    var planted = PLANTED_VALA.replace ("\"C1\"", "\"" + colour + "\"").replace ("\"C2\"", "\"" + hypr + "\"")
                              .replace ("TQ", "\"\"\"");
    foreach (var file in new string[] {"desktop/zz.vala", "settings/zz.vala", "settings/pages/zz.vala", "viewer/zz.vala", "browser/zz.vala", "tools/zz.vala"})
        save (Path.build_filename (root, file), planted);
    save (root + "/desktop/kit.css.tmpl", PLANTED_CSS);
    var sizes = said (() => { exit_status = Rice.cmd_check (); });
    var finds = marked (planted, "FIND");
    var colours = marked (planted, "COLOUR");
    int[] both = {};
    foreach (var n in finds)
        both += n;
    foreach (var n in colours)
        both += n;
    foreach (var file in new string[] {"desktop/zz.vala", "settings/zz.vala", "settings/pages/zz.vala", "viewer/zz.vala", "browser/zz.vala", "tools/zz.vala"}) {
        var want = file.has_prefix ("tools/") ? colours : both;
        var got = flagged (sizes.out_text, file);
        string[] missed = {}, wrong = {};
        foreach (var n in want)
            if (!(n in got))
                missed += n.to_string ();
        foreach (var n in got)
            if (!(n in want))
                wrong += n.to_string ();
        check (@"rice check finds the sizes typed into $file (Vala), and no comment, named value or own size",
               missed.length == 0 && wrong.length == 0 && finds.length == 18 && colours.length == 2,
               "missed lines %s; wrong lines %s".printf (string.joinv (" ", missed), string.joinv (" ", wrong)));
    }
    var css_want = marked (PLANTED_CSS.replace (" */", ""), "FIND");
    check ("rice check finds the sizes typed into the kit's CSS, and no line, mark, template value, comment or own size",
           css_want.length == 3 && numbers (flagged (sizes.out_text, "desktop/kit.css.tmpl")) == numbers (css_want),
           numbers (flagged (sizes.out_text, "desktop/kit.css.tmpl")));
    check ("rice check says what to use instead",
           "  desktop/zz.vala:4: Box (Gtk.Orientation.VERTICAL, 8) (use a value from rice.toml, DESIGN.md)\n" in sizes.out_text
           && "  desktop/zz.vala:24: 12px (use a value from rice.toml, DESIGN.md)\n" in sizes.out_text
           && "  desktop/kit.css.tmpl:1: 3px (use a value from rice.toml, DESIGN.md)\n" in sizes.out_text, sizes.out_text);
    foreach (var file in new string[] {"desktop/zz.vala", "settings/zz.vala", "settings/pages/zz.vala", "viewer/zz.vala", "browser/zz.vala", "tools/zz.vala",
                                       "desktop/kit.css.tmpl"})
        FileUtils.unlink (Path.build_filename (root, file));

    // what isn't checked: themes/, web/, distro/, node_modules/, rice itself, the palettes,
    // a generated file; a template only outside {{ … }}
    foreach (var file in new string[] {"web/x.css", "distro/x.css", "node_modules/x.css", "zz/node_modules/x.css", "rice.vala",
                                       "tools/make-themes.vala", "zz/drawn.conf"})
        save (Path.build_filename (root, file), "a = %s\n".printf (colour));
    save (root + "/zz/drawn.conf.tmpl", "a = {{ c.accent }}\nb = %s {{ '%s' }}\n".printf (colour, "#" + "123456"));
    save (root + "/zz/a.png", "%s\n".printf (colour));
    var skipped = said (() => { exit_status = Rice.cmd_check (); });
    check ("rice check skips web/, distro/, node_modules/, rice itself, the palettes, drawn files and other kinds",
           skipped.out_text == "  zz/drawn.conf.tmpl:2: %s\n  1 problem\n".printf (colour) && exit_status == 1, skipped.out_text);
    FileUtils.unlink (root + "/zz/drawn.conf.tmpl");   // and what it drew: else a file typed by hand
    FileUtils.unlink (root + "/zz/drawn.conf");
    // a file with a NUL in it is read on past the NUL, as Python reads it; one that isn't
    // UTF-8 is skipped
    var with_nul = new StringBuilder ();
    with_nul.append_c ('\0');
    with_nul.append_c ('\x01');
    with_nul.append (colour + "\n");
    var latin1 = new StringBuilder ();
    latin1.append_c ((char) 0xe9);
    latin1.append (" " + colour + "\n");
    try {
        FileUtils.set_data (root + "/zz/bin", with_nul.data);
        FileUtils.set_data (root + "/zz/latin1.txt", latin1.data);
    } catch (FileError e) {
        check ("the NUL file is written", false, e.message);
    }
    var nuls = said (() => { exit_status = Rice.cmd_check (); });
    check ("rice check reads past a NUL, and skips a file that isn't UTF-8",
           nuls.out_text == "  zz/bin:1: %s\n  1 problem\n".printf (colour) && exit_status == 1,
           "%s(%d bytes)".printf (nuls.out_text, text_of (root + "/zz/bin").length));
    FileUtils.unlink (root + "/zz/bin");
    FileUtils.unlink (root + "/zz/latin1.txt");

    // lines counted past empty ones, however they end
    save (root + "/zz/lines.conf", "a\n\n\n%s\n".printf (colour));
    save (root + "/zz/windows.conf", "a\r\n\r\n%s\r\n".printf (colour));
    var counted = said (() => { exit_status = Rice.cmd_check (); });
    check ("rice check counts empty lines, and lines that end as Windows ends them",
           numbers (flagged (counted.out_text, "zz/lines.conf")) == "4" && numbers (flagged (counted.out_text, "zz/windows.conf")) == "3",
           counted.out_text);
    FileUtils.unlink (root + "/zz/lines.conf");
    FileUtils.unlink (root + "/zz/windows.conf");

    // what a template may not ask for: said, and nothing drawn
    string[] asked = {
        "{{ glyph('110000') }}", "chr() arg not in range(0x110000)",
        "{{ glyph('-1') }}", "chr() arg not in range(0x110000)",
        "{{ c.accent.mix('#" + "000000', 0.5, 1) }}", "mix() takes at most 2 arguments (3 given)",
    };
    for (var i = 0; i < asked.length; i += 2) {
        save (root + "/zz/asked.conf.tmpl", asked[i] + "\n");
        var r = said (() => Rice.cmd_apply ());
        check ("rice apply stops at " + asked[i], r.error is Rice.Exit && asked[i + 1] in message_of (r)
               && !FileUtils.test (root + "/zz/asked.conf", FileTest.EXISTS), message_of (r));
    }
    FileUtils.unlink (root + "/zz/asked.conf.tmpl");

    // every theme whole; rice.toml's shortcuts
    save (root + "/themes/zz.toml", "[colors]\naccent = \"%s\"\n".printf (colour));
    var lead = text_of (root + "/rice.toml");
    save (root + "/rice.toml", lead.replace ("[shortcuts.kitty]\n", "[shortcuts.kitty]\nno_such = \"Ctrl + Q\"\n"));
    var whole = said (() => { exit_status = Rice.cmd_check (); });
    check ("rice check finds a theme missing colours", Regex.match_simple ("\n  themes/zz\\.toml is missing: [a-z_, 0-9]+\n",
           "\n" + whole.out_text), whole.out_text);
    check ("rice check finds a shortcut hyppuccin hasn't", "\n  rice.toml [shortcuts.kitty] no_such: hyppuccin has no shortcut by this name\n"
           in "\n" + whole.out_text, whole.out_text);
    save (root + "/themes/zz.toml", "[colors]\naccent = \"nope\"\n");
    var bad = said (() => { exit_status = Rice.cmd_check (); });
    check ("rice check stops at a theme colour that isn't #rrggbb, and says so",
           bad.error is Rice.Exit && message_of (bad) == "rice: zz.toml: accent = 'nope' isn't a #rrggbb colour. Fix it in themes/zz.toml, then try again.",
           message_of (bad));
    save (root + "/themes/zz.toml", "colors = 5\n");
    bad = said (() => { exit_status = Rice.cmd_check (); });
    check ("rice check stops at a theme whose colors isn't a section, and says so",
           bad.error != null && bad.error is Rice.Exit && message_of (bad) == "rice: zz.toml: colors = 5 isn't a [colors] section. Fix it in themes/zz.toml, then try again.",
           message_of (bad));
    save (root + "/themes/zz.toml", "[colors]\naccent = nope\n");
    bad = said (() => { exit_status = Rice.cmd_check (); });
    check ("rice check stops at a theme that doesn't read: the file, the line, what's wrong, what to do",
           bad.error != null && bad.error is Rice.Exit && message_of (bad) == "rice: themes/zz.toml, line 2: a value TOML can't read (text needs quotes). "
           + "Fix it, then run rice check again.", message_of (bad));
    FileUtils.unlink (root + "/themes/zz.toml");

    // rice.toml: one that doesn't read, a value of the wrong kind, none at all
    save (root + "/rice.toml", lead.replace ("\nsize = 13 ", "\nsize = big "));
    var at = lead.substring (0, lead.index_of ("\nsize = 13 ") + 1).split ("\n").length;
    bad = said (() => { exit_status = Rice.cmd_check (); });
    check ("rice check stops at a rice.toml that doesn't read: the line, what's wrong, what to do",
           bad.error != null && bad.error is Rice.Exit && message_of (bad) == "rice: rice.toml, line %d: a value TOML can't read (text needs quotes). ".printf (at)
           + "Fix it, then run rice check again.", message_of (bad));
    save (root + "/rice.toml", lead.replace ("\nsize = 13 ", "\nsize = \"big\" "));
    bad = said (() => Rice.cmd_apply ());
    check ("rice apply stops at a rice.toml value of the wrong kind, saying which, before drawing anything",
           bad.error != null && bad.error is Rice.Exit && bad.out_text == ""
           && message_of (bad) == "rice: rice.toml: font.size = \"big\" isn't a number. Fix it, then run rice apply again.",
           message_of (bad) + bad.out_text);
    FileUtils.unlink (root + "/rice.toml");
    bad = said (() => { exit_status = Rice.cmd_check (); });
    check ("rice check without rice.toml says so, and to put it back",
           bad.error != null && bad.error is Rice.Exit && message_of (bad) == "rice: couldn't read rice.toml (no such file or directory). "
           + "Put it back, then run rice check again.", message_of (bad));
    save (root + "/rice.toml", lead);
}

int exit_status;

// ── rice set ──

void rice_set (string tree) {
    var words = Rice.split_words ("  schema key ", 2);
    check ("words between white space: what's left at the end is no word", string.joinv ("|", words) == "schema|key"
           && string.joinv ("|", Rice.split_words ("a  b c  d ", 2)) == "a|b|c  d ", string.joinv ("|", words));
    var root = new_root (tree, "set");
    var lead = root + "/rice.toml";
    var before = line_of (lead, "size = 13");
    var r = said (() => Rice.cmd_set ({"font.size", "14"}));
    var after = line_of (lead, "size = 14");
    check ("rice set font.size 14: a number, its comment where it was", r.error == null && before != "" && after != ""
           && after.index_of ("#") == before.index_of ("#") && after.substring (after.index_of ("#")) == before.substring (before.index_of ("#")),
           after + message_of (r));
    r = said (() => Rice.cmd_set ({"shape.border_opacity", "1"}));
    check ("rice set: a whole number where a number was is a float (1.0)", line_of (lead, "border_opacity = ").has_prefix ("border_opacity = 1.0"),
           line_of (lead, "border_opacity"));
    r = said (() => Rice.cmd_set ({"weather.city", "14"}));
    check ("rice set: text stays text (city = \"14\")", line_of (lead, "city").has_prefix ("city") && "\"14\"" in line_of (lead, "city"),
           line_of (lead, "city"));
    string[] cases = {
        "font.size", "abc", "rice: 'abc' isn't a whole number, as the value it replaces (14) is. Give a whole number instead.",
        "bar.clock_24h", "maybe", "rice: 'maybe' isn't true or false, as the value it replaces (true) is. Give true or false instead.",
        "shape.border_opacity", "x", "rice: 'x' isn't a number, as the value it replaces (1.0) is. Give a number instead.",
        "input.layouts", "us", "rice: 'us' isn't a list, as the value it replaces ([\"us\"]) is. Give a list instead.",
        "font.size", "1979-05-27", "rice: '1979-05-27' isn't a whole number, as the value it replaces (14) is. Give a whole number instead.",
        "nope.key", "1", "rice: not saved: [nope] not in rice.toml. Check the section's name in rice.toml, then try again.",
        "font.size.x", "1", "rice: not saved: [font.size] in rice.toml is a value, not a section. Check the section's name, then try again.",
        "input.touchpad", "1", "rice: '1' isn't a value, as the value it replaces ({\"natural_scroll\": false, \"tap_to_click\": true, \"disable_while_typing\": true, \"scroll_factor\": 1.0}) is. Give a value instead.",
    };
    for (var i = 0; i < cases.length; i += 3) {
        var text = text_of (lead);
        var a = cases[i], b = cases[i + 1];
        r = said (() => Rice.cmd_set ({a, b}));
        check (@"rice set $a $b says why, and saves nothing", r.error is Rice.Exit && message_of (r) == cases[i + 2]
               && text_of (lead) == text, message_of (r));
    }
    var unchanged = text_of (lead);
    r = said (() => Rice.cmd_set ({"weather.city", "a\x7f" + "b"}));
    check ("rice set: a character TOML doesn't take is written as its number", r.error == null
           && Regex.match_simple ("\ncity *= \"a\\\\u007fb\"", text_of (lead)), message_of (r));
    save (lead, unchanged);
    string[] news = {
        "font.n1", "5", "n1 = 5",
        "font.n2", "hello world", "n2 = \"hello world\"",
        "font.n3", "true", "n3 = true",
        "font.n4", "[1, 2]", "n4 = [1, 2]",
        "font.n5", "1979-05-27T07:32:00Z", "n5 = \"1979-05-27 07:32:00+00:00\"",
        "font.n6", "07:32:00.5", "n6 = \"07:32:00.500000\"",
        "font.n7", "\"quoted\"", "n7 = \"quoted\"",
    };
    for (var i = 0; i < news.length; i += 3) {
        var a = news[i], b = news[i + 1];
        r = said (() => Rice.cmd_set ({a, b}));
        check (@"rice set $a $b (a new key): $(news[i + 2])", r.error == null && line_of (lead, news[i + 2].split (" ")[0] + " ") == news[i + 2],
               line_of (lead, news[i + 2].split (" ")[0] + " ") + message_of (r));
    }
    // a deleted key keeps its default's type
    save (lead, text_of (lead).replace (line_of (lead, "size = 14") + "\n", ""));
    r = said (() => Rice.cmd_set ({"font.size", "x"}));
    check ("rice set: a key rice.toml lacks keeps its default's type", message_of (r) ==
           "rice: 'x' isn't a whole number, as the value it replaces (13) is. Give a whole number instead.", message_of (r));
    var untouched = text_of (lead);
    r = said (() => Rice.cmd_set ({"font.", "x"}));
    check ("rice set font. x: no key is a mistake in the arguments, and nothing is saved", r.error is Rice.Exit.USAGE
           && text_of (lead) == untouched, message_of (r));
    r = said (() => Rice.cmd_set ({"wallpaper.path", "~/caf\xe9.png"}));
    check ("rice set: a value that isn't UTF-8 is refused, and rice.toml stays", "isn't UTF-8 text" in r.out_text + r.err_text + message_of (r)
           && text_of (lead) == untouched, r.out_text + r.err_text + message_of (r));
    // a section deleted by hand is at hyppuccin's defaults, and setting one of its keys adds it again
    save (lead, "theme = \"panda\"   # mine\n");
    r = said (() => Rice.cmd_set ({"wallpaper.path", "~/a.png"}));
    check ("rice set: a section of hyppuccin's that was deleted is added again", r.error == null
           && text_of (lead) == "theme = \"panda\"   # mine\n\n[wallpaper]\n\"path\" = \"~/a.png\"\n", text_of (lead) + message_of (r));
    save (lead, "[input.touchpad]\ntap_to_click = false\n");
    r = said (() => Rice.cmd_set ({"input.repeat_rate", "30"}));
    check ("rice set: …also when a section inside it is still there", r.error == null
           && text_of (lead) == "[input.touchpad]\ntap_to_click = false\n\n[input]\n\"repeat_rate\" = 30\n", text_of (lead) + message_of (r));
    save (lead, "font = { size = 13 }\n");
    r = said (() => Rice.cmd_set ({"font.size", "14"}));
    check ("rice set: a section written on one line is left as it is, and said", text_of (lead) == "font = { size = 13 }\n"
           && message_of (r).has_prefix ("rice: not saved: [font] not in rice.toml."), message_of (r));
    save (lead, before + "\n");
    r = said (() => Rice.cmd_set ({".font", "x"}));
    check ("rice set .font x: no section is no section", message_of (r) ==
           "rice: not saved: [] not in rice.toml. Check the section's name in rice.toml, then try again.", message_of (r));
}

// ── Edits of rice.toml that keep what's yours (tools/leadfile.vala) ──

delegate void Edit (string path) throws GLib.Error;

/* rice.toml as given, after an edit; or why it wasn't made */
string edited (string text, Edit edit) {
    var path = tmp + "/edits/rice.toml";
    save (path, text);
    try {
        edit (path);
    } catch (GLib.Error e) {
        return "(%s)".printf (e.message);
    }
    return text_of (path);
}

void edit_case (string name, string text, Edit edit, string want) {
    var got = edited (text, edit);
    check ("rice.toml's edits: " + name, got == want, got);
}

/* A hard link: a second name for the file at path. */
void second_name (string path, string name) {
    Posix.link (path, name);
}

Json.Node number (double v) {
    var n = new Json.Node (Json.NodeType.VALUE);
    n.set_double (v);
    return n;
}

void edits () {
    var y = new Json.Object ();
    y.set_int_member ("y", 2);
    var five = new Json.Node (Json.NodeType.VALUE);
    five.set_int (5);
    edit_case ("a section's keys replaced after a last comment without its newline", "[a]\nx = 1\n# note",
               (p) => Leadfile.set_section (p, "a", y), "[a]\n# note\n\"y\" = 2\n");
    edit_case ("a section's keys replaced in a file that ends at its header", "[a]",
               (p) => Leadfile.set_section (p, "a", y), "[a]\n\"y\" = 2\n");
    edit_case ("a section's keys replaced, a list over several lines among them",
               "[a]\n# one\nx = [\n  [1],\n  [2]\n]\n# two\nw = 3\n\n[b]\nz = 1\n",
               (p) => Leadfile.set_section (p, "a", y), "[a]\n# one\n# two\n\"y\" = 2\n\n[b]\nz = 1\n");
    edit_case ("a section taken out, a list over several lines in it", "[a]\nx = [\n  [1],\n  [2]\n]\nw = 3\n\n[b]\nz = 1\n",
               (p) => Leadfile.drop_section (p, "a"), "[b]\nz = 1\n");
    edit_case ("a key named with an emoji", "[a]\n", (p) => {
        var mouse = new Json.Object ();
        mouse.set_boolean_member ("Mouse 😀", true);
        Leadfile.set_section (p, "a", mouse);
    }, "[a]\n\"Mouse 😀\" = true\n");
    // an array table of your own isn't part of the section above it
    var own = "[a]\ny = 1\n\n[[mine]]\nx = 1\n";
    edit_case ("a key goes in its section, not in your [[table]] below it", own, (p) => Leadfile.set_key (p, "a", "x", five),
               "[a]\ny = 1\nx = 5\n\n[[mine]]\nx = 1\n");
    edit_case ("a section's keys replaced, your [[table]] below it kept", own, (p) => Leadfile.set_section (p, "a", y),
               "[a]\n\"y\" = 2\n\n[[mine]]\nx = 1\n");
    edit_case ("a section taken out, your [[table]] below it kept", own, (p) => Leadfile.drop_section (p, "a"),
               "[[mine]]\nx = 1\n");
    // text over several lines is never taken for a key or a header
    edit_case ("a key after text with an escaped quote", "a = \"\"\"x \\\"\"\" y\nb = 9\n\"\"\"\nb = 1\n",
               (p) => Leadfile.set_key (p, null, "b", five), "a = \"\"\"x \\\"\"\" y\nb = 9\n\"\"\"\nb = 5\n");
    edit_case ("a key after text that ends in a quote", "a = '''x''''\nb = 1\n",
               (p) => Leadfile.set_key (p, null, "b", five), "a = '''x''''\nb = 5\n");
    edit_case ("a key under its header, not under the same words in a text", "s = '''\n[a]\n'''\n[a]\n",
               (p) => Leadfile.set_key (p, "a", "x", five), "s = '''\n[a]\n'''\n[a]\nx = 5\n");

    // a language that writes 0,85 (Settings takes the desktop's): TOML's point stays a point
    save (tmp + "/locale/comma.src", "comment_char %\nescape_char /\nLC_NUMERIC\ndecimal_point \",\"\nthousands_sep \"\"\n"
          + "grouping -1\nEND LC_NUMERIC\n");
    Common.cmd_out ({"localedef", "-c", "-i", tmp + "/locale/comma.src", "-f", "UTF-8", tmp + "/locale/rice_XX.UTF-8"}, 30);
    Environment.set_variable ("LOCPATH", tmp + "/locale", true);
    var taken = Intl.setlocale (LocaleCategory.NUMERIC, "rice_XX.UTF-8") != null && "%.1f".printf (1.5) == "1,5";
    var part = edited ("[a]\nx = 1.0   # c\n", (p) => Leadfile.set_key (p, "a", "x", number (0.85)));
    var whole = edited ("[a]\nx = 1.5\n", (p) => Leadfile.set_key (p, "a", "x", number (2)));
    Intl.setlocale (LocaleCategory.NUMERIC, "C");
    Environment.unset_variable ("LOCPATH");
    check ("rice.toml's edits: a number keeps its point where the language writes a comma", taken
           && part == "[a]\nx = 0.85  # c\n" && whole == "[a]\nx = 2.0\n", @"$taken $part $whole");

    // a file kept elsewhere and linked here (dotfiles) stays a link, and the real one is written
    var real = tmp + "/dotfiles/settings.ini", link = tmp + "/edits/settings.ini";
    save (real, "old\n", 0640);
    FileUtils.symlink ("../dotfiles/settings.ini", link);
    var why = "";
    try {
        Leadfile.write_atomic (link, "new\n");
    } catch (GLib.Error e) {
        why = e.message;
    }
    Posix.Stat st;
    Posix.stat (real, out st);
    check ("write_atomic: a link stays a link, and the file it names is written", FileUtils.test (link, FileTest.IS_SYMLINK)
           && text_of (real) == "new\n" && (st.st_mode & 0777) == 0640, text_of (real) + why);

    // a second name for the same file (a hard link), and a name as long as a name can be
    var twin = tmp + "/dotfiles/twin.ini", long = tmp + "/dotfiles/" + string.nfill (255, 'n');
    second_name (real, twin);
    why = "";
    try {
        Leadfile.write_atomic (twin, "newer, and longer\n");
        Leadfile.write_atomic (real, "short\n");
        Leadfile.write_atomic (long, "long\n");
    } catch (GLib.Error e) {
        why = e.message;
    }
    var left = 0;
    try {
        var d = Dir.open (tmp + "/dotfiles");
        while (d.read_name () != null)
            left++;
    } catch (FileError e) {
    }
    check ("write_atomic: a hard link stays one, and nothing is left beside it", text_of (real) == "short\n" && text_of (twin) == "short\n"
           && text_of (long) == "long\n" && left == 3, text_of (real) + text_of (twin) + @"$left " + why);
}

// ── rice apply, when something is in its way ──

void apply (string tree) {
    var root = new_root (tree, "apply");
    if (!stood_in ())
        return;
    var home = Environment.get_home_dir ();
    var ini = home + "/.config/gtk-3.0/settings.ini";
    save (ini, INI);
    save (root + "/kitty/theme.conf.tmpl", "{{ c.accent }}\n");
    calls ();
    // a drawn file that isn't text any more (a crash, a full disk)
    save (root + "/kitty/theme.conf", "\xff\n");
    check ("rice apply draws a file again that isn't text any more", applied (root) == 0
           && text_of (root + "/kitty/theme.conf").has_prefix ("#"), text_of (root + "/kitty/theme.conf").make_valid ());

    // a template with a mistake: nothing is drawn, so the next apply reloads it all
    save (root + "/kitty/theme.conf", "old\n");
    save (root + "/tmux/zz.conf.tmpl", "{{ nope }}\n");
    var r = said (() => Rice.cmd_apply ());
    check ("rice apply: a template with a mistake leaves every file as it was", r.error is Rice.Exit
           && text_of (root + "/kitty/theme.conf") == "old\n", message_of (r) + text_of (root + "/kitty/theme.conf"));
    FileUtils.unlink (root + "/tmux/zz.conf.tmpl");

    // a settings.ini that can't be read as text: said, and what's drawn is reloaded all the same
    save (ini, "gtk-font-name=\xff\n");
    calls ();
    r = said (() => Rice.cmd_apply ());
    check ("rice apply reloads what it drew when an app's own settings stop it, and says what did",
           "pkill -SIGUSR1 -x kitty\n" in calls () && r.error != null
           && message_of (r) == "~/.config/gtk-3.0/settings.ini isn't UTF-8 text. Save it as UTF-8, then run rice apply again.",
           r.out_text + message_of (r));
    save (ini, INI);

    // an apply that stops between drawing and reloading: the next one finds nothing to draw
    save (root + "/kitty/theme.conf.tmpl", "{{ c.accent }}  # again\n");
    save (root + "/zz.conf.tmpl", "z\n");
    DirUtils.create (root + "/zz.conf", 0755);   // it can't be written: a folder is there
    calls ();
    r = said (() => Rice.cmd_apply ());
    var stopped = r.error != null && !("kitty" in calls ()) && "# again" in text_of (root + "/kitty/theme.conf");
    DirUtils.remove (root + "/zz.conf");
    FileUtils.unlink (root + "/zz.conf.tmpl");
    var then = said (() => Rice.cmd_apply ());
    check ("rice apply: what the last one drew before it stopped is reloaded by the next, which says so", stopped
           && "pkill -SIGUSR1 -x kitty\n" in calls () && then.error == null && "Reloaded: kitty\n" in then.out_text
           && "The last apply didn't finish. This one goes on with what it left\n" in then.out_text,
           message_of (r) + then.out_text + message_of (then));
    then = said (() => Rice.cmd_apply ());
    check ("rice apply: …and only once", "Everything is up to date" in then.out_text && !("pkill" in calls ()), then.out_text);

    save (root + "/kitty/theme.conf.tmpl", "{{ c.accent }}\n");
    said (() => Rice.cmd_apply ());

    // a splash that can't be drawn (a full disk) is drawn by the next apply
    var draws = text_of (root + "/bin/plymouth-build");
    save (root + "/plymouth/zz.conf.tmpl", "{{ c.accent }}\n");
    save (root + "/bin/plymouth-build", "#!/bin/sh\necho 'no room' >&2\nexit 1\n", 0755);
    r = said (() => Rice.cmd_apply ());
    calls ();
    save (root + "/kitty/theme.conf.tmpl", "{{ c.accent }}  # with it\n");
    said (() => Rice.cmd_apply ());
    var with_it = calls ();
    then = said (() => Rice.cmd_apply ());
    check ("rice apply: while the splash can't be drawn, only the splash is tried again", "kitty" in with_it && !("kitty" in calls ())
           && "The boot splash wasn't redrawn last time. This apply tries again\n" in then.out_text
           && !("didn't finish" in then.out_text), with_it + then.out_text);
    save (root + "/kitty/theme.conf.tmpl", "{{ c.accent }}\n");
    save (root + "/bin/plymouth-build", "#!/bin/sh\nexit 0\n", 0755);
    then = said (() => Rice.cmd_apply ());
    check ("rice apply: a boot splash that couldn't be drawn is said, and drawn by the next one", r.error is Rice.Exit.STATUS
           && "Redrew the boot splash" in then.out_text && then.error == null, message_of (r) + r.out_text + then.out_text);
    if (draws != "")
        save (root + "/bin/plymouth-build", draws, 0755);
    FileUtils.unlink (root + "/plymouth/zz.conf.tmpl");

    // a wallpaper whose name ffmpeg would read as a series
    save (home + "/w/50%d.png", "png");
    save (fake + "/monitors.json", "[{\"name\": \"DP-1\", \"width\": 320, \"height\": 200}]");
    save (bin + "/ffprobe", "#!/bin/sh\necho 640,400\n", 0755);
    save (bin + "/ffmpeg", "#!/bin/sh\nfor a; do last=$a; done\ncase $last in *%*) exit 1;; esac\necho png > \"$last\"\n", 0755);
    var screen = "";
    r = said (() => { screen = Rice.screen_wallpaper ("~/w/50%d.png"); });
    check ("the wallpaper: one with a % in its name is scaled too", "/rice/wallpaper/50%d-" in screen, screen + message_of (r));
    var copies = Path.get_dirname (screen);
    save (copies + "/50%d-00000000-160x100.png", "an old size");
    FileUtils.unlink (screen);   // so it's made again
    r = said (() => { screen = Rice.screen_wallpaper ("~/w/50%d.png"); });
    Rice.remove_old_copies ();
    check ("the wallpaper: a new copy takes the ones for other screen sizes away",
           text_of (screen) != "" && text_of (copies + "/50%d-00000000-160x100.png") == "", screen + message_of (r));
    // another picture put in its place, an older one: a new copy, under a new name, and the old copy goes
    var first = screen;
    Rice.quietly ({"touch", "-d", "2020-01-01", home + "/w/50%d.png"}, 5);
    r = said (() => { screen = Rice.screen_wallpaper ("~/w/50%d.png"); });
    check ("the wallpaper: the old copy stays until what names it is drawn again", FileUtils.test (first, FileTest.EXISTS));
    Rice.remove_old_copies ();
    check ("the wallpaper: another picture in its place, an older one too, gets a copy of its own", screen != first
           && text_of (screen) != "" && !FileUtils.test (first, FileTest.EXISTS), screen + message_of (r));
    check ("a command that never ends is stopped, and counts as failed", Rice.quietly ({"sleep", "20"}, 1) == -1);
    FileUtils.unlink (fake + "/monitors.json");

    // rice theme NAME: in rice.toml, the line's comment kept, then drawn
    var lead = root + "/rice.toml";
    save (lead, "theme = \"catppuccin-mocha\"   # mine\n");
    var kept = "^theme = \"panda\" +# mine\n$";
    Rice.Color? panda = null;
    r = said (() => {
        panda = (Rice.Color) Rice.load_theme (new Template.Str ("panda"))["accent"];
        Rice.cmd_theme ({"panda"});
    });
    check ("rice theme NAME: rice.toml names it, and it's drawn and reloaded", r.error == null && panda != null
           && Regex.match_simple (kept, text_of (lead)) && text_of (root + "/kitty/theme.conf") == panda.v + "\n"
           && r.out_text.has_prefix ("Set the theme to panda\n") && "Reloaded: kitty\n" in r.out_text,
           text_of (lead) + text_of (root + "/kitty/theme.conf") + r.out_text + message_of (r));
    save (root + "/themes/zz.toml", "[colors]\naccent = \"%s\"\n".printf (panda != null ? panda.v : ""));
    r = said (() => Rice.cmd_theme ({"zz"}));
    check ("rice theme NAME: a theme without every colour is refused, and yours stays", r.error is Rice.Exit
           && message_of (r).has_prefix ("rice: zz is missing colours: accent_bg, ")
           && Regex.match_simple (kept, text_of (lead))
           && text_of (root + "/kitty/theme.conf") == (panda != null ? panda.v : "") + "\n", message_of (r) + text_of (lead));
    var dim = "";
    foreach (var l in text_of (root + "/themes/panda.toml").split ("\n"))
        if (!l.has_prefix ("variant"))
            dim += l.replace ("[colors]", "variant = \"dim\"\n[colors]") + "\n";
    save (root + "/themes/zz.toml", dim);
    r = said (() => Rice.cmd_theme ({"zz"}));
    check ("rice theme NAME: one whose variant isn't dark or light is refused before it's saved", "variant = 'dim'" in message_of (r)
           && Regex.match_simple (kept, text_of (lead)), message_of (r) + text_of (lead));
    save (root + "/themes/zz.toml", "[colors]\naccent = \"oops\"\n");
    save (lead, "theme = \"zz\"   # mine\n");
    r = said (() => Rice.cmd_theme ({"panda"}));
    check ("rice theme NAME: a broken theme can be left", r.error == null && Regex.match_simple (kept, text_of (lead)),
           message_of (r) + text_of (lead));
    FileUtils.unlink (root + "/themes/zz.toml");

    r = said (() => Rice.cmd_theme ({"nope\xc3"}));
    check ("rice theme: a name that stops in the middle of a letter is said as it was given",
           message_of (r).has_prefix ("rice: there's no theme 'nope\xef\xbf\xbd'."), message_of (r));
}

/* bin/rice apply on root, in a process of its own: its exit status (a crash isn't 0) */
int applied (string root) {
    var pid = Posix.fork ();
    if (pid == 0) {
        var quiet = Posix.open ("/dev/null", Posix.O_WRONLY);
        Posix.dup2 (quiet, 1);   // its stderr goes to the log: ./test looks for GLib's words there
        try {
            Rice.cmd_apply ();
        } catch (GLib.Error e) {
            Posix._exit (1);
        }
        Posix._exit (0);
    }
    int status;
    Posix.waitpid (pid, out status, 0);
    return Process.if_exited (status) ? Process.exit_status (status) : -1;
}

// ── a theme an update took out ──

void theme_back (string tree) {
    var root = new_root (tree, "theme-back");
    var state = Path.build_filename (Common.STATE_DIR (), "rice");
    var text = text_of (root + "/themes/cobalt2.toml");
    FileUtils.unlink (root + "/themes/cobalt2.toml");
    var r = said (() => Rice.load_theme (new Template.Str ("cobalt2")));
    check ("a theme that isn't there, and never was here, is said", message_of (r).has_prefix ("rice: there's no theme 'cobalt2'."), message_of (r));
    save (state + "/update-20260101-000000/yours/themes/cobalt2.toml", "an older one\n");
    save (state + "/update-20260102-000000/yours/themes/cobalt2.toml", text);
    save (state + "/update-20260103-000000/yours/rice.toml", "");
    r = said (() => Rice.load_theme (new Template.Str ("cobalt2")));
    check ("a theme an update took out comes back when it's asked for, from the newest copy", r.error == null
           && text_of (root + "/themes/cobalt2.toml") == text && "Brought back themes/cobalt2.toml" in r.out_text, r.out_text + message_of (r));
    r = said (() => Rice.load_theme (new Template.Str ("cobalt2")));
    check ("…once: it's yours then", r.error == null && r.out_text == "", r.out_text);
    FileUtils.unlink (root + "/themes/cobalt2.toml");
    var lead = text_of (root + "/rice.toml");
    save (root + "/rice.toml", lead.replace ("\ntheme       = \"\"", "\ntheme       = \"cobalt2\""));
    r = said (() => Rice.context ());
    check ("…and so does Neovim's own theme", r.error == null && FileUtils.test (root + "/themes/cobalt2.toml", FileTest.EXISTS),
           r.out_text + message_of (r));
    r = said (() => Rice.load_theme (new Template.Str ("../themes/cobalt3")));
    check ("a name with a folder in it brings nothing back", r.error != null && !("Brought" in r.out_text), r.out_text);
    foreach (var d in new string[] {"1", "2", "3"})
        Common.cmd_out ({"rm", "-rf", "--", state + "/update-2026010" + d + "-000000"});
}

// ── rice plymouth ──

/* A boot loader's name, as it tells UEFI: four bytes of flags, then UTF-16. */
void loader_says (string path, string name) {
    uint8[] data = {6, 0, 0, 0};
    foreach (var c in name.data) {
        data += c;
        data += 0;
    }
    data += 0;
    data += 0;
    DirUtils.create_with_parents (Path.get_dirname (path), 0755);
    try {
        FileUtils.set_data (path, data);
    } catch (FileError e) {
        check ("the checks' boot loader is written", false, e.message);
    }
}

void plymouth (string tree) {
    var root = new_root (tree, "a folder's splash");
    var r = said (() => Rice.plymouth_hint ());
    string[] argv = {};
    foreach (var l in r.out_text.split ("\n")) {
        if (l.has_prefix ("  sudo install -m644 ")) {
            try {
                Shell.parse_argv (l.strip (), out argv);
            } catch (ShellError e) {
                argv = {e.message};
            }
        }
    }
    check ("rice plymouth: its commands hold for a folder with a space or a quote in its name", argv.length == 7
           && argv[3] == root + "/plymouth/rice/rice.plymouth" && argv[5] == root + "/plymouth/rice/*.png", r.out_text + message_of (r));
    // whose kernel options: the boot loader's that started the computer
    var fake = tmp + "/boots";
    var says = fake + "/sys/firmware/efi/efivars/LoaderInfo-4a67b082-0a4c-41cf-b6c7-440b29bb8c4f";
    var entries = "sudo find /boot/loader/entries -name '*.conf' -exec sed -i '/^options/{/ splash/!s/ quiet/ quiet splash/}' '{}' +\n";
    var grub = "/etc/default/grub\n  sudo grub-mkconfig -o /boot/grub/grub.cfg\n";
    Rice.system_root = fake;
    save (fake + "/proc/cmdline", "root=UUID=1 rw quiet nosplash\n");
    loader_says (says, "systemd-boot 263-1-arch");
    save (fake + "/etc/default/grub", "GRUB_CMDLINE_LINUX_DEFAULT=\"loglevel=3 quiet\"\n");   // left from another day
    r = said (() => Rice.plymouth_hint ());
    check ("rice plymouth: with systemd-boot, its entries are found as root, who alone may read /boot", entries in r.out_text
           && !("grub" in r.out_text), r.out_text);
    loader_says (says, "GRUB 2:2.14-1");
    r = said (() => Rice.plymouth_hint ());
    check ("rice plymouth: with GRUB it's GRUB's file and its menu, and no systemd-boot entries", grub in r.out_text
           && !("loader/entries" in r.out_text), r.out_text);
    FileUtils.unlink (says);
    check ("…and so on BIOS, where no boot loader says its name", Rice.kernel_line ().has_suffix (grub), Rice.kernel_line ());
    foreach (var l in Rice.kernel_line ().split ("\n")) {
        if (!l.has_prefix ("  sudo sed "))
            continue;
        string[] sed = {};
        try {
            Shell.parse_argv (l.strip (), out sed);
            sed[sed.length - 1] = fake + "/etc/default/grub";
            string[] cmd = {};
            for (var i = 1; i < sed.length; i++)
                cmd += sed[i];
            Process.spawn_sync (null, cmd, null, SpawnFlags.SEARCH_PATH, null, null, null, null);
            Process.spawn_sync (null, cmd, null, SpawnFlags.SEARCH_PATH, null, null, null, null);
        } catch (GLib.Error e) {
            check ("rice plymouth: its GRUB command runs", false, e.message);
        }
    }
    check ("…and its command adds splash to GRUB's line, once", text_of (fake + "/etc/default/grub")
           == "GRUB_CMDLINE_LINUX_DEFAULT=\"loglevel=3 quiet splash\"\n", text_of (fake + "/etc/default/grub"));
    FileUtils.unlink (fake + "/etc/default/grub");
    check ("rice plymouth: another boot loader gets no command that isn't its own", !("sudo" in Rice.kernel_line ())
           && "add `splash`" in Rice.kernel_line (), Rice.kernel_line ());
    save (fake + "/proc/cmdline", "root=UUID=1 rw quiet splash\n");
    check ("rice plymouth: a computer that starts with splash is told nothing about it", Rice.kernel_line () == "", Rice.kernel_line ());
    Rice.system_root = null;
    new_root (tree, "plain");
    r = said (() => Rice.plymouth_hint ());
    check ("rice plymouth: a plain folder needs no quotes", @" $tmp/plain/plymouth/rice/*.png " in r.out_text, r.out_text);
}

// ── rice's command line ──

void command_line () {
    var root = Environment.get_variable ("HYPPUCCIN_ROOT");
    var lead = text_of (root + "/rice.toml");
    calls ();
    string[] helps = {"", "help", "-h", "--help", "apply --help", "theme --help", "theme NAME -h", "set --help",
                      "wallpaper --help", "wall -h", "check --help", "plymouth -h"};
    string[] off = {};
    foreach (var h in helps) {
        string[] args = h == "" ? new string[0] : h.split (" ");
        var r = said (() => { exit_status = Rice.command (args); });
        if (!(r.out_text == Rice.DOC + "\n" && r.err_text == "" && r.error == null && exit_status == 0))
            off += h;
    }
    check ("rice's subcommands: --help shows rice's help and runs nothing (Programs)",
           off.length == 0 && calls () == "" && text_of (root + "/rice.toml") == lead, string.joinv (", ", off));
    string[] usages = {
        "plymouth --nope", "rice: rice plymouth takes no options. See rice --help.",
        "check --nope", "rice: rice check takes no options. See rice --help.",
        "theme a b", "rice: use it as rice theme, or rice theme NAME. See rice --help.",
        "theme --nope", "rice: use it as rice theme, or rice theme NAME. See rice --help.",
        "set x", "rice: use it as rice set SECTION.KEY VALUE. See rice --help.",
        "apply --nope", "rice: unknown command or option apply --nope. See rice --help.",
        "apply -v -v", "rice: unknown command or option apply -v -v. See rice --help.",
        "bogus", "rice: unknown command or option bogus. See rice --help.",
    };
    off = {};
    for (var i = 0; i < usages.length; i += 2) {
        var args = usages[i].split (" ");
        var r = said (() => { exit_status = Rice.command (args); });
        if (!(r.error is Rice.Exit.USAGE && r.error.message == usages[i + 1] && r.out_text == "" && r.err_text == ""))
            off += usages[i] + ": " + message_of (r);
    }
    check ("rice's subcommands refuse what they don't take: said (stderr, exit 2), nothing run (Programs)",
           off.length == 0 && calls () == "" && text_of (root + "/rice.toml") == lead, string.joinv ("; ", off));
    var listed = said (() => { exit_status = Rice.command ({"theme"}); });
    check ("rice theme lists the themes, * at the active one", "\n* catppuccin-mocha\n" in "\n" + listed.out_text
           && "\n  catppuccin-latte\n" in listed.out_text, listed.out_text);
}

// ── Reloading what changed ──

Template.Dict reload_ctx () {
    var ctx = new Template.Dict ();
    var paper = new Rice.NS ();
    paper["path"] = new Template.Str ("~/w/x.png");
    paper["screen"] = new Template.Str ("/w/x.png");
    ctx["wallpaper"] = paper;
    return ctx;
}

const string[] CHANGED = {"btop/themes/rice.theme", "desktop/theme.ini", "gtk-3.0/gtk.css", "hypr/hypridle.conf",
                          "hypr/hyprlock.conf", "hypr/hyprpaper.conf", "hypr/hyprtoolkit.conf", "hypr/theme.lua",
                          "kitty/theme.conf", "nvim/lua/keys.lua", "plymouth/rice/rice.script", "qt6ct/colors/rice.conf",
                          "tmux/theme.conf"};

void reloads (string tree) {
    var root = new_root (tree, "reload");
    if (!stood_in ())
        return;
    save (root + "/hypr/hyprpaper.conf", "splash = false\nwallpaper {\n    fit_mode = cover\n}\n");
    save (fake + "/monitors.json", "[{\"name\": \"DP-1\", \"width\": 2560, \"height\": 1440}, {\"name\": \"eDP-1\", \"width\": 1920, \"height\": 1200}]");
    var home = Environment.get_home_dir ();
    Environment.set_variable ("HYPRLAND_INSTANCE_SIGNATURE", "rice-test-nowhere", true);   // a session, of no Hyprland
    calls ();
    var ok = false;
    var r = said (() => { ok = Rice.reload (CHANGED, reload_ctx ()); });
    var log = calls ();
    check ("reload: in a session, everything that reads a changed file", !ok && r.error == null && r.out_text ==
           "Redrew the boot splash, and `rice plymouth` prints the commands that install it\n"
           + "Reloaded: Hyprland, hypridle, wallpaper, desktop, notifications, kitty, tmux, Neovim\n"
           + "Picked up on next start: hyprlock, the password dialog (hyprpolkitagent), btop, GTK apps, Qt apps\n"
           && r.err_text == "", r.out_text + r.err_text + message_of (r));
    check ("reload: what it runs (the Vala desktop's programs, one wallpaper with hyprpaper's fit_mode for every screen)", log ==
           "hyprctl reload\npkill -x hypridle\nhyprctl dispatch hl.dsp.exec_cmd(\"hypridle\")\nhyprctl monitors -j\n"
           + "hyprctl hyprpaper wallpaper ,/w/x.png,cover\nhyprctl hyprpaper listactive\n"
           + "desktop reload\nnotifications reload\npkill -SIGUSR1 -x kitty\n"
           + @"tmux source-file $home/.config/tmux/tmux.conf\nplymouth-build \n", log);

    save (fake + "/listactive", "DP-1: /w/x.png\neDP-1: /w/an old one.png\n");
    said (() => { Rice.reload ({"hypr/hyprpaper.conf"}, reload_ctx ()); });
    log = calls ();
    check ("reload: only a screen that keeps to its own wallpaper is told by its name, or it'd come back with this one",
           log.has_suffix ("hyprctl hyprpaper wallpaper eDP-1,/w/x.png,cover\n") && !("wallpaper DP-1," in log), log);
    save (root + "/a wall: paper.png", "png");
    FileUtils.symlink (root + "/a wall: paper.png", root + "/linked.png");
    save (fake + "/listactive", "DP-1: " + root + "/a wall: paper.png\n");
    var linked = reload_ctx ();
    ((Template.Dict) linked["wallpaper"])["screen"] = new Template.Str (root + "/linked.png");
    said (() => { Rice.reload ({"hypr/hyprpaper.conf"}, linked); });
    log = calls ();
    check ("…and a picture that's a link is shown when what it leads to is", !("wallpaper DP-1," in log)
           && ",%s,cover".printf (root + "/linked.png") in log, log);
    save (fake + "/listactive", "");

    save (fake + "/hyprctl-fail", "reload\n");
    save (fake + "/pkill-status", "1");
    save (fake + "/desktop-status", "1");
    save (fake + "/plymouth-build-status", "1");
    r = said (() => { ok = Rice.reload (CHANGED, reload_ctx ()); });
    calls ();
    check ("reload: what failed is said, what wasn't running isn't, and the rest is named", ok && r.out_text ==
           "Reloaded: hypridle, wallpaper, notifications, tmux, Neovim\n"
           + "Picked up on next start: hyprlock, the password dialog (hyprpolkitagent), btop, GTK apps, Qt apps\n"
           && r.err_text == "rice: hyprctl reload failed: error: reload went wrong\n"
           + @"rice: $root/bin/plymouth-build failed: plymouth-build: it isn't running, so there's nothing to reload.\n"
           + "rice: the boot splash wasn't redrawn: plymouth-build says why above. Fix that, then run rice apply again.\n"
           + "rice: Hyprland didn't take the new files. They're drawn, so logging in again picks them up.\n",
           r.out_text + r.err_text);
    save (fake + "/pkill-status", "2");
    r = said (() => { ok = Rice.reload (CHANGED, reload_ctx ()); });
    check ("reload: …several of them too", ok && "rice: Hyprland, hypridle and kitty didn't take the new files." in r.err_text, r.err_text);
    save (fake + "/pkill-status", "1");
    save (fake + "/pkill-status", "3");
    r = said (() => Rice.run ({"pkill", "-x", "kitty"}));
    check ("run: a program that fails without a word: its exit status is said",
           r.err_text == "rice: pkill -x kitty failed: exit status 3\n", r.err_text);
    calls ();
    foreach (var f in new string[] {"hyprctl-fail", "pkill-status", "desktop-status", "plymouth-build-status"})
        FileUtils.unlink (fake + "/" + f);

    FileUtils.unlink (fake + "/monitors.json");
    r = said (() => { ok = Rice.reload ({"hypr/hyprpaper.conf"}, reload_ctx ()); });
    calls ();
    check ("reload: a Hyprland that doesn't say its screens: the wallpaper that isn't on them is said", ok
           && "the new wallpaper isn't on them" in r.err_text, r.out_text + r.err_text);
    Environment.unset_variable ("HYPRLAND_INSTANCE_SIGNATURE");   // a TTY: nothing of the desktop runs
    FileUtils.unlink (fake + "/monitors.json");
    r = said (() => { ok = Rice.reload ({"hypr/theme.lua", "hypr/hyprpaper.conf", "desktop/theme.ini", "kitty/theme.conf"}, reload_ctx ()); });
    log = calls ();
    check ("reload: outside a session only what runs outside one (kitty)", !ok && r.out_text == "Reloaded: kitty\n"
           && log == "hyprctl monitors -j\npkill -SIGUSR1 -x kitty\n", r.out_text + log);
    r = said (() => { ok = Rice.reload ({"zz/x.conf"}, reload_ctx ()); });
    check ("reload: a file nothing reads reloads nothing, and says nothing", !ok && r.out_text == "" && r.err_text == "" && calls () == "",
           r.out_text);

    var missing = Rice.Ran.DONE;
    r = said (() => { missing = Rice.run ({"no-such-program-rice-test"}); });
    check ("run: a program that isn't there isn't installed", missing == Rice.Ran.FAILED
           && r.err_text == "rice: no-such-program-rice-test isn't installed. Install it, then try again.\n", r.err_text);
    r = said (() => { missing = Rice.run ({"no-such-program-rice-test"}, true); });
    check ("run: quietly, it's nothing to do", missing == Rice.Ran.NOTHING && r.err_text == "", r.err_text);
    save (bin + "/not-runnable", "#!/bin/sh\n", 0644);
    int ended;
    string its_err;
    var t = get_monotonic_time ();
    var late = Rice.run_status ({"sh", "-c", "exec sleep 5 2>&-"}, 1, out ended, out its_err);
    check ("reload: a command that closes its stderr and goes on is stopped at its time too",
           late == "sh didn't answer in 1 second. Try again." && get_monotonic_time () - t < 3 * TimeSpan.SECOND, late ?? "it ended");
    r = said (() => { missing = Rice.run ({"not-runnable"}); });
    check ("run: a program that can't start says why", missing == Rice.Ran.FAILED
           && r.err_text == "rice: not-runnable couldn't start (permission denied). Check its permissions, then try again.\n",
           r.err_text);
}

// ── Settings outside the project: GTK, Qt, GNOME, the cursor ──

const string INI = "[Settings]\ngtk-theme-name=Adwaita\ngtk-font-name=Cantarell 11\ngtk-cursor-theme-name=Adwaita\ngtk-application-prefer-dark-theme=0\n";

const string GSETTINGS = """org.gnome.desktop.interface font-name 'Cantarell 11'
org.gnome.desktop.interface monospace-font-name 'Source Code Pro 10'
org.gnome.desktop.interface cursor-theme 'Adwaita'
org.gnome.desktop.interface cursor-size 24
org.gnome.desktop.interface text-scaling-factor 1.0
org.gnome.desktop.interface enable-animations true
org.gnome.desktop.interface toolkit-accessibility false
org.gnome.desktop.interface color-scheme 'default'
org.gnome.desktop.interface gtk-theme 'Adwaita'
org.gnome.desktop.a11y.applications screen-reader-enabled false
org.gnome.desktop.a11y.applications screen-keyboard-enabled false
""";

Rice.NS ns (string[] pairs) {
    var d = new Rice.NS ();
    for (var i = 0; i < pairs.length; i += 2) {
        var v = pairs[i + 1];
        int64 n;
        double f;
        if (v == "true" || v == "false")
            d[pairs[i]] = new Template.Bool (v == "true");
        else if (int64.try_parse (v, out n, null, 10))
            d[pairs[i]] = new Template.Int (n);
        else if (double.try_parse (v, out f))
            d[pairs[i]] = new Template.Float (f);
        else
            d[pairs[i]] = new Template.Str (v);
    }
    return d;
}

void outside () {
    if (!stood_in ())
        return;
    var home = Environment.get_home_dir ();
    save (home + "/.config/gtk-3.0/settings.ini", INI);
    save (home + "/.config/gtk-4.0/settings.ini", INI.replace ("gtk-cursor-theme-name=Adwaita\n", ""));
    save (home + "/.config/qt6ct/qt6ct.conf", "[Fonts]\nfixed=\"Source Code Pro,10,-1,5,400,0\"\ngeneral=\"Cantarell,11,-1,5,400,0\"\n");
    save (home + "/.config/kdeglobals", "[General]\nfont=Cantarell,11,-1,5,50,0\nsmallestReadableFont=Cantarell,8,-1,5,50,0\n");
    save (home + "/.local/share/icons/Papirus-Crossing/index.theme", "[Icon Theme]\nInherits=Papirus-Dark,breeze-dark,hicolor\n");
    save (fake + "/gsettings.state", GSETTINGS);
    calls ();

    var font = ns ({"ui", "My \\1 $0 Font", "mono", "Code Mono", "gtk_size", "16", "qt_size", "16"});
    var a11y = ns ({"text_scale", "1.25", "cursor_size", "18", "reduce_motion", "false", "screen_reader", "false", "keyboard", "false"});
    var changed = false;
    var r = said (() => { changed = Rice.sync_fonts (font, a11y); });
    var log = calls ();
    check ("fonts: GNOME's, both settings.ini, qt6ct and kdeglobals (Qt's times the text scale, the family taken as it is)",
           changed && r.error == null && log == "gsettings set org.gnome.desktop.interface font-name My \\1 $0 Font 12\n"
           + "gsettings set org.gnome.desktop.interface monospace-font-name Code 12\n"
           && line_of (home + "/.config/gtk-4.0/settings.ini", "gtk-font-name") == "gtk-font-name=My \\1 $0 Font 12"
           && line_of (home + "/.config/qt6ct/qt6ct.conf", "general") == "general=\"My \\1 $0 Font,15,-1,5,400,0\""
           && line_of (home + "/.config/qt6ct/qt6ct.conf", "fixed") == "fixed=\"Code,15,-1,5,400,0\""
           && line_of (home + "/.config/kdeglobals", "smallestReadableFont") == "smallestReadableFont=My \\1 $0 Font,12.2,-1,5,50,0",
           log + text_of (home + "/.config/qt6ct/qt6ct.conf") + text_of (home + "/.config/kdeglobals") + message_of (r));
    r = said (() => { changed = Rice.sync_fonts (font, a11y); });
    check ("fonts: again, nothing changes", !changed && calls () == "", message_of (r));

    save (home + "/.icons/default/index.theme", "[Icon Theme]\nInherits=Bibata\n");
    r = said (() => { changed = Rice.sync_cursor (new Template.Str ("Breeze"), new Template.Float (24.9)); });
    log = calls ();
    check ("cursor: GNOME's, both settings.ini (added where it lacks one), Hyprland's; someone else's index.theme kept",
           changed && log == "gsettings set org.gnome.desktop.interface cursor-theme Breeze\nhyprctl setcursor Breeze 24\n"
           && line_of (home + "/.config/gtk-3.0/settings.ini", "gtk-cursor-theme-name") == "gtk-cursor-theme-name=Breeze"
           && text_of (home + "/.config/gtk-4.0/settings.ini").has_suffix ("prefer-dark-theme=0\ngtk-cursor-theme-name=Breeze\n")
           && text_of (home + "/.icons/default/index.theme") == "[Icon Theme]\nInherits=Bibata\n",
           log + text_of (home + "/.config/gtk-4.0/settings.ini") + message_of (r));
    var odd = "";
    foreach (var way in new string[] {"locked", "latin"}) {
        var its = way == "latin" ? "Name=caf\xe9\n" : "Name=mine\n";
        save (home + "/.icons/default/index.theme", its);
        FileUtils.chmod (home + "/.icons/default/index.theme", way == "locked" ? 0 : 0644);
        r = said (() => { Rice.sync_cursor (new Template.Str ("Breeze"), new Template.Int (24)); });
        FileUtils.chmod (home + "/.icons/default/index.theme", 0644);
        odd += "%s%s ".printf (message_of (r), text_of (home + "/.icons/default/index.theme") == its ? "kept" : "gone");
    }
    check ("cursor: an index.theme that can't be read, or isn't text, is someone else's too", odd == "(none)kept (none)kept ", odd);
    save (home + "/.config/gtk-4.0/settings.ini", "");
    r = said (() => { Rice.sync_cursor (new Template.Str ("Breeze"), new Template.Int (24)); });
    check ("cursor: an empty settings.ini gets its section, or GTK can't read the line",
           text_of (home + "/.config/gtk-4.0/settings.ini") == "[Settings]\ngtk-cursor-theme-name=Breeze\n",
           text_of (home + "/.config/gtk-4.0/settings.ini"));
    FileUtils.unlink (home + "/.icons/default/index.theme");
    r = said (() => { changed = Rice.sync_cursor (new Template.Str ("Breeze"), new Template.Int (24)); });
    calls ();
    check ("cursor: ~/.icons/default/index.theme written when there's none", changed && text_of (home + "/.icons/default/index.theme")
           == "[Icon Theme]\n# Written by `rice apply` from rice.toml [input] cursor_theme\nInherits=Breeze\n", message_of (r));

    r = said (() => { changed = Rice.sync_variant ("light"); });
    log = calls ();
    check ("variant: light in GNOME, the settings.ini files and the icons", changed && log ==
           "gsettings set org.gnome.desktop.interface color-scheme prefer-light\n"
           + @"gtk-update-icon-cache -f -q $home/.local/share/icons/Papirus-Crossing\n"
           && text_of (home + "/.local/share/icons/Papirus-Crossing/index.theme") == "[Icon Theme]\nInherits=Papirus,breeze,hicolor\n"
           && line_of (home + "/.config/gtk-3.0/settings.ini", "gtk-theme-name") == "gtk-theme-name=Adwaita",
           log + message_of (r));
    r = said (() => { changed = Rice.sync_variant ("dark"); });
    log = calls ();
    check ("variant: dark", changed && "gsettings set org.gnome.desktop.interface color-scheme prefer-dark\n" in log
           && "gsettings set org.gnome.desktop.interface gtk-theme Adwaita-dark\n" in log
           && line_of (home + "/.config/gtk-3.0/settings.ini", "gtk-theme-name") == "gtk-theme-name=Adwaita-dark"
           && line_of (home + "/.config/gtk-3.0/settings.ini", "gtk-application-prefer-dark-theme") == "gtk-application-prefer-dark-theme=1"
           && line_of (home + "/.local/share/icons/Papirus-Crossing/index.theme", "Inherits") == "Inherits=Papirus-Dark,breeze-dark,hicolor",
           log + message_of (r));

    r = said (() => { changed = Rice.sync_a11y (a11y); });
    log = calls ();
    check ("accessibility: what differs is set, the cursor size in Hyprland too", changed && log ==
           "gsettings set org.gnome.desktop.interface text-scaling-factor 1.25\n"
           + "gsettings set org.gnome.desktop.interface cursor-size 18\nhyprctl setcursor Breeze 18\n", log + message_of (r));
    // a toggle made in the session (Super + Alt + S: Orca on) isn't undone by an apply
    var state = text_of (fake + "/gsettings.state");
    save (fake + "/gsettings.state", state.replace ("screen-reader-enabled false", "screen-reader-enabled true"));
    r = said (() => { changed = Rice.sync_a11y (a11y); });
    check ("accessibility: a toggle made in the session stays", !changed && calls () == "", message_of (r));
    a11y["reduce_motion"] = new Template.Bool (true);
    r = said (() => { changed = Rice.sync_a11y (a11y); });
    log = calls ();
    check ("accessibility: only what changed in rice.toml is pushed", changed
           && log == "gsettings set org.gnome.desktop.interface enable-animations false\n", log);
    var applied = text_of (Environment.get_variable ("XDG_STATE_HOME") + "/rice/a11y-applied.json");
    check ("accessibility: what was applied is kept in rice's state", applied.has_prefix ("{\"org.gnome.desktop.interface.text-scaling-factor\": \"1.25\", ")
           && "\"org.gnome.desktop.interface.enable-animations\": \"false\"" in applied, applied);

    // a session bus that isn't there (a chroot, an install): not set, so not applied yet
    save (bin + "/gsettings", text_of (bin + "/gsettings").replace ("set)\n", "set) [ -f \"$RICE_FAKE/no-bus\" ] && exit 1\n"), 0755);
    save (fake + "/no-bus", "");
    a11y["screen_reader"] = new Template.Bool (true);
    a11y["keyboard"] = new Template.Bool (true);
    var fonts = true;
    r = said (() => {
        changed = Rice.sync_a11y (a11y);
        fonts = Rice.sync_fonts (ns ({"ui", "Other", "mono", "Code Mono", "gtk_size", "16", "qt_size", "16"}), a11y);
        // the files changed with the first; only GNOME's is left
        fonts = Rice.sync_fonts (ns ({"ui", "Other", "mono", "Code Mono", "gtk_size", "16", "qt_size", "16"}), a11y);
    });
    check ("a setting gsettings couldn't set isn't said to be set", !changed && !fonts, message_of (r));
    FileUtils.unlink (fake + "/no-bus");
    calls ();
    r = said (() => { changed = Rice.sync_a11y (a11y); });
    check ("accessibility: what couldn't be set is set by the next apply", changed
           && "screen-keyboard-enabled true\n" in calls (), message_of (r));
    // a cursor line that's only a comment isn't one
    save (home + "/.config/gtk-3.0/settings.ini", "[Settings]\n#gtk-cursor-theme-name=x\n");
    r = said (() => { Rice.sync_cursor (new Template.Str ("Breeze"), new Template.Int (24)); });
    check ("cursor: added to a settings.ini where its line is commented out", text_of (home + "/.config/gtk-3.0/settings.ini")
           == "[Settings]\n#gtk-cursor-theme-name=x\ngtk-cursor-theme-name=Breeze\n", text_of (home + "/.config/gtk-3.0/settings.ini"));
}

int main (string[] args) {
    if (args.length != 2) {
        printerr ("usage: ricecmd-test TREE\n");
        return 2;
    }
    var tree = args[1];
    while (tree.length > 1 && tree.has_suffix ("/"))
        tree = tree.substring (0, tree.length - 1);
    try {
        tmp = DirUtils.make_tmp ("ricecmd-test-XXXXXX");
    } catch (FileError e) {
        printerr ("ricecmd-test: %s\n", e.message);
        return 2;
    }
    bin = tmp + "/bin";
    fake = tmp + "/fake";
    // a home and session of the test's own: nothing of the desktop is reachable
    string[] dirs = {"HOME", "home", "XDG_CONFIG_HOME", "home/.config", "XDG_STATE_HOME", "state", "XDG_CACHE_HOME", "cache",
                     "XDG_DATA_HOME", "data", "XDG_RUNTIME_DIR", "run"};
    for (var i = 0; i < dirs.length; i += 2) {
        DirUtils.create_with_parents (Path.build_filename (tmp, dirs[i + 1]), 0700);
        Environment.set_variable (dirs[i], Path.build_filename (tmp, dirs[i + 1]), true);
    }
    Environment.unset_variable ("HYPRLAND_INSTANCE_SIGNATURE");
    Environment.set_variable ("DBUS_SESSION_BUS_ADDRESS", "unix:path=" + tmp + "/no-bus", true);
    Environment.set_variable ("GSETTINGS_BACKEND", "memory", true);
    stand_ins ();
    defaults (tree);
    templates (tree);
    rice_check (tree);
    rice_set (tree);
    edits ();
    apply (tree);
    theme_back (tree);
    plymouth (tree);
    command_line ();
    reloads (tree);
    outside ();
    Common.cmd_out ({"rm", "-rf", tmp});
    if (not_installed.length > 0)
        print ("SUMMARY defaults, every template drawn, rice check, set, its commands, reloads "
               + "(what only %s can read isn't checked: not installed here)\n",
               string.joinv (", ", not_installed));
    stdout.puts ("END\n");   // it ran to its last line (tests/lib.vala program_checks)
    return failed > 0 ? 1 : 0;
}
