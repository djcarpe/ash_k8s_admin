defmodule AshK8sAdminWeb.ErrorJSONTest do
  use AshK8sAdminWeb.ConnCase, async: true

  test "renders 404" do
    assert AshK8sAdminWeb.ErrorJSON.render("404.json", %{}) == %{errors: %{detail: "Not Found"}}
  end

  test "renders 500" do
    assert AshK8sAdminWeb.ErrorJSON.render("500.json", %{}) ==
             %{errors: %{detail: "Internal Server Error"}}
  end
end
