#!/usr/bin/env python3
"""HTTP/2 conformance suite for Ember, in the spirit of h2spec.

Speaks raw frames over a socket (python-hpack only builds header blocks), so
it can send exactly the malformed sequences RFC 9113 / RFC 7541 talk about
and check the precise error the server answers with: which error code, and
whether it is a stream error (RST_STREAM) or a connection error (GOAWAY
followed by the server closing the socket).

usage: python3 tools/conformance.py [port]
"""
import socket, struct, sys, time, hashlib, base64
from hpack import Encoder, Decoder

PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 8080
PREFACE = b"PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n"
DATA, HEADERS, PRIORITY, RST, SETTINGS, PUSH, PING, GOAWAY, WU, CONT = range(10)
ES, ACK, EH, PADDED, PRIO = 0x1, 0x1, 0x4, 0x8, 0x20
ERR = {0: "NO_ERROR", 1: "PROTOCOL_ERROR", 2: "INTERNAL_ERROR", 3: "FLOW_CONTROL_ERROR", 5: "STREAM_CLOSED",
       6: "FRAME_SIZE_ERROR", 7: "REFUSED_STREAM", 8: "CANCEL", 9: "COMPRESSION_ERROR", 11: "ENHANCE_YOUR_CALM"}
CODE = {v: k for k, v in ERR.items()}
NAMES = ["DATA", "HEADERS", "PRIORITY", "RST_STREAM", "SETTINGS", "PUSH_PROMISE", "PING", "GOAWAY", "WINDOW_UPDATE", "CONTINUATION"]


class Closed(Exception):
    pass


def frame(t, flags, sid, payload=b""):
    return struct.pack(">I", len(payload))[1:] + bytes([t, flags]) + struct.pack(">I", sid) + payload


def settings(*pairs):
    return b"".join(struct.pack(">HI", i, v) for i, v in pairs)


class Conn:
    def __init__(self, settings_pairs=(), handshake=True, port=PORT):
        self.s = socket.create_connection(("127.0.0.1", port))
        self.s.settimeout(3)
        self.buf = b""
        self.enc = Encoder()
        self.dec = Decoder()
        self.dec.max_header_list_size = 1 << 24
        self.server_settings = {}
        self.pending = []
        self.streams = {}
        self.hblock = b""
        if handshake:
            self.raw(PREFACE + frame(SETTINGS, 0, 0, settings(*settings_pairs)))
            while True:
                f = self.read()
                if f[0] == SETTINGS and not f[1] & ACK:
                    for i in range(0, len(f[3]), 6):
                        k, v = struct.unpack(">HI", f[3][i:i + 6])
                        self.server_settings[k] = v
                    break
                self.pending.append(f)
            self.send(SETTINGS, ACK, 0)

    def raw(self, b):
        self.s.sendall(b)

    def send(self, t, flags, sid, payload=b""):
        self.raw(frame(t, flags, sid, payload))

    def block(self, hs):
        return self.enc.encode(hs)

    def req(self, sid, path="/hello", method="GET", extra=(), es=True, hs=None):
        hs = hs or [(":method", method), (":scheme", "http"), (":path", path), (":authority", "localhost")] + list(extra)
        self.send(HEADERS, EH | (ES if es else 0), sid, self.block(hs))

    def read(self, timeout=3):
        if self.pending:
            return self.pending.pop(0)
        self.s.settimeout(timeout)
        while True:
            if len(self.buf) >= 9:
                n = int.from_bytes(self.buf[:3], "big")
                if len(self.buf) >= 9 + n:
                    t, fl = self.buf[3], self.buf[4]
                    sid = int.from_bytes(self.buf[5:9], "big") & 0x7FFFFFFF
                    p = self.buf[9:9 + n]
                    self.buf = self.buf[9 + n:]
                    return (t, fl, sid, p)
            try:
                d = self.s.recv(1 << 16)
            except (ConnectionResetError, BrokenPipeError):
                raise Closed()
            if not d:
                raise Closed()
            self.buf += d

    def read_type(self, t, timeout=3):
        while True:
            f = self.read(timeout)
            if f[0] == t:
                return f

    def eof(self, timeout=2):
        """True if the server closes the connection (after any pending frames)."""
        end = time.time() + timeout
        try:
            while time.time() < end:
                self.read(max(0.05, end - time.time()))
        except Closed:
            return True
        except socket.timeout:
            return False
        return False

    def ping_ok(self):
        try:
            self.send(PING, 0, 0, b"alive!!!")
            while True:
                f = self.read()
                if f[0] == PING and f[1] & ACK and f[3] == b"alive!!!":
                    return True
        except (Closed, socket.timeout, OSError):
            return False

    def response(self, sid, auto_wu=True, timeout=5):
        """Collects one response: (status, headers, body, trailers, frames).
        Frames for other streams are remembered for their own response() call."""
        st = self.streams.setdefault(sid, {"hdrs": None, "body": b"", "tr": None, "frames": [], "done": False})
        while not st["done"]:
            t, fl, s, p = self.read(timeout)
            o = self.streams.setdefault(s, {"hdrs": None, "body": b"", "tr": None, "frames": [], "done": False})
            if t in (HEADERS, CONT):
                if t == HEADERS:
                    self.block_flags = fl
                self.hblock += strip(t, fl, p) if t == HEADERS else p
                if fl & EH:
                    decoded = [(n.decode(), v.decode()) for n, v in self.dec.decode(self.hblock, raw=True)]
                    self.hblock = b""
                    if o["hdrs"] is None:
                        o["hdrs"] = decoded
                    else:
                        o["tr"] = decoded
                    if self.block_flags & ES:
                        o["done"] = True
                continue
            if s == 0:
                continue
            o["frames"].append((t, fl, len(p)))
            if t == DATA:
                o["body"] += strip(t, fl, p)
                if auto_wu and len(p):
                    self.send(WU, 0, 0, struct.pack(">I", len(p)))
                    if not fl & ES:
                        self.send(WU, 0, s, struct.pack(">I", len(p)))
                if fl & ES:
                    o["done"] = True
            elif t == RST and s == sid:
                raise AssertionError("stream reset: " + ERR.get(struct.unpack(">I", p)[0], "?"))
        status = int(dict(st["hdrs"])[":status"]) if st["hdrs"] else None
        return status, st["hdrs"], st["body"], st["tr"], st["frames"]

    def close(self):
        try:
            self.s.close()
        except OSError:
            pass


