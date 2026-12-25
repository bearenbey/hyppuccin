/* state.vala — what Files remembers between runs: the folder each pane was on, and
 * whether hidden files were shown. A plain text file, one key=value line each
 * (DESIGN.md › Programs: plain text state), in $XDG_STATE_HOME/rice/files:
 *
 *   left=/home/you/Pictures
 *   right=/home/you/Documents
 *   hidden=no
 *
 * written in one step (Leadfile.write_atomic), so it's never half-written. A remembered
 * folder that's gone opens its nearest folder that's there; the Trash is remembered as
 * trash:///. */
namespace Files {

    public class State : Object {
        public string left;
        public string right;
        public bool hidden = false;

        /* Both panes at home, hidden files hidden. */
        public State () {
            left = home_dir ();
            right = home_dir ();
        }

        /* The file: $XDG_STATE_HOME/rice/files (~/.local/state/rice/files). Read each
         * call: checks move it. */
        public static string file () {
            return Path.build_filename (Common.STATE_DIR (), "rice", "files");
        }

        /* What was remembered (each folder that's gone: its nearest one that's there; no
         * file, or a line it can't read: as new). */
        public static State load () {
            var s = new State ();
            string text;
            try {
                FileUtils.get_contents (file (), out text);
            } catch (FileError e) {
                return s;
            }
            foreach (var line in text.split ("\n")) {
                var eq = line.index_of ("=");
                if (eq <= 0)
                    continue;
                var key = line.substring (0, eq).strip ();
                var value = line.substring (eq + 1);
                switch (key) {
                    case "left":
                        s.left = nearest (value);
                        break;
                    case "right":
                        s.right = nearest (value);
                        break;
                    case "hidden":
                        s.hidden = value.strip () == "yes";
                        break;
                    default:   // a line of a later version: left as it is
                        break;
                }
            }
            return s;
        }

        /* The file's text. A folder whose name holds a line break can't be one line: home
         * is remembered for it. */
        public string text () {
            return "left=%s\nright=%s\nhidden=%s\n".printf (one_line (left), one_line (right), hidden ? "yes" : "no");
        }

        static string one_line (string path) {
            return "\n" in path || "\r" in path ? home_dir () : path;
        }

        /* Remember it (the rice folder made when it isn't there). */
        public void save () throws GLib.Error {
            var path = file ();
            DirUtils.create_with_parents (Path.get_dirname (path), 0755);
            Leadfile.write_atomic (path, text ());
        }
    }
}
