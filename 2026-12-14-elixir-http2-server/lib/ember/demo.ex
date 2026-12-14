defmodule Ember.Demo do
  @moduledoc """
  The demo application served by `mix ember.serve`. Each request runs in its
  own process, so `/sleep` and `/stream` never hold up other streams.
  """
  import Bitwise
  alias Ember.{JSON, Request}

  @pattern :binary.list_to_bin(Enum.to_list(0..250))

  @doc "The deterministic byte pattern served by /bytes/N (byte i = i mod 251)."
  def pattern(n) do
    full = :binary.copy(@pattern, div(n, 251) + 1)
    binary_part(full, 0, n)
  end

  def call(%Request{} = req) do
    route(req.method, String.split(req.path, "/", trim: true), req)
  end

  defp route("GET", [], req) do
    Request.respond(req, 200, [{"content-type", "text/html; charset=utf-8"}], index(req))
  end

  defp route("GET", ["hello"], req) do
    Request.respond(req, 200, [{"content-type", "text/plain"}], "Hello from Ember (#{req.protocol}, stream #{req.stream_id})\n")
  end

  defp route("GET", ["headers"], req) do
    body =
      JSON.encode(%{
        method: req.method,
        scheme: req.scheme,
        authority: req.authority,
        path: req.path,
        query: req.query,
        protocol: req.protocol,
        stream: req.stream_id,
        headers: req.headers
      })

    Request.respond(req, 200, [{"content-type", "application/json"}], [body, "\n"])
  end

  # Bidirectional streaming: every request chunk is written back as soon as
  # it arrives, before the upload has finished.
  defp route(m, ["echo"], req) when m in ["POST", "PUT"] do
    ct = Request.header(req, "content-type") || "application/octet-stream"
    Request.send_headers(req, 200, [{"content-type", ct}])
    {_, _trailers} = Request.stream_body(req, nil, fn chunk, acc -> Request.send_data(req, chunk) && acc end)
    Request.send_data(req, "", true)
  end

  defp route(m, ["sha256"], req) when m in ["POST", "PUT"] do
    {ctx, n} =
      req
      |> Request.stream_body({:crypto.hash_init(:sha256), 0}, fn c, {ctx, n} ->
        {:crypto.hash_update(ctx, c), n + byte_size(c)}
      end)
      |> elem(0)

    hex = Base.encode16(:crypto.hash_final(ctx), case: :lower)
    Request.respond(req, 200, [{"content-type", "text/plain"}], "#{hex}  #{n}\n")
  end

  defp route("GET", ["bytes", n], req) do
    n = min(String.to_integer(n), 1 <<< 30)
    Request.send_headers(req, 200, [{"content-type", "application/octet-stream"}, {"content-length", "#{n}"}])
    send_pattern(req, 0, n)
  end

  defp route("GET", ["sleep", ms], req) do
    Process.sleep(min(String.to_integer(ms), 60_000))
    Request.respond(req, 200, [{"content-type", "text/plain"}], "slept #{ms} ms\n")
  end

  defp route("GET", ["stream", n], req) do
    Request.send_headers(req, 200, [{"content-type", "text/plain"}])

    t0 = System.monotonic_time(:millisecond)

    for i <- 1..String.to_integer(n) do
      Request.send_data(req, "tick #{i} at +#{System.monotonic_time(:millisecond) - t0} ms\n")
      Process.sleep(50)
    end

    Request.send_data(req, "", true)
  end

  defp route("GET", ["trailers"], req) do
    body = "this body is followed by trailers\n"
    Request.send_headers(req, 200, [{"content-type", "text/plain"}, {"trailer", "x-sha256"}])
    Request.send_data(req, body)
    Request.send_trailers(req, [{"x-sha256", Base.encode16(:crypto.hash(:sha256, body), case: :lower)}])
  end

  defp route("GET", ["bigheader", n], req) do
    big = String.duplicate("abcdefghij", div(String.to_integer(n), 10) + 1) |> binary_part(0, String.to_integer(n))
    Request.respond(req, 200, [{"content-type", "text/plain"}, {"x-big", big}], "ok\n")
  end

  defp route("GET", ["crash"], _req), do: raise("deliberate crash")

  defp route(_m, _path, req) do
    Request.respond(req, 404, [{"content-type", "text/plain"}], "not found\n")
  end



  defp send_pattern(req, off, n) when off >= n, do: Request.send_data(req, "", true)

  defp send_pattern(req, off, n) do
    len = min(65_511, n - off)
    # 65,511 = 251 * 261 is a multiple of 251, so every chunk starts at pattern offset 0
    Request.send_data(req, pattern(len), off + len >= n)
    if off + len < n, do: send_pattern(req, off + len, n)
  end

  defp index(req) do
    """
    <!doctype html><html><head><meta charset="utf-8"><title>Ember</title>
    <style>body{font:16px/1.5 system-ui;margin:3rem auto;max-width:40rem;color:#222}
    code{background:#f3ece6;padding:.1rem .3rem;border-radius:4px}h1{color:#c2410c}</style></head>
    <body><h1>Ember</h1><p>An HTTP/2 server written from scratch in Elixir.
    You are on <b>#{req.protocol}</b>, stream <b>#{req.stream_id}</b>.</p><ul>
    <li><code>GET /hello</code></li><li><code>GET /headers</code></li>
    <li><code>POST /echo</code> (streams the body back as it arrives)</li>
    <li><code>POST /sha256</code></li><li><code>GET /bytes/N</code></li>
    <li><code>GET /sleep/MS</code></li><li><code>GET /stream/N</code></li>
    <li><code>GET /trailers</code></li><li><code>GET /crash</code></li></ul></body></html>
    """
  end
end
