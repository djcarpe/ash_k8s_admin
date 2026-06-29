defmodule AshK8sAdminWeb.ResourceLive.Form do
  use AshK8sAdminWeb, :live_view

  @impl true
  def mount(params, _session, socket) do
    %{"domain" => domain_param, "resource" => resource_param} = params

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
        |> assign(:errors, %{})
        |> assign(:submitting, false)

      {:ok, socket}
    end
  end

  @impl true
  def handle_params(params, _uri, socket) do
    socket = apply_action(socket, socket.assigns.live_action, params)
    {:noreply, socket}
  end

  defp apply_action(socket, :new, _params) do
    resource = socket.assigns.resource

    socket
    |> assign(:page_title, "New #{AshK8sAdmin.resource_display_name(resource)} — Ash K8s Admin")
    |> assign(:record, nil)
    |> assign(:form_data, %{
      "name" => "",
      "namespace" => "default",
      "spec" => "{}",
      "labels" => "{}",
      "annotations" => "{}"
    })
  end

  defp apply_action(socket, :edit, %{"namespace" => ns, "name" => name}) do
    resource = socket.assigns.resource

    socket =
      socket
      |> assign(:page_title, "Edit #{name} — Ash K8s Admin")
      |> assign(:namespace, ns)
      |> assign(:name, name)

    case AshK8sAdmin.get_resource(resource, ns, name) do
      {:ok, record} ->
        socket
        |> assign(:record, record)
        |> assign(:form_data, %{
          "name" => record.name,
          "namespace" => record.namespace || ns,
          "spec" => AshK8sAdmin.pretty_json(record.spec),
          "labels" => AshK8sAdmin.pretty_json(record.labels),
          "annotations" => AshK8sAdmin.pretty_json(record.annotations)
        })

      {:error, :not_found} ->
        socket
        |> put_flash(:error, "Resource not found")
        |> push_navigate(
          to:
            ~p"/domains/#{socket.assigns.domain_param}/resources/#{socket.assigns.resource_param}"
        )

      {:error, reason} ->
        socket
        |> put_flash(:error, "Failed to load resource: #{inspect(reason)}")
        |> push_navigate(
          to:
            ~p"/domains/#{socket.assigns.domain_param}/resources/#{socket.assigns.resource_param}"
        )
    end
  end

  @impl true
  def handle_event("validate", %{"resource_form" => params}, socket) do
    errors = validate_json_fields(params)
    {:noreply, assign(socket, errors: errors, form_data: params)}
  end

  @impl true
  def handle_event("save", %{"resource_form" => params}, socket) do
    errors = validate_json_fields(params)

    if errors != %{} do
      {:noreply, assign(socket, errors: errors, form_data: params)}
    else
      {:noreply, socket |> assign(submitting: true) |> do_save(params)}
    end
  end

  defp do_save(socket, params) do
    %{"spec" => spec_json, "labels" => labels_json, "annotations" => annotations_json} = params

    {:ok, spec} = AshK8sAdmin.decode_json(spec_json)
    {:ok, labels} = AshK8sAdmin.decode_json(labels_json)
    {:ok, annotations} = AshK8sAdmin.decode_json(annotations_json)

    case socket.assigns.live_action do
      :new ->
        attrs = %{
          name: params["name"],
          namespace: params["namespace"],
          spec: spec,
          labels: labels,
          annotations: annotations
        }

        case AshK8sAdmin.create_resource(socket.assigns.resource, attrs) do
          {:ok, record} ->
            ns = record.namespace || params["namespace"] || "default"

            socket
            |> assign(submitting: false)
            |> put_flash(:info, "#{record.name} created successfully")
            |> push_navigate(
              to:
                ~p"/domains/#{socket.assigns.domain_param}/resources/#{socket.assigns.resource_param}/#{ns}/#{record.name}"
            )

          {:error, %Ash.Error.Invalid{} = error} ->
            socket
            |> assign(submitting: false)
            |> assign(errors: ash_errors_to_map(error))

          {:error, reason} ->
            socket
            |> assign(submitting: false)
            |> put_flash(:error, "Create failed: #{inspect(reason)}")
        end

      :edit ->
        attrs = %{spec: spec, labels: labels, annotations: annotations}

        case AshK8sAdmin.update_resource(socket.assigns.record, attrs) do
          {:ok, record} ->
            ns = record.namespace || socket.assigns.namespace

            socket
            |> assign(submitting: false)
            |> put_flash(:info, "#{record.name} updated successfully")
            |> push_navigate(
              to:
                ~p"/domains/#{socket.assigns.domain_param}/resources/#{socket.assigns.resource_param}/#{ns}/#{record.name}"
            )

          {:error, %Ash.Error.Invalid{} = error} ->
            socket
            |> assign(submitting: false)
            |> assign(errors: ash_errors_to_map(error))

          {:error, reason} ->
            socket
            |> assign(submitting: false)
            |> put_flash(:error, "Update failed: #{inspect(reason)}")
        end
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
        live_action={@live_action}
        record={@record}
      />

      <div>
        <h1 class="text-2xl font-bold">
          {if @live_action == :new,
            do: "New #{AshK8sAdmin.resource_display_name(@resource)}",
            else: "Edit #{@form_data["name"]}"}
        </h1>
        <p class="text-sm text-base-content/60 mt-1 font-mono">
          {AshK8sAdmin.resource_api_version(@resource)} / {AshK8sAdmin.resource_display_name(@resource)}
        </p>
      </div>

      <form
        phx-submit="save"
        phx-change="validate"
        class="space-y-6 max-w-3xl"
      >
        <div class="card card-border bg-base-100">
          <div class="card-body gap-4">
            <h2 class="font-semibold text-base-content/70 text-sm uppercase tracking-wider">
              Identity
            </h2>

            <.form_field
              label="Name"
              name="resource_form[name]"
              value={@form_data["name"]}
              error={@errors["name"]}
              readonly={@live_action == :edit}
              placeholder="my-resource"
              required
              mono
            />

            <.form_field
              :if={AshK8sAdmin.namespaced?(@resource)}
              label="Namespace"
              name="resource_form[namespace]"
              value={@form_data["namespace"]}
              error={@errors["namespace"]}
              readonly={@live_action == :edit}
              placeholder="default"
              required
              mono
            />
          </div>
        </div>

        <div class="card card-border bg-base-100">
          <div class="card-body gap-4">
            <div class="flex items-center justify-between">
              <h2 class="font-semibold text-base-content/70 text-sm uppercase tracking-wider">
                Spec
              </h2>
              <span class="text-xs text-base-content/40">JSON object</span>
            </div>
            <.json_textarea
              name="resource_form[spec]"
              value={@form_data["spec"]}
              error={@errors["spec"]}
              rows={12}
            />
          </div>
        </div>

        <div class="card card-border bg-base-100">
          <div class="card-body gap-4">
            <div class="flex items-center justify-between">
              <h2 class="font-semibold text-base-content/70 text-sm uppercase tracking-wider">
                Labels
              </h2>
              <span class="text-xs text-base-content/40">JSON object</span>
            </div>
            <.json_textarea
              name="resource_form[labels]"
              value={@form_data["labels"]}
              error={@errors["labels"]}
              rows={4}
            />
          </div>
        </div>

        <div class="card card-border bg-base-100">
          <div class="card-body gap-4">
            <div class="flex items-center justify-between">
              <h2 class="font-semibold text-base-content/70 text-sm uppercase tracking-wider">
                Annotations
              </h2>
              <span class="text-xs text-base-content/40">JSON object</span>
            </div>
            <.json_textarea
              name="resource_form[annotations]"
              value={@form_data["annotations"]}
              error={@errors["annotations"]}
              rows={4}
            />
          </div>
        </div>

        <div class="flex gap-3">
          <button type="submit" class="btn btn-primary gap-2" disabled={@submitting}>
            <span :if={@submitting} class="loading loading-spinner loading-sm"></span>
            {if @live_action == :new, do: "Create", else: "Update"}
            {AshK8sAdmin.resource_display_name(@resource)}
          </button>
          <.link
            navigate={cancel_path(@domain_param, @resource_param, @live_action, @record)}
            class="btn btn-ghost"
          >
            Cancel
          </.link>
        </div>
      </form>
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
        <li :if={@live_action == :edit && @record} class="font-mono">
          <.link navigate={~p"/domains/#{@domain_param}/resources/#{@resource_param}/#{@record.namespace || "default"}/#{@record.name}"}>
            {@record.name}
          </.link>
        </li>
        <li>{if @live_action == :new, do: "New", else: "Edit"}</li>
      </ul>
    </nav>
    """
  end

  attr :label, :string, required: true
  attr :name, :string, required: true
  attr :value, :string, default: ""
  attr :error, :string, default: nil
  attr :readonly, :boolean, default: false
  attr :placeholder, :string, default: ""
  attr :required, :boolean, default: false
  attr :mono, :boolean, default: false

  defp form_field(assigns) do
    ~H"""
    <div class="form-control gap-1">
      <label class="label py-0">
        <span class="label-text font-medium">
          {@label}
          <span :if={@required} class="text-error">*</span>
        </span>
      </label>
      <input
        type="text"
        name={@name}
        value={@value}
        placeholder={@placeholder}
        readonly={@readonly}
        class={"input input-bordered w-full #{if @mono, do: "font-mono"} #{if @readonly, do: "input-disabled opacity-70"} #{if @error, do: "input-error"}"}
      />
      <p :if={@error} class="text-error text-sm mt-1">{@error}</p>
    </div>
    """
  end

  attr :name, :string, required: true
  attr :value, :string, default: "{}"
  attr :error, :string, default: nil
  attr :rows, :integer, default: 8

  defp json_textarea(assigns) do
    ~H"""
    <div class="form-control gap-1">
      <textarea
        name={@name}
        rows={@rows}
        class={"textarea textarea-bordered font-mono text-sm w-full #{if @error, do: "textarea-error"}"}
        spellcheck="false"
      >{@value}</textarea>
      <p :if={@error} class="text-error text-sm mt-1">{@error}</p>
    </div>
    """
  end

  defp validate_json_fields(params) do
    ["spec", "labels", "annotations"]
    |> Enum.reduce(%{}, fn field, errors ->
      case AshK8sAdmin.decode_json(params[field]) do
        {:ok, _} -> errors
        {:error, msg} -> Map.put(errors, field, msg)
      end
    end)
  end

  defp ash_errors_to_map(%Ash.Error.Invalid{errors: errors}) do
    Enum.reduce(errors, %{}, fn error, acc ->
      field = to_string(error.field || "base")
      msg = error.message || inspect(error)
      Map.put(acc, field, msg)
    end)
  end

  defp cancel_path(domain_param, resource_param, :new, _record) do
    ~p"/domains/#{domain_param}/resources/#{resource_param}"
  end

  defp cancel_path(domain_param, resource_param, :edit, record) when not is_nil(record) do
    ns = record.namespace || "default"
    ~p"/domains/#{domain_param}/resources/#{resource_param}/#{ns}/#{record.name}"
  end

  defp cancel_path(domain_param, resource_param, :edit, nil) do
    ~p"/domains/#{domain_param}/resources/#{resource_param}"
  end
end
