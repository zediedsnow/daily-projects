# Driven by tools/hpack_diff.py: reads a case file, writes one result line per
# E/D/M line.  C <size> <mode>   new connection (encoder+decoder)
#            E <name>:<value>[:s] ...   encode a header list
#            D <hex>                    decode a block on the connection
#            M <hex> <hex>              fresh decoder: decode a priming block, then a (mutated) block
alias Ember.HPACK
[inp, outp] = System.argv()
out = File.open!(outp, [:write, :binary, {:delayed_write, 1_000_000, 100}])
hx = &Base.decode16!(&1, case: :lower)
enc_h = fn hs -> Enum.map_join(hs, " ", fn {n, v} -> Base.encode16(n, case: :lower) <> ":" <> Base.encode16(v, case: :lower) end) end

inp
|> File.stream!()
|> Enum.reduce(nil, fn line, st ->
  case String.split(String.trim_trailing(line, "\n"), " ") do
    ["C", size, mode] ->
      size = String.to_integer(size)
      e = HPACK.new_encoder(huffman: String.to_atom(mode))
      e = if size != 4096, do: HPACK.set_max_size(e, size), else: e
      {e, HPACK.new_decoder(4096)}

    ["R", size] ->
      {e, d} = st
      {HPACK.set_max_size(e, String.to_integer(size)), d}

    ["E" | fields] ->
      {e, d} = st
      hs =
        Enum.map(fields, fn f ->
          case String.split(f, ":") do
            [n, v] -> {hx.(n), hx.(v)}
            [n, v, "s"] -> {hx.(n), hx.(v), :sensitive}
          end
        end)
      {block, e} = HPACK.encode(hs, e)
      IO.binwrite(out, Base.encode16(IO.iodata_to_binary(block), case: :lower) <> "\n")
      {e, d}

    ["D", h] ->
      {e, d} = st
      case HPACK.decode(hx.(h), d) do
        {:ok, hs, d} -> IO.binwrite(out, "OK " <> enc_h.(hs) <> "\n"); {e, d}
        {:error, r} -> IO.binwrite(out, "ERR #{inspect(r)}\n"); {e, d}
      end

    ["M", prime, h] ->
      {:ok, _, d} = HPACK.decode(hx.(prime), HPACK.new_decoder(4096))
      case HPACK.decode(hx.(h), d) do
        {:ok, hs, _} -> IO.binwrite(out, "OK " <> enc_h.(hs) <> "\n")
        {:error, r} -> IO.binwrite(out, "ERR #{inspect(r)}\n")
      end
      st
  end
end)

File.close(out)
