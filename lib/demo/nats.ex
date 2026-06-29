defmodule Demo.Nats.Cluster do
  @moduledoc """
  Custom Resource Definition for a NATS cluster.

  Users create instances of this resource in their namespace to request a
  NATS cluster. The `Demo.Nats.ClusterController` reconciles each instance
  by ensuring the matching ConfigMap, Services, and StatefulSet exist.

  ## Example CR

      apiVersion: nats.example.com/v1
      kind: NatsCluster
      metadata:
        name: my-nats
        namespace: default
      spec:
        replicas: 3
        image: "nats:2.10"
        clientPort: 4222
        clusterPort: 6222

  ## CRD generation

      AshK8s.CRD.generate_yaml(Demo.Nats.Cluster) |> IO.puts()
  """

  use Ash.Resource,
    domain: Demo.Nats,
    extensions: [AshK8s.Resource],
    data_layer: AshK8s.DataLayer

  k8s do
    group    "nats.example.com"
    version  "v1"
    plural   "natsclusters"
    singular "natscluster"
    kind     "NatsCluster"
    scope    :namespaced
    short_names ["nc", "nats"]
    categories  ["messaging"]

    printer_columns do
      column "REPLICAS", json_path: ".spec.replicas",    type: "integer"
      column "IMAGE",    json_path: ".spec.image"
      column "PHASE",    json_path: ".status.phase"
      column "AGE",      json_path: ".metadata.creationTimestamp", type: "date"
    end

    status do
      condition "Ready",       description: "All NATS pods are running and ready"
      condition "Progressing", description: "Cluster is being created or updated"
      condition "Degraded",    description: "One or more pods are not ready"
    end
  end
end

defmodule Demo.Nats do
  @moduledoc """
  Operator domain for managing NATS clusters.

  Watches `Demo.Nats.Cluster` CRs and reconciles them via
  `Demo.Nats.ClusterController`. Also registers the standard Kubernetes
  resource types that the controller creates as child resources, so they can
  be read via Ash for status checks.
  """

  use Ash.Domain,
    extensions: [AshK8s.Operator, AshK8s.ManagedResources],
    validate_config_inclusion?: false

  operator do
    name "nats-operator"
    namespace "default"
    leader_election? false

    watches do
      watch Demo.Nats.Cluster, controller: Demo.Nats.ClusterController
    end
  end

  resources do
    resource Demo.Nats.Cluster
  end

  # Child resource types the controller creates via server-side apply.
  # Declaring them here lets Ash read them for status checks and makes them
  # visible in the admin UI.
  managed_resources do
    configmap do
    end

    service do
      column "CLUSTER-IP", json_path: ".spec.clusterIP"
      column "TYPE",       json_path: ".spec.type"
    end

    statefulset do
      column "READY",    json_path: ".status.readyReplicas", type: "integer"
      column "REPLICAS", json_path: ".spec.replicas",        type: "integer"
    end
  end
end
