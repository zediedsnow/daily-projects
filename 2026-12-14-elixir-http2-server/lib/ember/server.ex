defmodule Ember.Server do
  @moduledoc """
  TCP listener with a pool of acceptor processes. Every accepted socket gets
  its own connection process, which sniffs the first bytes: the HTTP/2
  connection preface selects HTTP/2 ("prior knowledge"), anything that looks
  like an HTTP/1.x request line goes to `Ember.HTTP1` (which can upgrade to
  h2c).
  """
  require Logger

  def start(opts) do
    port = Keyword.get(opts, :port, 8080)
    handler = Keyword.fetch!(opts, :handler)
    acceptors = Keyword.get(opts, :acceptors, 16)

    {:ok, ls} =
      :gen_tcp.listen(port, [
        :binary,
        packet: :raw,
        active: false,
        reuseaddr: true,
        nodelay: true,
        backlog: 1024,
        send_timeout: 30_000
      ])

    {:ok, port} = :inet.port(ls)
    for _ <- 1..acceptors, do: spawn_link(fn -> accept_loop(ls, handler) end)
    {:ok, ls, port}
  end

  defp accept_loop(ls, handler) do
    case :gen_tcp.accept(ls) do
      {:ok, sock} ->
        pid = spawn(fn -> receive(do: (:go -> Ember.Connection.serve(sock, handler))) end)

        case :gen_tcp.controlling_process(sock, pid) do
          :ok -> send(pid, :go)
          _ -> Process.exit(pid, :kill)
        end

        accept_loop(ls, handler)

      {:error, :closed} ->
        :ok

      {:error, reason} ->
        Logger.warning("accept failed: #{inspect(reason)}")
        accept_loop(ls, handler)
    end
  end
end
