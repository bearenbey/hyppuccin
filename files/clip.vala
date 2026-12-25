/* clip.vala — Files' clipboard for files: Ctrl + C and Ctrl + X put the marked files on
 * it, Ctrl + V pastes them here. Files keeps its own list, and puts the same files on
 * the desktop's clipboard (wl-copy --type text/uri-list), so another file manager or app
 * can paste them too, and Files pastes what they copied.
 *
 *   clip.copy (paths);  clip.cut (paths);
 *   var p = yield clip.paste ();        // p.paths, p.cut (move them), p.problem (words)
 *   … copy or move them (files/jobs.vala) …;  clip.pasted (p);
 *
 * A paste reads the desktop's clipboard (wl-paste, with a short timeout): GNOME's
 * x-special/gnome-copied-files (its first line "cut" or "copy", then URIs), or
 * text/uri-list (a copy). With neither, Files' own list. What Files itself cut pastes as
 * a move, once; after that the clipboard is cleared. Only files on this computer
 * (file:// URIs) are pasted: the rest are refused, in words. wl-copy and wl-paste run
 * only on Wayland (WAYLAND_DISPLAY) and when they're installed (wl-clipboard). */
namespace Files {

    /* What a paste brings. */
    public class Pasted : Object {
        public string[] paths = {};     // the files, in order
        public bool cut = false;        // move them (they were cut), else copy
        public bool from_desktop = false;   // from the desktop's clipboard (else Files' own list)
        public string? problem = null;  // what was refused, in words (null: nothing)

        public bool empty {
            get {
                return paths.length == 0;
            }
        }
    }

    public class Clip : Object {
        public const string URI_LIST = "text/uri-list";
        public const string GNOME = "x-special/gnome-copied-files";

        /* How long wl-paste may take (ms). */
        public int timeout = 500;

        string[] own = {};
        bool own_cut = false;

        /* Whether Files' own list was cut. */
        public bool is_cut {
            get {
                return own_cut;
            }
        }

        /* Something to paste in Files' own list (the desktop's clipboard isn't asked). */
        public bool has_own {
            get {
                return own.length > 0;
            }
        }

        /* Put paths on the clipboard, to copy. */
        public void copy (string[] paths) {
            set_list (paths, false);
        }

        /* Put paths on the clipboard, to move (once). */
        public void cut (string[] paths) {
            set_list (paths, true);
        }

        void set_list (string[] paths, bool cut) {
            own = paths;
            own_cut = cut;
            if (desktop_clipboard ("wl-copy"))
                spawn_wl_copy ({"wl-copy", "--type", URI_LIST}, uri_list (paths));
        }

        /* The desktop's clipboard can be used: Wayland, and the command installed. */
        public static bool desktop_clipboard (string command) {
            var display = Environment.get_variable ("WAYLAND_DISPLAY");
            return display != null && display != "" && Environment.find_program_in_path (command) != null;
        }

        /* paths as text/uri-list says them: file:// URIs, each line ended by CR LF. */
        public static string uri_list (string[] paths) {
            var b = new StringBuilder ();
            foreach (var p in paths)
                b.append (File.new_for_path (p).get_uri ()).append ("\r\n");
            return b.str;
        }

        uint gave = 0;          // the last wl-copy that was given files
        uint giving = 0;        // it, until it has the clipboard: what that holds is older than own
        int64 given_at = 0;     // (for a moment at most: one that stays isn't waited for)
        bool on_its_way {
            get {
                return giving != 0 && get_monotonic_time () - given_at < 300000;
            }
        }

        /* wl-copy, given text on stdin; not waited for (it stays, serving the clipboard),
         * only reaped once it has forked off. */
        void spawn_wl_copy (string[] argv, string? text) {
            try {
                var flags = SubprocessFlags.STDOUT_SILENCE | SubprocessFlags.STDERR_SILENCE
                            | (text != null ? SubprocessFlags.STDIN_PIPE : SubprocessFlags.NONE);
                var p = new Subprocess.newv (argv, flags);
                var me = text != null ? ++gave : 0;
                if (me != 0) {
                    giving = me;
                    given_at = get_monotonic_time ();
                }
                p.communicate_async.begin (text != null ? new Bytes (text.data) : null, null, (o, r) => {
                    try {
                        p.communicate_async.end (r, null, null);
                    } catch (GLib.Error e) {
                    }
                    if (me == giving)
                        giving = 0;
                });
            } catch (GLib.Error e) {
            }
        }

