/* tools/template.vala — the language of hyppuccin's templates (*.tmpl), for rice
 * (rice.vala): Jinja2's, as much of it as the templates use, with rice's settings.
 *
 *   <% statement %>   if / elif / else, for (unpacking, else, loop.index …), set, macro
 *   <# comment #>     left out
 *   {{ value }}       written as text: 3, 2.5, True, None, [1, 'a'], {'k': 1}
 *
 * A "-" at a tag's edge (<%- … -%>) takes the whitespace on that side away, as in
 * Jinja; the template's last newline stays (keep_trailing_newline); nothing is
 * escaped (autoescape off); a name that isn't there is an error (StrictUndefined)
 * that names it and its line. A value does what the same one does in Jinja, whose
 * values are Python's: 7 // 2 is 3, 1 / 2 is 0.5, "ab"[0] is "a", round goes to the even
 * one at a tie. A whole number past int64 is an error, never a wrong number.
 *
 * Values: None, Bool, Int, Float, Str, List, Tuple, Dict, Function (a Vala delegate).
 * The code that gives a template its context (rice) adds kinds of its own by
 * subclassing them (rice's Color is a Str, its NS a Dict); from_json () turns plain
 * data (a table Toml read) into values. */
namespace Template {
    public errordomain Error {
        SYNTAX,         // the template doesn't read
        ASSERTION,      // no such filter or test
        UNDEFINED,      // a name, attribute or item that isn't there
        TYPE,           // a value of the wrong kind
        VALUE,          // the right kind, but not one that works
        ZERO_DIVISION,
        OVERFLOW        // a number too big
    }

    // ── Text and numbers ──────────────────────────────────────

    /* whether a character is white space, Unicode's too */
    public bool py_isspace (unichar c) {
        if (c == ' ' || (c >= '\t' && c <= '\r') || (c >= 0x1c && c <= 0x1f) || c == 0x85 || c == 0xa0)
            return true;
        return c > 0x7f && c.isspace ();
    }

    /* a text's characters: [i] counts them, not bytes */
    unichar[] chars_of (string s) {
        unichar[] cs = {};
        int i = 0;
        unichar c;
        while (s.get_next_char (ref i, out c))
            cs += c;
        return cs;
    }

    string from_chars (unichar[] cs, int start, int end) {
        var b = new StringBuilder ();
        for (var i = start; i < end; i++)
            b.append_unichar (cs[i]);
        return b.str;
    }

    bool in_chars (unichar c, unichar[]? set) {
        if (set == null)
            return py_isspace (c);
        foreach (var x in set)
            if (x == c)
                return true;
        return false;
    }

    /* s without the `chars` (null: whitespace) at its left end, its right end, or both */
    public string py_strip (string s, bool left, bool right, string? chars = null) {
        var cs = chars_of (s);
        unichar[]? set = chars == null ? null : chars_of (chars);
        int start = 0, end = cs.length;
        while (left && start < end && in_chars (cs[start], set))
            start++;
        while (right && end > start && in_chars (cs[end - 1], set))
            end--;
        return from_chars (cs, start, end);
    }

    /* A double in C's printf format (%.3f, %g, %08.2e …), always with a "." */
    public string fmt_double (string format, double d) {
        var text = "";
        var room = 2048;
        do {   // a width or a precision asks for as much as it likes
            var buf = new char[room];
            text = d.format (buf, format);
            room *= 2;
        } while (text.length >= room / 2 - 1 && room < 1 << 24);
        return text;
    }

    /* x rounded to n digits (n < 0: to tens, hundreds …), from its exact value, a tie to even */
    public double py_round (double x, int64 n) {
        if (!x.is_finite () || x == 0 || n > 323)
            return x;
        if (n < -308)
            return 0.0 * x;
        if (n >= 0)
            return double.parse (fmt_double ("%%.%df".printf ((int) n), x));
        // to tens, hundreds …: round x's exact decimal digits by hand
        var exact = fmt_double ("%.1100f", Math.fabs (x));
        var dot = exact.index_of_char ('.');
        var whole = exact.substring (0, dot);
        var frac = exact.substring (dot + 1);
        var k = (int) (-n);
        string head, tail;
        if (whole.length > k) {
            head = whole.substring (0, whole.length - k);
            tail = whole.substring (whole.length - k) + frac;
        } else {
            head = "0";
            tail = string.nfill (k - whole.length, '0') + whole + frac;
        }
        var up = false;
        if (tail[0] > '5') {
            up = true;
        } else if (tail[0] == '5') {
            var rest = tail.substring (1);
            up = rest.replace ("0", "") != "" || (head[head.length - 1] - '0') % 2 == 1;
        }
        var r = double.parse (head + "e%d".printf (k));
        if (up)
            r = double.parse (add_one (head) + "e%d".printf (k));
        return x < 0 ? -r : r;
    }

    string add_one (string digits) {
        var out_digits = "";
        var carry = 1;
        for (var i = digits.length - 1; i >= 0; i--) {
            var d = (digits[i] - '0') + carry;
            carry = d / 10;
            out_digits = ((char) ('0' + d % 10)).to_string () + out_digits;
        }
        return carry > 0 ? "1" + out_digits : out_digits;
    }

    [CCode (cname = "__builtin_add_overflow", cheader_filename = "glib.h")]
    extern bool add_overflow (int64 a, int64 b, out int64 r);
    [CCode (cname = "__builtin_sub_overflow", cheader_filename = "glib.h")]
    extern bool sub_overflow (int64 a, int64 b, out int64 r);
    [CCode (cname = "__builtin_mul_overflow", cheader_filename = "glib.h")]
    extern bool mul_overflow (int64 a, int64 b, out int64 r);

    Error too_big (string number) {
        return new Error.OVERFLOW ("a number too big: %s".printf (number));
    }

    /* a float's whole part, or the error that says why it has none */
    int64 whole (double x) throws Error {
        if (x.is_nan ())
            throw new Error.VALUE ("cannot convert float NaN to integer");
        if (x.is_infinity () != 0)
            throw new Error.OVERFLOW ("cannot convert float infinity to integer");
        if (x < -9223372036854775808.0 || x >= 9223372036854775808.0)
            throw too_big (Common.float_repr (x));
        return (int64) x;
    }

    /* a float rounded to a whole number, a tie to even */
    public int64 round_int (double x) throws Error {
        return whole (Math.rint (x));
    }

    /* text as a whole number (spaces around it, a sign, 0x, 1_000): false if it isn't one, or
     * is past int64 (then past is true). radix 0: what its prefix says */
    public bool parse_int (string text, int radix, out int64 result, out bool past = null) {
        result = 0;
        past = false;
        var s = py_strip (text, true, true).down ();
        var i = 0;
        var neg = false;
        if (s.length > 0 && (s[0] == '+' || s[0] == '-')) {
            neg = s[0] == '-';
            i = 1;
        }
        var prefixed = false;
        if (s.length >= i + 2 && s[i] == '0') {
            var p = s[i + 1];
            if ((p == 'x' && (radix == 16 || radix == 0)) || (p == 'o' && (radix == 8 || radix == 0))
                || (p == 'b' && (radix == 2 || radix == 0))) {
                if (radix == 0)
                    radix = p == 'x' ? 16 : p == 'o' ? 8 : 2;
                i += 2;
                prefixed = true;
            }
        }
        if (radix == 0) {
            radix = 10;
            if (s.length > i + 1 && s[i] == '0') {   // radix 0 takes no leading zero but 0 itself
                for (var j = i; j < s.length; j++)
                    if (s[j] != '0' && s[j] != '_')
                        return false;
            }
        }
        if (i >= s.length)
            return false;
        int64 v = 0;
        var over = false;
        var last_digit = prefixed;   // after a prefix, one _ may come first
        var any = false;
        for (; i < s.length; i++) {
            var c = s[i];
            if (c == '_') {
                if (!last_digit)
                    return false;
                last_digit = false;
                continue;
            }
            int d;
            if (c >= '0' && c <= '9')
                d = c - '0';
            else if (c >= 'a' && c <= 'z')
                d = c - 'a' + 10;
            else
                return false;
            if (d >= radix)
                return false;
            if (mul_overflow (v, radix, out v) || (neg ? sub_overflow (v, d, out v) : add_overflow (v, d, out v))) {
                over = true;   // too big, if the rest of it is a number too
                v = 0;
            }
            last_digit = true;
            any = true;
        }
        if (!any || !last_digit)
            return false;
        past = over;
        if (over)
            return false;
        result = v;
        return true;
    }

    /* text as a float (inf and nan too): false if it isn't one */
    public bool parse_float (string text, out double result) {
        result = 0;
        var s = py_strip (text, true, true);
        var low = s.down ();
        var sign = 1.0;
        var body = low;
        if (body.has_prefix ("+") || body.has_prefix ("-")) {
            sign = body[0] == '-' ? -1.0 : 1.0;
            body = body.substring (1);
        }
        if (body == "inf" || body == "infinity") {
            result = sign * double.INFINITY;
            return true;
        }
        if (body == "nan") {
            result = double.NAN;
            return true;
        }
        try {
            var re = new Regex ("^[+-]?((\\d(_?\\d)*)(\\.(\\d(_?\\d)*)?)?|\\.\\d(_?\\d)*)([eE][+-]?\\d(_?\\d)*)?$");
            if (!re.match (s))
                return false;
        } catch (RegexError e) {
            return false;
        }
        result = double.parse (s.replace ("_", ""));
        return true;
    }

    /* a // b and a % b, rounding down: -7 // 2 is -4, -7 % 2 is 1 (b == -1 apart: the lowest
     * int64 divided by it stops the program) */
    public int64 floor_div (int64 a, int64 b) {
        var q = a / b;
        if ((a % b != 0) && ((a < 0) != (b < 0)))
            q--;
        return q;
    }

    public int64 floor_mod (int64 a, int64 b) {
        if (b == -1)
            return 0;
        var m = a % b;
        if (m != 0 && ((m < 0) != (b < 0)))
            m += b;
        return m;
    }

    double float_floor_div (double vx, double wx) {
        var mod = Math.fmod (vx, wx);
        var div = (vx - mod) / wx;
        if (mod != 0 && ((wx < 0) != (mod < 0)))
            div -= 1.0;
        if (div != 0) {
            var floordiv = Math.floor (div);
            if (div - floordiv > 0.5)
                floordiv += 1.0;
            return floordiv;
        }
        return Math.copysign (0.0, vx / wx);
    }

    double float_mod (double vx, double wx) {
        var mod = Math.fmod (vx, wx);
        if (mod != 0) {
            if ((wx < 0) != (mod < 0))
                mod += wx;
        } else {
            mod = Math.copysign (0.0, wx);
        }
        return mod;
    }

    // ── JSON ──────────────────────────────────────────────────

    /* A text as a JSON string (ensure_ascii: everything past ~ as \uXXXX) */
    public string json_string (string s, bool ensure_ascii = true) {
        var b = new StringBuilder ("\"");
        int i = 0;
        unichar c;
        while (s.get_next_char (ref i, out c)) {
            switch (c) {
            case '"': b.append ("\\\""); break;
            case '\\': b.append ("\\\\"); break;
            case '\n': b.append ("\\n"); break;
            case '\r': b.append ("\\r"); break;
            case '\t': b.append ("\\t"); break;
            case '\b': b.append ("\\b"); break;
            case '\f': b.append ("\\f"); break;
            default:
                if (c < 0x20 || (ensure_ascii && c > 0x7e && c < 0x10000)) {
                    b.append ("\\u%04x".printf ((uint) c));
                } else if (ensure_ascii && c >= 0x10000) {
                    var v = c - 0x10000;
                    b.append ("\\u%04x\\u%04x".printf ((uint) (0xd800 | (v >> 10)), (uint) (0xdc00 | (v & 0x3ff))));
                } else {
                    b.append_unichar (c);
                }
                break;
            }
        }
        b.append_c ('"');
        return b.str;
    }

    string json_float (double d) {
        if (d.is_nan ())
            return "NaN";
        if (d.is_infinity () != 0)
            return d > 0 ? "Infinity" : "-Infinity";
        return Common.float_repr (d);
    }

    /* A value as JSON; indent < 0: all on one line */
    public string json_dumps (Value v, bool ensure_ascii = true, bool sort_keys = false, int indent = -1)
            throws Error {
        var b = new StringBuilder ();
        json_write (b, v, ensure_ascii, sort_keys, indent, 0);
        return b.str;
    }

    void json_write (StringBuilder b, Value v, bool ascii, bool sort, int indent, int level) throws Error {
        v.check ();
        if (v is None) {
            b.append ("null");
        } else if (v is Bool) {
            b.append (((Bool) v).v != 0 ? "true" : "false");
        } else if (v is Int) {
            b.append (((Int) v).v.to_string ());
        } else if (v is Float) {
            b.append (json_float (((Float) v).v));
        } else if (v is Str) {
            b.append (json_string (((Str) v).v, ascii));
        } else if (v is List) {
            var items = ((List) v).items;
            if (items.length == 0) {
                b.append ("[]");
                return;
            }
            b.append_c ('[');
            for (var i = 0; i < items.length; i++) {
                json_sep (b, i, indent, level + 1);
                json_write (b, items[i], ascii, sort, indent, level + 1);
            }
            json_close (b, indent, level);
            b.append_c (']');
        } else if (v is Dict) {
            var d = (Dict) v;
            if (d.keys.length == 0) {
                b.append ("{}");
                return;
            }
            int[] idx = new int[d.keys.length];
            for (var i = 0; i < idx.length; i++)
                idx[i] = i;
            if (sort)
                sort_indices (idx, d.keys);
            b.append_c ('{');
            for (var n = 0; n < idx.length; n++) {
                var key = d.keys[idx[n]];
                string text;
                if (key is Str)
                    text = ((Str) key).v;
                else if (key is Bool)
                    text = ((Bool) key).v != 0 ? "true" : "false";
                else if (key is Int)
                    text = ((Int) key).v.to_string ();
                else if (key is Float)
                    text = json_float (((Float) key).v);
                else if (key is None)
                    text = "null";
                else
                    throw new Error.TYPE ("keys must be str, int, float, bool or None, not %s".printf (key.type_name ()));
                json_sep (b, n, indent, level + 1);
                b.append (json_string (text, ascii));
                b.append (": ");
                json_write (b, d.values[idx[n]], ascii, sort, indent, level + 1);
            }
            json_close (b, indent, level);
            b.append_c ('}');
        } else {
            throw new Error.TYPE ("Object of type %s is not JSON serializable".printf (v.type_name ()));
        }
    }

