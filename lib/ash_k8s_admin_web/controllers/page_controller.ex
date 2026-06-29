defmodule AshK8sAdminWeb.PageController do
  use AshK8sAdminWeb, :controller

  def home(conn, _params) do
    render(conn, :home)
  end
end
