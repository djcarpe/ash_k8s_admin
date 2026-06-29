defmodule AshK8sAdminWeb.DomainLive.Index do
  use AshK8sAdminWeb, :live_view

  @impl true
  def mount(_params, _session, socket) do
    domains = AshK8sAdmin.configured_domains()
    {:ok, assign(socket, domains: domains, page_title: "Ash K8s Admin")}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="space-y-8">
      <div>
        <h1 class="text-3xl font-bold">Operators</h1>
        <p class="text-base-content/60 mt-1">
          Manage your Kubernetes operators and custom resources
        </p>
      </div>

      <div :if={@domains == []} class="alert alert-info">
        <.icon name="hero-information-circle" class="size-5 shrink-0" />
        <div>
          <p class="font-medium">No domains configured</p>
          <p class="text-sm mt-1">
            Add your ash_k8s operator domains in your application config:
          </p>
          <pre class="mt-2 text-xs bg-base-200 rounded p-2 overflow-x-auto">config :ash_k8s_admin, :domains, [MyApp.MyOperatorDomain]</pre>
        </div>
      </div>

      <div class="grid grid-cols-1 gap-6 sm:grid-cols-2 xl:grid-cols-3">
        <div
          :for={domain <- @domains}
          class="card card-border bg-base-100 shadow-sm hover:shadow-md transition-shadow"
        >
          <div class="card-body gap-4">
            <div class="flex items-start justify-between gap-2">
              <div class="min-w-0">
                <h2 class="card-title text-lg truncate">
                  {AshK8sAdmin.operator_name(domain)}
                </h2>
                <p class="text-sm text-base-content/60 mt-0.5">
                  Namespace: <span class="badge badge-ghost badge-sm">{AshK8sAdmin.operator_namespace(domain)}</span>
                </p>
              </div>
              <div class="flex flex-col gap-1 shrink-0">
                <div class="badge badge-primary badge-sm">Operator</div>
                <div
                  :if={AshK8sAdmin.leader_election?(domain)}
                  class="badge badge-success badge-sm"
                >
                  HA
                </div>
              </div>
            </div>

            <div class="divider my-0" />

            <div class="space-y-2">
              <p class="text-xs font-semibold uppercase tracking-wider text-base-content/50">
                Resources
              </p>
              <ul class="space-y-1">
                <li :for={resource <- AshK8sAdmin.k8s_resources(domain)}>
                  <.link
                    navigate={
                      ~p"/domains/#{AshK8sAdmin.module_to_param(domain)}/resources/#{AshK8sAdmin.module_to_param(resource)}"
                    }
                    class="flex items-center justify-between gap-2 rounded-md px-2 py-1.5 hover:bg-base-200 transition-colors group"
                  >
                    <div class="flex items-center gap-2 min-w-0">
                      <.icon
                        name="hero-cube"
                        class="size-4 shrink-0 text-base-content/40 group-hover:text-primary transition-colors"
                      />
                      <span class="font-medium text-sm truncate">
                        {AshK8sAdmin.resource_display_name(resource)}
                      </span>
                    </div>
                    <div class="flex items-center gap-1 shrink-0">
                      <span class="text-xs text-base-content/40 font-mono">
                        {AshK8sAdmin.resource_api_version(resource)}
                      </span>
                      <div
                        :if={AshK8sAdmin.namespaced?(resource)}
                        class="badge badge-ghost badge-xs"
                      >
                        ns
                      </div>
                    </div>
                  </.link>
                </li>
                <li :if={AshK8sAdmin.k8s_resources(domain) == []} class="text-sm text-base-content/40 px-2 py-1">
                  No resources defined
                </li>
              </ul>
            </div>

            <div class="text-xs text-base-content/30 font-mono pt-1 truncate">
              {AshK8sAdmin.module_to_param(domain)}
            </div>
          </div>
        </div>
      </div>
    </div>
    """
  end
end