def strip(t, fl, p):
    if fl & PADDED:
        pad = p[0]
        p = p[1:len(p) - pad]
    if t == HEADERS and fl & PRIO:
        p = p[5:]
    return p


# ------------------------------------------------------------- expectations

def expect_goaway(c, code):
    try:
        while True:
            t, fl, sid, p = c.read()
            if t == GOAWAY:
                got = struct.unpack(">I", p[4:8])[0]
                if got != CODE[code]:
                    return f"GOAWAY {ERR.get(got, got)} instead of {code}"
                if not c.eof():
                    return "GOAWAY sent but connection not closed"
                return None
    except Closed:
        return f"connection closed without GOAWAY {code}"
    except socket.timeout:
        return f"timeout waiting for GOAWAY {code}"


def expect_rst(c, sid, code):
    try:
        while True:
            t, fl, s, p = c.read()
            if t == RST and s == sid:
                got = struct.unpack(">I", p)[0]
                if got != CODE[code]:
                    return f"RST_STREAM {ERR.get(got, got)} instead of {code}"
                return None if c.ping_ok() else "connection unusable after stream error"
            if t == GOAWAY:
                return f"connection error {ERR.get(struct.unpack('>I', p[4:8])[0])} instead of stream error {code}"
            if t in (HEADERS, CONT) and s == sid:
                return f"got {NAMES[t]} instead of RST_STREAM {code}"
    except Closed:
        return "connection closed instead of RST_STREAM"
    except socket.timeout:
        return f"timeout waiting for RST_STREAM {code}"


def expect_status(c, sid, status=200):
    try:
        st, hs, body, tr, _ = c.response(sid)
    except AssertionError as e:
        return str(e)
    except (Closed, socket.timeout):
        return "no response"
    return None if st == status else f"status {st} instead of {status}"


TESTS = []


def test(section, desc):
    def deco(fn):
        TESTS.append((section, desc, fn))
        return fn
    return deco


H = lambda path="/hello", method="GET": [(":method", method), (":scheme", "http"), (":path", path), (":authority", "localhost")]

# ------------------------------------------------------------------ §3.4 preface

@test("3.4", "invalid connection preface -> GOAWAY PROTOCOL_ERROR")
def _():
    c = Conn(handshake=False)
    c.raw(b"PRI * HTTP/2.0\r\n\r\nXX\r\n\r\n")
    return expect_goaway(c, "PROTOCOL_ERROR")


@test("3.4", "first frame after preface is not SETTINGS -> PROTOCOL_ERROR")
def _():
    c = Conn(handshake=False)
    c.raw(PREFACE + frame(PING, 0, 0, b"12345678"))
    return expect_goaway(c, "PROTOCOL_ERROR")


@test("3.4", "server's first frame is SETTINGS and it advertises its limits")
def _():
    c = Conn()
    ok = c.server_settings.get(3) == 128 and c.server_settings.get(4) == 1048576
    return None if ok else f"settings {c.server_settings}"

# ------------------------------------------------------------- §4 frame layer

@test("4.1", "unknown frame type is ignored")
def _():
    c = Conn()
    c.send(0x42, 0xFF, 0, b"whatever")
    c.send(0x42, 0, 1, b"x" * 100)
    return None if c.ping_ok() else "no PING ACK after unknown frame"


@test("4.1", "unknown flags are ignored")
def _():
    c = Conn()
    c.send(PING, 0xFE, 0, b"alive!!!")
    f = c.read_type(PING)
    return None if f[0] == PING and f[1] & ACK else f"got {f}"


@test("4.1", "reserved stream-id bit is ignored")
def _():
    c = Conn()
    c.raw(struct.pack(">I", 8)[1:] + bytes([PING, 0]) + struct.pack(">I", 0x80000000) + b"alive!!!")
    f = c.read_type(PING)
    return None if f[0] == PING and f[1] & ACK else f"got {f}"


@test("4.2", "DATA frame larger than SETTINGS_MAX_FRAME_SIZE -> FRAME_SIZE_ERROR")
def _():
    c = Conn()
    c.req(1, "/echo", "POST", es=False)
    c.send(DATA, ES, 1, b"x" * 16385)
    return expect_goaway(c, "FRAME_SIZE_ERROR")


@test("4.2", "HEADERS frame larger than SETTINGS_MAX_FRAME_SIZE -> FRAME_SIZE_ERROR")
def _():
    c = Conn()
    c.send(HEADERS, EH | ES, 1, c.block(H() + [("x-big", "y" * 30000)]))
    return expect_goaway(c, "FRAME_SIZE_ERROR")


@test("4.3", "undecodable header block -> COMPRESSION_ERROR")
def _():
    c = Conn()
    c.send(HEADERS, EH | ES, 1, b"\x80")
    return expect_goaway(c, "COMPRESSION_ERROR")


