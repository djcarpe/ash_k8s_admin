defmodule AshK8sAdminWeb.ResourceLive.Index do
  use AshK8sAdminWeb, :live_view

  @impl true
  def mount(%{"domain" => domain_param, "resource" => resource_param}, _session, socket) do
    domain = AshK8sAdmin.find_domain(domain_param)
    resource = domain && AshK8sAdmin.find_resource(domain, resource_param)

    if is_nil(resource) do
      {:ok,
       socket
       |> put_flash(:error, "Domain or resource not found")
       |> push_navigate(to: ~p"/")}
    else
      socket =
        socket
        |> assign(:domain, domain)
        |> assign(:domain_param, domain_param)
        |> assign(:resource, resource)
        |> assign(:resource_param, resource_param)
        |> assign(:page_title, "#{AshK8sAdmin.resource_display_name(resource)} — Ash K8s Admin")
        |> assign(:confirm_delete, nil)
        |> assign(:loading, true)
        |> assign(:error, nil)
        |> assign(:records, [])

      if connected?(socket), do: send(self(), :load)

      {:ok, socket}
    end
  end

  @impl true
  def handle_info(:load, socket) do
    case AshK8sAdmin.read_resources(socket.assigns.resource) do
      {:ok, records} ->
        {:noreply, assign(socket, records: records, loading: false, error: nil)}

      {:error, reason} ->
        {:noreply, assign(socket, loading: false, error: inspect(reason))}
    end
  end

  @impl true
  def handle_event("refresh", _params, socket) do
    send(self(), :load)
    {:noreply, assign(socket, loading: true, error: nil)}
  end

  @impl true
  def handle_event("confirm_delete", %{"namespace" => ns, "name" => name}, socket) do
    {:noreply, assign(socket, confirm_delete: {ns, name})}
  end

  @impl true
  def handle_event("cancel_delete", _params, socket) do
    {:noreply, assign(socket, confirm_delete: nil)}
  end

  @impl true
  def handle_event("delete", %{"namespace" => ns, "name" => name}, socket) do
    resource = socket.assigns.resource

    result =
      with {:ok, records} <- AshK8sAdmin.read_resources(resource, namespace: ns),
           record when not is_nil(record) <- Enum.find(records, &(&1.name == name && &1.namespace == ns)) do
        AshK8sAdmin.delete_resource(record)
      else
        nil -> {:error, "Resource not found"}
        err -> err
      end

    case result do
      :ok ->
        send(self(), :load)

        {:noreply,
         socket
         |> assign(confirm_delete: nil)
         |> put_flash(:info, "#{name} deleted successfully")}

      {:error, reason} ->
        {:noreply,
         socket
         |> assign(confirm_delete: nil)
         |> put_flash(:error, "Delete failed: #{inspect(reason)}")}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="space-y-6">
      <.breadcrumb domain={@domain} domain_param={@domain_param} resource={@resource} />

      <div class="flex items-center justify-between gap-4">
        <div>
          <h1 class="text-2xl font-bold">{AshK8sAdmin.resource_display_name(@resource)}</h1>
          <p class="text-sm text-base-content/60 mt-0.5 font-mono">
            {AshK8sAdmin.resource_api_version(@resource)}
            <span :if={AshK8sAdmin.namespaced?(@resource)} class="ml-1 badge badge-ghost badge-xs">
              namespaced
            </span>
            <span :if={!AshK8sAdmin.namespaced?(@resource)} class="ml-1 badge badge-ghost badge-xs">
              cluster-scoped
            </span>
          </p>
        </div>
        <div class="flex gap-2">
          <button
            phx-click="refresh"
            class="btn btn-ghost btn-sm gap-2"
            disabled={@loading}
          >
            <.icon name="hero-arrow-path" class={"size-4 #{if @loading, do: "animate-spin"}"} />
            Refresh
          </button>
          <.link
            :if={AshK8sAdmin.has_action?(@resource, :create)}
            navigate={~p"/domains/#{@domain_param}/resources/#{@resource_param}/new"}
            class="btn btn-primary btn-sm gap-2"
          >
            <.icon name="hero-plus" class="size-4" /> New {AshK8sAdmin.resource_display_name(@resource)}
          </.link>
        </div>
      </div>

      <div :if={@error} class="alert alert-error">
        <.icon name="hero-x-circle" class="size-5 shrink-0" />
        <div>
          <p class="font-medium">Failed to load resources</p>
          <p class="text-sm mt-1">{@error}</p>
        </div>
      </div>

      <div :if={@loading && @records == []} class="flex justify-center py-12">
        <span class="loading loading-spinner loading-lg text-primary"></span>
      </div>

      <div :if={!@loading && @records == [] && is_nil(@error)} class="text-center py-12 text-base-content/40">
        <.icon name="hero-cube" class="size-12 mx-auto mb-3 opacity-30" />
        <p class="text-lg font-medium">No {AshK8sAdmin.resource_plural(@resource)} found</p>
        <p class="text-sm mt-1">Create one to get started</p>
      </div>

      <div :if={@records != []} class="overflow-x-auto rounded-lg border border-base-200">
        <table class="table table-zebra w-full">
          <thead>
            <tr>
              <th>Name</th>
              <th :if={AshK8sAdmin.namespaced?(@resource)}>Namespace</th>
              <th>UID</th>
              <th>Resource Version</th>
              <th class="text-right">Actions</th>
            </tr>
          </thead>
          <tbody>
            <tr :for={record <- @records} class="hover">
              <td class="font-medium font-mono text-sm">
                <.link
                  navigate={record_path(@domain_param, @resource_param, record)}
                  class="link link-hover text-primary"
                >
                  {record.name}
                </.link>
              </td>
              <td :if={AshK8sAdmin.namespaced?(@resource)}>
                <span class="badge badge-ghost badge-sm">{record.namespace}</span>
              </td>
              <td class="font-mono text-xs text-base-content/50">
                {truncate_uid(record.uid)}
              </td>
              <td class="font-mono text-xs text-base-content/50">
                {record.resource_version}
              </td>
              <td class="text-right">
                <div class="flex justify-end gap-1">
                  <.link
                    navigate={record_path(@domain_param, @resource_param, record)}
                    class="btn btn-ghost btn-xs gap-1"
                  >
                    <.icon name="hero-eye" class="size-3.5" /> View
                  </.link>
                  <.link
                    :if={AshK8sAdmin.has_action?(@resource, :update)}
                    navigate={record_edit_path(@domain_param, @resource_param, record)}
                    class="btn btn-ghost btn-xs gap-1"
                  >
                    <.icon name="hero-pencil" class="size-3.5" /> Edit
                  </.link>
                  <button
                    :if={AshK8sAdmin.has_action?(@resource, :destroy)}
                    phx-click="confirm_delete"
                    phx-value-namespace={record.namespace}
                    phx-value-name={record.name}
                    class="btn btn-ghost btn-xs text-error gap-1"
                  >
                    <.icon name="hero-trash" class="size-3.5" /> Delete
                  </button>
                </div>
              </td>
            </tr>
          </tbody>
        </table>
      </div>

      <.delete_modal
        :if={@confirm_delete}
        namespace={elem(@confirm_delete, 0)}
        name={elem(@confirm_delete, 1)}
      />
    </div>
    """
  end

  defp breadcrumb(assigns) do
    ~H"""
    <nav class="breadcrumbs text-sm">
      <ul>
        <li><.link navigate={~p"/"}>Operators</.link></li>
        <li>{AshK8sAdmin.operator_name(@domain)}</li>
        <li>{AshK8sAdmin.resource_display_name(@resource)}</li>
      </ul>
    </nav>
    """
  end

  defp delete_modal(assigns) do
    ~H"""
    <div class="modal modal-open">
      <div class="modal-box">
        <h3 class="font-bold text-lg">Confirm Deletion</h3>
        <p class="py-4">
          Are you sure you want to delete <span class="font-mono font-bold">{@name}</span>
          <span :if={@namespace}> in namespace <span class="badge badge-ghost">{@namespace}</span></span>?
          This action cannot be undone.
        </p>
        <div class="modal-action">
          <button phx-click="cancel_delete" class="btn btn-ghost">Cancel</button>
          <button
            phx-click="delete"
            phx-value-namespace={@namespace}
            phx-value-name={@name}
            class="btn btn-error"
          >
            Delete
          </button>
        </div>
      </div>
      <div class="modal-backdrop" phx-click="cancel_delete"></div>
    </div>
    """
  end

  defp record_path(domain_param, resource_param, record) do
    ns = record.namespace || "default"
    ~p"/domains/#{domain_param}/resources/#{resource_param}/#{ns}/#{record.name}"
  end

  defp record_edit_path(domain_param, resource_param, record) do
    ns = record.namespace || "default"
    ~p"/domains/#{domain_param}/resources/#{resource_param}/#{ns}/#{record.name}/edit"
  end

  defp truncate_uid(nil), do: "—"
  defp truncate_uid(uid), do: String.slice(uid, 0, 8) <> "…"
end
