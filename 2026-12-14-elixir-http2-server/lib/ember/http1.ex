defmodule Ember.HTTP1 do
  @moduledoc """
  HTTP/1.1 on the same port: keep-alive, Content-Length request bodies,
  chunked responses for streaming handlers, and the `Upgrade: h2c` handshake
  (RFC 7540 §3.2) that hands the socket over to `Ember.Connection`.

  Handlers are the same modules as for HTTP/2: this process speaks the same
  message protocol as the HTTP/2 connection process (stream id 1).
  """
  alias Ember.{Connection, Request}

  @max_head 65_536

  def serve(sock, handler, buf) do
    case read_head(sock, buf) do
      {:ok, head, rest} ->
        case parse_head(head) do
          {:ok, method, target, version, hs} -> request(sock, handler, method, target, version, hs, rest)
          :error -> bad_request(sock)
        end

      _ ->
        :gen_tcp.close(sock)
    end
  end

  defp read_head(sock, buf) do
    case :binary.split(buf, "\r\n\r\n") do
      [head, rest] ->
        {:ok, head, rest}

      [_] when byte_size(buf) > @max_head ->
        :error

      [_] ->
        case :gen_tcp.recv(sock, 0, 60_000) do
          {:ok, data} -> read_head(sock, buf <> data)
          e -> e
        end
    end
  end

  defp parse_head(head) do
    [line | lines] = String.split(head, "\r\n")

    with [method, target, "HTTP/1." <> minor] when minor in ["0", "1"] <- String.split(line, " "),
         {:ok, hs} <- parse_fields(lines, []) do
      {:ok, method, target, "1." <> minor, hs}
    else
      _ -> :error
    end
  end

  defp parse_fields([], acc), do: {:ok, Enum.reverse(acc)}

  defp parse_fields([l | ls], acc) do
    case :binary.split(l, ":") do
      [n, v] when n != "" -> parse_fields(ls, [{String.downcase(n), String.trim(v)} | acc])
      _ -> :error
    end
  end

  defp get(hs, name), do: Enum.find_value(hs, fn {n, v} -> if n == name, do: v end)

  defp tokens(nil), do: []
  defp tokens(v), do: v |> String.downcase() |> String.split(",") |> Enum.map(&String.trim/1)

  defp request(sock, handler, method, target, version, hs, rest) do
    conn_tokens = tokens(get(hs, "connection"))
    host = get(hs, "host")

    cond do
      get(hs, "transfer-encoding") != nil ->
        simple(sock, 411, "chunked request bodies are not supported\n")

      get(hs, "upgrade") |> tokens() |> Enum.member?("h2c") and "upgrade" in conn_tokens and
        "http2-settings" in conn_tokens and get(hs, "http2-settings") != nil and
          (get(hs, "content-length") || "0") == "0" ->
        case Base.url_decode64(get(hs, "http2-settings"), padding: false) do
          {:ok, settings} ->
            :gen_tcp.send(sock, "HTTP/1.1 101 Switching Protocols\r\nConnection: Upgrade\r\nUpgrade: h2c\r\n\r\n")
            skip = ~w(host connection upgrade http2-settings keep-alive proxy-connection te transfer-encoding)

            h2 =
              [{":method", method}, {":scheme", "http"}, {":path", target}] ++
                if(host, do: [{":authority", host}], else: []) ++
                Enum.reject(hs, fn {n, _} -> n in skip end)

            Connection.serve_upgraded(sock, handler, settings, h2, rest)

          :error ->
            bad_request(sock)
        end

      true ->
        keep_alive = version == "1.1" and "close" not in conn_tokens

        {path, query} =
          case String.split(target, "?", parts: 2) do
            [p, q] -> {p, q}
            [p] -> {p, nil}
          end

        len = String.to_integer(get(hs, "content-length") || "0")

        case read_body(sock, rest, len) do
          {:ok, body, rest} ->
            req = %Request{
              conn: self(),
              stream_id: 1,
              method: method,
              scheme: "http",
              authority: host,
              path: path,
              query: query,
              headers: Enum.reject(hs, fn {n, _} -> n == "host" end),
              protocol: :http1
            }

            {pid, ref} = spawn_monitor(fn -> handler.call(req) end)
            if body != "", do: send(pid, {:ember_body, 1, body})
            send(pid, {:ember_body_end, 1, []})
            ok = respond_loop(sock, pid, ref, %{head: false, chunked: false, done: false, method: method}, keep_alive)

            if ok and keep_alive, do: serve(sock, handler, rest), else: :gen_tcp.close(sock)

          _ ->
            :gen_tcp.close(sock)
        end
    end
  rescue
    ArgumentError -> bad_request(sock)
  end

  defp read_body(_sock, buf, len) when byte_size(buf) >= len do
    <<body::binary-size(len), rest::binary>> = buf
    {:ok, body, rest}
  end

  defp read_body(sock, buf, len) do
    case :gen_tcp.recv(sock, 0, 60_000) do
      {:ok, data} -> read_body(sock, buf <> data, len)
      e -> e
    end
  end

  # Acts as the "connection" for the single in-flight handler.
  defp respond_loop(sock, pid, ref, st, keep_alive) do
    receive do
      {:ember_send, 1, ^pid, op} ->
        st = op(sock, op, st, keep_alive)
        send(pid, {:ember_ack, 1})
        respond_loop(sock, pid, ref, st, keep_alive)

      {:DOWN, ^ref, :process, _, reason} ->
        cond do
          not st.head and reason == :normal ->
            simple_head(sock, 204, [], keep_alive)
            true

          not st.head ->
            simple(sock, 500, "internal server error\n")
            false

          not st.done and st.chunked and reason == :normal ->
            :gen_tcp.send(sock, "0\r\n\r\n")
            true

          true ->
            st.done
        end
    end
  end

  defp op(sock, {:headers, status, hs, fin}, st, keep_alive) do
    has_len = Enum.any?(hs, fn {n, _} -> String.downcase(n) == "content-length" end)
    chunked = not fin and not has_len

    extra =
      cond do
        chunked -> [{"transfer-encoding", "chunked"}]
        fin and not has_len -> [{"content-length", "0"}]
        true -> []
      end

    simple_head(sock, status, hs ++ extra, keep_alive)
    %{st | head: true, chunked: chunked, done: fin}
  end

  defp op(sock, {:data, data, fin}, st, _ka) do
    cond do
      st.method == "HEAD" -> :ok
      st.chunked and IO.iodata_length(data) > 0 -> :gen_tcp.send(sock, [Integer.to_string(IO.iodata_length(data), 16), "\r\n", data, "\r\n"])
      st.chunked -> :ok
      true -> :gen_tcp.send(sock, data)
    end

    if fin and st.chunked, do: :gen_tcp.send(sock, "0\r\n\r\n")
    %{st | done: fin}
  end

  defp op(sock, {:trailers, hs}, st, _ka) do
    if st.chunked, do: :gen_tcp.send(sock, ["0\r\n", Enum.map(hs, fn {n, v} -> [n, ": ", v, "\r\n"] end), "\r\n"])
    %{st | done: true}
  end

  defp simple_head(sock, status, hs, keep_alive) do
    conn = if keep_alive, do: [], else: [{"connection", "close"}]

    :gen_tcp.send(sock, [
      "HTTP/1.1 ",
      Integer.to_string(status),
      " ",
      reason(status),
      "\r\n",
      Enum.map(hs ++ conn, fn {n, v} -> [n, ": ", v, "\r\n"] end),
      "\r\n"
    ])
  end

  defp simple(sock, status, body) do
    simple_head(sock, status, [{"content-type", "text/plain"}, {"content-length", Integer.to_string(byte_size(body))}], false)
    :gen_tcp.send(sock, body)
    :gen_tcp.close(sock)
    false
  end

  defp bad_request(sock), do: simple(sock, 400, "bad request\n")

  defp reason(200), do: "OK"
  defp reason(204), do: "No Content"
  defp reason(400), do: "Bad Request"
  defp reason(404), do: "Not Found"
  defp reason(405), do: "Method Not Allowed"
  defp reason(411), do: "Length Required"
  defp reason(500), do: "Internal Server Error"
  defp reason(_), do: "Status"
end
