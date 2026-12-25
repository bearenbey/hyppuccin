/* The notes folder: [notes] folder in rice.toml, ~/Notes when it's
 * unset or empty (bin/notesdir; its main is behind NOTESDIR_MAIN, so Notes builds
 * folder () in). Notes keeps its notes there, and quicknote.sh its quick notes. */
namespace Notesdir {
    const string DOC = """
notesdir prints the notes folder: [notes] folder in rice.toml, or ~/Notes when it's unset.

  notesdir           print it, with ~ and $VARIABLES filled in
  notesdir --help    this text

Notes keeps your notes in it, and quicknote.sh saves quick notes there.
""";

    /* $NAME and ${NAME} filled in from the environment; one that isn't set stays as it is. */
    public string expand_vars (string path) {
        try {
            var re = new Regex ("\\$(\\w+|\\{[^}]*\\})", RegexCompileFlags.OPTIMIZE);
            return re.replace_eval (path, -1, 0, 0, (m, b) => {
                var name = m.fetch (1);
                if (name.has_prefix ("{"))
                    name = name.substring (1, name.length - 2);
                var ascii = true;
                for (var i = 0; i < name.length; i++)
                    if (!(name[i].isalnum () || name[i] == '_'))
                        ascii = false;
                var value = ascii && name != "" ? Environment.get_variable (name) : null;
                b.append (value ?? m.fetch (0));
                return false;
            });
        } catch (RegexError e) {
            return path;
        }
    }

    /* ~ and ~USER at the start filled in; a user who isn't there leaves it as it is. */
    public string expand_user (string path) {
        if (!path.has_prefix ("~"))
            return path;
        var slash = path.index_of ("/");
        var name = slash < 0 ? path.substring (1) : path.substring (1, slash - 1);
        var rest = slash < 0 ? "" : path.substring (slash);
        string? home;
        if (name == "") {
            home = Environment.get_variable ("HOME") ?? Environment.get_home_dir ();
        } else {
            unowned Posix.Passwd? pw = Posix.getpwnam (name);
            if (pw == null)
                return path;
            home = pw.pw_dir;
        }
        if (home == "/" && rest != "")
            return rest;
        return home.has_suffix ("/") && rest != "" ? home.substring (0, home.length - 1) + rest : home + rest;
    }

    /* The notes folder: [notes] folder in rice.toml (the project's, Common.root ()), ~/Notes
     * when it's unset or empty, with ~ and $VARIABLES filled in.
     * bin/notesdir and Notes take it from here. A rice.toml that can't be read: its error
     * (Toml.said words it). */
    public string folder () throws GLib.Error {
        var lead = Leadfile.settings (Path.build_filename (Common.root (), "rice.toml"));
        var section = lead.get_object_member ("notes");
        var given = section != null && section.has_member ("folder") ? section.get_member ("folder") : null;
        var notes = given != null && given.get_value_type () == typeof (string) && given.get_string () != ""
                    ? given.get_string () : "~/Notes";
        return expand_user (expand_vars (notes));
    }

#if NOTESDIR_MAIN
    int main (string[] args) {
        Common.command (args, DOC);
        string notes;
        try {
            notes = folder ();
        } catch (Error e) {   // "notesdir: rice.toml, line 3: …. Fix it, then try again."
            printerr ("notesdir: %s %s, then try again.\n", Toml.said (e, "rice.toml", Common.RICE_TOML ()),
                      (e is FileError.NOENT) ? "Put it back" : "Fix it");
            return 1;
        }
        stdout.puts (notes + "\n");
        return 0;
    }
#endif
}
