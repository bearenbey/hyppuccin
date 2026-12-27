/* What the desktop can show, by name: the key half (desktop) checks a name without
 * loading GTK, and the shell (desktop-shell) knows which piece shows it. */
namespace Names {
    public const string BUS = "org.hyppuccin.Desktop";
    public const string OBJECT = "/org/hyppuccin/Desktop";

    public const string[] POPUPS = {"volume", "mic"};
    public const string[] MENUS = {"apps", "power", "logout", "windows", "wallpapers", "clipboard", "emoji",
                                   "calculator"};
    public const string[] DRAWERS = {"audio", "battery", "bright", "bt", "clock", "health", "idle", "media", "net",
                                     "night", "updates", "vault", "weather"};

    public const string[] SCREENSHOTS = {"region", "window", "screen"};

    public bool shows (string what) {
        return what in POPUPS || what in MENUS || what in DRAWERS;
    }
}
