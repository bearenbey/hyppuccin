/* Allow or revoke a local user on the X display, like `xhost +si:localuser:NAME`
 * (without needing xorg-xhost): bin/xallow. Speaks the X11 protocol directly over the
 * socket.
 *
 * Usage: xallow add|remove USER     (run as the user who owns the display) */
namespace Xallow {
    public const string USAGE = "usage: xallow add|remove USER";
    public const string HELP = """xallow lets a local user use this X display, as xhost +si:localuser:USER does.

  xallow add USER       let USER use this X display
  xallow remove USER    take that back
  xallow --help         this text""";
    public const string OWNER = "Run it as the user who owns the display, as plymouth/preview.sh does.";

    /* n bytes, or fewer when the other end closes first (recv with MSG_WAITALL). */
    uint8[] recv_all (Socket s, size_t n) throws Error {
        var got = new ByteArray ();
        var buf = new uint8[4096];
        while (got.len < n) {
            var want = size_t.min (n - got.len, buf.length);
            var r = s.receive (buf[0:want]);
            if (r <= 0)
                break;
            got.append (buf[0:r]);
        }
        return got.data;
    }

    void put16 (ByteArray b, uint v) {
        b.append ({(uint8) (v & 0xff), (uint8) (v >> 8 & 0xff)});
    }

    void send_all (Socket s, uint8[] data) throws Error {
        size_t sent = 0;
        while (sent < data.length)
            sent += s.send (data[sent:data.length]);
    }

    int main (string[] args) {
        if (args.length == 2 && (args[1] == "-h" || args[1] == "--help")) {
            stdout.printf ("%s\n\n%s\n", HELP, OWNER);
            return 0;
        }
        if (args.length != 3 || !(args[1] == "add" || args[1] == "remove")) {
            stderr.printf ("%s\n", USAGE);   // a mistake in the arguments: exit 2 (DESIGN.md → Programs)
            return 2;
        }
        var mode = args[1];
        var user = args[2];
        var display = Environment.get_variable ("DISPLAY") ?? ":0";
        var parts = display.split (":");
        if (parts.length < 2) {
            stderr.printf ("xallow: DISPLAY=%s names no display.\n", display);
            return 1;
        }
        var disp = parts[1].split (".")[0];
        try {
            var s = new Socket (SocketFamily.UNIX, SocketType.STREAM, SocketProtocol.DEFAULT);
            s.connect (new UnixSocketAddress ("/tmp/.X11-unix/X" + disp));

            var setup = new ByteArray ();   // connection setup, no auth
            setup.append ({'l', 0});
            put16 (setup, 11);
            put16 (setup, 0);
            put16 (setup, 0);
            put16 (setup, 0);
            setup.append ({0, 0});
            send_all (s, setup.data);
            var head = recv_all (s, 8);
            if (head.length == 0)
                throw new IOError.CLOSED ("X closed the connection");
            if (head[0] != 1) {
                stderr.printf ("xallow: X refused the connection. %s\n", OWNER);
                return 1;
            }
            if (head.length < 8)
                throw new IOError.CLOSED ("X closed the connection");
            recv_all (s, (head[6] | head[7] << 8) * 4);

            var addr = new ByteArray ();
            addr.append ("localuser".data);
            addr.append ({0});
            addr.append (user.data);
            var pad = (4 - addr.len % 4) % 4;
            var req = new ByteArray ();   // ChangeHosts
            req.append ({109, mode == "add" ? (uint8) 0 : (uint8) 1});
            put16 (req, 2 + (addr.len + pad) / 4);
            req.append ({5, 0});
            put16 (req, addr.len);
            req.append (addr.data);
            for (var i = 0; i < pad; i++)
                req.append ({0});
            send_all (s, req.data);
            send_all (s, {43, 0, 1, 0});   // GetInputFocus: sync
            var reply = recv_all (s, 32);
            if (reply.length == 0)
                throw new IOError.CLOSED ("X closed the connection");
            if (reply[0] == 0) {
                stderr.printf ("xallow: X wouldn't change its host list (error %u). %s\n",
                          reply.length > 1 ? reply[1] : 0, OWNER);
                return 1;
            }
            s.close ();
        } catch (Error e) {
            stderr.printf ("xallow: %s\n", e.message);
            return 1;
        }
        return 0;
    }
}