    void json_sep (StringBuilder b, int n, int indent, int level) {
        if (indent >= 0) {
            if (n > 0)
                b.append_c (',');
            b.append_c ('\n');
            b.append (string.nfill (indent * level, ' '));
        } else if (n > 0) {
            b.append (", ");
        }
    }

    void json_close (StringBuilder b, int indent, int level) {
        if (indent >= 0) {
            b.append_c ('\n');
            b.append (string.nfill (indent * level, ' '));
        }
    }

    /* idx sorted by keys[idx] (insertion sort: the dicts are small, and it must be stable) */
    void sort_indices (int[] idx, GenericArray<Value> keys) throws Error {
        for (var i = 1; i < idx.length; i++) {
            var x = idx[i];
            var j = i - 1;
            while (j >= 0 && compare (keys[x], keys[idx[j]], "<")) {
                idx[j + 1] = idx[j];
                j--;
            }
            idx[j + 1] = x;
        }
    }

    // ── % formatting ──────────────────────────────────────────

    string pad (string body, int width, bool left) {
        var n = body.char_count ();
        if (width <= n)
            return body;
        var room = string.nfill (width - (int) n, ' ');
        return left ? body + room : room + body;
    }

    string int_text (int64 v, char conv, string flags, int width, int prec) {
        var neg = v < 0;
        uint64 u = neg ? (uint64) (-(v + 1)) + 1 : (uint64) v;
        string digits;
        switch (conv) {
        case 'x': digits = "%llx".printf (u); break;
        case 'X': digits = "%llX".printf (u); break;
        case 'o': digits = "%llo".printf (u); break;
        default: digits = "%llu".printf (u); break;
        }
        if (prec > digits.length)
            digits = string.nfill (prec - digits.length, '0') + digits;
        var prefix = "";
        if ("#" in flags)
            prefix = conv == 'x' ? "0x" : conv == 'X' ? "0X" : conv == 'o' ? "0o" : "";
        var sign = neg ? "-" : "+" in flags ? "+" : " " in flags ? " " : "";
        var body = sign + prefix + digits;
        if (width > body.length) {
            if ("-" in flags)
                return body + string.nfill (width - body.length, ' ');
            if ("0" in flags)
                return sign + prefix + string.nfill (width - body.length, '0') + digits;
            return string.nfill (width - body.length, ' ') + body;
        }
        return body;
    }

    /* text % args, printf-style formatting (args: a Tuple, a Dict for %(name)s,
     * or one value) */
    public string percent_format (string fmt, Value args) throws Error {
        args.check ();
        Value[] list = {};
        Dict? mapping = null;
        if (args is Tuple) {
            foreach (var x in ((Tuple) args).items.data)
                list += x;
        } else {
            list += args;
            if (args is Dict)
                mapping = (Dict) args;
        }
        var next = 0;
        var used_mapping = false;
        var b = new StringBuilder ();
        var n = fmt.length;
        var i = 0;
        while (i < n) {
            var pct = fmt.index_of_char ('%', i);
            if (pct < 0) {
                b.append (fmt.substring (i));
                break;
            }
            b.append (fmt.substring (i, pct - i));
            i = pct + 1;
            if (i >= n)
                throw new Error.VALUE ("incomplete format");
            Value? arg = null;
            if (fmt[i] == '(') {
                if (mapping == null)
                    throw new Error.TYPE ("format requires a mapping");
                var depth = 1;
                var start = i + 1;
                i++;
                while (i < n && depth > 0) {
                    if (fmt[i] == '(')
                        depth++;
                    else if (fmt[i] == ')')
                        depth--;
                    i++;
                }
                if (depth > 0)
                    throw new Error.VALUE ("incomplete format key");
                var key = fmt.substring (start, i - 1 - start);
                arg = mapping.lookup (new Str (key));
                if (arg == null)
                    throw new Error.UNDEFINED ("'%s'".printf (key));
                used_mapping = true;
            }
            var flags = "";
            while (i < n && "-+ #0".index_of_char (fmt[i]) >= 0) {
                flags += fmt[i].to_string ();
                i++;
            }
            var width = -1;
            if (i < n && fmt[i] == '*') {
                width = (int) take_int (list, ref next, "* wants int");
                if (width < 0) {
                    flags += "-";
                    width = -width;
                }
                i++;
            } else {
                var w0 = i;
                while (i < n && fmt[i].isdigit ())
                    i++;
                if (i > w0)
                    width = int.parse (fmt.substring (w0, i - w0));
            }
            var prec = -1;
            if (i < n && fmt[i] == '.') {
                i++;
                if (i < n && fmt[i] == '*') {
                    prec = (int) take_int (list, ref next, "* wants int");
                    i++;
                } else {
                    var p0 = i;
                    while (i < n && fmt[i].isdigit ())
                        i++;
                    prec = i > p0 ? int.parse (fmt.substring (p0, i - p0)) : 0;
                }
            }
            while (i < n && (fmt[i] == 'h' || fmt[i] == 'l' || fmt[i] == 'L'))
                i++;
            if (i >= n)
                throw new Error.VALUE ("incomplete format");
            var conv = fmt[i];
            i++;
            if (conv == '%') {
                b.append_c ('%');
                continue;
            }
            if (arg == null) {
                if (next >= list.length)
                    throw new Error.TYPE ("not enough arguments for format string");
                arg = list[next++];
            }
            arg.check ();
            var left = "-" in flags;
            switch (conv) {
            case 's':
            case 'r':
            case 'a':
                var text = conv == 's' ? arg.str () : conv == 'r' ? arg.repr () : ascii_repr (arg.repr ());
                if (prec >= 0 && text.char_count () > prec)
                    text = text.substring (0, text.index_of_nth_char (prec));
                b.append (pad (text, width, left));
                break;
            case 'c':
                string ch;
                if (arg is Str) {
                    var s = ((Str) arg).v;
                    if (s.char_count () != 1)
                        throw new Error.TYPE ("%%c requires an int or a unicode character, not a string of length %ld".printf (s.char_count ()));
                    ch = s;
                } else if (arg is Int) {
                    var code = ((Int) arg).v;
                    if (code < 0 || code >= 0x110000)
                        throw new Error.OVERFLOW ("%%c arg not in range(0x110000)");
                    ch = ((unichar) code).to_string ();
                } else {
                    throw new Error.TYPE ("%%c requires an int or a unicode character, not %s".printf (arg.type_name ()));
                }
                b.append (pad (ch, width, left));
                break;
            case 'd':
            case 'i':
            case 'u':
                int64 v;
                if (arg is Int) {
                    v = ((Int) arg).v;
                } else if (arg is Float) {
                    v = whole (((Float) arg).v);
                } else {
                    throw new Error.TYPE ("%%%c format: a real number is required, not %s".printf (conv, arg.type_name ()));
                }
                b.append (int_text (v, 'd', flags, width, prec));
                break;
            case 'x':
            case 'X':
            case 'o':
                if (!(arg is Int))
                    throw new Error.TYPE ("%%%c format: an integer is required, not %s".printf (conv, arg.type_name ()));
                b.append (int_text (((Int) arg).v, conv, flags, width, prec));
                break;
            case 'e':
            case 'E':
            case 'f':
            case 'F':
            case 'g':
            case 'G':
                double d;
                if (arg is Int)
                    d = (double) ((Int) arg).v;
                else if (arg is Float)
                    d = ((Float) arg).v;
                else
                    throw new Error.TYPE ("must be real number, not %s".printf (arg.type_name ()));
                var spec = "%" + flags + (width >= 0 ? width.to_string () : "")
                           + (prec >= 0 ? "." + prec.to_string () : "") + conv.to_string ();
                b.append (fmt_double (spec, d));
                break;
            default:
                throw new Error.VALUE ("unsupported format character '%c' (0x%x) at index %d".printf (conv, conv, i - 1));
            }
        }
        if (next < list.length && !used_mapping && mapping == null)
            throw new Error.TYPE ("not all arguments converted during string formatting");
        return b.str;
    }

    int64 take_int (Value[] list, ref int next, string why) throws Error {
        if (next >= list.length)
            throw new Error.TYPE ("not enough arguments for format string");
        var v = list[next++];
        if (!(v is Int))
            throw new Error.TYPE (why);
        return ((Int) v).v;
    }

    string ascii_repr (string text) {
        var b = new StringBuilder ();
        int i = 0;
        unichar c;
        while (text.get_next_char (ref i, out c)) {
            if (c < 0x80)
                b.append_unichar (c);
            else if (c <= 0xff)
                b.append ("\\x%02x".printf ((uint) c));
            else if (c <= 0xffff)
                b.append ("\\u%04x".printf ((uint) c));
            else
                b.append ("\\U%08x".printf ((uint) c));
        }
        return b.str;
    }

    /* a text in quotes, with what doesn't print as an escape: as a list shows it */
    public string str_repr (string s) {
        return Toml.py_repr (s);
    }

    // ── Values ────────────────────────────────────────────────

    /* A template's value. Each kind answers for itself: its text, its text inside a list,
     * truth, attributes, items, iteration, length and call. attr () and item () say
     * null when there's no such one (Jinja then tries the other, then it's undefined). */
    public abstract class Value : Object {
        /* the kind's name, as messages give it: int, str, dict, Color … */
        public abstract string type_name ();
        /* builtins, or __main__ for rice's own kinds: object_type () says it */
        public virtual string module () {
            return "builtins";
        }
        public virtual string str () throws Error {
            return repr ();
        }
        public abstract string repr () throws Error;
        public virtual bool truth () throws Error {
            return true;
        }
        public virtual Value? attr (string name) throws Error {
            return null;
        }
        public virtual Value? item (Value key) throws Error {
            return null;
        }
        public virtual GenericArray<Value> iter () throws Error {
            throw new Error.TYPE ("'%s' object is not iterable".printf (type_name ()));
        }
        public virtual int64 len () throws Error {
            throw new Error.TYPE ("object of type '%s' has no len()".printf (type_name ()));
        }
        public virtual bool contains (Value v) throws Error {
            throw new Error.TYPE ("argument of type '%s' is not a container or iterable".printf (type_name ()));
        }
        public virtual Value call (Args args) throws Error {
            throw new Error.TYPE ("'%s' object is not callable".printf (type_name ()));
        }
        /* throws if this is an undefined value */
        public virtual void check () throws Error {
        }
        /* the kind, as "has no attribute" names it: "dict object", "__main__.NS object" */
        public string object_type () {
            return module () == "builtins" ? type_name () + " object" : "%s.%s object".printf (module (), type_name ());
        }
        /* str () that never throws, for code that supplies or reads values */
        public string to_text () {
            try {
                return str ();
            } catch (Error e) {
                return "";
            }
        }
    }

    /* A name, attribute or item that isn't there. Anything done with it is the error that
     * says so (StrictUndefined); only `is defined` and the default filter may look. A
     * lenient one (an inline if without its else, which Jinja always makes lenient)
     * writes as "", is false and empty. */
    public class Undefined : Value {
        public string message;
        public bool strict;

        public Undefined (string message, bool strict = true) {
            this.message = message;
            this.strict = strict;
        }
        public override string type_name () {
            return strict ? "StrictUndefined" : "Undefined";
        }
        public Error error () {
            return new Error.UNDEFINED (message);
        }
        public override void check () throws Error {
            if (strict)
                throw error ();
        }
        public override string str () throws Error {
            check ();
            return "";
        }
        public override string repr () throws Error {
            check ();
            return "Undefined";
        }
        public override bool truth () throws Error {
            check ();
            return false;
        }
        public override Value? attr (string name) throws Error {
            throw error ();
        }
        public override Value? item (Value key) throws Error {
            throw error ();
        }
        public override GenericArray<Value> iter () throws Error {
            check ();
            return new GenericArray<Value> ();
        }
        public override int64 len () throws Error {
            check ();
            return 0;
        }
        public override bool contains (Value v) throws Error {
            check ();
            return false;
        }
        public override Value call (Args args) throws Error {
            throw error ();
        }
    }

    public class None : Value {
        public override string type_name () {
            return "NoneType";
        }
        public override string repr () throws Error {
            return "None";
        }
        public override bool truth () throws Error {
            return false;
        }
    }

    public class Int : Value {
        public int64 v;

        public Int (int64 v) {
            this.v = v;
        }
        public override string type_name () {
            return "int";
        }
        public override string repr () throws Error {
            return v.to_string ();
        }
        public override bool truth () throws Error {
            return v != 0;
        }
    }

    /* True and False: ints too (True + 1 is 2) */
    public class Bool : Int {
        public Bool (bool b) {
            base (b ? 1 : 0);
        }
        public override string type_name () {
            return "bool";
        }
        public override string repr () throws Error {
            return v != 0 ? "True" : "False";
        }
    }

    public class Float : Value {
        public double v;

        public Float (double v) {
            this.v = v;
        }
        public override string type_name () {
            return "float";
        }
        public override string repr () throws Error {
            return Common.float_repr (v);
        }
        public override bool truth () throws Error {
            return v != 0;
        }
    }

    public class Str : Value {
        public string v;

