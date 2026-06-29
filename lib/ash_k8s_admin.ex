defmodule AshK8sAdmin do
  @moduledoc """
  Helper functions for the Ash K8s Admin UI.

  Configure which domains to manage in your application config:

      config :ash_k8s_admin, :domains, [MyApp.MyOperatorDomain]
  """

  alias AshK8s.Operator.Info, as: OperatorInfo
  alias AshK8s.Resource.Info, as: ResourceInfo

  @doc "Returns the list of configured ash_k8s operator domains."
  def configured_domains do
    Application.get_env(:ash_k8s_admin, :domains, [])
  end

  @doc "Converts a module atom to a URL-safe dot-separated string."
  def module_to_param(module) when is_atom(module) do
    module |> Module.split() |> Enum.join(".")
  end

  @doc "Finds a domain from a URL param string, returning nil if not in the configured list."
  def find_domain(param) do
    Enum.find(configured_domains(), &(module_to_param(&1) == param))
  end

  @doc "Finds a resource from a URL param string, returning nil if not in the domain's resources."
  def find_resource(domain, param) do
    domain
    |> k8s_resources()
    |> Enum.find(&(module_to_param(&1) == param))
  end

  @doc "Returns only resources using the AshK8s.Resource extension."
  def k8s_resources(domain) do
    domain
    |> Ash.Domain.Info.resources()
    |> Enum.filter(&uses_k8s_extension?/1)
  end

  @doc "Returns the operator name for a domain."
  def operator_name(domain) do
    OperatorInfo.name!(domain)
  rescue
    _ -> module_to_param(domain)
  end

  @doc "Returns the operator namespace for a domain."
  def operator_namespace(domain) do
    OperatorInfo.namespace!(domain)
  rescue
    _ -> "default"
  end

  @doc "Returns true if leader election is enabled for a domain."
  def leader_election?(domain) do
    OperatorInfo.leader_election?(domain)
  rescue
    _ -> false
  end

  @doc "Returns the watches configured on a domain."
  def watches(domain) do
    OperatorInfo.watches!(domain)
  rescue
    _ -> []
  end

  @doc "Returns the Kubernetes Kind string for a resource."
  def resource_display_name(resource) do
    ResourceInfo.kind!(resource)
  rescue
    _ -> resource |> Module.split() |> List.last()
  end

  @doc "Returns the full API version string (e.g. `widgets.example.com/v1`)."
  def resource_api_version(resource) do
    ResourceInfo.api_version!(resource)
  rescue
    _ -> "unknown/v1"
  end

  @doc "Returns the plural resource name (e.g. `widgets`)."
  def resource_plural(resource) do
    ResourceInfo.plural!(resource)
  rescue
    _ -> resource |> Module.split() |> List.last() |> String.downcase() |> Kernel.<>("s")
  end

  @doc "Returns the resource scope (`:namespaced` or `:cluster`)."
  def resource_scope(resource) do
    ResourceInfo.scope!(resource)
  rescue
    _ -> :namespaced
  end

  @doc "Returns true if the resource is namespace-scoped."
  def namespaced?(resource), do: resource_scope(resource) == :namespaced

  @doc "Returns true if the resource module has the named Ash action."
  def has_action?(resource, action_name) do
    resource
    |> Ash.Resource.Info.actions()
    |> Enum.any?(&(&1.name == action_name))
  end

  @doc """
  Reads all instances of a resource from the Kubernetes API.
  Accepts optional `namespace` for namespaced resources.
  Returns `{:ok, records}` or `{:error, reason}`.
  """
  def read_resources(resource, opts \\ []) do
    namespace = Keyword.get(opts, :namespace)

    query =
      if namespace && namespaced?(resource) do
        resource |> Ash.Query.set_context(%{namespace: namespace})
      else
        Ash.Query.new(resource)
      end

    Ash.read(query)
  rescue
    e -> {:error, Exception.message(e)}
  end

  @doc """
  Reads a single resource by namespace and name.
  Returns `{:ok, record}`, `{:error, :not_found}`, or `{:error, reason}`.
  """
  def get_resource(resource, namespace, name) do
    with {:ok, records} <- read_resources(resource, namespace: namespace) do
      case Enum.find(records, &(&1.name == name && (is_nil(namespace) || &1.namespace == namespace))) do
        nil -> {:error, :not_found}
        record -> {:ok, record}
      end
    end
  end

  @doc "Creates a resource via the `:create` Ash action."
  def create_resource(resource, attrs) do
    resource
    |> Ash.Changeset.for_create(:create, attrs)
    |> Ash.create()
  rescue
    e -> {:error, Exception.message(e)}
  end

  @doc "Updates a resource via the `:update` Ash action."
  def update_resource(record, attrs) do
    record
    |> Ash.Changeset.for_update(:update, attrs)
    |> Ash.update()
  rescue
    e -> {:error, Exception.message(e)}
  end

  @doc "Destroys a resource via the `:destroy` Ash action."
  def delete_resource(record) do
    record
    |> Ash.Changeset.for_destroy(:destroy)
    |> Ash.destroy()
  rescue
    e -> {:error, Exception.message(e)}
  end

  @doc "Formats a map as indented JSON for display."
  def pretty_json(nil), do: "{}"
  def pretty_json(map) when map == %{}, do: "{}"

  def pretty_json(value) do
    case Jason.encode(value, pretty: true) do
      {:ok, json} -> json
      _ -> inspect(value)
    end
  end

  @doc "Decodes a JSON string into a map, returning `{:ok, map}` or `{:error, message}`."
  def decode_json(""), do: {:ok, %{}}
  def decode_json(nil), do: {:ok, %{}}

  def decode_json(str) do
    case Jason.decode(str) do
      {:ok, map} when is_map(map) -> {:ok, map}
      {:ok, _} -> {:error, "Must be a JSON object"}
      {:error, %Jason.DecodeError{} = e} -> {:error, "Invalid JSON: #{Exception.message(e)}"}
    end
  end

  defp uses_k8s_extension?(resource) do
    resource
    |> Spark.extensions()
    |> Enum.member?(AshK8s.Resource)
  rescue
    _ -> false
  end
end
