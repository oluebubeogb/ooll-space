defmodule OollWeb.UI do
  @moduledoc """
  Product components ported from the approved mockups: avatars, badges, the
  +/- reaction control, short-id links, genre tags, input and project cards,
  media grids/carousels, endless-scroll footers, share rows and embeds.
  """
  use Phoenix.Component

  use Phoenix.VerifiedRoutes,
    endpoint: OollWeb.Endpoint,
    router: OollWeb.Router,
    statics: OollWeb.static_paths()

  import OollWeb.Icons
  import OollWeb.Format
  alias Ooll.Accounts.User
  alias Ooll.Media

  def base_url, do: OollWeb.Endpoint.url()

  @url_re ~r{
    (?:
      https?://[^\s<>"']+[^\s<>"'.,;:!?)\]]
      |
      (?<![A-Za-z0-9@/._-])(?:www\.)?ooll\.space(?:/[^\s<>"']*[^\s<>"'.,;:!?)\]])?
      |
      (?<![A-Za-z0-9_./-])/(?:u|s|p|m|genres|spaces)/[A-Za-z0-9][A-Za-z0-9_\-/]+
    )
  }x

  @doc """
  Escapes plain text and turns links into anchors. It matches full URLs, bare
  ooll.space links without a scheme (ooll.space/8758hy4j, ooll.space/u/name,
  ooll.space/s/slug) and site paths such as /u/name or /s/slug. Site links open
  in the same tab; external links open in a new tab.
  """
  def linkify(nil), do: ""

  def linkify(text) do
    parts = Regex.split(@url_re, text, include_captures: true)

    html =
      Enum.map(parts, fn part ->
        if part != "" and Regex.match?(@url_re, part) do
          esc = part |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()
          href = if String.starts_with?(part, ~w(http:// https:// /)), do: part, else: "https://" <> part
          host = URI.parse(href).host || ""
          esc_href = href |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()

          if String.starts_with?(href, "/") or host in [display_host(), "ooll.space", "www.ooll.space"],
            do: ~s(<a href="#{esc_href}" class="semi">#{esc}</a>),
            else:
              ~s(<a href="#{esc_href}" target="_blank" rel="noopener noreferrer nofollow ugc">#{esc}</a>)
        else
          part |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()
        end
      end)

    {:safe, html}
  end

  def short_url(short_id), do: base_url() <> "/" <> short_id
  def display_host, do: URI.parse(base_url()).host |> to_string()

  # ---------------------------------------------------------------- avatar
  attr :user, :any, required: true
  attr :size, :string, default: ""
  attr :class, :string, default: ""

  def av(assigns) do
    u = assigns.user

    assigns =
      assign(assigns,
        initials: if(u, do: User.initials(u), else: "?"),
        color: (u && u.avatar_color) || "c0",
        img:
          u && u.avatar_key &&
            Media.url(
              u.avatar_key,
              :avatar,
              if(assigns.size in ["av-lg", "av-xl"], do: 256, else: 96)
            )
      )

    ~H"""
    <span class={["av", @size, "av-#{@color}", @class]} aria-hidden="true">
      <img :if={@img} src={@img} alt="" loading="lazy" />
      <%= if !@img do %>
        {@initials}
      <% end %>
    </span>
    """
  end

  attr :name, :string, required: true
  attr :color, :string, default: "c0"
  attr :class, :string, default: "pj-av"

  def pj_av(assigns) do
    ~H"""
    <span class={[@class, "av-#{@color || "c0"}"]} aria-hidden="true">{initials(@name)}</span>
    """
  end

  # ---------------------------------------------------------------- badges
  attr :kind, :any, default: nil

  def vb(%{kind: nil} = assigns), do: ~H""

  def vb(assigns) do
    {cls, label, mark} =
      case assigns.kind do
        "org" ->
          {"vb org", "Verified organisation", ~S(<path class="k" d="m8.6 12.2 2.4 2.4 4.5-4.8" />)}

        "unclaimed" ->
          {"vb unclaimed", "Unclaimed GitHub-discovered profile",
           ~S(<path class="k" d="M12 7.4v5.8M12 16.4v.2" />)}

        _ ->
          {"vb", "Verified", ~S(<path class="k" d="m8.6 12.2 2.4 2.4 4.5-4.8" />)}
      end

    assigns = assign(assigns, cls: cls, label: label, mark: mark)

    ~H"""
    <svg class={@cls} viewBox="0 0 24 24" role="img" aria-label={@label}><title>{@label}</title><path
      class="b"
      d="M3.85 8.62a4 4 0 0 1 4.78-4.77 4 4 0 0 1 6.74 0 4 4 0 0 1 4.78 4.78 4 4 0 0 1 0 6.74 4 4 0 0 1-4.77 4.78 4 4 0 0 1-6.75 0 4 4 0 0 1-4.78-4.77 4 4 0 0 1 0-6.76Z"
    />{Phoenix.HTML.raw(@mark)}</svg>
    """
  end

  @doc "GitHub-discovered profiles show a grey unclaimed badge until verified separately."
  def github_badge(%{claimed_by_user_id: nil}), do: "unclaimed"
  def github_badge(_), do: nil

  def user_badge(%User{verified: true, kind: "org"}), do: "org"
  def user_badge(%User{verified: true}), do: "user"
  def user_badge(_), do: nil

  def project_badge(%{verified: true, verified_kind: k}), do: k || "user"
  def project_badge(_), do: nil

  attr :user, :any, required: true
  attr :link, :boolean, default: true
  attr :class, :string, default: "name"

  def uname(assigns) do
    ~H"""
    <.link :if={@link && @user} navigate={~p"/u/#{@user.username}"} class={@class}>{User.display_name(
      @user
    )}</.link><span
      :if={!@link && @user}
      class={@class}
    >{User.display_name(@user)}</span><.vb kind={user_badge(@user)} />
    """
  end

  attr :role, :string, required: true

  def role_tag(assigns) do
    assigns =
      assign(assigns,
        cls:
          %{"owner" => "role-owner", "contributor" => "role-contrib"}[assigns.role] || "role-comm"
      )

    ~H"""
    <span class={["role-tag", @cls]}>{@role}</span>
    """
  end

  attr :icon, :string, required: true
  attr :tag, :string, default: "h2"
  attr :class, :string, default: ""
  slot :inner_block, required: true

  def hlabel(assigns) do
    ~H"""
    <.dynamic_tag tag_name={@tag} class={["h-label", @class]}>
      <.ico name={@icon} class="icon-14" /><span>{render_slot(@inner_block)}</span>
    </.dynamic_tag>
    """
  end

  # ---------------------------------------------------------------- tags
  attr :genres, :list, default: []
  attr :limit, :integer, default: 4
  attr :inferred, :boolean, default: true

  def genre_tags(assigns) do
    assigns = assign(assigns, :shown, Enum.take(assigns.genres || [], assigns.limit))

    ~H"""
    <span :if={@shown != []} class="tagrow-inner" style="display:inline-flex;align-items:center">
      <span
        :if={@inferred}
        class="inferred"
        title="Genres are inferred from the pitch and the discussion"
      >
        <.ico name="sparkles" class="icon-12" />
      </span>
      <span class="taglist">
        <.link :for={g <- @shown} class={"tl c-#{g.color}"} navigate={~p"/g/#{g.slug}"}>{g.name}</.link>
      </span>
    </span>
    """
  end

  attr :roles, :list, default: []
  attr :project, :any, default: nil

  def looking(assigns) do
    ~H"""
    <span :if={@roles != []} class="looklist">
      <span class="lk-label"><.ico name="userplus" class="icon-12" /> looking for</span>
      <.link :for={r <- @roles} class="rl" navigate={@project && ~p"/p/#{@project.slug}?join=#{r.id}"}>{r.title}</.link>
    </span>
    """
  end

  attr :stage, :string, required: true

  def stage_tag(assigns) do
    assigns =
      assign(assigns,
        cls:
          %{
            "prototype" => "tag-proto",
            "beta" => "tag-beta",
            "live" => "tag-live",
            "scaling" => "tag-live",
            "early" => "tag-early",
            "idea" => "tag-early"
          }[assigns.stage] || "tag-early"
      )

    ~H"""
    <span class={["tag", @cls]}>{@stage}</span>
    """
  end

  # ---------------------------------------------------------------- reactions
  attr :type, :string, required: true
  attr :id, :integer, required: true
  attr :likes, :integer, default: 0
  attr :dislikes, :integer, default: 0
  attr :mine, :integer, default: nil
  attr :size, :string, default: ""

  def react(assigns) do
    ~H"""
    <span class={["react", @size]} data-react={"#{@type}:#{@id}"}>
      <button
        type="button"
        class={["rb up", @mine == 1 && "on"]}
        aria-label="Like"
        aria-pressed={to_string(@mine == 1)}
        phx-click="react"
        phx-value-type={@type}
        phx-value-id={@id}
        phx-value-v="1"
      ><.ico name="plus2" /></button>
      <span class={["rc l", @mine == 1 && "on-up"]}>{@likes}</span>
      <span class="rsep"></span>
      <button
        type="button"
        class={["rb down", @mine == -1 && "on"]}
        aria-label="Dislike"
        aria-pressed={to_string(@mine == -1)}
        phx-click="react"
        phx-value-type={@type}
        phx-value-id={@id}
        phx-value-v="-1"
      ><.ico name="minus2" /></button>
      <span class={["rc d", @mine == -1 && "on-down"]}>{@dislikes}</span>
    </span>
    """
  end

  # ---------------------------------------------------------------- id link
  attr :short_id, :string, required: true
  attr :flat, :boolean, default: false

  def idlink(assigns) do
    ~H"""
    <span class={["idlink", @flat && "flat"]}>
      <.link navigate={"/" <> @short_id}>{display_host()}/<b>{@short_id}</b></.link>
      <button type="button" class="copy" aria-label="Copy link" data-copy={short_url(@short_id)}>
        <.ico name="copy" class="icon-12" />
      </button>
    </span>
    """
  end

  # ---------------------------------------------------------------- media
  attr :images, :list, default: []
  attr :mode, :atom, default: :card
  attr :id, :string, required: true

  def media(%{images: []} = assigns), do: ~H""

  def media(assigns) do
    imgs = assigns.images

    gallery =
      Enum.map(imgs, fn i -> %{full: Media.url(i.key, :input, 1600), alt: i.alt || "Photo"} end)

    shown = min(4, length(imgs))

    assigns =
      assign(assigns,
        gallery: Jason.encode!(gallery),
        n: length(imgs),
        shown: Enum.take(imgs, shown) |> Enum.with_index(),
        more: length(imgs) - shown,
        g: %{1 => "g1", 2 => "g2", 3 => "g3", 4 => "g4"}[shown],
        first: hd(imgs),
        rest: imgs |> Enum.drop(1) |> Enum.take(5) |> Enum.with_index(1)
      )

    ~H"""
    <div data-gallery={@gallery}>
      <%= cond do %>
        <% @mode == :lightbox -> %>
          <figure class="media-lightbox">
            <div class="media-hero" data-lb-index="0">
              <img
                src={Media.url(@first.key, :input, 1600)}
                srcset={Media.srcset(@first.key, :input)}
                sizes="(max-width: 767px) 100vw, 760px"
                alt={@first.alt || "Photo"}
              />
              <button :if={@n > 1} class="lb-hint" type="button" data-lb-index="0">
                <.ico name="expand" /> View {@n} photos
              </button>
            </div>
            <div :if={@rest != []} class="media-thumbs">
              <div
                :for={{img, i} <- @rest}
                class={["cell", i == length(@rest) && @n > 6 && "media-more"]}
                data-lb-index={i}
              >
                <img src={Media.url(img.key, :input, 480)} alt={img.alt || "Photo"} loading="lazy" />
                <span :if={i == length(@rest) && @n > 6} class="shade">+{@n - 6}</span>
              </div>
            </div>
          </figure>
        <% @n == 1 -> %>
          <figure class="media-single" data-lb-index="0">
            <img
              src={Media.url(@first.key, :input, 960)}
              srcset={Media.srcset(@first.key, :input)}
              sizes="(max-width: 767px) 100vw, 640px"
              alt={@first.alt || "Photo"}
              loading="lazy"
            />
          </figure>
        <% true -> %>
          <div class={["media-grid", @g]}>
            <div
              :for={{img, i} <- @shown}
              class={["cell", i == 3 && @more > 0 && "media-more"]}
              data-lb-index={i}
            >
              <img
                src={Media.url(img.key, :input, if(@g == "g2" or i == 0, do: 960, else: 480))}
                alt={img.alt || "Photo"}
                loading="lazy"
              />
              <span :if={i == 3 && @more > 0} class="shade">+{@more}</span>
            </div>
          </div>
          <div
            class="carousel"
            aria-label="Photos, swipe to view"
            id={"car-#{@id}"}
            phx-hook="Carousel"
          >
            <div class="carousel-track">
              <img
                :for={{img, i} <- Enum.with_index(Enum.take(@images, 10))}
                src={Media.url(img.key, :input, 480)}
                alt={img.alt || "Photo"}
                loading="lazy"
                data-lb-index={i}
              />
            </div>
            <div class="carousel-dots">
              <i :for={i <- 0..(min(@n, 10) - 1)} class={i == 0 && "on"}></i>
            </div>
          </div>
      <% end %>
    </div>
    """
  end

  # ---------------------------------------------------------------- input card
  attr :input, :any, required: true
  attr :id, :string, required: true
  attr :class, :string, default: ""

  def input_card(assigns) do
    i = assigns.input
    assigns = assign(assigns, i: i, day: Ooll.Inputs.day_number(i, i.project))

    ~H"""
    <article class={["card post fade-in", @class]} id={@id}>
      <.link navigate={~p"/u/#{@i.author.username}"} aria-label={@i.author.name}><.av user={@i.author} /></.link>
      <div class="grow" style="min-width:0">
        <div class="post-head">
          <.uname user={@i.author} />
          <.role_tag role={@i.author_role} />
          <span class="sep">·</span><span>{ago(@i.inserted_at)}</span>
        </div>
        <div class="plinkrow">
          <.link class="plink" navigate={~p"/p/#{@i.project.slug}"}><.ico
            name="layers"
            class="icon-14"
          />{@i.project.title}</.link>
          <span class="kind">Day {@day}</span>
          <span class="kind">· {kind_label(@i.kind)}</span>
        </div>
        <h2 class="post-title"><.link navigate={"/" <> @i.short_id}>{@i.title}</.link></h2>
        <p :if={@i.body != ""} class="post-body clamp-m">{Ooll.Markdown.excerpt(@i.body, 420)}</p>
        <div :if={@i.changes != []} class="diffbox">
          <div :for={c <- @i.changes}>
            <span class={if c["sign"] == "-", do: "m", else: "p"}>{if c["sign"] == "-",
              do: "−",
              else: "+"}</span><span class="t">{c["text"]}</span>
          </div>
        </div>
        <.media images={@i.images} id={@id} />
        <div class="tagrow"><.genre_tags genres={@i.project.genres} limit={3} /></div>
        <div class="post-foot">
          <.react
            type="input"
            id={@i.id}
            likes={@i.likes_count}
            dislikes={@i.dislikes_count}
            mine={@i.my_reaction}
          />
          <.link class="counts" navigate={"/" <> @i.short_id <> "#thread"}>
            <.ico name="message" class="icon-14" /><span><b data-comments={"input:#{@i.id}"}>{@i.comments_count}</b><span class="hide-m"> comments</span></span>
          </.link>
          <button
            type="button"
            class="foot-act foot-tip"
            data-share={short_url(@i.short_id)}
            data-title={@i.title}
            data-tip="Share"
            aria-label="Share"
          >
            <.ico name="share" class="icon-14" />
          </button>
          <button
            type="button"
            class={["foot-act foot-tip", @i.saved && "on"]}
            data-tip={if @i.saved, do: "Saved", else: "Save"}
            aria-label="Save"
            aria-pressed={to_string(@i.saved == true)}
            phx-click="bookmark"
            phx-value-id={@i.id}
          >
            <.ico name="bookmark" class="icon-14" />
          </button>
          <.idlink short_id={@i.short_id} />
        </div>
      </div>
    </article>
    """
  end

  # ---------------------------------------------------------------- GitHub activity card
  attr :activity, :any, required: true
  attr :id, :string, required: true

  def activity_card(assigns) do
    a = assigns.activity
    profile = a.profile
    assigns = assign(assigns, a: a, p: profile, repo: a.repository)

    ~H"""
    <article class={["card", "post", "act-card"]} id={@id}>
      <.link navigate={~p"/u/#{@p.login}"} aria-label={@p.name || @p.login}>
        <span class="av av-c0 act-av">
          <img :if={@p.avatar_url} src={@p.avatar_url} alt="" loading="lazy" />
          <span :if={!@p.avatar_url}>{String.first(@p.login || "?")}</span>
        </span>
      </.link>
      <div class="grow" style="min-width:0">
        <div class="post-head">
          <.link navigate={~p"/u/#{@p.login}"} class="name">{@p.name || @p.login}</.link><.vb
            kind={github_badge(@p)}
          />
          <span class="act-label"><.ico name="gh" class="icon-12" /> GitHub activity · Automatically generated</span>
        </div>
        <div class="plinkrow">
          <span :if={@repo} class="plink act-repo"><.ico name="package" class="icon-14" />{@repo.full_name}</span>
          <span class="kind">{event_label(@a.event_type)}</span>
          <span :if={@a.source_created_at} class="kind">· {ago(@a.source_created_at)}</span>
        </div>
        <h2 class="post-title">{@a.title}</h2>
        <p :if={@a.body not in [nil, ""]} class="post-body clamp-m">{@a.body}</p>
        <div class="act-source">
          <a href={@a.source_url} target="_blank" rel="noopener noreferrer nofollow ugc" class="t-xs semi">
            <.ico name="ext" class="icon-12" /> View on GitHub</a>
          <span :if={@a.source_created_at} class="t-xs muted">
            · {Calendar.strftime(@a.source_created_at, "%d %b %Y")}
          </span>
          <span class="t-xs muted">· Source: GitHub public data</span>
        </div>
      </div>
    </article>
    """
  end

  defp event_label("release"), do: "Release"
  defp event_label("new_repository"), do: "New public repository"
  defp event_label("pushed"), do: "Push activity"
  defp event_label(other), do: to_string(other)

  # ---------------------------------------------------------------- project card
  attr :project, :any, required: true
  attr :id, :string, required: true

  def project_card(assigns) do
    p = assigns.project
    assigns = assign(assigns, p: p, open_roles: Enum.filter(p.roles || [], & &1.open))

    ~H"""
    <article class="card post fade-in" id={@id}>
      <.link navigate={~p"/u/#{@p.owner.username}"} aria-label={@p.owner.name}><.av user={@p.owner} /></.link>
      <div class="grow" style="min-width:0">
        <div class="post-head">
          <.uname user={@p.owner} />
          <.role_tag role="owner" />
          <span :if={@p.location} class="sep hide-m">·</span><span :if={@p.location} class="hide-m">{@p.location}</span>
          <span class="sep">·</span><span>{ago(@p.inserted_at)}</span>
        </div>
        <div class="plinkrow" style="margin-top:8px">
          <h2 class="post-title" style="margin:0;display:inline-flex;align-items:center">
            <.link navigate={~p"/p/#{@p.slug}"}>{@p.title}</.link><.vb kind={project_badge(@p)} />
          </h2>
          <span :if={@p.version_tag} class="tag tag-ver">{@p.version_tag}</span>
          <.stage_tag stage={@p.stage} />
        </div>
        <p class="post-body clamp-m">{@p.pitch}</p>
        <div class="tagrow">
          <.genre_tags genres={@p.genres} limit={3} />
          <span :if={@open_roles != []} style="margin-left:16px"><.looking
            roles={@open_roles}
            project={@p}
          /></span>
        </div>
        <div class="post-foot">
          <.react
            type="project"
            id={@p.id}
            likes={@p.likes_count}
            dislikes={@p.dislikes_count}
            mine={@p.my_reaction}
          />
          <span class="pstats"><.ico name="message" class="icon-14" /><b>{num(@p.inputs_count)}</b>
          inputs · <b>{num(@p.threads_count)}</b>
          threads</span>
          <.link
            class="btn btn-ghost hide-m"
            style="height:28px;margin-left:auto"
            navigate={~p"/p/#{@p.slug}?join=1"}
          >
            <.ico name="fork" class="icon-14" /> Collaborate
          </.link>
        </div>
        <div :if={@p.latest_input} class="latest">
          <span class="lbl"><.ico name="history" class="icon-12" /> latest input</span>
          <.link class="hash" navigate={"/" <> @p.latest_input.short_id}>{@p.latest_input.short_id}</.link>
          <span class="msgtxt">{@p.latest_input.title}</span>
          <span class="when">{ago(@p.latest_input.inserted_at)}</span>
        </div>
      </div>
    </article>
    """
  end

  # ---------------------------------------------------------------- endless scroll footer
  attr :more, :boolean, default: false
  attr :label, :string, default: "Loading more…"
  attr :n, :integer, default: 2
  attr :kind, :atom, default: :card
  attr :empty, :boolean, default: false
  attr :empty_text, :string, default: "Nothing here yet."

  def endless(assigns) do
    ~H"""
    <div :if={@more} class="endless">
      <%= for _ <- 1..@n do %>
        <%= if @kind == :comment do %>
          <div class="skel-cmt">
            <span class="sk c"></span><div class="skel-lines">
              <span class="sk w30"></span><span class="sk w95"></span>
            </div>
          </div>
        <% else %>
          <div class="skel-card">
            <span class="sk c"></span><div class="skel-lines">
              <span class="sk w30"></span><span class="sk w80"></span><span class="sk w95"></span><span class="sk w50"></span>
            </div>
          </div>
        <% end %>
      <% end %>
      <div class="loader-row"><span class="spinner"></span>{@label}</div>
    </div>
    <div :if={!@more && @empty} class="empty">{@empty_text}</div>
    """
  end

  # ---------------------------------------------------------------- share
  attr :url, :string, required: true
  attr :title, :string, default: ""
  attr :class, :string, default: "share-row"
  attr :icons_only, :boolean, default: false

  def share_row(assigns) do
    text = URI.encode_www_form(assigns.title <> " " <> assigns.url)
    u = URI.encode_www_form(assigns.url)
    t = URI.encode_www_form(assigns.title)

    assigns =
      assign(assigns,
        wa: "https://wa.me/?text=#{text}",
        x: "https://x.com/intent/post?text=#{t}&url=#{u}",
        li: "https://www.linkedin.com/sharing/share-offsite/?url=#{u}"
      )

    ~H"""
    <div class={@class}>
      <a
        class="btn btn-soft"
        href={@wa}
        target="_blank"
        rel="noopener noreferrer"
        aria-label="Share on WhatsApp"
        title="Share on WhatsApp"
      ><.ico name="wa" class="icon-14" /><span :if={!@icons_only}>WhatsApp</span></a>
      <a
        class="btn btn-soft"
        href={@x}
        target="_blank"
        rel="noopener noreferrer"
        aria-label="Share on X"
        title="Share on X"
      ><.ico name="x" class="icon-14" /><span :if={!@icons_only}>X</span></a>
      <a
        class="btn btn-soft"
        href={@li}
        target="_blank"
        rel="noopener noreferrer"
        aria-label="Share on LinkedIn"
        title="Share on LinkedIn"
      ><.ico name="in" class="icon-14" /><span :if={!@icons_only}>LinkedIn</span></a>
      <button
        type="button"
        class="btn btn-soft"
        data-copy={@url}
        aria-label="Copy link"
        title="Copy link"
      ><.ico name="copy" class="icon-14" /><span :if={!@icons_only} data-copy-label>Copy link</span></button>
      <button
        type="button"
        class={["btn btn-soft", !@icons_only && "only-touch"]}
        data-share={@url}
        data-title={@title}
        aria-label="More share options"
        title="More"
      ><.ico name="share" class="icon-14" /><span :if={!@icons_only}>More</span></button>
    </div>
    """
  end

  # ---------------------------------------------------------------- embed (shared input)
  attr :input, :any, required: true
  attr :compact, :boolean, default: false

  def embed(assigns) do
    ~H"""
    <div class="embed">
      <div class="e-top">
        <.link class="plink" navigate={~p"/p/#{@input.project.slug}"}><.ico
          name="layers"
          class="icon-14"
        />{@input.project.title}</.link>
        <span class="kind">Day {Ooll.Inputs.day_number(@input, @input.project)} · {kind_label(
          @input.kind
        )}</span>
        <span :if={!@compact} class="idlink flat" style="margin-left:auto"><.link navigate={"/" <> @input.short_id}>{display_host()}/<b>{@input.short_id}</b></.link></span>
      </div>
      <div class="e-title"><.link navigate={"/" <> @input.short_id}>{@input.title}</.link></div>
      <div :if={@compact} class="e-body">
        <span class="hash">{display_host()}/{@input.short_id}</span>
      </div>
      <div :if={!@compact && @input.body != ""} class="e-body">
        {Ooll.Markdown.excerpt(@input.body, 120)}
      </div>
      <div :if={!@compact} class="post-foot" style="margin-top:8px">
        <.react
          type="input"
          id={@input.id}
          likes={@input.likes_count}
          dislikes={@input.dislikes_count}
          mine={Map.get(@input, :my_reaction)}
          size="sm"
        />
        <span class="counts"><.ico name="message" class="icon-12" /><b data-comments={"input:#{@input.id}"}>{@input.comments_count}</b>
        comments</span>
        <button
          type="button"
          class="foot-act foot-tip"
          data-share={short_url(@input.short_id)}
          data-title={@input.title}
          data-tip="Share"
          aria-label="Share"
        >
          <.ico name="share" class="icon-12" />
        </button>
        <button
          type="button"
          class={["foot-act foot-tip", Map.get(@input, :saved) && "on"]}
          data-tip={if Map.get(@input, :saved), do: "Saved", else: "Save"}
          aria-label="Save"
          aria-pressed={to_string(Map.get(@input, :saved) == true)}
          phx-click="bookmark"
          phx-value-id={@input.id}
        >
          <.ico name="bookmark" class="icon-12" />
        </button>
      </div>
    </div>
    """
  end

  # ---------------------------------------------------------------- link card
  attr :link, :any, required: true

  def link_card(assigns) do
    m = assigns.link.meta || %{}
    assigns = assign(assigns, m: m)

    ~H"""
    <a class="link-card" href={@link.url} target="_blank" rel="noopener noreferrer">
      <img :if={@m["image"]} src={@m["image"]} alt="" loading="lazy" referrerpolicy="no-referrer" />
      <div style="min-width:0">
        <div class="lt">{@m["full_name"] || @m["title"] || host(@link.url)}</div>
        <div :if={@m["description"]} class="ld">{@m["description"]}</div>
        <div :if={@m["type"] == "github"} class="gh-mini">
          <span>★ {num(@m["stars"] || 0)}</span>
          <span :if={@m["language"]}>{@m["language"]}</span>
          <span :if={@m["pushed_at"]}>pushed {pushed(@m["pushed_at"])}</span>
        </div>
        <div class="lu">{host(@link.url)} ↗</div>
      </div>
    </a>
    """
  end

  def pushed(iso) do
    case DateTime.from_iso8601(iso || "") do
      {:ok, dt, _} -> ago_long(dt)
      _ -> ""
    end
  end
end
