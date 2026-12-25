/* code.vala — a programming language's colours (syntax highlighting), for a Markdown code
 * block that names its language (```python) and for a whole file of code (notes main.rs).
 * The colours are hyppuccin's Neovim's (nvim/lua/hyppuccin/highlights.lua): keywords
 * magenta, strings green, functions accent, types yellow, numbers and constants
 * yellow_hi, comments comment, operators cyan, brackets subtle.
 *
 * A Lang says how a language is written: its comments, its strings, its words. One reader
 * (plain_code) reads them all from that; what's written another way has a reader of its
 * own (tags, YAML, settings files, Makefiles, diffs, a terminal's session). It reads
 * words, not meaning: a name is a function because a ( follows it.
 *
 * A line is read from the state the line before left ("" when nothing is open, else what
 * is: a comment, a string, a here-document, a list, a tag), so an edit reads on only until the
 * state is what it was (Markdown.read_code). Every look ahead has an end (LOOK), so a
 * line's time goes with its length. */
namespace Notes {

    const int LOOK = 500;   // bytes: the furthest a look ahead goes for a closing mark

    /* What else a language does. */
    [Flags]
    public enum Does {
        CAPS,        // a Capitalised name is a type
        NESTED,      // comments nest
        ANY_CASE,    // its words are written in any case (SQL)
        DIRECTIVES,  // #include, #if at a line's start
        AT,          // @name is an attribute
        DOLLAR,      // $name and ${…}, in its strings too
        TEMPLATE,    // ${…} in its backtick strings
        REGEX,       // /…/ where a value may start
        COMMANDS,    // a shell: a line starts with a command
        HEREDOC,     // <<END
        SPACED,      // a # starts a comment only at a word's start
        KEYS,        // name = or "name": is a property
        LISP,        // the word after ( is a function
        BACKSLASH,   // \name is a command (TeX)
        BANG,        // name! is a macro (Rust)
        LIFETIMES,   // 'a, with nothing to close it
        STYLES       // CSS
    }

    /* How a language is read. */
    public enum Reads {
        CODE,
        TAGS,
        YAML,
        SETTINGS,
        MAKE,
        DIFF,
        SESSION,
        PAGE
    }

    /* A language: how its comments, strings and words are written. */
    public class Lang : Object {
        public string name;
        public Does does;
        public Reads reads = Reads.CODE;
        public string[] line_marks = {};    // what starts a comment that runs to the line's end
        public string[] blocks = {};        // open, close pairs
        public string[] quotes = {};        // open, close, and how: "m" over lines, "r" no escapes, "c" a character
        public string extra = "";           // what a name may have beside letters, digits and _
        string[] word_lists = {};
        uint16[] word_codes = {};
        HashTable<string, uint> words;

        public Lang (string name, Does does = 0) {
            this.name = name;
            this.does = does;
        }

        public unowned Lang comments (string line, string block = "") {
            line_marks = line == "" ? new string[0] : line.split (" ");
            blocks = block == "" ? new string[0] : block.split (" ");
            return this;
        }

        /* Each kind of string: its mark, then how as letters ("\"\"\"m 'c"). */
        public unowned Lang strings (string spec) {
            string[] all = {};
            foreach (unowned string one in spec.split (" ")) {
                var end = one.length;
                while (end > 0 && one[end - 1].isalpha ())
                    end--;
                var mark = one.substring (0, end);
                all += mark;
                all += mark == "[[" ? "]]" : mark;
                all += one.substring (end);
            }
            quotes = all;
            return this;
        }

        public unowned Lang names_with (string extra) {
            this.extra = extra;
            return this;
        }

        public unowned Lang read_as (Reads reads) {
            this.reads = reads;
            return this;
        }

        public unowned Lang says (uint16 code, string list) {
            word_lists += list;
            word_codes += code;
            return this;
        }

        /* The code for a word the language has of its own; 0 when it hasn't. */
        public uint16 word (string w) {
            if (words == null) {   // made when the language is first read
                words = new HashTable<string, uint> (str_hash, str_equal);
                for (var i = 0; i < word_lists.length; i++)
                    foreach (unowned string one in word_lists[i].split (" "))
                        words[one] = word_codes[i];
            }
            return (uint16) words[Does.ANY_CASE in does ? w.ascii_down () : w];
        }
    }

    /* The languages, by the names a code block and a file's ending give them. */
    public class Langs {
        static HashTable<string, Lang> by_name;
        static HashTable<string, Lang> by_file;

        /* names: the labels and the file endings it has; files: whole file names. */
        static unowned Lang add (string names, string files, Lang lang) {
            foreach (unowned string n in names.split (" "))
                by_name[n] = lang;
            if (files != "")
                foreach (unowned string f in files.split (" "))
                    by_file[f] = lang;
            return by_name[names.split (" ")[0]];
        }

