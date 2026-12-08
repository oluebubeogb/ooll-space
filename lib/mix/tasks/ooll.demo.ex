defmodule Mix.Tasks.Ooll.Demo do
  @shortdoc "Loads optional demo data (FITTapp and friends)"
  @moduledoc """
  Loads demo users, projects, inputs, threads, Spaces and DMs.

      mix ooll.demo

  In production use `bin/ooll rpc "Ooll.Release.seed_demo()"` instead.
  """
  use Mix.Task

  @impl true
  def run(_args) do
    Mix.Task.run("app.start")
    Code.eval_file("priv/repo/demo_seeds.exs")
  end
end
