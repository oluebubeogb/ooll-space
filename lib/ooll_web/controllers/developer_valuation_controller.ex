defmodule OollWeb.DeveloperValuationController do
  @moduledoc """
  JSON export for the owner's latest valuation. Free users export only the
  summary report; Premium users export the full report. Access is checked on
  the server from the logged-in session.
  """
  use OollWeb, :controller

  alias Ooll.DeveloperValuation

  @doc "PDF export of the owner's latest report the user is allowed to see."
  def export_pdf(conn, _params) do
    user = conn.assigns.current_scope.user

    case DeveloperValuation.latest(user) do
      nil ->
        conn
        |> put_status(:not_found)
        |> put_resp_content_type("text/plain")
        |> send_resp(404, "No valuation yet.")

      valuation ->
        case DeveloperValuation.report_for(user, valuation) do
          {:ok, report} ->
            pdf =
              Ooll.DeveloperValuation.Pdf.from_report(report.structured_report, %{
                "username" => user.username
              })

            conn
            |> put_resp_content_type("application/pdf")
            |> put_resp_header(
              "content-disposition",
              "attachment; filename=\"developer-valuation.pdf\""
            )
            |> send_resp(200, pdf)

          _ ->
            conn
            |> put_status(:not_found)
            |> put_resp_content_type("text/plain")
            |> send_resp(404, "No report.")
        end
    end
  end

  def export(conn, _params) do
    user = conn.assigns.current_scope.user

    case DeveloperValuation.latest(user) do
      nil ->
        conn
        |> put_status(:not_found)
        |> json(%{error: "No valuation yet."})

      valuation ->
        case DeveloperValuation.report_for(user, valuation) do
          {:ok, report} ->
            payload = %{
              "report" => report.structured_report,
              "owner" => %{"username" => user.username},
              "exported_at" => DateTime.to_iso8601(DateTime.utc_now(:second))
            }

            conn
            |> put_resp_content_type("application/json")
            |> put_resp_header(
              "content-disposition",
              "attachment; filename=\"developer-valuation.json\""
            )
            |> send_resp(200, Jason.encode!(payload, pretty: true))

          _ ->
            conn
            |> put_status(:not_found)
            |> json(%{error: "No report."})
        end
    end
  end
end