        static void fill () {
            if (by_name != null)
                return;
            by_name = new HashTable<string, Lang> (str_hash, str_equal);
            by_file = new HashTable<string, Lang> (str_hash, str_equal);
            const string C_WORDS = "if else for while do switch case default break continue return goto sizeof typedef struct union enum static extern const volatile register inline restrict";
            const string C_TYPES = "void char short int long float double signed unsigned bool size_t ssize_t FILE va_list";

            add ("vala vapi", "", new Lang ("Vala", Does.CAPS | Does.DIRECTIVES | Does.AT | Does.REGEX))
                .comments ("//", "/* */").strings ("\"\"\"mr \" 'c")
                .says (KEYWORD, "if else for foreach while do switch case default break continue return yield try catch finally throw throws new delete in is as typeof sizeof ref out owned unowned weak using namespace class struct interface enum errordomain delegate signal construct get set public private protected internal static const abstract virtual override async lock extern inline sealed partial params requires ensures dynamic volatile with")
                .says (TYPE, "void bool char uchar int uint short ushort long ulong int8 uint8 int16 uint16 int32 uint32 int64 uint64 float double size_t ssize_t string unichar var")
                .says (CONSTANT_BUILTIN, "true false null").says (SELF, "this base value");
            add ("c h", "", new Lang ("C", Does.DIRECTIVES))
                .comments ("//", "/* */").strings ("\" 'c").says (KEYWORD, C_WORDS).says (TYPE, C_TYPES)
                .says (CONSTANT_BUILTIN, "true false NULL nullptr");
            add ("cpp c++ cc cxx hpp hh hxx ino arduino", "", new Lang ("C++", Does.DIRECTIVES | Does.CAPS))
                .comments ("//", "/* */").strings ("\" 'c").says (KEYWORD, C_WORDS)
                .says (KEYWORD, "class namespace using template typename public private protected virtual override final friend operator new delete try catch throw noexcept constexpr consteval constinit explicit mutable static_cast dynamic_cast const_cast reinterpret_cast concept requires co_await co_return co_yield and or not decltype static_assert")
                .says (TYPE, C_TYPES).says (TYPE, "auto wchar_t char8_t char16_t char32_t string vector map set")
                .says (CONSTANT_BUILTIN, "true false nullptr NULL").says (SELF, "this");
            add ("cs csharp c#", "", new Lang ("C#", Does.DIRECTIVES | Does.CAPS))
                .comments ("//", "/* */").strings ("\"\"\"mr \" 'c")
                .says (KEYWORD, "if else for foreach while do switch case default break continue return yield try catch finally throw new in is as typeof sizeof ref out using namespace class struct interface enum record delegate event get set init public private protected internal static const readonly abstract virtual override async await lock extern sealed partial params where when select from orderby group into join let checked unchecked unsafe fixed goto operator implicit explicit required with global")
                .says (TYPE, "void bool char byte sbyte short ushort int uint long ulong float double decimal string object var dynamic nint nuint")
                .says (CONSTANT_BUILTIN, "true false null").says (SELF, "this base value");
            add ("java", "", new Lang ("Java", Does.CAPS | Does.AT))
                .comments ("//", "/* */").strings ("\"\"\"m \" 'c")
                .says (KEYWORD, "if else for while do switch case default break continue return yield try catch finally throw throws new instanceof class interface enum record extends implements package import public private protected static final abstract synchronized native strictfp transient volatile assert sealed permits non-sealed module requires exports")
                .says (TYPE, "void boolean char byte short int long float double var").says (CONSTANT_BUILTIN, "true false null").says (SELF, "this super");
            add ("kotlin kt kts", "", new Lang ("Kotlin", Does.CAPS | Does.AT | Does.NESTED | Does.DOLLAR))
                .comments ("//", "/* */").strings ("\"\"\"mr \" 'c")
                .says (KEYWORD, "if else for while do when break continue return try catch finally throw in is as fun val var class interface object enum data sealed open abstract override private public protected internal companion init constructor by where import package suspend inline reified crossinline noinline operator infix tailrec lateinit const typealias annotation vararg out get set")
                .says (CONSTANT_BUILTIN, "true false null").says (SELF, "this super it");
            add ("scala sc sbt", "", new Lang ("Scala", Does.CAPS | Does.AT | Does.NESTED))
                .comments ("//", "/* */").strings ("\"\"\"mr \" 'c")
                .says (KEYWORD, "if else for while do match case return yield try catch finally throw new def val var class trait object enum extends with import package private protected override abstract final sealed implicit lazy type given using then end export extension inline")
                .says (CONSTANT_BUILTIN, "true false null").says (SELF, "this super");
            add ("groovy gradle", "Jenkinsfile", new Lang ("Groovy", Does.CAPS | Does.AT | Does.DOLLAR))
                .comments ("//", "/* */").strings ("\"\"\"m '''m \" '")
                .says (KEYWORD, "if else for while do switch case default break continue return try catch finally throw new in instanceof as def class interface enum trait extends implements import package public private protected static final abstract assert")
                .says (TYPE, "void boolean char byte short int long float double var").says (CONSTANT_BUILTIN, "true false null").says (SELF, "this super it");
            add ("swift", "", new Lang ("Swift", Does.CAPS | Does.AT | Does.NESTED))
                .comments ("//", "/* */").strings ("\"\"\"m \"")
                .says (KEYWORD, "if else for while repeat guard switch case default break continue return fallthrough do try catch throw throws rethrows defer in is as func let var class struct enum protocol extension actor init deinit subscript typealias associatedtype import public private fileprivate internal open static final override mutating lazy weak unowned inout async await some any where get set convenience required indirect operator")
                .says (CONSTANT_BUILTIN, "true false nil").says (SELF, "self Self super");
            add ("go golang", "", new Lang ("Go"))
                .comments ("//", "/* */").strings ("`mr \" 'c")
                .says (KEYWORD, "if else for range switch case default break continue return goto fallthrough select defer go func var const type struct interface map chan package import")
                .says (TYPE, "bool byte rune string error any comparable int int8 int16 int32 int64 uint uint8 uint16 uint32 uint64 uintptr float32 float64 complex64 complex128")
                .says (BUILTIN, "append cap clear close copy delete len make max min new panic print println recover")
                .says (CONSTANT_BUILTIN, "true false nil iota");
            add ("rust rs", "", new Lang ("Rust", Does.CAPS | Does.NESTED | Does.BANG | Does.LIFETIMES))
                .comments ("//", "/* */").strings ("\"m 'c")
                .says (KEYWORD, "if else for while loop match break continue return in as fn let mut const static struct enum union trait impl type mod use pub crate extern unsafe async await move ref where dyn macro_rules")
                .says (TYPE, "bool char str i8 i16 i32 i64 i128 isize u8 u16 u32 u64 u128 usize f32 f64")
                .says (CONSTANT_BUILTIN, "true false None").says (SELF, "self Self super");
            add ("zig", "", new Lang ("Zig", Does.CAPS))
                .comments ("//").strings ("\" 'c")
                .says (KEYWORD, "if else for while switch break continue return defer errdefer try catch orelse fn const var pub extern export inline comptime struct enum union error opaque test usingnamespace threadlocal packed align and or async await suspend resume unreachable noalias volatile asm")
                .says (TYPE, "void bool noreturn type anyerror anytype anyopaque u8 u16 u32 u64 u128 usize i8 i16 i32 i64 i128 isize f16 f32 f64 f128 comptime_int comptime_float")
                .says (CONSTANT_BUILTIN, "true false null undefined");
            add ("d", "", new Lang ("D", Does.CAPS | Does.AT)).comments ("//", "/* */ /+ +/").strings ("`mr \"m 'c").says (KEYWORD, C_WORDS)
                .says (KEYWORD, "foreach class interface import module template mixin auto alias new try catch finally throw public private protected override final abstract immutable shared pure nothrow scope unittest in is cast version debug ref out lazy")
                .says (TYPE, C_TYPES).says (TYPE, "string wstring dstring byte ubyte uint ulong ushort real").says (CONSTANT_BUILTIN, "true false null").says (SELF, "this super");
            const string JS_WORDS = "if else for while do switch case default break continue return yield try catch finally throw new delete in of instanceof typeof void function class extends const let var import export from as async await static get set with debugger";
            add ("javascript js jsx mjs cjs node", "", new Lang ("JavaScript", Does.CAPS | Does.AT | Does.REGEX | Does.TEMPLATE))
                .comments ("//", "/* */").strings ("`m \" '").names_with ("$").says (KEYWORD, JS_WORDS)
                .says (CONSTANT_BUILTIN, "true false null undefined NaN Infinity").says (SELF, "this super arguments window document console globalThis module");
            add ("typescript ts tsx mts cts", "", new Lang ("TypeScript", Does.CAPS | Does.AT | Does.REGEX | Does.TEMPLATE))
                .comments ("//", "/* */").strings ("`m \" '").names_with ("$").says (KEYWORD, JS_WORDS)
                .says (KEYWORD, "interface type enum namespace declare implements public private protected readonly abstract override keyof infer is asserts satisfies unique")
                .says (TYPE, "string number boolean any unknown never object symbol bigint")
                .says (CONSTANT_BUILTIN, "true false null undefined NaN Infinity").says (SELF, "this super arguments window document console globalThis module");
            add ("dart", "", new Lang ("Dart", Does.CAPS | Does.AT | Does.DOLLAR))
                .comments ("//", "/* */").strings ("\"\"\"m '''m \" '")
                .says (KEYWORD, "if else for while do switch case default break continue return yield try catch on finally throw rethrow new in is as class enum mixin extension extends implements with import export library part show hide abstract static final const late var required factory operator async await sync get set typedef external covariant assert sealed base interface when")
                .says (TYPE, "void bool int double num dynamic").says (CONSTANT_BUILTIN, "true false null").says (SELF, "this super");
            add ("php", "", new Lang ("PHP", Does.CAPS | Does.DOLLAR | Does.HEREDOC))
                .comments ("// #", "/* */").strings ("\"m 'm `m")
                .says (KEYWORD, "if else elseif endif for foreach endforeach endfor while endwhile do switch case default break continue return yield try catch finally throw new instanceof insteadof function fn class interface trait enum extends implements namespace use as public private protected static final abstract readonly const global echo print include include_once require require_once match clone and or xor goto declare unset isset empty list")
                .says (TYPE, "void bool int float string array object mixed callable iterable never").says (CONSTANT_BUILTIN, "true false null TRUE FALSE NULL").says (SELF, "self parent");
            add ("python py pyw pyi python3 ipython gyp", "SConstruct wscript", new Lang ("Python", Does.CAPS | Does.AT))
                .comments ("#").strings ("\"\"\"m '''m \" '")
                .says (KEYWORD, "if elif else for while break continue return yield try except finally raise with as in is not and or def class lambda import from pass del global nonlocal assert async await match case type")
                .says (BUILTIN, "abs all any ascii bin breakpoint bytearray bytes callable chr classmethod compile complex delattr dict dir divmod enumerate eval exec filter float format frozenset getattr globals hasattr hash help hex id input int isinstance issubclass iter len list locals map max memoryview min next object oct open ord pow print property range repr reversed round set setattr slice sorted staticmethod str sum super tuple type vars zip")
                .says (CONSTANT_BUILTIN, "True False None NotImplemented Ellipsis").says (SELF, "self cls");
            add ("ruby rb gemspec", "Gemfile Rakefile Vagrantfile Podfile Brewfile", new Lang ("Ruby", Does.CAPS | Does.AT | Does.REGEX | Does.HEREDOC | Does.SPACED))
                .comments ("#", "=begin =end").strings ("\"m 'm `m")
                .says (KEYWORD, "if elsif else unless case when in while until for break next redo retry return yield begin rescue ensure raise end def class module do then and or not alias undef defined? super require require_relative include extend prepend attr_reader attr_writer attr_accessor private public protected lambda proc loop")
                .says (BUILTIN, "puts print p pp gets format printf sprintf").says (CONSTANT_BUILTIN, "true false nil").says (SELF, "self").names_with ("?!");
            add ("perl pl pm", "", new Lang ("Perl", Does.DOLLAR | Does.REGEX | Does.HEREDOC | Does.SPACED))
                .comments ("#", "=pod =cut =head =cut =over =cut =item =cut =back =cut =begin =cut =end =cut =for =cut =encoding =cut").strings ("\"m 'm `m")
                .says (KEYWORD, "if elsif else unless for foreach while until do last next redo return sub my our local use no package require eval die and or not xor eq ne lt gt le ge cmp qw q qq qr m s tr")
                .says (BUILTIN, "print printf say open close push pop shift unshift splice map grep sort keys values each exists delete defined scalar join split length substr index chomp chop lc uc ref bless sprintf wantarray");
            add ("lua luau", "", new Lang ("Lua"))
                .comments ("--", "--[[ ]]").strings ("[[mr \" '")
                .says (KEYWORD, "if then elseif else end for while do repeat until break goto return function local in and or not")
                .says (BUILTIN, "print pairs ipairs next type tostring tonumber require pcall xpcall error assert select setmetatable getmetatable rawget rawset rawequal unpack dofile load loadfile")
                .says (CONSTANT_BUILTIN, "true false nil").says (SELF, "self");
            const string SH_WORDS = "if then elif else fi for while until do done case esac in select function time coproc";
            add ("bash sh shell zsh ksh ebuild env", "PKGBUILD APKBUILD .bashrc .bash_profile .bash_aliases .bash_logout .profile .zshrc .zprofile .zshenv .xinitrc .env",
                 new Lang ("Shell", Does.COMMANDS | Does.DOLLAR | Does.HEREDOC | Does.SPACED))
                .comments ("#").strings ("\"m 'mr `m").says (KEYWORD, SH_WORDS).says (KEYWORD, "return break continue exit local export declare typeset readonly unset")
                .says (BUILTIN, "alias bg bind builtin cd command echo enable eval exec fg getopts hash help history jobs kill let logout mapfile printf pushd popd pwd read readarray set shift shopt source test trap type ulimit umask unalias wait : .")
                .says (CONSTANT_BUILTIN, "true false");
            add ("fish", "", new Lang ("fish", Does.COMMANDS | Does.DOLLAR | Does.SPACED))
                .comments ("#").strings ("\"m 'm")
                .says (KEYWORD, "if else for while switch case end function begin in and or not return break continue exit")
                .says (BUILTIN, "abbr argparse bind builtin cd command commandline complete contains count echo emit eval exec functions history math path printf pwd random read set set_color source status string test type wait")
                .says (CONSTANT_BUILTIN, "true false");
            add ("powershell ps1 psm1 pwsh", "", new Lang ("PowerShell", Does.DOLLAR | Does.ANY_CASE | Does.SPACED)).names_with ("-")
                .comments ("#", "<# #>").strings ("\"mr 'mr")
                .says (KEYWORD, "if else elseif for foreach while do until switch break continue return function param begin process end try catch finally throw in class enum using filter");
            add ("bat cmd batch", "", new Lang ("Batch", Does.ANY_CASE)).comments ("rem ::").strings ("\"r")
                .says (KEYWORD, "if else for in do goto call exit set setlocal endlocal shift not exist defined errorlevel").says (BUILTIN, "echo cd copy del dir md mkdir move pause rd ren start type cls");
            add ("sql mysql pgsql postgresql sqlite psql", "", new Lang ("SQL", Does.ANY_CASE))
                .comments ("--", "/* */").strings ("'mr \"r")
                .says (KEYWORD, "select from where and or not in is as on join inner left right full outer cross natural using group by order having limit offset union all distinct insert into values update set delete create table view index drop alter add column primary key foreign references unique constraint default check if exists between like ilike case when then else end begin commit rollback transaction with recursive returning asc desc nulls first last over partition window trigger function procedure returns language replace temporary temp cascade grant revoke to database schema use explain analyze pragma conflict do nothing")
                .says (TYPE, "int integer bigint smallint serial bigserial real float double precision numeric decimal boolean bool char varchar text blob date time timestamp timestamptz interval json jsonb uuid bytea")
                .says (CONSTANT_BUILTIN, "true false null");
            add ("r", "", new Lang ("R", Does.SPACED)).names_with (".").comments ("#").strings ("\"m 'm")
                .says (KEYWORD, "if else for while repeat break next return function in library require").says (CONSTANT_BUILTIN, "TRUE FALSE NULL NA NaN Inf");
            add ("julia jl", "", new Lang ("Julia", Does.CAPS | Does.DOLLAR | Does.NESTED)).comments ("#", "#= =#").strings ("\"\"\"m \"m 'c")
                .says (KEYWORD, "if elseif else end for while break continue return function macro struct mutable abstract type module baremodule using import export let const global local begin quote do try catch finally in isa where").says (CONSTANT_BUILTIN, "true false nothing missing");
            add ("haskell hs", "", new Lang ("Haskell", Does.CAPS | Does.NESTED)).names_with ("'").comments ("--", "{- -}").strings ("\" 'c")
                .says (KEYWORD, "if then else case of let in where do module import qualified as hiding data type newtype class instance deriving infix infixl infixr forall").says (CONSTANT_BUILTIN, "True False Nothing");
            add ("ocaml ml mli", "", new Lang ("OCaml", Does.CAPS | Does.NESTED | Does.LIFETIMES)).names_with ("'").comments ("", "(* *)").strings ("\"m 'c")
                .says (KEYWORD, "if then else match with function fun let rec in and or as begin end do done for to downto while type of module struct sig open include val external exception raise try when mutable class object method inherit new lazy assert").says (TYPE, "int float string char bool unit list array option").says (CONSTANT_BUILTIN, "true false");
            add ("elixir ex exs", "", new Lang ("Elixir", Does.CAPS | Does.AT | Does.SPACED)).names_with ("?!").comments ("#").strings ("\"\"\"m \"m '")
                .says (KEYWORD, "if else unless case cond do end fn def defp defmodule defmacro defstruct defprotocol defimpl for with when in and or not import alias require use receive after try rescue catch raise quote unquote").says (CONSTANT_BUILTIN, "true false nil");
            add ("erlang erl hrl", "", new Lang ("Erlang", Does.CAPS)).comments ("%").strings ("\"m '")
                .says (KEYWORD, "if case of end fun receive after when try catch begin and or not andalso orelse div rem").says (CONSTANT_BUILTIN, "true false undefined");
            add ("lisp el elisp emacs-lisp scheme scm rkt racket clojure clj cljs edn", ".emacs", new Lang ("Lisp", Does.LISP)).names_with ("-?!*+/<>=:.")
                .comments (";", "#| |#").strings ("\"m")
                .says (KEYWORD, "def defn defun defmacro defvar defcustom defconst defparameter define lambda fn let let* letrec if cond when unless case do loop recur progn begin set! setq setf quote and or not require provide ns use import")
                .says (CONSTANT_BUILTIN, "nil t true false #t #f");
            add ("nix", "", new Lang ("Nix", Does.TEMPLATE)).names_with ("-'").comments ("#", "/* */").strings ("''mr \"m")
                .says (KEYWORD, "if then else let in with rec inherit assert or").says (BUILTIN, "import builtins map toString throw abort derivation").says (CONSTANT_BUILTIN, "true false null");
            add ("hcl tf terraform tfvars", "", new Lang ("HCL", Does.DOLLAR | Does.KEYS)).names_with ("-").comments ("# //", "/* */").strings ("\"")
                .says (KEYWORD, "resource data variable output provider module locals terraform for in if").says (TYPE, "string number bool list map set object any").says (CONSTANT_BUILTIN, "true false null");
            add ("proto protobuf", "", new Lang ("Protobuf", Does.CAPS)).comments ("//", "/* */").strings ("\" '")
                .says (KEYWORD, "syntax package import option message enum service rpc returns oneof map repeated optional required reserved extend stream").says (TYPE, "double float int32 int64 uint32 uint64 sint32 sint64 fixed32 fixed64 bool string bytes").says (CONSTANT_BUILTIN, "true false");
            add ("graphql gql", "", new Lang ("GraphQL", Does.CAPS | Does.AT | Does.DOLLAR)).comments ("#").strings ("\"\"\"m \"")
                .says (KEYWORD, "query mutation subscription fragment on type input enum interface union scalar schema extend implements directive").says (CONSTANT_BUILTIN, "true false null");
            add ("glsl vert frag comp hlsl wgsl shader", "", new Lang ("GLSL", Does.DIRECTIVES | Does.AT)).comments ("//", "/* */").strings ("\"").says (KEYWORD, C_WORDS)
                .says (KEYWORD, "uniform varying attribute in out inout layout precision highp mediump lowp discard fn let var").says (TYPE, C_TYPES)
                .says (TYPE, "vec2 vec3 vec4 ivec2 ivec3 ivec4 uvec2 uvec3 uvec4 mat2 mat3 mat4 sampler2D samplerCube float2 float3 float4 f32 i32 u32").says (CONSTANT_BUILTIN, "true false");
            add ("cmake", "CMakeLists.txt", new Lang ("CMake", Does.DOLLAR | Does.ANY_CASE)).comments ("#", "#[[ ]]").strings ("\"m")
                .says (KEYWORD, "if elseif else endif foreach endforeach while endwhile function endfunction macro endmacro return include").says (CONSTANT_BUILTIN, "true false on off");
            add ("meson", "meson.build meson_options.txt", new Lang ("Meson")).comments ("#").strings ("'''m '")
                .says (KEYWORD, "if elif else endif foreach endforeach break continue and or not in").says (CONSTANT_BUILTIN, "true false");
            add ("dockerfile docker containerfile", "Dockerfile Containerfile", new Lang ("Dockerfile", Does.DOLLAR | Does.SPACED)).comments ("#").strings ("\" 'r").names_with ("-./")
                .says (KEYWORD, "FROM AS RUN CMD LABEL EXPOSE ENV ADD COPY ENTRYPOINT VOLUME USER WORKDIR ARG ONBUILD STOPSIGNAL HEALTHCHECK SHELL MAINTAINER");
            add ("latex tex sty cls bib", "", new Lang ("LaTeX", Does.BACKSLASH)).comments ("%");
            add ("css", "", new Lang ("CSS", Does.STYLES)).names_with ("-").comments ("", "/* */").strings ("\" '");
            add ("scss sass less", "", new Lang ("SCSS", Does.STYLES | Does.DOLLAR)).names_with ("-").comments ("//", "/* */").strings ("\" '");
            add ("json jsonc json5 webmanifest ipynb", ".babelrc .eslintrc .prettierrc", new Lang ("JSON", Does.KEYS)).comments ("//", "/* */").strings ("\"")
                .says (CONSTANT_BUILTIN, "true false null");
            add ("toml", "Cargo.lock poetry.lock Pipfile", new Lang ("TOML", Does.KEYS)).names_with ("-").comments ("#").strings ("\"\"\"m '''mr \" 'r")
                .says (CONSTANT_BUILTIN, "true false inf nan");
            add ("yaml yml", ".clang-format", new Lang ("YAML", Does.SPACED).read_as (Reads.YAML)).names_with ("-").comments ("#").strings ("\"m 'mr")
                .says (CONSTANT_BUILTIN, "true false null yes no on off True False");
            add ("ini conf cfg config desktop service socket timer mount target properties editorconfig gitconfig hook", ".gitconfig .editorconfig .npmrc",
                 new Lang ("Settings").read_as (Reads.SETTINGS)).comments ("# ;").strings ("\"")
                .says (CONSTANT_BUILTIN, "true false yes no on off");
            add ("make makefile mk mak", "Makefile makefile GNUmakefile", new Lang ("Make", Does.DOLLAR).read_as (Reads.MAKE)).comments ("#").names_with ("-.%/")
                .says (KEYWORD, "ifeq ifneq ifdef ifndef else endif include define endef export unexport override vpath");
            add ("html htm xhtml vue svelte erb", "", new Lang ("HTML").read_as (Reads.TAGS)).comments ("", "<!-- -->");
            add ("phtml", "", new Lang ("PHP page").read_as (Reads.PAGE));
            add ("xml svg xsl xsd rss ui plist xaml", "", new Lang ("XML").read_as (Reads.TAGS)).comments ("", "<!-- -->");
            add ("diff patch", "", new Lang ("Diff").read_as (Reads.DIFF));
            add ("console shell-session sh-session terminal", "", new Lang ("Session").read_as (Reads.SESSION));
        }

