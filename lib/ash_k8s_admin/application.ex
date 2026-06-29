defmodule AshK8sAdmin.Application do
  # See https://hexdocs.pm/elixir/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    configure_k8s_client()

    children = [
      {Registry, keys: :unique, name: AshK8s.Registry},
      AshK8sAdminWeb.Telemetry,
      {DNSCluster, query: Application.get_env(:ash_k8s_admin, :dns_cluster_query) || :ignore},
      {Phoenix.PubSub, name: AshK8sAdmin.PubSub},
      {AshK8s.Operator.Supervisor, domain: Demo.Nats},
      {AshK8s.Operator.Supervisor, domain: Demo.DataPipeline},
      AshK8sAdminWeb.Endpoint
    ]

    # See https://hexdocs.pm/elixir/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: AshK8sAdmin.Supervisor]
    Supervisor.start_link(children, opts)
  end

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    AshK8sAdminWeb.Endpoint.config_change(changed, removed)
    :ok
  end

  defp configure_k8s_client do
    k8s_context = Application.get_env(:ash_k8s_admin, :k8s_context)

    cond do
      k8s_context ->
        case AshK8s.Client.Config.from_context(k8s_context) do
          {:ok, config} ->
            Application.put_env(:ash_k8s, :client, AshK8s.Client.new(config))

          {:error, reason} ->
            require Logger
            Logger.warning("ash_k8s_admin: could not load kubeconfig context #{k8s_context}: #{inspect(reason)}")
        end

      Application.get_env(:ash_k8s, :client) ->
        :ok

      true ->
        case AshK8s.Client.Config.resolve() do
          {:ok, config} ->
            Application.put_env(:ash_k8s, :client, AshK8s.Client.new(config))

          {:error, reason} ->
            require Logger
            Logger.warning("ash_k8s_admin: could not resolve K8s client config: #{inspect(reason)}")
        end
    end
  end
end