        /* A command's output, or null when it failed or took longer than ms (then it's
         * stopped). Never waits on a pipe something else still holds. */
        static async string? output (string[] argv, int ms) {
            Subprocess p;
            try {
                p = new Subprocess.newv (argv, SubprocessFlags.STDOUT_PIPE | SubprocessFlags.STDERR_SILENCE);
            } catch (GLib.Error e) {
                return null;
            }
            var cancel = new Cancellable ();
            var timer = Timeout.add (ms, () => {
                cancel.cancel ();
                p.force_exit ();
                return false;
            });
            Bytes? got = null;
            var ok = false;
            try {
                yield p.communicate_async (null, cancel, out got, null);
                ok = p.get_successful ();
            } catch (GLib.Error e) {
                ok = false;
            }
            if (!cancel.is_cancelled ())
                GLib.Source.remove (timer);
            if (!ok || got == null)
                return null;
            unowned uint8[] data = got.get_data ();
            var b = new StringBuilder ();
            if (data != null)
                b.append_len ((string) data, data.length);
            return b.str;
        }

        /* The desktop clipboard's text, for a field's Ctrl + V (wl-paste, waited for at most
         * timeout ms): null where there's no Wayland, no wl-paste, no text or no answer. */
        public async string? text () {
            if (!desktop_clipboard ("wl-paste"))
                return null;
            return yield output ({"wl-paste", "--no-newline", "--type", "text"}, timeout);
        }

        /* What to paste: the desktop's clipboard's files, else Files' own list. */
        public async Pasted paste () {
            var p = on_its_way ? null : yield from_desktop ();
            if (p != null)
                return p;
            var mine = new Pasted ();
            mine.from_desktop = on_its_way;   // a cut is cleared from there too
            mine.paths = own;
            mine.cut = own_cut;
            return mine;
        }

        /* The desktop's clipboard's files, or null when it holds none (or doesn't answer). */
        async Pasted? from_desktop () {
            if (!desktop_clipboard ("wl-paste"))
                return null;
            var types = yield output ({"wl-paste", "--list-types"}, timeout);
            if (types == null)
                return null;
            var listed = types.split ("\n");
            string? text = null;
            var gnome = false;
            if (GNOME in listed) {
                text = yield output ({"wl-paste", "--no-newline", "--type", GNOME}, timeout);
                gnome = text != null;
            }
            if (text == null && URI_LIST in listed)
                text = yield output ({"wl-paste", "--no-newline", "--type", URI_LIST}, timeout);
            if (text == null)
                return null;
            var p = from_text (text, gnome);
            if (p.empty && p.problem == null)
                return null;
            p.from_desktop = true;
            if (!gnome)   // Files' own cut, still on the clipboard: a move
                p.cut = own_cut && same (p.paths, own);
            return p;
        }

        /* Whether two lists name the same files, in the same order. */
        public static bool same (string[] a, string[] b) {
            if (a.length != b.length)
                return false;
            for (var i = 0; i < a.length; i++)
                if (a[i] != b[i])
                    return false;
            return true;
        }

        /* The files in a clipboard's text: URIs one to a line (# lines are comments); with
         * gnome, the first line says "cut" or "copy". */
        public static Pasted from_text (string text, bool gnome) {
            var p = new Pasted ();
            string[] paths = {};
            string[] refused = {};
            var first = true;
            foreach (var raw in text.split ("\n")) {
                var line = raw.strip ();
                if (gnome && first) {
                    first = false;
                    p.cut = line == "cut";
                    if (line == "cut" || line == "copy")
                        continue;
                }
                if (line == "" || line.has_prefix ("#"))
                    continue;
                var path = local_path (line);
                if (path != null)
                    paths += path;
                else
                    refused += line;
            }
            p.paths = paths;
            if (refused.length == 1)
                p.problem = "Couldn't paste %s: Files pastes only files on this computer.".printf (refused[0]);
            else if (refused.length > 1)
                p.problem = "Couldn't paste %d of them: Files pastes only files on this computer.".printf (refused.length);
            return p;
        }

        /* The path of a file:// URI on this computer, or null. */
        public static string? local_path (string uri) {
            if (Uri.peek_scheme (uri) != "file")
                return null;
            try {
                string? host;
                var path = Filename.from_uri (uri, out host);
                if (host != null && host != "" && host != "localhost" && host != Environment.get_host_name ())
                    return null;
                return path;
            } catch (ConvertError e) {
                return null;
            }
        }

        /* After pasting p: a cut is moved now, so it isn't pasted again (Files' own list
         * is emptied, and the desktop's clipboard cleared when it still holds it). */
        public void pasted (Pasted p) {
            if (!p.cut)
                return;
            if (p.from_desktop && desktop_clipboard ("wl-copy"))
                clear.begin (p);
            if (same (p.paths, own)) {   // else something was copied since: it stays
                own = {};
                own_cut = false;
            }
        }

        /* The desktop's clipboard cleared of p; what was copied since stays. */
        async void clear (Pasted p) {
            var was = gave;
            var now = yield from_desktop ();
            if (was == gave && now != null && same (now.paths, p.paths))
                spawn_wl_copy ({"wl-copy", "--clear"}, null);
        }
    }
}
