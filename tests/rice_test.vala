/* rice's checks: its template language (tools/template.vala) and its drawing half
 * (rice.vala), for ./test. Each check is a line, "PASS name" or "FAIL name<TAB>detail".
 *
 *   rice-test TREE    TREE: the scratch copy (or the project); only read. Its templates,
 *                     themes and rice.toml are copied into a folder of the test's own,
 *                     drawn there with the test's own HOME, ~/.cache and ~/.local/state,
 *                     and stand-in hyprctl, ffprobe and ffmpeg first on PATH, so the real
 *                     desktop is never asked and nothing of yours is written.
 *
 * The engine's expected texts are what Jinja2 drew from the same templates (rice's
 * settings), so each check holds the Vala to Jinja's behaviour. */

int failed = 0;

void check (string name, bool ok, string? detail = "") {
    if (ok) {
        print ("PASS %s\n", name);
    } else {
        print ("FAIL %s\t%s\n", name, (detail ?? "").make_valid ().replace ("\n", "⏎"));
        failed++;
    }
}

// ── The engine: every construct, filter and error ──

/* name, template, what Jinja drew (or the error it said, with the line in front). A colour is
   spelt "#" + its digits: rice check reads this file for colours typed by hand. */
const string[] CASES = {
    "engine: {{ }} writes str (), the last newline kept",
        "a{{ x }}b\n",
        "a3b\n",
    "engine: floats as Python's repr",
        "{{ f }} {{ 1/3 }} {{ 0.1 + 0.2 }} {{ 1e16 }} {{ 1e15 }} {{ 1e-5 }} {{ 0.0001 }} {{ 2.0 }} {{ -0.0 }} {{ 1.5e300 }}",
        "2.5 0.3333333333333333 0.30000000000000004 1e+16 1000000000000000.0 1e-05 0.0001 2.0 -0.0 1.5e+300",
    "engine: arithmetic as Python's",
        "{{ 7 // 2 }} {{ -7 // 2 }} {{ -7 % 3 }} {{ 7.5 // 2 }} {{ -7.5 % 2 }} {{ 2 ** 10 }} {{ 2 ** -1 }} {{ 3 * 'ab' }} {{ [0] * 2 }} {{ 1 + 2.0 }} {{ 6 / 3 }} {{ -2 ** 2 }} {{ 2 * 3 + 4 }} {{ 2 + 3 * 4 }} {{ (2 + 3) * 4 }}",
        "3 -4 2 3.0 0.5 1024 0.5 ababab [0, 0] 3.0 2.0 4 10 14 20",
    "engine: None, bools, lists, dicts, tuples",
        "{{ n }} {{ t }} {{ l }} {{ d }} {{ (1,) }} {{ (1, 'a') }} {{ () }} {{ s }} {{ [] }} {{ {} }}",
        "None True [1, 2, 3] {'b': 1, 'a': 2} (1,) (1, 'a') () héllo [] {}",
    "engine: ~ joins as text",
        "{{ 'a' ~ 1 ~ none ~ 2.50 }}",
        "a1None2.5",
    "engine: comparisons, in, not",
        "{{ 1 < 2 < 3 }} {{ 3 > 2 > 2 }} {{ 1 == 1.0 }} {{ 'a' != 'a' }} {{ 'é' in s }} {{ 'z' not in s }} {{ 2 in l }} {{ 'b' in d }} {{ not e }} {{ 'ab' < 'b' }} {{ [1, 2] < [1, 3] }} {{ 2 >= 2.0 }}",
        "True False True False True True True True True True True True",
    "engine: and / or give an operand",
        "{{ x and 'yes' }} {{ e or 'empty' }} {{ 0 or n }} {{ none and 1 }}",
        "yes empty None None",
    "engine: conditional expressions",
        "{{ 'big' if x > 2 else 'small' }} [{{ 'no' if x > 5 }}] {{ 1 if 0 else 2 if 0 else 3 }}",
        "big [] 3",
    "engine: if / elif / else",
        "<% if x == 1 %>one<% elif x == 3 %>three<% else %>other<% endif %><% if n %>N<% elif e %>E<% else %>-<% endif %><% if t %>T<% endif %>",
        "three-T",
    "engine: for: unpacking, loop.*, else",
        "<% for k, v in d.items() %>{{ loop.index }}{{ k }}={{ v }}{{ ',' if not loop.last }}<% endfor %>|<% for i in [] %>x<% else %>empty<% endfor %>|<% for c in 'ab' %>{{ loop.index0 }}{{ c }}{{ loop.first }}{{ loop.length }}{{ loop.revindex0 }}<% endfor %>|<% for (a, b), z in [((1, 2), 3)] %>{{ a }}{{ b }}{{ z }}<% endfor %>",
        "1b=1,2a=2|empty|0aTrue211bFalse20|123",
    "engine: for: dict keys, a filter, nested loops",
        "<% for k in d %>{{ k }}<% endfor %> <% for i in l if i > 1 %>{{ i }}{{ loop.revindex }}<% endfor %> <% for i in [1, 2] %><% for j in 'ab' %>{{ i }}{{ j }}{{ loop.index }}<% endfor %>{{ loop.index }};<% endfor %> <% for i in l %>{{ loop.cycle('a', 'b') }}<% endfor %>",
        "ba 2231 1a11b21;2a12b22; aba",
    "engine: set, and a loop's own scope",
        "<% set y = x * 2 %>{{ y }}<% for i in [1] %><% set y = 0 %>{{ y }}<% endfor %>{{ y }}<% set a, b = 1, 2 %>{{ a }}{{ b }}<% set z %>in {{ x }}<% endset %>[{{ z }}]",
        "60612[in 3]",
    "engine: macros: arguments, defaults, keywords",
        "<% macro m(a, b='B') %>{{ a }}-{{ b }}<% endmacro %>{{ m(1) }} {{ m(1, 2) }} {{ m(b=3, a=4) }}<% macro b(x) %><% if x %>true<% else %>false<% endif %><% endmacro %> {{ b(t) }} {{ b(e) }}",
        "1-B 1-2 4-3 true false",
    "engine: whitespace control with -",
        "a  <%- if true -%>  b  <%- endif %>\n  c <# note #>d\n  <#- note -#>  e {{- x -}} f\n<% if true %>\n  g\n<% endif %>\n",
        "ab\n  c de3f\n\n  g\n\n",
    "engine: comments are left out",
        "x<# a comment {{ nope }} <% if %> #>y",
        "xy",
    "engine: string literals and their escapes",
        "{{ 'it' 's' }}|{{ \"tab\\there\" }}|{{ 'a\\nb' }}|{{ '\\x41\\u00e9\\U0001F600' }}|{{ 'back\\\\slash' }}|{{ 'q\\'s' }}|{{ \"%-5s|\" % 'é' }}|{{ '\\d' }}",
        "its|tab\there|a\nb|Aé😀|back\\slash|q's|é    ||\\d",
    "engine: subscripts, slices, attributes",
        "{{ s[1] }}{{ s[-1] }}{{ s[1:3] }}{{ l[::-1] }}{{ l[1:] }}{{ 'abcdef'[::2] }}{{ d['a'] }}{{ d.b }}{{ l.0 }}{{ (1, 2, 3)[1:] }}{{ 'abc'[-2:] }}{{ l[:-1] }}",
        "éoél[3, 2, 1][2, 3]ace211(2, 3)bc[1, 2]",
    "engine: dict methods",
        "{{ ns.ui }} {{ ns['size'] }} {{ d.get('z', 'dflt') }} {{ d.get('a') }} {{ d.get('z') }} {{ d.items() }} {{ d.keys() }} {{ d.values() }} {{ {400: 'R', 500: 'M'}.get(500.0, 'x') }}",
        "Ubuntu 13 dflt 2 None dict_items([('b', 1), ('a', 2)]) dict_keys(['b', 'a']) dict_values([1, 2]) M",
    "engine: str methods",
        "{{ 'ab'.ljust(5, '.') }}|{{ 'ab'.rjust(5) }}|{{ 'ab'.center(5, '*') }}|{{ 'ab'.center(6, '*') }}|{{ 'AbC'.upper() }}{{ 'AbC'.lower() }}|{{ '  x '.strip() }}|{{ 'xxaxx'.strip('x') }}|{{ ' a '.lstrip() }}|{{ ' a '.rstrip() }}|{{ 'a,b,,c'.split(',') }}|{{ ' a  b '.split() }}|{{ 'a b c'.split(None, 1) }}|{{ '-'.join(['a', 'b']) }}|{{ 'abc'.startswith('ab') }}{{ 'abc'.endswith(('x', 'c')) }}|{{ 'aaa'.replace('a', 'b', 2) }}|{{ 'f0320'.rjust(8, '0') }}",
        "ab...|   ab|**ab*|**ab**|ABCabc|x|a|a | a|['a', 'b', '', 'c']|['a', 'b']|['a', 'b c']|a-b|TrueTrue|bba|000f0320",
    "engine: filters int and float",
        "{{ '7' | int }} {{ 'ff' | int(base=16) }} {{ '0x1F' | int(base=16) }} {{ 'x' | int }} {{ 'x' | int(5) }} {{ '3.9' | int }} {{ 3.9 | int }} {{ -3.9 | int }} {{ true | int }} {{ ' 1_000 ' | int }} {{ '2.5' | float }} {{ 'x' | float }} {{ 3 | float }} {{ ' inf ' | float }} {{ none | int }}",
        "7 255 31 0 5 3 3 -3 1 1000 2.5 0.0 3.0 inf 0",
    "engine: int: a long number with something after it isn't one",
        "{{ '99999999999999999999px' | int(7) }} {{ 'ffffffffffffffffffffzz' | int(3, 16) }} {{ '99999999999999999999_' | int(7) }}",
        "7 3 7",
    "engine: abs, of true too",
        "{{ -3 | abs }} {{ 3 | abs }} {{ true | abs }} {{ -2.5 | abs }}",
        "3 3 1 2.5",
    "engine: filter round (a tie goes to even)",
        "{{ 2.5 | round }} {{ 3.5 | round }} {{ 2.675 | round(2) }} {{ 7 | round }} {{ 1250.0 | round(-2) }} {{ 1350.0 | round(-2) }} {{ 1.21 | round(1, 'ceil') }} {{ 1.29 | round(1, 'floor') }} {{ (0.7 * 255) | round | int }} {{ 0.125 | round(2) }} {{ 15 | round(-1) }}",
        "2.0 4.0 2.67 7 1200.0 1400.0 1.3 1.2 178 0.12 20",
    "engine: filter format and % (Python's printf)",
        "{{ '%02x' | format(204) }}|{{ '%-12s|' | format('ab') }}|{{ '%5.2f' | format(3.14159) }}|{{ '%s and %r' | format('a', 'b') }}|{{ '%(n)s' | format(n=1) }}|{{ '%d%%' | format(50) }}|{{ '%+d %x %X %o %e %g %#x %05d %.3s %c %i' | format(5, 255, 255, 8, 12345.678, 0.0001, 255, -42, 'abcdef', 65, 7.9) }}|{{ '%-4s|' | format('é') }}|{{ '%s' % (1, 2) | string }}|{{ '%.4f, %.4f' % (1 / 3, 2) }}|{{ '%s' % [1] }}|{{ '%5x|%-5X|%05x' % (-255, 255, -1) }}|{{ '%*d|%.*f' % (5, 42, 2, 3.14159) }}",
        "cc|ab          || 3.14|a and 'b'|1|50%|+5 ff FF 10 1.234568e+04 0.0001 0xff -0042 abc A 7|é   ||(1, 2)|0.3333, 2.0000|[1]|  -ff|FF   |-0001|   42|3.14",
    "engine: filter replace",
        "{{ 'a#b#c' | replace('#', '##') }} {{ 'aaa' | replace('a', 'b', 2) }} {{ 12 | replace('1', 'x') }} {{ 'ab' | replace('', '-') }}",
        "a##b##c bba x2 -a-b-",
    "engine: filter tojson (sorted, ASCII, HTML-safe)",
        "{{ d | tojson }} {{ s | tojson }} {{ \"<a & 'b'>\" | tojson }} {{ [1, 2.5, none, true, 1e16] | tojson }} {{ {'k': (1,), 'a': none} | tojson }} {{ '😀' | tojson }}\n{{ d | tojson(2) }}",
        "{\"a\": 2, \"b\": 1} \"h\\u00e9llo\" \"\\u003ca \\u0026 \\u0027b\\u0027\\u003e\" [1, 2.5, null, true, 1e+16] {\"a\": null, \"k\": [1]} \"\\ud83d\\ude00\"\n{\n  \"a\": 2,\n  \"b\": 1\n}",
    "engine: filters default, length, join, case, string, trim, abs",
        "{{ none | default('d') }} {{ nope | default('dd') }} {{ '' | default('e', true) }} {{ nope | d('x') }} {{ l | length }} {{ s | length }} {{ d | count }} {{ l | join(',') }} {{ 'ab' | join }} {{ s | upper }} {{ 'AB' | lower }} {{ 3 | string }} [{{ '  t ' | trim }}] {{ 'xtx' | trim('x') }} {{ -3 | abs }} {{ -2.5 | abs }}",
        "None dd e x 3 5 2 1,2,3 ab HÉLLO ab 3 [t] t 3 2.5",
    "engine: tests (is …)",
        "{{ x is defined }} {{ nope is undefined }} {{ nope is defined }} {{ n is none }} {{ x is number }} {{ s is string }} {{ d is mapping }} {{ l is sequence }} {{ x is odd }} {{ 4 is even }} {{ 9 is divisibleby 3 }} {{ 9 is divisibleby(4) }} {{ x is not string }} {{ t is true }} {{ e is false }} {{ x is iterable }}",
        "True True False True True True True True True True True False True True False False",
    "engine: globals range and dict",
        "<% for i in range(1, 7, 2) %>{{ i }}<% endfor %><% for i in range(3) %>{{ i }}<% endfor %><% for i in range(3, 0, -1) %>{{ i }}<% endfor %> {{ dict(a=1, b='x') }}",
        "135012321 {'a': 1, 'b': 'x'}",
    "engine: literals",
        "{{ [1, 'a', [2], ] }} {{ {'k': (1, 2), } }} {{ 0x1f }} {{ 0o17 }} {{ 0b101 }} {{ 1_000 }} {{ 1.5e3 }} {{ 2E-3 }} {{ True }} {{ False }} {{ none }} {{ (1) }}",
        "[1, 'a', [2]] {'k': (1, 2)} 31 15 5 1000 1500.0 0.002 True False None 1",
    "engine: repr of text",
        "{{ ['a\\'b', 'c\"d', 'e\\nf', 'é', 'x\\ty', 'both\\'\"'] }}",
        "[\"a'b\", 'c\"d', 'e\\nf', 'é', 'x\\ty', 'both\\'\"']",
    "engine: rice's Color: a str with .hex, .rgb, .ansi, .mix",
        "{{ c }} {{ c.hex }} {{ c.rgb }} {{ c.ansi }} {{ c.mix('#000000', 0.5) }} {{ c.mix('#ffffff', 0.25) }} {{ c ~ '!' }} {{ c.upper() }} {{ c[1:3] }} {{ c.channels() }} {{ c == '#" + "89b4fa' }} {{ c | tojson }} {{ [c] }}",
        "#" + "89b4fa 89b4fa 137, 180, 250 137;180;250 #" + "445a7d #" + "a6c7fb #" + "89b4fa! #" + "89B4FA 89 [137, 180, 250] True "
            + "\"#" + "89b4fa\" ['#" + "89b4fa']",
    "engine: rice's gradient, merge, glyph",
        "<% for col in gradient(9, c, c.mix('#" + "ff0000', 1), c.mix('#" + "00ff00', 1)) %>{{ col }} <% endfor %>{{ gradient(1, c) }} {{ gradient(3, c) }} {{ merge(d, {'a': 9, 'z': 0}) }} {{ glyph('F033E') | tojson }} {{ glyph('41') }}",
        "#" + "89b4fa #" + "a687bc #" + "c45a7d #" + "e22d3e #" + "ff0000 #" + "bf4000 #" + "808000 #" + "40bf00 #" + "00ff00 "
            + "['#" + "89b4fa'] ['#" + "89b4fa', '#" + "89b4fa', '#" + "89b4fa'] {'b': 1, 'a': 9, 'z': 0} \"\\udb80\\udf3e\" A",
    "engine: rice's filters json, lua, hyprlang, markup, pt",
        "{{ d | json }}\n{{ ['é', 1.0] | json }} {{ 'say \"é\"\\n' | lua }} {{ 'a#b\\nc' | hyprlang }} {{ '<b>&</b>' | markup }} {{ 14 | pt }} {{ 16 | pt }} {{ 21.25 | pt }} {{ '13' | pt }} {{ 0.1 | pt }}",
        "{\n  \"b\": 1,\n  \"a\": 2\n}\n[\n  \"é\",\n  1.0\n] \"say \\\"é\\\"\\n\" a##b c &lt;b&gt;&amp;&lt;/b&gt; 10.5 12 15.9 9.8 0.1",
    "engine: split and replace: arguments by name, and the rest as it is",
        "{{ 'a b  '.split(none, 1) }} {{ 'a b c'.split(maxsplit=1) }} {{ 'a,b'.split(sep=',') }} {{ 'aaa'.replace('a', 'b', count=1) }}",
        "['a', 'b  '] ['a', 'b c'] ['a', 'b'] baa",
    "engine: numbers at the end of what int64 holds",
        "{{ 1 ** 9223372036854775807 }} {{ (-1) ** 9223372036854775807 }} {{ 0 ** 0 }} {{ range(9223372036854775800, 9223372036854775807, 5) | length }} {{ 'abc'[1::9223372036854775807] }} {{ 1e3 }}",
        "1 -1 1 2 b 1000.0",
    "engine: int of inf, a rounded -0.4, and a width past the usual",
        "{{ 'inf' | int }} {{ (-0.4) | round(0, 'ceil') }} {{ '%.3000f' | format(1.5) | length }} {{ '%3000.1f' | format(1.5) | length }}",
        "0 0.0 3002 3000",
    "engine: a name set in a for's else stays there",
        "<% set y = 1 %><% for i in [] %><% else %><% set y = 2 %>{{ y }}<% endfor %>{{ y }}<% set z %><% set y = 3 %>{{ y }}<% endset %>{{ z }}{{ y }}",
        "2131",
    "engine: lua writes a control character Lua's way",
        "{{ 'a\\x1bb\\\\u001b' | lua }}",
        "\"a\\u{001b}b\\\\u001b\"",
    "engine error: round past int64",
        "{{ 9223372036854775807 | round(-1) }}",
        "t:1: a number too big: 9.223372036854776e+18",
    "engine error: abs past int64",
        "{{ (-9223372036854775807 - 1) | abs }}",
        "t:1: a number too big: 0 - -9223372036854775808",
    "engine error: int past int64, in hex",
        "{{ '0xffffffffffffffffff' | int(base=16) }}",
        "t:1: a number too big: 0xffffffffffffffffff",
    "engine error: a NUL in text",
        "{{ 'a\\x00b' }}",
        "t:1: illegal Unicode character",
    "engine error: a NUL in text, in octal",
        "{{ 'a\\0b' }}",
        "t:1: illegal Unicode character",
    "engine error: a gradient with no colours",
        "{{ gradient(3) }}",
        "t:1: gradient() needs at least one colour",
    "engine error: an undefined name",
        "a\n{{ nope }}",
        "t:2: 'nope' is undefined",
    "engine error: an attribute an NS lacks",
        "x\n{{ ns.nope }}",
        "t:2: '__main__.NS object' has no attribute 'nope'",
    "engine error: an attribute a dict lacks",
        "{{ d.z }}",
        "t:1: 'dict object' has no attribute 'z'",
    "engine error: an item a list lacks",
        "\n\n{{ l[5] }}",
        "t:3: list object has no element 5",
    "engine error: an item through an undefined",
        "{{ nope.x }}",
        "t:1: 'nope' is undefined",
    "engine error: an undefined in arithmetic",
        "{{ nope + 1 }}",
        "t:1: 'nope' is undefined",
    "engine error: an undefined macro argument",
        "<% macro m(a) %>{{ a }}<% endmacro %>{{ m() }}",
        "t:1: parameter 'a' was not provided",
    "engine error: an attribute of an int",
        "{{ x.y.z }}",
        "t:1: 'int object' has no attribute 'y'",
    "engine error: no such filter",
        "{{ x | nofilter }}",
        "t:1: No filter named 'nofilter'.",
    "engine error: no such test",
        "{{ x is nothing }}",
        "t:1: No test named 'nothing'.",
    "engine error: a tag without its expression",
        "<% if %>",
        "t:1: Expected an expression, got 'end of statement block'",
    "engine error: an unclosed for",
        "<% for i in l %>\n",
        "t:2: Unexpected end of template. Jinja was looking for the following tags: 'endfor' or 'else'. The innermost block that needs to be closed is 'for'.",
    "engine error: an unknown tag",
        "<% foo %>",
        "t:1: Encountered unknown tag 'foo'.",
    "engine error: division by zero",
        "{{ 1 / 0 }}",
        "t:1: division by zero",
    "engine error: %x of a float",
        "{{ '%x' | format(1.5) }}",
        "t:1: %x format: an integer is required, not float",
    "engine error: too few values to unpack",
        "<% for a, b in [[1]] %><% endfor %>",
        "t:1: not enough values to unpack (expected 2, got 1)",
    "engine error: unpacking an int",
        "<% for a, b in [1] %><% endfor %>",
        "t:1: cannot unpack non-iterable int object",
    "engine error: adding text to a number",
        "{{ 1 + 'a' }}",
        "t:1: unsupported operand type(s) for +: 'int' and 'str'",
    "engine error: too few % arguments",
        "{{ '%s %s' % (1,) }}",
        "t:1: not enough arguments for format string",
    "engine error: a macro given too much",
        "<% macro m(a) %><% endmacro %>{{ m(1, 2) }}",
        "t:1: macro 'm' takes not more than 1 argument(s)",
    "engine error: an unclosed comment",
        "a <# b",
        "t:1: Missing end of comment tag",
    "engine error: a whole number too big, written",
        "\n{{ 9223372036854775808 }}",
        "t:2: a number too big: 9223372036854775808",
    "engine error: a whole number too big, times",
        "{{ 9223372036854775807 * 60 }}",
        "t:1: a number too big: 9223372036854775807 * 60",
    "engine error: a whole number too big, plus and minus",
        "{{ -9223372036854775807 - x }}",
        "t:1: a number too big: -9223372036854775807 - 3",
    "engine error: a whole number too big, to a power",
        "{{ 10 ** 19 }}",
        "t:1: a number too big: 10 ** 19",
    "engine: the lowest whole number, divided by -1",
        "{{ (-9223372036854775807 - 1) % -1 }}",
        "0",
    "engine error: the lowest whole number, divided by -1",
        "{{ (-9223372036854775807 - 1) // -1 }}",
        "t:1: a number too big: -9223372036854775808 // -1",
    "engine error: a float too big for a whole number",
        "{{ 1e300 | round | int }}",
        "t:1: a number too big: 1e+300",
    "engine error: a float too big for %d",
        "{{ '%d' % 1e19 }}",
        "t:1: a number too big: 1e+19",
    "engine error: a macro that calls itself without an end",
        "<% macro m(a) %>\n{{ m(a) }}<% endmacro %>\n{{ m(1) }}",
        "t:2: macro 'm' calls itself without an end",
    "engine: a macro that calls itself, with an end",
        "<% macro m(n) %>{{ n }}<% if n > 1 %>{{ m(n - 1) }}<% endif %><% endmacro %>{{ m(5) }}{{ m(2) }}",
        "5432121",
    "engine: dicts are the same with the same keys and values, in any order",
        "{{ {'a': 1} == {'a': 1, 'b': 2} }} {{ {'a': 1, 'b': 2} == {'b': 2, 'a': 1} }} {{ {'a': 1, 'b': 2} == {'b': 3, 'a': 1} }}",
        "False True False",
    "engine: what has no emptiness of its own is true",
        "<% macro m() %><% endmacro %><% if m %>macro<% endif %><% for i in [1] %><% if loop %> loop<% endif %><% endfor %>",
        "macro loop",
    "engine: a macro with two names and no defaults",
        "<% macro m(a, b) %>{{ a }}{{ b }}<% endmacro %>{{ m(1, 2) }}",
        "12",
    "engine error: a macro's name without a default, after one with",
        "<% macro m(a=1, b) %><% endmacro %>",
        "t:1: non-default argument follows default argument",
    "engine error: abs takes the number alone",
        "{{ 3|abs(1) }}",
        "t:1: abs() takes at most 1 argument (2 given)",
    "engine error: an escape that isn't a character",
        "\n{{ '\\ud800' }}",
        "t:2: illegal Unicode character",
};

