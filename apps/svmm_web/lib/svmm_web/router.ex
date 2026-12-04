defmodule SvmmWeb.Router do
  use SvmmWeb, :router

  import SvmmWeb.UserAuth,
    only: [fetch_current_user: 2, require_authenticated_user: 2, redirect_if_authenticated: 2]

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {SvmmWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
    plug :fetch_current_user
  end

  pipeline :api do
    plug :accepts, ["json"]
  end

  scope "/", SvmmWeb do
    pipe_through [:browser, :redirect_if_authenticated]

    get "/login", SessionController, :new
    post "/login", SessionController, :create
  end

  scope "/", SvmmWeb do
    pipe_through :browser

    delete "/logout", SessionController, :delete
  end

  scope "/", SvmmWeb do
    pipe_through [:browser, :require_authenticated_user]

    live_session :authenticated,
      on_mount: [{SvmmWeb.UserAuth, :require_authenticated}, SvmmWeb.LiveRefresh] do
      live "/", OverviewLive
      live "/server", ServerLive
      live "/clusters", ClusterLive.Index
      live "/hosts", HostLive.Index
      live "/hosts/:uuid", HostLive.Show
      live "/vms", VmLive.Index
      live "/vms/new", VmLive.New
      live "/vms/:agent_id/:uuid", VmLive.Show
      live "/vms/:agent_id/:uuid/console", VmLive.Console
    end
  end

  # Other scopes may use custom stacks.
  # scope "/api", SvmmWeb do
  #   pipe_through :api
  # end

  # Enable LiveDashboard in development
  if Application.compile_env(:svmm_web, :dev_routes) do
    # If you want to use the LiveDashboard in production, you should put
    # it behind authentication and allow only admins to access it.
    # If your application does not have an admins-only section yet,
    # you can use Plug.BasicAuth to set up some basic authentication
    # as long as you are also using SSL (which you should anyway).
    import Phoenix.LiveDashboard.Router

    scope "/dev" do
      pipe_through :browser

      live_dashboard "/dashboard", metrics: SvmmWeb.Telemetry
    end
  end
end
