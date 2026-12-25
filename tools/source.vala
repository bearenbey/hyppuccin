/* Where hyppuccin comes from: its own repository, and the one this copy updates from
 * (`hyppuccin source` changes that). Used by `hyppuccin` and Settings → About.
 *
 * A spin of your own: point REPO at your repository (and REPO_URL in arch-install.sh,
 * which is downloaded on its own and keeps a copy). */
namespace Source {
    public const string REPO = "https://github.com/bearenbey/hyppuccin";   // hyppuccin's own: `hyppuccin source --reset` goes back to it

    // GLib.Source's names: in a program built with this file, `Source` is this namespace,
    // so the timers and idle calls around it reach GLib's through these
    public const bool REMOVE = false;
    public const bool CONTINUE = true;

    public bool remove (uint id) {
        return GLib.Source.remove (id);
    }

    public string ROOT () {
        return Common.root ();
    }

    /* text with what pattern (anchored at the start) finds replaced. */
    string sub (string pattern, string replacement, string text) {
        int n;
        return subn (pattern, replacement, text, out n);
    }

    /* The same, and how many it replaced (0 or 1). */
    string subn (string pattern, string replacement, string text, out int n) {
        n = 0;
        try {
            var re = new Regex (pattern, RegexCompileFlags.NEWLINE_LF);
            MatchInfo m;
            if (!re.match (text, 0, out m))
                return text;
            n = 1;
            int start, end;
            m.fetch_pos (0, out start, out end);
            return text.substring (0, start) + m.expand_references (replacement) + text.substring (end);
        } catch (RegexError e) {
            GLib.error ("source: %s", e.message);   // a typo here
        }
    }

    string removesuffix (string s, string suffix) {
        return suffix != "" && s.has_suffix (suffix) ? s.substring (0, s.length - suffix.length) : s;
    }

    /* An address as you'd say it: github.com/someone/spin (no https://, login or .git). */
    public string short (string url) {
        var s = removesuffix (removesuffix (url.strip (), "/"), ".git");
        int scheme;
        s = subn ("^[a-z][a-z0-9+.-]*://", "", s, out scheme);  // https://, ssh://, git://, file://
        s = sub ("^[^/@]*@", "", s);                             // a login: git@ or user:token@
        if (scheme > 0)
            return sub ("^([^/:]+):\\d*(?=/)", "\\1", s);         // a port: ssh://host:22/…
        return sub ("^([^/:]+):/*", "\\1/", s);                  // scp style: github.com:someone/spin
    }

    /* The repository's web page, or "" for a folder on this computer: https://…, or the http://
     * and the port the address itself has. */
    public string web (string url) {
        var s = short (url);
        var u = url.strip ();
        var slash = s.index_of_char ('/');
        var host = slash < 0 ? s : s.substring (0, slash);
        if (u.has_prefix ("/") || u.has_prefix ("~") || u.has_prefix (".") || u.has_prefix ("file:")
            || !host.contains ("."))
            return "";
        try {
            MatchInfo m;
            if (new Regex ("^(https?://)(?:[^/@]*@)?[^/:]+(:\\d+)?(?=/)").match (u, 0, out m))
                return m.fetch (1) + host + (m.fetch (2) ?? "") + s.substring (host.length);
        } catch (RegexError e) {
            GLib.error ("source: %s", e.message);   // a typo here
        }
        return "https://" + s;
    }

    public bool same (string a, string b) {
        return Common.lower (short (a)) == Common.lower (short (b));
    }

    /* {remote, address, branch} this clone updates from, or null: not a git clone, or its
     * branch follows nothing. root: null for ROOT (). */
    public string[]? current (string? root = null) {
        var dir = root ?? ROOT ();
        if (!FileUtils.test (Path.build_filename (dir, ".git"), FileTest.EXISTS))   // else git looks in the folders above
            return null;
        var branch = git (dir, {"symbolic-ref", "-q", "--short", "HEAD"});
        var remote = branch != "" ? git (dir, {"config", "--get", "branch.%s.remote".printf (branch)}) : "";
        if (remote == "")
            return null;
        var url = git (dir, {"config", "--get", "remote.%s.url".printf (remote)});
        var merge = git (dir, {"config", "--get", "branch.%s.merge".printf (branch)});
        return {remote, url != "" ? url : remote, merge.has_prefix ("refs/heads/") ? merge.substring (11) : merge};
    }

    /* git's answer about dir's repository, whatever GIT_DIR names, or "" (it failed, or took
     * over 10 s). */
    string git (string dir, string[] args) {
        string[] argv = {"env", "-u", "GIT_DIR", "-u", "GIT_WORK_TREE", "git", "-C", dir};
        foreach (var a in args)
            argv += a;
        return Common.cmd_out (argv, 10).strip ();
    }
}