        /* The language a code block's label names ("python", "{.py}", "js title=x"); null when
         * it names none that Notes knows. */
        public static Lang? labelled (string label) {
            var a = 0;
            while (label[a] == '{' || label[a] == '.' || label[a] == ' ')
                a++;
            var b = a;
            while (label[b].isalnum () || label[b] == '+' || label[b] == '#' || label[b] == '-' || label[b] == '_')
                b++;
            if (a == b)
                return null;
            fill ();
            return by_name[label.substring (a, b - a).ascii_down ()];
        }

        /* The language a file's ending or its program names. A PHP file is a page with PHP in
         * it; a code block of PHP is PHP from its start. */
        static Lang? by_ending (string name) {
            return by_name[name == "php" ? "phtml" : name];
        }

        /* The language a file is in, by its name, its ending or its #! line; null for
         * Markdown and plain text. */
        public static Lang? of_file (string path, string first_line) {
            fill ();
            var name = Path.get_basename (path);
            if (name.has_suffix (".tmpl"))   // a template is written as what it makes
                name = name.substring (0, name.length - 5);
            var whole = by_file[name];
            if (whole != null)
                return whole;
            var dot = name.last_index_of_char ('.');
            if (dot >= 0)
                return by_ending (name.substring (dot + 1).ascii_down ());
            if (!first_line.has_prefix ("#!"))
                return null;
            foreach (unowned string word in first_line.substring (2).strip ().split (" ")) {
                var program = Path.get_basename (word);
                if (word == "" || program == "env" || program[0] == '-')
                    continue;
                var end = program.length;   // python3.12 is python
                while (end > 0 && (program[end - 1].isdigit () || program[end - 1] == '.'))
                    end--;
                return by_ending (program.substring (0, end));
            }
            return null;
        }

