defmodule Ooll.Repo do
  use Ecto.Repo,
    otp_app: :ooll,
    adapter: Ecto.Adapters.Postgres
end