Template.Dict engine_context () {
    var ctx = new Template.Dict ();
    ctx["x"] = new Template.Int (3);
    ctx["f"] = new Template.Float (2.5);
    ctx["s"] = new Template.Str ("héllo");
    ctx["l"] = new Template.List.of ({new Template.Int (1), new Template.Int (2), new Template.Int (3)});
    var d = new Template.Dict ();
    d["b"] = new Template.Int (1);
    d["a"] = new Template.Int (2);
    ctx["d"] = d;
    ctx["n"] = new Template.None ();
    ctx["t"] = new Template.Bool (true);
    ctx["e"] = new Template.Str ("");
    ctx["c"] = new Rice.Color ("#" + "89B4FA");
    var ns = new Rice.NS ();
    ns["ui"] = new Template.Str ("Ubuntu");
    ns["size"] = new Template.Int (13);
    ctx["ns"] = ns;
    return ctx;
}

void engine () {
    var env = Rice.environment ();
    var ctx = engine_context ();
    for (var i = 0; i + 2 < CASES.length; i += 3) {
        string got;
        try {
            got = env.parse (CASES[i + 1], "t").render (ctx);
        } catch (Template.Error e) {
            got = e.message;
        }
        check (CASES[i], got == CASES[i + 2], "drew %s, Jinja %s".printf (Template.str_repr (got), Template.str_repr (CASES[i + 2])));
    }
    // text nested without an end is an error, not a crash; what anyone writes draws
    string[] deep = {};
    foreach (var way in new string[] {"(", "-", "not ", "[", "1 if 1 else "}) {
        foreach (var n in new int[] {50, 20000}) {
            var b = new StringBuilder ();
            for (var i = 0; i < n; i++)
                b.append (way);
            b.append ("1");
            if (way == "(" || way == "[")
                b.append (string.nfill (n, way == "(" ? ')' : ']'));
            try {
                env.parse ("{{ " + b.str + " }}", "t");
                deep += "draws";
            } catch (Template.Error e) {
                deep += "inside each other" in e.message ? "refused" : e.message;
            }
        }
    }
    check ("engine: brackets, nots and minus signs inside each other: 50 are fine, 20,000 are refused",
           string.joinv (" ", deep) == "draws refused draws refused draws refused draws refused draws refused", string.joinv (" ", deep));
    // a parse error says the template's name and line too
    try {
        env.parse ("a\n\n{{ x | }}", "kitty/x.tmpl");
        check ("engine error: a syntax error names the template and its line", false, "no error");
    } catch (Template.Error e) {
        check ("engine error: a syntax error names the template and its line",
               e.message.has_prefix ("kitty/x.tmpl:3: ") && e is Template.Error.SYNTAX, e.message);
    }
    // Python's numbers, which the templates' text depends on
    string[] reprs = {Common.float_repr (0.1), Common.float_repr (1e22), Common.float_repr (123456789.125),
                      Common.float_repr (5e-324), Common.float_repr (double.INFINITY)};
    check ("engine: float_repr as Python's repr", string.joinv (" ", reprs) == "0.1 1e+22 123456789.125 5e-324 inf",
           string.joinv (" ", reprs));
    check ("engine: py_round rounds the exact value, a tie to even",
           Template.py_round (2.675, 2) == 2.67 && Template.py_round (0.5, 0) == 0.0 && Template.py_round (1.5, 0) == 2.0
           && Template.py_round (25.0, -1) == 20.0 && Template.py_round (35.0, -1) == 40.0 && Template.py_round (-2.5, 0) == -2.0,
           "%g %g %g %g".printf (Template.py_round (2.675, 2), Template.py_round (0.5, 0), Template.py_round (25.0, -1),
                                 Template.py_round (-2.5, 0)));
}

