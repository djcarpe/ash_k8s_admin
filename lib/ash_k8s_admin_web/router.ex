defmodule AshK8sAdminWeb.Router do
  use AshK8sAdminWeb, :router

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {AshK8sAdminWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
  end

  pipeline :api do
    plug :accepts, ["json"]
  end

  scope "/", AshK8sAdminWeb do
    pipe_through :browser

    live "/", DomainLive.Index, :index

    live "/domains/:domain/resources/:resource", ResourceLive.Index, :index
    live "/domains/:domain/resources/:resource/new", ResourceLive.Form, :new

    live "/domains/:domain/resources/:resource/:namespace/:name",
         ResourceLive.Show,
         :show

    live "/domains/:domain/resources/:resource/:namespace/:name/edit",
         ResourceLive.Form,
         :edit
  end
end
