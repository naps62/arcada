defmodule ArcadaWeb.Router do
  use ArcadaWeb, :router

  import ArcadaWeb.UserAuth
  import Oban.Web.Router

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {ArcadaWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
    plug :fetch_current_user
    # Mint an opaque visitor id so anonymous search can be rate-limited (#32).
    plug ArcadaWeb.Plugs.VisitorId
  end

  pipeline :private_host do
    plug ArcadaWeb.Plugs.PrivateHost
  end

  pipeline :api do
    plug :accepts, ["json"]
  end

  # Authenticated prod eval (remote code execution by design). Bearer token auth
  # lives in the controller; it answers 404 unless ARCADA_EVAL_TOKEN is set.
  scope "/_eval", ArcadaWeb do
    pipe_through :api

    post "/", EvalController, :run
  end

  # Admin (/admin) has no in-app auth — the access boundary is the edge:
  # Authelia forwardAuth on the public host (arcada.naps.pt), VPN IP-allowlist on
  # the private host. Reaching /admin means the edge already authorized you, so
  # there is no in-app host gate (issues #19, #37, #46).

  scope "/", ArcadaWeb do
    pipe_through :browser

    # Dynamic robots.txt + sitemap.xml (track the SEO indexing gate; see #36).
    get "/robots.txt", SeoController, :robots
    get "/sitemap.xml", SeoController, :sitemap

    # RSS 2.0 feed. Global at `/rss.xml`; per-topic via `?domain=fiscal`.
    get "/rss.xml", SeoController, :feed

    # Bare `/acts/:dre_id` (no slug) 301s to the canonical `/acts/:dre_id/:slug`
    # via a real HTTP redirect (not a LiveView client nav) so crawlers see one
    # canonical URL per act. Lives outside the live_session — it's a plain GET.
    get "/acts/:dre_id", ActRedirectController, :show

    # Per-act social share card (og:image). Literal `og.png` segment, so this
    # must precede the `/acts/:dre_id/:slug` live route below or the slug pattern
    # would swallow it.
    get "/acts/:dre_id/og.png", OgImageController, :show

    # Public pages mount the current user (nil when logged out) so the masthead
    # can show account/login links. Auth is optional here — gating (issue #27)
    # happens per-route with :require_authenticated_user, not on these.
    live_session :public,
      on_mount: [{ArcadaWeb.UserAuth, :mount_current_user}] do
      live "/", RegisterLive, :index
      live "/faq", FaqLive, :index
      live "/sobre", AboutLive, :index
      live "/acts/:dre_id/:slug", ActLive, :show

      # Unsubscribe from a subscription email. Deliberately outside
      # :require_authenticated_user — someone acting on a digest in their inbox
      # must be able to stop it without first remembering a password. The signed
      # token in the URL is the authorization (see Arcada.Subscriptions).
      live "/subscricoes/cancelar/:token", UnsubscribeLive, :edit
    end
  end

  # Municipality pages: not public yet. They render only on the private host(s)
  # in PRIVATE_HOSTS and 404 elsewhere, even behind Authelia. No nav link, no
  # sitemap or RSS entry. To launch, drop :private_host (and add the nav link).
  scope "/", ArcadaWeb do
    pipe_through [:browser, :private_host]

    live_session :municipalities,
      on_mount: [{ArcadaWeb.UserAuth, :mount_current_user}] do
      live "/municipios", MunicipalitiesLive, :index
      live "/municipios/:slug", MunicipalityLive, :show
    end
  end

  scope "/admin", ArcadaWeb do
    pipe_through :browser

    live "/", AdminLive, :index
    live "/summarizer", AdminLive, :index
    live "/providers/new", ProviderFormLive, :new
    live "/providers/:id/edit", ProviderFormLive, :edit
    live "/acts", AdminActsLive, :index
    live "/acts/:id", AdminActLive, :show
    live "/braga", AdminBragaLive, :index
  end

  # Oban Web: background-job dashboard (queues, states, retries, history) for the
  # scrape/summarize workers. Mounted at /admin/jobs behind the same edge gate
  # (Authelia on the public host, VPN on the private one). `oban_dashboard` sets up
  # its own live_session, so it lives in a dedicated scope rather than the admin scope above.
  scope "/admin" do
    pipe_through :browser

    oban_dashboard("/jobs")
  end

  # Raw-DB admin (Kaffy): auto-generated CRUD over every Ecto schema, mounted at
  # /admin/db behind the same edge gate (Authelia on the public host, VPN on the private one).
  use Kaffy.Routes, scope: "/admin/db", pipe_through: [:browser]

  # Other scopes may use custom stacks.
  # scope "/api", ArcadaWeb do
  #   pipe_through :api
  # end

  # Enable LiveDashboard in development
  if Application.compile_env(:arcada, :dev_routes) do
    # If you want to use the LiveDashboard in production, you should put
    # it behind authentication and allow only admins to access it.
    # If your application does not have an admins-only section yet,
    # you can use Plug.BasicAuth to set up some basic authentication
    # as long as you are also using SSL (which you should anyway).
    import Phoenix.LiveDashboard.Router

    scope "/dev" do
      pipe_through :browser

      live_dashboard "/dashboard", metrics: ArcadaWeb.Telemetry
      # Public-user emails (verification/reset) land here in dev — nothing is sent.
      forward "/mailbox", Plug.Swoosh.MailboxPreview
    end
  end

  ## Authentication routes

  scope "/", ArcadaWeb do
    pipe_through [:browser, :redirect_if_user_is_authenticated]

    live_session :redirect_if_user_is_authenticated,
      on_mount: [{ArcadaWeb.UserAuth, :redirect_if_user_is_authenticated}] do
      live "/users/register", UserRegistrationLive, :new
      live "/users/log_in", UserLoginLive, :new
      live "/users/reset_password", UserForgotPasswordLive, :new
      live "/users/reset_password/:token", UserResetPasswordLive, :edit
    end

    post "/users/log_in", UserSessionController, :create
  end

  scope "/", ArcadaWeb do
    pipe_through [:browser, :require_authenticated_user]

    live_session :require_authenticated_user,
      on_mount: [{ArcadaWeb.UserAuth, :ensure_authenticated}] do
      live "/users/settings", UserSettingsLive, :edit
      live "/users/settings/confirm_email/:token", UserSettingsLive, :confirm_email
      live "/users/subscriptions", UserSubscriptionsLive, :index
    end
  end

  scope "/", ArcadaWeb do
    pipe_through [:browser]

    delete "/users/log_out", UserSessionController, :delete

    live_session :current_user,
      on_mount: [{ArcadaWeb.UserAuth, :mount_current_user}] do
      live "/users/confirm/:token", UserConfirmationLive, :edit
      live "/users/confirm", UserConfirmationInstructionsLive, :new
    end
  end
end
