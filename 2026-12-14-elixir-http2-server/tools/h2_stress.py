#!/usr/bin/env python3
"""Stress test with an independent HTTP/2 implementation (python-h2).

Each connection picks random client settings (initial window from 1 byte to
4 MiB, max frame size 16 KiB-1 MiB, header table size 0-4096) and runs many
concurrent streams that mix downloads (/bytes/N), uploads (/sha256) and
bidirectional echo (/echo). Uploads obey the server's flow-control windows,
downloads are credited back in random-sized, randomly delayed slices. Every
byte of every body is verified.

usage: python3 tools/h2_stress.py [port] [connections] [streams-per-conn] [seed]
"""
import hashlib, random, select, socket, sys, time
import h2.config, h2.connection, h2.events, h2.settings

PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 8080
CONNS = int(sys.argv[2]) if len(sys.argv) > 2 else 20
STREAMS = int(sys.argv[3]) if len(sys.argv) > 3 else 40
SEED = int(sys.argv[4]) if len(sys.argv) > 4 else 1
PATTERN = bytes(range(251))


def pattern(n):
    return (PATTERN * (n // 251 + 1))[:n]


def run_conn(rng):
    window = rng.choice([1, 7, 100, 1000, 16384, 65535, 65535, 262144, 4 << 20])
    max_frame = rng.choice([16384, 16384, 32768, 1 << 20])
    table = rng.choice([0, 100, 4096, 4096])
    cfg = h2.config.H2Configuration(client_side=True, header_encoding=None)
    conn = h2.connection.H2Connection(cfg)
    conn.local_settings = h2.settings.Settings(client=True, initial_values={
        h2.settings.SettingCodes.INITIAL_WINDOW_SIZE: window,
        h2.settings.SettingCodes.MAX_FRAME_SIZE: max_frame,
        h2.settings.SettingCodes.HEADER_TABLE_SIZE: table,
        h2.settings.SettingCodes.ENABLE_PUSH: 0,
    })
    # initial_values count as already acknowledged, so mirror them into the
    # receive-side limits that h2 would otherwise only update on SETTINGS ACK
    conn.max_inbound_frame_size = max_frame
    conn.incoming_buffer.max_frame_size = max_frame
    conn.decoder.max_allowed_table_size = table
    sock = socket.create_connection(("127.0.0.1", PORT))
    sock.setblocking(False)
    conn.initiate_connection()
    if window > 65535:
        conn.increment_flow_control_window(16 << 20)

    streams = {}
    todo = []
    for i in range(STREAMS):
        kind = rng.choice(["bytes", "bytes", "sha256", "echo", "hello"])
        size = rng.choice([0, 1, 100, 5000, 70000, 300000, rng.randrange(1, 2_000_000)])
        if window < 1000:
            size = min(size, 3000)
        todo.append((kind, size))

    pending_credit = []  # (time, stream_id, n)
    started = 0
    ok = 0
    t_end = time.time() + 120

    def start(kind, size):
        sid = conn.get_next_available_stream_id()
        if kind == "bytes":
            path, method, body = f"/bytes/{size}", "GET", b""
        elif kind == "hello":
            path, method, body = "/hello", "GET", b""
        else:
            path, method = f"/{kind}", "POST"
            body = rng.randbytes(size)
        hs = [(":method", method), (":scheme", "http"), (":path", path), (":authority", "localhost"),
              ("user-agent", "h2-stress"), ("x-stream-kind", kind)]
        if method == "POST":
            hs.append(("content-length", str(size)))
        conn.send_headers(sid, hs, end_stream=(method == "GET" or size == 0))
        streams[sid] = {"kind": kind, "size": size, "body": body, "sent": 0 if method == "POST" and size else None,
                        "got": bytearray(), "status": None, "done": False}

    in_flight = lambda: sum(1 for s in streams.values() if not s["done"])
    while (todo or in_flight()) and time.time() < t_end:
        while todo and in_flight() < rng.choice([1, 8, 32, 100]):
            start(*todo.pop())
        # upload what the windows allow
        for sid, s in streams.items():
            if s["sent"] is not None and s["sent"] < s["size"] and not s["done"]:
                try:
                    room = min(conn.local_flow_control_window(sid), conn.max_outbound_frame_size)
                except Exception:
                    continue
                if room > 0:
                    chunk = s["body"][s["sent"]:s["sent"] + min(room, rng.choice([1, 1000, 16384, 1 << 20]))]
                    s["sent"] += len(chunk)
                    conn.send_data(sid, chunk, end_stream=s["sent"] == s["size"])
        now = time.time()
        due = [c for c in pending_credit if c[0] <= now]
        pending_credit = [c for c in pending_credit if c[0] > now]
        for _, sid, n in due:
            try:
                conn.acknowledge_received_data(n, sid)
            except Exception:
                pass
        out = conn.data_to_send()
        while out:
            try:
                k = sock.send(out)
                out = out[k:]
            except BlockingIOError:
                select.select([], [sock], [], 0.05)
        r, _, _ = select.select([sock], [], [], 0.01)
        if not r:
            continue
        data = sock.recv(1 << 20)
        if not data:
            raise RuntimeError("server closed the connection")
        for ev in conn.receive_data(data):
            if isinstance(ev, h2.events.ResponseReceived):
                streams[ev.stream_id]["status"] = int(dict(ev.headers)[b":status"])
            elif isinstance(ev, h2.events.DataReceived):
                streams[ev.stream_id]["got"] += ev.data
                if ev.flow_controlled_length:
                    delay = rng.choice([0, 0, 0.001, 0.01])
                    pending_credit.append((time.time() + delay, ev.stream_id, ev.flow_controlled_length))
            elif isinstance(ev, h2.events.StreamEnded):
                s = streams[ev.stream_id]
                s["done"] = True
                s["ok"] = check(s)
                ok += s["ok"]
            elif isinstance(ev, h2.events.StreamReset):
                raise RuntimeError(f"stream {ev.stream_id} reset: {ev.error_code!r}")
            elif isinstance(ev, h2.events.ConnectionTerminated):
                raise RuntimeError(f"GOAWAY {ev.error_code!r} {ev.additional_data!r}")
    sock.close()
    bad = [(sid, s["kind"], s["size"]) for sid, s in streams.items() if not s.get("ok")]
    return ok, len(streams), bad, (window, max_frame, table)


def check(s):
    if s["status"] != 200:
        return False
    got = bytes(s["got"])
    if s["kind"] == "bytes":
        return got == pattern(s["size"])
    if s["kind"] == "echo":
        return got == s["body"]
    if s["kind"] == "sha256":
        return got == f"{hashlib.sha256(s['body']).hexdigest()}  {s['size']}\n".encode()
    return got.startswith(b"Hello from Ember")


def main():
    rng = random.Random(SEED)
    total = good = 0
    nbytes = 0
    t0 = time.time()
    for i in range(CONNS):
        tc = time.time()
        ok, n, bad, cfg = run_conn(rng)
        if "-v" in sys.argv:
            print(f"  conn {i}: window={cfg[0]} frame={cfg[1]} table={cfg[2]}: {ok}/{n} in {time.time() - tc:.1f} s")
        total += n
        good += ok
        if bad:
            print(f"conn {i} settings(window,frame,table)={cfg}: {len(bad)} bad streams, e.g. {bad[:3]}")
    print(f"{good}/{total} streams verified over {CONNS} connections in {time.time() - t0:.1f} s")
    sys.exit(0 if good == total else 1)


if __name__ == "__main__":
    main()
