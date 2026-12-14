defmodule Ember.Request do
  @moduledoc """
  The handler-side API. Every request runs in its own process; the handler
  talks to the connection process with messages, so a slow handler never
  blocks other streams and a crashed one only resets its own stream.

  Request bodies arrive as messages while the handler runs (true streaming:
  `/echo` can answer before the upload finishes). Sending is flow-controlled
  end to end: `send_data/3` blocks once more than `@high_water` bytes are
  queued for this stream, until the peer's WINDOW_UPDATEs let the connection
  drain them.
  """

  defstruct [:conn, :stream_id, :method, :scheme, :authority, :path, :query, headers: [], protocol: :http2]

  @type t :: %__MODULE__{}

  def header(%__MODULE__{headers: hs}, name) do
    Enum.find_value(hs, fn {n, v} -> if n == name, do: v end)
  end

  @doc "Reads the whole request body (and any trailers)."
  def read_body(%__MODULE__{} = req, limit \\ 64 * 1024 * 1024) do
    stream_body(req, {[], 0}, fn chunk, {acc, n} ->
      if n + byte_size(chunk) > limit, do: throw(:body_too_large)
      {[acc | chunk], n + byte_size(chunk)}
    end)
    |> case do
      {{acc, _}, trailers} -> {IO.iodata_to_binary(acc), trailers}
    end
  end

  @doc "Folds over body chunks as they arrive. Returns `{acc, trailers}`."
  def stream_body(%__MODULE__{stream_id: sid} = req, acc, fun) do
    receive do
      {:ember_body, ^sid, chunk} -> stream_body(req, fun.(chunk, acc), fun)
      {:ember_body_end, ^sid, trailers} -> {acc, trailers}
    end
  end

  def send_headers(%__MODULE__{} = req, status, headers, fin? \\ false) do
    call(req, {:headers, status, headers, fin?})
  end

  def send_data(%__MODULE__{} = req, data, fin? \\ false), do: call(req, {:data, data, fin?})
  def send_trailers(%__MODULE__{} = req, headers), do: call(req, {:trailers, headers})

  @doc "Sends a complete response."
  def respond(%__MODULE__{} = req, status, headers, body) do
    body = IO.iodata_to_binary(body)
    headers = headers ++ [{"content-length", Integer.to_string(byte_size(body))}]

    if body == "" or req.method == "HEAD" do
      send_headers(req, status, headers, true)
    else
      send_headers(req, status, headers, false)
      send_data(req, body, true)
    end
  end

  # Synchronous hand-off: the connection replies once the frame is queued and
  # the stream's backlog is under its high-water mark.
  defp call(%__MODULE__{conn: conn, stream_id: sid}, op) do
    ref = Process.monitor(conn)
    send(conn, {:ember_send, sid, self(), op})

    receive do
      {:ember_ack, ^sid} ->
        Process.demonitor(ref, [:flush])
        :ok

      {:ember_closed, ^sid} ->
        Process.demonitor(ref, [:flush])
        exit(:normal)

      {:DOWN, ^ref, :process, _, _} ->
        exit(:normal)
    end
  end
end
