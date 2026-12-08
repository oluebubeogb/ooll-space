defmodule Ooll.Phone do
  @moduledoc """
  Phone number verification via Termii OTP (https://developers.termii.com).
  Disabled by default; set TERMII_ENABLED=true and TERMII_API_KEY to turn it on.
  This is the seam: `send_otp/1` returns a pin_id, `verify_otp/2` checks the code
  and marks the user's phone as confirmed.
  """
  alias Ooll.Repo
  alias Ooll.Accounts.User

  def enabled?, do: cfg()[:enabled] == true and cfg()[:api_key] not in [nil, ""]

  @doc "Normalise to international format without '+', e.g. 2348012345678."
  def normalize("+" <> rest), do: normalize(rest)
  def normalize("0" <> rest) when byte_size(rest) == 10, do: "234" <> rest
  def normalize(n) when is_binary(n), do: String.replace(n, ~r/\D/, "")

  def send_otp(phone) do
    if enabled?() do
      body = %{
        api_key: cfg()[:api_key],
        message_type: "NUMERIC",
        to: normalize(phone),
        from: cfg()[:sender_id],
        channel: "dnd",
        pin_attempts: 3,
        pin_time_to_live: 10,
        pin_length: 6,
        pin_placeholder: "< 1234 >",
        message_text: "Your ooll.space code is < 1234 >. It expires in 10 minutes.",
        pin_type: "NUMERIC"
      }

      case Req.post(cfg()[:base_url] <> "/api/sms/otp/send", json: body, receive_timeout: 10_000) do
        {:ok, %{status: 200, body: %{"pinId" => pin_id}}} -> {:ok, pin_id}
        {:ok, %{body: body}} -> {:error, body}
        {:error, e} -> {:error, e}
      end
    else
      {:error, :disabled}
    end
  end

  def verify_otp(%User{} = user, phone, pin_id, code) do
    if enabled?() do
      body = %{api_key: cfg()[:api_key], pin_id: pin_id, pin: code}

      case Req.post(cfg()[:base_url] <> "/api/sms/otp/verify",
             json: body,
             receive_timeout: 10_000
           ) do
        {:ok, %{status: 200, body: %{"verified" => v}}} when v in [true, "True", "true"] ->
          user
          |> Ecto.Changeset.change(
            phone: normalize(phone),
            phone_confirmed_at: DateTime.utc_now(:second)
          )
          |> Repo.update()

        _ ->
          {:error, :invalid_code}
      end
    else
      {:error, :disabled}
    end
  end

  defp cfg, do: Application.get_env(:ooll, :termii, [])
end
