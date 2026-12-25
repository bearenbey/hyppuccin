/* The bar's sound item: the bar follows it, and `audio` prints it
 * once. (state () is also the audio drawer's.) Its glyphs: one meaning, one glyph,
 * wherever it shows. No GTK: the bar's item is a program of its own too. */
namespace Audio {
    const string DOC = """audio prints the bar's sound item.

  audio           print it once, as the bar shows it: one JSON line
  audio --help    this text

The bar follows it while the desktop runs, and the audio drawer reads the same.""";

    // Vala's \u stops at U+FFFF: these are made from the glyph's number, so they're functions
    public string MUTED () {   // volume-off: muted, or no audio
        return ((unichar) 0xF075F).to_string ();
    }

    public string MIC () {     // the microphone
        return ((unichar) 0xF036C).to_string ();
    }

    public string MIC_OFF () { // and muted
        return ((unichar) 0xF036D).to_string ();
    }

    /* A device's description without its [bracketed] parts and the chipset's words. */
    public string short (string desc) {
        string d;
        try {
            d = new Regex ("\\s*\\[[^\\]]*\\]").replace (desc, -1, 0, "");
        } catch (RegexError e) {
            d = desc;
        }
        foreach (var junk in new string[] {"High Definition Audio Controller ", "Chipset Family HD Audio ",
                                           "700 Series "})
            d = d.replace (junk, "");
        return d.strip ();
    }

    /* A sink's or source's level: its channels' mean percentage, rounded. */
    public int vol (Json.Object obj) {
        var v = obj.has_member ("volume") ? obj.get_object_member ("volume") : null;
        if (v == null || v.get_size () == 0)
            return 0;
        int64 sum = 0;
        foreach (var node in v.get_values ()) {
            var pct = node.get_object ().get_string_member ("value_percent");
            while (pct.has_suffix ("%"))
                pct = pct.substring (0, pct.length - 1);
            sum += Common.to_int (pct) ?? 0;
        }
        return (int) Math.rint ((double) sum / v.get_size ());   // a half to the even one
    }

    /* pactl -f json ARGS, read; an empty list when it says nothing readable. */
    public Json.Node pj (string[] args) {
        string[] argv = {"pactl", "-f", "json"};
        foreach (var a in args)
            argv += a;
        var text = Common.cmd_out (argv);
        var parser = new Json.Parser ();
        try {
            parser.load_from_data (text != "" ? text : "[]");
            var root = parser.get_root ();
            if (root != null)
                return root;
        } catch (Error e) {
        }
        var empty = new Json.Node (Json.NodeType.ARRAY);
        empty.set_array (new Json.Array ());
        return empty;
    }

    /* The speaker by level: low, middle, high. */
    public string out_icon (int v) {
        return ((unichar) (v < 34 ? 0xF057F : v < 67 ? 0xF0580 : 0xF057E)).to_string ();
    }

    Json.Array list_of (Json.Node node) {
        return node.get_node_type () == Json.NodeType.ARRAY ? node.get_array () : new Json.Array ();
    }

    /* The one called `name`, else the first (or null). */
    Json.Node? pick (Json.Array items, string name) {
        foreach (var item in items.get_elements ())
            if (item.get_object ().get_string_member_with_default ("name", "") == name)
                return item;
        return items.get_length () > 0 ? items.get_element (0) : null;
    }

    /* {sinks, sources (without monitors), sink, src: the default of each (or null), and
     * inputs: with apps = true, the playing streams}. */
    public Json.Node state (bool apps = false) {
        var sinks = list_of (pj ({"list", "sinks"}));
        var sources = new Json.Array ();
        var all_sources = list_of (pj ({"list", "sources"}));   // held: the loop's nodes are its
        foreach (var s in all_sources.get_elements ())
            if (!s.get_object ().get_string_member_with_default ("name", "").has_suffix (".monitor"))
                sources.add_element (s);
        var dsink = Common.cmd_out ({"pactl", "get-default-sink"}).strip ();
        var dsrc = Common.cmd_out ({"pactl", "get-default-source"}).strip ();
        var o = new Json.Object ();
        o.set_array_member ("sinks", sinks);
        o.set_array_member ("sources", sources);
        o.set_member ("sink", pick (sinks, dsink) ?? new Json.Node (Json.NodeType.NULL));
        o.set_member ("src", pick (sources, dsrc) ?? new Json.Node (Json.NodeType.NULL));
        o.set_array_member ("inputs", apps ? list_of (pj ({"list", "sink-inputs"})) : new Json.Array ());
        var node = new Json.Node (Json.NodeType.OBJECT);
        node.set_object (o);
        return node;
    }

    /* {icon, text, class} for the bar. */
    public string[] view () {
        var st = state ().get_object ();
        var sink = st.get_member ("sink");
        var src = st.get_member ("src");
        if (sink.is_null ())
            return {MUTED (), "No audio", "muted"};
        var s = sink.get_object ();
        var v = vol (s);
        var muted = s.get_boolean_member_with_default ("mute", false);
        var icon = muted ? MUTED () : out_icon (v);
        if ("bluez" in s.get_string_member_with_default ("name", ""))
            icon += ((unichar) 0xF00AF).to_string ();
        var mic_muted = !src.is_null () && src.get_object ().get_boolean_member_with_default ("mute", false);
        var text = (muted ? "Muted" : @"$v%") + (mic_muted ? "  " + MIC_OFF () : "");
        return {icon, text, muted ? "muted" : ""};
    }

    /* The bar: show (view ()) now and on every sink/source/server event. */
    public void run (Common.Show show) throws Error {
        Common.watch ({"pactl", "subscribe"}, () => show (view ()),
                      (text) => "sink" in text || "source" in text || "server" in text, -1, 0.05);
    }

#if AUDIO_MAIN
    int main (string[] args) {
        Common.command (args, DOC);
        Common.print_view (view ());
        return 0;
    }
#endif
}
