defmodule Demo.Nats.ClusterController do
  @moduledoc """
  Reconciles `Demo.Nats.Cluster` custom resources.

  For each NatsCluster the controller ensures four child resources exist in
  the same namespace:

  | Resource               | Kind         | Purpose                              |
  |------------------------|--------------|--------------------------------------|
  | `{name}-config`        | ConfigMap    | NATS server configuration file       |
  | `{name}`               | Service      | Headless service for cluster routing |
  | `{name}-client`        | Service      | Client-facing service (port 4222)    |
  | `{name}`               | StatefulSet  | NATS pod fleet                       |

  All child resources carry an `ownerReference` pointing at the NatsCluster,
  so Kubernetes garbage-collects them automatically when the CR is deleted.
  The `finalize/3` callback therefore only needs to return `:ok`.

  ## Reconcile strategy

  Child resources are applied via **server-side apply** (`PATCH` with
  `application/apply-patch+yaml`). This makes every reconcile idempotent:
  the first call creates each resource; subsequent calls converge it to the
  desired spec without a read-then-write round-trip or conflict errors.

  ## Supported spec fields

      spec:
        replicas:    3          # NATS pod count (default 3)
        image:       nats:2.10  # container image (default nats:2.10)
        clientPort:  4222       # port exposed on the client Service
        clusterPort: 6222       # intra-cluster gossip port
  """

  use AshK8s.Controller, resource: Demo.Nats.Cluster

  require Logger

  alias AshK8s.Resource.Info

  @field_manager "nats-operator"

  @impl true
  def reconcile(%Demo.Nats.Cluster{} = cluster, context, _opts) do
    Logger.info("[NatsOperator] reconciling #{cluster.namespace}/#{cluster.name}")

    replicas     = cluster.spec["replicas"]    || 3
    image        = cluster.spec["image"]       || "nats:2.11"
    client_port  = cluster.spec["clientPort"]  || 4222
    cluster_port = cluster.spec["clusterPort"] || 6222

    with :ok <- apply_config(cluster, cluster_port, context),
         :ok <- apply_headless_service(cluster, cluster_port, context),
         :ok <- apply_client_service(cluster, client_port, context),
         :ok <- apply_statefulset(cluster, replicas, image, cluster_port, context),
         :ok <- update_status(cluster, "Progressing", context) do
      Logger.info("[NatsOperator] reconciled #{cluster.namespace}/#{cluster.name}")
      :ok
    else
      {:error, reason} ->
        Logger.error("[NatsOperator] failed #{cluster.namespace}/#{cluster.name}: #{inspect(reason)}")
        {:requeue, 15_000}
    end
  end

  @impl true
  def finalize(%Demo.Nats.Cluster{} = cluster, _context, _opts) do
    # ownerReferences on child resources let Kubernetes handle cleanup.
    Logger.info("[NatsOperator] finalizing #{cluster.namespace}/#{cluster.name}")
    :ok
  end

  # ---------------------------------------------------------------------------
  # Child resource builders
  # ---------------------------------------------------------------------------

  defp apply_config(cluster, cluster_port, context) do
    body = %{
      "apiVersion" => "v1",
      "kind"       => "ConfigMap",
      "metadata"   => child_metadata("#{cluster.name}-config", cluster),
      "data"       => %{"nats.conf" => nats_conf(cluster, cluster_port)}
    }

    ssa(Demo.Nats.ConfigMap, "#{cluster.name}-config", cluster.namespace, body, context)
  end

  defp apply_headless_service(cluster, cluster_port, context) do
    body = %{
      "apiVersion" => "v1",
      "kind"       => "Service",
      "metadata"   => child_metadata(cluster.name, cluster),
      "spec"       => %{
        "clusterIP"                => "None",
        "publishNotReadyAddresses" => true,
        "selector"                 => pod_labels(cluster),
        "ports"                    => [
          %{"name" => "client",  "port" => 4222,         "targetPort" => 4222},
          %{"name" => "cluster", "port" => cluster_port, "targetPort" => cluster_port},
          %{"name" => "monitor", "port" => 8222,         "targetPort" => 8222}
        ]
      }
    }

    ssa(Demo.Nats.Service, cluster.name, cluster.namespace, body, context)
  end

  defp apply_client_service(cluster, client_port, context) do
    body = %{
      "apiVersion" => "v1",
      "kind"       => "Service",
      "metadata"   => child_metadata("#{cluster.name}-client", cluster),
      "spec"       => %{
        "selector" => pod_labels(cluster),
        "ports"    => [
          %{"name" => "client", "port" => client_port, "targetPort" => 4222}
        ]
      }
    }

    ssa(Demo.Nats.Service, "#{cluster.name}-client", cluster.namespace, body, context)
  end

  defp apply_statefulset(cluster, replicas, image, cluster_port, context) do
    body = %{
      "apiVersion" => "apps/v1",
      "kind"       => "StatefulSet",
      "metadata"   => child_metadata(cluster.name, cluster),
      "spec"       => %{
        "replicas"    => replicas,
        "serviceName" => cluster.name,
        "selector"    => %{"matchLabels" => pod_labels(cluster)},
        "template"    => %{
          "metadata" => %{"labels" => pod_labels(cluster)},
          "spec"     => %{
            "terminationGracePeriodSeconds" => 60,
            "containers" => [
              %{
                "name"    => "nats",
                "image"   => image,
                "command" => ["nats-server", "--config", "/etc/nats/nats.conf"],
                "ports"   => [
                  %{"name" => "client",  "containerPort" => 4222},
                  %{"name" => "cluster", "containerPort" => cluster_port},
                  %{"name" => "monitor", "containerPort" => 8222}
                ],
                "env" => [
                  %{
                    "name"      => "POD_NAME",
                    "valueFrom" => %{"fieldRef" => %{"fieldPath" => "metadata.name"}}
                  }
                ],
                "volumeMounts" => [
                  %{"name" => "config", "mountPath" => "/etc/nats", "readOnly" => true}
                ],
                "livenessProbe" => %{
                  "httpGet"             => %{"path" => "/healthz", "port" => 8222},
                  "initialDelaySeconds" => 10,
                  "periodSeconds"       => 30
                },
                "readinessProbe" => %{
                  "httpGet"             => %{"path" => "/healthz", "port" => 8222},
                  "initialDelaySeconds" => 5,
                  "periodSeconds"       => 10
                }
              }
            ],
            "volumes" => [
              %{
                "name"      => "config",
                "configMap" => %{"name" => "#{cluster.name}-config"}
              }
            ]
          }
        }
      }
    }

    ssa(Demo.Nats.StatefulSet, cluster.name, cluster.namespace, body, context)
  end

  # ---------------------------------------------------------------------------
  # Helpers
  # ---------------------------------------------------------------------------

  # Server-side apply — create on first call, converge on subsequent calls.
  # Uses the managed-resource module to resolve the correct K8s API path.
  defp ssa(resource_mod, name, namespace, body, context) do
    path = "#{Info.namespaced_api_path!(resource_mod, namespace)}/#{name}"

    case AshK8s.Client.apply(context.client, path, body, field_manager: @field_manager) do
      {:ok, _}      -> :ok
      {:error, err} -> {:error, err}
    end
  end

  # All child resources share these metadata fields.
  # The ownerReference causes Kubernetes to garbage-collect the child when
  # the NatsCluster is deleted, so finalize/3 has nothing to clean up.
  defp child_metadata(name, cluster) do
    %{
      "name"      => name,
      "namespace" => cluster.namespace,
      "labels"    => resource_labels(cluster),
      "ownerReferences" => [
        %{
          "apiVersion"         => "nats.example.com/v1",
          "kind"               => "NatsCluster",
          "name"               => cluster.name,
          "uid"                => cluster.uid,
          "blockOwnerDeletion" => true,
          "controller"         => true
        }
      ]
    }
  end

  defp resource_labels(cluster) do
    %{
      "app.kubernetes.io/name"       => cluster.name,
      "app.kubernetes.io/component"  => "nats",
      "app.kubernetes.io/managed-by" => @field_manager
    }
  end

  defp pod_labels(cluster), do: %{"app.kubernetes.io/name" => cluster.name}

  defp update_status(cluster, phase, context) do
    new_status = Map.merge(cluster.status || %{}, %{"phase" => phase})

    case Ash.update(cluster, %{status: new_status}, action: :patch_status, domain: context.domain) do
      {:ok, _}      -> :ok
      {:error, err} -> {:error, err}
    end
  end

  defp nats_conf(cluster, cluster_port) do
    replicas = cluster.spec["replicas"] || 3

    routes =
      Enum.map_join(0..(replicas - 1), "\n    ", fn i ->
        "nats://#{cluster.name}-#{i}.#{cluster.name}.#{cluster.namespace}.svc.cluster.local:#{cluster_port}"
      end)

    """
    server_name: $POD_NAME

    http_port: 8222

    cluster {
      name: #{cluster.name}
      port: #{cluster_port}

      routes [
        #{routes}
      ]
    }

    lame_duck_grace_period: "10s"
    lame_duck_duration: "30s"
    """
  end
end
