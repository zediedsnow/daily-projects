# Ember — an HTTP/2 server from scratch in Elixir

Ember is an HTTP/2 server written in plain Elixir on top of `:gen_tcp`, with
**no dependencies**. Everything above the TCP socket is implemented here:

- **HPACK** (RFC 7541): prefix integers, the static table, the size-bounded
  dynamic table with eviction, table size updates, never-indexed literals, and
  the Huffman code. Only the 257 code *lengths* are stored; the canonical code
  is rebuilt at compile time and decoded with per-length limits instead of a
  bit-by-bit tree walk.
- **The HTTP/2 framing layer and state machine** (RFC 9113): all ten frame
  types, padding, CONTINUATION sequences, the stream states of §5.1, the
  difference between stream errors (RST_STREAM) and connection errors
  (GOAWAY + close), SETTINGS negotiation and ACKs, PING, graceful GOAWAY.
- **Two-level flow control**: connection and stream windows in both
  directions, including SETTINGS_INITIAL_WINDOW_SIZE changes that push live
  windows negative. Outgoing DATA is queued per stream and drained
  round-robin, so one big download can't starve the other streams.
- **Request validation** (§8.2/§8.3): pseudo-header rules, lowercase names,
  forbidden connection-specific fields, `te`, content-length vs DATA
  accounting, trailers, cookie-crumb joining, CONNECT.
- **One process per request.** Handlers are ordinary Elixir code that receive
  the body as messages while it streams in and send the response with
  backpressure (`send_data` blocks once 1 MiB is queued for the stream). A
  slow handler never blocks other streams, and a crashing one turns into a
  500, or an RST_STREAM if it already sent headers, on its own stream only.
- **HTTP/1.1 on the same port**, with keep-alive and chunked streaming
  responses, plus the `Upgrade: h2c` handshake, so `curl --http2`,
  `curl --http2-prior-knowledge` and `curl --http1.1` all work against the
  same listener.

## Why it's interesting

HTTP/2 is easy to get *mostly* working and hard to get right. The spec is
mostly about the edge cases: which error code to send, whether an error kills
one stream or the whole connection, what to do with frames that arrive after
you reset a stream, how a SETTINGS change resizes windows that are in use,
why a header block must be decoded even when you are about to refuse the
stream (otherwise the shared HPACK state diverges). Elixir fits the problem
well. The connection is one sequential process that owns every piece of
protocol state, and each request is a separate lightweight process, so the
concurrency comes from the BEAM rather than from callbacks.

## Verification

All numbers below were measured on the 2-core cloud VM this was built on.

| Check | Result |
|---|---|
| RFC 7541 Appendix C vectors (C.1 integers, C.3, C.4 and C.5 incl. eviction) | exact bytes, ExUnit |
| HPACK differential vs **python-hpack**: random header lists over long-lived compression contexts, encoded by both with Huffman always on | **byte-identical** (see below) |
| Ember's default encoder (shortest literal, never-indexed sensitive fields) decoded by python-hpack | all headers and never-indexed flags round-trip |
| python-hpack encoder → Ember decoder | all round-trip |
| 50,000 mutated header blocks fed to both decoders | **0 disagreements** on accept/reject, identical headers whenever both accept |
| `tools/conformance.py`: 120 raw-frame checks in the style of h2spec (§3–§8 of RFC 9113 plus RFC 7541) | **120/120** |
| `tools/h2_stress.py`: python-h2 client with random settings (window 1 B–4 MiB, frame 16 KiB–1 MiB, header table 0–4096), 40 streams per connection mixing downloads, uploads and echo, every byte verified | **1,600/1,600** streams over 40 connections |
| curl (nghttp2): 10 MB download over prior knowledge, h2c upgrade and HTTP/1.1 | byte-identical, ~380 MB/s over h2 |
| 100 × `/sleep/500` multiplexed on one connection | all done in 0.52 s |
| `tools/bench.py`: small responses, 2 connections × 100 streams in flight | ~29,600 req/s (client and server share the 2 cores) |

The HPACK differential run (`python3 tools/hpack_diff.py 2 2000`):

```
seed 2: 75159 blocks over 6000 connections
  byte-identical to python-hpack (huffman=always): 24596/24596
  ember default encoder -> python-hpack decode (incl. never-indexed flags): 25428/25428
  python-hpack encoder -> ember decode:            25135/25135
  mutated blocks: 21147 both accept (same headers), 28853 both reject, 0 disagree
```