@test("4.3", "other frame inside a header block -> PROTOCOL_ERROR")
def _():
    c = Conn()
    b = c.block(H())
    c.send(HEADERS, ES, 1, b[:3])
    c.send(PRIORITY, 0, 3, b"\x00\x00\x00\x00\x10")
    return expect_goaway(c, "PROTOCOL_ERROR")

# --------------------------------------------------------- §5.1 stream states

@test("5.1", "idle: DATA -> PROTOCOL_ERROR")
def _():
    c = Conn(); c.send(DATA, 0, 1, b"x"); return expect_goaway(c, "PROTOCOL_ERROR")


@test("5.1", "idle: RST_STREAM -> PROTOCOL_ERROR")
def _():
    c = Conn(); c.send(RST, 0, 1, b"\0\0\0\x08"); return expect_goaway(c, "PROTOCOL_ERROR")


@test("5.1", "idle: WINDOW_UPDATE -> PROTOCOL_ERROR")
def _():
    c = Conn(); c.send(WU, 0, 1, b"\0\0\0\x01"); return expect_goaway(c, "PROTOCOL_ERROR")


@test("5.1", "idle: CONTINUATION -> PROTOCOL_ERROR")
def _():
    c = Conn(); c.send(CONT, EH, 1, c.block(H())); return expect_goaway(c, "PROTOCOL_ERROR")


@test("5.1", "idle: PRIORITY is allowed and does not open the stream")
def _():
    c = Conn()
    c.send(PRIORITY, 0, 1, b"\x00\x00\x00\x00\x10")
    c.req(1)
    return expect_status(c, 1)


@test("5.1", "half-closed (remote): DATA -> STREAM_CLOSED")
def _():
    c = Conn(); c.req(1, "/sleep/500"); c.send(DATA, 0, 1, b"x"); return expect_rst(c, 1, "STREAM_CLOSED")


@test("5.1", "half-closed (remote): HEADERS -> STREAM_CLOSED")
def _():
    c = Conn(); c.req(1, "/sleep/500")
    c.send(HEADERS, EH | ES, 1, c.block([("x-trailer", "1")]))
    return expect_rst(c, 1, "STREAM_CLOSED")


@test("5.1", "half-closed (remote): WINDOW_UPDATE and PRIORITY are allowed")
def _():
    c = Conn(); c.req(1, "/sleep/200")
    c.send(WU, 0, 1, b"\0\0\0\x10"); c.send(PRIORITY, 0, 1, b"\x00\x00\x00\x00\x10")
    return expect_status(c, 1)


@test("5.1", "closed (client RST_STREAM): DATA -> STREAM_CLOSED")
def _():
    c = Conn(); c.req(1, "/echo", "POST", es=False)
    c.send(RST, 0, 1, b"\0\0\0\x08")
    c.send(DATA, 0, 1, b"x")
    return expect_rst(c, 1, "STREAM_CLOSED")


@test("5.1", "closed (client RST_STREAM): HEADERS -> STREAM_CLOSED")
def _():
    c = Conn(); c.req(1, "/echo", "POST", es=False)
    c.send(RST, 0, 1, b"\0\0\0\x08")
    c.send(HEADERS, EH | ES, 1, c.block([("x-t", "1")]))
    return expect_rst(c, 1, "STREAM_CLOSED")


@test("5.1", "closed (both END_STREAM): DATA -> STREAM_CLOSED")
def _():
    c = Conn(); c.req(1); c.response(1)
    c.send(DATA, 0, 1, b"x")
    return expect_goaway(c, "STREAM_CLOSED")


@test("5.1", "closed (both END_STREAM): HEADERS -> STREAM_CLOSED")
def _():
    c = Conn(); c.req(1); c.response(1)
    c.req(1)
    return expect_goaway(c, "STREAM_CLOSED")


@test("5.1", "closed: WINDOW_UPDATE, RST_STREAM and PRIORITY are ignored")
def _():
    c = Conn(); c.req(1); c.response(1)
    c.send(WU, 0, 1, b"\0\0\0\x01"); c.send(RST, 0, 1, b"\0\0\0\x08"); c.send(PRIORITY, 0, 1, b"\0\0\0\0\x10")
    return None if c.ping_ok() else "connection died"


@test("5.1.1", "even-numbered client stream id -> PROTOCOL_ERROR")
def _():
    c = Conn(); c.req(2); return expect_goaway(c, "PROTOCOL_ERROR")


@test("5.1.1", "stream id lower than a previous one -> PROTOCOL_ERROR")
def _():
    c = Conn(); c.req(5); c.response(5); c.req(3); return expect_goaway(c, "PROTOCOL_ERROR")


@test("5.1.2", "exceeding SETTINGS_MAX_CONCURRENT_STREAMS -> REFUSED_STREAM")
def _():
    c = Conn()
    for i in range(128):
        c.req(1 + 2 * i, "/sleep/1500")
    c.req(1 + 2 * 128, "/hello")
    return expect_rst(c, 1 + 2 * 128, "REFUSED_STREAM")


@test("5.3.1", "HEADERS that depends on itself -> PROTOCOL_ERROR (stream)")
def _():
    c = Conn()
    c.send(HEADERS, EH | ES | PRIO, 1, struct.pack(">IB", 1, 16) + c.block(H()))
    return expect_rst(c, 1, "PROTOCOL_ERROR")


