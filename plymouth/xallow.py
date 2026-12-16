#!/usr/bin/env -S python3 -B
"""Allow or revoke a local user on the X display, like `xhost +si:localuser:NAME`
(without needing xorg-xhost). Speaks the X11 protocol directly over the socket.

Usage: xallow.py add|remove USER     (run as the user who owns the display)
"""
import os
import socket
import struct
import sys


USAGE = "usage: xallow.py add|remove USER"
OWNER = "Run it as the user who owns the display, as plymouth/preview.sh does."


def main():
    if len(sys.argv) != 3 or sys.argv[1] not in ("add", "remove"):
        print(USAGE, file=sys.stderr)   # a mistake in the arguments: exit 2 (DESIGN.md → Programs)
        sys.exit(2)
    mode, user = sys.argv[1], sys.argv[2]
    disp = os.environ.get("DISPLAY", ":0").split(":")[1].split(".")[0]
    with socket.socket(socket.AF_UNIX) as s:
        s.connect(f"/tmp/.X11-unix/X{disp}")

        s.sendall(struct.pack("<cxHHHHxx", b"l", 11, 0, 0, 0))   # connection setup, no auth
        head = s.recv(8, socket.MSG_WAITALL)
        if head[0] != 1:
            sys.exit(f"xallow.py: X refused the connection. {OWNER}")
        s.recv(struct.unpack("<H", head[6:8])[0] * 4, socket.MSG_WAITALL)

        addr = b"localuser\0" + user.encode()
        pad = (-len(addr)) % 4
        s.sendall(struct.pack("<BBHBxH", 109, 0 if mode == "add" else 1,   # ChangeHosts
                              2 + (len(addr) + pad) // 4, 5, len(addr)) + addr + b"\0" * pad)
        s.sendall(struct.pack("<BxH", 43, 1))                               # GetInputFocus: sync
        reply = s.recv(32, socket.MSG_WAITALL)
        if reply[0] == 0:
            sys.exit(f"xallow.py: X wouldn't change its host list (error {reply[1]}). {OWNER}")


if __name__ == "__main__":
    main()
