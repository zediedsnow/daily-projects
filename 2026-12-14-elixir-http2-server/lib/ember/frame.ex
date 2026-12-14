defmodule Ember.Frame do
  @moduledoc """
  HTTP/2 frame layer (RFC 9113 §4 and §6): splitting a byte stream into
  frames and serialising outgoing frames. Payload semantics live in
  `Ember.Connection`.
  """
  import Bitwise

  @types %{
    0x0 => :data,
    0x1 => :headers,
    0x2 => :priority,
    0x3 => :rst_stream,
    0x4 => :settings,
    0x5 => :push_promise,
    0x6 => :ping,
    0x7 => :goaway,
    0x8 => :window_update,
    0x9 => :continuation
  }
  @codes Map.new(@types, fn {k, v} -> {v, k} end)

  @errors %{
    no_error: 0x0,
    protocol_error: 0x1,
    internal_error: 0x2,
    flow_control_error: 0x3,
    settings_timeout: 0x4,
    stream_closed: 0x5,
    frame_size_error: 0x6,
    refused_stream: 0x7,
    cancel: 0x8,
    compression_error: 0x9,
    connect_error: 0xA,
    enhance_your_calm: 0xB,
    inadequate_security: 0xC,
    http_1_1_required: 0xD
  }
  @error_names Map.new(@errors, fn {k, v} -> {v, k} end)

  # flags
  def end_stream, do: 0x1
  def ack, do: 0x1
  def end_headers, do: 0x4
  def padded, do: 0x8
  def priority, do: 0x20

  def error_code(name), do: Map.fetch!(@errors, name)
  def error_name(code), do: Map.get(@error_names, code, {:unknown, code})

  @doc """
  Parses one frame from `buf`. Returns `{:ok, {type, flags, stream_id,
  payload}, rest}`, `:more` when the frame is incomplete, or
  `{:error, :frame_size_error, header}` when the declared length exceeds
  `max_size` (checked as soon as the 9-byte header is available, so an
  oversized frame is rejected without buffering it). Unknown frame types come
  back as `{:unknown, code}` and must be ignored by the caller.
  """
  def parse(<<len::24, type::8, flags::8, _r::1, sid::31, rest::binary>>, max_size) do
    cond do
      len > max_size ->
        {:error, :frame_size_error, {Map.get(@types, type, {:unknown, type}), flags, sid}}

      byte_size(rest) < len ->
        :more

      true ->
        <<payload::binary-size(len), rest::binary>> = rest
        {:ok, {Map.get(@types, type, {:unknown, type}), flags, sid, payload}, rest}
    end
  end

  def parse(_buf, _max), do: :more

  @doc "Serialises a frame header + payload as iodata."
  def build(type, flags, sid, payload) do
    len = IO.iodata_length(payload)
    [<<len::24, Map.fetch!(@codes, type)::8, flags::8, 0::1, sid::31>> | payload]
  end

  def settings(list) do
    build(:settings, 0, 0, for({id, v} <- list, do: <<id::16, v::32>>))
  end

  def settings_ack, do: build(:settings, ack(), 0, [])
  def ping_ack(data), do: build(:ping, ack(), 0, data)
  def window_update(sid, inc), do: build(:window_update, 0, sid, <<0::1, inc::31>>)
  def rst_stream(sid, err), do: build(:rst_stream, 0, sid, <<error_code(err)::32>>)

  def goaway(last_sid, err, debug \\ "") do
    build(:goaway, 0, 0, [<<0::1, last_sid::31, error_code(err)::32>>, debug])
  end

  def data(sid, payload, fin?), do: build(:data, if(fin?, do: end_stream(), else: 0), sid, payload)

  @doc """
  Header block → HEADERS frame plus as many CONTINUATION frames as
  `max_frame` requires.
  """
  def headers(sid, block, fin?, max_frame) do
    block = IO.iodata_to_binary(block)
    es = if fin?, do: end_stream(), else: 0

    if byte_size(block) <= max_frame do
      build(:headers, es ||| end_headers(), sid, block)
    else
      <<first::binary-size(max_frame), rest::binary>> = block
      [build(:headers, es, sid, first) | continuations(sid, rest, max_frame)]
    end
  end

  defp continuations(sid, block, max) when byte_size(block) <= max,
    do: [build(:continuation, end_headers(), sid, block)]

  defp continuations(sid, block, max) do
    <<chunk::binary-size(max), rest::binary>> = block
    [build(:continuation, 0, sid, chunk) | continuations(sid, rest, max)]
  end

  @doc "Strips padding (§6.1); returns `{:ok, data}` or `:error` if Pad Length is too large."
  def unpad(flags, payload) do
    if (flags &&& padded()) != 0 do
      case payload do
        <<pad, rest::binary>> when pad <= byte_size(rest) ->
          {:ok, binary_part(rest, 0, byte_size(rest) - pad)}

        _ ->
          :error
      end
    else
      {:ok, payload}
    end
  end
end