        public Str (string v) {
            this.v = v;
        }
        public override string type_name () {
            return "str";
        }
        public override string str () throws Error {
            return v;
        }
        public override string repr () throws Error {
            return str_repr (v);
        }
        public override bool truth () throws Error {
            return v != "";
        }
        public override int64 len () throws Error {
            return v.char_count ();
        }
        public override GenericArray<Value> iter () throws Error {
            var out_items = new GenericArray<Value> ();
            int i = 0;
            unichar c;
            while (v.get_next_char (ref i, out c))
                out_items.add (new Str (c.to_string ()));
            return out_items;
        }
        public override bool contains (Value x) throws Error {
            x.check ();
            if (!(x is Str))
                throw new Error.TYPE ("'in <string>' requires string as left operand, not %s".printf (x.type_name ()));
            return v.contains (((Str) x).v);
        }
        public override Value? item (Value key) throws Error {
            var cs = chars_of (v);
            if (key is Slice) {
                var b = new StringBuilder ();
                foreach (var i in ((Slice) key).indices (cs.length))
                    b.append_unichar (cs[i]);
                return new Str (b.str);
            }
            if (!(key is Int))
                return null;
            var i = ((Int) key).v;
            if (i < 0)
                i += cs.length;
            if (i < 0 || i >= cs.length)
                return null;
            return new Str (cs[i].to_string ());
        }
        public override Value? attr (string name) throws Error {
            switch (name) {
            case "ljust":
            case "rjust":
            case "center":
                return new Function (name, (a) => {
                    a.limit (name, 2);
                    var w = a.need_int (0, name);
                    unichar fill = ' ';
                    var f = a.get (1);
                    if (f != null) {
                        if (!(f is Str) || ((Str) f).v.char_count () != 1)
                            throw new Error.TYPE ("The fill character must be exactly one character long");
                        fill = ((Str) f).v.get_char ();
                    }
                    var n = v.char_count ();
                    if (w <= n)
                        return new Str (v);
                    var room = (int) (w - n);
                    int lpad = name == "ljust" ? 0 : name == "rjust" ? room : room / 2 + (room & (int) w & 1);
                    return new Str (fill_text (fill, lpad) + v + fill_text (fill, room - lpad));
                });
            case "upper":
                return new Function (name, (a) => { a.limit (name, 0); return new Str (v.up ()); });
            case "lower":
                return new Function (name, (a) => { a.limit (name, 0); return new Str (v.down ()); });
            case "strip":
            case "lstrip":
            case "rstrip":
                return new Function (name, (a) => {
                    a.limit (name, 1);
                    var c = a.get (0);
                    string? chars = c == null || (c is None) ? null : a.need_str (0, name);
                    return new Str (py_strip (v, name != "rstrip", name != "lstrip", chars));
                });
            case "startswith":
            case "endswith":
                return new Function (name, (a) => {
                    a.limit (name, 1);
                    var x = a.get (0);
                    if (x == null)
                        throw new Error.TYPE ("%s() takes at least 1 argument (0 given)".printf (name));
                    Value[] options = {};
                    if (x is Tuple) {
                        foreach (var o in ((Tuple) x).items.data)
                            options += o;
                    } else {
                        options += x;
                    }
                    foreach (var o in options) {
                        if (!(o is Str))
                            throw new Error.TYPE ("%s first arg must be str or a tuple of str, not %s".printf (name, o.type_name ()));
                        if (name == "startswith" ? v.has_prefix (((Str) o).v) : v.has_suffix (((Str) o).v))
                            return new Bool (true);
                    }
                    return new Bool (false);
                });
            case "replace":
                return new Function (name, (a) => {
                    a.limit (name, 3, {"count"});
                    var count = a.get (2, "count");
                    return new Str (py_replace (v, a.need_str (0, name), a.need_str (1, name),
                                                count == null ? -1 : a.need_int (2, name, "count")));
                });
            case "split":
                return new Function (name, (a) => {
                    a.limit (name, 2, {"sep", "maxsplit"});
                    var sep = a.get (0, "sep");
                    var max = a.get (1, "maxsplit");
                    return py_split (v, sep == null || (sep is None) ? null : a.need_str (0, name, "sep"),
                                     max == null ? -1 : a.need_int (1, name, "maxsplit"));
                });
            case "join":
                return new Function (name, (a) => {
                    a.limit (name, 1);
                    var x = a.get (0);
                    if (x == null)
                        throw new Error.TYPE ("str.join() takes exactly one argument (0 given)");
                    var parts = x.iter ();
                    var b = new StringBuilder ();
                    for (var i = 0; i < parts.length; i++) {
                        if (!(parts[i] is Str))
                            throw new Error.TYPE ("sequence item %d: expected str instance, %s found".printf (i, parts[i].type_name ()));
                        if (i > 0)
                            b.append (v);
                        b.append (((Str) parts[i]).v);
                    }
                    return new Str (b.str);
                });
            }
            return null;
        }
    }

    string fill_text (unichar c, int n) {
        var b = new StringBuilder ();
        for (var i = 0; i < n; i++)
            b.append_unichar (c);
        return b.str;
    }

    /* the first `count` olds (-1: every one) made new_text */
    public string py_replace (string s, string old, string new_text, int64 count = -1) {
        if (count == 0)
            return s;
        var b = new StringBuilder ();
        if (old == "") {   // between every character, and at both ends
            int i = 0, done = 0;
            unichar c;
            b.append (new_text);
            done++;
            while (s.get_next_char (ref i, out c)) {
                b.append_unichar (c);
                if (count < 0 || done < count) {
                    b.append (new_text);
                    done++;
                }
            }
            return b.str;
        }
        int pos = 0, n = 0;
        while (count < 0 || n < count) {
            var at = s.index_of (old, pos);
            if (at < 0)
                break;
            b.append (s.substring (pos, at - pos));
            b.append (new_text);
            pos = at + old.length;
            n++;
        }
        b.append (s.substring (pos));
        return b.str;
    }

    List py_split (string s, string? sep, int64 max) throws Error {
        var out_list = new List ();
        if (sep == null) {
            var cs = chars_of (s);
            var i = 0;
            int64 n = 0;
            while (true) {
                while (i < cs.length && py_isspace (cs[i]))
                    i++;
                if (i >= cs.length)
                    break;
                if (max >= 0 && n >= max) {   // the rest as it is, spaces at its end too
                    out_list.items.add (new Str (from_chars (cs, i, cs.length)));
                    break;
                }
                var start = i;
                while (i < cs.length && !py_isspace (cs[i]))
                    i++;
                out_list.items.add (new Str (from_chars (cs, start, i)));
                n++;
            }
            return out_list;
        }
        if (sep == "")
            throw new Error.VALUE ("empty separator");
        int pos = 0;
        int64 n = 0;
        while (max < 0 || n < max) {
            var at = s.index_of (sep, pos);
            if (at < 0)
                break;
            out_list.items.add (new Str (s.substring (pos, at - pos)));
            pos = at + sep.length;
            n++;
        }
        out_list.items.add (new Str (s.substring (pos)));
        return out_list;
    }

    /* x[start:stop:step] */
    public class Slice : Value {
        public Value start;
        public Value stop;
        public Value step;

        public Slice (Value start, Value stop, Value step) {
            this.start = start;
            this.stop = stop;
            this.step = step;
        }
        public override string type_name () {
            return "slice";
        }
        public override string repr () throws Error {
            return "slice(%s, %s, %s)".printf (start.repr (), stop.repr (), step.repr ());
        }
        int64 bound (Value v, int64 dflt, int64 len, int64 lo, int64 hi) throws Error {
            if (v is None)
                return dflt;
            if (!(v is Int))
                throw new Error.TYPE ("slice indices must be integers or None or have an __index__ method");
            var i = ((Int) v).v;
            if (i < 0)
                i += len;
            return i < lo ? lo : i > hi ? hi : i;
        }
        /* the indices it takes from a sequence of `len` */
        public int[] indices (int len) throws Error {
            int64 st = 1;
            if (!(step is None)) {
                if (!(step is Int))
                    throw new Error.TYPE ("slice indices must be integers or None or have an __index__ method");
                st = ((Int) step).v;
                if (st == 0)
                    throw new Error.VALUE ("slice step cannot be zero");
            }
            int[] out_idx = {};
            if (st > 0) {
                var a = bound (start, 0, len, 0, len);
                var z = bound (stop, len, len, 0, len);
                for (var i = a; i < z;) {
                    out_idx += (int) i;
                    if (add_overflow (i, st, out i))
                        break;
                }
            } else {
                var a = bound (start, len - 1, len, -1, len - 1);
                var z = bound (stop, -1, len, -1, len - 1);
                if (stop is None)
                    z = -1;
                for (var i = a; i > z;) {
                    out_idx += (int) i;
                    if (add_overflow (i, st, out i))
                        break;
                }
            }
            return out_idx;
        }
    }

    public class List : Value {
        public GenericArray<Value> items = new GenericArray<Value> ();

        public List () {
        }
        public List.of (Value[] values) {
            foreach (var x in values)
                items.add (x);
        }
        public void add (Value v) {
            items.add (v);
        }
        public override string type_name () {
            return "list";
        }
        public override string repr () throws Error {
            var b = new StringBuilder ("[");
            for (var i = 0; i < items.length; i++) {
                if (i > 0)
                    b.append (", ");
                b.append (items[i].repr ());
            }
            b.append_c (']');
            return b.str;
        }
        public override bool truth () throws Error {
            return items.length > 0;
        }
        public override int64 len () throws Error {
            return items.length;
        }
        public override GenericArray<Value> iter () throws Error {
            var copy = new GenericArray<Value> ();
            foreach (var x in items.data)
                copy.add (x);
            return copy;
        }
        public override bool contains (Value x) throws Error {
            foreach (var y in items.data)
                if (equal (y, x))
                    return true;
            return false;
        }
        protected virtual List empty () {
            return new List ();
        }
        public override Value? item (Value key) throws Error {
            if (key is Slice) {
                var out_list = empty ();
                foreach (var i in ((Slice) key).indices (items.length))
                    out_list.items.add (items[i]);
                return out_list;
            }
            if (!(key is Int))
                return null;
            var i = ((Int) key).v;
            if (i < 0)
                i += items.length;
            if (i < 0 || i >= items.length)
                return null;
            return items[(int) i];
        }
    }

    public class Tuple : List {
        public Tuple () {
        }
        public Tuple.of (Value[] values) {
            foreach (var x in values)
                items.add (x);
        }
        public override string type_name () {
            return "tuple";
        }
        public override string repr () throws Error {
            var b = new StringBuilder ("(");
            for (var i = 0; i < items.length; i++) {
                if (i > 0)
                    b.append (", ");
                b.append (items[i].repr ());
            }
            if (items.length == 1)
                b.append_c (',');
            b.append_c (')');
            return b.str;
        }
        protected override List empty () {
            return new Tuple ();
        }
    }

    /* What dict.items (), .keys () and .values () give: a list that says what it is */
    public class View : List {
        string kind;

        public View (string kind) {
            this.kind = kind;
        }
        public override string type_name () {
            return kind;
        }
        public override string repr () throws Error {
            return kind + "(" + base.repr () + ")";
        }
        public override Value? item (Value key) throws Error {
            return null;   // a view takes no [i]
        }
    }

    /* A dict: its keys in the order they came */
    public class Dict : Value {
        public GenericArray<Value> keys = new GenericArray<Value> ();
        public GenericArray<Value> values = new GenericArray<Value> ();

        public override string type_name () {
            return "dict";
        }
        public override string repr () throws Error {
            var b = new StringBuilder ("{");
            for (var i = 0; i < keys.length; i++) {
                if (i > 0)
                    b.append (", ");
                b.append (keys[i].repr ());
                b.append (": ");
                b.append (values[i].repr ());
            }
            b.append_c ('}');
            return b.str;
        }
        public override bool truth () throws Error {
            return keys.length > 0;
        }
        public override int64 len () throws Error {
            return keys.length;
        }
        public override GenericArray<Value> iter () throws Error {
            var copy = new GenericArray<Value> ();
            foreach (var k in keys.data)
                copy.add (k);
            return copy;
        }
        public override bool contains (Value x) throws Error {
            return index (x) >= 0;
        }
        public int index (Value key) throws Error {
            key.check ();
            for (var i = 0; i < keys.length; i++)
                if (equal (keys[i], key))
                    return i;
            return -1;
        }
        /* d[key], or null */
        public Value? lookup (Value key) throws Error {
            var i = index (key);
            return i < 0 ? null : values[i];
        }
        /* d[key] = v */
        public void put (Value key, Value v) throws Error {
            var i = index (key);
            if (i >= 0) {
                values[i] = v;
            } else {
                keys.add (key);
                values.add (v);
            }
        }
        /* d["name"] = v and d["name"], for the code that fills it */
        public new void set (string name, Value v) {
            try {
                put (new Str (name), v);
            } catch (Error e) {
                assert_not_reached ();
            }
        }
        public new Value? get (string name) {
            try {
                return lookup (new Str (name));
            } catch (Error e) {
                return null;
            }
        }
        /* d.pop (name): its value, now gone from d; null if it wasn't there */
        public Value? pop (string name) {
            try {
                var i = index (new Str (name));
                if (i < 0)
                    return null;
                var v = values[i];
                keys.remove_index (i);
                values.remove_index (i);
                return v;
            } catch (Error e) {
                return null;
            }
        }
        /* other's keys and values put over this one's */
        public void update (Dict other) {
            for (var i = 0; i < other.keys.length; i++) {
                try {
                    put (other.keys[i], other.values[i]);
                } catch (Error e) {
                }
            }
        }
        public override Value? item (Value key) throws Error {
            return lookup (key);
        }
        public override Value? attr (string name) throws Error {
            switch (name) {
            case "items":
                return new Function (name, (a) => {
                    a.limit (name, 0);
                    var out_list = new View ("dict_items");
                    for (var i = 0; i < keys.length; i++)
                        out_list.add (new Tuple.of ({keys[i], values[i]}));
                    return out_list;
                });
            case "keys":
                return new Function (name, (a) => {
                    a.limit (name, 0);
                    var out_list = new View ("dict_keys");
                    foreach (var k in keys.data)
                        out_list.add (k);
                    return out_list;
                });
            case "values":
                return new Function (name, (a) => {
                    a.limit (name, 0);
                    var out_list = new View ("dict_values");
                    foreach (var v in values.data)
                        out_list.add (v);
                    return out_list;
                });
            case "get":
                return new Function (name, (a) => {
                    a.limit (name, 2);
                    var k = a.get (0);
                    if (k == null)
                        throw new Error.TYPE ("get expected at least 1 argument, got 0");
                    var v = lookup (k);
                    if (v != null)
                        return v;
                    return a.get (1) ?? new None ();
                });
            }
            return null;
        }
    }

