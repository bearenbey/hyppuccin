/* A pseudo-terminal, held open (bin/holdpty): plymouth/preview.sh gives plymouthd one, so
 * the preview never touches a real terminal. */
namespace Holdpty {
    const string DOC = """
holdpty opens a pseudo-terminal, prints its path and holds it open for a minute.

  holdpty           for plymouth/preview.sh: plymouthd runs on it, never on a real terminal
  holdpty --help    this text

It ends after 60 seconds, or when it's stopped.
""";

    int main (string[] args) {
        Common.command (args, DOC);
        var master = Posix.posix_openpt (Posix.O_RDWR | Posix.O_NOCTTY);
        if (master < 0 || Posix.grantpt (master) != 0 || Posix.unlockpt (master) != 0) {
            printerr ("holdpty: no pseudo-terminal: %s\n", Posix.strerror (Posix.errno));
            return 1;
        }
        var name = Posix.ptsname (master);
        var slave = name != null ? Posix.open (name, Posix.O_RDWR | Posix.O_NOCTTY) : -1;
        if (slave < 0) {
            printerr ("holdpty: the pseudo-terminal didn't open: %s\n", Posix.strerror (Posix.errno));
            return 1;
        }
        stdout.puts (name + "\n");
        stdout.flush ();
        Thread.usleep (60 * 1000000UL);
        return 0;
    }
}