        /* Every language, once: for the checks. */
        public static GenericArray<Lang> all () {
            fill ();
            var found = new GenericArray<Lang> ();
            foreach (unowned Lang l in by_name.get_values ())
                if (!found.find (l))
                    found.add (l);
            found.sort ((a, b) => strcmp (a.name, b.name));
            return found;
        }
    }

    /* Reads one line of code: bytes from to n of s, styled in st. */
    public class Code {
        unowned Lang l;
        unowned string s;
        int n;
        uint16[] st;   // the line's own array, handed back
        bool paged = false;   // PHP in a page: ?> ends it
        int stop = -1;        // where it did

        /* The line's codes painted in li's array; → the state for the next line. */
        internal static string read (Lang lang, string s, int from, int n, string state, LineInfo li) {
            var c = new Code ();
            c.l = lang;
            c.s = s;
            c.n = n;
            c.st = (owned) li.st;
            var next = c.line (from, state);
            li.st = (owned) c.st;
            return next;
        }

        string line (int from, string state) {
            switch (l.reads) {
            case Reads.TAGS: return tags (from, state);
            case Reads.YAML: return yaml (from, state);
            case Reads.SETTINGS: return settings (from);
            case Reads.MAKE: return make (from, state);
            case Reads.DIFF: return diff (from);
            case Reads.SESSION: return session (from);
            case Reads.PAGE: return page (from, state);
            default: return plain_code (from, state);
            }
        }

        /* The same line read on in another language, from i to end. */
        string other (string label, int i, int end, string state) {
            var was = l;
            var was_n = n;
            var there = Langs.labelled (label);
            l = there;
            n = end;
            var next = line (i, state);
            l = was;
            n = was_n;
            return next;
        }

        void put (int a, int b, uint16 code) {
            for (var i = a; i < b && i < n; i++)
                st[i] = over (st[i], code);
        }

        bool here (int i, string what) {
            if (what == "" || i + what.length > n)
                return false;
            for (var k = 0; k < what.length; k++)
                if (s[i + k] != what[k])
                    return false;
            return true;
        }

        /* Bytes a to b. (substring from a counts the line up to a each time.) */
        string part (int a, int b) {
            return ((string) ((char*) s + a)).substring (0, b - a);
        }

        /* A comment's mark at i; one that's a word (rem) in any case, where the language's
         * words are. */
        bool marked (int i, string mark) {
            if (Does.ANY_CASE in l.does && mark[0].isalpha ())
                return part (i, int.min (i + mark.length, n)).ascii_down () == mark;
            return here (i, mark);
        }

        char ch (int i) {
            return i < n ? s[i] : '\0';
        }

        int past_spaces (int i) {
            while (i < n && (s[i] == ' ' || s[i] == '\t' || s[i] == '\r'))
                i++;
            return i;
        }

        static bool starts_name (char c) {
            return c.isalpha () || c == '_' || (uint8) c >= 0x80;
        }

        bool in_name (char c) {
            return c.isalnum () || c == '_' || (uint8) c >= 0x80 || (c != '\0' && l.extra.index_of_char (c) >= 0);
        }

        int name_end (int i) {
            while (i < n && in_name (s[i]))
                i++;
            return i;
        }

        /* The end of the character after a backslash at i. */
        int escape_end (int i) {
            var j = i + 2;
            while (j < n && ((uint8) s[j] & 0xC0) == 0x80)
                j++;
            return int.min (j, n);
        }