@test("5.3.1", "PRIORITY that depends on itself -> PROTOCOL_ERROR (stream)")
def _():
    c = Conn(); c.send(PRIORITY, 0, 3, struct.pack(">IB", 3, 16)); return expect_rst(c, 3, "PROTOCOL_ERROR")


@test("5.5", "unknown frame inside a header block -> PROTOCOL_ERROR")
def _():
    c = Conn(); b = c.block(H())
    c.send(HEADERS, ES, 1, b[:2]); c.send(0x42, 0, 1, b"x"); c.send(CONT, EH, 1, b[2:])
    return expect_goaway(c, "PROTOCOL_ERROR")

# ---------------------------------------------------------- §6 frame definitions

@test("6.1", "DATA on stream 0 -> PROTOCOL_ERROR")
def _():
    c = Conn(); c.send(DATA, 0, 0, b"x"); return expect_goaway(c, "PROTOCOL_ERROR")


@test("6.1", "DATA with pad length >= payload -> PROTOCOL_ERROR")
def _():
    c = Conn(); c.req(1, "/echo", "POST", es=False)
    c.send(DATA, PADDED | ES, 1, b"\x05abc")
    return expect_goaway(c, "PROTOCOL_ERROR")


@test("6.1", "padded DATA is accepted and padding is stripped")
def _():
    c = Conn(); c.req(1, "/sha256", "POST", es=False)
    c.send(DATA, PADDED, 1, b"\x03abc\0\0\0"); c.send(DATA, PADDED | ES, 1, b"\x00def")
    st, hs, body, *_ = c.response(1)
    want = hashlib.sha256(b"abcdef").hexdigest()
    return None if body.decode().startswith(want) else f"body {body!r}"


@test("6.2", "HEADERS on stream 0 -> PROTOCOL_ERROR")
def _():
    c = Conn(); c.send(HEADERS, EH | ES, 0, c.block(H())); return expect_goaway(c, "PROTOCOL_ERROR")


@test("6.2", "HEADERS with pad length >= payload -> PROTOCOL_ERROR")
def _():
    c = Conn(); b = c.block(H()); c.send(HEADERS, EH | ES | PADDED, 1, bytes([len(b) + 1]) + b)
    return expect_goaway(c, "PROTOCOL_ERROR")


@test("6.2", "HEADERS with padding and priority fields -> 200")
def _():
    c = Conn(); b = c.block(H())
    c.send(HEADERS, EH | ES | PADDED | PRIO, 1, b"\x04" + struct.pack(">IB", 0x80000000, 200) + b + b"\0" * 4)
    return expect_status(c, 1)


@test("6.2", "HEADERS without END_HEADERS followed by DATA -> PROTOCOL_ERROR")
def _():
    c = Conn(); b = c.block(H("/echo", "POST")); c.send(HEADERS, 0, 1, b); c.send(DATA, 0, 1, b"x")
    return expect_goaway(c, "PROTOCOL_ERROR")


@test("6.3", "PRIORITY on stream 0 -> PROTOCOL_ERROR")
def _():
    c = Conn(); c.send(PRIORITY, 0, 0, b"\0\0\0\x01\x10"); return expect_goaway(c, "PROTOCOL_ERROR")


@test("6.3", "PRIORITY with length 4 -> FRAME_SIZE_ERROR (stream)")
def _():
    c = Conn(); c.send(PRIORITY, 0, 1, b"\0\0\0\x03"); return expect_rst(c, 1, "FRAME_SIZE_ERROR")


@test("6.4", "RST_STREAM on stream 0 -> PROTOCOL_ERROR")
def _():
    c = Conn(); c.send(RST, 0, 0, b"\0\0\0\x08"); return expect_goaway(c, "PROTOCOL_ERROR")


@test("6.4", "RST_STREAM with length 3 -> FRAME_SIZE_ERROR")
def _():
    c = Conn(); c.req(1, "/sleep/500"); c.send(RST, 0, 1, b"\0\0\x08"); return expect_goaway(c, "FRAME_SIZE_ERROR")


@test("6.4", "RST_STREAM cancels a download; the connection keeps working")
def _():
    c = Conn(); c.req(1, "/bytes/50000000")
    got = 0
    while got < 60000:
        t, fl, s, p = c.read()
        if t == DATA:
            got += len(p)
    c.send(RST, 0, 1, b"\0\0\0\x08")
    c.send(WU, 0, 0, struct.pack(">I", 1 << 20))   # stream 1 used up the connection window
    c.req(3); err = expect_status(c, 3)
    return err


@test("6.5", "SETTINGS ACK with payload -> FRAME_SIZE_ERROR")
def _():
    c = Conn(); c.send(SETTINGS, ACK, 0, settings((4, 1))); return expect_goaway(c, "FRAME_SIZE_ERROR")


@test("6.5", "SETTINGS on a stream -> PROTOCOL_ERROR")
def _():
    c = Conn(); c.send(SETTINGS, 0, 1, b""); return expect_goaway(c, "PROTOCOL_ERROR")


@test("6.5", "SETTINGS length not a multiple of 6 -> FRAME_SIZE_ERROR")
def _():
    c = Conn(); c.send(SETTINGS, 0, 0, b"\0\x03\0"); return expect_goaway(c, "FRAME_SIZE_ERROR")


@test("6.5.2", "SETTINGS_ENABLE_PUSH = 2 -> PROTOCOL_ERROR")
def _():
    c = Conn(); c.send(SETTINGS, 0, 0, settings((2, 2))); return expect_goaway(c, "PROTOCOL_ERROR")


