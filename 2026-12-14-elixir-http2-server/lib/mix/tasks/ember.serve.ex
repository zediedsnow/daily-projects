defmodule Mix.Tasks.Ember.Serve do
  @shortdoc "Runs the Ember demo server"
  @moduledoc "Usage: mix ember.serve [--port 8080]"
  use Mix.Task

  @impl true
  def run(args) do
    {opts, _, _} = OptionParser.parse(args, strict: [port: :integer, acceptors: :integer])
    Mix.Task.run("app.start")
    {:ok, _ls, port} = Ember.Server.start(port: opts[:port] || 8080, handler: Ember.Demo, acceptors: opts[:acceptors] || 16)
    IO.puts("ember listening on http://localhost:#{port} (h2c prior knowledge, h2c upgrade, HTTP/1.1)")
    Process.sleep(:infinity)
  end
end