The one place the two encoders legitimately differ: when the table size
changes several times between two header blocks, python-hpack emits every
intermediate size update, while Ember emits the minimum RFC 7541 §4.2 asks
for (the smallest size, then the final one). The byte-identity test therefore
only resizes between blocks.

The conformance suite (excerpt; the full run prints all 120 lines):

```
  [ok ] 3.4        invalid connection preface -> GOAWAY PROTOCOL_ERROR
  [ok ] 4.3        other frame inside a header block -> PROTOCOL_ERROR
  [ok ] 5.1        half-closed (remote): DATA -> STREAM_CLOSED
  [ok ] 5.1        closed (client RST_STREAM): HEADERS -> STREAM_CLOSED
  [ok ] 5.1        closed (both END_STREAM): DATA -> STREAM_CLOSED
  [ok ] 5.1.2      exceeding SETTINGS_MAX_CONCURRENT_STREAMS -> REFUSED_STREAM
  [ok ] 6.9.1      stream window of 1 byte: server sends 1-byte DATA frames, one per WINDOW_UPDATE
  [ok ] 6.9.1      connection window: stops at 65,535 bytes until the connection WINDOW_UPDATE
  [ok ] 6.9.2      INITIAL_WINDOW_SIZE shrink makes windows negative and blocks sending
  [ok ] 6.9.2      INITIAL_WINDOW_SIZE change overflowing a stream window -> FLOW_CONTROL_ERROR
  [ok ] 6.10       endless CONTINUATION flood -> ENHANCE_YOUR_CALM
  [ok ] 8.3        pseudo-header after a regular field -> PROTOCOL_ERROR (stream)
  [ok ] 8.1.1      content-length larger than the DATA received -> PROTOCOL_ERROR (stream)
  [ok ] 7541 §5.2  Huffman string containing EOS -> COMPRESSION_ERROR
  [ok ] 7541 §4.2  client SETTINGS_HEADER_TABLE_SIZE = 0: server signals a size update and never indexes
  [ok ] server     two large downloads are interleaved, not sent one after the other
  [ok ] server     a crashing handler gives 500 on its stream only
  [ok ] 3.2        HTTP/1.1 Upgrade: h2c -> 101, then the response arrives on stream 1

120/120 conformance checks passed
```

A check passes only if the server sends the exact error code. A connection
error must be a GOAWAY followed by the server closing the socket. A stream
error must be an RST_STREAM on that stream, after which the connection must
still answer a PING.

## Build and run

Requires Elixir ≥ 1.14 (OTP 24+). No Hex packages.

```sh
mix compile
mix test                       # HPACK / Huffman unit tests incl. RFC 7541 Appendix C
mix ember.serve --port 8080    # demo server
```

Try it:

```sh
curl --http2-prior-knowledge http://localhost:8080/hello
curl --http2 http://localhost:8080/headers            # HTTP/1.1 -> h2c upgrade
curl --http1.1 http://localhost:8080/hello
curl --http2-prior-knowledge -d 'hello world' http://localhost:8080/sha256
curl --http2-prior-knowledge -Z http://localhost:8080/stream/3 http://localhost:8080/stream/3
```

Three streams on one connection, interleaved as they tick:

```
$ curl -s --http2-prior-knowledge -Z localhost:8080/stream/3 localhost:8080/stream/3 localhost:8080/stream/3
tick 1 at +0 ms
tick 1 at +0 ms
tick 1 at +0 ms
tick 2 at +51 ms
tick 2 at +51 ms
tick 2 at +51 ms
tick 3 at +102 ms
tick 3 at +102 ms
tick 3 at +102 ms
```

The h2c upgrade as curl sees it:

```
> GET /headers HTTP/1.1
> Connection: Upgrade, HTTP2-Settings
> Upgrade: h2c
> HTTP2-Settings: AAMAAABkAAQAoAAAAAIAAAAA
< HTTP/1.1 101 Switching Protocols
< Connection: Upgrade
< Upgrade: h2c
* Received 101, Switching to HTTP/2
< HTTP/2 200
{"authority":"localhost:8080","headers":[["user-agent","curl/8.5.0"],["accept","*/*"]],"method":"GET","path":"/headers","protocol":"http2","query":null,"scheme":"http","stream":1}
```

Demo endpoints: `/hello`, `/headers` (request as JSON), `POST /echo`
(writes each chunk back as soon as it arrives), `POST /sha256`,
`/bytes/N` (N bytes of a known pattern), `/sleep/MS`, `/stream/N`,
`/trailers` (response trailers), `/bigheader/N` (a header larger than one
frame), `/crash`.