    public delegate Value Callable (Args args) throws Error;

    /* A function a template can call: a global (rice's gradient), a filter, a method */
    public class Function : Value {
        public string name;
        Callable fn;

        public Function (string name, owned Callable fn) {
            this.name = name;
            this.fn = (owned) fn;
        }
        public override string type_name () {
            return "function";
        }
        public override string repr () throws Error {
            return "<function %s>".printf (name);
        }
        public override Value call (Args args) throws Error {
            return fn (args);
        }
    }

    /* A call's arguments: positional, then name=value ones */
    public class Args : Object {
        public GenericArray<Value> pos = new GenericArray<Value> ();
        public GenericArray<string> names = new GenericArray<string> ();
        public GenericArray<Value> named = new GenericArray<Value> ();

        /* the argument at `index`, else the one called `name`; null if neither came */
        public new Value? get (int index, string? name = null) {
            if (index < pos.length)
                return pos[index];
            if (name != null)
                for (var i = 0; i < names.length; i++)
                    if (names[i] == name)
                        return named[i];
            return null;
        }
        /* fname takes at most `most` arguments, named only as `known` */
        public void limit (string fname, int most, string[] known = {}) throws Error {
            if (pos.length > most)
                throw new Error.TYPE ("%s() takes at most %d argument%s (%d given)".printf (
                    fname, most, most == 1 ? "" : "s", pos.length));
            foreach (var n in names.data) {
                var ok = false;
                foreach (var k in known)
                    ok = ok || k == n;
                if (!ok)
                    throw new Error.TYPE ("%s() got an unexpected keyword argument '%s'".printf (fname, n));
            }
        }
        public int64 need_int (int index, string fname, string? name = null) throws Error {
            var v = get (index, name);
            if (v == null)
                throw new Error.TYPE ("%s() missing required argument".printf (fname));
            v.check ();
            if (!(v is Int))
                throw new Error.TYPE ("'%s' object cannot be interpreted as an integer".printf (v.type_name ()));
            return ((Int) v).v;
        }
        public string need_str (int index, string fname, string? name = null) throws Error {
            var v = get (index, name);
            if (v == null)
                throw new Error.TYPE ("%s() missing required argument".printf (fname));
            v.check ();
            if (!(v is Str))
                throw new Error.TYPE ("%s() argument must be str, not %s".printf (fname, v.type_name ()));
            return ((Str) v).v;
        }
    }

    /* Plain data (Toml's tables, arrays, strings, numbers, booleans) as values */
    public Value from_json (Json.Node? node) {
        if (node == null)
            return new None ();
        switch (node.get_node_type ()) {
        case Json.NodeType.OBJECT:
            var d = new Dict ();
            var obj = node.get_object ();
            foreach (var name in obj.get_members ())
                d[name] = from_json (obj.get_member (name));
            return d;
        case Json.NodeType.ARRAY:
            var l = new List ();
            foreach (var x in node.get_array ().get_elements ())
                l.add (from_json (x));
            return l;
        case Json.NodeType.VALUE:
            var t = node.get_value_type ();
            if (t == typeof (bool))
                return new Bool (node.get_boolean ());
            if (t == typeof (int64) || t == typeof (int))
                return new Int (node.get_int ());
            if (t == typeof (double) || t == typeof (float))
                return new Float (node.get_double ());
            return new Str (node.get_string () ?? "");
        default:
            return new None ();
        }
    }

    // ── What the operators do ─────────────────────────────────

    bool is_number (Value v) {
        return v is Int || v is Float;
    }

    double num (Value v) {
        return (v is Int) ? (double) ((Int) v).v : ((Float) v).v;
    }

    /* a == b */
    public bool equal (Value a, Value b) throws Error {
        a.check ();
        b.check ();
        if (a == b)
            return true;
        if (is_number (a) && is_number (b)) {
            if (a is Int && b is Int)
                return ((Int) a).v == ((Int) b).v;
            return num (a) == num (b);
        }
        if (a is Str && b is Str)
            return ((Str) a).v == ((Str) b).v;
        if (a is None && b is None)
            return true;
        if (a is List && b is List && (a is Tuple) == (b is Tuple)) {
            var x = ((List) a).items;
            var y = ((List) b).items;
            if (x.length != y.length)
                return false;
            for (var i = 0; i < x.length; i++)
                if (!equal (x[i], y[i]))
                    return false;
            return true;
        }
        if (a is Dict && b is Dict) {
            var x = (Dict) a;
            var y = (Dict) b;
            if (x.keys.length != y.keys.length)
                return false;
            for (var i = 0; i < x.keys.length; i++) {
                var other = y.lookup (x.keys[i]);
                if (other == null || !equal (x.values[i], other))
                    return false;
            }
            return true;
        }
        return false;
    }

    /* a OP b for <, <=, >, >= */
    public bool compare (Value a, Value b, string op) throws Error {
        a.check ();
        b.check ();
        int c;
        if (is_number (a) && is_number (b)) {
            if (a is Int && b is Int) {
                var x = ((Int) a).v;
                var y = ((Int) b).v;
                c = x < y ? -1 : x > y ? 1 : 0;
            } else {
                var x = num (a);
                var y = num (b);
                if (x.is_nan () || y.is_nan ())
                    return false;
                c = x < y ? -1 : x > y ? 1 : 0;
            }
        } else if (a is Str && b is Str) {
            c = strcmp (((Str) a).v, ((Str) b).v);
        } else if (a is List && b is List && (a is Tuple) == (b is Tuple)) {
            var x = ((List) a).items;
            var y = ((List) b).items;
            var i = 0;
            while (i < x.length && i < y.length && equal (x[i], y[i]))
                i++;
            if (i < x.length && i < y.length)
                return compare (x[i], y[i], op);
            c = x.length < y.length ? -1 : x.length > y.length ? 1 : 0;
        } else {
            throw new Error.TYPE ("'%s' not supported between instances of '%s' and '%s'".printf (
                op, a.type_name (), b.type_name ()));
        }
        switch (op) {
        case "<": return c < 0;
        case "<=": return c <= 0;
        case ">": return c > 0;
        default: return c >= 0;
        }
    }

    Error operand_error (string op, Value a, Value b) {
        return new Error.TYPE ("unsupported operand type(s) for %s: '%s' and '%s'".printf (op, a.type_name (), b.type_name ()));
    }

    Error too_big_sum (string op, int64 a, int64 b) {
        return too_big ("%s %s %s".printf (a.to_string (), op, b.to_string ()));
    }

    /* a OP b for + - * / // % ** */
    public Value binary (string op, Value a, Value b) throws Error {
        a.check ();
        b.check ();
        if (is_number (a) && is_number (b)) {
            var ints = a is Int && b is Int;
            if (ints) {
                var x = ((Int) a).v;
                var y = ((Int) b).v;
                int64 r;
                switch (op) {
                case "+":
                    if (add_overflow (x, y, out r))
                        throw too_big_sum (op, x, y);
                    return new Int (r);
                case "-":
                    if (sub_overflow (x, y, out r))
                        throw too_big_sum (op, x, y);
                    return new Int (r);
                case "*":
                    if (mul_overflow (x, y, out r))
                        throw too_big_sum (op, x, y);
                    return new Int (r);
                case "/":
                    if (y == 0)
                        throw new Error.ZERO_DIVISION ("division by zero");
                    return new Float ((double) x / (double) y);
                case "//":
                    if (y == 0)
                        throw new Error.ZERO_DIVISION ("division by zero");
                    if (y == -1 && x == int64.MIN)
                        throw too_big_sum (op, x, y);
                    return new Int (floor_div (x, y));
                case "%":
                    if (y == 0)
                        throw new Error.ZERO_DIVISION ("division by zero");
                    return new Int (floor_mod (x, y));
                case "**":
                    if (y < 0) {
                        if (x == 0)
                            throw new Error.ZERO_DIVISION ("zero to a negative power");
                        return new Float (Math.pow ((double) x, (double) y));
                    }
                    if (x >= -1 && x <= 1)   // however often: never past int64, so nothing would end the loop
                        return new Int (y == 0 ? 1 : x == -1 && y % 2 == 0 ? 1 : x);
                    r = 1;
                    for (int64 i = 0; i < y; i++)
                        if (mul_overflow (r, x, out r))
                            throw too_big_sum (op, x, y);
                    return new Int (r);
                }
            }
            var p = num (a);
            var q = num (b);
            switch (op) {
            case "+": return new Float (p + q);
            case "-": return new Float (p - q);
            case "*": return new Float (p * q);
            case "/":
                if (q == 0)
                    throw new Error.ZERO_DIVISION ("division by zero");
                return new Float (p / q);
            case "//":
                if (q == 0)
                    throw new Error.ZERO_DIVISION ("division by zero");
                return new Float (float_floor_div (p, q));
            case "%":
                if (q == 0)
                    throw new Error.ZERO_DIVISION ("division by zero");
                return new Float (float_mod (p, q));
            case "**":
                if (p == 0 && q < 0)
                    throw new Error.ZERO_DIVISION ("zero to a negative power");
                return new Float (Math.pow (p, q));
            }
        }
        if (op == "+") {
            if (a is Str && b is Str)
                return new Str (((Str) a).v + ((Str) b).v);
            if (a is List && b is List && (a is Tuple) == (b is Tuple)) {
                var l = (a is Tuple) ? new Tuple () : new List ();
                foreach (var x in ((List) a).items.data)
                    l.add (x);
                foreach (var x in ((List) b).items.data)
                    l.add (x);
                return l;
            }
            if ((a is Str || a is List) && !(a is Tuple))
                throw new Error.TYPE ("can only concatenate %s (not \"%s\") to %s".printf (a.type_name (), b.type_name (), a.type_name ()));
        }
        if (op == "*") {
            Value seq = (a is Int) ? b : a;
            Value times = (a is Int) ? a : b;
            if ((seq is Str || seq is List) && times is Int) {
                var n = ((Int) times).v;
                if (seq is Str) {
                    var t = new StringBuilder ();
                    for (int64 i = 0; i < n; i++)
                        t.append (((Str) seq).v);
                    return new Str (t.str);
                }
                var l = (seq is Tuple) ? new Tuple () : new List ();
                for (int64 i = 0; i < n; i++)
                    foreach (var x in ((List) seq).items.data)
                        l.add (x);
                return l;
            }
            if (seq is Str || seq is List)
                throw new Error.TYPE ("can't multiply sequence by non-int of type '%s'".printf (times.type_name ()));
        }
        if (op == "%" && a is Str)
            return new Str (percent_format (((Str) a).v, b));
        throw operand_error (op, a, b);
    }

    Value negate (string op, Value v) throws Error {
        v.check ();
        if (v is Int)
            return op == "-" ? binary ("-", new Int (0), v) : new Int (((Int) v).v);
        if (v is Float)
            return new Float (op == "-" ? -((Float) v).v : ((Float) v).v);
        throw new Error.TYPE ("bad operand type for unary %s: '%s'".printf (op, v.type_name ()));
    }

    /* a number, or text that is one, as a float; false if it isn't */
    public bool to_float (Value v, out double d) throws Error {
        v.check ();
        d = 0;
        if (v is Int) {
            d = (double) ((Int) v).v;
            return true;
        }
        if (v is Float) {
            d = ((Float) v).v;
            return true;
        }
        if (v is Str)
            return parse_float (((Str) v).v, out d);
        return false;
    }

    // ── The lexer: text, and the tokens inside the tags ──────

    enum Kind {
        DATA, VAR_BEGIN, VAR_END, BLOCK_BEGIN, BLOCK_END, NAME, STRING, INTEGER, FLOAT, OP, EOF;

        public string describe () {
            switch (this) {
            case DATA: return "template data / text";
            case VAR_BEGIN: return "begin of print statement";
            case VAR_END: return "end of print statement";
            case BLOCK_BEGIN: return "begin of statement block";
            case BLOCK_END: return "end of statement block";
            case NAME: return "name";
            case STRING: return "string";
            case INTEGER: return "integer";
            case FLOAT: return "float";
            case EOF: return "end of template";
            default: return "operator";
            }
        }
    }

    class Token : Object {
        public Kind kind;
        public string text;
        public Value? value;
        public int line;

        public Token (Kind kind, string text, int line, Value? value = null) {
            this.kind = kind;
            this.text = text;
            this.line = line;
            this.value = value;
        }
        public bool is_op (string op) {
            return kind == Kind.OP && text == op;
        }
        public bool is_name (string name) {
            return kind == Kind.NAME && text == name;
        }
        public string describe () {
            if (kind == Kind.NAME || kind == Kind.OP)
                return text;
            return kind.describe ();
        }
    }

    const string[] OPERATORS = {"//", "**", "==", "!=", ">=", "<=", "+", "-", "/", "*", "%", "~", "[", "]", "(", ")",
                                "{", "}", "<", ">", "=", ".", ":", "|", ",", ";"};

    int count_lines (string s, int from, int to) {
        var n = 0;
        for (var i = from; i < to; i++)
            if (s[i] == '\n')
                n++;
        return n;
    }

    /* s without the whitespace at its end */
    string rstrip_ws (string s) {
        return py_strip (s, false, true);
    }