        /* Where ${…} or $(…) that opens at i ends; -1 when it doesn't close near here. */
        int braces_end (int i, char open, char close) {
            var depth = 0;
            for (var j = i; j < n && j < i + LOOK; j++) {
                if (s[j] == open)
                    depth++;
                else if (s[j] == close && --depth == 0)
                    return j + 1;
            }
            return -1;
        }

        /* The end of a $name or ${…} at i; i when there's none. */
        int variable_end (int i) {
            var c = ch (i + 1);
            if (c == '{') {
                var end = braces_end (i + 1, '{', '}');
                return end > 0 ? end : i;
            }
            var j = i + 1;
            while (j < n && (s[j].isalnum () || s[j] == '_'))
                j++;
            if (j == i + 1 && c != '\0' && "@*#?!$".index_of_char (c) >= 0 && Does.COMMANDS in l.does)
                j++;
            return j > i + 1 ? j : i;
        }

        /* A comment, read on from i at a depth; → its end, and the state it leaves. */
        int comment (int which, int i, int depth, out string next) {
            unowned string open = l.blocks[which];
            unowned string close = l.blocks[which + 1];
            var a = i;
            while (i < n) {
                if (here (i, close)) {
                    i += close.length;
                    if (--depth <= 0) {
                        put (a, i, COMMENT);
                        next = "";
                        return i;
                    }
                } else if (Does.NESTED in l.does && here (i, open)) {
                    i += open.length;
                    depth++;
                } else {
                    i++;
                }
            }
            put (a, n, COMMENT);
            next = "c%d,%d".printf (which, depth);
            return n;
        }

        /* A string's inside, read on from i; → its end, and the state it leaves. */
        int quoted (int which, int i, uint16 code, out string next) {
            unowned string close = l.quotes[which + 1];
            unowned string how = l.quotes[which + 2];
            var raw = "r" in how;
            var fills = !raw && (Does.DOLLAR in l.does || (Does.TEMPLATE in l.does && close == "`"));
            fills = fills && close != "'";
            var escape = l.name == "PowerShell" && close == "\"" ? '`' : (raw ? '\0' : '\\');
            next = "";
            while (i < n) {
                if (l.name == "Nix" && close == "''" && here (i, close)
                    && (ch (i + 2) == '$' || ch (i + 2) == '\'' || ch (i + 2) == '\\')) {   // ''$ is a $, and the string goes on
                    put (i, i + 3, ESCAPE);
                    i += 3;
                    continue;
                }
                if (here (i, close)) {
                    put (i, i + close.length, code);
                    return i + close.length;
                }
                if (s[i] == escape) {
                    var end = escape_end (i);
                    put (i, end, ESCAPE);
                    if (i + 1 >= n)   // the line end is escaped: the string goes on
                        next = "s%d".printf (which);
                    i = end;
                    continue;
                }
                if (s[i] == '$' && fills && (close != "`" || ch (i + 1) == '{' || Does.DOLLAR in l.does)) {
                    var end = variable_end (i);
                    if (end > i) {
                        put (i, end, FG);
                        i = end;
                        continue;
                    }
                }
                put (i, i + 1, code);
                i++;
            }
            if ("m" in how)
                next = "s%d".printf (which);
            return n;
        }

        /* A number's end. */
        int number_end (int i) {
            var j = i;
            while (j < n) {
                var c = s[j];
                if ((c == '+' || c == '-') && (s[j - 1] == 'e' || s[j - 1] == 'E') && ch (i + 1) != 'x' && s[i].isdigit () && j > i)
                    j++;
                else if (c == '.' && ch (j + 1) != '.' && !starts_name (ch (j + 1)))
                    j++;
                else if (c == '\'' && l.name in SEPARATED && j > i && s[j - 1].isxdigit () && ch (j + 1).isxdigit ())   // 1'000
                    j++;
                else if (c.isalnum () || c == '_' || (c == '%' && Does.STYLES in l.does))
                    j++;
                else
                    break;
            }
            return j;
        }

        /* A /…/ at i: its end; -1 when it's a division. more: what replaces it follows, and
         * another / (Perl's s/…/…/). */
        int regex_end (int i, bool more = false) {
            var set = false;
            var second = false;
            for (var j = i + 1; j < n && j < i + LOOK; j++) {
                if (s[j] == '\\')
                    j++;
                else if (s[j] == '[')
                    set = !second;
                else if (s[j] == ']')
                    set = false;
                else if (set)
                    continue;
                else if (s[j] == '/' && more) {
                    more = false;
                    second = true;
                } else if (s[j] == '/') {
                    j++;
                    while (j < n && s[j].isalpha ())
                        j++;
                    return j;
                }
            }
            return -1;
        }

        /* A here-document at i (<<END, <<-'END', <<~END, PHP's <<<END): the state it opens
         * and where its mark ends ("h", a - when the closing mark may be indented, its word);
         * "" when it isn't one. */
        string heredoc (int i, out int end) {
            end = i;
            var j = i + 2;
            var php = l.name == "PHP";
            if ((ch (j) == '<') != php)
                return "";
            if (php)
                j++;
            var dash = ch (j) == '-' || ch (j) == '~';
            if (dash)
                j++;
            else if (l.name == "Ruby" || l.name == "Perl")
                if (!(ch (j) == '"' || ch (j) == '\'' || ch (j).isupper ()))
                    return "";   // a << b
            if (Does.COMMANDS in l.does || php)
                j = past_spaces (j);
            var quote = ch (j) == '"' || ch (j) == '\'' ? ch (j) : '\0';
            if (quote != '\0' || (ch (j) == '\\' && Does.COMMANDS in l.does))   // \EOF is a quoted EOF
                j++;
            var a = j;
            if (!starts_name (ch (j)))
                return "";
            if (quote != '\0')
                while (j < n && s[j] != quote)
                    j++;
            else if (Does.COMMANDS in l.does)   // a shell's word goes on to a space or a sign of its own
                while (j < n && " \t;|&<>()`\"'".index_of_char (s[j]) < 0)
                    j++;
            else
                while (j < n && (s[j].isalnum () || s[j] == '_'))
                    j++;
            var word = part (a, j);
            if (quote != '\0' && ch (j) == quote)
                j++;
            end = j;
            return (dash || php ? "h-" : "h ") + word;
        }

