defmodule Demo.DataPipeline.RedisController do
  @moduledoc """
  Reconciles `Demo.DataPipeline.RedisInstance` custom resources.

  For each RedisInstance the controller ensures two child resources exist in
  the same namespace:

  | Resource    | Kind       | Purpose                                     |
  |-------------|------------|---------------------------------------------|
  | `{name}`    | Deployment | Single-replica Redis pod                    |
  | `{name}`    | Service    | ClusterIP Service exposing the Redis port   |

  All child resources carry an ownerReference so Kubernetes garbage-collects
  them when the CR is deleted. The `finalize/3` callback returns `:ok`.

  ## Reconcile strategy

  Child resources are applied via server-side apply (idempotent PATCH).

  ## Supported spec fields

      spec:
        image: redis:7     # container image (default redis:7)
        port:  6379        # Redis port (default 6379)
  """

  use AshK8s.Controller, resource: Demo.DataPipeline.RedisInstance

  require Logger

  alias AshK8s.Resource.Info

  @field_manager "data-pipeline-operator"

  @impl true
  def reconcile(%Demo.DataPipeline.RedisInstance{} = redis, context, _opts) do
    Logger.info("[RedisController] reconciling #{redis.namespace}/#{redis.name}")

    image = redis.spec["image"] || "redis:7"
    port  = redis.spec["port"]  || 6379

    with :ok <- apply_deployment(redis, image, port, context),
         :ok <- apply_service(redis, port, context) do
      phase = if deployment_ready?(redis.name, redis.namespace, context), do: "Ready", else: "Progressing"

      case update_status(redis, phase, context) do
        :ok when phase == "Ready" ->
          Logger.info("[RedisController] #{redis.namespace}/#{redis.name} is Ready")
          :ok

        :ok ->
          Logger.info("[RedisController] #{redis.namespace}/#{redis.name} still Progressing — requeuing")
          {:requeue, 5_000}

        {:error, reason} ->
          Logger.error("[RedisController] status update failed: #{inspect(reason)}")
          {:requeue, 15_000}
      end
    else
      {:error, reason} ->
        Logger.error("[RedisController] failed #{redis.namespace}/#{redis.name}: #{inspect(reason)}")
        {:requeue, 15_000}
    end
  end

  @impl true
  def finalize(%Demo.DataPipeline.RedisInstance{} = redis, _context, _opts) do
    Logger.info("[RedisController] finalizing #{redis.namespace}/#{redis.name}")
    :ok
  end

  # ---------------------------------------------------------------------------
  # Child resource builders
  # ---------------------------------------------------------------------------

  defp apply_deployment(redis, image, port, context) do
    body = %{
      "apiVersion" => "apps/v1",
      "kind"       => "Deployment",
      "metadata"   => child_metadata(redis.name, redis),
      "spec"       => %{
        "replicas" => 1,
        "selector" => %{"matchLabels" => pod_labels(redis)},
        "template" => %{
          "metadata" => %{"labels" => pod_labels(redis)},
          "spec"     => %{
            "containers" => [
              %{
                "name"  => "redis",
                "image" => image,
                "ports" => [%{"name" => "redis", "containerPort" => port}],
                "readinessProbe" => %{
                  "tcpSocket"           => %{"port" => port},
                  "initialDelaySeconds" => 5,
                  "periodSeconds"       => 10
                },
                "livenessProbe" => %{
                  "tcpSocket"           => %{"port" => port},
                  "initialDelaySeconds" => 15,
                  "periodSeconds"       => 20
                }
              }
            ]
          }
        }
      }
    }

    ssa(Demo.DataPipeline.Deployment, redis.name, redis.namespace, body, context)
  end

  defp apply_service(redis, port, context) do
    body = %{
      "apiVersion" => "v1",
      "kind"       => "Service",
      "metadata"   => child_metadata(redis.name, redis),
      "spec"       => %{
        "selector" => pod_labels(redis),
        "ports"    => [%{"name" => "redis", "port" => port, "targetPort" => port}]
      }
    }

    ssa(Demo.DataPipeline.Service, redis.name, redis.namespace, body, context)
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

  defp child_metadata(name, redis) do
    %{
      "name"      => name,
      "namespace" => redis.namespace,
      "labels"    => resource_labels(redis),
      "ownerReferences" => [
        %{
          "apiVersion"         => "data.example.com/v1",
          "kind"               => "RedisInstance",
          "name"               => redis.name,
          "uid"                => redis.uid,
          "blockOwnerDeletion" => true,
          "controller"         => true
        }
      ]
    }
  end

  defp resource_labels(redis) do
    %{
      "app.kubernetes.io/name"       => redis.name,
      "app.kubernetes.io/component"  => "redis",
      "app.kubernetes.io/managed-by" => @field_manager
    }
  end

  defp pod_labels(redis), do: %{"app.kubernetes.io/name" => redis.name}

  # Returns true when the Deployment's readyReplicas >= desired replicas.
  # Uses a direct GET so we see the live status, not the desired spec.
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

  defp update_status(redis, phase, context) do
    new_status = Map.merge(redis.status || %{}, %{"phase" => phase})

    case Ash.update(redis, %{status: new_status}, action: :patch_status, domain: context.domain) do
      {:ok, _}      -> :ok
      {:error, err} -> {:error, err}
    end
  end
end