    /* where whitespace ends from `pos` */
    int skip_ws (string s, int pos) {
        var i = pos;
        unichar c;
        var j = i;
        while (s.get_next_char (ref j, out c) && py_isspace (c))
            i = j;
        return i;
    }

    GenericArray<Token> lex (string source) throws Error {
        var toks = new GenericArray<Token> ();
        var src = source.replace ("\r\n", "\n").replace ("\r", "\n");
        var n = src.length;
        var pos = 0;
        var line = 1;
        while (pos < n) {
            var at = -1;
            char kind = 0;
            for (var i = pos; i + 1 < n; i++) {
                var c = src[i];
                var d = src[i + 1];
                if ((c == '<' && (d == '%' || d == '#')) || (c == '{' && d == '{')) {
                    at = i;
                    kind = d;
                    break;
                }
            }
            if (at < 0) {
                toks.add (new Token (Kind.DATA, src.substring (pos), line));
                line += count_lines (src, pos, n);   // the end of the template is on its last line
                break;
            }
            var text = src.substring (pos, at - pos);
            var p = at + 2;
            var strip = false;
            if (p < n && (src[p] == '-' || src[p] == '+')) {
                strip = src[p] == '-';
                p++;
            }
            if (strip)
                text = rstrip_ws (text);
            if (text != "")
                toks.add (new Token (Kind.DATA, text, line));
            line += count_lines (src, pos, at);
            if (kind == '#') {
                var end = src.index_of ("#>", p);
                if (end < 0)
                    throw new Error.SYNTAX ("%d\tMissing end of comment tag".printf (line));
                var strip_after = end > p && src[end - 1] == '-';
                line += count_lines (src, at, end + 2);
                pos = end + 2;
                if (strip_after) {
                    var to = skip_ws (src, pos);
                    line += count_lines (src, pos, to);
                    pos = to;
                }
                continue;
            }
            var block = kind == '%';
            toks.add (new Token (block ? Kind.BLOCK_BEGIN : Kind.VAR_BEGIN, block ? "<%" : "{{", line));
            pos = p;
            var close = block ? "%>" : "}}";
            var depth = new GenericArray<string> ();
            while (true) {
                var to = skip_ws (src, pos);
                line += count_lines (src, pos, to);
                pos = to;
                if (pos >= n)
                    throw new Error.SYNTAX ("%d\tunexpected end of template, expected '%s'".printf (
                        line, block ? "end of statement block" : "end of print statement"));
                if (depth.length == 0) {
                    if (src[pos] == '-' && src.substring (pos + 1, int.min (2, n - pos - 1)) == close) {
                        toks.add (new Token (block ? Kind.BLOCK_END : Kind.VAR_END, close, line));
                        pos += 3;
                        to = skip_ws (src, pos);
                        line += count_lines (src, pos, to);
                        pos = to;
                        break;
                    }
                    if (block && src[pos] == '+' && src.substring (pos + 1, int.min (2, n - pos - 1)) == close) {
                        toks.add (new Token (Kind.BLOCK_END, close, line));
                        pos += 3;
                        break;
                    }
                    if (src.substring (pos, int.min (2, n - pos)) == close) {
                        toks.add (new Token (block ? Kind.BLOCK_END : Kind.VAR_END, close, line));
                        pos += 2;
                        break;
                    }
                }
                var c = src[pos];
                // a number: 1, 1_000, 0x1f, 1.5, 1e3, 1.5e-3
                if (c.isdigit ()) {
                    var start = pos;
                    var i = pos;
                    while (i < n && (src[i].isdigit () || (src[i] == '_' && i + 1 < n && src[i + 1].isdigit ())))
                        i++;
                    var is_float = false;
                    if (i + 1 < n && src[i] == '.' && src[i + 1].isdigit ()) {
                        is_float = true;
                        i++;
                        while (i < n && (src[i].isdigit () || (src[i] == '_' && i + 1 < n && src[i + 1].isdigit ())))
                            i++;
                    }
                    if (i < n && (src[i] == 'e' || src[i] == 'E')) {
                        var j = i + 1;
                        if (j < n && (src[j] == '+' || src[j] == '-'))
                            j++;
                        if (j < n && src[j].isdigit ()) {
                            is_float = true;
                            i = j;
                            while (i < n && (src[i].isdigit () || (src[i] == '_' && i + 1 < n && src[i + 1].isdigit ())))
                                i++;
                        }
                    }
                    var lit = src.substring (start, i - start);
                    if (is_float) {
                        toks.add (new Token (Kind.FLOAT, lit, line, new Float (double.parse (lit.replace ("_", "")))));
                    } else {
                        var prefixed = false;   // 0x1f, 0o17, 0b101
                        if (lit == "0" && i + 1 < n && "xXoObB".index_of_char (src[i]) >= 0) {
                            var j = i + 1;
                            while (j < n && (src[j].isxdigit () || src[j] == '_'))
                                j++;
                            lit = src.substring (start, j - start);
                            i = j;
                            prefixed = true;
                        }
                        int64 v;
                        if (!parse_int (lit, prefixed ? 0 : 10, out v)) {
                            if (!prefixed)   // nothing but digits: too many of them
                                throw new Error.OVERFLOW ("%d\t%s".printf (line, too_big (lit).message));
                            throw new Error.SYNTAX ("%d\tinvalid number '%s'".printf (line, lit));
                        }
                        toks.add (new Token (Kind.INTEGER, lit, line, new Int (v)));
                    }
                    pos = i;
                    continue;
                }
                if (c.isalpha () || c == '_') {
                    var i = pos + 1;
                    while (i < n && (src[i].isalnum () || src[i] == '_'))
                        i++;
                    toks.add (new Token (Kind.NAME, src.substring (pos, i - pos), line));
                    pos = i;
                    continue;
                }
                if (c == '\'' || c == '"') {
                    var i = pos + 1;
                    while (i < n && src[i] != c) {
                        if (src[i] == '\\')
                            i++;
                        i++;
                    }
                    if (i >= n)
                        throw new Error.SYNTAX ("%d\tunexpected char %s at %d".printf (line, str_repr (c.to_string ()), pos));
                    var raw = src.substring (pos + 1, i - pos - 1);
                    toks.add (new Token (Kind.STRING, unescape (raw, line), line));
                    line += count_lines (src, pos, i);
                    pos = i + 1;
                    continue;
                }
                string? op = null;
                foreach (var o in OPERATORS) {
                    if (src.substring (pos, int.min (o.length, n - pos)) == o) {
                        op = o;
                        break;
                    }
                }
                if (op == null) {
                    unichar u = src.get_char (pos);
                    throw new Error.SYNTAX ("%d\tunexpected char %s at %d".printf (line, str_repr (u.to_string ()), pos));
                }
                if (op == "(" || op == "[" || op == "{") {
                    depth.add (op == "(" ? ")" : op == "[" ? "]" : "}");
                } else if (op == ")" || op == "]" || op == "}") {
                    if (depth.length == 0)
                        throw new Error.SYNTAX ("%d\tunexpected '%s'".printf (line, op));
                    var want = depth[depth.length - 1];
                    if (want != op)
                        throw new Error.SYNTAX ("%d\tunexpected '%s', expected '%s'".printf (line, op, want));
                    depth.remove_index (depth.length - 1);
                }
                toks.add (new Token (Kind.OP, op, line));
                pos += op.length;
            }
        }
        toks.add (new Token (Kind.EOF, "", line));
        return toks;
    }

    /* A string literal, its escapes read: \n, \x41, \u00e9, \101 */
    string unescape (string raw, int line) throws Error {
        if (raw.index_of_char ('\\') < 0)
            return raw;
        var b = new StringBuilder ();
        var n = raw.length;
        var i = 0;
        while (i < n) {
            var c = raw[i];
            if (c != '\\' || i + 1 >= n) {
                b.append_c (c);
                i++;
                continue;
            }
            var e = raw[i + 1];
            i += 2;
            switch (e) {
            case '\n': break;
            case '\\': b.append_c ('\\'); break;
            case '\'': b.append_c ('\''); break;
            case '"': b.append_c ('"'); break;
            case 'a': b.append_c ('\x07'); break;
            case 'b': b.append_c ('\b'); break;
            case 'f': b.append_c ('\f'); break;
            case 'n': b.append_c ('\n'); break;
            case 'r': b.append_c ('\r'); break;
            case 't': b.append_c ('\t'); break;
            case 'v': b.append_c ('\x0b'); break;
            case 'x':
            case 'u':
            case 'U':
                var len = e == 'x' ? 2 : e == 'u' ? 4 : 8;
                if (i + len > n)
                    throw new Error.SYNTAX ("%d\ttruncated \\%c escape".printf (line, e));
                var hex = raw.substring (i, len);
                for (var k = 0; k < len; k++)
                    if (!hex[k].isxdigit ())
                        throw new Error.SYNTAX ("%d\ttruncated \\%c escape".printf (line, e));
                var code = (unichar) uint64.parse (hex, 16);
                if (!code.validate () || code == 0)   // a NUL would end the text there
                    throw new Error.SYNTAX ("%d\tillegal Unicode character".printf (line));
                b.append_unichar (code);
                i += len;
                break;
            default:
                if (e >= '0' && e <= '7') {
                    var v = e - '0';
                    var k = 0;
                    while (k < 2 && i < n && raw[i] >= '0' && raw[i] <= '7') {
                        v = v * 8 + (raw[i] - '0');
                        i++;
                        k++;
                    }
                    if (v == 0)
                        throw new Error.SYNTAX ("%d\tillegal Unicode character".printf (line));
                    b.append_unichar ((unichar) v);
                } else {   // not an escape: kept as it is
                    b.append_c ('\\');
                    b.append_c (e);
                }
                break;
            }
        }
        return b.str;
    }

    // ── The parser: a tree of statements and expressions ─────

    class Scope : Object {
        public Scope? parent;
        public HashTable<string, Value> vars = new HashTable<string, Value> (str_hash, str_equal);
        public Run run;

        public Scope (Run run, Scope? parent = null) {
            this.run = run;
            this.parent = parent;
        }
        public Value? find (string name) {
            for (unowned Scope? s = this; s != null; s = s.parent) {
                var v = s.vars[name];
                if (v != null)
                    return v;
            }
            return null;
        }
    }

    /* One render: the template's environment, and the line it's on (for the error) */
    class Run : Object {
        public Env env;
        public int line;
        public int depth = 0;   // macros inside macros, now

        public Run (Env env) {
            this.env = env;
        }
    }

    abstract class Expr : Object {
        public int line;

        public abstract Value eval (Scope s) throws Error;
    }

    abstract class Stmt : Object {
        public int line;

        public abstract void exec (Scope s, StringBuilder out_text) throws Error;
    }

    class Const : Expr {
        Value v;

        public Const (Value v, int line) {
            this.v = v;
            this.line = line;
        }
        public override Value eval (Scope s) throws Error {
            return v;
        }
    }

    class Name : Expr {
        public string name;

        public Name (string name, int line) {
            this.name = name;
            this.line = line;
        }
        public override Value eval (Scope s) throws Error {
            s.run.line = line;
            return s.find (name) ?? new Undefined ("'%s' is undefined".printf (name));
        }
    }

    class Seq : Expr {   // [a, b], (a, b)
        public GenericArray<Expr> items;
        bool tuple;

        public Seq (GenericArray<Expr> items, bool tuple, int line) {
            this.items = items;
            this.tuple = tuple;
            this.line = line;
        }
        public override Value eval (Scope s) throws Error {
            var l = tuple ? new Tuple () : new List ();
            foreach (var e in items.data)
                l.add (e.eval (s));
            return l;
        }
    }

    class DictLit : Expr {
        GenericArray<Expr> keys;
        GenericArray<Expr> values;

        public DictLit (GenericArray<Expr> keys, GenericArray<Expr> values, int line) {
            this.keys = keys;
            this.values = values;
            this.line = line;
        }
        public override Value eval (Scope s) throws Error {
            var d = new Dict ();
            for (var i = 0; i < keys.length; i++)
                d.put (keys[i].eval (s), values[i].eval (s));
            return d;
        }
    }

    /* x.name: an attribute, else the item called so */
    Value get_attr (Value obj, string name) throws Error {
        obj.check ();
        var v = obj.attr (name);
        if (v == null)
            v = obj.item (new Str (name));
        if (v == null) {
            var what = (obj is None) ? "None" : obj.object_type ();
            return new Undefined ("%s has no attribute %s".printf (str_repr (what), str_repr (name)));
        }
        return v;
    }

    /* x[key]: the item, else (a str key) the attribute */
    Value get_item (Value obj, Value key) throws Error {
        obj.check ();
        key.check ();
        var v = obj.item (key);
        if (v == null && key is Str)
            v = obj.attr (((Str) key).v);
        if (v == null) {
            var what = (obj is None) ? "None" : obj.object_type ();
            if (key is Str)
                return new Undefined ("%s has no attribute %s".printf (str_repr (what), key.repr ()));
            return new Undefined ("%s has no element %s".printf (what, key.repr ()));
        }
        return v;
    }

    class GetAttr : Expr {
        Expr obj;
        string name;

        public GetAttr (Expr obj, string name, int line) {
            this.obj = obj;
            this.name = name;
            this.line = line;
        }
        public override Value eval (Scope s) throws Error {
            var o = obj.eval (s);
            s.run.line = line;
            return get_attr (o, name);
        }
    }

    class GetItem : Expr {
        Expr obj;
        Expr key;

        public GetItem (Expr obj, Expr key, int line) {
            this.obj = obj;
            this.key = key;
            this.line = line;
        }
        public override Value eval (Scope s) throws Error {
            var o = obj.eval (s);
            var k = key.eval (s);
            s.run.line = line;
            return get_item (o, k);
        }
    }

    class SliceLit : Expr {
        Expr? start;
        Expr? stop;
        Expr? step;