@test("6.5.2", "SETTINGS_INITIAL_WINDOW_SIZE = 2^31 -> FLOW_CONTROL_ERROR")
def _():
    c = Conn(); c.send(SETTINGS, 0, 0, settings((4, 1 << 31))); return expect_goaway(c, "FLOW_CONTROL_ERROR")


@test("6.5.2", "SETTINGS_MAX_FRAME_SIZE = 16383 -> PROTOCOL_ERROR")
def _():
    c = Conn(); c.send(SETTINGS, 0, 0, settings((5, 16383))); return expect_goaway(c, "PROTOCOL_ERROR")


@test("6.5.2", "SETTINGS_MAX_FRAME_SIZE = 2^24 -> PROTOCOL_ERROR")
def _():
    c = Conn(); c.send(SETTINGS, 0, 0, settings((5, 1 << 24))); return expect_goaway(c, "PROTOCOL_ERROR")


@test("6.5.2", "unknown setting is ignored and the frame is ACKed")
def _():
    c = Conn(); c.send(SETTINGS, 0, 0, settings((0xFF, 7)))
    while True:
        f = c.read()
        if f[0] == SETTINGS and f[1] & ACK and not f[3]:
            return None


@test("6.5.3", "every SETTINGS frame is ACKed, in order")
def _():
    c = Conn()
    for _ in range(3):
        c.send(SETTINGS, 0, 0, settings((4, 70000)))
    acks = 0
    while acks < 3:
        f = c.read()
        if f[0] == SETTINGS and f[1] & ACK:
            acks += 1
    return None


@test("6.5.2", "peer MAX_FRAME_SIZE raises the server's DATA frame size")
def _():
    c = Conn([(5, 65536), (4, 1 << 20)])
    c.send(WU, 0, 0, struct.pack(">I", 1 << 20))
    c.req(1, "/bytes/300000")
    st, hs, body, tr, frames = c.response(1)
    biggest = max(n for t, fl, n in frames if t == DATA)
    return None if biggest > 16384 and len(body) == 300000 else f"largest DATA frame {biggest}"


@test("6.7", "PING is answered with an ACK carrying the same payload")
def _():
    c = Conn(); c.send(PING, 0, 0, b"\x01\x02\x03\x04\x05\x06\x07\x08"); f = c.read_type(PING)
    return None if f[0] == PING and f[1] & ACK and f[3] == b"\x01\x02\x03\x04\x05\x06\x07\x08" else f"got {f}"


@test("6.7", "PING ACK from the client is not answered")
def _():
    c = Conn(); c.send(PING, ACK, 0, b"unsolici")
    c.send(PING, 0, 0, b"realping"); f = c.read_type(PING)
    return None if f[3] == b"realping" else f"answered the ACK: {f}"


@test("6.7", "PING on a stream -> PROTOCOL_ERROR")
def _():
    c = Conn(); c.send(PING, 0, 1, b"12345678"); return expect_goaway(c, "PROTOCOL_ERROR")


@test("6.7", "PING with length 6 -> FRAME_SIZE_ERROR")
def _():
    c = Conn(); c.send(PING, 0, 0, b"123456"); return expect_goaway(c, "FRAME_SIZE_ERROR")


@test("6.8", "GOAWAY on a stream -> PROTOCOL_ERROR")
def _():
    c = Conn(); c.send(GOAWAY, 0, 1, b"\0\0\0\0\0\0\0\0"); return expect_goaway(c, "PROTOCOL_ERROR")


@test("6.8", "client GOAWAY: in-flight streams complete, then the server closes")
def _():
    c = Conn(); c.req(1, "/sleep/300"); c.send(GOAWAY, 0, 0, b"\0\0\0\x01\0\0\0\0")
    err = expect_status(c, 1)
    if err:
        return err
    return None if c.eof() else "connection left open"


@test("6.9", "WINDOW_UPDATE increment 0 on the connection -> PROTOCOL_ERROR")
def _():
    c = Conn(); c.send(WU, 0, 0, b"\0\0\0\0"); return expect_goaway(c, "PROTOCOL_ERROR")


@test("6.9", "WINDOW_UPDATE increment 0 on a stream -> PROTOCOL_ERROR (stream)")
def _():
    c = Conn(); c.req(1, "/sleep/500"); c.send(WU, 0, 1, b"\0\0\0\0"); return expect_rst(c, 1, "PROTOCOL_ERROR")


@test("6.9", "WINDOW_UPDATE with length 3 -> FRAME_SIZE_ERROR")
def _():
    c = Conn(); c.send(WU, 0, 0, b"\0\0\x01"); return expect_goaway(c, "FRAME_SIZE_ERROR")


@test("6.9.1", "connection window above 2^31-1 -> FLOW_CONTROL_ERROR")
def _():
    c = Conn(); c.send(WU, 0, 0, struct.pack(">I", 0x7FFFFFFF)); return expect_goaway(c, "FLOW_CONTROL_ERROR")


@test("6.9.1", "stream window above 2^31-1 -> FLOW_CONTROL_ERROR (stream)")
def _():
    c = Conn(); c.req(1, "/sleep/500"); c.send(WU, 0, 1, struct.pack(">I", 0x7FFFFFFF))
    return expect_rst(c, 1, "FLOW_CONTROL_ERROR")


@test("6.9.1", "stream window of 1 byte: server sends 1-byte DATA frames, one per WINDOW_UPDATE")
def _():
    c = Conn([(4, 1)]); c.req(1, "/bytes/10")
    got = []
    while len(got) < 10:
        t, fl, s, p = c.read()
        if t == DATA:
            got.append(len(p))
            try:
                c.s.settimeout(0.15); extra = c.read(0.15)
                return f"sent {NAMES[extra[0]]} beyond the window"
            except socket.timeout:
                pass
            c.send(WU, 0, 1, b"\0\0\0\x01")
    return None if got == [1] * 10 else f"frames {got}"


