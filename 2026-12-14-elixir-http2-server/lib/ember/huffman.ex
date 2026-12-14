defmodule Ember.Huffman do
  @moduledoc """
  The HPACK static Huffman code (RFC 7541, Appendix B).

  The code is canonical, so only the 257 code *lengths* are stored here; the
  code words themselves are rebuilt at compile time the same way DEFLATE does
  (sort by (length, symbol), count upwards, shift left when the length grows).

  Decoding uses the canonical-code trick: a 30-bit, left-justified window of
  the input is compared against one "limit" per code length, which identifies
  the length of the next code word without walking a tree bit by bit.
  """
  import Bitwise

  @lengths [
    13, 23, 28, 28, 28, 28, 28, 28, 28, 24, 30, 28, 28, 30, 28, 28,
    28, 28, 28, 28, 28, 28, 30, 28, 28, 28, 28, 28, 28, 28, 28, 28,
    6, 10, 10, 12, 13, 6, 8, 11, 10, 10, 8, 11, 8, 6, 6, 6,
    5, 5, 5, 6, 6, 6, 6, 6, 6, 6, 7, 8, 15, 6, 12, 10,
    13, 6, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7,
    7, 7, 7, 7, 7, 7, 7, 7, 8, 7, 8, 13, 19, 13, 14, 6,
    15, 5, 6, 5, 6, 5, 6, 6, 6, 5, 7, 7, 6, 6, 6, 5,
    6, 7, 6, 5, 5, 6, 7, 7, 7, 7, 7, 15, 11, 14, 13, 28,
    20, 22, 20, 20, 22, 22, 22, 23, 22, 23, 23, 23, 23, 23, 24, 23,
    24, 24, 22, 23, 24, 23, 23, 23, 23, 21, 22, 23, 22, 23, 23, 24,
    22, 21, 20, 22, 22, 23, 23, 21, 23, 22, 22, 24, 21, 22, 23, 23,
    21, 21, 22, 21, 23, 22, 23, 23, 20, 22, 22, 22, 23, 22, 22, 23,
    26, 26, 20, 19, 22, 23, 22, 25, 26, 26, 26, 27, 27, 26, 24, 25,
    19, 21, 26, 27, 27, 26, 27, 24, 21, 21, 26, 26, 28, 27, 27, 27,
    20, 24, 20, 21, 22, 21, 21, 23, 22, 22, 25, 25, 24, 24, 26, 23,
    26, 27, 26, 26, 27, 27, 27, 27, 27, 28, 27, 27, 27, 27, 27, 26,
    30
  ]

  @lengths_t List.to_tuple(@lengths)
  @max_len 30
  @eos 256

  # --- canonical code construction (compile time) --------------------------
  @sorted @lengths |> Enum.with_index() |> Enum.sort_by(fn {l, s} -> {l, s} end)

  {codes, _, _} =
    Enum.reduce(@sorted, {%{}, -1, 0}, fn {len, sym}, {acc, code, prev_len} ->
      code = (code + 1) <<< (len - prev_len)
      {Map.put(acc, sym, {code, len}), code, len}
    end)

  @codes codes
  # encode table: tuple indexed by byte -> bitstring
  @enc_table List.to_tuple(for s <- 0..255, do: (fn {c, l} -> <<c::size(l)>> end).(codes[s]))

  # per length: {length, limit (left justified, exclusive), first_code, offset}
  @by_len (
            groups = Enum.group_by(@sorted, fn {l, _} -> l end)

            {rows, _} =
              groups
              |> Enum.sort()
              |> Enum.map_reduce(0, fn {len, members}, offset ->
                syms = Enum.map(members, fn {_, s} -> s end)
                first = elem(codes[hd(syms)], 0)
                count = length(syms)
                limit = (first + count) <<< (@max_len - len)
                {{len, limit, first, offset}, offset + count}
              end)

            rows
          )
  @symbols List.to_tuple(Enum.map(@sorted, fn {_, s} -> s end))

  @doc "Returns the code word for a symbol as `{code, bit_length}` (for tests)."
  def code(sym), do: Map.fetch!(@codes, sym)

  @doc "Number of bytes `data` occupies once Huffman-coded."
  def encoded_size(data), do: div(bit_count(data, 0) + 7, 8)

  defp bit_count(<<b, rest::binary>>, acc), do: bit_count(rest, acc + elem(@lengths_t, b))
  defp bit_count(<<>>, acc), do: acc

  @doc "Huffman-encodes a binary, padding the last byte with the EOS prefix (1-bits)."
  def encode(data) do
    bits = for <<b <- data>>, into: <<>>, do: elem(@enc_table, b)

    case rem(bit_size(bits), 8) do
      0 -> bits
      r -> <<bits::bitstring, (1 <<< (8 - r)) - 1::size(8 - r)>>
    end
  end

  @doc """
  Decodes a Huffman string. Fails (RFC 7541 §5.2) if the string contains the
  EOS symbol, if the padding is longer than 7 bits, or if the padding is not
  the most-significant bits of EOS (all ones).
  """
  def decode(bin), do: dec(bin, [])

  defp dec(bits, acc) when bit_size(bits) == 0, do: {:ok, IO.iodata_to_binary(Enum.reverse(acc))}

  defp dec(bits, acc) do
    n = bit_size(bits)

    if n < 8 and all_ones?(bits, n) do
      {:ok, IO.iodata_to_binary(Enum.reverse(acc))}
    else
      window =
        if n >= @max_len do
          <<w::size(@max_len), _::bitstring>> = bits
          w
        else
          <<w::size(n)>> = bits
          (w <<< (@max_len - n)) ||| (1 <<< (@max_len - n)) - 1
        end

      {len, _limit, first, offset} = Enum.find(@by_len, fn {_, limit, _, _} -> window < limit end)

      cond do
        len > n ->
          {:error, :bad_padding}

        true ->
          sym = elem(@symbols, offset + (window >>> (@max_len - len)) - first)

          if sym == @eos do
            {:error, :eos_in_string}
          else
            <<_::size(len), rest::bitstring>> = bits
            dec(rest, [sym | acc])
          end
      end
    end
  end

  defp all_ones?(bits, n) do
    <<v::size(n)>> = bits
    v == (1 <<< n) - 1
  end
end