        public SliceLit (Expr? start, Expr? stop, Expr? step, int line) {
            this.start = start;
            this.stop = stop;
            this.step = step;
            this.line = line;
        }
        public override Value eval (Scope s) throws Error {
            return new Slice (start == null ? new None () : start.eval (s), stop == null ? new None () : stop.eval (s),
                              step == null ? new None () : step.eval (s));
        }
    }

    class CallArgs : Object {
        public GenericArray<Expr> pos = new GenericArray<Expr> ();
        public GenericArray<string> names = new GenericArray<string> ();
        public GenericArray<Expr> named = new GenericArray<Expr> ();

        public Args eval (Scope s, Value? first = null) throws Error {
            var a = new Args ();
            if (first != null)
                a.pos.add (first);
            foreach (var e in pos.data)
                a.pos.add (e.eval (s));
            for (var i = 0; i < names.length; i++) {
                a.names.add (names[i]);
                a.named.add (named[i].eval (s));
            }
            return a;
        }
    }

    class Call : Expr {
        Expr fn;
        CallArgs args;

        public Call (Expr fn, CallArgs args, int line) {
            this.fn = fn;
            this.args = args;
            this.line = line;
        }
        public override Value eval (Scope s) throws Error {
            var f = fn.eval (s);
            f.check ();
            var a = args.eval (s);
            s.run.line = line;
            return f.call (a);
        }
    }

    class FilterExpr : Expr {
        Expr obj;
        string name;
        CallArgs args;

        public FilterExpr (Expr obj, string name, CallArgs args, int line) {
            this.obj = obj;
            this.name = name;
            this.args = args;
            this.line = line;
        }
        public override Value eval (Scope s) throws Error {
            var v = obj.eval (s);
            var a = args.eval (s, v);
            s.run.line = line;
            return s.run.env.filters[name].call (a);
        }
    }

    class TestExpr : Expr {
        Expr obj;
        string name;
        CallArgs args;

        public TestExpr (Expr obj, string name, CallArgs args, int line) {
            this.obj = obj;
            this.name = name;
            this.args = args;
            this.line = line;
        }
        public override Value eval (Scope s) throws Error {
            var v = obj.eval (s);
            var a = args.eval (s, v);
            s.run.line = line;
            return s.run.env.tests[name].call (a);
        }
    }

    class Unary : Expr {
        string op;
        Expr e;

        public Unary (string op, Expr e, int line) {
            this.op = op;
            this.e = e;
            this.line = line;
        }
        public override Value eval (Scope s) throws Error {
            var v = e.eval (s);
            s.run.line = line;
            if (op == "not")
                return new Bool (!v.truth ());
            return negate (op, v);
        }
    }

    class Binary : Expr {
        string op;
        Expr a;
        Expr b;

        public Binary (string op, Expr a, Expr b, int line) {
            this.op = op;
            this.a = a;
            this.b = b;
            this.line = line;
        }
        public override Value eval (Scope s) throws Error {
            var x = a.eval (s);
            if (op == "and" || op == "or") {
                s.run.line = line;
                var t = x.truth ();
                if ((op == "and") != t)
                    return x;
                return b.eval (s);
            }
            var y = b.eval (s);
            s.run.line = line;
            if (op == "~")
                return new Str (x.str () + y.str ());
            return binary (op, x, y);
        }
    }

    class Compare : Expr {
        Expr first;
        GenericArray<string> ops = new GenericArray<string> ();
        GenericArray<Expr> rest = new GenericArray<Expr> ();

        public Compare (Expr first, int line) {
            this.first = first;
            this.line = line;
        }
        public void add (string op, Expr e) {
            ops.add (op);
            rest.add (e);
        }
        public override Value eval (Scope s) throws Error {
            var left = first.eval (s);
            for (var i = 0; i < ops.length; i++) {
                var right = rest[i].eval (s);
                s.run.line = line;
                bool ok;
                switch (ops[i]) {
                case "==": ok = equal (left, right); break;
                case "!=": ok = !equal (left, right); break;
                case "in": right.check (); ok = right.contains (left); break;
                case "not in": right.check (); ok = !right.contains (left); break;
                default: ok = compare (left, right, ops[i]); break;
                }
                if (!ok)
                    return new Bool (false);
                left = right;
            }
            return new Bool (true);
        }
    }

    class CondExpr : Expr {
        Expr test;
        Expr then;
        Expr? otherwise;

        public CondExpr (Expr test, Expr then, Expr? otherwise, int line) {
            this.test = test;
            this.then = then;
            this.otherwise = otherwise;
            this.line = line;
        }
        public override Value eval (Scope s) throws Error {
            if (test.eval (s).truth ())
                return then.eval (s);
            if (otherwise != null)
                return otherwise.eval (s);
            return new Undefined ("the inline if-expression on line %d evaluated to false and no else section was defined.".printf (line), false);
        }
    }

    // statements

    class Output : Stmt {
        string? text;
        Expr? expr;

        public Output (string? text, Expr? expr, int line) {
            this.text = text;
            this.expr = expr;
            this.line = line;
        }
        public override void exec (Scope s, StringBuilder out_text) throws Error {
            if (text != null) {
                out_text.append (text);
                return;
            }
            var v = expr.eval (s);
            s.run.line = line;
            out_text.append (v.str ());
        }
    }

    void run_body (GenericArray<Stmt> body, Scope s, StringBuilder out_text) throws Error {
        foreach (var st in body.data)
            st.exec (s, out_text);
    }

    class If : Stmt {
        public GenericArray<Expr> tests = new GenericArray<Expr> ();
        public GenericArray<GenericArray<Stmt>> bodies = new GenericArray<GenericArray<Stmt>> ();
        public GenericArray<Stmt>? otherwise;

        public override void exec (Scope s, StringBuilder out_text) throws Error {
            for (var i = 0; i < tests.length; i++) {
                var t = tests[i].eval (s);
                s.run.line = tests[i].line;
                if (t.truth ()) {
                    run_body (bodies[i], s, out_text);
                    return;
                }
            }
            if (otherwise != null)
                run_body (otherwise, s, out_text);
        }
    }

    /* the names an assignment binds: a name, or a tuple of names to unpack into */
    class Target : Object {
        public string? name;
        public GenericArray<Target>? parts;

        public void bind (Scope s, Value v) throws Error {
            if (name != null) {
                s.vars[name] = v;
                return;
            }
            v.check ();
            if (!(v is Str || v is List || v is Dict))
                throw new Error.TYPE ("cannot unpack non-iterable %s object".printf (v.type_name ()));
            var items = v.iter ();
            if (items.length < parts.length)
                throw new Error.VALUE ("not enough values to unpack (expected %d, got %d)".printf (parts.length, items.length));
            if (items.length > parts.length)
                throw new Error.VALUE ("too many values to unpack (expected %d, got %d)".printf (parts.length, items.length));
            for (var i = 0; i < parts.length; i++)
                parts[i].bind (s, items[i]);
        }
    }

    /* The `loop` of a for loop: loop.index, loop.index0, loop.first, loop.last … */
    class Loop : Value {
        int index;
        GenericArray<Value> items;

        public Loop (int index, GenericArray<Value> items) {
            this.index = index;
            this.items = items;
        }
        public override string type_name () {
            return "LoopContext";
        }
        public override string repr () throws Error {
            return "<LoopContext %d/%d>".printf (index + 1, items.length);
        }
        public override Value? attr (string name) throws Error {
            var n = items.length;
            switch (name) {
            case "index": return new Int (index + 1);
            case "index0": return new Int (index);
            case "revindex": return new Int (n - index);
            case "revindex0": return new Int (n - index - 1);
            case "first": return new Bool (index == 0);
            case "last": return new Bool (index == n - 1);
            case "length": return new Int (n);
            case "previtem": return index > 0 ? items[index - 1] : new Undefined ("there is no previous item");
            case "nextitem": return index < n - 1 ? items[index + 1] : new Undefined ("there is no next item");
            case "cycle":
                return new Function (name, (a) => {
                    if (a.pos.length == 0)
                        throw new Error.TYPE ("no items for cycling given");
                    return a.pos[index % a.pos.length];
                });
            }
            return null;
        }
    }

    class For : Stmt {
        public Target target;
        public Expr iter;
        public Expr? filter;
        public GenericArray<Stmt> body;
        public GenericArray<Stmt>? otherwise;

        public override void exec (Scope s, StringBuilder out_text) throws Error {
            var seq = iter.eval (s);
            s.run.line = line;
            seq.check ();
            var all = seq.iter ();
            var items = all;
            if (filter != null) {
                items = new GenericArray<Value> ();
                foreach (var v in all.data) {
                    var fs = new Scope (s.run, s);
                    target.bind (fs, v);
                    if (filter.eval (fs).truth ())
                        items.add (v);
                }
            }
            if (items.length == 0) {
                if (otherwise != null)
                    run_body (otherwise, new Scope (s.run, s), out_text);
                return;
            }
            for (var i = 0; i < items.length; i++) {
                var inner = new Scope (s.run, s);
                s.run.line = line;
                target.bind (inner, items[i]);
                inner.vars["loop"] = new Loop (i, items);
                run_body (body, inner, out_text);
            }
        }
    }

    class Set : Stmt {
        public Target target;
        public Expr? expr;
        public GenericArray<Stmt>? body;   // <% set x %>…<% endset %>

        public override void exec (Scope s, StringBuilder out_text) throws Error {
            Value v;
            if (expr != null) {
                v = expr.eval (s);
            } else {
                var b = new StringBuilder ();
                run_body (body, new Scope (s.run, s), b);
                v = new Str (b.str);
            }
            s.run.line = line;
            target.bind (s, v);
        }
    }

    class MacroDef : Stmt {
        public string name;
        public GenericArray<string> params = new GenericArray<string> ();
        public GenericArray<Expr?> defaults = new GenericArray<Expr?> ();
        public GenericArray<Stmt> body;

        public override void exec (Scope s, StringBuilder out_text) throws Error {
            s.vars[name] = new Macro (this, s);
        }
    }

    const int DEEPEST = 200;   // macros inside macros: past it one calls itself, and the stack would run out

    /* A macro, called as a function: its body drawn with the arguments, as text */
    class Macro : Value {
        MacroDef def;
        Scope closure;

        public Macro (MacroDef def, Scope closure) {
            this.def = def;
            this.closure = closure;
        }
        public override string type_name () {
            return "Macro";
        }
        public override string repr () throws Error {
            return "<Macro '%s'>".printf (def.name);
        }
        public override Value call (Args args) throws Error {
            var n = def.params.length;
            if (args.pos.length > n)
                throw new Error.TYPE ("macro '%s' takes not more than %d argument(s)".printf (def.name, n));
            if (closure.run.depth >= DEEPEST)
                throw new Error.VALUE ("macro '%s' calls itself without an end".printf (def.name));
            var s = new Scope (closure.run, closure);
            for (var i = 0; i < args.names.length; i++) {
                var known = false;
                for (var k = 0; k < n; k++)
                    known = known || def.params[k] == args.names[i];
                if (!known)
                    throw new Error.TYPE ("macro '%s' takes no keyword argument '%s'".printf (def.name, args.names[i]));
            }
            for (var k = 0; k < n; k++) {
                var v = args.get (k, def.params[k]);
                if (k < args.pos.length) {
                    for (var i = 0; i < args.names.length; i++)
                        if (args.names[i] == def.params[k])
                            throw new Error.TYPE ("macro '%s' got multiple values for argument '%s'".printf (def.name, def.params[k]));
                }
                if (v == null && def.defaults[k] != null)
                    v = def.defaults[k].eval (s);
                if (v == null)
                    v = new Undefined ("parameter '%s' was not provided".printf (def.params[k]));
                s.vars[def.params[k]] = v;
            }
            var b = new StringBuilder ();
            var line = closure.run.line;
            closure.run.depth++;
            run_body (def.body, s, b);
            closure.run.depth--;
            closure.run.line = line;
            return new Str (b.str);
        }
    }

    class Parser : Object {
        GenericArray<Token> toks;
        int at = 0;
        Env env;

        public Parser (GenericArray<Token> toks, Env env) {
            this.toks = toks;
            this.env = env;
        }

        Token cur {
            get { return toks[at]; }
        }

        Token look (int k = 1) {
            return toks[int.min (at + k, toks.length - 1)];
        }

        Token advance () {
            var t = toks[at];
            if (at < toks.length - 1)
                at++;
            return t;
        }

        Error fail (string message, int line = -1) {
            return new Error.SYNTAX ("%d\t%s".printf (line < 0 ? cur.line : line, message));
        }

        Token expect_op (string op) throws Error {
            if (!cur.is_op (op))
                throw fail ("expected token '%s', got '%s'".printf (op, cur.describe ()));
            return advance ();
        }

        Token expect_kind (Kind kind) throws Error {
            if (cur.kind != kind) {
                if (cur.kind == Kind.EOF)
                    throw fail ("unexpected end of template, expected '%s'.".printf (kind.describe ()));
                throw fail ("expected token '%s', got '%s'".printf (kind.describe (), cur.describe ()));
            }
            return advance ();
        }

        bool skip_op (string op) {
            if (cur.is_op (op)) {
                advance ();
                return true;
            }
            return false;
        }

        bool skip_name (string name) {
            if (cur.is_name (name)) {
                advance ();
                return true;
            }
            return false;
        }

        public GenericArray<Stmt> parse_template () throws Error {
            string? end_tag;
            var body = parse_body ({}, null, out end_tag);
            return body;
        }

