defmodule Demo.DataPipeline.RedpandaController do
  @moduledoc """
  Reconciles `Demo.DataPipeline.RedpandaConnector` custom resources.

  For each RedpandaConnector the controller ensures two child resources exist:

  | Resource          | Kind       | Purpose                                        |
  |-------------------|------------|------------------------------------------------|
  | `{name}-config`   | ConfigMap  | Redpanda Connect pipeline YAML                 |
  | `{name}`          | Deployment | Redpanda Connect pod mounting the ConfigMap    |

  The generated pipeline reads from an HTTP endpoint (or a built-in generator)
  and writes each message to a Redis list, demonstrating a complete
  source → sink pipeline managed entirely by CRDs.

  ## Supported spec fields

      spec:
        image:     ghcr.io/redpanda-data/connect:4
        redisHost: my-redis.default.svc.cluster.local
        redisPort: 6379
        inputType: http_server   # "http_server" or "generate"
        outputKey: messages      # Redis list key

  ## Pipeline YAML written to the ConfigMap

  ### http_server input

      input:
        http_server:
          path: /post    # attaches to the management server on port 4195

      output:
        redis_list:
          url: redis://<redisHost>:<redisPort>
          key: <outputKey>

  ### generate input (self-seeding, useful for smoke tests)

      input:
        generate:
          mapping: 'root = {"message": "hello from redpanda connect", "ts": now()}'
          interval: 5s

      output:
        redis_list:
          url: redis://<redisHost>:<redisPort>
          key: <outputKey>

  ## End-to-end test (http_server mode)

      kubectl port-forward deploy/my-pipeline 4195 &
      curl -X POST http://localhost:4195/post -d '{"hello":"world"}'
      kubectl exec -it deploy/my-redis -- redis-cli LRANGE messages 0 -1
  """

  use AshK8s.Controller, resource: Demo.DataPipeline.RedpandaConnector

  require Logger

  alias AshK8s.Resource.Info

  @field_manager "data-pipeline-operator"

  @impl true
  def reconcile(%Demo.DataPipeline.RedpandaConnector{} = connector, context, _opts) do
    Logger.info("[RedpandaController] reconciling #{connector.namespace}/#{connector.name}")

    image      = connector.spec["image"]      || "ghcr.io/redpanda-data/connect:4"
    redis_host = connector.spec["redisHost"]  || "redis.default.svc.cluster.local"
    redis_port = connector.spec["redisPort"]  || 6379
    input_type = connector.spec["inputType"]  || "http_server"
    output_key = connector.spec["outputKey"]  || "messages"

    with :ok <- apply_config(connector, redis_host, redis_port, input_type, output_key, context),
         :ok <- apply_deployment(connector, image, context) do
      phase = if deployment_ready?(connector.name, connector.namespace, context), do: "Ready", else: "Progressing"

      case update_status(connector, phase, context) do
        :ok when phase == "Ready" ->
          Logger.info("[RedpandaController] #{connector.namespace}/#{connector.name} is Ready")
          :ok

        :ok ->
          Logger.info("[RedpandaController] #{connector.namespace}/#{connector.name} still Progressing — requeuing")
          {:requeue, 5_000}

        {:error, reason} ->
          Logger.error("[RedpandaController] status update failed: #{inspect(reason)}")
          {:requeue, 15_000}
      end
    else
      {:error, reason} ->
        Logger.error("[RedpandaController] failed #{connector.namespace}/#{connector.name}: #{inspect(reason)}")
        {:requeue, 15_000}
    end
  end

  @impl true
  def finalize(%Demo.DataPipeline.RedpandaConnector{} = connector, _context, _opts) do
    Logger.info("[RedpandaController] finalizing #{connector.namespace}/#{connector.name}")
    :ok
  end

  # ---------------------------------------------------------------------------
  # Child resource builders
  # ---------------------------------------------------------------------------

  defp apply_config(connector, redis_host, redis_port, input_type, output_key, context) do
    body = %{
      "apiVersion" => "v1",
      "kind"       => "ConfigMap",
      "metadata"   => child_metadata("#{connector.name}-config", connector),
      "data"       => %{"connect.yaml" => pipeline_yaml(redis_host, redis_port, input_type, output_key)}
    }

    ssa(Demo.DataPipeline.ConfigMap, "#{connector.name}-config", connector.namespace, body, context)
  end

  defp apply_deployment(connector, image, context) do
    body = %{
      "apiVersion" => "apps/v1",
      "kind"       => "Deployment",
      "metadata"   => child_metadata(connector.name, connector),
      "spec"       => %{
        "replicas" => 1,
        "selector" => %{"matchLabels" => pod_labels(connector)},
        "template" => %{
          "metadata" => %{"labels" => pod_labels(connector)},
          "spec"     => %{
            "containers" => [
              %{
                "name"  => "connect",
                "image" => image,
                "args"  => ["-c", "/etc/connect/connect.yaml"],
                "ports" => [%{"name" => "http", "containerPort" => 4195}],
                "readinessProbe" => %{
                  "httpGet"             => %{"path" => "/ready", "port" => 4195},
                  "initialDelaySeconds" => 5,
                  "periodSeconds"       => 10
                },
                "livenessProbe" => %{
                  "httpGet"             => %{"path" => "/ping", "port" => 4195},
                  "initialDelaySeconds" => 10,
                  "periodSeconds"       => 30
                },
                "volumeMounts" => [
                  %{"name" => "config", "mountPath" => "/etc/connect", "readOnly" => true}
                ]
              }
            ],
            "volumes" => [
              %{
                "name"      => "config",
                "configMap" => %{"name" => "#{connector.name}-config"}
              }
            ]
          }
        }
      }
    }

    ssa(Demo.DataPipeline.Deployment, connector.name, connector.namespace, body, context)
  end

  # ---------------------------------------------------------------------------
  # Helpers
  # ---------------------------------------------------------------------------

  defp ssa(resource_mod, name, namespace, body, context) do
    path = "#{Info.namespaced_api_path!(resource_mod, namespace)}/#{name}"

    case AshK8s.Client.apply(context.client, path, body, field_manager: @field_manager) do
      {:ok, _}      -> :ok
      {:error, err} -> {:error, err}
    end
  end

  defp child_metadata(name, connector) do
    %{
      "name"      => name,
      "namespace" => connector.namespace,
      "labels"    => resource_labels(connector),
      "ownerReferences" => [
        %{
          "apiVersion"         => "data.example.com/v1",
          "kind"               => "RedpandaConnector",
          "name"               => connector.name,
          "uid"                => connector.uid,
          "blockOwnerDeletion" => true,
          "controller"         => true
        }
      ]
    }
  end

  defp resource_labels(connector) do
    %{
      "app.kubernetes.io/name"       => connector.name,
      "app.kubernetes.io/component"  => "redpanda-connect",
      "app.kubernetes.io/managed-by" => @field_manager
    }
  end

  defp pod_labels(connector), do: %{"app.kubernetes.io/name" => connector.name}

  defp deployment_ready?(name, namespace, context) do
    path = "#{Info.namespaced_api_path!(Demo.DataPipeline.Deployment, namespace)}/#{name}"

    case AshK8s.Client.get(context.client, path) do
      {:ok, deploy} ->
        desired = get_in(deploy, ["spec", "replicas"]) || 1
        ready   = get_in(deploy, ["status", "readyReplicas"]) || 0
        ready >= desired

      {:error, _} ->
        false
    end
  end

  defp update_status(connector, phase, context) do
    new_status = Map.merge(connector.status || %{}, %{"phase" => phase})

    case Ash.update(connector, %{status: new_status}, action: :patch_status, domain: context.domain) do
      {:ok, _}      -> :ok
      {:error, err} -> {:error, err}
    end
  end

  # Builds the Redpanda Connect pipeline YAML written into the ConfigMap.
  defp pipeline_yaml(redis_host, redis_port, input_type, output_key) do
    input_block =
      case input_type do
        "generate" ->
          """
          input:
            generate:
              mapping: 'root = {"message": "hello from redpanda connect", "ts": now()}'
              interval: 5s
          """

        _ ->
          # Omit address so the route registers on the existing management server
          # at port 4195 rather than trying to bind a duplicate listener.
          """
          input:
            http_server:
              path: /post
          """
      end

    output_block = """
    output:
      redis_list:
        url: redis://#{redis_host}:#{redis_port}
        key: #{output_key}
    """

    input_block <> "\n" <> output_block
  end
end
