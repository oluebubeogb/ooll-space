defmodule OollWeb.CoreComponents do
  @moduledoc """
  Core UI building blocks (forms, flash, buttons, headers) styled with the
  ooll.space design system. Product components live in `OollWeb.UI`.
  """
  use Phoenix.Component
  use Gettext, backend: OollWeb.Gettext

  alias Phoenix.LiveView.JS
  import OollWeb.Icons

  @doc "Flash toast."
  attr :id, :string, doc: "the optional id of flash container"
  attr :flash, :map, default: %{}, doc: "the map of flash messages to display"
  attr :title, :string, default: nil
  attr :kind, :atom, values: [:info, :error], doc: "used for styling and flash lookup"
  attr :inline, :boolean, default: false, doc: "show title and message on one line"
  attr :rest, :global
  slot :inner_block

  def flash(assigns) do
    assigns = assign_new(assigns, :id, fn -> "flash-#{assigns.kind}" end)

    ~H"""
    <div
      :if={msg = render_slot(@inner_block) || Phoenix.Flash.get(@flash, @kind)}
      id={@id}
      phx-click={JS.push("lv:clear-flash", value: %{key: @kind}) |> hide("##{@id}")}
      role="alert"
      class={["toast fade-in", @kind == :info && "info", @kind == :error && "error", @inline && "inline"]}
      {@rest}
    >
      <.ico :if={@kind == :info} name="check" class="icon-14" />
      <.ico :if={@kind == :error} name="info" class="icon-14" />
      <div class="grow">
        <%= if @inline do %>
          <p><span :if={@title} class="semi">{@title} </span>{msg}</p>
        <% else %>
          <p :if={@title} class="semi">{@title}</p>
          <p>{msg}</p>
        <% end %>
      </div>
      <button
        type="button"
        class="btn-icon"
        style="width:22px;height:22px"
        aria-label={gettext("close")}
      >
        <.ico name="close" class="icon-12" />
      </button>
    </div>
    """
  end

  @doc "Button (link when navigate/patch/href given)."
  attr :rest, :global,
    include: ~w(href navigate patch method download name value disabled form type)

  attr :class, :any, default: nil
  attr :variant, :string, default: "primary", values: ~w(primary ghost soft terra danger plain)
  attr :size, :string, default: nil
  slot :inner_block, required: true

  def button(%{rest: rest} = assigns) do
    assigns =
      assign(assigns, :cls, [
        "btn",
        variant_class(assigns.variant),
        assigns.size == "lg" && "btn-lg",
        assigns.class
      ])

    if rest[:href] || rest[:navigate] || rest[:patch] do
      ~H"""
      <.link class={@cls} {@rest}>{render_slot(@inner_block)}</.link>
      """
    else
      ~H"""
      <button class={@cls} {@rest}>{render_slot(@inner_block)}</button>
      """
    end
  end

  defp variant_class("primary"), do: "btn-primary"
  defp variant_class("ghost"), do: "btn-ghost"
  defp variant_class("soft"), do: "btn-soft"
  defp variant_class("terra"), do: "btn-terra"
  defp variant_class("danger"), do: "btn-danger"
  defp variant_class(_), do: nil

  @doc "Form input with label and errors."
  attr :id, :any, default: nil
  attr :name, :any
  attr :label, :string, default: nil
  attr :help, :string, default: nil
  attr :icon, :string, default: nil
  attr :value, :any

  attr :type, :string,
    default: "text",
    values: ~w(checkbox color date datetime-local email file month number password
               search select tel text textarea time url week hidden)

  attr :field, Phoenix.HTML.FormField
  attr :errors, :list, default: []
  attr :checked, :boolean
  attr :prompt, :string, default: nil
  attr :options, :list
  attr :multiple, :boolean, default: false
  attr :class, :any, default: nil
  attr :error_class, :any, default: nil

  attr :rest, :global,
    include: ~w(accept autocomplete capture cols disabled form list max maxlength min minlength
                multiple pattern placeholder readonly required rows size step)

  def input(%{field: %Phoenix.HTML.FormField{} = field} = assigns) do
    errors = if Phoenix.Component.used_input?(field), do: field.errors, else: []

    assigns
    |> assign(field: nil, id: assigns.id || field.id)
    |> assign(:errors, Enum.map(errors, &translate_error(&1)))
    |> assign_new(:name, fn -> if assigns.multiple, do: field.name <> "[]", else: field.name end)
    |> assign_new(:value, fn -> field.value end)
    |> input()
  end

  def input(%{type: "hidden"} = assigns) do
    ~H"""
    <input type="hidden" id={@id} name={@name} value={@value} {@rest} />
    """
  end

  def input(%{type: "checkbox"} = assigns) do
    assigns =
      assign_new(assigns, :checked, fn ->
        Phoenix.HTML.Form.normalize_value("checkbox", assigns[:value])
      end)

    ~H"""
    <div class="field">
      <input type="hidden" name={@name} value="false" disabled={@rest[:disabled]} />
      <label class="checkrow">
        <input type="checkbox" id={@id} name={@name} value="true" checked={@checked} {@rest} />
        {@label}
      </label>
      <.error :for={msg <- @errors}>{msg}</.error>
    </div>
    """
  end

  def input(%{type: "select"} = assigns) do
    ~H"""
    <div class={["field", @errors != [] && "has-error"]}>
      <label :if={@label} for={@id}><.ico :if={@icon} name={@icon} class="icon-14" />{@label}</label>
      <select id={@id} name={@name} class={[@class || "select"]} multiple={@multiple} {@rest}>
        <option :if={@prompt} value="">{@prompt}</option>
        {Phoenix.HTML.Form.options_for_select(@options, @value)}
      </select>
      <span :if={@help} class="help">{@help}</span>
      <.error :for={msg <- @errors}>{msg}</.error>
    </div>
    """
  end

  def input(%{type: "textarea"} = assigns) do
    ~H"""
    <div class={["field", @errors != [] && "has-error"]}>
      <label :if={@label} for={@id}><.ico :if={@icon} name={@icon} class="icon-14" />{@label}</label>
      <textarea id={@id} name={@name} class={[@class || "textarea"]} {@rest}>{Phoenix.HTML.Form.normalize_value("textarea", @value)}</textarea>
      <span :if={@help} class="help">{@help}</span>
      <.error :for={msg <- @errors}>{msg}</.error>
    </div>
    """
  end

  def input(assigns) do
    ~H"""
    <div class={["field", @errors != [] && "has-error"]}>
      <label :if={@label} for={@id}><.ico :if={@icon} name={@icon} class="icon-14" />{@label}</label>
      <input
        type={@type}
        name={@name}
        id={@id}
        value={Phoenix.HTML.Form.normalize_value(@type, @value)}
        class={[@class || "input"]}
        {@rest}
      />
      <span :if={@help} class="help">{@help}</span>
      <.error :for={msg <- @errors}>{msg}</.error>
    </div>
    """
  end

  slot :inner_block, required: true

  def error(assigns) do
    ~H"""
    <p class="field-error"><.ico name="info" class="icon-12" />{render_slot(@inner_block)}</p>
    """
  end

  @doc "Page header with icon-before-label."
  attr :icon, :string, default: "layers"
  attr :class, :any, default: nil
  slot :inner_block, required: true
  slot :subtitle
  slot :actions

  def header(assigns) do
    ~H"""
    <header class={["row between", @class]} style="gap:12px;margin-bottom:14px;flex-wrap:wrap">
      <div>
        <h1 class="h-label">
          <.ico name={@icon} class="icon-14" /><span>{render_slot(@inner_block)}</span>
        </h1>
        <p :if={@subtitle != []} class="t-sm muted mt4">{render_slot(@subtitle)}</p>
      </div>
      <div :if={@actions != []} class="row gap8">{render_slot(@actions)}</div>
    </header>
    """
  end

  @doc "Compat icon helper: maps `hero-*` names used by generators to our set."
  attr :name, :string, required: true
  attr :class, :any, default: "icon-14"

  def icon(assigns) do
    name =
      case assigns.name do
        "hero-x-mark" <> _ -> "close"
        "hero-arrow-path" <> _ -> "history"
        "hero-information-circle" <> _ -> "info"
        "hero-exclamation-circle" <> _ -> "info"
        "hero-check" <> _ -> "check"
        "hero-arrow-left" <> _ -> "back"
        "hero-" <> rest -> rest
        n -> n
      end

    assigns = assign(assigns, :n, name)

    ~H"""
    <.ico name={@n} class={@class} />
    """
  end

  def show(js \\ %JS{}, selector) do
    JS.show(js,
      to: selector,
      time: 200,
      transition: {"transition-all ease-out duration-200", "opacity-0", "opacity-100"}
    )
  end

  def hide(js \\ %JS{}, selector) do
    JS.hide(js,
      to: selector,
      time: 160,
      transition: {"transition-all ease-in duration-150", "opacity-100", "opacity-0"}
    )
  end

  def translate_error({msg, opts}) do
    if count = opts[:count] do
      Gettext.dngettext(OollWeb.Gettext, "errors", msg, msg, count, opts)
    else
      Gettext.dgettext(OollWeb.Gettext, "errors", msg, opts)
    end
  end

  def translate_errors(errors, field) when is_list(errors) do
    for {^field, {msg, opts}} <- errors, do: translate_error({msg, opts})
  end
end