        string plain_code (int from, string state) {
            var does = l.does;
            var shell = Does.COMMANDS in does;
            var i = from;
            var next = "";
            if (state.has_prefix ("h")) {
                var loose = state[1] == '-';
                var word = state.substring (2);
                var a = from;
                if (shell)   // <<- takes tabs away, nothing else
                    while (ch (a) == '\t')
                        a++;
                else
                    a = past_spaces (from);
                var b = int.min (a + word.length, n);
                if ((!loose && a > from) || part (a, b) != word
                    || (l.name == "PHP" ? ch (b).isalnum () || ch (b) == '_' : past_spaces (b) != n)) {
                    put (from, n, STRING);
                    return state;
                }
                put (a, b, LABEL);
                i = b;
            } else if (state.has_prefix ("c")) {
                var parts = state.substring (1).split (",");
                i = comment (int.parse (parts[0]), i, int.parse (parts[1]), out next);
            } else if (state.has_prefix ("s")) {
                i = quoted (int.parse (state.substring (1)), i, STRING, out next);
            }
            if (next != "")
                return next;

            var opens = "";               // the here-document the next line starts
            var value = i > from;         // what came before is a value: a / divides it
            var command = shell && state == "";   // a command may stand here
            var sums = 0;                 // the ( open in a shell's ((…)), where << moves bits
            var open = 0;                 // a shell's other (, opened on this line
            var deep = state.has_prefix ("v") ? int.parse (state.substring (1)) : 0;   // the brackets open in TOML
            var before = "";              // the keyword just before
            var start = past_spaces (from);

            // a line's own start: a directive, a table's name
            var remark = false;   // the line ends in a comment
            if (i == from && ch (start) == '#' && Does.DIRECTIVES in does) {
                var a = past_spaces (start + 1);
                var b = name_end (a);
                if (part (a, b) in DIRECTIVES) {
                    put (start, b, DIRECTIVE);
                    i = b;
                }
                if (part (a, b) == "include") {
                    var c = past_spaces (b);
                    if (ch (c) == '<') {
                        var d = c;
                        while (d < n && s[d] != '>')
                            d++;
                        d = int.min (d + 1, n);
                        put (c, d, STRING);
                        i = d;
                    }
                }
            } else if (i == from && ch (start) == '[' && l.name == "TOML" && deep == 0) {
                var b = start;
                while (b < n && s[b] != ']')
                    b++;
                while (b < n && s[b] == ']')
                    b++;
                put (start, b, TYPE);
                i = b;
            }

            while (i < n) {
                var c = s[i];
                if (c == ' ' || c == '\t' || c == '\r') {
                    i++;
                    continue;
                }

                // comments: a block first (Lua's --[[ starts as its line comment does)
                var block = -1;
                for (var k = 0; k < l.blocks.length && block < 0; k += 2)
                    if (here (i, l.blocks[k]) && (c != '=' || i == from))
                        block = k;
                if (block >= 0) {
                    var a = i;
                    i = comment (block, i + l.blocks[block].length, 1, out next);
                    put (a, a + l.blocks[block].length, COMMENT);
                    if (next != "")
                        return next;
                    continue;
                }
                var noted = false;   // it's a comment to the line's end
                foreach (unowned string mark in l.line_marks)
                    if (marked (i, mark) && !(Does.SPACED in does && i > from && " \t;()".index_of_char (s[i - 1]) < 0)
                        && !(mark[0].isalpha () && (i != start || in_name (ch (i + mark.length))))
                        && !(mark == "#" && l.name == "PHP" && ch (i + 1) == '['))
                        noted = true;
                if (noted) {
                    var b = i;
                    while (b < n && !(paged && here (b, "?>")))
                        b++;
                    put (i, b, COMMENT);
                    i = b;
                    remark = true;
                    continue;
                }
                if (paged && here (i, "?>")) {
                    put (i, i + 2, DIRECTIVE);
                    stop = i + 2;
                    return "";
                }

                // Rust's r"…" and r#"…"#, on one line
                if (l.name == "Rust" && c == 'r' && (ch (i + 1) == '"' || (ch (i + 1) == '#' && (ch (i + 2) == '"' || ch (i + 2) == '#')))) {
                    var a = i + 1;
                    while (ch (a) == '#')
                        a++;
                    var close = "\"" + string.nfill (a - i - 1, '#');
                    var b = a + 1;
                    while (b < n && b < i + LOOK && !here (b, close))
                        b++;
                    if (ch (a) == '"' && here (b, close)) {
                        put (i, b + close.length, STRING);
                        i = b + close.length;
                        value = true;
                        continue;
                    }
                }
                // what 'a is where nothing closes it
                if (c == '\'' && Does.LIFETIMES in does && starts_name (ch (i + 1)) && (uint8) s[i + 1] < 0x80 && ch (i + 2) != '\'') {
                    var b = name_end (i + 1);
                    put (i, b, LABEL);
                    i = b;
                    continue;
                }

                if (c == '\'' && l.name == "Julia" && i > from && (in_name (s[i - 1]) || ")]}'".index_of_char (s[i - 1]) >= 0)) {
                    put (i, i + 1, OPERATOR);   // A', transposed
                    i++;
                    value = true;
                    continue;
                }
                if ((c == '\'' || c == '"') && l.reads == Reads.YAML && i > from && " \t[{,:".index_of_char (s[i - 1]) < 0) {
                    i++;   // in a word (it's)
                    continue;
                }

                var quote = -1;
                for (var k = 0; k < l.quotes.length && quote < 0; k += 3)
                    if (here (i, l.quotes[k]))
                        quote = k;
                if (quote >= 0) {
                    var a = i;
                    var mark = l.quotes[quote].length;
                    var code = "c" in l.quotes[quote + 2] ? CHARACTER : STRING;
                    put (i, i + mark, code);
                    if (shell && c == '\'' && i > from && s[i - 1] == '$') {   // $'…' has escapes
                        i++;
                        while (i < n && s[i] != '\'')
                            i = s[i] == '\\' ? escape_end (i) : i + 1;
                        i = int.min (i + 1, n);
                        put (a, i, STRING);
                    } else {
                        i = quoted (quote, i + mark, code, out next);
                    }
                    if (next != "")
                        return next;
                    if (Does.KEYS in does) {
                        var after = ch (past_spaces (i));
                        if (after == ':' || (after == '=' && l.name == "TOML"))
                            for (var k = a; k < i; k++)
                                st[k] = PROPERTY;
                    }
                    value = true;
                    command = false;
                    before = "";
                    continue;
                }

                if (c == '\\') {
                    var b = escape_end (i);
                    if (Does.BACKSLASH in does && ch (i + 1).isalpha ()) {
                        while (b < n && s[b].isalpha ())
                            b++;
                        put (i, b, KEYWORD);
                    } else {
                        put (i, b, ESCAPE);
                    }
                    i = b;
                    command = false;
                    continue;
                }
                if (c == '$' && (Does.DOLLAR in does || (Does.TEMPLATE in does && ch (i + 1) == '{'))) {
                    var b = variable_end (i);
                    if (b > i) {
                        put (i, b, FG);
                        i = b;
                        value = true;
                        command = false;
                        continue;
                    }
                    put (i, i + 1, SPECIAL);
                    i++;
                    continue;
                }
                if (c == '<' && ch (i + 1) == '<' && Does.HEREDOC in does && opens == "" && sums == 0) {
                    int b;
                    opens = heredoc (i, out b);
                    if (opens != "") {
                        put (i, i + 2, OPERATOR);
                        put (i + 2, b, LABEL);
                        i = b;
                        continue;
                    }
                    if (shell && ch (i + 2) == '<') {   // <<< hands over a word
                        put (i, i + 3, OPERATOR);
                        i += 3;
                        continue;
                    }
                }
                if (c == '#' && ch (i + 1) == '[' && (l.name == "Rust" || l.name == "PHP")
                    || (c == '#' && ch (i + 1) == '!' && ch (i + 2) == '[')) {
                    var b = braces_end (i, '[', ']');
                    b = b > 0 ? b : n;
                    put (i, b, ATTRIBUTE);
                    i = b;
                    continue;
                }
                if (c == '@' && (Does.AT in does || Does.STYLES in does) && starts_name (ch (i + 1))) {
                    var b = name_end (i + 1);
                    put (i, b, Does.STYLES in does ? KEYWORD : ATTRIBUTE);
                    i = b;
                    value = true;
                    continue;
                }
                if (c == '/' && Does.REGEX in does && !value) {
                    var b = regex_end (i, l.name == "Perl" && (before == "s" || before == "tr"));
                    if (b > 0) {
                        put (i, b, REGEX);
                        i = b;
                        value = true;
                        continue;
                    }
                }
                if (Does.STYLES in does && (c == '#' || c == '.') && (starts_name (ch (i + 1)) || (c == '#' && ch (i + 1).isalnum ()))) {
                    var b = name_end (i + 1);
                    var hex = c == '#' && b - i <= 9;
                    for (var k = i + 1; k < b; k++)
                        hex = hex && s[k].isxdigit ();
                    put (i, b, hex ? NUMBER : TYPE);
                    i = b;
                    continue;
                }

                if (shell && " \t;|&()<>{}[]=!*?".index_of_char (c) < 0) {
                    i = shell_word (i, ref command, ref before);
                    continue;
                }
                if (c.isdigit () || (c == '.' && ch (i + 1).isdigit () && !value && !(i > from && s[i - 1] == '.'))) {
                    var b = int.max (number_end (i), i + 1);
                    put (i, b, NUMBER);
                    i = b;
                    value = true;
                    continue;
                }
                if (starts_name (c) || (Does.LISP in does && in_name (c)) || (c == '-' && Does.STYLES in does && in_name (ch (i + 1)))) {
                    i = name (i, from, ref value, ref before);
                    continue;
                }

                // marks
                var mark_code = "()[]{}".index_of_char (c) >= 0 ? BRACKETS : (",;.:".index_of_char (c) >= 0 ? DELIMITER : OPERATOR);
                put (i, i + 1, mark_code);
                value = c == ')' || c == ']' || c == '}';
                before = c == '.' || (c == '>' && i > from && s[i - 1] == '-') ? "." : (c == '(' ? "(" : "");
                if (shell) {
                    if (c == ')') {   // with nothing open it ends a case's pattern
                        command = sums == 0 && open == 0 && i > start && state == "";
                        if (sums > 0)
                            sums--;
                        else if (open > 0)
                            open--;
                    } else if (c == '(' && (sums > 0 || ch (i + 1) == '(')) {
                        sums++;
                        command = false;
                    } else if (";|&({!".index_of_char (c) >= 0 && !((c == '&' || c == '|' && l.name != "fish") && i > from && (s[i - 1] == '>' || s[i - 1] == '<'))) {
                        command = sums == 0;
                        if (c == '(')
                            open++;
                    } else if (c != '}') {
                        command = false;
                    }
                }
                if (l.name == "TOML" && (c == '[' || c == '{'))
                    deep++;
                else if (l.name == "TOML" && (c == ']' || c == '}'))
                    deep = int.max (deep - 1, 0);
                i++;
            }
            if (opens != "")
                return opens;
            if (deep > 0)
                return "v%d".printf (deep);
            return shell && !remark && n > from && s[n - 1] == '\\' ? "k" : "";   // the command goes on
        }

