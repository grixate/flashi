defmodule FlashiWeb.Router do
  use FlashiWeb, :router

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {FlashiWeb.Layouts, :root}
    plug FlashiWeb.UserAuth, :fetch_current_user
    plug :protect_from_forgery
    plug :put_secure_browser_headers
  end

  pipeline :require_authenticated_user do
    plug FlashiWeb.UserAuth, :require_authenticated_user
  end

  pipeline :require_admin_user do
    plug FlashiWeb.UserAuth, :require_admin_user
  end

  pipeline :redirect_if_user_is_authenticated do
    plug FlashiWeb.UserAuth, :redirect_if_user_is_authenticated
  end

  pipeline :api do
    plug :accepts, ["json"]
  end

  scope "/", FlashiWeb do
    pipe_through :browser

    get "/up", HealthController, :show
  end

  scope "/", FlashiWeb do
    pipe_through [:browser, :redirect_if_user_is_authenticated]

    live_session :authless, on_mount: [{FlashiWeb.UserAuth, :mount_current_user}] do
      live "/login", LoginLive, :show
    end
  end

  scope "/", FlashiWeb do
    pipe_through [:browser, :require_authenticated_user]

    live_session :authenticated, on_mount: [{FlashiWeb.UserAuth, :ensure_authenticated}] do
      live "/listings/new", ShellLive, :create_listing
      live "/chats", ShellLive, :chats
      live "/chats/:id", ShellLive, :chat_thread
      live "/profile", ShellLive, :profile
      live "/settings", ShellLive, :settings
      live "/notifications", ShellLive, :notifications
    end
  end

  scope "/", FlashiWeb do
    pipe_through :browser

    live_session :public, on_mount: [{FlashiWeb.UserAuth, :mount_current_user}] do
      live "/", ShellLive, :feed
      live "/search", ShellLive, :search
      live "/listings/:id/pending", ShellLive, :listing_pending
      live "/listings/:id", ShellLive, :listing
      live "/users/:id", ShellLive, :user
    end
  end

  scope "/", FlashiWeb do
    pipe_through [:browser, :require_authenticated_user, :require_admin_user]

    live_session :admin, on_mount: [{FlashiWeb.UserAuth, :ensure_admin}] do
      live "/admin", ShellLive, :admin
    end
  end

  scope "/auth", FlashiWeb do
    pipe_through :browser

    get "/vk/start", AuthController, :vk_start
    get "/vk/callback", AuthController, :vk_callback
    post "/email/request", AuthController, :email_request
    get "/email/verify", AuthController, :email_verify
  end

  scope "/auth", FlashiWeb do
    pipe_through [:browser, :require_authenticated_user]

    put "/theme", AuthController, :theme_update
    put "/profile", AuthController, :profile_update
    post "/logout", AuthController, :logout
  end

  scope "/auth", FlashiWeb do
    pipe_through :browser

    post "/dev/admin", AuthController, :dev_admin
    post "/dev/greg", AuthController, :dev_greg
    post "/dev/elza", AuthController, :dev_elza
  end

  scope "/webhooks", FlashiWeb do
    pipe_through :api

    post "/yookassa", WebhookController, :yookassa
  end

  # Other scopes may use custom stacks.
  # scope "/api", FlashiWeb do
  #   pipe_through :api
  # end

  # Enable LiveDashboard and Swoosh mailbox preview in development
  if Application.compile_env(:flashi, :dev_routes) do
    # If you want to use the LiveDashboard in production, you should put
    # it behind authentication and allow only admins to access it.
    # If your application does not have an admins-only section yet,
    # you can use Plug.BasicAuth to set up some basic authentication
    # as long as you are also using SSL (which you should anyway).
    import Phoenix.LiveDashboard.Router

    scope "/dev" do
      pipe_through :browser

      live_dashboard "/dashboard", metrics: FlashiWeb.Telemetry
      forward "/mailbox", Plug.Swoosh.MailboxPreview
    end
  end
end
