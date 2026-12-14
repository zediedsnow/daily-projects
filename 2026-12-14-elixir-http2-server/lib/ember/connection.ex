defmodule Ember.Connection do
  @moduledoc """
  One process per TCP connection running the HTTP/2 state machine
  (RFC 9113): frame dispatch, the per-stream state machine of §5.1, stream
  and connection error handling (§5.4), SETTINGS negotiation, both levels of
  flow control (§5.2, §6.9) and request validation (§8.2, §8.3).

  Each request runs in its own handler process (see `Ember.Request`).
  Outgoing DATA is queued per stream and drained round-robin, one frame per
  stream per pass, whenever window space appears, so one large download
  cannot starve the other streams on the connection.
  """
  require Logger
  import Bitwise
  alias Ember.{Frame, HPACK, Request}

  @preface "PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n"
  @max_window 2_147_483_647
  @max_streams 128
  @local_init_window 1_048_576
  @conn_window 16_777_216
  @max_frame 16_384
  @max_header_list 65_536
  @high_water 1_048_576
  @default_peer %{
    table: 4096,
    push: 1,
    max_streams: :infinity,
    init_win: 65_535,
    max_frame: 16_384,
    max_list: :infinity
  }

  defstruct sock: nil,
            handler: nil,
            buf: "",
            out: [],
            dec: nil,
            enc: nil,
            peer: @default_peer,
            got_settings: false,
            send_win: 65_535,
            recv_win: 65_535,
            streams: %{},
            mons: %{},
            closed: %{},
            last_sid: 0,
            cont: nil,
            peer_goaway: false,
            goaway_sent: false

  def preface, do: @preface

  # ------------------------------------------------------------- startup --

  @doc "Entry point for a freshly accepted socket (owned by the caller)."
  def serve(sock, handler) do
    case sniff(sock, "") do
      {:h2, buf} ->
        st = init(sock, handler)
        st = emit(st, local_settings_frames())
        st |> write() |> process_bytes(buf) |> loop()

      {:http1, buf} ->
        Ember.HTTP1.serve(sock, handler, buf)

      :closed ->
        :ok
    end
  end

  # Called by Ember.HTTP1 after it has answered "101 Switching Protocols"
  # (RFC 7540 §3.2). The HTTP2-Settings payload is the client's initial
  # SETTINGS; stream 1 is the upgraded request, already half-closed (remote).
  @doc false
  def serve_upgraded(sock, handler, settings_payload, req_headers, rest) do
    st = init(sock, handler)
    st = emit(st, local_settings_frames())

    st =
      try do
        st = apply_settings(st, settings_payload)
        st = %{st | last_sid: 1, got_settings: false}
        st = open_stream(st, 1, req_headers, true)
        st
      catch
        {:conn_error, code, msg} -> conn_error(st, code, msg)
      end

    # The client must still send the connection preface.
    case expect_preface(sock, rest) do
      {:ok, buf} -> st |> write() |> process_bytes(buf) |> loop()
      :error -> conn_error(st, :protocol_error, "bad preface")
    end
  end

  defp init(sock, handler) do
    %__MODULE__{
      sock: sock,
      handler: handler,
      dec: HPACK.new_decoder(4096),
      enc: HPACK.new_encoder(),
      recv_win: @conn_window
    }
  end

  defp local_settings_frames do
    [
      Frame.settings([{0x3, @max_streams}, {0x4, @local_init_window}, {0x6, @max_header_list}]),
      Frame.window_update(0, @conn_window - 65_535)
    ]
  end

  defp sniff(sock, buf) when byte_size(buf) >= 24 do
    if binary_part(buf, 0, 24) == @preface, do: {:h2, binary_part(buf, 24, byte_size(buf) - 24)}, else: http1_or_garbage(sock, buf)
  end

  defp sniff(sock, buf) do
    if String.starts_with?(@preface, buf) or buf == "" do
      case :gen_tcp.recv(sock, 0, 30_000) do
        {:ok, data} -> sniff(sock, buf <> data)
        _ -> :closed
      end
    else
      http1_or_garbage(sock, buf)
    end
  end

  defp http1_or_garbage(sock, buf) do
    if Regex.match?(~r/\A[A-Z]+ /, buf) and not String.starts_with?(buf, "PRI ") do
      {:http1, buf}
    else
      :gen_tcp.send(sock, Frame.goaway(0, :protocol_error, "invalid connection preface"))
      :gen_tcp.close(sock)
      :closed
    end
  end

  defp expect_preface(_sock, buf) when byte_size(buf) >= 24 do
    if binary_part(buf, 0, 24) == @preface, do: {:ok, binary_part(buf, 24, byte_size(buf) - 24)}, else: :error
  end

  defp expect_preface(sock, buf) do
    case :gen_tcp.recv(sock, 0, 30_000) do
      {:ok, data} -> expect_preface(sock, buf <> data)
      _ -> :error
    end
  end

  # ----------------------------------------------------------- main loop --

  defp loop(st) do
    :inet.setopts(st.sock, active: :once)

    receive do
      {:tcp, _s, data} ->
        st |> process_bytes(data) |> loop()

      {:tcp_closed, _} ->
        shutdown(st)

      {:tcp_error, _, _} ->
        shutdown(st)

      {:ember_send, sid, pid, op} ->
        st |> handler_op(sid, pid, op) |> flush() |> write() |> maybe_finish() |> loop()

      {:DOWN, ref, :process, _pid, reason} ->
        st |> handler_down(ref, reason) |> flush() |> write() |> maybe_finish() |> loop()
    end
  end

  defp process_bytes(st, data) do
    st = %{st | buf: st.buf <> data}

    try do
      st |> frames() |> flush() |> write() |> maybe_finish()
    catch
      {:conn_error, code, msg} -> conn_error(st, code, msg)
    end
  end

  defp frames(st) do
    case Frame.parse(st.buf, @max_frame) do
      :more ->
        st

      {:error, :frame_size_error, _} ->
        throw({:conn_error, :frame_size_error, "frame larger than SETTINGS_MAX_FRAME_SIZE"})

      {:ok, frame, rest} ->
        %{st | buf: rest} |> frame(frame) |> frames()
    end
  end

  defp write(%{out: []} = st), do: st

  defp write(st) do
    :gen_tcp.send(st.sock, Enum.reverse(st.out))
    %{st | out: []}
  end

  defp emit(st, iodata), do: %{st | out: [iodata | st.out]}

  # After a GOAWAY (either direction) the connection ends once idle.
  defp maybe_finish(st) do
    if (st.peer_goaway or st.goaway_sent) and map_size(st.streams) == 0 and st.cont == nil do
      unless st.goaway_sent, do: :gen_tcp.send(st.sock, Frame.goaway(st.last_sid, :no_error))
      :gen_tcp.close(st.sock)
      exit(:normal)
    end

    st
  end

  defp shutdown(st) do
    for {_sid, s} <- st.streams, s.pid, do: Process.exit(s.pid, :kill)
    exit(:normal)
  end

  defp conn_error(st, code, msg) do
    st = write(st)
    :gen_tcp.send(st.sock, Frame.goaway(st.last_sid, code, msg))
    # Give the peer a moment to read the GOAWAY before the FIN.
    :gen_tcp.shutdown(st.sock, :write)
    drain_until_closed(st.sock)
    shutdown(st)
  end

  defp drain_until_closed(sock) do
    case :gen_tcp.recv(sock, 0, 1000) do
      {:ok, _} -> drain_until_closed(sock)
      _ -> :gen_tcp.close(sock)
    end
  end

  # -------------------------------------------------------- frame dispatch --

  # While a header block is open only CONTINUATION frames for that stream may
  # arrive (§6.10).
  defp frame(%{cont: {csid, _, _, _}} = st, {type, flags, sid, payload}) do
    if type == :continuation and sid == csid do
      continuation(st, flags, payload)
    else
      throw({:conn_error, :protocol_error, "expected CONTINUATION"})
    end
  end

  defp frame(%{got_settings: false} = st, {type, flags, sid, payload}) do
    if type != :settings or (flags &&& Frame.ack()) != 0,
      do: throw({:conn_error, :protocol_error, "first frame must be SETTINGS"})

    frame(%{st | got_settings: true}, {:settings, flags, sid, payload})
  end

  defp frame(st, {:data, flags, sid, payload}), do: data(st, flags, sid, payload)
  defp frame(st, {:headers, flags, sid, payload}), do: headers(st, flags, sid, payload)
  defp frame(st, {:priority, _flags, sid, payload}), do: priority(st, sid, payload)
  defp frame(st, {:rst_stream, _flags, sid, payload}), do: rst_stream(st, sid, payload)
  defp frame(st, {:settings, flags, sid, payload}), do: settings(st, flags, sid, payload)
  defp frame(st, {:ping, flags, sid, payload}), do: ping(st, flags, sid, payload)
  defp frame(st, {:goaway, _flags, sid, payload}), do: goaway(st, sid, payload)
  defp frame(st, {:window_update, _flags, sid, payload}), do: window_update(st, sid, payload)

  defp frame(_st, {:push_promise, _, _, _}),
    do: throw({:conn_error, :protocol_error, "clients cannot push"})

  defp frame(_st, {:continuation, _, _, _}),
    do: throw({:conn_error, :protocol_error, "CONTINUATION without HEADERS"})

  # §5.5: unknown frame types are ignored
  defp frame(st, {{:unknown, _}, _, _, _}), do: st

  # ------------------------------------------------------------------ DATA --

  defp data(_st, _flags, 0, _p), do: throw({:conn_error, :protocol_error, "DATA on stream 0"})

  defp data(st, flags, sid, payload) do
    len = byte_size(payload)

    if len > st.recv_win,
      do: throw({:conn_error, :flow_control_error, "connection flow-control window exceeded"})

    st = %{st | recv_win: st.recv_win - len} |> replenish_conn()

    body =
      case Frame.unpad(flags, payload) do
        {:ok, b} -> b
        :error -> throw({:conn_error, :protocol_error, "invalid DATA padding"})
      end

    fin = (flags &&& Frame.end_stream()) != 0

    case stream_status(st, sid) do
      :idle ->
        throw({:conn_error, :protocol_error, "DATA on idle stream"})

      {:closed, :reset_sent} ->
        st

      {:closed, :reset_recv} ->
        stream_error(st, sid, :stream_closed)

      {:closed, _} ->
        throw({:conn_error, :stream_closed, "DATA on closed stream"})

      {:active, %{remote_done: true}} ->
        stream_error(st, sid, :stream_closed)

      {:active, s} ->
        cond do
          len > s.recv_win ->
            stream_error(st, sid, :flow_control_error)

          s.content_length != nil and s.received + byte_size(body) > s.content_length ->
            stream_error(st, sid, :protocol_error)

          fin and s.content_length != nil and s.received + byte_size(body) != s.content_length ->
            stream_error(st, sid, :protocol_error)

          true ->
            s = %{s | recv_win: s.recv_win - len, received: s.received + byte_size(body)}
            if body != "", do: send(s.pid, {:ember_body, sid, body})

            if fin do
              send(s.pid, {:ember_body_end, sid, []})
              st |> put_stream(sid, %{s | remote_done: true}) |> maybe_close(sid)
            else
              replenish_stream(st, sid, s)
            end
        end
    end
  end

  defp replenish_conn(st) do
    if st.recv_win < div(@conn_window, 2) do
      st |> emit(Frame.window_update(0, @conn_window - st.recv_win)) |> Map.put(:recv_win, @conn_window)
    else
      st
    end
  end

  defp replenish_stream(st, sid, s) do
    if s.recv_win < div(@local_init_window, 2) do
      st
      |> emit(Frame.window_update(sid, @local_init_window - s.recv_win))
      |> put_stream(sid, %{s | recv_win: @local_init_window})
    else
      put_stream(st, sid, s)
    end
  end

  # --------------------------------------------------------------- HEADERS --

  defp headers(_st, _f, 0, _p), do: throw({:conn_error, :protocol_error, "HEADERS on stream 0"})

  defp headers(_st, _f, sid, _p) when rem(sid, 2) == 0,
    do: throw({:conn_error, :protocol_error, "client stream ids must be odd"})

  defp headers(st, flags, sid, payload) do
    p =
      case Frame.unpad(flags, payload) do
        {:ok, p} -> p
        :error -> throw({:conn_error, :protocol_error, "invalid HEADERS padding"})
      end

    {self_dep, fragment} =
      if (flags &&& Frame.priority()) != 0 do
        case p do
          <<_e::1, dep::31, _w::8, rest::binary>> -> {dep == sid, rest}
          _ -> throw({:conn_error, :frame_size_error, "short priority block"})
        end
      else
        {false, p}
      end

    info = %{fin: (flags &&& Frame.end_stream()) != 0, self_dep: self_dep}

    if (flags &&& Frame.end_headers()) != 0 do
      header_block(st, sid, fragment, info)
    else
      %{st | cont: {sid, [fragment], info, byte_size(fragment)}}
    end
  end

  defp continuation(%{cont: {sid, frags, info, size}} = st, flags, payload) do
    size = size + byte_size(payload)
    if size > 4 * @max_header_list, do: throw({:conn_error, :enhance_your_calm, "header block too large"})
    frags = [payload | frags]

    if (flags &&& Frame.end_headers()) != 0 do
      header_block(%{st | cont: nil}, sid, IO.iodata_to_binary(Enum.reverse(frags)), info)
    else
      %{st | cont: {sid, frags, info, size}}
    end
  end

  defp header_block(st, sid, block, info) do
    # The block must be decoded even if the stream is going to be refused,
    # otherwise the shared HPACK state would diverge.
    {hs, dec} =
      case HPACK.decode(block, st.dec, @max_header_list * 2) do
        {:ok, hs, dec} -> {hs, dec}
        {:error, reason} -> throw({:conn_error, :compression_error, "HPACK: #{inspect(reason)}"})
      end

    st = %{st | dec: dec}

    case stream_status(st, sid) do
      {:active, s} ->
        cond do
          info.self_dep -> stream_error(st, sid, :protocol_error)
          s.remote_done -> stream_error(st, sid, :stream_closed)
          true -> trailers(st, sid, s, hs, info)
        end

      {:closed, :reset_sent} ->
        st

      {:closed, :reset_recv} ->
        stream_error(st, sid, :stream_closed)

      {:closed, :ended} ->
        throw({:conn_error, :stream_closed, "HEADERS on closed stream"})

      {:closed, :skipped} ->
        throw({:conn_error, :protocol_error, "stream id went backwards"})

      :idle ->
        cond do
          st.goaway_sent ->
            st

          info.self_dep ->
            stream_error(%{st | last_sid: sid}, sid, :protocol_error)

          map_size(st.streams) >= @max_streams ->
            stream_error(%{st | last_sid: sid}, sid, :refused_stream)

          true ->
            open_stream(%{st | last_sid: sid}, sid, hs, info.fin)
        end
    end
  end

  defp trailers(st, sid, s, hs, info) do
    cond do
      not info.fin ->
        stream_error(st, sid, :protocol_error)

      Enum.any?(hs, fn {n, _} -> String.starts_with?(n, ":") end) or not valid_fields?(hs) ->
        stream_error(st, sid, :protocol_error)

      s.content_length != nil and s.received != s.content_length ->
        stream_error(st, sid, :protocol_error)

      true ->
        send(s.pid, {:ember_body_end, sid, hs})
        st |> put_stream(sid, %{s | remote_done: true}) |> maybe_close(sid)
    end
  end

  defp open_stream(st, sid, hs, fin) do
    case validate_request(hs) do
      {:ok, req, content_length} when fin and content_length not in [nil, 0] ->
        _ = req
        stream_error(st, sid, :protocol_error)

      {:ok, req, content_length} ->
        req = %{req | conn: self(), stream_id: sid}
        handler = st.handler
        {pid, ref} = spawn_monitor(fn -> run_handler(handler, req) end)
        if fin, do: send(pid, {:ember_body_end, sid, []})

        s = %{
          pid: pid,
          mon: ref,
          remote_done: fin,
          local_done: false,
          headers_sent: false,
          fin_queued: false,
          send_win: st.peer.init_win,
          recv_win: @local_init_window,
          queue: :queue.new(),
          queued: 0,
          waiting: nil,
          content_length: content_length,
          received: 0,
          method: req.method
        }

        %{st | streams: Map.put(st.streams, sid, s), mons: Map.put(st.mons, ref, sid)}

      :error ->
        stream_error(st, sid, :protocol_error)
    end
  end

  defp run_handler(handler, req) do
    handler.call(req)
  end

  # §8.2 / §8.3 request validation. Malformed requests are stream errors.
  @connection_specific ~w(connection keep-alive proxy-connection transfer-encoding upgrade)
  @pseudo ~w(:method :scheme :path :authority)

  defp validate_request(hs) do
    {pseudo, regular} = Enum.split_while(hs, fn {n, _} -> String.starts_with?(n, ":") end)
    pmap = Map.new(pseudo)

    with true <- valid_fields?(hs),
         false <- Enum.any?(regular, fn {n, _} -> String.starts_with?(n, ":") end),
         true <- length(pseudo) == map_size(pmap),
         true <- Enum.all?(pseudo, fn {n, _} -> n in @pseudo end),
         {:ok, method} <- Map.fetch(pmap, ":method"),
         true <- request_target_ok?(method, pmap),
         false <- Enum.any?(regular, fn {n, v} -> n in @connection_specific or (n == "te" and v != "trailers") end),
         {:ok, cl} <- content_length(regular) do
      path = Map.get(pmap, ":path", "")

      {p, q} =
        case String.split(path, "?", parts: 2) do
          [p, q] -> {p, q}
          [p] -> {p, nil}
        end

      authority = Map.get(pmap, ":authority") || Enum.find_value(regular, fn {n, v} -> if n == "host", do: v end)

      {:ok,
       %Request{
         method: method,
         scheme: Map.get(pmap, ":scheme"),
         authority: authority,
         path: p,
         query: q,
         headers: join_cookies(regular)
       }, cl}
    else
      _ -> :error
    end
  end

  defp request_target_ok?("CONNECT", p),
    do: Map.has_key?(p, ":authority") and not Map.has_key?(p, ":scheme") and not Map.has_key?(p, ":path")

  defp request_target_ok?(method, p) do
    case {Map.fetch(p, ":scheme"), Map.fetch(p, ":path")} do
      {{:ok, s}, {:ok, path}} when s != "" ->
        path == "*" and method == "OPTIONS" or String.starts_with?(path, "/")

      _ ->
        false
    end
  end

  defp content_length(regular) do
    case for({"content-length", v} <- regular, do: v) |> Enum.uniq() do
      [] ->
        {:ok, nil}

      [v] ->
        if v =~ ~r/\A[0-9]{1,15}\z/, do: {:ok, String.to_integer(v)}, else: :error

      _ ->
        :error
    end
  end

  # §8.2.1 field validity: lowercase token names; values without NUL/CR/LF
  # and without leading/trailing whitespace.
  defp valid_fields?(hs) do
    Enum.all?(hs, fn {n, v} ->
      valid_name?(n) and not (v =~ ~r/[\x00\r\n]/) and not (v =~ ~r/\A[ \t]|[ \t]\z/)
    end)
  end

  defp valid_name?(""), do: false
  defp valid_name?(":" <> rest), do: rest != "" and token?(rest)
  defp valid_name?(n), do: token?(n)
  defp token?(n), do: n =~ ~r/\A[!#$%&'*+\-.^_`|~0-9a-z]+\z/

  # §8.2.3: multiple cookie fields are joined with "; " for the application.
  defp join_cookies(hs) do
    case Enum.split_with(hs, fn {n, _} -> n == "cookie" end) do
      {[], _} -> hs
      {[_], _} -> hs
      {cs, rest} -> rest ++ [{"cookie", cs |> Enum.map(&elem(&1, 1)) |> Enum.join("; ")}]
    end
  end

  # ------------------------------------------------- PRIORITY / RST_STREAM --

  defp priority(_st, 0, _), do: throw({:conn_error, :protocol_error, "PRIORITY on stream 0"})

  defp priority(st, sid, payload) when byte_size(payload) != 5,
    do: stream_error(st, sid, :frame_size_error)

  defp priority(st, sid, <<_::1, dep::31, _::8>>) do
    # RFC 9113 deprecates the priority tree; only the self-dependency rule
    # is still enforced.
    if dep == sid, do: stream_error(st, sid, :protocol_error), else: st
  end

  defp rst_stream(_st, 0, _), do: throw({:conn_error, :protocol_error, "RST_STREAM on stream 0"})

  defp rst_stream(_st, _sid, p) when byte_size(p) != 4,
    do: throw({:conn_error, :frame_size_error, "RST_STREAM length must be 4"})

  defp rst_stream(st, sid, _p) do
    case stream_status(st, sid) do
      :idle ->
        throw({:conn_error, :protocol_error, "RST_STREAM on idle stream"})

      {:closed, _} ->
        st

      {:active, s} ->
        Process.demonitor(s.mon, [:flush])
        Process.exit(s.pid, :kill)
        remove_stream(st, sid, :reset_recv)
    end
  end

  # -------------------------------------------------------------- SETTINGS --

  defp settings(_st, _f, sid, _p) when sid != 0,
    do: throw({:conn_error, :protocol_error, "SETTINGS on a stream"})

  defp settings(st, flags, 0, payload) do
    cond do
      (flags &&& Frame.ack()) != 0 ->
        if payload != "", do: throw({:conn_error, :frame_size_error, "SETTINGS ACK with payload"})
        st

      rem(byte_size(payload), 6) != 0 ->
        throw({:conn_error, :frame_size_error, "SETTINGS length not a multiple of 6"})

      true ->
        st |> apply_settings(payload) |> emit(Frame.settings_ack())
    end
  end

  defp apply_settings(st, <<>>), do: st

  defp apply_settings(st, <<id::16, v::32, rest::binary>>) do
    peer = st.peer

    st =
      case id do
        0x1 ->
          size = min(v, 4096)
          enc = if size != peer.table, do: HPACK.set_max_size(st.enc, size), else: st.enc
          %{st | enc: enc, peer: %{peer | table: size}}

        0x2 ->
          if v > 1, do: throw({:conn_error, :protocol_error, "ENABLE_PUSH must be 0 or 1"})
          %{st | peer: %{peer | push: v}}

        0x3 ->
          %{st | peer: %{peer | max_streams: v}}

        0x4 ->
          if v > @max_window, do: throw({:conn_error, :flow_control_error, "INITIAL_WINDOW_SIZE too large"})
          delta = v - peer.init_win

          streams =
            Map.new(st.streams, fn {sid, s} ->
              w = s.send_win + delta
              if w > @max_window, do: throw({:conn_error, :flow_control_error, "window overflow"})
              {sid, %{s | send_win: w}}
            end)

          %{st | streams: streams, peer: %{peer | init_win: v}}

        0x5 ->
          if v < 16_384 or v > 16_777_215, do: throw({:conn_error, :protocol_error, "bad MAX_FRAME_SIZE"})
          %{st | peer: %{peer | max_frame: v}}

        0x6 ->
          %{st | peer: %{peer | max_list: v}}

        _ ->
          st
      end

    apply_settings(st, rest)
  end

  defp apply_settings(_st, _), do: throw({:conn_error, :frame_size_error, "bad SETTINGS payload"})

  # ------------------------------------------------------- PING / GOAWAY --

  defp ping(_st, _f, sid, _p) when sid != 0, do: throw({:conn_error, :protocol_error, "PING on a stream"})

  defp ping(_st, _f, 0, p) when byte_size(p) != 8,
    do: throw({:conn_error, :frame_size_error, "PING payload must be 8 bytes"})

  defp ping(st, flags, 0, p) do
    if (flags &&& Frame.ack()) != 0, do: st, else: emit(st, Frame.ping_ack(p))
  end

  defp goaway(_st, sid, _p) when sid != 0, do: throw({:conn_error, :protocol_error, "GOAWAY on a stream"})

  defp goaway(_st, 0, p) when byte_size(p) < 8,
    do: throw({:conn_error, :frame_size_error, "GOAWAY too short"})

  defp goaway(st, 0, _p), do: %{st | peer_goaway: true}

  # --------------------------------------------------------- WINDOW_UPDATE --

  defp window_update(_st, _sid, p) when byte_size(p) != 4,
    do: throw({:conn_error, :frame_size_error, "WINDOW_UPDATE length must be 4"})

  defp window_update(_st, 0, <<_::1, 0::31>>),
    do: throw({:conn_error, :protocol_error, "WINDOW_UPDATE increment of 0"})

  defp window_update(st, 0, <<_::1, inc::31>>) do
    w = st.send_win + inc
    if w > @max_window, do: throw({:conn_error, :flow_control_error, "connection window overflow"})
    %{st | send_win: w}
  end

  defp window_update(st, sid, <<_::1, inc::31>>) do
    case stream_status(st, sid) do
      :idle ->
        throw({:conn_error, :protocol_error, "WINDOW_UPDATE on idle stream"})

      {:closed, _} ->
        st

      {:active, s} ->
        cond do
          inc == 0 -> stream_error(st, sid, :protocol_error)
          s.send_win + inc > @max_window -> stream_error(st, sid, :flow_control_error)
          true -> put_stream(st, sid, %{s | send_win: s.send_win + inc})
        end
    end
  end

  # ------------------------------------------------------ stream bookkeeping --

  defp stream_status(st, sid) do
    case Map.fetch(st.streams, sid) do
      {:ok, s} ->
        {:active, s}

      :error ->
        cond do
          sid > st.last_sid -> :idle
          true -> {:closed, Map.get(st.closed, sid, :skipped)}
        end
    end
  end

  defp put_stream(st, sid, s), do: %{st | streams: Map.put(st.streams, sid, s)}

  defp stream_error(st, sid, code) do
    st =
      case Map.fetch(st.streams, sid) do
        {:ok, s} ->
          Process.demonitor(s.mon, [:flush])
          Process.exit(s.pid, :kill)
          st

        :error ->
          st
      end

    st |> emit(Frame.rst_stream(sid, code)) |> remove_stream(sid, :reset_sent)
  end

  defp remove_stream(st, sid, how) do
    mons =
      case Map.fetch(st.streams, sid) do
        {:ok, s} -> Map.delete(st.mons, s.mon)
        :error -> st.mons
      end

    closed = Map.put(st.closed, sid, how)
    # keep the closed-stream memory bounded
    closed = if map_size(closed) > 4096, do: Map.new(Enum.sort(closed) |> Enum.drop(2048)), else: closed
    %{st | streams: Map.delete(st.streams, sid), mons: mons, closed: closed}
  end

  defp maybe_close(st, sid) do
    case Map.fetch(st.streams, sid) do
      {:ok, %{remote_done: true, local_done: true}} -> remove_stream(st, sid, :ended)
      _ -> st
    end
  end

  # --------------------------------------------------------- handler side --

  defp handler_op(st, sid, pid, op) do
    case Map.fetch(st.streams, sid) do
      {:ok, %{pid: ^pid} = s} ->
        do_op(st, sid, s, op)

      _ ->
        send(pid, {:ember_closed, sid})
        st
    end
  end

  defp do_op(st, sid, %{headers_sent: false} = s, {:headers, status, hs, fin}) do
    hs = [{":status", Integer.to_string(status)} | Enum.map(hs, fn {n, v} -> {String.downcase(n), v} end)]
    {block, enc} = HPACK.encode(hs, st.enc)
    st = %{st | enc: enc} |> emit(Frame.headers(sid, block, fin, st.peer.max_frame))
    s = %{s | headers_sent: true, fin_queued: fin, local_done: fin}
    send(s.pid, {:ember_ack, sid})
    st |> put_stream(sid, s) |> maybe_close(sid)
  end

  defp do_op(st, sid, %{headers_sent: true, fin_queued: false} = s, {:data, data, fin}) do
    data = IO.iodata_to_binary(data)
    q = :queue.in({:data, data, fin}, s.queue)
    s = %{s | queue: q, queued: s.queued + byte_size(data), fin_queued: fin}

    if s.queued <= @high_water do
      send(s.pid, {:ember_ack, sid})
      put_stream(st, sid, s)
    else
      put_stream(st, sid, %{s | waiting: s.pid})
    end
  end

  defp do_op(st, sid, %{headers_sent: true, fin_queued: false} = s, {:trailers, hs}) do
    hs = Enum.map(hs, fn {n, v} -> {String.downcase(n), v} end)
    s = %{s | queue: :queue.in({:trailers, hs}, s.queue), fin_queued: true}
    send(s.pid, {:ember_ack, sid})
    put_stream(st, sid, s)
  end

  # protocol misuse by the handler (e.g. data before headers): reset the stream
  defp do_op(st, sid, _s, _op) do
    Logger.warning("handler misuse on stream #{sid}")
    stream_error(st, sid, :internal_error)
  end

  defp handler_down(st, ref, reason) do
    case Map.fetch(st.mons, ref) do
      :error ->
        st

      {:ok, sid} ->
        s = Map.fetch!(st.streams, sid)
        st = %{st | mons: Map.delete(st.mons, ref)}
        s = %{s | pid: nil, waiting: nil}
        st = put_stream(st, sid, s)

        cond do
          reason != :normal and not s.headers_sent ->
            Logger.error("handler for stream #{sid} crashed: #{inspect(reason)}")
            body = "internal server error\n"
            hdrs = [{":status", "500"}, {"content-type", "text/plain"}, {"content-length", "#{byte_size(body)}"}]
            {block, enc} = HPACK.encode(hdrs, st.enc)
            q = :queue.in({:data, body, true}, s.queue)

            %{st | enc: enc}
            |> emit(Frame.headers(sid, block, false, st.peer.max_frame))
            |> put_stream(sid, %{s | headers_sent: true, fin_queued: true, queue: q, queued: byte_size(body)})

          reason != :normal ->
            Logger.error("handler for stream #{sid} crashed: #{inspect(reason)}")
            stream_error(st, sid, :internal_error)

          not s.headers_sent ->
            {block, enc} = HPACK.encode([{":status", "204"}], st.enc)

            %{st | enc: enc}
            |> emit(Frame.headers(sid, block, true, st.peer.max_frame))
            |> put_stream(sid, %{s | headers_sent: true, fin_queued: true, local_done: true})
            |> maybe_close(sid)

          not s.fin_queued ->
            put_stream(st, sid, %{s | queue: :queue.in({:data, "", true}, s.queue), fin_queued: true})

          true ->
            st
        end
    end
  end

  # ----------------------------------------------------------- send side --

  # Round-robin: one frame per stream per pass until nothing can move.
  defp flush(st) do
    sids = for {sid, s} <- st.streams, not :queue.is_empty(s.queue), do: sid

    if sids == [] do
      st
    else
      {st, moved} =
        Enum.reduce(Enum.sort(sids), {st, false}, fn sid, {st, moved} ->
          {st, m} = send_one(st, sid)
          {st, moved or m}
        end)

      if moved, do: flush(st), else: st
    end
  end

  defp send_one(st, sid) do
    s = Map.fetch!(st.streams, sid)

    case :queue.peek(s.queue) do
      {:value, {:trailers, hs}} ->
        {block, enc} = HPACK.encode(hs, st.enc)
        s = %{s | queue: :queue.drop(s.queue), local_done: true}

        st =
          %{st | enc: enc}
          |> emit(Frame.headers(sid, block, true, st.peer.max_frame))
          |> put_stream(sid, s)
          |> maybe_close(sid)

        {st, true}

      {:value, {:data, data, fin}} ->
        size = byte_size(data)
        allowed = Enum.min([size, s.send_win, st.send_win, st.peer.max_frame])

        cond do
          size == 0 ->
            s = %{s | queue: :queue.drop(s.queue), local_done: fin}
            st = if fin, do: emit(st, Frame.data(sid, "", true)), else: st
            {st |> put_stream(sid, s) |> after_send(sid), true}

          allowed <= 0 ->
            {st, false}

          true ->
            <<chunk::binary-size(allowed), rest::binary>> = data
            last = rest == ""
            fin_now = last and fin

            q =
              if last,
                do: :queue.drop(s.queue),
                else: :queue.in_r({:data, rest, fin}, :queue.drop(s.queue))

            s = %{
              s
              | queue: q,
                queued: s.queued - allowed,
                send_win: s.send_win - allowed,
                local_done: fin_now
            }

            st = %{st | send_win: st.send_win - allowed} |> emit(Frame.data(sid, chunk, fin_now))
            {st |> put_stream(sid, s) |> after_send(sid), true}
        end
    end
  end

  defp after_send(st, sid) do
    s = Map.fetch!(st.streams, sid)

    st =
      if s.waiting && s.queued <= @high_water do
        send(s.waiting, {:ember_ack, sid})
        put_stream(st, sid, %{s | waiting: nil})
      else
        st
      end

    maybe_close(st, sid)
  end
end
