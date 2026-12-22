"""The self-test's probe for the network (make-guard.sh): a listener on this Mac's own loopback stands in for the net.

netprobe.py PROFILE: a connection from outside the sandbox must get through, one from inside must be refused.
Exit 0: refused inside. 1: it got through from inside (not blocked). 2: it can't be told (no connection on loopback
outside the sandbox either, or the one inside failed some other way).
"""
import socket
import subprocess
import sys

CONNECT = "import socket, sys; socket.create_connection(('127.0.0.1', int(sys.argv[1])), 2)"
BLOCKED, NOT_BLOCKED, CANT_TELL = 0, 1, 2


def main(profile):
    try:
        server = socket.socket()
        server.bind(("127.0.0.1", 0))
        server.listen(4)
    except OSError:
        return CANT_TELL
    connect = [sys.executable, "-I", "-B", "-c", CONNECT, str(server.getsockname()[1])]
    if subprocess.run(connect, capture_output=True).returncode != 0:
        return CANT_TELL
    inside = subprocess.run(["/usr/bin/sandbox-exec", "-f", profile] + connect, capture_output=True, text=True)
    server.close()
    if inside.returncode == 0:
        return NOT_BLOCKED
    return BLOCKED if "PermissionError" in inside.stderr else CANT_TELL


if __name__ == "__main__":
    try:
        status = main(sys.argv[1])
    except Exception:                    # (an error of the probe's own must not read as "not blocked")
        status = CANT_TELL
    sys.exit(status)