        /* statements up to one of end_tags (the stream then on that tag's name) */
        GenericArray<Stmt> parse_body (string[] end_tags, string? block, out string? found) throws Error {
            var body = new GenericArray<Stmt> ();
            found = null;
            while (true) {
                var t = cur;
                switch (t.kind) {
                case Kind.DATA:
                    advance ();
                    body.add (new Output (t.text, null, t.line));
                    break;
                case Kind.VAR_BEGIN:
                    advance ();
                    var e = parse_tuple (true);
                    expect_kind (Kind.VAR_END);
                    body.add (new Output (null, e, t.line));
                    break;
                case Kind.BLOCK_BEGIN:
                    advance ();
                    if (cur.kind == Kind.NAME) {
                        foreach (var tag in end_tags) {
                            if (cur.text == tag) {
                                found = tag;
                                return body;
                            }
                        }
                    }
                    body.add (parse_statement (end_tags, block));
                    break;
                case Kind.EOF:
                    if (end_tags.length > 0)
                        throw fail ("Unexpected end of template. Jinja was looking for the following tags: %s. The innermost block that needs to be closed is '%s'.".printf (tag_names (end_tags), block));
                    return body;
                default:
                    throw fail ("unexpected '%s'".printf (t.describe ()));
                }
            }
        }

        string tag_names (string[] tags) {
            var names = new StringBuilder ();
            for (var i = 0; i < tags.length; i++) {
                if (i > 0)
                    names.append (i == tags.length - 1 ? " or " : ", ");
                names.append ("'%s'".printf (tags[i]));
            }
            return names.str;
        }

        Stmt parse_statement (string[] end_tags, string? block) throws Error {
            var t = cur;
            if (t.kind != Kind.NAME)
                throw fail ("tag name expected");
            switch (t.text) {
            case "if": return parse_if ();
            case "for": return parse_for ();
            case "set": return parse_set ();
            case "macro": return parse_macro ();
            }
            if (end_tags.length > 0)
                throw fail ("Encountered unknown tag '%s'. Jinja was looking for the following tags: %s. The innermost block that needs to be closed is '%s'.".printf (
                    t.text, tag_names (end_tags), block));
            throw fail ("Encountered unknown tag '%s'.".printf (t.text));
        }

        Stmt parse_if () throws Error {
            var node = new If ();
            node.line = advance ().line;
            while (true) {
                node.tests.add (parse_tuple (false));
                expect_kind (Kind.BLOCK_END);
                string? found;
                node.bodies.add (parse_body ({"elif", "else", "endif"}, "if", out found));
                advance ();
                if (found == "elif")
                    continue;
                if (found == "else") {
                    expect_kind (Kind.BLOCK_END);
                    node.otherwise = parse_body ({"endif"}, "if", out found);
                    advance ();
                }
                expect_kind (Kind.BLOCK_END);
                return node;
            }
        }

        Target parse_target (string[] ends) throws Error {
            var first = parse_target_part ();
            if (!cur.is_op (","))
                return first;
            var t = new Target ();
            t.parts = new GenericArray<Target> ();
            t.parts.add (first);
            while (skip_op (",")) {
                if (cur.kind == Kind.BLOCK_END || cur.is_op ("="))
                    break;
                var end = false;
                foreach (var e in ends)
                    end = end || cur.is_name (e);
                if (end)
                    break;
                t.parts.add (parse_target_part ());
            }
            return t;
        }

        Target parse_target_part () throws Error {
            if (skip_op ("(")) {
                var t = new Target ();
                t.parts = new GenericArray<Target> ();
                while (!cur.is_op (")")) {
                    if (t.parts.length > 0)
                        expect_op (",");
                    if (cur.is_op (")"))
                        break;
                    t.parts.add (parse_target_part ());
                }
                expect_op (")");
                return t;
            }
            var name = expect_kind (Kind.NAME);
            if (name.text == "true" || name.text == "false" || name.text == "none" || name.text == "True"
                || name.text == "False" || name.text == "None")
                throw fail ("Can't assign to '%s'".printf (name.text));
            var t = new Target ();
            t.name = name.text;
            return t;
        }

        Stmt parse_for () throws Error {
            var node = new For ();
            node.line = advance ().line;
            node.target = parse_target ({"in"});
            if (!skip_name ("in"))
                throw fail ("expected token 'in', got '%s'".printf (cur.describe ()));
            node.iter = parse_tuple (false, false, {"recursive"});
            if (skip_name ("if"))
                node.filter = parse_expression ();
            if (cur.is_name ("recursive"))
                throw fail ("recursive loops aren't supported");
            expect_kind (Kind.BLOCK_END);
            string? found;
            node.body = parse_body ({"endfor", "else"}, "for", out found);
            advance ();
            if (found == "else") {
                expect_kind (Kind.BLOCK_END);
                node.otherwise = parse_body ({"endfor"}, "for", out found);
                advance ();
            }
            expect_kind (Kind.BLOCK_END);
            return node;
        }

        Stmt parse_set () throws Error {
            var node = new Set ();
            node.line = advance ().line;
            node.target = parse_target ({});
            if (skip_op ("=")) {
                node.expr = parse_tuple (true);
                expect_kind (Kind.BLOCK_END);
                return node;
            }
            expect_kind (Kind.BLOCK_END);
            string? found;
            node.body = parse_body ({"endset"}, "set", out found);
            advance ();
            expect_kind (Kind.BLOCK_END);
            return node;
        }

        Stmt parse_macro () throws Error {
            var node = new MacroDef ();
            node.line = advance ().line;
            node.name = expect_kind (Kind.NAME).text;
            expect_op ("(");
            while (!cur.is_op (")")) {
                if (node.params.length > 0)
                    expect_op (",");
                if (cur.is_op (")"))
                    break;
                var p = expect_kind (Kind.NAME).text;
                node.params.add (p);
                if (skip_op ("="))
                    node.defaults.add (parse_expression ());
                else if (node.defaults.length > 0 && node.defaults[node.defaults.length - 1] != null)
                    throw fail ("non-default argument follows default argument");
                else
                    node.defaults.add (null);
            }
            expect_op (")");
            expect_kind (Kind.BLOCK_END);
            string? found;
            node.body = parse_body ({"endmacro"}, "macro", out found);
            advance ();
            expect_kind (Kind.BLOCK_END);
            return node;
        }

        bool is_tuple_end (string[] extra) {
            if (cur.kind == Kind.VAR_END || cur.kind == Kind.BLOCK_END || cur.is_op (")"))
                return true;
            foreach (var e in extra)
                if (cur.is_name (e))
                    return true;
            return false;
        }

        Expr parse_tuple (bool with_condexpr, bool explicit_parens = false, string[] extra = {}) throws Error {
            var line = cur.line;
            var args = new GenericArray<Expr> ();
            var is_tuple = false;
            while (true) {
                if (args.length > 0)
                    expect_op (",");
                if (is_tuple_end (extra))
                    break;
                args.add (with_condexpr ? parse_expression () : parse_or ());
                if (cur.is_op (","))
                    is_tuple = true;
                else
                    break;
                line = cur.line;
            }
            if (!is_tuple) {
                if (args.length > 0)
                    return args[0];
                if (!explicit_parens)
                    throw fail ("Expected an expression, got '%s'".printf (cur.describe ()));
            }
            return new Seq (args, true, line);
        }

        const int NESTED = 200;   // brackets, nots and ifs inside each other: far past it, the stack would run out
        int nested = 0;

        void deeper () throws Error {
            if (++nested > NESTED)
                throw fail ("too many brackets, nots or minus signs inside each other");
        }

        Expr parse_expression () throws Error {
            deeper ();
            var e = parse_condition ();
            nested--;
            return e;
        }

        Expr parse_condition () throws Error {
            var e = parse_or ();
            while (cur.is_name ("if")) {
                var line = advance ().line;
                var test = parse_or ();
                Expr? otherwise = null;
                if (skip_name ("else"))
                    otherwise = parse_expression ();
                e = new CondExpr (test, e, otherwise, line);
            }
            return e;
        }

        Expr parse_or () throws Error {
            var left = parse_and ();
            while (cur.is_name ("or")) {
                var line = advance ().line;
                left = new Binary ("or", left, parse_and (), line);
            }
            return left;
        }

        Expr parse_and () throws Error {
            var left = parse_not ();
            while (cur.is_name ("and")) {
                var line = advance ().line;
                left = new Binary ("and", left, parse_not (), line);
            }
            return left;
        }

        Expr parse_not () throws Error {
            if (cur.is_name ("not")) {
                var line = advance ().line;
                deeper ();
                var e = new Unary ("not", parse_not (), line);
                nested--;
                return e;
            }
            return parse_compare ();
        }

        Expr parse_compare () throws Error {
            var line = cur.line;
            var e = parse_math1 ();
            Compare? c = null;
            while (true) {
                string op;
                if (cur.kind == Kind.OP && (cur.text == "==" || cur.text == "!=" || cur.text == "<" || cur.text == "<="
                                            || cur.text == ">" || cur.text == ">=")) {
                    op = advance ().text;
                } else if (cur.is_name ("in")) {
                    advance ();
                    op = "in";
                } else if (cur.is_name ("not") && look ().is_name ("in")) {
                    advance ();
                    advance ();
                    op = "not in";
                } else {
                    break;
                }
                if (c == null)
                    c = new Compare (e, line);
                c.add (op, parse_math1 ());
            }
            if (c == null)
                return e;
            return c;
        }

        Expr parse_math1 () throws Error {
            var left = parse_concat ();
            while (cur.is_op ("+") || cur.is_op ("-")) {
                var t = advance ();
                left = new Binary (t.text, left, parse_concat (), t.line);
            }
            return left;
        }

        Expr parse_concat () throws Error {
            var left = parse_math2 ();
            while (cur.is_op ("~")) {
                var t = advance ();
                left = new Binary ("~", left, parse_math2 (), t.line);
            }
            return left;
        }

        Expr parse_math2 () throws Error {
            var left = parse_pow ();
            while (cur.is_op ("*") || cur.is_op ("/") || cur.is_op ("//") || cur.is_op ("%")) {
                var t = advance ();
                left = new Binary (t.text, left, parse_pow (), t.line);
            }
            return left;
        }

        Expr parse_pow () throws Error {
            var left = parse_unary ();
            while (cur.is_op ("**")) {
                var t = advance ();
                left = new Binary ("**", left, parse_unary (), t.line);
            }
            return left;
        }

        Expr parse_unary (bool with_filter = true) throws Error {
            Expr node;
            if (cur.is_op ("-") || cur.is_op ("+")) {
                var t = advance ();
                deeper ();
                node = new Unary (t.text, parse_unary (false), t.line);
                nested--;
            } else {
                node = parse_primary ();
            }
            node = parse_postfix (node);
            if (with_filter)
                node = parse_filter_expr (node);
            return node;
        }

        Expr parse_primary () throws Error {
            var t = cur;
            switch (t.kind) {
            case Kind.NAME:
                advance ();
                switch (t.text) {
                case "true":
                case "True":
                    return new Const (new Bool (true), t.line);
                case "false":
                case "False":
                    return new Const (new Bool (false), t.line);
                case "none":
                case "None":
                    return new Const (new None (), t.line);
                }
                return new Name (t.text, t.line);
            case Kind.STRING:
                var b = new StringBuilder ();
                while (cur.kind == Kind.STRING)
                    b.append (advance ().text);
                return new Const (new Str (b.str), t.line);
            case Kind.INTEGER:
            case Kind.FLOAT:
                advance ();
                return new Const (t.value, t.line);
            case Kind.OP:
                if (t.text == "(") {
                    advance ();
                    var e = parse_tuple (true, true);
                    expect_op (")");
                    return e;
                }
                if (t.text == "[") {
                    advance ();
                    var items = new GenericArray<Expr> ();
                    while (!cur.is_op ("]")) {
                        if (items.length > 0)
                            expect_op (",");
                        if (cur.is_op ("]"))
                            break;
                        items.add (parse_expression ());
                    }
                    expect_op ("]");
                    return new Seq (items, false, t.line);
                }
                if (t.text == "{") {
                    advance ();
                    var keys = new GenericArray<Expr> ();
                    var values = new GenericArray<Expr> ();
                    while (!cur.is_op ("}")) {
                        if (keys.length > 0)
                            expect_op (",");
                        if (cur.is_op ("}"))
                            break;
                        keys.add (parse_expression ());
                        expect_op (":");
                        values.add (parse_expression ());
                    }
                    expect_op ("}");
                    return new DictLit (keys, values, t.line);
                }
                break;
            default:
                break;
            }
            throw fail ("unexpected '%s'".printf (t.describe ()));
        }

        Expr parse_postfix (owned Expr node) throws Error {
            while (true) {
                if (cur.is_op (".") || cur.is_op ("["))
                    node = parse_subscript (node);
                else if (cur.is_op ("("))
                    node = call (node);
                else
                    return node;
            }
        }

        Expr call (Expr node) throws Error {
            var line = cur.line;
            return new Call (node, parse_call_args (), line);
        }

        Expr parse_filter_expr (owned Expr node) throws Error {
            while (true) {
                if (cur.is_op ("|"))
                    node = parse_filter (node);
                else if (cur.is_name ("is"))
                    node = parse_test (node);
                else if (cur.is_op ("("))
                    node = call (node);
                else
                    return node;
            }
        }

        Expr parse_subscript (Expr node) throws Error {
            var t = advance ();
            if (t.text == ".") {
                var a = advance ();
                if (a.kind == Kind.NAME)
                    return new GetAttr (node, a.text, t.line);
                if (a.kind == Kind.INTEGER)
                    return new GetItem (node, new Const (a.value, a.line), t.line);
                throw fail ("expected name or number", a.line);
            }
            var args = new GenericArray<Expr> ();
            while (!cur.is_op ("]")) {
                if (args.length > 0)
                    expect_op (",");
                args.add (parse_subscribed ());
            }
            expect_op ("]");
            if (args.length == 1)
                return new GetItem (node, args[0], t.line);
            return new GetItem (node, new Seq (args, true, t.line), t.line);
        }

        Expr parse_subscribed () throws Error {
            var line = cur.line;
            Expr? start = null;
            if (!cur.is_op (":")) {
                var e = parse_expression ();
                if (!cur.is_op (":"))
                    return e;
                start = e;
            }
            advance ();
            Expr? stop = null;
            Expr? step = null;
            if (!cur.is_op ("]") && !cur.is_op (",") && !cur.is_op (":"))
                stop = parse_expression ();
            if (skip_op (":")) {
                if (!cur.is_op ("]") && !cur.is_op (","))
                    step = parse_expression ();
            }
            return new SliceLit (start, stop, step, line);
        }