Verification tools (need `pip install h2 hpack`, with the server running on
port 8080):

```sh
python3 tools/conformance.py 8080
python3 tools/h2_stress.py 8080 40 40 7 -v
python3 tools/hpack_diff.py 2 2000          # runs the Elixir side itself
python3 tools/bench.py 8080 2 20000 100
```

## Writing a handler

```elixir
defmodule MyApp do
  alias Ember.Request

  def call(%Request{method: "POST", path: "/upper"} = req) do
    Request.send_headers(req, 200, [{"content-type", "text/plain"}])
    # stream the body through as it arrives
    Request.stream_body(req, nil, fn chunk, _ -> Request.send_data(req, String.upcase(chunk)) end)
    Request.send_data(req, "", true)
  end

  def call(req), do: Request.respond(req, 404, [], "not found\n")
end

Ember.Server.start(port: 8080, handler: MyApp)
```

## How it works

```
lib/ember/
  huffman.ex     canonical Huffman code rebuilt from 257 lengths; limit-table decoder
  hpack.ex       integers, static + dynamic tables, encoder/decoder, size updates
  frame.ex       frame parsing/serialisation, padding, HEADERS→CONTINUATION splitting
  connection.ex  the HTTP/2 connection process: dispatch, stream states, errors,
                 SETTINGS, flow control, validation, handler supervision, send queue
  http1.ex       HTTP/1.1 keep-alive, chunked responses, Upgrade: h2c hand-off
  request.ex     handler API (body streaming, synchronous flow-controlled sends)
  server.ex      listener + acceptor pool
  demo.ex        the demo app
```

**Connection process.** It reads with `active: :once`, so the kernel buffer
provides TCP backpressure. Frames are parsed as soon as their 9-byte header
arrives: an oversized length is rejected immediately, without buffering the
payload. Each frame goes through a dispatcher that first enforces the
"only CONTINUATION while a header block is open" rule, then the per-type
rules. Connection errors are `throw`n and turned into GOAWAY + close at the
top. Stream errors just emit RST_STREAM, kill that stream's handler, and
record the stream as `:reset_sent`. Frames that arrive later on that stream
are silently ignored (§5.4.2), but their DATA still counts against the
connection window. Closed streams remember *how* they closed (`:reset_sent`,
`:reset_recv`, `:ended`, or skipped ids), because the RFC requires a
different answer for each.

**HPACK consistency.** Header blocks are decoded before the server decides
anything about the stream, even when the stream will be refused, reset or
ignored. Outgoing header blocks are encoded at the moment their frames go
into the write buffer, so encoder state and wire order can never disagree.
This matters for response trailers, which sit in the stream's send queue
behind its DATA.

**Flow control.** Each stream has a FIFO of `{:data, bin, fin}` and
`{:trailers, hs}` items. `flush/1` loops over the streams with queued data,
sending at most one frame per stream per pass, sized by
`min(stream window, connection window, peer MAX_FRAME_SIZE)`. It repeats
until no stream can make progress. WINDOW_UPDATE and SETTINGS frames simply
change the numbers and call `flush/1` again. Windows are signed, so a
shrinking INITIAL_WINDOW_SIZE can leave a stream negative until enough
credit arrives. On the receive side, the server advertises a 1 MiB stream
window and a 16 MiB connection window, and tops each up once it falls
below half.

**Handlers.** `spawn_monitor` runs each request. Every send is a message
followed by a wait for an `:ember_ack`. The connection acks immediately
unless more than 1 MiB is queued for that stream; if so, it holds the ack
until `flush/1` has drained the queue, which gives the producer end-to-end
backpressure. When the handler's `:DOWN` arrives, the connection finishes
whatever the handler left open: a 204 if it never responded, an empty
END_STREAM DATA frame if it forgot one, a 500 or RST_STREAM if it crashed.

## Limitations

TLS/ALPN is not built in: Ember speaks cleartext h2c and is meant to sit
behind a TLS terminator. It never sends PUSH_PROMISE (clients advertise
`ENABLE_PUSH=0` nowadays anyway), and it ignores priority hints, as
RFC 9113 allows. HTTP/1.1 request bodies must use Content-Length (chunked
uploads get a 411). Received DATA is credited back as soon as it arrives
rather than when the handler consumes it.
