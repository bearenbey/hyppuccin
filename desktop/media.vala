/* The bar's now-playing item (playerctl), and what its buttons do.
 *
 *   media                the track in the bar, once (bard follows the players)
 *   media ctl ACTION     previous, play-pause or next on the chosen player */
namespace Media {
    public const string DOC = """media prints the bar's now-playing item (playerctl), and does what its buttons ask.

  media               print the track once, as the bar shows it: one JSON line
  media ctl ACTION    previous, play-pause or next, on the chosen player
  media --help        this text

The chosen player is the first one that's playing, else the first one paused.""";

    public const int MAXLEN = 35;
    public const string SEP = "\x1f";
    public const string[] FIELDS = {"status", "playerName", "title", "artist", "album", "position", "mpris:length",
                                    "volume"};
    // The same music note for every player (add {"name", glyph} rows here for per-player icons)
    public const string[,] ICONS = {{"default", "\xf3\xb0\x8e\x88"}};
    public const string PLAY = "\xf3\xb0\x90\x8a";    // U+F040A
    public const string PAUSE = "\xf3\xb0\x8f\xa4";   // U+F03E4
    public const string PREV = "\xf3\xb0\x92\xae";    // U+F04AE
    public const string NEXT = "\xf3\xb0\x92\xad";    // U+F04AD

    /* ICONS' glyph for a player (by its name, any case), else the default one. */
    public string icon_of (string player_name) {
        var name = Common.lower (player_name);
        for (var i = 0; i < ICONS.length[0]; i++)
            if (ICONS[i, 0] == name)
                return ICONS[i, 1];
        return ICONS[0, 1];
    }

    /* The chosen player (see above), or null. */
    public string? player () {
        var found = new HashTable<string, string> (str_hash, str_equal);
        foreach (var p in Common.cmd_out ({"playerctl", "-l"}).split_set (" \t\n\r\x0b\x0c")) {
            if (p == "")
                continue;
            var status = Common.cmd_out ({"playerctl", "-p", p, "status"}).strip ();
            if (!found.contains (status))
                found[status] = p;
        }
        return found["Playing"] ?? found["Paused"];
    }

    /* Metadata of player p (default: player ()), field → value (fields: default FIELDS),
     * plus "player"; null if nothing plays. */
    public HashTable<string, string>? state (string? p = null, string[]? fields = null) {
        p = p ?? player ();
        if (p == null)
            return null;
        if (fields == null)   // FIELDS (a default of its own: a const array there is defined in each caller's C)
            fields = FIELDS;
        string[] wanted = {};
        foreach (var f in fields)
            wanted += "{{%s}}".printf (f);
        var vals = Common.cmd_out ({"playerctl", "-p", p, "metadata", "--format", string.joinv (SEP, wanted)});
        while (vals.has_suffix ("\n"))
            vals = vals.substring (0, vals.length - 1);
        var parts = vals.split (SEP);
        if (vals == "")
            parts = {""};   // one empty field, where split gives none
        if (parts.length != fields.length)
            return null;
        var s = new HashTable<string, string> (str_hash, str_equal);
        for (var i = 0; i < fields.length; i++)
            s[fields[i]] = parts[i];
        s["player"] = p;
        return s;
    }

    /* {text, class} the bar shows for a state (). */
    public string[] main_view (HashTable<string, string>? s) {
        if (s == null)
            return {"", "stopped"};
        var icon = icon_of (s["playerName"]);
        var playing = s["status"] == "Playing";
        var title = s["title"] != "" ? s["title"] : "Unknown title";
        var artist = s["artist"];
        var line = Common.trunc (artist != "" && !(artist in title) ? @"$title - $artist" : title, MAXLEN);
        var ic = Common.span (icon, playing ? Common.TEAL () : Common.MUTED ());
        // paused: the icon and the text go muted (the kit's bar style), no italic (DESIGN.md → Type)
        var text = @"$ic  $(Common.esc (line))";
        return {text, playing ? "playing" : "paused"};
    }

    /* bard: follow every player. playerctl prints a line when one appears, quits, changes
     * track or plays/pauses (not as the position moves), so this costs nothing idle. The
     * bar's buttons follow the class: stopped, playing or paused. */
    public void run (Common.Show show) throws Error {
        Common.watch ({"playerctl", "-a", "--follow", "metadata", "--format",
                       "{{playerName}} {{status}} {{title}} {{artist}}"},
                      () => {
                          var v = main_view (state ());
                          show ({v[0], v[0], v[1]});
                      }, null, 60);
    }

    public void ctl (string action) {
        var p = player ();
        if (p == null)
            return;
        try {
            Process.spawn_sync (null, {"playerctl", "-p", p, action}, null,
                                SpawnFlags.SEARCH_PATH
                                | SpawnFlags.CHILD_INHERITS_STDIN, null, null, null, null);
        } catch (SpawnError e) {
        }
    }

#if MEDIA_MAIN
    int main (string[] args) {
        if (Common.command (args, DOC, {"ctl"}, {1}) == "ctl") {
            if (!(args[2] in new string[] {"previous", "play-pause", "next"}))
                Common.refuse (@"$(args[2]) isn't previous, play-pause or next.");
            ctl (args[2]);
        }
        else
            Common.print_view (main_view (state ()), {"text", "class"});
        return 0;
    }
#endif
}
