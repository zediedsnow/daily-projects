defmodule Ember.HPACK do
  @moduledoc """
  HPACK header compression (RFC 7541): prefix integers, the static table, a
  size-bounded FIFO dynamic table, Huffman string literals, and dynamic table
  size updates.

  The encoder and the decoder are plain immutable values that the connection
  threads through; one of each lives per HTTP/2 connection.

  Encoder options:

    * `huffman: :shortest` (default) Huffman-codes a literal only when that is
      strictly shorter; `:always` and `:never` force a choice.
    * a header given as `{name, value, :sensitive}` is emitted as a
      never-indexed literal (RFC 7541 §7.1.3), for things like cookies or
      authorization tokens that must not enter any compression context.

  With `huffman: :always` the indexing strategy is the classic one (full match
  → indexed field; name match → literal with incremental indexing on that
  name; otherwise literal with incremental indexing), which reproduces the
  byte sequences of RFC 7541 Appendix C.
  """
  import Bitwise
  alias Ember.Huffman

  @static [
    {":authority", ""},
    {":method", "GET"},
    {":method", "POST"},
    {":path", "/"},
    {":path", "/index.html"},
    {":scheme", "http"},
    {":scheme", "https"},
    {":status", "200"},
    {":status", "204"},
    {":status", "206"},
    {":status", "304"},
    {":status", "400"},
    {":status", "404"},
    {":status", "500"},
    {"accept-charset", ""},
    {"accept-encoding", "gzip, deflate"},
    {"accept-language", ""},
    {"accept-ranges", ""},
    {"accept", ""},
    {"access-control-allow-origin", ""},
    {"age", ""},
    {"allow", ""},
    {"authorization", ""},
    {"cache-control", ""},
    {"content-disposition", ""},
    {"content-encoding", ""},
    {"content-language", ""},
    {"content-length", ""},
    {"content-location", ""},
    {"content-range", ""},
    {"content-type", ""},
    {"cookie", ""},
    {"date", ""},
    {"etag", ""},
    {"expect", ""},
    {"expires", ""},
    {"from", ""},
    {"host", ""},
    {"if-match", ""},
    {"if-modified-since", ""},
    {"if-none-match", ""},
    {"if-range", ""},
    {"if-unmodified-since", ""},
    {"last-modified", ""},
    {"link", ""},
    {"location", ""},
    {"max-forwards", ""},
    {"proxy-authenticate", ""},
    {"proxy-authorization", ""},
    {"range", ""},
    {"referer", ""},
    {"refresh", ""},
    {"retry-after", ""},
    {"server", ""},
    {"set-cookie", ""},
    {"strict-transport-security", ""},
    {"transfer-encoding", ""},
    {"user-agent", ""},
    {"vary", ""},
    {"via", ""},
    {"www-authenticate", ""}
  ]
  @static_len length(@static)
  @static_t List.to_tuple(@static)
  @static_full @static |> Enum.with_index(1) |> Enum.reverse() |> Map.new(fn {nv, i} -> {nv, i} end)
  @static_name @static
               |> Enum.with_index(1)
               |> Enum.reverse()
               |> Map.new(fn {{n, _}, i} -> {n, i} end)

  def static_table, do: @static

  # ---------------------------------------------------------------- table --

  defmodule Table do
    @moduledoc false
    # entries: newest first. size: RFC 7541 §4.1 size (name + value + 32).
    defstruct entries: [], count: 0, size: 0, max: 4096
  end

  def entry_size(n, v), do: byte_size(n) + byte_size(v) + 32

  defp table_add(%Table{} = t, n, v) do
    s = entry_size(n, v)

    if s > t.max do
      # §4.4: an entry larger than the table empties it and is not added.
      %{t | entries: [], count: 0, size: 0}
    else
      evict(%{t | entries: [{n, v} | t.entries], count: t.count + 1, size: t.size + s})
    end
  end

  defp evict(%Table{size: size, max: max} = t) when size <= max, do: t

  defp evict(%Table{} = t) do
    # walk newest→oldest keeping entries while they fit
    {kept, count, size} =
      Enum.reduce_while(t.entries, {[], 0, 0}, fn {n, v} = e, {acc, c, sz} ->
        s2 = sz + entry_size(n, v)
        if s2 <= t.max, do: {:cont, {[e | acc], c + 1, s2}}, else: {:halt, {acc, c, sz}}
      end)

    %{t | entries: Enum.reverse(kept), count: count, size: size}
  end

  defp table_resize(%Table{} = t, max), do: evict(%{t | max: max})

  defp lookup(_t, 0), do: :error
  defp lookup(_t, i) when i <= @static_len, do: {:ok, elem(@static_t, i - 1)}

  defp lookup(%Table{} = t, i) do
    j = i - @static_len - 1
    if j < t.count, do: {:ok, Enum.at(t.entries, j)}, else: :error
  end

  # -------------------------------------------------------------- integers --

  @doc "Encodes `i` with an N-bit prefix; `high` holds the bits above the prefix."
  def encode_int(i, n, high) do
    max = (1 <<< n) - 1
    if i < max, do: <<high ||| i>>, else: [<<high ||| max>> | cont_int(i - max)]
  end

  defp cont_int(i) when i < 128, do: [<<i>>]
  defp cont_int(i), do: [<<128 ||| (i &&& 127)>> | cont_int(i >>> 7)]

  @int_limit (1 <<< 31) - 1

  @doc false
  def decode_int(prefix, n, rest) do
    max = (1 <<< n) - 1
    if prefix < max, do: {:ok, prefix, rest}, else: dec_cont(rest, max, 0)
  end

  defp dec_cont(<<1::1, b::7, rest::binary>>, acc, shift) when shift <= 28,
    do: dec_cont(rest, acc + (b <<< shift), shift + 7)

  defp dec_cont(<<0::1, b::7, rest::binary>>, acc, shift) when shift <= 28 do
    v = acc + (b <<< shift)
    if v > @int_limit, do: {:error, :integer_overflow}, else: {:ok, v, rest}
  end

  defp dec_cont(<<>>, _, _), do: {:error, :truncated_integer}
  defp dec_cont(_, _, _), do: {:error, :integer_overflow}

  # --------------------------------------------------------------- decoder --

  defmodule Decoder do
    @moduledoc false
    # max_allowed: the SETTINGS_HEADER_TABLE_SIZE we advertised (upper bound
    # for size updates the peer may send).
    defstruct table: %Ember.HPACK.Table{}, max_allowed: 4096
  end

  def new_decoder(max \\ 4096), do: %Decoder{table: %Table{max: max}, max_allowed: max}

  @doc """
  Decodes one complete header block. Returns `{:ok, headers, decoder}` or
  `{:error, reason}`; any error is a connection-level COMPRESSION_ERROR.
  `max_list` bounds the decoded header list size (§4.1 accounting).
  """
  def decode(block, %Decoder{} = d, max_list \\ :infinity) do
    dec_block(block, d, [], 0, max_list, true)
  end

  defp dec_block(<<>>, d, acc, _, _, _), do: {:ok, Enum.reverse(acc), d}

  # indexed header field: 1xxxxxxx
  defp dec_block(<<1::1, p::7, rest::binary>>, d, acc, sz, ml, _first) do
    with {:ok, i, rest} <- decode_int(p, 7, rest),
         {:ok, {n, v}} <- lookup_or_err(d.table, i) do
      push(rest, d, {n, v}, acc, sz, ml)
    end
  end

  # literal with incremental indexing: 01xxxxxx
  defp dec_block(<<0::1, 1::1, p::6, rest::binary>>, d, acc, sz, ml, _first) do
    with {:ok, n, v, rest} <- dec_literal(p, 6, rest, d.table) do
      push(rest, %{d | table: table_add(d.table, n, v)}, {n, v}, acc, sz, ml)
    end
  end

  # dynamic table size update: 001xxxxx — only before the first field
  defp dec_block(<<0::2, 1::1, p::5, rest::binary>>, d, acc, sz, ml, first) do
    with {:ok, size, rest} <- decode_int(p, 5, rest) do
      cond do
        not first -> {:error, :size_update_not_at_start}
        size > d.max_allowed -> {:error, :size_update_too_large}
        true -> dec_block(rest, %{d | table: table_resize(d.table, size)}, acc, sz, ml, true)
      end
    end
  end

  # literal without indexing (0000xxxx) / never indexed (0001xxxx)
  defp dec_block(<<0::3, _never::1, p::4, rest::binary>>, d, acc, sz, ml, _first) do
    with {:ok, n, v, rest} <- dec_literal(p, 4, rest, d.table) do
      push(rest, d, {n, v}, acc, sz, ml)
    end
  end

  defp push(rest, d, {n, v} = h, acc, sz, ml) do
    sz = sz + entry_size(n, v)
    if ml != :infinity and sz > ml, do: {:error, :header_list_too_large}, else: dec_block(rest, d, [h | acc], sz, ml, false)
  end

  defp lookup_or_err(t, i) do
    case lookup(t, i) do
      {:ok, e} -> {:ok, e}
      :error -> {:error, {:bad_index, i}}
    end
  end

  defp dec_literal(0, _n, rest, _t) do
    with {:ok, name, rest} <- dec_string(rest),
         {:ok, value, rest} <- dec_string(rest),
         do: {:ok, name, value, rest}
  end

  defp dec_literal(p, n, rest, t) do
    with {:ok, i, rest} <- decode_int(p, n, rest),
         {:ok, {name, _}} <- lookup_or_err(t, i),
         {:ok, value, rest} <- dec_string(rest),
         do: {:ok, name, value, rest}
  end

  defp dec_string(<<h::1, p::7, rest::binary>>) do
    with {:ok, len, rest} <- decode_int(p, 7, rest) do
      case rest do
        <<s::binary-size(len), rest::binary>> ->
          if h == 1 do
            with {:ok, s} <- Huffman.decode(s), do: {:ok, s, rest}
          else
            {:ok, s, rest}
          end

        _ ->
          {:error, :truncated_string}
      end
    end
  end

  defp dec_string(<<>>), do: {:error, :truncated_string}

  # --------------------------------------------------------------- encoder --

  defmodule Encoder do
    @moduledoc false
    # pending: nil or {min_seen, final} size updates to emit (§4.2)
    defstruct table: %Ember.HPACK.Table{}, pending: nil, huffman: :shortest
  end

  def new_encoder(opts \\ []) do
    %Encoder{huffman: Keyword.get(opts, :huffman, :shortest), table: %Table{max: Keyword.get(opts, :max, 4096)}}
  end

  @doc """
  Changes the encoder's table size (for example after the peer's
  SETTINGS_HEADER_TABLE_SIZE). The next block starts with the required size
  update(s): the smallest size seen since the last block, then the final one.
  """
  def set_max_size(%Encoder{} = e, size) do
    pending =
      case e.pending do
        nil -> {size, size}
        {mn, _} -> {min(mn, size), size}
      end

    %{e | table: table_resize(e.table, size), pending: pending}
  end

  @doc "Encodes a header list into iodata, returning `{iodata, encoder}`."
  def encode(headers, %Encoder{} = e) do
    prefix =
      case e.pending do
        nil -> []
        {mn, fin} when mn < fin -> [encode_int(mn, 5, 0x20), encode_int(fin, 5, 0x20)]
        {_, fin} -> [encode_int(fin, 5, 0x20)]
      end

    {out, e} =
      Enum.reduce(headers, {[], %{e | pending: nil}}, fn h, {acc, e} ->
        {bytes, e} = enc_field(h, e)
        {[acc | bytes], e}
      end)

    {[prefix | out], e}
  end

  defp enc_field({n, v, :sensitive}, e) do
    # never indexed (0001xxxx); the name may still be referenced by index
    case search(e.table, n, v) do
      {_, i} -> {[encode_int(i, 4, 0x10), enc_str(v, e)], e}
      nil -> {[<<0x10>>, enc_str(n, e), enc_str(v, e)], e}
    end
  end

  defp enc_field({n, v}, e) do
    case search(e.table, n, v) do
      {:full, i} ->
        {encode_int(i, 7, 0x80), e}

      {:name, i} ->
        {[encode_int(i, 6, 0x40), enc_str(v, e)], %{e | table: table_add(e.table, n, v)}}

      nil ->
        {[<<0x40>>, enc_str(n, e), enc_str(v, e)], %{e | table: table_add(e.table, n, v)}}
    end
  end

  # Returns {:full, index} | {:name, index} | nil. Static table first, then
  # the dynamic table newest→oldest; a full match anywhere beats a name match.
  defp search(t, n, v) do
    case Map.fetch(@static_full, {n, v}) do
      {:ok, i} ->
        {:full, i}

      :error ->
        partial = with {:ok, i} <- Map.fetch(@static_name, n), do: {:name, i}, else: (_ -> nil)
        dyn_search(t.entries, n, v, @static_len + 1, partial)
    end
  end

  defp dyn_search([], _n, _v, _i, partial), do: partial
  defp dyn_search([{n, v} | _], n, v, i, _), do: {:full, i}
  defp dyn_search([{n, _} | rest], n, v, i, nil), do: dyn_search(rest, n, v, i + 1, {:name, i})
  defp dyn_search([_ | rest], n, v, i, p), do: dyn_search(rest, n, v, i + 1, p)

  defp enc_str(s, %Encoder{huffman: mode}) do
    huff? =
      case mode do
        :always -> true
        :never -> false
        :shortest -> Huffman.encoded_size(s) < byte_size(s)
      end

    if huff? do
      h = Huffman.encode(s)
      [encode_int(byte_size(h), 7, 0x80), h]
    else
      [encode_int(byte_size(s), 7, 0), s]
    end
  end
end
