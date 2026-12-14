#!/usr/bin/env python3
"""Rough request-rate benchmark: P client processes, each with one HTTP/2
connection keeping D requests in flight (raw frames, no client-side HPACK
decoding), counting completed responses.

usage: python3 tools/bench.py [port] [processes] [requests-per-process] [depth] [path]
"""
import multiprocessing as mp, socket, struct, sys, time
from hpack import Encoder

PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 8080
PROCS = int(sys.argv[2]) if len(sys.argv) > 2 else 2
N = int(sys.argv[3]) if len(sys.argv) > 3 else 20000
DEPTH = int(sys.argv[4]) if len(sys.argv) > 4 else 100
PATH = sys.argv[5] if len(sys.argv) > 5 else "/hello"


def frame(t, fl, sid, p=b""):
    return struct.pack(">I", len(p))[1:] + bytes([t, fl]) + struct.pack(">I", sid) + p


def worker(q):
    s = socket.create_connection(("127.0.0.1", PORT))
    s.sendall(b"PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n" + frame(4, 0, 0, struct.pack(">HI", 4, 1 << 30)) +
              frame(8, 0, 0, struct.pack(">I", (1 << 31) - 1 - 65535)))
    enc = Encoder()
    hs = [(":method", "GET"), (":scheme", "http"), (":path", PATH), (":authority", "localhost")]
    enc.encode(hs)                    # warm the dynamic table
    first = Encoder().encode(hs)
    block = enc.encode(hs)            # all-indexed form for later requests
    sid, sent, done, buf = 1, 0, 0, b""
    out = []
    t0 = time.time()
    while done < N:
        while sent < N and sent - done < DEPTH:
            out.append(frame(1, 0x5, sid, first if sent == 0 else block))
            sid += 2
            sent += 1
        if out:
            s.sendall(b"".join(out)); out = []
        buf += s.recv(1 << 20)
        while len(buf) >= 9:
            n = int.from_bytes(buf[:3], "big")
            if len(buf) < 9 + n:
                break
            t, fl = buf[3], buf[4]
            if t == 0 and fl & 1:
                done += 1
            if t == 4 and not fl & 1:
                s.sendall(frame(4, 1, 0))
            buf = buf[9 + n:]
    q.put((N, time.time() - t0))


if __name__ == "__main__":
    q = mp.Queue()
    ps = [mp.Process(target=worker, args=(q,)) for _ in range(PROCS)]
    t0 = time.time()
    [p.start() for p in ps]
    res = [q.get() for _ in ps]
    [p.join() for p in ps]
    dt = time.time() - t0
    total = sum(r[0] for r in res)
    print(f"{total} requests to {PATH} over {PROCS} connection(s), {DEPTH} in flight each: "
          f"{total / dt:,.0f} req/s")
