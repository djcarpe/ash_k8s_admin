defmodule Demo.DataPipeline.RedisInstance do
  @moduledoc """
  Custom Resource Definition for a Redis instance.

  Users create this CR to request a Redis deployment managed by the
  `Demo.DataPipeline` operator. The controller reconciles it by ensuring
  a Deployment and a ClusterIP Service exist in the same namespace.

  ## Example CR

      apiVersion: data.example.com/v1
      kind: RedisInstance
      metadata:
        name: my-redis
        namespace: default
      spec:
        image: "redis:7"
        port: 6379

  ## CRD generation

      AshK8s.CRD.generate_yaml(Demo.DataPipeline.RedisInstance) |> IO.puts()
  """

  use Ash.Resource,
    domain: Demo.DataPipeline,
    extensions: [AshK8s.Resource],
    data_layer: AshK8s.DataLayer

  k8s do
    group    "data.example.com"
    version  "v1"
    plural   "redisinstances"
    singular "redisinstance"
    kind     "RedisInstance"
    scope    :namespaced
    short_names ["redis"]
    categories  ["data"]

    printer_columns do
      column "IMAGE", json_path: ".spec.image"
      column "PORT",  json_path: ".spec.port",                  type: "integer"
      column "PHASE", json_path: ".status.phase"
      column "AGE",   json_path: ".metadata.creationTimestamp", type: "date"
    end

    status do
      condition "Ready",       description: "Redis pod is running and ready"
      condition "Progressing", description: "Redis is being created or updated"
    end
  end
end

defmodule Demo.DataPipeline.RedpandaConnector do
  @moduledoc """
  Custom Resource Definition for a Redpanda Connect pipeline.

  Users create this CR to request a Redpanda Connect pod configured to
  read from an HTTP endpoint (or a built-in generator) and write each
  message to a Redis list. Point `redisHost` at the Service name created
  by a `RedisInstance` CR.

  ## Example CR

      apiVersion: data.example.com/v1
      kind: RedpandaConnector
      metadata:
        name: my-pipeline
        namespace: default
      spec:
        image: "ghcr.io/redpanda-data/connect:4"
        redisHost: "my-redis.default.svc.cluster.local"
        redisPort: 6379
        inputType: "http_server"   # or "generate" for self-seeding smoke tests
        outputKey: "messages"

  ## End-to-end test

      kubectl port-forward deploy/my-pipeline 4195 &
      curl -X POST http://localhost:4195/post -d '{"hello":"world"}'
      kubectl exec -it deploy/my-redis -- redis-cli LRANGE messages 0 -1

  ## CRD generation

      AshK8s.CRD.generate_yaml(Demo.DataPipeline.RedpandaConnector) |> IO.puts()
  """

  use Ash.Resource,
    domain: Demo.DataPipeline,
    extensions: [AshK8s.Resource],
    data_layer: AshK8s.DataLayer

  k8s do
    group    "data.example.com"
    version  "v1"
    plural   "redpandaconnectors"
    singular "redpandaconnector"
    kind     "RedpandaConnector"
    scope    :namespaced
    short_names ["rpc"]
    categories  ["data"]

    printer_columns do
      column "REDIS-HOST", json_path: ".spec.redisHost"
      column "INPUT",      json_path: ".spec.inputType"
      column "OUTPUT-KEY", json_path: ".spec.outputKey"
      column "PHASE",      json_path: ".status.phase"
      column "AGE",        json_path: ".metadata.creationTimestamp", type: "date"
    end

    status do
      condition "Ready",       description: "Redpanda Connect pod is running and connected to Redis"
      condition "Progressing", description: "Connector is being created or updated"
    end
  end
end

defmodule Demo.DataPipeline do
  @moduledoc """
  Operator domain for the Redis + Redpanda Connect data pipeline demo.

  Manages two CRD types:

  * `RedisInstance` — a single-replica Redis Deployment + ClusterIP Service
  * `RedpandaConnector` — a Redpanda Connect pipeline (HTTP input → Redis list output)

  ## Quick start

      # 1. Apply the CRDs (generated from these resource modules)
      mix ash_k8s.gen.crds

      # 2. Start the operator / admin UI
      mix phx.server

      # 3. Create a Redis instance
      kubectl apply -f - <<EOF
      apiVersion: data.example.com/v1
      kind: RedisInstance
      metadata:
        name: my-redis
        namespace: default
      spec:
        image: redis:7
        port: 6379
      EOF

      # 4. Create a Redpanda Connect pipeline wired to that Redis
      kubectl apply -f - <<EOF
      apiVersion: data.example.com/v1
      kind: RedpandaConnector
      metadata:
        name: my-pipeline
        namespace: default
      spec:
        image: ghcr.io/redpanda-data/connect:4
        redisHost: my-redis.default.svc.cluster.local
        redisPort: 6379
        inputType: http_server
        outputKey: messages
      EOF

      # 5. Forward the HTTP port and push a test message
      kubectl port-forward deploy/my-pipeline 4195 &
      curl -X POST http://localhost:4195/post -d '{"hello":"world"}'

      # 6. Verify the message landed in Redis
      kubectl exec -it deploy/my-redis -- redis-cli LRANGE messages 0 -1
  """

  use Ash.Domain,
    extensions: [AshK8s.Operator, AshK8s.ManagedResources],
    validate_config_inclusion?: false

  operator do
    name      "data-pipeline-operator"
    namespace "default"
    leader_election? false

    watches do
      watch Demo.DataPipeline.RedisInstance,     controller: Demo.DataPipeline.RedisController
      watch Demo.DataPipeline.RedpandaConnector, controller: Demo.DataPipeline.RedpandaController
    end
  end

  resources do
    resource Demo.DataPipeline.RedisInstance
    resource Demo.DataPipeline.RedpandaConnector
  end

  # Child resource types created by the two controllers via server-side apply.
  # Declaring them here generates Demo.DataPipeline.{Deployment,Service,ConfigMap}
  # at compile time and makes them visible in the admin UI.
  managed_resources do
    deployment do
      column "READY",    json_path: ".status.readyReplicas", type: "integer"
      column "REPLICAS", json_path: ".spec.replicas",        type: "integer"
    end

    service do
      column "CLUSTER-IP", json_path: ".spec.clusterIP"
      column "TYPE",       json_path: ".spec.type"
    end

    configmap do
    end
  end
end
