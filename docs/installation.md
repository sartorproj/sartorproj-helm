# Installation

The chart installs:

- **CRDs**: Atelier (cluster-scoped), FitProfile, Tailoring and AppliedResources, rendered from `files/crds` (copied verbatim from `sartorproj/sartor` `config/crd/bases`; `files/crds/SARTOR_COMMIT` names the commit).
- **Read access to [target kinds](configuration.md#target-kinds)**, such as Argo Rollouts, CronJobs and the resources of common operators.
- **Controller** (`ghcr.io/sartorproj/sartor`): on, except with the modes below.
- **API server** (`ghcr.io/sartorproj/sartor-server`): optional, off by default.
- **UI** (`ghcr.io/sartorproj/sartor-ui`): optional, off by default, requires the server.
- **Atelier**, Sartor's configuration: created with `metrics.url` or `atelier.create`. See [Atelier](configuration.md#atelier).
- **PostgreSQL and the agent** (`ghcr.io/sartorproj/sartor-agent`): only with `mode=all-in-one`, `server` or `agent`. See [Server and agents](server-and-agents.md).

## Safe defaults

A default install is **recommend-only**: the controller analyses workloads and records recommendations in `Tailoring` status. It does not patch workloads or open pull requests. Each write path is a separate opt-in:

| Value | Controller flag | Default | What it allows | Extra RBAC |
|-------|-----------------|---------|----------------|------------|
| `controller.oomPatching.enabled` | `--enable-oom-patching` | `false` | Raise memory limits of OOM-killed containers in workloads with a non-paused Tailoring | `pods` get/list/watch; `deployments`, `statefulsets`, `daemonsets` update/patch (cluster-wide) |
| `controller.gitWriteback.enabled` | `--enable-git-writeback` | `false` | Open/update one pull request, or merge request on [GitLab](configuration.md#gitlab), per non-paused Tailoring | none (writes go to the git provider) |
| `controller.gitWriteback.trackPullRequests` | `--track-pull-requests` | same as `gitWriteback.enabled` | Read from the git provider whether Sartor's pull requests were merged or closed | none |
| `controller.analysisInterval` | `--analysis-interval` | `6h` | How often a Tailoring is re-analysed | - |

The modes with a [server and agents](server-and-agents.md) only recommend by default too, and have their own values: `server.gitWriteback.enabled`, `agent.oomPatching.enabled` and, for [changes without Git](server-and-agents.md#changes-without-git), `agent.apply.enabled`.

The flags are always rendered explicitly, except `--track-pull-requests`, which is only passed when its value is set. `controller.extraArgs` cannot override them; the chart fails to render instead.

## Install

The chart is published as an OCI artifact, so there is no repository to add. It needs Helm 3.8 or later:

```bash
helm install sartor oci://ghcr.io/sartorproj/charts/sartor --version 0.3.17 -n sartor-system --create-namespace --wait
```

From a checkout, use `.` instead of the address and the version. `--wait` is needed on the first install when the chart also creates the [Atelier](configuration.md#atelier).

The chart deploys into the release namespace (`namespaceOverride` changes it). It does not create the namespace; use `--create-namespace`.

**With a ResourceQuota in the namespace:** every container has CPU and memory requests and a memory limit. Only the agent has no CPU limit, so if the quota has `limits.cpu`, set `agent.resources.limits.cpu`, for example to `500m`, or have a LimitRange with a default. Otherwise the agent never starts. Leave room for the Jobs and for a second pod of each Deployment during an upgrade.

## Argo CD

Argo CD needs no values of its own. It renders the chart without access to the cluster, so a Job creates the password of the database and the encryption key before the first sync, and never replaces them:

```yaml
mode: all-in-one
metrics:
  url: http://prometheus.monitoring.svc:9090
```

Add discovery and the UI as in the [quick start](../README.md#quick-start). The checks that need the cluster are left out: a missing Secret shows as `CreateContainerConfigError` of the pod, and a wrong address in `clusters list`. Use the sync option `ServerSideApply=true`, because the CRDs are large.

- The two Secrets, `sartor-postgresql` and `sartor-encryption-key`, aren't part of the application, so it never prunes them. **Back them up.** If one is lost, the Job fails and says so in `kubectl logs -n sartor-system job/sartor-prepare -c secrets`.
- If you set `postgresql.auth.existingSecret` or `server.webhooks.encryptionKey.existingSecret` for Argo CD before, keep them.
- To install with Helm in place of Argo CD later, set these two values to the names above, because Helm doesn't take over Secrets that it didn't create.
- **Don't set `ui.apiKey.existingSecret` to `sartor-ui-api-key`** while the chart creates that Secret. Argo CD would prune it with your key. Helm refuses this, but can't notice it here.

### Without Helm hooks

`helm template | kubectl apply` and other tools that don't run Helm hooks start the Job and the database at the same time. The Job then takes the new volume for one of an earlier install and refuses to create the Secrets, so nothing starts. The chart can't notice this, because it renders the same for Argo CD. **Create both Secrets yourself before the first install:**

```bash
kubectl create secret generic my-database -n sartor-system --from-literal=password="$(openssl rand -hex 24)"
kubectl create secret generic my-webhook-key -n sartor-system --from-literal=key="$(openssl rand -base64 32)"
```

```yaml
postgresql:
  auth: {existingSecret: my-database}
server:
  webhooks:
    encryptionKey: {existingSecret: my-webhook-key}
```

With an [external database](server-and-agents.md#external-database), you only need the second one.

## RBAC

The controller gets:

- **ClusterRole**: `get`/`list` on the kinds of the [target kind](configuration.md#target-kinds) presets that are on, and of your own definitions. get/list/watch/update/patch on Sartor CRs and their status/finalizers. Read-only on deployments/statefulsets/daemonsets, resource quotas and limit ranges, and get/list on autoscalers (HPAs, VPAs `autoscaling.k8s.io` and KEDA `scaledobjects.keda.sh`) to detect what already scales a workload. VPA and KEDA rules are harmless when those CRDs are not installed. `tokenreviews`/`subjectaccessreviews` create when `controller.metrics.secure=true`.
- **Role in the release namespace**: `get` on Secrets, leader-election leases, and events.

There is no cluster-wide access to Secrets, and no `list`/`watch` on Secrets anywhere. Credentials referenced by an Atelier (`prometheus.secretRef`, `metricsSource.clickhouse.secretRef`, `gitProvider.secretRef`, `argocd.secretRef`) must therefore live in the release namespace.

Workload `update`/`patch` and `pods` read are granted only when `controller.oomPatching.enabled=true`. `get`/`list`/`watch` on the Applications of `argoproj.io` are granted only when `argocd.enabled=true`, and `get` on the HelmReleases and Kustomizations of Flux only when `flux.enabled=true`, in the ClusterRole `<fullname>-flux-reader`.

The server, when enabled, gets read-only access to Sartor CRs, `get` on Secrets in the release namespace, and get/list/watch/update/patch on Applications only when `argocd.enabled=true`, to sync and refresh them through its API v1.

`server.autoDiscover.enabled=true` adds `list` on deployments/statefulsets/daemonsets, HPAs, VPAs, KEDA ScaledObjects, target kinds, resource quotas and limit ranges, and on Services unless the chart creates the Atelier. It is granted cluster-wide, or only in `server.autoDiscover.namespaces` when set. `server.autoDiscover.readNodes=true` adds `list` on nodes, always cluster-wide, in the ClusterRole `<fullname>-server-discovery-nodes`.

## Metrics of the controller

The controller serves metrics on `:8443` over HTTPS, with Kubernetes authentication and authorization (`--metrics-secure=true`) and a self-signed certificate. Scrapers need:

1. a bearer token whose service account is bound to the `<fullname>-metrics-reader` ClusterRole (`controller.metrics.readerSubjects` creates the binding), and
2. `tlsConfig.insecureSkipVerify: true` (the ServiceMonitor default) or your own CA.

Set `controller.metrics.secure=false` (and usually `controller.metrics.port=8080`) for plain HTTP.

`controller.metrics.serviceMonitor.enabled` creates a prometheus-operator `ServiceMonitor` (`monitoring.coreos.com/v1`); the prometheus-operator CRDs must be installed. The chart ships no other monitoring objects: the VictoriaMetrics operator converts ServiceMonitors into its own scrape objects automatically.

## CRDs

CRDs are rendered as templates rather than from `crds/`, so `helm upgrade` updates them. With `crds.keep=true` (the default) they are annotated `helm.sh/resource-policy: keep`, so `helm uninstall` never deletes them or the Tailorings stored in them. Set `crds.install=false` if you manage CRDs elsewhere.

A later reinstall must use the same release name and namespace to adopt the kept CRDs. Otherwise delete them first:

```bash
kubectl delete crd appliedresources.autoscaling.sartorproj.io ateliers.autoscaling.sartorproj.io fitprofiles.autoscaling.sartorproj.io tailorings.autoscaling.sartorproj.io
```

## Uninstall

**With [changes without Git](server-and-agents.md#changes-without-git), undo them before you uninstall,** and wait until that has finished. Afterwards nobody can: running pods keep the changed values until they are replaced, and new pods get those of their workload.

An uninstall and [going back to the controller](server-and-agents.md#back-to-the-controller) both keep the database volume, its generated password, the volume with the backups, the webhook encryption key (`<fullname>-encryption-key`), the certificate authority and the certificate of the agent, and a new install with the same release name and namespace uses them again. To delete them for good:

```bash
kubectl delete -n sartor-system --ignore-not-found pvc/sartor-postgresql pvc/sartor-postgresql-backup secret/sartor-postgresql secret/sartor-encryption-key secret/sartor-agent-ca secret/sartor-agent-identity
```

If you used [forecasts](server-and-agents.md#scaling-on-a-forecast), take their triggers out of all ScaledObjects [before the uninstall](server-and-agents.md#turning-forecasts-off). The stored forecasts stay too:

```bash
kubectl delete -n sartor-system --ignore-not-found configmap/sartor-agent-forecasts-{0..7}
```