        /* A shell's word at i: a command, a name that's set, or only a word. → its end */
        int shell_word (int i, ref bool command, ref string before) {
            var b = i;
            while (b < n && " \t\r;|&()<>\"'`$={}[]\\*?".index_of_char (s[b]) < 0)
                b++;
            b = int.max (b, i + 1);
            var w = part (i, b);
            var code = l.word (w);
            if (before == "function") {
                put (i, b, FUNCTION);
                command = false;   // its { begins the commands, and fish has options there
                before = "";
            } else if (code == KEYWORD && (command || w == "in" || w == "do")) {
                put (i, b, KEYWORD);
                command = !(w in SAYS_WHAT);
                before = w;
            } else if (command && ch (b) == '=' && starts_name (s[i])) {   // name=value, and a command may follow
                put (b, b + 1, OPERATOR);
                b++;
                if (b < n && "\"'$`(".index_of_char (s[b]) >= 0) {
                    command = false;
                } else {
                    var a = b;
                    while (b < n && " \t;|&)\"'$`\\".index_of_char (s[b]) < 0)
                        b++;
                    if (a < b && s[a].isdigit ())
                        put (a, b, NUMBER);
                }
            } else if (command) {
                put (i, b, code != 0 ? code : FUNCTION);
                command = false;
                before = "";
            } else if (code == CONSTANT_BUILTIN) {
                put (i, b, code);
            } else {
                var digits = true;
                for (var k = i; k < b; k++)
                    digits = digits && s[k].isdigit ();
                if (digits)
                    put (i, b, NUMBER);
            }
            return b;
        }

        const string[] DIRECTIVES = {"include", "include_next", "import", "define", "undef", "if", "ifdef", "ifndef", "elif", "elifdef",
                                     "else", "endif", "error", "warning", "pragma", "line", "region", "endregion", "nullable", "version", "extension"};
        const string[] SEPARATED = {"C", "C++"};   // a number's digits can be parted by a '
        // the shell's keywords that a name or a value follows, not a command
        const string[] SAYS_WHAT = {"for", "case", "in", "select", "function", "return", "break", "continue", "exit", "local",
                                    "export", "declare", "typeset", "readonly", "unset", "switch", "end", "fi", "done", "esac"};
        // the keywords that name what follows
        const string[] MAKES_FUNCTION = {"def", "defp", "fn", "func", "fun", "function", "sub", "defmacro", "macro"};
        const string[] MAKES_TYPE = {"class", "struct", "enum", "interface", "trait", "impl", "extends", "implements", "new", "namespace",
                                     "module", "defmodule", "protocol", "record", "union", "message", "service", "errordomain", "throws"};

        /* A name at i: a word of the language, a function, a type, a property. → its end */
        int name (int i, int from, ref bool value, ref string before) {
            var does = l.does;
            var b = Does.LISP in does ? name_end (i) : name_end (i + 1);
            var w = part (i, b);
            // Python's r"", b"", f""; the letters go with the string
            if (l.name == "Python" && w.length <= 2 && (ch (b) == '"' || ch (b) == '\'')) {
                put (i, b, STRING);
                return b;
            }
            var after_dot = before == ".";
            var after_open = before == "(";
            var was = before;
            before = "";
            value = true;
            var code = after_dot ? 0 : l.word (w);
            var then = past_spaces (b);
            var call = ch (then) == '(';
            if (code != 0) {
                put (i, b, code);
                if (code == KEYWORD) {
                    value = false;
                    before = w;
                }
                return b;
            }
            if (Does.STYLES in does) {
                if (call)
                    put (i, b, FUNCTION);
                else if (ch (then) == ':' && !starts_name (ch (then + 1)) && ch (then + 1) != ':')
                    put (i, b, PROPERTY);
                else if (i > from && s[i - 1] == ':' || ch (then) == '{' || ch (then) == ',' && past_spaces (then + 1) == n)
                    put (i, b, TAG);
                return b;
            }
            if (Does.LISP in does) {
                if (after_open)
                    put (i, b, FUNCTION);
                return b;
            }
            if (Does.KEYS in does && (ch (then) == ':' || (ch (then) == '=' && ch (then + 1) != '=') || (l.name == "TOML" && ch (then) == '.'))) {
                put (i, b, PROPERTY);
                return b;
            }
            if (Does.BANG in does && ch (b) == '!' && ch (b + 1) != '=') {
                put (i, b + 1, MACRO);
                return b + 1;
            }
            if (was in MAKES_FUNCTION) {
                put (i, b, FUNCTION);
            } else if (was in MAKES_TYPE) {
                put (i, b, TYPE);
            } else if (after_dot) {
                put (i, b, call ? FUNCTION : (Does.CAPS in does && w[0].isupper () ? TYPE : PROPERTY));
            } else {
                var shouts = w.length > 1 && w[0].isupper ();
                for (var k = 0; k < w.length && shouts; k++)
                    shouts = !w[k].islower ();
                if (shouts && !(Does.BACKSLASH in does) && !(Does.ANY_CASE in does))
                    put (i, b, call ? MACRO : CONSTANT);
                else if (Does.CAPS in does && w[0].isupper ())
                    put (i, b, TYPE);
                else if (call && !(Does.BACKSLASH in does))
                    put (i, b, FUNCTION);
                else if (w.has_suffix ("_t") && Does.DIRECTIVES in does)
                    put (i, b, TYPE);
            }
            return b;
        }

        // ── What's written another way ──

        /* HTML and XML: the text is plain, the tags have the colours; what's in script and
         * style is read as what it is. The state: "c0,1" in a comment, "t" in a tag, "a" and
         * its quote in an attribute's value (each with the tag's name after a space), "e" and
         * the name, then the state inside, in a script or a style. */
        string tags (int from, string state) {
            var i = from;
            var inside = "";       // the tag's name, while its marks are read
            var in_tag = false;
            if (state.has_prefix ("c")) {
                string next;
                i = comment (0, i, 1, out next);
                if (next != "")
                    return next;
            } else if (state.has_prefix ("t")) {
                in_tag = true;
                inside = state.substring (2);
            } else if (state.has_prefix ("a")) {
                in_tag = true;
                inside = state.substring (3);
                i = value_end (i, state[1]);
                put (from, i, STRING);
                if (i == n && (n == from || s[n - 1] != state[1]))
                    return state;
            } else if (state.has_prefix ("e")) {
                var space = state.index_of_char (' ');
                var name = state.substring (1, space - 1);
                var next = embedded (ref i, name, state.substring (space + 1));
                if (next != "")
                    return next;
            }
            while (i < n) {
                if (!in_tag) {
                    if (here (i, "<!--")) {
                        string next;
                        var a = i;
                        i = comment (0, i + 4, 1, out next);
                        put (a, i, COMMENT);
                        if (next != "")
                            return next;
                    } else if (s[i] == '<' && (starts_name (ch (i + 1)) || "/!?".index_of_char (ch (i + 1)) >= 0 && ch (i + 1) != '\0')) {
                        var a = i + 1;
                        while (ch (a) == '/' || ch (a) == '!' || ch (a) == '?')
                            a++;
                        put (i, a, DELIMITER);
                        var b = a;
                        while (b < n && (s[b].isalnum () || "_-:.".index_of_char (s[b]) >= 0))
                            b++;
                        put (a, b, ch (i + 1) == '!' || ch (i + 1) == '?' ? DIRECTIVE : TAG);
                        inside = ch (i + 1) == '/' ? "" : part (a, b).ascii_down ();
                        in_tag = true;
                        i = b;
                    } else if (s[i] == '&') {
                        var b = i + 1;
                        while (b < n && (s[b].isalnum () || s[b] == '#'))
                            b++;
                        if (ch (b) == ';') {
                            put (i, b + 1, SPECIAL);
                            b++;
                        }
                        i = b;
                    } else {
                        i++;
                    }
                    continue;
                }
                var c = s[i];
                if (c == '>') {
                    put (i, i + 1, DELIMITER);
                    var alone = i > from && s[i - 1] == '/';
                    in_tag = false;
                    i++;
                    if ((inside == "script" || inside == "style") && !alone && l.name == "HTML") {
                        var next = embedded (ref i, inside, "");
                        if (next != "")
                            return next;
                    }
                } else if (c == '"' || c == '\'') {
                    var b = value_end (i + 1, c);
                    put (i, b, STRING);
                    if (b == n && (b == i + 1 || s[b - 1] != c))
                        return "a%c %s".printf (c, inside);
                    i = b;
                } else if (c == '/' || c == '?') {
                    put (i, i + 1, DELIMITER);
                    i++;
                } else if (c == '=') {
                    put (i, i + 1, OPERATOR);
                    i++;
                } else if (c == ' ' || c == '\t' || c == '\r') {
                    i++;
                } else {
                    var b = i + 1;
                    while (b < n && " \t\r=>/\"'".index_of_char (s[b]) < 0)
                        b++;
                    put (i, b, i > from && s[i - 1] == '=' ? STRING : TAG_ATTRIBUTE);
                    i = b;
                }
            }
            return in_tag ? "t " + inside : "";
        }