@test("6.9.1", "connection window: stops at 65,535 bytes until the connection WINDOW_UPDATE")
def _():
    c = Conn([(4, 1 << 20)]); c.req(1, "/bytes/100000")
    got = 0
    try:
        while True:
            t, fl, s, p = c.read(0.5)
            if t == DATA:
                got += len(p)
    except socket.timeout:
        pass
    if got != 65535:
        return f"sent {got} bytes before the WINDOW_UPDATE"
    c.send(WU, 0, 0, struct.pack(">I", 100000))
    while got < 100000:
        t, fl, s, p = c.read()
        if t == DATA:
            got += len(p)
    return None


@test("6.9.2", "INITIAL_WINDOW_SIZE = 0, then raised: data starts flowing")
def _():
    c = Conn([(4, 0)]); c.req(1, "/bytes/100")
    try:
        while True:
            t, fl, s, p = c.read(0.4)
            if t == DATA and p:
                return "sent DATA into a zero window"
    except socket.timeout:
        pass
    c.send(SETTINGS, 0, 0, settings((4, 100)))
    st, hs, body, *_ = c.response(1, auto_wu=False)
    return None if len(body) == 100 else f"{len(body)} bytes"


@test("6.9.2", "INITIAL_WINDOW_SIZE shrink makes windows negative and blocks sending")
def _():
    c = Conn([(4, 1000)]); c.req(1, "/bytes/3000")
    got = 0
    while got < 1000:
        t, fl, s, p = c.read()
        if t == DATA:
            got += len(p)
    c.send(SETTINGS, 0, 0, settings((4, 500)))          # window now -500
    c.send(WU, 0, 1, struct.pack(">I", 400))             # -100: still nothing may be sent
    try:
        while True:
            t, fl, s, p = c.read(0.4)
            if t == DATA and p:
                return "sent DATA with a negative window"
    except socket.timeout:
        pass
    c.send(WU, 0, 1, struct.pack(">I", 2100))            # 2000
    while got < 3000:
        t, fl, s, p = c.read()
        if t == DATA:
            got += len(p)
    return None


@test("6.9.2", "INITIAL_WINDOW_SIZE change overflowing a stream window -> FLOW_CONTROL_ERROR")
def _():
    c = Conn(); c.req(1, "/sleep/800")
    c.send(WU, 0, 1, struct.pack(">I", 0x7FFFFFFF - 65535))
    c.send(SETTINGS, 0, 0, settings((4, 65536)))
    return expect_goaway(c, "FLOW_CONTROL_ERROR")


@test("6.10", "header block split over HEADERS + 2 CONTINUATION frames -> 200")
def _():
    c = Conn(); b = c.block(H() + [("x-pad", "z" * 50)])
    c.send(HEADERS, ES, 1, b[:5]); c.send(CONT, 0, 1, b[5:20]); c.send(CONT, EH, 1, b[20:])
    return expect_status(c, 1)


@test("6.10", "CONTINUATION after END_HEADERS -> PROTOCOL_ERROR")
def _():
    c = Conn(); c.req(1, "/sleep/300"); c.send(CONT, EH, 1, c.block([("x", "y")]))
    return expect_goaway(c, "PROTOCOL_ERROR")


@test("6.10", "CONTINUATION on a different stream -> PROTOCOL_ERROR")
def _():
    c = Conn(); b = c.block(H()); c.send(HEADERS, ES, 1, b[:3]); c.send(CONT, EH, 3, b[3:])
    return expect_goaway(c, "PROTOCOL_ERROR")


@test("6.10", "CONTINUATION on stream 0 -> PROTOCOL_ERROR")
def _():
    c = Conn(); c.send(CONT, EH, 0, b""); return expect_goaway(c, "PROTOCOL_ERROR")


@test("6.10", "CONTINUATION after DATA -> PROTOCOL_ERROR")
def _():
    c = Conn(); c.req(1, "/echo", "POST", es=False); c.send(DATA, 0, 1, b"x"); c.send(CONT, EH, 1, b"\x82")
    return expect_goaway(c, "PROTOCOL_ERROR")


@test("6.10", "endless CONTINUATION flood -> ENHANCE_YOUR_CALM")
def _():
    c = Conn(); b = c.block(H()); c.send(HEADERS, ES, 1, b)
    try:
        for _ in range(40):
            c.send(CONT, 0, 1, b"\x40\x01a\x01b" * 2000)
    except OSError:
        pass
    return expect_goaway(c, "ENHANCE_YOUR_CALM")

# ------------------------------------------------------------- §8 HTTP semantics

def malformed(desc, hs, section="8.2"):
    @test(section, desc + " -> PROTOCOL_ERROR (stream)")
    def _():
        c = Conn(); c.send(HEADERS, EH | ES, 1, c.block(hs)); return expect_rst(c, 1, "PROTOCOL_ERROR")