// ── Drawing a copy of the project ──

string tmp;
string root;

void save (string path, string text, int mode = 0644) {
    DirUtils.create_with_parents (Path.get_dirname (path), 0755);
    try {
        FileUtils.set_contents (path, text);
    } catch (FileError e) {
        error ("rice-test: %s", e.message);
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

/* the first line of a drawn file that starts so ("" if none) */
string line (string file, string prefix) {
    foreach (var l in text_of (Path.build_filename (root, file)).split ("\n"))
        if (l.has_prefix (prefix))
            return l;
    return "";
}

/* TREE's templates (their modes too), themes and rice.toml, in the test's own folder */
void copy_tree (string tree) {
    Environment.set_variable ("HYPPUCCIN_ROOT", tree, true);
    foreach (var t in Rice.templates ()) {
        Posix.Stat st;
        Posix.stat (t, out st);
        save (Path.build_filename (root, Rice.rel (t)), text_of (t), (int) (st.st_mode & 0777));
    }
    try {
        var dir = Dir.open (Path.build_filename (tree, "themes"));
        string? f;
        while ((f = dir.read_name ()) != null)
            if (f.has_suffix (".toml"))
                save (Path.build_filename (root, "themes", f), text_of (Path.build_filename (tree, "themes", f)));
    } catch (FileError e) {
        check ("the tree has themes", false, e.message);
    }
    save (Path.build_filename (root, "shipped.toml"), text_of (Path.build_filename (tree, "rice.toml")));
    Environment.set_variable ("HYPPUCCIN_ROOT", root, true);
}

/* rice.toml as given, then drawn: what changed, and what rice said ("" when it drew) */
string[] draw (string lead, out string said) {
    save (Path.build_filename (root, "rice.toml"), lead);
    said = "";
    try {
        return Rice.render_all (Rice.context ());
    } catch (Rice.Exit e) {
        said = e.message;
    } catch (Error e) {
        said = "error: " + e.message;
    }
    return {};
}

/* whether a drawn file has this very line; "" if so, else its lines that start the same */
string missing (string file, string want) {
    var lines = text_of (Path.build_filename (root, file)).split ("\n");
    foreach (var l in lines)
        if (l == want)
            return "";
    var start = want.substring (0, int.min (8, want.length));
    var detail = "not there; ";
    foreach (var l in lines)
        if (l.has_prefix (start))
            detail += l + "  ";
    return detail;
}

void stand_ins () {
    var bin = Path.build_filename (tmp, "bin");
    save (Path.build_filename (bin, "hyprctl"),
           "#!/bin/sh\n# the test's stand-in: only `hyprctl monitors -j`, from monitors.json beside it\n"
           + "[ \"$1 $2\" = \"monitors -j\" ] && [ -f \"${0%/*}/monitors.json\" ] && exec cat \"${0%/*}/monitors.json\"\nexit 1\n", 0755);
    save (Path.build_filename (bin, "ffprobe"), "#!/bin/sh\necho 3840,2160\n", 0755);
    save (Path.build_filename (bin, "ffmpeg"), "#!/bin/sh\nfor a; do last=$a; done\nprintf '%s\\n' \"$*\" > \"$last\"\n", 0755);
    save (Path.build_filename (bin, "monitors.json"), "[{\"name\": \"DP-1\", \"width\": 1920, \"height\": 1080, \"transform\": 0}]");
    Environment.set_variable ("PATH", bin + ":" + (Environment.get_variable ("PATH") ?? "/usr/bin"), true);
}

/* Each letter of word in its colour (rrggbb), as hyprlock's markup spells it:
   <span foreground='##rrggbb'>h</span>… (the "#" added here: rice check reads this file). */
string letters (string word, string[] colours) {
    var b = new StringBuilder ();
    for (var i = 0; i < word.length; i++)
        b.append ("<span foreground='##" + colours[i] + "'>" + word.substring (i, 1) + "</span>");
    return b.str;
}

void drawing (string tree) {
    copy_tree (tree);
    var n_templates = Rice.templates ().length;
    check ("the copy has the project's templates", n_templates > 20, n_templates.to_string ());
    var wallpaper = Path.build_filename (tmp, "home/Pictures/wallpapers/hyppuccin-hacker-clean-catppuccin-mocha-4k.png");
    save (wallpaper, "png");

    string said;
    var changed = draw ("", out said);
    check ("an empty rice.toml (every setting at its default) draws every template",
           said == "" && changed.length == n_templates, said);
    if (said != "")
        return;
    check ("what changed is listed in the templates' order",
           changed[0] == "btop/themes/rice.theme" && changed[changed.length - 1] == "tmux/theme.conf",
           string.joinv (" ", changed));
    var again = draw ("", out said);
    check ("drawn again, nothing changes", said == "" && again.length == 0, said + string.joinv (" ", again));

    // what the defaults draw (Jinja drew the same)
    string[] lines = {
        "kitty/theme.conf", "# kitty colours, font, tab icons and cursor (catppuccin-mocha). Generated by `rice apply` from theme.conf.tmpl. Edit that, rice.toml or themes/catppuccin-mocha.toml instead",
        "kitty/theme.conf", "font_size   12",
        "kitty/theme.conf", "cursor_trail               3",
        "kitty/theme.conf", "color0  #" + "11111b",
        "desktop/theme.ini", "display=26",
        "desktop/theme.ini", "xxs=2",
        "desktop/theme.ini", "scrolling=green",
        "desktop/theme.ini", "city=London",
        "desktop/theme.ini", "accent=#" + "89b4fa",
        "hypr/hyprtoolkit.conf", "background       = rgba(" + "1e1e2eb2)   # glass, like kitty (rice.toml [glass])",
        "hypr/theme.lua", "    accent      = \"89b4fa\",",
        "hypr/theme.lua", "    kb_layout    = \"us\",",
        "hypr/theme.lua", "    numlock      = false,",
        "plymouth/rice/rice.script", "Window.SetBackgroundTopColor(0.0667, 0.0667, 0.1059);",
        "starship/starship.toml", "symbol = \"\\U000f0169 deno\"",
        "tmux/theme.conf", "set -g @clock \"%H:%M\"",
        "hypr/hypridle.conf", "    timeout = 300",
        "hypr/hyprlock.conf", "    text = " + letters ("hyppuccin", {"cba6f7", "baaaf8", "aaadf8", "9ab0f9", "89b4fa", "8cc0f1",
                                                          "8ecbe8", "91d6de", "94e2d5"}),
        "hypr/hyprlock.conf", "    enabled = true",
        "hypr/hyprlock.conf", "$weight  = Medium",
        "desktop/kit.css", "  transition-duration: 0.25s; transition-timing-function: ease;",
        "desktop/kit.css", "  min-width: 14px; min-height: 14px; margin: -4px; border-radius: 4px;",
        "desktop/theme.ini", "small=12",
        "desktop/theme.ini", "duration=0.25",
        "hypr/scripts/theme.sh", "C_accent=$'\\e[38;2;" + "137;180;250m'",
    };
    for (var i = 0; i < lines.length; i += 2) {
        var detail = missing (lines[i], lines[i + 1]);
        check (@"defaults: $(lines[i]) says $(Template.str_repr (lines[i + 1]))", detail == "", detail);
    }
    var pill = missing ("hypr/hyprlock.conf", "    size = 300, 44");
    check ("defaults: the lock screen's date pill is 300 × 44", pill == "", pill);

    // modes: an executable template draws an executable file
    var all_644 = true;
    foreach (var c in changed) {
        Posix.Stat st;
        Posix.stat (Path.build_filename (root, c), out st);
        all_644 = all_644 && (st.st_mode & 0777) == 0644;
    }
    check ("drawn files are 0644 when their templates aren't executable", all_644);
    FileUtils.chmod (Path.build_filename (root, "hypr/scripts/theme.sh.tmpl"), 0755);
    FileUtils.unlink (Path.build_filename (root, "hypr/scripts/theme.sh"));
    draw ("", out said);
    Posix.Stat st;
    Posix.stat (Path.build_filename (root, "hypr/scripts/theme.sh"), out st);
    check ("an executable template draws an executable file (0755)", (st.st_mode & 0777) == 0755, "%o".printf ((uint) (st.st_mode & 0777)));

    // the wallpaper: a copy scaled to the screen, its size remembered
    var tag = Checksum.compute_for_string (ChecksumType.SHA1, wallpaper).substring (0, 8);
    var its = Posix.Stat ();
    Posix.stat (wallpaper, out its);
    var copy = Path.build_filename (tmp, "cache/rice/wallpaper/hyppuccin-hacker-clean-catppuccin-mocha-4k-%s-%llx-1920x1080.png"
                                         .printf (tag, (int64) its.st_mtim.tv_sec * 1000 + its.st_mtim.tv_nsec / 1000000));
    check ("the wallpaper is scaled to the biggest monitor, in ~/.cache/rice/wallpaper",
           line ("hypr/hyprpaper.conf", "    path") == "    path = " + copy && FileUtils.test (copy, FileTest.EXISTS),
           line ("hypr/hyprpaper.conf", "    path"));
    var sizes = text_of (Path.build_filename (tmp, "cache/rice/image-sizes.json"));
    check ("its size is remembered as Python wrote it (path:mtime → [w, h])",
           Regex.match_simple ("^\\{\"" + Regex.escape_string (wallpaper) + ":[0-9]+\\.[0-9]+\": \\[3840, 2160\\]\\}$", sizes), sizes);
    FileUtils.rename (Path.build_filename (tmp, "bin/monitors.json"), Path.build_filename (tmp, "bin/monitors.off"));
    draw ("", out said);
    check ("outside Hyprland (no monitors) the wallpaper is used as it is",
           line ("hypr/hyprpaper.conf", "    path") == "    path = " + wallpaper, line ("hypr/hyprpaper.conf", "    path"));
    FileUtils.rename (Path.build_filename (tmp, "bin/monitors.off"), Path.build_filename (tmp, "bin/monitors.json"));

    // names that hyprctl's commas or a file system's 255 bytes can't take
    var odd = Path.build_filename (tmp, "Rome, 2024.png");
    FileUtils.symlink (wallpaper, odd);
    draw ("[wallpaper]\npath = \"%s\"\n".printf (odd), out said);
    var drawn = line ("hypr/hyprpaper.conf", "    path").replace ("    path = ", "");
    check ("a wallpaper with a comma in its name: the scaled copy has none", !("," in drawn) && "Rome_ 2024-" in drawn
           && FileUtils.test (drawn, FileTest.IS_REGULAR), said + drawn);
    var long_name = Path.build_filename (tmp, string.nfill (1, 'x') + "東京".replace ("東京", "東京東京東京東京東京東京東京東京東京東京東京東京東京東京東京東京東京東京東京東京東京東京東京東京東京東京東京東京東京東京東京東京東京東京東京東京東京東京東京東京") + ".png");
    var made_it = FileUtils.symlink (wallpaper, long_name) == 0;
    draw ("[wallpaper]\npath = \"%s\"\n".printf (long_name), out said);
    drawn = line ("hypr/hyprpaper.conf", "    path").replace ("    path = ", "");
    check ("a wallpaper with a name as long as a name can be is drawn all the same", made_it && said == "" && drawn.validate ()
           && drawn.has_suffix ("-1920x1080.png") && FileUtils.test (drawn, FileTest.IS_REGULAR), said + drawn);
    FileUtils.rename (Path.build_filename (tmp, "bin/monitors.json"), Path.build_filename (tmp, "bin/monitors.off"));
    draw ("[wallpaper]\npath = \"%s\"\n".printf (odd), out said);
    drawn = line ("hypr/hyprpaper.conf", "    path").replace ("    path = ", "");
    check ("…and one with a comma that needs no copy is shown through a link", !("," in drawn) && drawn.has_suffix (".png")
           && Posix.realpath (drawn) == Posix.realpath (wallpaper), said + drawn);
    FileUtils.rename (Path.build_filename (tmp, "bin/monitors.off"), Path.build_filename (tmp, "bin/monitors.json"));

    // settings changed
    var shipped = text_of (Path.build_filename (root, "shipped.toml"));
    draw ("", out said);   // the wallpaper of the checks above gone again
    changed = draw (shipped, out said);
    check ("the shipped rice.toml draws what an empty one does: each setting is at its default", said == "" && changed.length == 0,
           said + string.joinv (" ", changed));
    draw ("[accessibility]\nreduce_motion = true\n", out said);
    check ("reduce motion: no fades (kit.css)", line ("desktop/kit.css", "  transition-duration") == "  transition-duration: 0s; transition-timing-function: ease;",
           line ("desktop/kit.css", "  transition-duration"));
    check ("reduce motion: kitty's cursor leaves no trail", line ("kitty/theme.conf", "cursor_trail ") == "cursor_trail          0",
           line ("kitty/theme.conf", "cursor_trail "));
    check ("reduce motion: the lock screen doesn't fade", line ("hypr/hyprlock.conf", "    enabled") == "    enabled = false",
           line ("hypr/hyprlock.conf", "    enabled"));
    draw ("[accessibility]\ntext_scale = 1.25\n[font]\nsize = 15\n", out said);
    check ("text_scale 1.25: kitty's 16 px in points (15)", line ("kitty/theme.conf", "font_size") == "font_size   15",
           line ("kitty/theme.conf", "font_size"));
    pill = missing ("hypr/hyprlock.conf", "    size = 375, 55");
    check ("text_scale 1.25: the date pill is 375 × 55", pill == "", pill);
    check ("font.size 15 × 1.25: the text sizes follow",
           line ("desktop/theme.ini", "small=") == "small=18" && line ("desktop/theme.ini", "title=") == "title=28"
           && line ("desktop/theme.ini", "display=") == "display=38",
           line ("desktop/theme.ini", "title=") + " " + line ("desktop/theme.ini", "display="));
    draw ("theme = \"catppuccin-latte\"\n[bar]\nclock_24h = false\n", out said);
    check ("a light theme: kitty's black is the text colour", line ("kitty/theme.conf", "color0 ") == "color0  #" + "4c4f69",
           line ("kitty/theme.conf", "color0 "));
    check ("a 12-hour clock: tmux's says %I:%M %p", line ("tmux/theme.conf", "set -g @clock") == "set -g @clock \"%I:%M %p\"",
           line ("tmux/theme.conf", "set -g @clock"));
    draw ("[input]\nlayouts = [\"us\", \"tr:f\"]\ncaps = \"ctrl:nocaps\"\n[input.mice]\n\"Acme  Nova\" = { accel = \"flat\", names = [\"Acme Nova Pro\"] }\n", out said);
    check ("layouts us and tr:f: kb_layout, kb_variant, kb_options",
           line ("hypr/theme.lua", "    kb_layout") == "    kb_layout    = \"us,tr\","
           && line ("hypr/theme.lua", "    kb_variant") == "    kb_variant   = \",f\","
           && line ("hypr/theme.lua", "    kb_options") == "    kb_options   = \"ctrl:nocaps,grp:alt_shift_toggle\",",
           line ("hypr/theme.lua", "    kb_options"));
    check ("a mouse of your own: every Hyprland name it shows up as",
           line ("hypr/theme.lua", "            devices") == "            devices     = { \"acme-nova-pro\", \"acme-nova-pro-1\", \"acme-nova-pro-2\" },",
           line ("hypr/theme.lua", "            devices"));

    // what rice says when it can't
    draw ("theme = \"nope\"\n", out said);
    check ("a theme that isn't there is said, with how many there are",
           Regex.match_simple ("^rice: there's no theme 'nope'\\. rice theme lists the [0-9]+ there are\\.$", said), said);
    save (Path.build_filename (root, "themes/broken.toml"), "[colors]\naccent = \"#12345g\"\n");
    draw ("theme = \"broken\"\n", out said);
    check ("a colour that isn't #rrggbb is said",
           said == "rice: broken.toml: accent = '#12345g' isn't a #rrggbb colour. Fix it in themes/broken.toml, then try again.", said);
    save (Path.build_filename (root, "themes/broken.toml"), "variant = \"dim\"\n[colors]\naccent = \"#" + "123456\"\n");
    draw ("theme = \"broken\"\n", out said);
    check ("a variant that isn't dark or light is said",
           said == "rice: themes/broken.toml has variant = 'dim'. Set it to \"dark\" or \"light\", then try again.", said);
    FileUtils.unlink (Path.build_filename (root, "themes/broken.toml"));
    save (Path.build_filename (root, "zz/bad.conf.tmpl"), "fine\n{{ c.accent }} {{ nope }}\n");
    draw ("", out said);
    check ("a template that doesn't draw is said, with its line",
           said == "rice: zz/bad.conf.tmpl:2: 'nope' is undefined. Fix the template, then run rice apply again.", said);
    FileUtils.unlink (Path.build_filename (root, "zz/bad.conf.tmpl"));
    save (Path.build_filename (root, "web/skipped.tmpl"), "{{ nope }}");
    save (Path.build_filename (root, "node_modules/x/skipped.tmpl"), "{{ nope }}");
    draw ("", out said);
    changed = draw ("", out said);
    check ("web/ and node_modules/ templates aren't rice's", said == "" && changed.length == 0, said + string.joinv (" ", changed));
}

// ── rice's own pieces ──

void pieces () {
    try {
        var t = Rice.type_steps (15);
        var u = Rice.type_steps (19.5);
        check ("type_steps: 15 → title 22 (a tie to even); 19.5 → body 20",
               t["title"].to_text () == "22" && t["small"].to_text () == "14" && u["body"].to_text () == "20"
               && u["title"].to_text () == "30" && u["display"].to_text () == "40",
               t.repr () + " " + u.repr ());
        check ("type_steps: the five sizes in order", string.joinv (" ", keys_of (t)) == "small body large title display",
               string.joinv (" ", keys_of (t)));
    } catch (Template.Error e) {
        check ("type_steps", false, e.message);
    }
    check ("pt: px in points", Rice.pt (14) == "10.5" && Rice.pt (16) == "12" && Rice.pt (21.25) == "15.9" && Rice.pt (0.1) == "0.1",
           "%s %s %s".printf (Rice.pt (14), Rice.pt (16), Rice.pt (21.25)));
    var names = Rice.hypr_device_names ("Acme  Acme\tNova Pro ");
    check ("hypr_device_names: lower case, dashes, -1 and -2",
           string.joinv (" ", names) == "acme-acme-nova-pro acme-acme-nova-pro-1 acme-acme-nova-pro-2", string.joinv (" ", names));
    try {
        var c = new Rice.Color ("#000000");
        check ("Color.mix rounds a tie to even", c.mix ("#" + "010101", 0.5).v == "#000000" && c.mix ("#" + "030303", 0.5).v == "#" + "020202",
               c.mix ("#" + "030303", 0.5).v);
        var g = Rice.gradient (3, {new Rice.Color ("#" + "FF0000"), new Rice.Color ("#" + "0000ff")});
        check ("gradient: n colours along the stops", g.repr () == "['#" + "ff0000', '#" + "800080', '#" + "0000ff']", g.repr ());
    } catch (Template.Error e) {
        check ("Color", false, e.message);
    }
    var user = Rice.user_ctx ();
    check ("user_ctx: a name, and ~/.face or nothing", user["name"].to_text () != ""
           && (user["face"].to_text () == "" || user["face"].to_text () == "~/.face"), user.to_text ());
}

string[] keys_of (Template.Dict d) {
    string[] out_keys = {};
    foreach (var k in d.keys.data)
        out_keys += k.to_text ();
    return out_keys;
}

int main (string[] args) {
    if (args.length != 2) {
        printerr ("usage: rice-test TREE\n");
        return 2;
    }
    try {
        tmp = DirUtils.make_tmp ("rice-test-XXXXXX");
    } catch (FileError e) {
        printerr ("rice-test: %s\n", e.message);
        return 2;
    }
    root = Path.build_filename (tmp, "root");
    Environment.set_variable ("HOME", Path.build_filename (tmp, "home"), true);
    Environment.set_variable ("XDG_CACHE_HOME", Path.build_filename (tmp, "cache"), true);
    Environment.set_variable ("XDG_STATE_HOME", Path.build_filename (tmp, "state"), true);
    stand_ins ();
    engine ();
    pieces ();
    drawing (args[1]);
    Common.cmd_out ({"rm", "-rf", tmp});
    stdout.puts ("END\n");   // it ran to its last line (tests/lib.vala program_checks)
    return failed > 0 ? 1 : 0;
}
