/* ICC files for the checks, made here (data-test, settings2-test): a header, a list of
 * tags and their data, as the ICC specification lays them out. */
namespace IccLib {
    void put32 (ByteArray b, uint32 n) {
        b.append ({(uint8) (n >> 24), (uint8) (n >> 16), (uint8) (n >> 8), (uint8) n});
    }

    void put16 (ByteArray b, uint n) {
        b.append ({(uint8) (n >> 8), (uint8) n});
    }

    /* A name as ICC 2 has it (desc), or ICC 4 (mluc): German first, then English. */
    ByteArray desc (string name, bool v4) {
        var b = new ByteArray ();
        if (!v4) {
            b.append ("desc\0\0\0\0".data[0:8]);
            put32 (b, name.length + 1);
            b.append (name.data);
            b.append (new uint8[79]);   // its NUL, and the Unicode and Mac names it leaves out
            return b;
        }
        b.append ("mluc\0\0\0\0".data[0:8]);
        put32 (b, 2);
        put32 (b, 12);
        string[] texts = {"Bildschirm", name};
        string[] langs = {"deDE", "enUS"};
        var at = 16 + 24;
        for (var i = 0; i < 2; i++) {
            b.append (langs[i].data);
            put32 (b, 2 * texts[i].char_count ());
            put32 (b, at);
            at += 2 * texts[i].char_count ();
        }
        foreach (var t in texts) {
            unichar c;
            for (var i = 0; t.get_next_char (ref i, out c);)
                put16 (b, (uint) c);
        }
        return b;
    }

    /* kind: the file's class ("mntr": a screen's); space: its colours; without: a tag
     * that's left out; vcgt: its calibration curves. */
    public uint8[] make (string name, bool v4 = true, string kind = "mntr", string space = "RGB ", string without = "",
                         ByteArray? vcgt = null) {
        string[] names = {"desc", "rXYZ", "gXYZ", "bXYZ", "rTRC", "gTRC", "bTRC", "vcgt"};
        var list = new ByteArray ();
        var data = new ByteArray ();
        var count = 0;
        foreach (var n in names)
            if (n != without && (n != "vcgt" || vcgt != null))
                count++;
        foreach (var n in names) {
            if (n == without || n == "vcgt" && vcgt == null)
                continue;
            var tag = new ByteArray ();
            if (n == "desc") {
                tag = desc (name, v4);
            } else if (n == "vcgt") {
                tag = vcgt;
            } else if (n.has_suffix ("XYZ")) {
                tag.append ("XYZ \0\0\0\0".data[0:8]);
                tag.append (new uint8[12]);
            } else {
                tag.append ("curv\0\0\0\0".data[0:8]);
                put32 (tag, 0);
            }
            list.append (n.data);
            put32 (list, 128 + 4 + 12 * count + data.len);
            put32 (list, tag.len);
            data.append (tag.data);
            while (data.len % 4 != 0)
                data.append ({0});
        }
        var file = new ByteArray ();
        put32 (file, 128 + 4 + list.len + data.len);
        file.append (new uint8[8]);
        file.append (kind.data);
        file.append (space.data);
        file.append ("XYZ ".data);
        file.append (new uint8[12]);
        file.append ("acsp".data);
        file.append (new uint8[88]);
        put32 (file, count);
        file.append (list.data);
        file.append (data.data);
        return file.data;
    }
}
