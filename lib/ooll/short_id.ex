defmodule Ooll.ShortId do
  @moduledoc """
  8-character lowercase alphanumeric ids for inputs, e.g. `98ueh2xw`.

  Every id contains at least one digit and one letter, so a short id can never
  collide with a word-only app path such as `/spaces` or `/settings`. App paths
  are also listed in `reserved/0` and checked by the router fallback.
  """
  @alphabet ~c"abcdefghijklmnopqrstuvwxyz0123456789"
  @length 8

  @reserved ~w(spaces messages settings discover trending genres projects inputs notifications
    teams saved search admin health uploads assets fonts images users auth investors)

  def reserved, do: @reserved

  def generate do
    bytes = :crypto.strong_rand_bytes(@length)
    id = for <<b <- bytes>>, into: "", do: <<Enum.at(@alphabet, rem(b, 36))>>
    if valid?(id), do: id, else: generate()
  end

  def valid?(id) when is_binary(id) do
    String.match?(id, ~r/^[a-z0-9]{8}$/) and String.match?(id, ~r/[0-9]/) and
      String.match?(id, ~r/[a-z]/) and id not in @reserved
  end

  def valid?(_), do: false
end
