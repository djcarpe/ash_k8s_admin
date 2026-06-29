defmodule AshK8sAdminWeb.ResourceLive.Show do
  use AshK8sAdminWeb, :live_view

  @impl true
  def mount(
        %{
          "domain" => domain_param,
          "resource" => resource_param,
          "namespace" => namespace,
          "name" => name
        },
        _session,
        socket
      ) do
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
        |> assign(:namespace, namespace)
        |> assign(:name, name)
        |> assign(:record, nil)
        |> assign(:loading, true)
        |> assign(:error, nil)
        |> assign(:confirm_delete, false)
        |> assign(:page_title, "#{name} — Ash K8s Admin")

      if connected?(socket), do: send(self(), :load)

      {:ok, socket}
    end
  end

  @impl true
  def handle_info(:load, socket) do
    %{resource: resource, namespace: namespace, name: name} = socket.assigns

    case AshK8sAdmin.get_resource(resource, namespace, name) do
      {:ok, record} ->
        {:noreply, assign(socket, record: record, loading: false, error: nil)}

      {:error, :not_found} ->
        {:noreply, assign(socket, loading: false, error: "Resource not found")}

      {:error, reason} ->
        {:noreply, assign(socket, loading: false, error: inspect(reason))}
    end
  end

  @impl true
  def handle_event("confirm_delete", _params, socket) do
    {:noreply, assign(socket, confirm_delete: true)}
  end

  @impl true
  def handle_event("cancel_delete", _params, socket) do
    {:noreply, assign(socket, confirm_delete: false)}
  end

  @impl true
  def handle_event("delete", _params, socket) do
    case AshK8sAdmin.delete_resource(socket.assigns.record) do
      :ok ->
        {:noreply,
         socket
         |> put_flash(:info, "#{socket.assigns.name} deleted successfully")
         |> push_navigate(
           to:
             ~p"/domains/#{socket.assigns.domain_param}/resources/#{socket.assigns.resource_param}"
         )}

      {:error, reason} ->
        {:noreply,
         socket
         |> assign(confirm_delete: false)
         |> put_flash(:error, "Delete failed: #{inspect(reason)}")}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="space-y-6">
      <.breadcrumb
        domain={@domain}
        domain_param={@domain_param}
        resource={@resource}
        resource_param={@resource_param}
        name={@name}
      />

      <div :if={@loading} class="flex justify-center py-12">
        <span class="loading loading-spinner loading-lg text-primary"></span>
      </div>

      <div :if={@error} class="alert alert-error">
        <.icon name="hero-x-circle" class="size-5 shrink-0" />
        <div>
          <p class="font-medium">Error</p>
          <p class="text-sm mt-1">{@error}</p>
        </div>
      </div>

      <div :if={@record} class="space-y-6">
        <div class="flex items-start justify-between gap-4">
          <div>
            <div class="flex items-center gap-2">
              <h1 class="text-2xl font-bold font-mono">{@record.name}</h1>
              <span
                :if={AshK8sAdmin.namespaced?(@resource)}
                class="badge badge-ghost"
              >
                {@record.namespace}
              </span>
            </div>
            <p class="text-sm text-base-content/60 mt-1 font-mono">
              {AshK8sAdmin.resource_api_version(@resource)} / {AshK8sAdmin.resource_display_name(@resource)}
            </p>
          </div>
          <div class="flex gap-2 shrink-0">
            <.link
              :if={AshK8sAdmin.has_action?(@resource, :update)}
              navigate={
                ~p"/domains/#{@domain_param}/resources/#{@resource_param}/#{@namespace}/#{@name}/edit"
              }
              class="btn btn-outline btn-sm gap-2"
            >
              <.icon name="hero-pencil" class="size-4" /> Edit
            </.link>
            <button
              :if={AshK8sAdmin.has_action?(@resource, :destroy)}
              phx-click="confirm_delete"
              class="btn btn-error btn-outline btn-sm gap-2"
            >
              <.icon name="hero-trash" class="size-4" /> Delete
            </button>
          </div>
        </div>

        <div class="grid grid-cols-1 gap-6 lg:grid-cols-2">
          <.detail_card title="Metadata">
            <.detail_row label="Name" value={@record.name} mono />
            <.detail_row :if={AshK8sAdmin.namespaced?(@resource)} label="Namespace" value={@record.namespace} mono />
            <.detail_row label="UID" value={@record.uid} mono />
            <.detail_row label="Resource Version" value={@record.resource_version} mono />
            <.detail_row label="Generation" value={to_string(@record.generation)} />
            <.detail_row label="API Version" value={AshK8sAdmin.resource_api_version(@resource)} mono />
            <.detail_row label="Kind" value={AshK8sAdmin.resource_display_name(@resource)} />
          </.detail_card>

          <.detail_card :if={@record.status != %{} && !is_nil(@record.status)} title="Status">
            <.json_display value={@record.status} />
          </.detail_card>
        </div>

        <.detail_card title="Spec">
          <.json_display value={@record.spec} />
        </.detail_card>

        <div class="grid grid-cols-1 gap-6 lg:grid-cols-2">
          <.detail_card :if={@record.labels != %{} && !is_nil(@record.labels)} title="Labels">
            <div class="flex flex-wrap gap-1">
              <span
                :for={{k, v} <- @record.labels}
                class="badge badge-ghost badge-sm font-mono"
              >
                {k}={v}
              </span>
            </div>
          </.detail_card>

          <.detail_card
            :if={@record.annotations != %{} && !is_nil(@record.annotations)}
            title="Annotations"
          >
            <.json_display value={@record.annotations} />
          </.detail_card>
        </div>
      </div>

      <.delete_modal :if={@confirm_delete} name={@name} />
    </div>
    """
  end

  defp breadcrumb(assigns) do
    ~H"""
    <nav class="breadcrumbs text-sm">
      <ul>
        <li><.link navigate={~p"/"}>Operators</.link></li>
        <li>
          <.link navigate={~p"/domains/#{@domain_param}/resources/#{@resource_param}"}>
            {AshK8sAdmin.resource_display_name(@resource)}
          </.link>
        </li>
        <li class="font-mono">{@name}</li>
      </ul>
    </nav>
    """
  end

  defp detail_card(assigns) do
    ~H"""
    <div class="card card-border bg-base-100">
      <div class="card-body gap-3">
        <h3 class="font-semibold text-base-content/70 text-sm uppercase tracking-wider">
          {@title}
        </h3>
        {render_slot(@inner_block)}
      </div>
    </div>
    """
  end

  defp detail_row(assigns) do
    assigns = assign_new(assigns, :mono, fn -> false end)

    ~H"""
    <div class="flex gap-3 py-1 border-b border-base-200 last:border-0">
      <span class="text-sm text-base-content/60 w-36 shrink-0">{@label}</span>
      <span class={"text-sm font-medium truncate #{if @mono, do: "font-mono"}"}>{@value}</span>
    </div>
    """
  end

  defp json_display(assigns) do
    ~H"""
    <pre class="text-xs bg-base-200 rounded-lg p-3 overflow-x-auto whitespace-pre-wrap break-words">{AshK8sAdmin.pretty_json(@value)}</pre>
    """
  end

  defp delete_modal(assigns) do
    ~H"""
    <div class="modal modal-open">
      <div class="modal-box">
        <h3 class="font-bold text-lg">Confirm Deletion</h3>
        <p class="py-4">
          Are you sure you want to delete <span class="font-mono font-bold">{@name}</span>?
          This action cannot be undone.
        </p>
        <div class="modal-action">
          <button phx-click="cancel_delete" class="btn btn-ghost">Cancel</button>
          <button phx-click="delete" class="btn btn-error">Delete</button>
        </div>
      </div>
      <div class="modal-backdrop" phx-click="cancel_delete"></div>
    </div>
    """
  end
end
