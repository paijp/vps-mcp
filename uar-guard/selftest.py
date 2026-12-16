# uar-guard selftest: perform each watched pattern once, harmlessly
# (no exploit; the sockets only talk to 127.0.0.1).
#   python3 selftest.py 143204 | 143204b | 143466
import ctypes, socket, struct, sys

if sys.argv[1] == "143204":
    srv = socket.socket()
    srv.bind(("127.0.0.1", 0))
    srv.listen()
    s = socket.socket()
    s.connect(srv.getsockname())
    # connect(AF_UNSPEC) disconnects; then make the same socket a listener
    ctypes.CDLL(None).connect(s.fileno(), struct.pack("H", 0) + b"\0" * 14, 16)
    s.listen()
elif sys.argv[1] == "143204b":
    # listen(), shutdown() (disconnects the listener), then connect()
    srv = socket.socket()
    srv.bind(("127.0.0.1", 0))
    srv.listen()
    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    s.listen()
    s.shutdown(socket.SHUT_RDWR)
    try:
        s.connect(srv.getsockname())
    except OSError:
        pass  # the probe fires on entry, whatever connect() returns
elif sys.argv[1] == "143466":
    s = socket.socket(socket.AF_INET6, socket.SOCK_STREAM)
    try:
        s.setsockopt(41, 1, 2)  # SOL_IPV6, IPV6_ADDRFORM, AF_INET
    except OSError:
        pass  # refused on an unconnected socket; the probe has fired anyway
else:
    sys.exit(2)
