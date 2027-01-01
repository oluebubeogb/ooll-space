defmodule OollWeb.Router do
  use OollWeb, :router

  import OollWeb.UserAuth

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {OollWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers, %{"referrer-policy" => "strict-origin-when-cross-origin"}
    plug :fetch_current_scope_for_user
  end

  pipeline :rate_limited_auth do
    plug OollWeb.Plugs.RateLimit, bucket: :auth
  end

  scope "/", OollWeb do
    get "/health", HealthController, :show
  end

  # Enable LiveDashboard and Swoosh mailbox preview in development
  if Application.compile_env(:ooll, :dev_routes) do
    import Phoenix.LiveDashboard.Router

    scope "/dev" do
      pipe_through :browser

      live_dashboard "/dashboard", metrics: OollWeb.Telemetry
      forward "/mailbox", Plug.Swoosh.MailboxPreview
    end
  end

  ## OAuth (only active when provider env vars are set)
  scope "/auth", OollWeb do
    pipe_through [:browser, :rate_limited_auth]

    get "/:provider", OAuthController, :request
    get "/:provider/callback", OAuthController, :callback
  end

  ## Authenticated pages
  scope "/", OollWeb do
    pipe_through [:browser, :require_authenticated_user]

    live_session :admin,
      on_mount: [
        {OollWeb.UserAuth, :require_authenticated},
        {OollWeb.UserAuth, :require_admin},
        {OollWeb.LiveHooks, :default}
      ] do
      live "/admin", AdminLive, :dashboard
      live "/admin/developer-discovery", DiscoveryLive, :index
      live "/admin/valuation", AdminValuationLive, :index
      live "/admin/meetings", AdminMeetingsLive, :index
      live "/admin/:tab", AdminLive, :tab
    end

    post "/m/:code/leave", MeetingController, :leave
    post "/users/update-password", UserSessionController, :update_password
    get "/developer-valuation/export", DeveloperValuationController, :export
    get "/developer-valuation/export.pdf", DeveloperValuationController, :export_pdf

    # Claiming a GitHub-discovered profile. The user must be logged in first;
    # the controller then starts a fresh GitHub OAuth proof for that profile.
    get "/auth/github/claim/:profile_id", OAuthController, :claim
  end

  ## Auth pages
  scope "/", OollWeb do
    pipe_through [:browser]

    live_session :current_user,
      on_mount: [{OollWeb.UserAuth, :mount_current_scope}, {OollWeb.LiveHooks, :default}] do
      live "/users/register", UserLive.Registration, :new
      live "/users/log-in", UserLive.Login, :new
      live "/users/log-in/:token", UserLive.Confirmation, :new
    end

    scope "/" do
      pipe_through :rate_limited_auth
      post "/users/log-in", UserSessionController, :create
    end

    delete "/users/log-out", UserSessionController, :delete
  end

  ## Public pages (readable without an account)
  scope "/", OollWeb do
    pipe_through [:browser]

    live_session :public,
      on_mount: [{OollWeb.UserAuth, :mount_current_scope}, {OollWeb.LiveHooks, :default}] do
      live "/", FeedLive, :for_you
      live "/trending", FeedLive, :trending
      live "/latest", FeedLive, :new
      live "/genres", GenreLive.Index, :index
      live "/g/:slug", GenreLive.Show, :show
      live "/discover", DiscoverLive, :index
      live "/search", SearchLive, :index
      live "/spaces", SpaceLive.Index, :index
      # All signed-in app pages also live in the :public live_session.
      # LiveHooks checks the login (and admin) state for each protected view,
      # so guests are still sent to log in. Keeping one session means moving
      # from a meeting to Teams, Saved or Messages does not reload the page,
      # so the call audio and the call dock stay connected.
      live "/users/settings", UserLive.Settings, :edit
      live "/users/settings/confirm-email/:token", UserLive.Settings, :confirm_email
      live "/developer-valuation", ValuationLive, :index
      live "/developer-valuation/compare", CompareLive, :index
      live "/developer-valuation/compare/:id", CompareLive, :show
      live "/new", InputLive.New, :new
      live "/projects/new", ProjectLive.Form, :new
      live "/p/:slug/edit", ProjectLive.Form, :edit
      live "/messages", MessagesLive, :index
      live "/messages/to/:username", MessagesLive, :start
      live "/messages/:id", MessagesLive, :show
      live "/notifications", NotificationsLive, :index
      live "/saved", SavedLive, :index
      live "/teams", TeamLive.Index, :index
      live "/teams/new", TeamLive.Index, :new
      live "/teams/:slug", TeamLive.Show, :show
      live "/spaces/new", SpaceLive.Index, :new
      # Meetings live in the :public live_session (MeetingLive redirects guests
      # to log in itself). This keeps live navigation to Space chats, feed and
      # profiles in one live_session, so the call audio stays connected.
      live "/m/:code", MeetingLive, :show
      live "/s/:slug", SpaceLive.Show, :show
      live "/s/:slug/meetings", SpaceLive.Meetings, :index
      # Space settings need a logged-in member and stay above /s/:slug/:channel.
      live "/s/:slug/settings", SpaceLive.Settings, :edit
      live "/s/:slug/:channel", SpaceLive.Show, :show
      live "/p/:slug", ProjectLive.Show, :show
      live "/u/:username", ProfileLive, :show
      live "/u/:username/valuation", PublicValuationLive, :show
      # Public Valuation hub: works for logged-in and logged-out users, so it
      # lives in the existing :public live_session (mount_current_scope).
      # Keep it above /:short_id so the root short-id route never catches it.
      live "/valuation", ValuationHubLive, :index
      live "/terms", LegalLive, :terms
      live "/privacy", LegalLive, :privacy
      live "/valuation/share/:token", ValuationShareLive, :show
      live "/valuation/compare/:token", CompareShareLive, :show

      # Inputs live at the root: ooll.space/98ueh2xw (8 chars, letters + digits).
      # Keep this last so app paths above always win.
      live "/:short_id", InputLive.Show, :show
      live "/:short_id/c/:comment_id", InputLive.Show, :thread
    end
  end
end