        CallArgs parse_call_args () throws Error {
            expect_op ("(");
            var a = new CallArgs ();
            var need_comma = false;
            while (!cur.is_op (")")) {
                if (need_comma) {
                    expect_op (",");
                    if (cur.is_op (")"))
                        break;
                }
                if (cur.is_op ("*") || cur.is_op ("**"))
                    throw fail ("*args and **kwargs aren't supported");
                if (cur.kind == Kind.NAME && look ().is_op ("=")) {
                    var name = advance ().text;
                    advance ();
                    a.names.add (name);
                    a.named.add (parse_expression ());
                } else {
                    if (a.names.length > 0)
                        throw fail ("invalid syntax for function call expression");
                    a.pos.add (parse_expression ());
                }
                need_comma = true;
            }
            expect_op (")");
            return a;
        }

        string dotted_name () throws Error {
            var name = expect_kind (Kind.NAME).text;
            while (cur.is_op (".")) {
                advance ();
                name += "." + expect_kind (Kind.NAME).text;
            }
            return name;
        }

        Expr parse_filter (owned Expr node) throws Error {
            while (cur.is_op ("|")) {
                var line = advance ().line;
                var name = dotted_name ();
                if (!env.filters.contains (name))
                    throw new Error.ASSERTION ("%d\tNo filter named '%s'.".printf (line, name));
                var args = cur.is_op ("(") ? parse_call_args () : new CallArgs ();
                node = new FilterExpr (node, name, args, line);
            }
            return node;
        }

        Expr parse_test (Expr node) throws Error {
            var line = advance ().line;
            var negated = skip_name ("not");
            var name = dotted_name ();
            if (!env.tests.contains (name))
                throw new Error.ASSERTION ("%d\tNo test named '%s'.".printf (line, name));
            var args = new CallArgs ();
            if (cur.is_op ("(")) {
                args = parse_call_args ();
            } else if ((cur.kind == Kind.NAME || cur.kind == Kind.STRING || cur.kind == Kind.INTEGER
                        || cur.kind == Kind.FLOAT || cur.is_op ("(") || cur.is_op ("[") || cur.is_op ("{"))
                       && !cur.is_name ("else") && !cur.is_name ("or") && !cur.is_name ("and")) {
                if (cur.is_name ("is"))
                    throw fail ("You cannot chain multiple tests with is");
                args.pos.add (parse_postfix (parse_primary ()));
            }
            Expr e = new TestExpr (node, name, args, line);
            if (negated)
                e = new Unary ("not", e, line);
            return e;
        }
    }

    // ── The environment: filters, tests, globals ─────────────

    /* A parsed template, ready to draw */
    public class Doc : Object {
        public string name;
        Env env;
        GenericArray<Stmt> body;

        internal Doc (Env env, string name, GenericArray<Stmt> body) {
            this.env = env;
            this.name = name;
            this.body = body;
        }

        /* The template drawn with `context` (its keys are the names it knows, over the
         * globals). An error says the template's name and line: "kitty/x.tmpl:12: …". */
        public string render (Dict context) throws Error {
            var run = new Run (env);
            var globals = new Scope (run);
            env.globals.foreach ((k, v) => { globals.vars[k] = v; });
            var ctx = new Scope (run, globals);
            for (var i = 0; i < context.keys.length; i++)
                ctx.vars[context.keys[i].to_text ()] = context.values[i];
            var top = new Scope (run, ctx);
            var b = new StringBuilder ();
            try {
                run_body (body, top, b);
            } catch (Error e) {
                e.message = where (name, run.line) + e.message;
                throw e;
            }
            return b.str;
        }
    }

    string where (string name, int line) {
        return name != "" ? "%s:%d: ".printf (name, line) : "line %d: ".printf (line);
    }

    public class Env : Object {
        public HashTable<string, Value> globals = new HashTable<string, Value> (str_hash, str_equal);
        internal HashTable<string, Function> filters = new HashTable<string, Function> (str_hash, str_equal);
        internal HashTable<string, Function> tests = new HashTable<string, Function> (str_hash, str_equal);

        /* Jinja's filters, tests and globals that hyppuccin's templates use (and a few
         * more of the common ones) */
        public Env () {
            builtin_filters ();
            builtin_tests ();
            add_global ("range", new Function ("range", (a) => {
                a.limit ("range", 3);
                int64 start = 0, stop, step = 1;
                if (a.pos.length == 1) {
                    stop = a.need_int (0, "range");
                } else {
                    start = a.need_int (0, "range");
                    stop = a.need_int (1, "range");
                    if (a.pos.length == 3)
                        step = a.need_int (2, "range");
                }
                if (step == 0)
                    throw new Error.VALUE ("range() arg 3 must not be zero");
                var l = new List ();
                for (var i = start; step > 0 ? i < stop : i > stop;) {
                    l.add (new Int (i));
                    if (add_overflow (i, step, out i))
                        break;
                }
                return l;
            }));
            add_global ("dict", new Function ("dict", (a) => {
                a.limit ("dict", 0, a.names.data);
                var d = new Dict ();
                for (var i = 0; i < a.names.length; i++)
                    d[a.names[i]] = a.named[i];
                return d;
            }));
        }

        public void add_global (string name, Value v) {
            globals[name] = v;
        }

        public void add_filter (string name, owned Callable fn) {
            filters[name] = new Function (name, (owned) fn);
        }

        public void add_test (string name, owned Callable fn) {
            tests[name] = new Function (name, (owned) fn);
        }

        /* A template's text, read. `name` is what its errors begin with. */
        public Doc parse (string source, string name = "") throws Error {
            try {
                var body = new Parser (lex (source), this).parse_template ();
                return new Doc (this, name, body);
            } catch (Error e) {
                var tab = e.message.index_of_char ('\t');
                if (tab > 0)
                    e.message = where (name, int.parse (e.message.substring (0, tab))) + e.message.substring (tab + 1);
                throw e;
            }
        }

        /* parse (source, name), then render (context) */
        public string render (string source, Dict context, string name = "") throws Error {
            return parse (source, name).render (context);
        }

        void builtin_filters () {
            add_filter ("int", (a) => {
                a.limit ("int", 3, {"default", "base"});
                var v = a.get (0);
                var dflt = a.get (1, "default") ?? new Int (0);
                var b = a.get (2, "base");
                v.check ();
                var base_n = b == null ? 10 : a.need_int (2, "int", "base");
                if (v is Str) {
                    if (base_n != 0 && (base_n < 2 || base_n > 36))
                        throw new Error.VALUE ("int() base must be >= 2 and <= 36, or 0");
                    int64 r;
                    bool past;
                    if (parse_int (((Str) v).v, (int) base_n, out r, out past))
                        return new Int (r);
                    if (past)
                        throw too_big (((Str) v).v);
                } else if (v is Int) {
                    return new Int (((Int) v).v);
                }
                double d;
                if (v is Float || v is Str) {
                    if (to_float (v, out d)) {
                        if (d.is_nan () || (v is Str && d.is_infinity () != 0))
                            return dflt;
                        return new Int (whole (d));
                    }
                }
                return dflt;
            });
            add_filter ("float", (a) => {
                a.limit ("float", 2, {"default"});
                double d;
                if (to_float (a.get (0), out d))
                    return new Float (d);
                return a.get (1, "default") ?? new Float (0.0);
            });
            add_filter ("round", (a) => {
                a.limit ("round", 3, {"precision", "method"});
                var v = a.get (0);
                v.check ();
                var p = a.get (1, "precision") == null ? 0 : a.need_int (1, "round", "precision");
                var m = a.get (2, "method") == null ? "common" : a.need_str (2, "round", "method");
                if (m != "common" && m != "ceil" && m != "floor")
                    throw new Error.VALUE ("method must be common, ceil or floor");
                if (!is_number (v))
                    throw new Error.TYPE ("type %s doesn't define __round__ method".printf (v.type_name ()));
                if (m == "common") {
                    if (v is Int) {
                        if (p >= 0)
                            return new Int (((Int) v).v);
                        return new Int (whole (py_round ((double) ((Int) v).v, p)));
                    }
                    return new Float (py_round (((Float) v).v, p));
                }
                var scale = Math.pow (10, (double) p);
                var x = num (v) * scale;
                return new Float (((m == "ceil" ? Math.ceil (x) : Math.floor (x)) + 0.0) / scale);   // + 0.0: never -0.0
            });
            add_filter ("format", (a) => {
                var v = a.get (0);
                if (a.pos.length > 1 && a.names.length > 0)
                    throw new Error.VALUE ("can't handle positional and keyword arguments at the same time");
                Value args;
                if (a.names.length > 0) {
                    var d = new Dict ();
                    for (var i = 0; i < a.names.length; i++)
                        d[a.names[i]] = a.named[i];
                    args = d;
                } else {
                    var t = new Tuple ();
                    for (var i = 1; i < a.pos.length; i++)
                        t.add (a.pos[i]);
                    args = t;
                }
                return new Str (percent_format (v.str (), args));
            });
            add_filter ("replace", (a) => {
                a.limit ("replace", 4, {"count"});
                var s = a.get (0).str ();
                var old = a.get (1);
                var new_v = a.get (2);
                if (old == null || new_v == null)
                    throw new Error.TYPE ("do_replace() missing required arguments");
                var count = a.get (3, "count");
                int64 c = -1;
                if (count != null && !(count is None))
                    c = a.need_int (3, "replace", "count");
                return new Str (py_replace (s, old.str (), new_v.str (), c));
            });
            add_filter ("tojson", (a) => {
                a.limit ("tojson", 2, {"indent"});
                var ind = a.get (1, "indent");
                var indent = ind == null || (ind is None) ? -1 : (int) a.need_int (1, "tojson", "indent");
                var text = json_dumps (a.get (0), true, true, indent);
                return new Str (text.replace ("<", "\\u003c").replace (">", "\\u003e").replace ("&", "\\u0026")
                                    .replace ("'", "\\u0027"));
            });
            add_filter ("default", (a) => {
                a.limit ("default", 3, {"default_value", "boolean"});
                var v = a.get (0);
                var d = a.get (1, "default_value") ?? new Str ("");
                var b = a.get (2, "boolean");
                if (v is Undefined || (b != null && b.truth () && !v.truth ()))
                    return d;
                return v;
            });
            add_filter ("d", (a) => filters["default"].call (a));
            add_filter ("length", (a) => {
                a.limit ("length", 1);
                return new Int (a.get (0).len ());
            });
            add_filter ("count", (a) => filters["length"].call (a));
            add_filter ("join", (a) => {
                a.limit ("join", 2, {"d"});
                var items = a.get (0).iter ();
                var sep = a.get (1, "d");
                var sep_text = sep == null ? "" : sep.str ();
                var b = new StringBuilder ();
                for (var i = 0; i < items.length; i++) {
                    if (i > 0)
                        b.append (sep_text);
                    b.append (items[i].str ());
                }
                return new Str (b.str);
            });
            add_filter ("lower", (a) => { a.limit ("lower", 1); return new Str (a.get (0).str ().down ()); });
            add_filter ("upper", (a) => { a.limit ("upper", 1); return new Str (a.get (0).str ().up ()); });
            add_filter ("string", (a) => { a.limit ("string", 1); return new Str (a.get (0).str ()); });
            add_filter ("trim", (a) => {
                a.limit ("trim", 2, {"chars"});
                var c = a.get (1, "chars");
                return new Str (py_strip (a.get (0).str (), true, true, c == null || (c is None) ? null : c.str ()));
            });
            add_filter ("abs", (a) => {
                a.limit ("abs", 1);
                var v = a.get (0);
                v.check ();
                if (v is Int)
                    return ((Int) v).v < 0 ? negate ("-", v) : new Int (((Int) v).v);   // true is 1
                if (v is Float)
                    return new Float (Math.fabs (((Float) v).v));
                throw new Error.TYPE ("bad operand type for abs(): '%s'".printf (v.type_name ()));
            });
        }

        void builtin_tests () {
            add_test ("defined", (a) => new Bool (!(a.get (0) is Undefined)));
            add_test ("undefined", (a) => new Bool (a.get (0) is Undefined));
            add_test ("none", (a) => { a.get (0).check (); return new Bool (a.get (0) is None); });
            add_test ("number", (a) => { a.get (0).check (); return new Bool (is_number (a.get (0))); });
            add_test ("string", (a) => { a.get (0).check (); return new Bool (a.get (0) is Str); });
            add_test ("mapping", (a) => { a.get (0).check (); return new Bool (a.get (0) is Dict); });
            add_test ("sequence", (a) => {
                var v = a.get (0);
                v.check ();
                return new Bool (v is Str || v is List || v is Dict);
            });
            add_test ("iterable", (a) => {
                var v = a.get (0);
                v.check ();
                return new Bool (v is Str || v is List || v is Dict);
            });
            add_test ("true", (a) => { a.get (0).check (); return new Bool (a.get (0) is Bool && ((Bool) a.get (0)).v != 0); });
            add_test ("false", (a) => { a.get (0).check (); return new Bool (a.get (0) is Bool && ((Bool) a.get (0)).v == 0); });
            add_test ("even", (a) => new Bool (equal (binary ("%", a.get (0), new Int (2)), new Int (0))));
            add_test ("odd", (a) => new Bool (equal (binary ("%", a.get (0), new Int (2)), new Int (1))));
            add_test ("divisibleby", (a) => {
                var n = a.get (1);
                if (n == null)
                    throw new Error.TYPE ("test_divisibleby() missing 1 required positional argument: 'num'");
                return new Bool (equal (binary ("%", a.get (0), n), new Int (0)));
            });
        }
    }
}