malformed("uppercase field name", H() + [("X-Upper", "1")])
malformed("empty field name", H() + [("", "1")])
malformed("field value containing CR LF", H() + [("x-a", "a\r\nb")])
malformed("field value containing NUL", H() + [("x-a", "a\0b")])
malformed("field value with leading whitespace", H() + [("x-a", " a")])
malformed("pseudo-header after a regular field", [(":method", "GET"), (":scheme", "http"), ("x-a", "1"), (":path", "/")], "8.3")
malformed("unknown pseudo-header", H() + [(":foo", "bar")], "8.3")
malformed("response pseudo-header in a request", H() + [(":status", "200")], "8.3")
malformed("duplicate :path", [(":method", "GET"), (":scheme", "http"), (":path", "/"), (":path", "/")], "8.3.1")
malformed("missing :method", [(":scheme", "http"), (":path", "/")], "8.3.1")
malformed("missing :scheme", [(":method", "GET"), (":path", "/")], "8.3.1")
malformed("missing :path", [(":method", "GET"), (":scheme", "http")], "8.3.1")
malformed("empty :path", [(":method", "GET"), (":scheme", "http"), (":path", "")], "8.3.1")
malformed("relative :path", [(":method", "GET"), (":scheme", "http"), (":path", "hello")], "8.3.1")
malformed("connection-specific field (connection)", H() + [("connection", "keep-alive")], "8.2.2")
malformed("connection-specific field (transfer-encoding)", H() + [("transfer-encoding", "chunked")], "8.2.2")
malformed("TE other than trailers", H() + [("te", "gzip")], "8.2.2")
malformed("non-numeric content-length", H() + [("content-length", "ten")], "8.1.1")
malformed("CONNECT with :scheme and :path", [(":method", "CONNECT"), (":authority", "a:443"), (":scheme", "http"), (":path", "/")], "8.5")
malformed("content-length > 0 on a request with END_STREAM", H("/echo", "POST") + [("content-length", "5")], "8.1.1")


@test("8.2.2", "TE: trailers is allowed")
def _():
    c = Conn(); c.req(1, extra=[("te", "trailers")]); return expect_status(c, 1)


@test("8.1.1", "content-length smaller than the DATA received -> PROTOCOL_ERROR (stream)")
def _():
    c = Conn(); c.req(1, "/sha256", "POST", extra=[("content-length", "2")], es=False)
    c.send(DATA, ES, 1, b"hello"); return expect_rst(c, 1, "PROTOCOL_ERROR")


@test("8.1.1", "content-length larger than the DATA received -> PROTOCOL_ERROR (stream)")
def _():
    c = Conn(); c.req(1, "/sha256", "POST", extra=[("content-length", "10")], es=False)
    c.send(DATA, ES, 1, b"hello"); return expect_rst(c, 1, "PROTOCOL_ERROR")


@test("8.1", "request trailers (HEADERS with END_STREAM after DATA) are accepted")
def _():
    c = Conn(); c.req(1, "/sha256", "POST", es=False); c.send(DATA, 0, 1, b"abc")
    c.send(HEADERS, EH | ES, 1, c.block([("x-checksum", "1")]))
    st, hs, body, *_ = c.response(1)
    return None if body.decode().startswith(hashlib.sha256(b"abc").hexdigest()) else f"body {body!r}"


@test("8.1", "trailers without END_STREAM -> PROTOCOL_ERROR (stream)")
def _():
    c = Conn(); c.req(1, "/sha256", "POST", es=False); c.send(DATA, 0, 1, b"abc")
    c.send(HEADERS, EH, 1, c.block([("x-checksum", "1")])); return expect_rst(c, 1, "PROTOCOL_ERROR")


@test("8.1", "pseudo-header in trailers -> PROTOCOL_ERROR (stream)")
def _():
    c = Conn(); c.req(1, "/sha256", "POST", es=False); c.send(DATA, 0, 1, b"abc")
    c.send(HEADERS, EH | ES, 1, c.block([(":path", "/")])); return expect_rst(c, 1, "PROTOCOL_ERROR")


@test("8.2.3", "multiple cookie fields are joined with '; '")
def _():
    c = Conn(); c.req(1, "/headers", extra=[("cookie", "a=1"), ("cookie", "b=2")])
    st, hs, body, *_ = c.response(1)
    return None if b'["cookie","a=1; b=2"]' in body else f"body {body[:200]!r}"


@test("8.5", "well-formed CONNECT reaches the application")
def _():
    c = Conn(); c.send(HEADERS, EH | ES, 1, c.block([(":method", "CONNECT"), (":authority", "example.com:443")]))
    return expect_status(c, 1, 404)


@test("8.1", "response trailers are sent as a final HEADERS frame")
def _():
    c = Conn(); c.req(1, "/trailers"); st, hs, body, tr, _ = c.response(1)
    want = hashlib.sha256(body).hexdigest()
    return None if tr == [("x-sha256", want)] else f"trailers {tr}"

# ----------------------------------------------------------------- RFC 7541

def bad_block(desc, blk, section="7541"):
    @test(section, desc + " -> COMPRESSION_ERROR")
    def _():
        c = Conn(); c.send(HEADERS, EH | ES, 1, blk); return expect_goaway(c, "COMPRESSION_ERROR")


bad_block("table size update above SETTINGS_HEADER_TABLE_SIZE", b"\x3f\xe2\x1f" + b"\x82\x86\x84", "7541 §6.3")
bad_block("table size update after a header field", b"\x82\x20\x86\x84", "7541 §4.2")
bad_block("indexed field with index 0", b"\x80", "7541 §6.1")
bad_block("index beyond the dynamic table", b"\x82\x86\x84\xbe", "7541 §2.3.3")
bad_block("integer overflow", b"\x82\xff\xff\xff\xff\xff\xff\x7f", "7541 §5.1")
bad_block("Huffman string containing EOS", b"\x82\x86\x84\x40\x84\xff\xff\xff\xff\x81\x00", "7541 §5.2")
bad_block("Huffman padding longer than 7 bits", b"\x82\x86\x84\x40\x82\x1f\xff\x81\x00", "7541 §5.2")
bad_block("Huffman padding not all ones", b"\x82\x86\x84\x40\x81\x18\x81\x00", "7541 §5.2")
bad_block("string length beyond the block", b"\x82\x86\x84\x40\x0aabc", "7541 §5.2")