        /* A page with PHP in it: HTML, and PHP from <?php or <?= to ?>. The state: HTML's; in
         * PHP, "p", PHP's own, a | and HTML's, which goes on after it. */
        string page (int from, string state) {
            var bar = state.has_prefix ("p") ? state.last_index_of_char ('|') : -1;
            var html = bar < 0 ? state : state.substring (bar + 1);
            var php = bar < 0 ? "" : state.substring (1, bar - 1);
            var i = from;
            while (true) {
                if (bar < 0) {
                    var end = i;
                    while (end < n && !here (end, "<?php") && !here (end, "<?="))
                        end++;
                    html = other ("html", i, end, html);
                    if (end >= n)
                        return html;
                    i = end + (here (end, "<?=") ? 3 : 5);
                    put (end, i, DIRECTIVE);
                }
                paged = true;
                stop = -1;
                php = other ("php", i, n, php);
                paged = false;
                if (stop < 0)
                    return "p" + php + "|" + html;
                i = stop;
                bar = -1;
            }
        }

        /* Just after the next quote from i, or the line's end. */
        int value_end (int i, char quote) {
            while (i < n && s[i] != quote)
                i++;
            return int.min (i + 1, n);
        }

        /* A script's or a style's inside from i: read as what it is, until its closing tag. */
        string embedded (ref int i, string name, string state) {
            var end = i;
            while (end < n && !(s[end] == '<' && ch (end + 1) == '/' && part (end + 2, int.min (end + 2 + name.length, n)).ascii_down () == name))
                end++;
            var next = other (name == "script" ? "js" : "css", i, end, state);
            i = end;
            return end < n ? "" : "e%s %s".printf (name, next);
        }

        /* YAML: a key, then what it holds. The state: "b" and an indentation in a block of
         * text (| or >), or a string's. */
        string yaml (int from, string state) {
            var i = past_spaces (from);
            if (state.has_prefix ("b")) {
                if (i == n || i - from > int.parse (state.substring (1))) {
                    put (from, n, STRING);
                    return state;
                }
            } else if (state != "") {
                return plain_code (from, state);
            }
            if (here (i, "---") || here (i, "...")) {
                put (i, i + 3, SPECIAL);
                i += 3;
            } else if (ch (i) == '%') {
                put (i, n, DIRECTIVE);
                return "";
            }
            var deep = i - from;   // where a block of text's owner stands
            while (true) {
                i = past_spaces (i);
                while (ch (i) == '-' && (ch (i + 1) == ' ' || i + 1 == n)) {
                    put (i, i + 1, SPECIAL);
                    deep = i - from;
                    i = past_spaces (i + 1);
                }
                var colon = key_end (i);
                if (colon < 0)
                    break;
                deep = i - from;
                put (i, colon, PROPERTY);
                put (colon, colon + 1, DELIMITER);
                i = past_spaces (colon + 1);
                break;
            }
            while (ch (i) == '&' || ch (i) == '*' || ch (i) == '!') {
                var b = i;
                while (b < n && s[b] != ' ')
                    b++;
                put (i, b, s[i] == '!' ? TYPE : LABEL);
                i = past_spaces (b);
            }
            if (i >= n)
                return "";
            if (s[i] == '|' || s[i] == '>') {
                put (i, i + 1, OPERATOR);
                return "b%d".printf (deep);
            }
            if ("\"'[]{}#,".index_of_char (s[i]) >= 0)
                return plain_code (i, "");
            var end = i;   // plain words, to a comment
            while (end < n && !(s[end] == '#' && s[end - 1] == ' '))
                end++;
            var last = end;
            while (last > i && (s[last - 1] == ' ' || s[last - 1] == '\r'))
                last--;
            var number = s[i].isdigit () || (s[i] == '-' && ch (i + 1).isdigit ());
            for (var k = i + 1; k < last && number; k++)
                number = s[k].isalnum () || s[k] == '.' || s[k] == '_';
            var code = last - i < 10 ? l.word (part (i, last)) : 0;
            put (i, last, code != 0 ? code : (number ? NUMBER : STRING));
            put (end, n, COMMENT);
            return "";
        }

        /* Where a YAML key at i ends (its colon); -1 when there's none. */
        int key_end (int i) {
            if (i >= n || "#[]{},&*!|>%@`".index_of_char (s[i]) >= 0)
                return -1;
            var j = i;
            if (s[i] == '"' || s[i] == '\'') {
                j = value_end (i + 1, s[i]);
                j = past_spaces (j);
                return ch (j) == ':' ? j : -1;
            }
            while (j < n) {
                if (s[j] == ':' && (j + 1 == n || s[j + 1] == ' ' || s[j + 1] == '\t' || s[j + 1] == '\r'))
                    return j;
                if (s[j] == '#' && s[j - 1] == ' ' && j > i)
                    return -1;
                j++;
            }
            return -1;
        }

        /* A settings file: [section], name = value, or a name and its value (kitty.conf). */
        string settings (int from) {
            var i = past_spaces (from);
            if (i >= n)
                return "";
            if (s[i] == '#' || s[i] == ';') {
                put (i, n, COMMENT);
            } else if (s[i] == '[') {
                put (i, n, TYPE);
            } else {
                var b = i;
                while (b < n && s[b] != '=' && s[b] != ' ' && s[b] != '\t')
                    b++;
                put (i, b, PROPERTY);
                var a = past_spaces (b);
                if (ch (a) == '=') {
                    put (a, a + 1, OPERATOR);
                    a = past_spaces (a + 1);
                }
                var end = n;
                while (end > a && (s[end - 1] == ' ' || s[end - 1] == '\r'))
                    end--;
                var number = a < end && s[a].isdigit ();
                for (var k = a; k < end && number; k++)
                    number = s[k].isdigit () || s[k] == '.';
                var code = end > a && end - a < 10 ? l.word (part (a, end)) : 0;
                if (code != 0 || number)
                    put (a, end, code != 0 ? code : NUMBER);
                else if (ch (a) == '"' && s[end - 1] == '"')
                    put (a, end, STRING);
            }
            return "";
        }

        /* A Makefile: a target and what it needs, and its commands (after a tab) as shell.
         * The state: "r" and the shell's own while a command goes on, "k" while a list does. */
        string make (int from, string state) {
            if (ch (from) == '\t' || state.has_prefix ("r")) {
                var next = other ("sh", from, n, state.has_prefix ("r") ? state.substring (1) : "");
                return n > from && s[n - 1] == '\\' ? "r" + next : "";
            }
            var i = past_spaces (from);
            var colon = i;
            while (colon < n && s[colon] != ':' && s[colon] != '=' && s[colon] != '#') {
                var past = s[colon] == '$' && ch (colon + 1) == '(' ? braces_end (colon + 1, '(', ')') : -1;
                colon = past > 0 ? past : colon + 1;
            }
            if (ch (colon) == ':' && ch (colon + 1) != '=' && ch (colon + 1) != ':' && state == "") {
                put (i, colon, FUNCTION);
                put (colon, colon + 1, DELIMITER);
                i = colon + 1;
            }
            plain_code (i, "");
            return n > from && s[n - 1] == '\\' ? "k" : "";
        }

        string diff (int from) {
            if (from >= n)
                return "";
            if (s[from] == '+')
                put (from, n, ADDED);
            else if (s[from] == '-')
                put (from, n, REMOVED);
            else if (here (from, "@@"))
                put (from, n, ATTRIBUTE);
            else if (s[from] != ' ' && s[from] != '\\')
                put (from, n, KEYWORD);   // diff, index, new file
            return "";
        }

        /* What a terminal showed: a command after its $, and what it answered as it was. */
        string session (int from) {
            var i = past_spaces (from);
            if ((ch (i) == '$' || ch (i) == '#') && ch (i + 1) == ' ') {
                put (i, i + 1, SPECIAL);
                other ("sh", i + 2, n, "");
            }
            return "";
        }
    }
}
