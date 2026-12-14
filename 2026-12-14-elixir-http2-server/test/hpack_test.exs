defmodule Ember.HPACKTest do
  use ExUnit.Case, async: true
  alias Ember.{HPACK, Huffman}

  defp hex(s), do: s |> String.replace(~r/\s/, "") |> Base.decode16!(case: :lower)
  defp bin(io), do: IO.iodata_to_binary(io)

  # RFC 7541 Appendix C.1: integer representation examples
  test "C.1 integers" do
    assert bin(HPACK.encode_int(10, 5, 0)) == <<0b01010>>
    assert bin(HPACK.encode_int(1337, 5, 0)) == <<31, 0b10011010, 0b00001010>>
    assert bin(HPACK.encode_int(42, 8, 0)) == <<42>>
    assert {:ok, 1337, ""} = HPACK.decode_int(31, 5, <<0b10011010, 0b00001010>>)
  end

  @c3 [
    {[{":method", "GET"}, {":scheme", "http"}, {":path", "/"}, {":authority", "www.example.com"}],
     "828684410f7777772e6578616d706c652e636f6d"},
    {[{":method", "GET"}, {":scheme", "http"}, {":path", "/"}, {":authority", "www.example.com"},
      {"cache-control", "no-cache"}], "828684be58086e6f2d6361636865"},
    {[{":method", "GET"}, {":scheme", "https"}, {":path", "/index.html"}, {":authority", "www.example.com"},
      {"custom-key", "custom-value"}], "828785bf400a637573746f6d2d6b65790c637573746f6d2d76616c7565"}
  ]

  @c4 [
    "828684418cf1e3c2e5f23a6ba0ab90f4ff",
    "828684be5886a8eb10649cbf",
    "828785bf408825a849e95ba97d7f8925a849e95bb8e8b4bf"
  ]

  test "C.3 requests without Huffman: exact bytes and decode" do
    {_, _} =
      Enum.reduce(@c3, {HPACK.new_encoder(huffman: :never), HPACK.new_decoder()}, fn {hs, want}, {e, d} ->
        {out, e} = HPACK.encode(hs, e)
        assert bin(out) == hex(want)
        {:ok, ^hs, d} = HPACK.decode(hex(want), d)
        {e, d}
      end)
  end

  test "C.4 requests with Huffman: exact bytes and decode" do
    Enum.zip(@c3, @c4)
    |> Enum.reduce({HPACK.new_encoder(huffman: :always), HPACK.new_decoder()}, fn {{hs, _}, want}, {e, d} ->
      {out, e} = HPACK.encode(hs, e)
      assert bin(out) == hex(want)
      {:ok, ^hs, d} = HPACK.decode(hex(want), d)
      {e, d}
    end)
  end

  test "C.5 responses with eviction (table size 256)" do
    r1 = [{":status", "302"}, {"cache-control", "private"}, {"date", "Mon, 21 Oct 2013 20:13:21 GMT"},
          {"location", "https://www.example.com"}]
    r2 = [{":status", "307"}, {"cache-control", "private"}, {"date", "Mon, 21 Oct 2013 20:13:21 GMT"},
          {"location", "https://www.example.com"}]
    r3 = [{":status", "200"}, {"cache-control", "private"}, {"date", "Mon, 21 Oct 2013 20:13:22 GMT"},
          {"location", "https://www.example.com"}, {"content-encoding", "gzip"},
          {"set-cookie", "foo=ASDJKHQKBZXOQWEOPIUAXQWEOIU; max-age=3600; version=1"}]
    w1 = "4803333032580770726976617465611d4d6f6e2c203231204f637420323031332032303a31333a323120474d546e1768747470733a2f2f7777772e6578616d706c652e636f6d"
    w2 = "4803333037c1c0bf"
    w3 = "88c1611d4d6f6e2c203231204f637420323031332032303a31333a323220474d54c05a04677a69707738" <>
         "666f6f3d4153444a4b48514b425a584f5157454f50495541585157454f49553b206d61782d6167653d333630303b2076657273696f6e3d31"
    e = %{HPACK.new_encoder(huffman: :never, max: 256) | pending: nil}
    d = HPACK.new_decoder(256)
    {o1, e} = HPACK.encode(r1, e)
    {o2, e} = HPACK.encode(r2, e)
    {o3, _e} = HPACK.encode(r3, e)
    assert bin(o1) == hex(w1)
    assert bin(o2) == hex(w2)
    assert bin(o3) == hex(w3)
    {:ok, ^r1, d} = HPACK.decode(hex(w1), d)
    {:ok, ^r2, d} = HPACK.decode(hex(w2), d)
    {:ok, ^r3, d} = HPACK.decode(hex(w3), d)
    # after C.5.3 the table holds exactly these three entries (215 bytes)
    assert d.table.size == 215
    assert d.table.count == 3
  end

  test "Huffman code is the RFC table (spot checks) and round-trips every byte" do
    assert Huffman.code(?0) == {0x0, 5}
    assert Huffman.code(?a) == {0x3, 5}
    assert Huffman.code(?A) == {0x21, 6}
    assert Huffman.code(0) == {0x1FF8, 13}
    assert Huffman.code(256) == {0x3FFFFFFF, 30}
    all = :binary.list_to_bin(Enum.to_list(0..255))
    assert {:ok, ^all} = Huffman.decode(Huffman.encode(all))
    assert Huffman.encoded_size(all) == byte_size(Huffman.encode(all))
  end

  test "Huffman rejects EOS, long padding and zero padding" do
    assert {:error, _} = Huffman.decode(<<0xFF, 0xFF, 0xFF, 0xFF>>)
    assert {:error, _} = Huffman.decode(<<0x1F, 0xFF>>)
    assert {:error, _} = Huffman.decode(<<0x18>>)
    assert {:ok, "a"} = Huffman.decode(<<0x1F>>)
  end

  test "decoder errors" do
    d = HPACK.new_decoder()
    assert {:error, _} = HPACK.decode(<<0x80>>, d)
    assert {:error, _} = HPACK.decode(<<0xBE>>, d)
    assert {:error, _} = HPACK.decode(<<0x82, 0x20>>, d)
    assert {:error, _} = HPACK.decode(<<0x3F, 0xE2, 0x1F>>, d)
    assert {:error, _} = HPACK.decode(<<0x82, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x7F>>, d)
    assert {:error, _} = HPACK.decode(<<0x40, 0x0A, "abc">>, d)
  end

  test "size updates: minimum then final, applied before the next block" do
    e = HPACK.new_encoder() |> HPACK.set_max_size(0) |> HPACK.set_max_size(1000)
    {out, e} = HPACK.encode([{"x-a", "1"}], e)
    <<0x20, 0x3F, rest::binary>> = bin(out)
    assert {:ok, 1000, _} = HPACK.decode_int(31, 5, rest)
    {out2, _} = HPACK.encode([{"x-a", "1"}], e)
    assert bin(out2) == <<0xBE>>
  end

  test "sensitive fields are never indexed" do
    e = HPACK.new_encoder()
    {o1, e} = HPACK.encode([{"authorization", "secret", :sensitive}], e)
    {o2, _} = HPACK.encode([{"authorization", "secret", :sensitive}], e)
    assert bin(o1) == bin(o2)
    <<0x1F, _::binary>> = bin(o1)
    assert e.table.count == 0
  end
end
