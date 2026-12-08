defmodule OollWeb.NotFound do
  @moduledoc "Raised by LiveViews to render a 404."
  defexception message: "not found", plug_status: 404
end