@test("7541 §6.3", "valid table size update to 0, then indexing still works")
def _():
    c = Conn()
    c.enc.header_table_size = 0
    c.req(1); err = expect_status(c, 1)
    if err:
        return err
    c.enc.header_table_size = 4096
    c.req(3, extra=[("x-a", "1")]); c.req(5, extra=[("x-a", "1")])
    return expect_status(c, 3) or expect_status(c, 5)


@test("7541 §4.2", "client SETTINGS_HEADER_TABLE_SIZE = 0: server signals a size update and never indexes")
def _():
    c = Conn([(1, 0)])
    c.dec.max_allowed_table_size = 0
    c.dec.header_table_size = 0
    for sid in (1, 3, 5):
        c.req(sid, "/bigheader/100")
        st, hs, *_ = c.response(sid)
        if st != 200:
            return f"status {st}"
    return None


@test("server", "response headers larger than the frame size use CONTINUATION")
def _():
    c = Conn(); c.req(1, "/bigheader/40000")
    st, hs, body, tr, frames = c.response(1)
    big = dict(hs).get("x-big", "")
    return None if len(big) == 40000 and body == b"ok\n" else f"x-big {len(big)} bytes"


@test("server", "two large downloads are interleaved, not sent one after the other")
def _():
    c = Conn([(4, 1 << 24)]); c.send(WU, 0, 0, struct.pack(">I", 1 << 26))
    c.req(1, "/bytes/4000000"); c.req(3, "/bytes/4000000")
    order, done = [], set()
    while len(done) < 2:
        t, fl, s, p = c.read()
        if t == DATA:
            order.append(s)
            if fl & ES:
                done.add(s)
    first_done = min(order.index(1) if False else max(i for i, s in enumerate(order) if s == 1),
                     max(i for i, s in enumerate(order) if s == 3))
    other = 3 if order[first_done] == 1 else 1
    interleaved = sum(1 for s in order[:first_done] if s == other)
    return None if interleaved > len(order) // 4 else f"only {interleaved} of {len(order)} frames interleaved"


@test("server", "100 concurrent 300 ms requests on one connection finish in < 1 s")
def _():
    c = Conn(); t0 = time.time()
    for i in range(100):
        c.req(1 + 2 * i, "/sleep/300")
    done = 0
    while done < 100:
        t, fl, s, p = c.read()
        if t == DATA and fl & ES:
            done += 1
    dt = time.time() - t0
    return None if dt < 1.0 else f"took {dt:.2f} s"


@test("server", "a crashing handler gives 500 on its stream only")
def _():
    c = Conn(); c.req(1, "/sleep/200"); c.req(3, "/crash")
    return expect_status(c, 3, 500) or expect_status(c, 1, 200)


@test("server", "streaming echo answers before the upload has finished")
def _():
    c = Conn(); c.req(1, "/echo", "POST", es=False)
    c.send(DATA, 0, 1, b"first chunk")
    while True:
        t, fl, s, p = c.read()
        if t == DATA and s == 1:
            if p != b"first chunk":
                return f"echoed {p!r}"
            break
    c.send(DATA, ES, 1, b"second")
    st, hs, body, *_ = c.response(1)
    return None if body == b"second" else f"tail {body!r}"


@test("3.2", "HTTP/1.1 Upgrade: h2c -> 101, then the response arrives on stream 1")
def _():
    c = Conn(handshake=False)
    s = base64.urlsafe_b64encode(settings((4, 65535))).rstrip(b"=")
    c.raw(b"GET /hello HTTP/1.1\r\nHost: localhost\r\nConnection: Upgrade, HTTP2-Settings\r\n"
          b"Upgrade: h2c\r\nHTTP2-Settings: " + s + b"\r\n\r\n")
    while b"\r\n\r\n" not in c.buf:
        c.buf += c.s.recv(4096)
    head, c.buf = c.buf.split(b"\r\n\r\n", 1)
    if not head.startswith(b"HTTP/1.1 101"):
        return f"got {head[:40]!r}"
    c.raw(PREFACE + frame(SETTINGS, 0, 0))
    st, hs, body, *_ = c.response(1)
    return None if st == 200 and b"http2, stream 1" in body else f"{st} {body!r}"


@test("http/1.1", "plain HTTP/1.1 keep-alive with two requests on one socket")
def _():
    c = Conn(handshake=False)
    c.raw(b"GET /hello HTTP/1.1\r\nHost: x\r\n\r\nGET /hello HTTP/1.1\r\nHost: x\r\n\r\n")
    data = b""
    end = time.time() + 3
    while data.count(b"Hello from Ember") < 2 and time.time() < end:
        data += c.s.recv(4096)
    return None if data.count(b"HTTP/1.1 200") == 2 else f"got {data[:200]!r}"


def main():
    passed, failed = 0, []
    for section, desc, fn in TESTS:
        try:
            err = fn()
        except Exception as e:   # noqa
            err = f"exception {type(e).__name__}: {e}"
        mark = "ok " if err is None else "FAIL"
        print(f"  [{mark}] {section:<10} {desc}" + ("" if err is None else f"\n         -> {err}"))
        if err is None:
            passed += 1
        else:
            failed.append(desc)
    print(f"\n{passed}/{len(TESTS)} conformance checks passed")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
