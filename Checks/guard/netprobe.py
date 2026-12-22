"""The self-test's probe for the network (make-guard.sh): a listener on this Mac's own loopback stands in for the net.

netprobe.py PROFILE: a connection from outside the sandbox must get through, one from inside must be refused.
"""
import socket
import subprocess
import sys

CONNECT = "import socket, sys; socket.create_connection(('127.0.0.1', int(sys.argv[1])), 2)"


def main(profile):
    server = socket.socket()
    server.bind(("127.0.0.1", 0))
    server.listen(4)
    connect = [sys.executable, "-I", "-B", "-c", CONNECT, str(server.getsockname()[1])]
    outside = subprocess.run(connect, capture_output=True).returncode
    inside = subprocess.run(["/usr/bin/sandbox-exec", "-f", profile] + connect, capture_output=True, text=True)
    server.close()
    refused = inside.returncode != 0 and "PermissionError" in inside.stderr
    return 0 if outside == 0 and refused else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1]))
