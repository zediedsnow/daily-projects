defmodule Ember.JSON do
  @moduledoc "Just enough JSON encoding for the demo endpoints."
  def encode(m) when is_map(m),
    do: ["{", m |> Enum.map(fn {k, v} -> [encode(to_string(k)), ":", encode(v)] end) |> Enum.intersperse(","), "}"]

  def encode(l) when is_list(l), do: ["[", l |> Enum.map(&encode/1) |> Enum.intersperse(","), "]"]
  def encode({a, b}), do: encode([a, b])
  def encode(n) when is_integer(n) or is_float(n), do: to_string(n)
  def encode(true), do: "true"
  def encode(false), do: "false"
  def encode(nil), do: "null"
  def encode(a) when is_atom(a), do: encode(Atom.to_string(a))

  def encode(s) when is_binary(s) do
    [?", for(<<c::utf8 <- s>>, do: esc(c)), ?"]
  end

  defp esc(?"), do: "\\\""
  defp esc(?\\), do: "\\\\"
  defp esc(?\n), do: "\\n"
  defp esc(?\r), do: "\\r"
  defp esc(?\t), do: "\\t"
  defp esc(c) when c < 0x20, do: :io_lib.format("\\u~4.16.0b", [c])
  defp esc(c), do: <<c::utf8>>
end
