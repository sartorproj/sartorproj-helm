# Sartor Helm Chart

Helm chart for [Sartor](https://github.com/sartorproj/sartor), a Kubernetes controller that recommends CPU/memory requests from Prometheus-compatible metrics (Prometheus, VictoriaMetrics) or ClickHouse and opens GitOps pull requests on GitHub or merge requests on GitLab.

The chart installs:

- **CRDs**: Atelier (cluster-scoped), FitProfile, Tailoring and AppliedResources, rendered from `files/crds` (copied verbatim from `sartorproj/sartor` `config/crd/bases`; `files/crds/SARTOR_COMMIT` names the commit).
- **Read access to [target kinds](#target-kinds)**, such as Argo Rollouts, CronJobs and the resources of common operators.
- **Controller** (`ghcr.io/sartorproj/sartor`): on, except with the modes below.
- **API server** (`ghcr.io/sartorproj/sartor-server`): optional, off by default.
- **UI** (`ghcr.io/sartorproj/sartor-ui`): optional, off by default, requires the server.
- **Atelier**, Sartor's configuration: created with `metrics.url` or `atelier.create`. See [Atelier](#atelier).
- **PostgreSQL and the agent** (`ghcr.io/sartorproj/sartor-agent`): only with `mode=all-in-one`, `server` or `agent`. See [Server and agents](#server-and-agents).

## Safe defaults

A default install is **recommend-only**: the controller analyses workloads and records recommendations in `Tailoring` status. It does not patch workloads or open pull requests. Each write path is a separate opt-in:

| Value | Controller flag | Default | What it allows | Extra RBAC |
|-------|-----------------|---------|----------------|------------|
| `controller.oomPatching.enabled` | `--enable-oom-patching` | `false` | Raise memory limits of OOM-killed containers in workloads with a non-paused Tailoring | `pods` get/list/watch; `deployments`, `statefulsets`, `daemonsets` update/patch (cluster-wide) |
| `controller.gitWriteback.enabled` | `--enable-git-writeback` | `false` | Open/update one pull request, or merge request on [GitLab](#gitlab), per non-paused Tailoring | none (writes go to the git provider) |
| `controller.gitWriteback.trackPullRequests` | `--track-pull-requests` | same as `gitWriteback.enabled` | Read from the git provider whether Sartor's pull requests were merged or closed | none |
| `controller.analysisInterval` | `--analysis-interval` | `6h` | How often a Tailoring is re-analysed | - |

The modes with a [server and agents](#server-and-agents) only recommend by default too, and have their own values: `server.gitWriteback.enabled`, `agent.oomPatching.enabled` and, for [changes without Git](#changes-without-git), `agent.apply.enabled`.

The flags are always rendered explicitly, except `--track-pull-requests`, which is only passed when its value is set. `controller.extraArgs` cannot override them; the chart fails to render instead.

> These three flags need a controller build that includes them (sartorproj/sartor PRs for the OOM opt-in, analysis interval and git write-back). Older controller images exit with `flag provided but not defined`.

## Quick start

Sartor needs one thing from you: the address of your metrics. This installs the server, a database, the agent for this cluster and the UI, and shows what every workload could save. It only reads:

```bash
helm install sartor oci://ghcr.io/sartorproj/charts/sartor --version 0.3.15 -n sartor-system --create-namespace --wait \
  --set mode=all-in-one \
  --set metrics.url=http://prometheus.monitoring.svc:9090 \
  --set server.autoDiscover.enabled=true \
  --set ui.enabled=true \
  --set-string server.image.tag=6d8e6e5 --set-string agent.image.tag=6d8e6e5 --set-string ui.image.tag=96e1dfd
```

The image tags are only needed until there is a [release of Sartor](#images) with these modes.

**See the result** at <http://localhost:5173>. The first recommendations are there about a minute after the install:

```bash
kubectl port-forward -n sartor-system svc/sartor-ui 5173
```

The UI has its own [API key](#the-key-of-the-ui), which can only read and is renewed by itself. **Everyone who can open the UI can read what it shows**, so don't expose it publicly.

**Without the UI,** leave out its two values and use the API:

```bash
KEY=$(kubectl exec -n sartor-system deploy/sartor-server -- /server keys create --name me --role viewer)
kubectl port-forward -n sartor-system svc/sartor-server 8080 &
curl -H "Authorization: Bearer $KEY" localhost:8080/api/v2/discovery/workloads
```

**Then, as you need it:** [more clusters](#another-cluster), [pull requests](#pull-requests), [integrations](#integrations), [Argo CD](#argo-cd). Without a database and for one cluster only, leave `mode` and discovery out; the controller then sizes the workloads that have a Tailoring.

### Metrics

| Value | |
|---|---|
| `metrics.url` | Address of Prometheus, VictoriaMetrics or another API like that of Prometheus, or of ClickHouse |
| `metrics.type` | `prometheus` (default) or `clickhouse` |
| `metrics.credentialsSecret` | Secret in the release namespace with `username` and `password`, or for `prometheus` also with `token` |

- With `metrics.url`, the chart creates the [Atelier](#atelier). `atelier.spec` only needs what differs from the defaults, for example prices. Set the address and the Secret in one of the two places; the chart refuses both.
- With `mode=agent`, the agent of that cluster reads these metrics, and there is no Atelier.
- For pull requests, put a token of GitHub into the key `token` of the Secret `<fullname>-git`, here `sartor-git`. For GitLab, also set `atelier.spec.gitProvider.type=gitlab`. Without pull requests, the Secret isn't needed.
- With your own Atelier in the cluster, don't set `metrics.url`.

**What Helm checks before it installs anything:** the form of the address, and with access to the cluster also that the Service has that name and port, and that the Secret has the right keys. It can't check addresses outside the cluster, nor whether the metrics are any good. To skip the check of the Service, for example because Prometheus is installed later, set `atelier.create=true` and `atelier.spec.prometheus.url` instead, with `atelier.spec.gitProvider`.

### Integrations

Connections to other tools are environment variables of the server. Put them into one Secret, with the names of the variables as keys:

```bash
kubectl create secret generic sartor-integrations -n sartor-system --from-env-file=integrations.env
```

```yaml
integrations:
  existingSecret: sartor-integrations
```

| Tool | Keys it needs | Optional |
|---|---|---|
| Slack | `SARTOR_SLACK_BOT_TOKEN` | `SARTOR_SLACK_CHANNEL` |
| Microsoft Teams | `SARTOR_TEAMS_WEBHOOK_URL` | |
| Datadog, for logs. The application key needs the scope `logs_read_data` | `SARTOR_DATADOG_SITE`, `SARTOR_DATADOG_API_KEY`, `SARTOR_DATADOG_APP_KEY` | `SARTOR_DATADOG_CLUSTER_TAG` |
| Alertmanager | `SARTOR_ALERTMANAGER_TOKEN`, 32 random characters or more | `SARTOR_ALERTMANAGER_TOKEN_PREVIOUS`, `SARTOR_ALERTMANAGER_CLUSTER_LABEL`, `SARTOR_ALERTMANAGER_CLUSTER` |
| incident.io | `SARTOR_INCIDENTIO_SIGNING_SECRET` | `SARTOR_INCIDENTIO_SIGNING_SECRET_PREVIOUS`, `SARTOR_INCIDENTIO_API_KEY`, `SARTOR_INCIDENTIO_CLUSTER_LABEL`, `SARTOR_INCIDENTIO_CLUSTER` |
| PagerDuty | `SARTOR_PAGERDUTY_SIGNING_SECRET` | `SARTOR_PAGERDUTY_SIGNING_SECRET_PREVIOUS`, `SARTOR_PAGERDUTY_API_KEY`, `SARTOR_PAGERDUTY_REGION` (`us` or `eu`) |

A tool is on when its keys are there, and off without them. For metrics from Datadog, see [Datadog](#datadog).

- Only with `mode=all-in-one` and `server`. The values aren't stored in the release.
- Every key starts with `SARTOR_`. With access to the cluster, Helm refuses other keys, and those that the chart sets itself, such as `SARTOR_DATABASE_URL`. It also names a key that a tool needs and that is missing. Without access, as with Argo CD, the log of the server says so.
- **Links in messages:** set `server.publicUrl` to the address of the UI, such as `https://sartor.example.com`. If it is empty, messages about alerts use `server.auth.publicURL` of [sign-in](#sign-in), and have no links without that either.
- After you change the Secret, restart the server: `kubectl rollout restart -n sartor-system deploy/sartor-server`.
- For several Secrets, or to use other names, use `server.extraEnv`.
- The [documentation of Sartor](https://github.com/sartorproj/sartor/blob/main/docs/configuration.md) lists the variables that your version knows. It ignores others.
- **Alertmanager in this cluster:** set `SARTOR_ALERTMANAGER_CLUSTER` to the value of `cluster.name`, by default `local`. It is the cluster of alerts that have no label with one. Leave it out if Alertmanager gets alerts from several clusters, and give them that label instead.
- **A service on a private address** that Sartor itself calls also needs its network in `server.webhooks.allowedNetworks`, for example `["10.20.0.0/16"]`.

**Alertmanager, incident.io and PagerDuty send to the server**, to `/api/v2/alert-receivers/alertmanager`, `…/incidentio` and `…/pagerduty`. These paths need no API key, but check the token or the signature.

- Alertmanager in the cluster uses the Service: `http://sartor-server.sartor-system.svc:8080/api/v2/alert-receivers/alertmanager`.
- incident.io and PagerDuty send from the internet, so they need an address with a public certificate, such as with `server.ingress`. Expose only the path `/api/v2/alert-receivers/` there, and not the whole API.

#### Your own NetworkPolicies

The chart only has a NetworkPolicy for its PostgreSQL, and limits nothing else. If your namespace limits traffic, allow this for the pods of the server (`app.kubernetes.io/name: sartor-server`), next to what it needs already, such as DNS, the Kubernetes API, the database, the agents on port 8443 and your metrics:

| Direction | For | Allow |
|---|---|---|
| In | Alertmanager, incident.io, PagerDuty | Port 8080, from Alertmanager and from your ingress controller |
| Out | Slack | `slack.com`, port 443 |
| Out | Microsoft Teams | The host in the URL of your workflow, port 443 |
| Out | Datadog | `api.` and your site, such as `api.datadoghq.eu`, port 443 |
| Out | incident.io, with an API key | `api.incident.io`, port 443 |
| Out | PagerDuty, with an API key | `api.pagerduty.com`, or `api.eu.pagerduty.com` with the region `eu`, port 443 |
| Out | Services in your network or cluster that Sartor calls, such as a webhook receiver or Prometheus | Their pods or addresses, and the port of the pod, not of the Service |

A NetworkPolicy can't name hosts, and the addresses of these services change. Allow port 443 to all public addresses, or use a network plugin that knows host names. Sartor doesn't use a proxy for them. The agent needs none of this: it only connects to the server, the Kubernetes API and the metrics in its cluster.

### Argo CD

Argo CD needs no values of its own. It renders the chart without access to the cluster, so a Job creates the password of the database and the encryption key before the first sync, and never replaces them:

```yaml
mode: all-in-one
metrics:
  url: http://prometheus.monitoring.svc:9090
```

Add the image tags, discovery and the UI as above. The checks that need the cluster are left out: a missing Secret shows as `CreateContainerConfigError` of the pod, and a wrong address in `clusters list`. Use the sync option `ServerSideApply=true`, because the CRDs are large.

- The two Secrets, `sartor-postgresql` and `sartor-encryption-key`, aren't part of the application, so it never prunes them. **Back them up.** If one is lost, the Job fails and says so in `kubectl logs -n sartor-system job/sartor-prepare -c secrets`.
- If you set `postgresql.auth.existingSecret` or `server.webhooks.encryptionKey.existingSecret` for Argo CD before, keep them.
- To install with Helm in place of Argo CD later, set these two values to the names above, because Helm doesn't take over Secrets that it didn't create.
- **Don't set `ui.apiKey.existingSecret` to `sartor-ui-api-key`** while the chart creates that Secret. Argo CD would prune it with your key. Helm refuses this, but can't notice it here.

#### Without Helm hooks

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

With an [external database](#external-database), you only need the second one.

## Install

The chart is published as an OCI artifact, so there is no repository to add. It needs Helm 3.8 or later:

```bash
helm install sartor oci://ghcr.io/sartorproj/charts/sartor --version 0.3.15 -n sartor-system --create-namespace --wait
```

From a checkout, use `.` instead of the address and the version. `--wait` is needed on the first install when the chart also creates the [Atelier](#atelier).

The chart deploys into the release namespace (`namespaceOverride` changes it). It does not create the namespace; use `--create-namespace`.

**With a ResourceQuota in the namespace:** every container has CPU and memory requests and a memory limit. Only the agent has no CPU limit, so if the quota has `limits.cpu`, set `agent.resources.limits.cpu`, for example to `500m`, or have a LimitRange with a default. Otherwise the agent never starts. Leave room for the Jobs and for a second pod of each Deployment during an upgrade.

## Upgrading

### From 0.3.14 to 0.3.15

**Nothing has to be done and nothing changes**, except with `crds.install=false`: then apply `files/crds` yourself. The rendered resources are the same except for the chart version in their labels, new optional fields in the CRDs, and the new CRD `appliedresources`. `--reuse-values` works.

- New with `mode=all-in-one` and `agent`: [changes without Git](#changes-without-git), with `agent.apply`. They are off by default. An agent without them gets no new permission, and no admission policy is installed.

**To go back to chart 0.3.14 or older**, [turn changes without Git off](#turning-changes-without-git-off) first. An older chart refuses the values in `agent.apply`.

### From 0.3.13 to 0.3.14

**For most installs, nothing has to be done and nothing changes.** The rendered resources are the same except for the chart version in their labels. `--reuse-values` works.

**The exception: a Secret in `integrations.existingSecret` that has only some of the keys that a tool needs now stops the upgrade.** An example is `SARTOR_SLACK_CHANNEL` without `SARTOR_SLACK_BOT_TOKEN`. It worked before: the server left the tool out and only logged it. Helm says which key is missing. Add it, or remove the other keys of that tool, which was off anyway.

New, and all off by default:

- [Integrations](#integrations): the keys for Slack, Microsoft Teams, Datadog, Alertmanager, incident.io and PagerDuty, and `server.publicUrl` for links in messages.
- [What the agent can collect for alerts](#what-changed-and-logs-for-alerts): `agent.record`, `agent.logs` and `agent.collectKargo`.
- [Metrics from Datadog](#datadog).

They need [newer images](#images). An older agent or server exits with `flag provided but not defined`.

**To go back to chart 0.3.13 or older**, use `helm rollback`, or `helm upgrade` with your values without these.

### From 0.3.12 to 0.3.13

**Nothing has to be done and nothing changes**, except with `crds.install=false`: then apply `files/crds` yourself. The rendered resources are the same except for the chart version in their labels and the CRD of the Tailoring, where `spec.autoscaling.forecast` can now be `write` and the status has new fields. `--reuse-values` works.

- New: `agent.forecast`, off by default, which lets KEDA [scale on a forecast](#scaling-on-a-forecast) of the load. It needs `mode=all-in-one` or `agent`, newer images of the server and the agent, and preferably KEDA 2.17 or newer. An agent that doesn't know it exits with `flag provided but not defined`.

**To go back to chart 0.3.12 or older**, first [take the triggers out](#turning-forecasts-off) if you had turned `agent.forecast.enabled` on. Then use `helm rollback`, or `helm upgrade` with your values without `agent.forecast`.

### From 0.3.10 to 0.3.12

There is no published 0.3.11.

**Nothing has to be done**, except with `crds.install=false`: then apply `files/crds` yourself. `--reuse-values` works. With `mode=all-in-one` or `server`, the server (on Kubernetes 1.30 and later) and the UI restart once, and the new pods of the UI wait until the server answers and accepts their key. The other resources stay the same, except for the chart version in their labels, new optional fields in the CRDs, and when the Jobs for the [key of the UI](#the-key-of-the-ui) run.

- New with `mode=all-in-one` and `server`: people can [sign in](#sign-in) with an identity provider, over OpenID Connect or [SAML](#saml), with `server.auth`, and `server.audit.retention` says how long audit events are kept. Both are off, or the default of the server, until you set them.
- With these modes, a pod of the server now waits five seconds before it stops, so that a restart loses no requests. That needs Kubernetes 1.30 or later. The restart of this upgrade can still lose some, because the old pods don't wait yet.
- **If you use `helm template | kubectl apply`,** pass the version of your cluster, such as `--kube-version 1.29`. Without it, Helm renders for the version that it was built for. With a newer Helm on Kubernetes 1.29 or older, the API then refuses the Deployment of the server because of `preStop.sleep`. With an older Helm, such as 3.14, the server doesn't wait before it stops.
- With `ui.apiKey.generate=false`, a new install on a database that was kept also revokes the [key of the UI](#the-key-of-the-ui) from before.
- With these modes, the liveness probe of the UI is now a command of the chart. From `ui.livenessProbe`, only `httpGet.path` and the times still count. A `tcpSocket`, `exec` or `grpc` of your own is replaced.

**To go back to chart 0.3.10 or older**, [turn sign-in off](#turning-it-off) first, or use `helm rollback`. An older chart refuses the values in `server.auth`. If the upgrade to 0.3.12 itself fails, only use `helm rollback`, not an upgrade with the older chart.

### From 0.3.9 to 0.3.10

**Nothing has to be done and nothing changes**, except with `crds.install=false`: then apply `files/crds` yourself. The rendered resources are the same except for the chart version in their labels and the new optional field `spec.autoscaling.forecast` in the CRD of the Tailoring, and `--reuse-values` works.

- New: `metrics.url`, which creates the Atelier, or tells an agent where the metrics are. See [Metrics](#metrics). If you have `atelier.create` or `agent.prometheus.url`, keep it; there is no need to change.
- New: `integrations.existingSecret`, see [Integrations](#integrations), and `agent.token`, which connects [another cluster](#another-cluster) with one command.
- New with `mode=all-in-one` and `server`: the UI [creates its own key](#the-key-of-the-ui), and Argo CD needs [no Secrets made by hand](#argo-cd). A key in `ui.apiKey.existingSecret` and your own Secrets stay in use.
- Without `ui.apiKey.existingSecret`, Helm refuses to replace a Secret `sartor-ui-api-key` that you created. The error says what to do.

**To go back to chart 0.3.9 or older**, use `helm rollback`, or `helm upgrade` with your values without these. If the Atelier came from `metrics.url`, set `atelier.create` and `atelier.spec` first, or the older chart deletes it.

### From 0.3.7 to 0.3.9

Version 0.3.8 was never published.

**Without `mode`, nothing has to be done and nothing changes**, except with `crds.install=false`: then apply `files/crds` yourself. The rendered resources are the same except for the chart version in their labels and new optional fields in the CRDs. The Tailoring gets `spec.autoscaling`, `spec.writeBack.autoscaler`, `status.scaling.conversion`, `status.policies`, and `id` and `autoscaling` in `status.changes[]`, and the Atelier `spec.prSettings.maxChangePercent`. `--reuse-values` works, and the default image tag stays 0.2.0.

**The modes `all-in-one`, `server` and `agent` are no longer a preview.** The default is still the controller. To change to the server, follow [From the controller to the server](#from-the-controller-to-the-server). New in these modes:

- [Pull requests](#pull-requests), off by default: `server.gitWriteback`.
- A report on [what keeps nodes running](#what-keeps-nodes-running), off by default: `agent.collectNodes.enabled`, with `mode=all-in-one` or `agent`. It needs [newer images](#images) of the server and the agent. An older agent exits with `flag provided but not defined`.
- Workloads that a [policy](#recommendations) selects are analysed without a Tailoring.
- [Metrics from ClickHouse](#where-the-metrics-come-from) through the agent: `agent.clickhouse`.
- [A daily backup](#backup-and-restore) of the bundled database: `postgresql.backup`.
- Higher memory limits after OOM kills: `agent.oomPatching.enabled`.
- `server.agents.addresses`, which the API shows to those who add a cluster.

**With an image from commit `51b994d` of sartor on**, which has [fixed scaling targets](#hpas-and-keda), in every mode, also with only the controller:

- **Some limits rise.** When an HPA or ScaledObject already has a fixed cpu or memory target (`AverageValue`), a recommended limit stays at least 20% above it, but not above the current limit. A memory request that follows the limit rises too. With write-back on, this can open pull requests.
- **The condition `ScalingPointShifted` is `True` more often**, so an alert on it can fire more.
- **`spec.autoscaling` takes effect at once.** `utilizationTargets: convert` lets pull requests change scaling targets, and `cpuRequestFloor: scalingPoint` can raise the recommended cpu request. Nothing sets them by default.
- **Pull requests take smaller steps.** Where neither the FitProfile nor a policy sets `maxChangePercent`, a pull request now changes each value by at most 50%, and the next one continues after the cooldown. Raises after an OOM kill or with heavy throttling aren't limited by this default. **To keep the behaviour from before**, set [`prSettings.maxChangePercent: 100`](#how-far-a-pull-request-goes) in the Atelier, in the same upgrade.

If you already use one of the modes with a server or an agent:

- **Set newer image tags in the same upgrade.** The chart needs a server that can open pull requests, also when that is off. With an older one, [the Job before the upgrade](#images) fails and nothing changes.
- **Upgrade the release with the server first**, then those with `mode=agent`.
- **The agent can `list` and `watch` all namespaces now**, because an annotation on a namespace can stop pull requests. Before, it could only read `kube-system`. With `rbac.create=false`, grant it yourself.

**To go back to chart 0.3.7 or older**, first set `server.gitWriteback.enabled=false`, if you had turned it on. Then use `helm rollback`, or `helm upgrade` with your values without `server.gitWriteback`, `server.agents.addresses`, `agent.clickhouse`, `agent.oomPatching`, `agent.collectNodes`, `postgresql.backup` and `atelier.spec.prSettings.maxChangePercent`. The volume with the backups stays.

### From 0.3.6 to 0.3.7

**Nothing has to be done and nothing changes.** The rendered resources are the same except for the chart version in their labels and the new optional field `status.summary` in the CRD of the Tailoring, and `--reuse-values` works. The default image tag stays 0.2.0.

- New: `mode=all-in-one`, `server` and `agent`, with a database and for several clusters. In 0.3.7 they were a preview that only recommends. See [Server and agents](#server-and-agents). To turn it on in an existing release, use `--reset-then-reuse-values` (Helm 3.14 or later) or your values file, because `--reuse-values` leaves out the new default values.

**To go back to chart 0.3.6 or older**, use `helm rollback`, or `helm upgrade` with your values without `mode`, `cluster`, `postgresql`, `externalDatabase`, `agent` and `server.agents`. The volume and the Secrets listed [there](#uninstall) stay.

### From 0.3.5 to 0.3.6

**Nothing has to be done and nothing changes.** The Deployments, the permissions and the CRDs stay as they are, and `--reuse-values` works. The default image tag stays 0.2.0.

- New: `server.autoDiscover.readNodes`, off by default, and a section about [GPUs](#gpus).
- The chart now checks `atelier.spec.pricing` itself: a `region` without a `provider`, and GPU prices that aren't quoted or have a wrong model name. The CRD refuses these too, but on a first install only after everything else is installed.

**To go back to chart 0.3.5 or older**, use `helm rollback`, or `helm upgrade` with your values without `readNodes`. With `--reuse-values`, the older charts can refuse the new value: `Additional property readNodes is not allowed`.

### From 0.3.4 to 0.3.5

**Nothing has to be done and nothing changes**, with two exceptions. The Deployments and the permissions stay as they are, and `--reuse-values` works.

- With `crds.install=false`, apply `files/crds` yourself.
- With `type: gitlab` in the Atelier and `controller.gitWriteback.enabled=true`, the chart now refuses release tags up to 0.3.0. These images only support GitHub: they give recommendations, but every write-back fails with `git provider "gitlab" is not supported yet`. Use a newer image, or turn write-back off. The chart can't check an Atelier that you created yourself.

The default image tag stays 0.2.0. With images newer than 0.3.0:

- Sartor can open merge requests on [GitLab](#gitlab).
- Tailorings can write to HelmReleases and Kustomizations of Flux, and show whether Flux or Argo CD deploys the workload. Neither needs a new value or permission. [`flux.enabled`](#flux) adds warnings, for example about a suspended HelmRelease.
- Tailorings can write the values of several containers of a Helm chart, with `spec.writeBack.containers`.
- The Atelier CRD also gets `spec.pricing.gpus`, your own prices of GPUs.

**Before you go back to chart 0.3.4 or older**, change the Tailorings that use `spec.writeBack.type: flux-helmrelease` or `flux-kustomization`, `spec.writeBack.flux` or `spec.writeBack.containers`. The older CRDs don't have them, so these Tailorings would be invalid or lose the fields.

### From 0.3.3 to 0.3.4

**With the default image tag, 0.2.0, nothing has to be done and nothing changes**, except with `crds.install=false`: then apply `files/crds` yourself.

- Sartor sizes CronJobs, Jobs and ScaledJobs from the peak usage of their last runs. The Tailoring CRD gets the status fields for it. Without them, the savings of jobs are missing.
- Your own definitions can set `lastRuns`.

### From 0.3.2 to 0.3.3

**With the default image tag, 0.2.0, nothing has to be done and nothing changes**, except with `crds.install=false`: then apply `files/crds` yourself.

With images newer than 0.3.0, Sartor can size more than Deployments, StatefulSets and DaemonSets, for example an Argo Rollout or a CloudNativePG Cluster. See [Target kinds](#target-kinds).

- **The controller gets more read access:** `get` and `list` on the kinds of the ten presets, in the whole cluster. With discovery, the server gets `list` on them. There is no new write access. Turn a preset off to leave its kinds out.
- **Older release tags get no such access.** With them, the chart also refuses to turn a preset off and to add definitions, because these images exit with `flag provided but not defined`.
- The Tailoring CRD now accepts other kinds in `spec.target`, whatever the image. An older controller reports such a Tailoring as `TargetNotFound`, with the message `unsupported target kind`. Others are not affected.
- With the default `targetKinds`, the Deployments stay as they are. `--reuse-values` works.

### From 0.3.1 to 0.3.2

Nothing has to be done, except with `crds.install=false`: then apply `files/crds` yourself.

- The Tailoring CRD gets `spec.writeBack.includeInitContainers`, which lets Sartor write the values of native sidecars, and `role` in `status.lastAnalysis`, which tells sidecars and init containers from the others. Existing Tailorings write the same containers as before.
- `server.apiKeySecretName` can now be empty, which turns authentication off.

### From 0.3.0 to 0.3.1

Only the Tailoring CRD changes: it gets `status.observedTarget` and `status.changes[].target`, which name the workload that an analysis and a pull request belong to. Nothing has to be done, except with `crds.install=false`: then apply `files/crds` yourself.

Without these fields, a controller that knows them can't record the target. After you edit a Tailoring, its recommendation then can't be applied until the next analysis.

### From 0.2.x to 0.3.x

No values have to change: with the same values, the Deployments stay as they are. `--reuse-values` works too.

**Before you upgrade, replace durations such as `7d` with hours (`168h`)** in a Tailoring's `spec.analysisWindow` and in the Atelier's `spec.defaultAnalysisWindow` and `spec.prSettings.cooldownPeriod`:

- Controller images up to 0.3.0 can't read days. A single such value in any Tailoring or the Atelier already stops the analysis of **all** Tailorings, before the upgrade as well as after it.
- The new CRDs reject days in new objects, on Kubernetes 1.25 and later. The upgrade itself succeeds with stored ones.
- With newer images, a stored `7d` no longer affects other Tailorings. On Kubernetes 1.25 to 1.32 the Tailoring that holds it isn't analysed until you correct it.

Look for them with:

```bash
kubectl get tailorings -A -o custom-columns=NAMESPACE:.metadata.namespace,NAME:.metadata.name,WINDOW:.spec.analysisWindow
kubectl get ateliers -o custom-columns=NAME:.metadata.name,WINDOW:.spec.defaultAnalysisWindow,COOLDOWN:.spec.prSettings.cooldownPeriod
```

**With `crds.install=false`, apply the CRDs in `files/crds` yourself.** The API server drops status fields that the CRDs don't have, without an error: the recommendation history (`status.recommendationHistory`) and the pull request changes (`status.changes`) would be missing, and with them the fleet charts and verified savings. They can't be recovered later.

**The new features need images newer than 0.3.0, and the default image tag of charts 0.3.x is 0.2.0.** The chart refuses these settings while a component they concern has a release tag up to 0.3.0:

| Setting | Component | What an older image does with it |
|---------|-----------|----------------------------------|
| `controller.gitWriteback.trackPullRequests`, `controller.gitWriteback.prCheckInterval` | controller | Exits with `flag provided but not defined`, so nothing is analysed |
| `server.autoDiscover.enabled` | server | Exits with the same error, so there is no API and no data in the UI |
| `server.autoDiscover.readNodes` | server | Exits with the same error. Builds of `main` before commit `77ff2dd` do too, and the chart can't tell |
| `targetKinds`, with a preset that is off or own definitions | controller and server | Exits with the same error |
| `atelier.spec.metricsSource` with ClickHouse | controller and server | Ignores it: analysis fails with a Prometheus error, or uses `prometheus` when that is set too |
| `atelier.spec.pricing`, also `gpus` | controller and server | Ignores it: savings have no cost figures |
| `atelier.spec.gitProvider.type: gitlab` with write-back | controller | Doesn't support GitLab: every write-back fails with `git provider "gitlab" is not supported yet` |
| `flux.enabled` | controller | Ignores it |
| `mode: all-in-one`, `server`, `agent` | server and agent | There is no agent, and the server ignores the database. The chart also [tries the image](#images) of the server before it installs anything |

Set `controller.image.tag` and `server.image.tag` to a newer version to use them. The chart can't tell what other tags (`main`, a commit, `latest`) and digests contain, so it accepts them, and it doesn't check an Atelier that you create yourself.

**It can't check Tailorings either.** The CRDs accept `spec.writeBack.type: flux-helmrelease` and `flux-kustomization` and `spec.writeBack.containers` whatever the image, but images up to 0.3.0, and so the default one, can't write them. With write-back on, such a Tailoring gets its recommendation, but no pull request: it shows `WriteBackFailed`, with `unsupported writeBack type` or `helmValuePath is required`. Others are not affected.

`helm rollback` also puts the older CRDs back, and the API server then drops the status fields that they don't have. After going back to a chart 0.2.x or to images up to 0.3.0, the recommendation history and the pull request changes are lost. Tailorings and their recommendations stay.

When you move to sartor images newer than 0.3.0:

- Upgrade the controller and the server together, with the same tag. While they differ, for example after a rollback of only one, the MCP tool `apply_recommendations` can refuse workloads with sidecars or init containers until the controller has analysed them again. It never writes a wrong container.
- With `controller.gitWriteback.enabled=true` the controller also tracks its pull requests, with one request to the git provider per open pull request every 5 minutes. `controller.gitWriteback.trackPullRequests=false` turns this off, and with it verified savings.
- **Check the Secret with the API keys.** The server no longer starts without authentication when it can't tell whether keys are configured. It stops with an error when it can't read the Secret (with `rbac.create=false`, grant it `get`), when no entry named `api-key` or `key-*` has a value, and when `server.apiKeySecretName` names a Secret other than the default that doesn't exist. Installs without API keys stay open as before.
- Changed API keys apply within 30 seconds, without a restart. That includes creating the Secret, which turns authentication on: give the UI a key too (`ui.apiKey`).
- The server also serves a read-only MCP endpoint on `/mcp`. It requires an API key when API keys are configured, like the rest of the API. `server.extraArgs: ["--enable-mcp=false"]` turns it off.
- If your Atelier has `spec.opencost.enabled: true`, the controller now checks that connection every 5 minutes; before, the setting had no effect there.
- Read the release notes of [sartor](https://github.com/sartorproj/sartor/releases) for changed recommendations.

## Atelier

Sartor reads its configuration from one cluster-wide `Atelier`. [`metrics.url`](#metrics) creates one with defaults. For everything else, use `atelier.spec`, with or without `metrics.url`, or create the Atelier yourself:

```yaml
atelier:
  create: true
  spec:
    prometheus:
      url: http://prometheus.monitoring:9090
      secretRef:          # optional: username and password, or token
        name: prometheus-auth
    gitProvider:          # required by the CRD, also for a recommend-only install
      type: github
      secretRef:
        name: git-credentials
```

`atelier.spec` is passed on as it is; [docs/configuration.md](https://github.com/sartorproj/sartor/blob/main/docs/configuration.md) in sartor lists all fields. The chart only fills in the namespace of each `secretRef`: create these Secrets in the release namespace, the only one Sartor reads Secrets from.

`type` is `github` or `gitlab`. There is one Git provider for each install.

### How far a pull request goes

```yaml
atelier:
  spec:
    prSettings:
      maxChangePercent: 50 # 1 to 100
```

One pull request changes a value by at most this much, up or down, where neither the FitProfile nor a policy sets `maxChangePercent`. Without it, 50 applies, and `100` is no limit. It needs an image that has it; older ones ignore it. With a server and agents, the Atelier in the cluster of the server counts for all clusters. [How far one change goes](https://github.com/sartorproj/sartor/blob/main/docs/configuration.md#how-far-one-change-goes) has the rules.

### GitLab

Needs an image newer than 0.3.0 (the default is 0.2.0), and GitLab 16.0 or later for a self-hosted one.

```yaml
controller:
  gitWriteback:
    enabled: true
atelier:
  create: true
  spec:
    prometheus:
      url: http://prometheus.monitoring:9090
    gitProvider:
      type: gitlab
      baseURL: https://gitlab.example.com   # only for a self-hosted GitLab
      secretRef:
        name: gitlab-token
```

Create the Secret in the release namespace. The chart never takes a token as a value, because values are stored in the release:

```bash
kubectl create secret generic gitlab-token -n sartor-system \
  --from-literal=token=YOUR_GITLAB_TOKEN \
  --from-file=ca.crt=ca.crt   # only for a private certificate authority
```

| Key | Required | Content |
|-----|----------|---------|
| `token` | Yes | A project, group, service account or personal access token with the scope `api`, whose user has at least the role Developer in every project Sartor writes to |
| `ca.crt` | No | PEM certificates of a private certificate authority, trusted in addition to those of the system |

- `baseURL` is the address of the web interface, also with a path. It must start with `https://`. There is no setting to skip the check of the certificate; use `ca.crt`.
- A changed Secret is used from the next request on, without a restart.
- `kubectl describe atelier default` shows in the condition `GitProviderConnected` why a connection fails, and from 14 days before that the token expires.

[GitLab](https://github.com/sartorproj/sartor/blob/main/docs/configuration.md#gitlab) in sartor's documentation has more on tokens, protected branches and renamed projects.

### ClickHouse and prices

**Usage from ClickHouse** instead of Prometheus. Needs images newer than 0.3.0. The preset is `otel` (OpenTelemetry collector, ClickStack), `prometheus-names` or `signoz`:

```yaml
atelier:
  create: true
  spec:
    metricsSource:
      type: clickhouse
      clickhouse:
        url: http://clickhouse.monitoring:8123   # without credentials
        preset: otel
        secretRef:        # optional: username and password of a read-only user
          name: clickhouse-auth
    gitProvider: {type: github, secretRef: {name: git-credentials}}
```

The presets `otel` and `signoz` know about CPU throttling only when the collector also scrapes cAdvisor's throttling counters. Without them, Sartor may lower the CPU of a container that its limit holds back, and warns about it; see [CPU throttling](https://github.com/sartorproj/sartor/blob/main/docs/configuration.md#clickhouse-throttling).

**Prices**, without which savings have no cost figures. They need images newer than 0.3.0. `source: opencost` uses the prices OpenCost measured and falls back to the built-in ones of `provider`:

```yaml
atelier:
  spec:
    pricing:
      source: opencost    # or static, the default
      provider: aws       # aws, azure or gcp
      region: eu-west-1
    opencost:
      enabled: true
      url: http://opencost.opencost:9003
```

`region` needs a `provider`. A `provider` without a `region` uses us-east-1, eastus or us-central1. Without a `provider`, set `cpuPerCoreHour` and `memoryPerGiBHour`. Prices of [GPUs](#gpus) go in `gpus`.

### Datadog

```bash
kubectl create secret generic datadog -n sartor-system --from-literal=api-key=API_KEY --from-literal=app-key=APP_KEY
```

```yaml
atelier:
  create: true
  spec:
    metricsSource:
      type: datadog
      datadog:
        site: datadoghq.eu
        secretRef: {name: datadog}
        clusterTag: kube_cluster_name   # Recommended, and required for several clusters
    gitProvider:
      type: github
      secretRef: {name: sartor-git}
```

The application key needs the scope `timeseries_query`. Leave `metrics.url` out, because the site is the address, and `server.autoDiscover.enabled` too: Datadog can't list workloads. Set `clusterTag` also with one cluster: without it, Sartor reads nothing as soon as metrics of a second cluster, or some without the name of a cluster, arrive. Every Tailoring then needs `spec.target.cluster`. All metrics need the tag `kube_cluster_name`, which `DD_CLUSTER_NAME` sets in the agents of Datadog. These keys are only for metrics; for the logs in Datadog, see [Integrations](#integrations). [docs/datadog.md](https://github.com/sartorproj/sartor/blob/main/docs/datadog.md) in sartor says what Datadog can't tell.

### What to know

- **First install: use `--wait`.** Helm can't create an Atelier in the same step as its CRD, so on the first install it is a post-install hook. The API server needs a moment before it knows the new CRD, on any cluster, and without `--wait` Helm may be faster:

  ```bash
  helm install sartor . -n sartor-system --create-namespace -f values.yaml --wait
  ```

  If the install fails with `no matches for kind "Atelier"`, everything else is installed. Finish with the same values:

  ```bash
  helm upgrade --install sartor . -n sartor-system -f values.yaml --wait
  ```
- **Upgrades.** The first upgrade after that install replaces the Atelier once and makes it part of the release. Later upgrades change it in place and keep its status.
- **An Atelier you created yourself** is never taken over; Helm stops with `invalid ownership metadata`. Leave `atelier.create` off, or delete yours first. Sartor uses only one Atelier, so don't add a second one with another name.
- **Uninstall** deletes the Atelier, except after a first install without any upgrade. Then delete it with `kubectl delete atelier default`.

## Flux

**The default image, 0.2.0, can't do this yet.** With images newer than 0.3.0, Sartor writes to the files of [HelmReleases](https://github.com/sartorproj/sartor/blob/main/docs/configuration.md#flux-helmrelease) and [Kustomizations](https://github.com/sartorproj/sartor/blob/main/docs/configuration.md#flux-kustomization), and shows in each Tailoring whether Flux or Argo CD [deploys the workload](https://github.com/sartorproj/sartor/blob/main/docs/configuration.md#who-deploys-a-workload). That needs no value and no permission.

`flux.enabled=true` also lets the controller read the HelmRelease or Kustomization in the cluster. Sartor then warns in the Tailoring, and in the pull or merge request, when it is suspended, not ready, or overrides the values that Sartor writes.

```yaml
flux:
  enabled: true
```

- **Permission:** only `get` on `helmreleases.helm.toolkit.fluxcd.io` and `kustomizations.kustomize.toolkit.fluxcd.io`, in all namespaces, in a ClusterRole of its own. It is off by default, because a HelmRelease can have secrets in `spec.values`. Sartor stores none of the values. With `rbac.create=false`, grant it yourself.
- **Atelier:** the value also sets `spec.flux.enabled` in the Atelier that the chart creates. With `atelier.create=false`, set that field in your own Atelier; the value then only grants the permission.
- **Flux doesn't have to be installed.** Without its CRDs, a Tailoring whose workload has the labels of Flux gets a note, and everything else works.
- It applies from the next analysis of each Tailoring.

## HPAs and KEDA

A target such as 70% cpu is a percentage of the request, so with a lower request pods are added earlier. Sartor sizes requests with that in mind. It can also replace the percentage with the amount it stands for, in the same commit as the new requests: 70% of `500m` becomes a fixed `350m`. **This is off by default, and needs no value of the chart and no other permission.** The default image, 0.2.0, can't do it and ignores the settings.

For one workload, set it in the Tailoring:

```yaml
spec:
  autoscaling:
    utilizationTargets: convert
  writeBack:
    type: raw
    repository: org/repo
    path: apps/my-app/deployment.yaml
    autoscaler:
      path: apps/my-app/hpa.yaml # only when it is in another file
```

With a [server](#server-and-agents), a policy sets it for many workloads:

```bash
curl -X PUT -H "Authorization: Bearer $SARTOR_API_KEY" -H "If-None-Match: *" \
  http://localhost:8080/api/v2/policies/fixed-scaling-targets -d '{
    "priority": 200,
    "scope": {"include": [{"clusters": ["production"], "namespaces": ["shop"]}]},
    "settings": {"autoscaling": {"utilizationTargets": "convert"}},
    "mode": "write"
  }'
```

- **Look first at what it would change.** By default it is only shown: with the controller in `status.scaling.conversion` of the Tailoring, with a server and agents in `autoscaling` of the workload in the API. `GET /api/v2/workloads?convertible=true` lists these workloads. For nearly idle workloads, [`convert` can recommend more](https://github.com/sartorproj/sartor/blob/main/docs/configuration.md#converting-can-recommend-more) than the default.
- **It changes pull requests only with [write-back](#safe-defaults) on.** Otherwise the recommendation stays as it is.
- **The file of the autoscaler** is in `writeBack.autoscaler`, for a workload without a Tailoring in the `writeBack` of its override. Helm charts have to take the whole list of metrics, not only a percentage. When Sartor can't change a target, it says why in the same places.
- **To turn it off**, set `keep` before you revert a merged pull request. Otherwise Sartor proposes the same change again.

All rules are in [the documentation of Sartor](https://github.com/sartorproj/sartor/blob/main/docs/configuration.md#autoscalingpolicy).

## Server and agents

| `mode` | Installs | For |
|--------|----------|-----|
| empty or `controller` | What the rest of this page describes | One cluster, without a database |
| `all-in-one` | API server, PostgreSQL and agent | One cluster, or the first of several |
| `server` | API server and PostgreSQL | A cluster that only runs the server |
| `agent` | Agent | Each further cluster |

An agent sends the server what it needs to know about the workloads of its cluster, over a connection that it opens itself. The database keeps the history of recommendations and changes for 400 days, and API keys with roles. **The server analyses the Tailorings of all clusters with an agent**, every `server.analysisInterval` (`6h`), and the agent writes a short form of the result into `status.summary` of each. The controller doesn't run in these modes.

**By default it only recommends.** Turn on [pull requests](#pull-requests), [changes without Git](#changes-without-git) and `agent.oomPatching.enabled` separately. The values of the controller for this, `controller.gitWriteback.enabled` and `controller.oomPatching.enabled`, have to be off.

If the controller runs in your cluster now, see [From the controller to the server](#from-the-controller-to-the-server).

### Images

**No release of Sartor supports this yet**, so set both tags to the same build of sartor. `6d8e6e5` has all that this page describes, except the rows of this table with a newer commit:

| You use | Server and agent from commit |
|---|---|
| The modes, without what is below | `51b994d` |
| [What keeps nodes running](#what-keeps-nodes-running), `agent.collectNodes.enabled` | `8c71bf4` |
| [Forecasts](#scaling-on-a-forecast) that are only shown, and `agent.forecast.measurePodStarts` | `3183539` |
| [Changes without Git](#changes-without-git), `agent.apply.enabled` | the one in `files/crds/SARTOR_COMMIT`. To see, undo, pause and stop them in the UI, also the UI from commit `6b90660` |
| The [key of the UI](#the-key-of-the-ui) that the chart creates, or [Argo CD](#argo-cd) without Secrets of your own | `169b3ff`. With an older one, use your own Secrets |
| [Sign-in](#sign-in) with OIDC | `dc9580a`, and the UI from commit `96e1dfd`. The chart checks both |
| [Approvals](#approvals) of changes | `b3b3694`, and sign-in |
| Sign-in with [SCIM](#people-and-groups-over-scim) or for [MCP clients](#mcp-clients) | `efe506e`. The chart checks it |
| Sign-in with [SAML](#saml) | `6d8e6e5`. The chart checks it |
| [Forecasts](#scaling-on-a-forecast) that KEDA uses, `agent.forecast.enabled` | `TAG` |
| [Integrations](#integrations), `server.publicUrl`, [what changed, and logs for alerts](#what-changed-and-logs-for-alerts), [Datadog](#datadog) | `TAG` |

```yaml
mode: all-in-one
cluster:
  name: production   # how this cluster is called in the database
server:
  image: {tag: "6d8e6e5"}
agent:
  image: {tag: "6d8e6e5"}
```

Keep the quotes: without them, a tag of only digits, as some commit ids are, becomes another number. The chart refuses release tags up to 0.3.0, also the default one. For other tags and digests it starts the server image once, in a Job that runs before anything is installed or upgraded. With an older image, also one that can't open pull requests yet, that Job fails and Helm stops with `pre-upgrade hooks failed` or `pre-install hooks failed`. Its log says `flag provided but not defined`:

```bash
kubectl logs -n sartor-system job/sartor-prepare -c check-image
```

If this container succeeded, look at `-c check-commands`: the image is then too old only for the key of the UI or for Secrets made by the Job.

**Going back to an older image** works with the same database, but [make a backup](#backup-and-restore) before each upgrade anyway. In a test, the servers of `5fe83c4` and `8c71bf4` started and answered on a database that `169b3ff` had set up. Until you upgrade again:

- API keys limited to namespaces, or to clusters by a pattern such as `prod-*`, lose access: they see nothing.
- Access rules don't count. Everyone has only the role of their key.

Also turn off what the older image doesn't know, by the table above. If a later version changes the database so that an older server can't use it, that server doesn't start, and its log says `this server is too old for the database`.

Choose `cluster.name` before you install. With another name later, the history starts again under that name.

### This cluster

With `all-in-one`, a Job registers the cluster after the install, and the agent connects within about three minutes:

```bash
kubectl exec -n sartor-system deploy/sartor-server -- /server clusters list
```

- The Job runs again on each upgrade, and changes nothing if the cluster is registered.
- **To keep a cluster out, use `clusters revoke NAME`.** After `clusters remove NAME`, the next upgrade registers it again.
- If the Job fails, Helm says `post-install hooks failed`. `kubectl logs -n sartor-system job/sartor-setup` has the reason.

### Another cluster

1. Agents must reach the server, in one of two ways:
   - **Directly**, with `server.agents.service.type: LoadBalancer`. What is in front of it must pass TLS through. The address is `grpcs://HOST:8443`.
   - **Through the Ingress of the API** (`server.ingress`), which must allow WebSocket and long connections. The address is `wss://HOST`. Only the path `/agent/connect` is needed.

2. On the cluster of the server, create the cluster, a token and the hash of the certificate authority. The token works once, for an hour:

   ```bash
   server="kubectl exec -n sartor-system deploy/sartor-server -- /server"
   $server clusters create staging
   $server clusters token staging > token
   $server agent-ca hash --dir /etc/sartor/agent-ca > ca-hash
   ```

3. On the other cluster, with the token as a value:

   ```bash
   helm install sartor oci://ghcr.io/sartorproj/charts/sartor --version 0.3.15 -n sartor-system --create-namespace --wait \
     --set mode=agent \
     --set 'agent.server.addresses={grpcs://sartor.example.com:8443}' \
     --set agent.token="$(cat token)" --set agent.server.caHash="$(cat ca-hash)" \
     --set metrics.url=http://prometheus.monitoring.svc:9090 \
     --set-string agent.image.tag=6d8e6e5
   ```

   `metrics.url` is the Prometheus of that cluster. Leave it out if the server reads the metrics of all clusters in [one place](#where-the-metrics-come-from).

   A value is stored in the release, but this token is worthless once it was used. **If your values are in Git**, use a Secret instead:

   ```bash
   kubectl create namespace sartor-system
   kubectl create secret generic sartor-agent-token -n sartor-system --from-file=token --from-file=ca-hash
   ```

   ```yaml
   mode: agent
   agent:
     image: {tag: "6d8e6e5"}
     server:
       addresses: ["grpcs://sartor.example.com:8443"]   # several are tried in this order
   ```

The Secret is only needed until the cluster is registered. The agent then has a certificate of its own in the Secret `<fullname>-agent-identity`, and renews it.

- For a `wss://` address with a private certificate authority, set `agent.server.tlsCASecret` to a Secret with `ca.crt`.
- `metrics.url`, or `agent.prometheus` and `agent.clickhouse` with more settings, lets the server read the metrics of that cluster [through the agent](#where-the-metrics-come-from).
- You can also add clusters with the API (`POST /api/v2/clusters`). It returns the commands for step 3, with the addresses in `server.agents.addresses`.
- A cluster has one agent. More replicas are standbys.

### Recommendations

The server needs an [Atelier](#atelier) in its own cluster. Its settings apply to all clusters.

- **Results** are in the UI and the API, and in short form in `status.summary` of the Tailoring. Without [pull requests](#pull-requests), `applicable` in the API is `false` with the reason `recommendOnly`.
- **A new Tailoring** is analysed within 10 minutes, so that many new ones don't query the metrics at once. An edited one keeps its result until its next analysis, at most `server.analysisInterval` later. Only another target counts at once.
- **[Policies and overrides](https://github.com/sartorproj/sartor/blob/main/docs/policies.md)** set how many workloads are sized, and are managed with the API. The server also analyses the workloads that a policy selects and that have no Tailoring.
- **Other workloads without a Tailoring** are missing in the UI and the API unless you turn on [discovery](#discovery) with `server.autoDiscover.enabled=true`. It is off by default.
- **If an analysis fails**, for example because the metrics can't be read, the last result stays. The reason is in the condition `Analyzed` of the workload in the API, not in `clusters list`.

### Pull requests

```yaml
server:
  gitWriteback:
    enabled: true
```

The server then opens pull requests, or merge requests on [GitLab](#gitlab), for **all** clusters with an agent. The provider and its token come from the Atelier in the cluster of the server. The repository and the file come from each Tailoring, or for a workload without one from `writeBack` in its override. The agents know nothing about Git.

- **To leave out some workloads or clusters**, use a policy with `"mode": "recommend"`, `spec.paused`, or the annotation `sartor.sartorproj.io/write-back: disabled` on the workload or its namespace. [Who may write to Git](https://github.com/sartorproj/sartor/blob/main/docs/policies.md#who-may-write-to-git) in sartor has the rules.
- **The state** of each pull request is in the API under `/api/v2/changes`, up to whether the workload behaves well afterwards.
- `server.extraArgs: ["--mcp-allow-writes"]` also lets MCP clients with the role `operator` open them. The chart refuses it while `server.gitWriteback.enabled` is off.
- **[Changes without Git](#changes-without-git) need `server.gitWriteback.enabled` too**, also when no Git provider is set up. Despite its name, it lets the server make changes at all.

### Changes without Git

An agent can change the CPU and memory of pods itself, without a pull request and without a restart, after somebody has approved the change. **This is off by default,** and while it's off, the agent has no permission to change a pod. In the release that runs the agent of the cluster:

```yaml
agent:
  apply:
    enabled: true
    namespaces: [shop, checkout]
server:                 # only with mode=all-in-one
  gitWriteback:
    enabled: true
  auth:
    enabled: true       # and an identity provider, see "Sign-in"
```

It also needs:

- **Kubernetes 1.36 or newer.** The chart refuses an older one. Without a cluster, `helm template` needs `--kube-version`.
- **[Sign-in](#sign-in), and somebody who may approve:** a person with the role `approver` or `admin` for these namespaces. With `mode=agent` the chart can't see the settings of the server, so check there that sign-in and `server.gitWriteback.enabled` are on.
- **A policy with `"applyWith": "agent"`** for the workloads. Without one, nothing is changed. [Changes without Git](https://github.com/sartorproj/sartor/blob/main/docs/policies.md#changes-without-git) in sartor has an example.
- **The namespaces have to exist** before every install and upgrade. Before you delete one, remove it from the list and upgrade. Otherwise every later upgrade fails with `namespaces "shop" not found`, also one that is about something else.

It needs no Git provider and no token. With `mode=server`, `metrics.url` and only agents of other clusters that make such changes, the chart can't know that and asks for the token of a Git provider. Set `atelier.spec.gitProvider.secretRef.name=sartor-git` then. The Secret doesn't have to exist until you want pull requests.

**What changes for you as an operator:**

- **Git and the cluster differ.** The Deployment, StatefulSet or DaemonSet is never edited, so Argo CD and Flux show no difference. `kubectl get pod` shows other values than the workload. If the workload gets other values, for example from Git, those win.
- **The chart installs an admission policy,** `sartor-applied-resources`. It gives new pods in these namespaces the approved values, also while the agent and the server are away. If the policy fails, pods start with the values of their workload. There is one for each cluster, so only one release in a cluster can turn this on. Don't edit it or its binding: the agent changes nothing while they differ from those in the chart. An upgrade alone may not repair them. Delete both, and then run `helm upgrade` with your values again. Until then, new pods get the values of their workload:

  ```bash
  kubectl delete mutatingadmissionpolicy,mutatingadmissionpolicybinding sartor-applied-resources
  ```

- **The agent gets new permissions,** see below. It changes CPU and memory only within its own limits, `maxDecreasePercent`, `floor` and `ceiling`, whatever the server says. It has to trust the server that somebody approved. So only name namespaces where you would accept wrong values within these limits.
- **It undoes a change by itself** when pods get worse, without asking again.
- **Each of these namespaces gets an object `AppliedResources`** with the name `applied`. It shows what was changed, and why some pods don't have the values yet: `kubectl get appliedresources applied -n shop -o yaml`.

| Permission of the agent | Where |
|---|---|
| `list` pods and events, and `patch` `pods/resize`, which accepts nothing but CPU and memory | only `agent.apply.namespaces` |
| `create`, `get` and `update` its `AppliedResources` | only `agent.apply.namespaces` |
| `list` and `watch` `AppliedResources`, and `get` the admission policy and its binding | the whole cluster |
| `list` nodes and pods, only with `agent.apply.readNodes=true` | the whole cluster |

**Room on the nodes.** To give running pods more, the agent has to know if their node has room, and for that it must be able to list all nodes and pods. That is wider than the rest, so it's a separate setting, `agent.apply.readNodes`. `agent.collectNodes.enabled` grants the same. Without it, the agent only tries up to Kubernetes 1.37, and takes the values back if there is no room. From 1.38 on, it doesn't raise the requests of running pods at all. New pods get the values anyway. The notice `NodesNotReadable` in the UI and in `AppliedResources` says so.

**To stop at once** in a namespace, also when the server or the agent is away:

```bash
kubectl patch appliedresources applied -n shop --type merge -p '{"stopped":true,"stoppedBy":null}'
```

New pods then get the values of their workload again. Running pods keep what they have. The agent changes nothing more there and undoes nothing, until you set `stopped` back to `false`. In the UI, people with the role `operator`, `approver` or `admin` can also stop or pause a namespace or a cluster.

#### Turning changes without Git off

1. Delete the policies with `"applyWith": "agent"`, so that nobody is asked for new changes.
2. Undo the changes that you don't want to keep, in the UI or with the API. Running pods get the values of their workload back, as far as that works without a restart.
3. **Wait until each undo has finished:** the change is then `Undone`, in the UI and in `AppliedResources`. The next step takes away the permissions that an undo needs. While the changes of a namespace or cluster are stopped, an undo waits, so let them go on first. The agent also has to be connected.
4. Set `agent.apply.enabled=false`. This removes the admission policy and the permissions. With `mode=all-in-one` and no Git provider, **set `server.gitWriteback.enabled=false` too**, in the same upgrade. Otherwise the chart asks for the token that pull requests need, and refuses the upgrade, so everything stays on. If agents of other clusters still make such changes, leave `server.gitWriteback.enabled` on and set `atelier.spec.gitProvider.secretRef.name=sartor-git` instead.

Without an undo, running pods keep the changed values until they are replaced, and new pods get those of their workload. The objects `AppliedResources` stay, also after an uninstall. If you turn this on again, new pods get the values of the changes in them that you haven't undone. To start from nothing, delete them while it's off: `kubectl delete appliedresources applied -n shop`.

When you remove one namespace from the list, the same is true for that namespace, so undo its changes first.

#### Approvals

With [sign-in](#sign-in), a policy can require that a person approves each change before the server writes it to Git. Somebody with the role `approver` or `admin` does that in the UI, and nobody can approve what they asked for themselves:

```bash
curl --fail-with-body -X PUT -H "Authorization: Bearer $SARTOR_API_KEY" -H "Content-Type: application/json" \
  https://sartor.example.com/api/v2/policies/approvals -d '{
    "priority": 100, "scope": {"include": [{"clusters": ["production"]}]},
    "guardrails": {"approval": {"required": true}}}'
```

- It counts for all pull requests of the server, but not for those of `mode=controller`.
- **If you turn sign-in off,** nothing is lost, but these changes wait until it is on again or the policy is gone.
- [Approvals](https://github.com/sartorproj/sartor/blob/main/docs/policies.md#approvals) in sartor has the rules.

### What keeps nodes running

Lower requests only save money when nodes go away. Often a single pod or setting keeps a node running. To see which ones, let the agent send what decides whether a node can be emptied:

```yaml
agent:
  collectNodes:
    enabled: true
```

Set it in the release that runs the agent of that cluster, so in each cluster separately. The report is in the API under `/api/v2/consolidation`, for MCP clients in the tool `get_consolidation_blockers`, and explained in [Nodes that can't be removed](https://github.com/sartorproj/sartor/blob/main/docs/consolidation.md). It needs images of the server and the agent from commit `8c71bf4` on. Those from `6b8134e` on only collect the data.

**It only reads, and changes nothing:** no pod, node, disruption budget or autoscaler. It is off by default because of what the agent can read then. Every 10 minutes, it reads this in the whole cluster:

| Read | Sent to the server |
|------|--------------------|
| Pods that haven't finished | Name, owner, node, requests, priority, times, and what decides where they can run: node selectors, affinity, tolerations, spread constraints, host ports and the kinds of their volumes |
| Nodes | Name, allocatable resources, taints, state, and the labels that name the zone, the machine type and the node group, or that a pod selects by |
| PodDisruptionBudgets | Name, how many pods they need and have, and which pods they apply to |
| PersistentVolumeClaims, PersistentVolumes, CSINodes | Which volumes pods use, where those can be attached, and how many a node can have |
| NodePools of Karpenter | Name and disruption settings |
| The status of the Cluster Autoscaler, one ConfigMap | Names and sizes of its node groups |

From the Deployments of the two autoscalers, which the agent can read anyway, it also sends their version, and the flags that decide which nodes the Cluster Autoscaler removes.

**What never leaves the cluster:**

- Environment variables, commands, arguments and images of your pods.
- The names of the Secrets and ConfigMaps that pods use. The agent can't read their contents, except for that one ConfigMap.
- Labels of pods, and where volumes are stored.
- Annotations, except those that tell Karpenter or the Cluster Autoscaler whether they may remove a pod or node.

**The permission is wider than what is sent,** because Kubernetes can't limit it to some fields: whoever has the token of the agent's service account can list whole pods, with their environment variables.

- **If the Cluster Autoscaler has another namespace or `--status-config-map-name`**, set them, so that the agent may read that ConfigMap. The namespace has to exist:

```yaml
agent:
  collectNodes:
    enabled: true
    clusterAutoscalerStatus:
      namespace: cluster-autoscaler
      name: my-status
```

- **Without some of the permissions**, the agent sends the rest, and the server lists what is missing in `missingCollectors` of the cluster in the API. Without pods or nodes, it sends nothing. New permissions count within 10 minutes, without a restart.
- **When you turn it off**, the permissions are removed and the server deletes what the agent sent.

[docs/agent.md](https://github.com/sartorproj/sartor/blob/main/docs/agent.md#nodes-and-pods) in sartor has the details.

### What changed, and logs for alerts

When an alert comes in, Sartor looks for what happened around its start. By default it only knows its own changes. The agent can collect more, in each cluster separately. Everything is off by default, and the agent can only read with it.

```yaml
agent:
  record:
    changes: true
    config: true              # Only if the agent may read all ConfigMaps
  logs:
    enabled: true
    namespaces: [shop, web]
  collectKargo:
    enabled: true             # Only in the cluster that Kargo runs in
```

| Setting | What the server gets | What the agent may do then |
|---|---|---|
| `agent.record.changes` | Rollouts, scaling, changes of nodes and events, whoever caused them | `list` ReplicaSets, and `list` and `watch` ControllerRevisions, events and nodes, in the whole cluster |
| `agent.record.config` | Which keys of a ConfigMap changed, and never the values | `list` and `watch` **all ConfigMaps in the cluster, with their content** |
| `agent.logs.enabled` | The last lines of containers around the start of an alert | `get` logs of pods, only in `agent.logs.namespaces` |
| `agent.collectKargo.enabled` | Stages and promotions of [Kargo](https://docs.kargo.io) | `list` and `watch` them in the whole cluster |

- **Memory:** with `agent.record.changes`, the memory limit of the agent is 512Mi in place of 256Mi, unless you changed `agent.resources`. The database gets about 160 MB for a cluster with many changes.
- **Logs can have secrets and personal data in them.** The agent removes what looks like it before anything leaves the cluster, but nothing finds everything. Name only namespaces whose programs don't log such data. They have to exist.
- **Which pod?** The alert has to name it in the label `pod`. For alerts that only name a workload, also turn on [`agent.collectNodes`](#what-keeps-nodes-running), so that the server knows its pods.
- **`namespaces: ["*"]` means every namespace**, also `kube-system` and those you create later. The agent can then read the logs of every pod in the cluster. Without `namespaces`, Helm refuses `agent.logs.enabled`, so that this never happens by accident.
- **If you install Kargo later**, the agent finds it within about 5 minutes.
- **With `rbac.create=false`**, grant the permissions above yourself.
- **When you turn one off**, its permissions are removed.

[docs/agent.md](https://github.com/sartorproj/sartor/blob/main/docs/agent.md) in sartor has the details.

### Scaling on a forecast

An autoscaler adds pods when the load is already there. If the load rises at the same time every day or week, Sartor can forecast it, and KEDA starts the pods earlier. **The forecast only ever adds pods.** The other triggers of a ScaledObject work as before.

```yaml
agent:
  forecast:
    enabled: true
    measurePodStarts: true
    kedaNamespace: keda   # where KEDA runs
```

Set it in the release that runs the agent of that cluster. It scales nothing by itself: a Tailoring or a [policy](https://github.com/sartorproj/sartor/blob/main/docs/configuration.md#forecasting-the-load) selects the workloads.

1. **Look first.** With `forecast: show`, Sartor only shows what the forecast would have done last week. That needs no KEDA access, so `enabled` can stay `false`.
2. **Then let KEDA use it.** With `forecast: write`, a [pull request](#pull-requests) adds the trigger `sartor-forecast` to the ScaledObject, once the forecast is good enough. Where a policy requires [approvals](#approvals), Sartor doesn't write or remove it (`NeedsApproval`).

| Value | What you get | What it adds |
|---|---|---|
| `enabled` | KEDA can ask the agent how many pods a workload needs soon | The Service and the NetworkPolicy `sartor-forecast`, and the Role `sartor-agent-forecasts` |
| `measurePodStarts` | Forecasts know how long new pods of each workload really take to be ready, and start them that much earlier. **Without it, Sartor assumes 15 minutes for every workload**: too early for most, which costs pod hours, and too late for slow ones. It also assumes that for a workload with fewer than 5 measured starts in 30 days. Only pods that a ScaledObject adds to running ones count, not those of a rollout | `list` and `watch` on pods in the whole cluster |

**Use KEDA 2.17 or newer.** The version decides what happens while the agent doesn't answer, for example after its node failed:

| ScaledObject | KEDA 2.17 or newer | Older KEDA |
|---|---|---|
| Only cpu and memory triggers | Sartor also adds a `fallback`. After a few failed reads, the live load alone scales, in both directions | Sartor adds no `fallback`. Pods are added for the live load, but **none are removed** until the agent answers again |
| Has a `fallback` of your own | Sartor adds the trigger | Sartor doesn't add the trigger, and shows `KedaTooOld` |
| Has other triggers, or is in Helm values | Sartor adds no `fallback`: pods are added, but none are removed | The same |

Before 2.17, KEDA scales to the `fallback` after a single failed read, however high the load is. If Sartor can't tell the version, it treats it as old. After an update of KEDA, Sartor adds the `fallback` with a pull request. Before you go back to a KEDA older than 2.17 where a policy requires [approvals](#approvals), take the `fallback` that Sartor added out by hand, because Sartor doesn't. The oldest version that Sartor is tested with is 2.14.

**Update in this order:** KEDA, the server, the agents, and only then set `forecast: write`, for a few workloads first.

**Workloads that scale to zero** get no trigger. If you set `minReplicaCount: 0` or `idleReplicaCount` while the trigger is there, the workload no longer scales to zero, because the agent always answers at least 1 pod. Take the trigger out first.

`enabled` needs KEDA in the same cluster, and images of the server and the agent that know `--forecast-bind-address`. For `forecast: show` and `measurePodStarts`, the images from commit `3183539` on are enough.

**If Sartor shows `notRead` for the trigger**, KEDA hasn't asked for the forecast. Check in this order:

1. **Is `kedaNamespace` right?** With a wrong one, the NetworkPolicy keeps KEDA out. This shows where KEDA runs:

   ```bash
   kubectl get pods -A -l app=keda-operator
   ```

   If it shows nothing, your KEDA has other labels. If KEDA uses the network of its node (`hostNetwork`), many network plugins can't recognise it. In both cases, add a NetworkPolicy of your own that also lets KEDA reach port 8082 of the agent.
2. Does another NetworkPolicy keep KEDA from connecting to the namespace of Sartor?
3. Does the `url` of the trigger in the ScaledObject have the right address?

**Who can read the forecasts.** The agent answers without a login. An answer has only a number of pods, the reason for it and how long it counts. The NetworkPolicy lets only the pods of KEDA in `kedaNamespace` reach port 8082. What the agent connects to stays as it was.

**All other ports of the agent are closed, except 8081 for the health checks,** which everyone can reach. By default the agent has no others. If you open one in `agent.extraArgs`, for example with `--metrics-bind-address`, add a NetworkPolicy of your own that lets your Prometheus reach it.

> **Without support for NetworkPolicies in the cluster, there is no such protection:** every pod in the cluster can then read the forecasts. Kubernetes accepts the policy anyway, without a warning. Whether it works depends on the network plugin: Calico and Cilium enforce policies, Flannel alone doesn't.

**The address is in Git.** Pull requests write `http://sartor-forecast.<namespace>.svc:8082` into ScaledObjects, so the Service has the same name in every release.

- A namespace can have only one agent. The chart refuses a second one. Argo CD can't look into the cluster while it renders, and shows a `SharedResourceWarning` instead.
- Before you move the agent to another namespace, [turn it off](#turning-forecasts-off).
- If KEDA has to use another address, set `agent.forecast.address`.
- If several clusters share the file of a ScaledObject, their agents need the same address, so install them in the same namespace. Otherwise Sartor doesn't add the trigger, and shows `SharedFile`.

#### Turning forecasts off

**First take the trigger out of every ScaledObject, then set `enabled: false`.** The same goes for an uninstall and for going [back to the controller](#back-to-the-controller).

1. Set `forecast` to `show` or `off` in the policies and Tailorings. From then on, the agent answers 1 pod, so the forecast adds none.
2. Merge the pull requests that take the triggers out. Where a policy requires [approvals](#approvals), Sartor opens none, so take them out by hand. If you changed the `fallback` that Sartor added, it stays, and the pull request says so. With only cpu and memory triggers left, take it out in the same change, also when you do all of it by hand. Otherwise KEDA 2.17 and newer refuse the ScaledObject with `at least one trigger (that is not cpu or memory) has to have the AverageValue type`.
3. Check that this shows nothing:

   ```bash
   kubectl get scaledobjects -A -o custom-columns='NAMESPACE:.metadata.namespace,NAME:.metadata.name,TRIGGERS:.spec.triggers[*].name' | grep sartor-forecast
   ```

4. Set `agent.forecast.enabled=false`.

**In the wrong order,** KEDA asks an address that no longer exists:

- **With a `fallback`:** after a few failed reads, scaling works on the live load again, in both directions. Sartor only adds one with KEDA 2.17 or newer, for cpu and memory triggers, and not in Helm values.
- **Without a `fallback`:** pods are still added for the live load, but **none are removed** until the trigger is gone.

To repair it, turn `enabled` on again, or take the trigger out by hand, as in step 2.

### From the controller to the server

The server takes over what the controller knows from the status of each Tailoring: the last recommendation, the daily history, open pull requests, `sartor-ignore` and cooldowns. **Open pull requests don't have to be merged or closed before.** The CRDs, the Tailorings and the Atelier stay.

1. **Before.** Check that the controller of this release has `controller.leaderElection.enabled=true`, the default, and that [no other controller](#never-a-controller-and-an-agent-in-the-same-cluster) runs. If the UI is on, set `ui.image.tag` to a newer image in step 2, and remove a key from `server.apiKeySecretName` from `ui.apiKey`, so that the UI gets [its own](#the-key-of-the-ui).

2. **Change the mode, still without pull requests:**

   ```yaml
   mode: all-in-one
   cluster:
     name: production              # can't be changed later without losing the history
   controller:
     gitWriteback: {enabled: false}
     oomPatching: {enabled: false}
   server:
     image: {tag: "6d8e6e5"}
   agent:
     image: {tag: "6d8e6e5"}
     oomPatching: {enabled: false}  # true if controller.oomPatching.enabled was true
   postgresql:
     backup: {enabled: true}
   ```

   ```bash
   helm upgrade sartor oci://ghcr.io/sartorproj/charts/sartor --version 0.3.15 -n sartor-system -f values.yaml --wait
   ```

   Pass your values with `-f`, or use `--reset-then-reuse-values`. Between this step and step 5, Sartor opens and updates no pull requests.

   If the upgrade fails, go back with `helm rollback`. An upgrade with the values from before works too, but Helm 3 then leaves behind what the failed one added: the agent, the database and, in the server, its settings, so that the API answers `API key required` without a key. Remove them, and run the same upgrade once more. The volume of the database stays:

   ```bash
   kubectl delete -n sartor-system --ignore-not-found deploy/sartor-agent deploy/sartor-server statefulset/sartor-postgresql
   ```

3. **Wait until the server has taken over**, about three minutes after the controller is gone. Every Tailoring that the controller had analysed then has the condition `HistoryImported`:

   ```bash
   kubectl exec -n sartor-system deploy/sartor-server -- /server clusters list   # connected, without a problem
   kubectl get tailorings -A -o custom-columns='NAMESPACE:.metadata.namespace,NAME:.metadata.name,IMPORTED:.status.conditions[?(@.type=="HistoryImported")].status'
   ```

   `status.lastAnalysis` is gone then. The current result is in `status.summary`. The next analysis is when that of the controller would have been.

4. **Look at the recommendations**, in the UI or the API. The API doesn't answer without a key any more, so give your clients an [API key](#api-keys). The UI creates its own.

5. **Turn pull requests on** with `server.gitWriteback.enabled=true`, if the controller opened them before. Before the first one for a Tailoring, the server compares what it knows with Git. In this cluster, the branches keep the names that the controller gave them.

**Further clusters** that have a controller: [connect](#another-cluster) them with `mode: agent` in the release that has the controller now, and otherwise in the same way. With `server.gitWriteback.enabled=true`, the server opens pull requests for a new cluster as soon as it has taken over. To look first, create a policy with `"mode": "recommend"` for that cluster and delete it later.

### Back to the controller

1. **Stop the writes of the server:** upgrade with `server.gitWriteback.enabled=false`, and wait until the new pod is ready. Otherwise, the server and the controller could both write for a moment.
2. **Look at the open pull requests:**
   - The controller finds those on branches such as `sartor/<namespace>/<name>`. It doesn't know those whose branch names the cluster, which the server uses in clusters that never had a controller. Merge or close them, or the controller opens others next to them.
   - What you closed with `sartor-ignore` while the server was in charge isn't ignored any more. Set `spec.paused: true` in these Tailorings.
   - Workloads that only have a policy or an override are not analysed any more. The controller needs a Tailoring.
3. **Set `mode: controller`**, and `controller.gitWriteback.enabled` and `controller.oomPatching.enabled` as they were before. With [sign-in](#sign-in), also set `server.auth.enabled=false`: nobody can sign in without a database, so the chart refuses it. **Limit who can reach the UI and the server first.** Your other settings can stay. In a cluster with `mode: agent`, remove the release with the agent if the controller has its own.

The controller goes on with the history and the pull requests in the status, and analyses everything within about 10 minutes. What the server did in between is only in its database, which [stays](#uninstall). You can change to the server again at any time in the same way; it then adds what the controller did.

### Never a controller and an agent in the same cluster

Two analyses of the same Tailorings would contradict each other. Within a release this can't happen: the chart never installs the controller together with an agent or with the analysis of the server.

**A controller of another release** is found by the agent, by the controller's Lease. The server then doesn't analyse that cluster, and `clusters list` shows a problem with a controller. The analysis starts within about three minutes after the controller is gone.

**A controller without `--leader-elect` can't be found** (`controller.leaderElection.enabled=false`), and both would analyse the cluster. Look for one before you connect a cluster:

```bash
kubectl get deploy -A -l app.kubernetes.io/name=sartor-controller
```

What to do with that controller:

- **Change that release** to `mode=all-in-one` or `mode=agent` instead of installing a second one, [step by step](#from-the-controller-to-the-server). The CRDs and Tailorings stay.
- **Or uninstall it** first. With the default `crds.keep=true`, the CRDs and Tailorings stay. An Atelier of that release is deleted with it, so set `atelier` in the release with the server.
- **Or keep it.** The server then shows that cluster without analysing it.

### Where the metrics come from

The usage of each cluster comes from one of two places:

| Source | Reads |
|--------|-------|
| `agent` | A Prometheus-compatible API (`agent.prometheus`) or a ClickHouse (`agent.clickhouse`) that the agent reaches. The credentials in `credentialsSecret` stay in that cluster |
| `central` | The metrics backend of the Atelier |
| `auto` (default) | `agent` if the agent has metrics: `metrics.url` with `mode=agent`, `agent.prometheus.url` or `agent.clickhouse.config`. Else `central` |

```bash
server="kubectl exec -n sartor-system deploy/sartor-server -- /server"
$server clusters list                                             # METRICS shows which one is used
$server clusters metrics staging --source central --label stage   # change one or both
```

- With `central` and more than one cluster, the Atelier needs `prometheus.clusterLabel` or `metricsSource.clickhouse.clusterAttribute`. The value of that label is the name of the cluster, or what `--label` says.
- There is no fallback to the other source, because results from two of them can't be compared.

**ClickHouse through the agent.** `config` has the fields of `metricsSource.clickhouse` in an [Atelier](#clickhouse-and-prices), except `secretRef`. If several clusters write to the same tables, set `clusterAttribute`, and `cluster` to the value for this one:

```yaml
agent:
  clickhouse:
    config:
      url: http://clickhouse.monitoring:8123
      preset: otel
      clusterAttribute: k8s.cluster.name
      cluster: staging
    credentialsSecret: clickhouse-auth   # username and password of a read-only user
```

The server sends only the name of a query and its parameters, and the agent runs its own SQL. With `clusterAttribute`, the server gets no data of other clusters through this agent. **If you replace queries with `queries`, that's up to you:** they have to filter by the parameters `cluster` and `clusters` themselves. Use the same version of Sartor for both. Set only one of `agent.prometheus.url` and `agent.clickhouse.config`.

### The certificate authority

It signs the certificates of the server and the agents. A Job creates it before the first install, in the Secret `<fullname>-agent-ca`, and never replaces it. **Back this Secret up:** with another authority, every agent has to register again. For your own, create a Secret of the type `kubernetes.io/tls` and set `server.agents.caSecret`.

### The bundled PostgreSQL

It is one pod with the official image, pinned by digest, and a volume of 8 GiB (`postgresql.storage`). It meets the Pod Security Standard `restricted`. Only the server and the Jobs of the chart can connect to it, if your network plugin supports network policies. The connection isn't encrypted; use an [external database](#external-database) if you need that.

- **It isn't highly available**, and has no backup unless you [turn it on](#backup-and-restore). While it is down, the API answers with errors and agents can't connect.
- **Password.** The chart generates one and keeps it across upgrades, in the Secret `<fullname>-postgresql`. For your own, create a Secret with the key `password` and set `postgresql.auth.existingSecret`.
- **With Argo CD**, [a Job](#argo-cd) creates that Secret instead. Tools that don't run Helm hooks [need your own](#without-helm-hooks).
- **The size** can be raised if the StorageClass allows it. The major version of PostgreSQL stays 18, because another one can't read the files.

### Backup and restore

```yaml
postgresql:
  backup:
    enabled: true
    schedule: "17 2 * * *"   # daily, in the time zone of the cluster
    keep: 7
```

A CronJob then saves the bundled database with `pg_dump` to a volume of its own, `<fullname>-postgresql-backup`, and deletes the oldest backups. It makes the first one right after the upgrade. The volume stays when you turn backups off or uninstall. See whether they work:

```bash
kubectl get jobs -n sartor-system -l app.kubernetes.io/name=sartor-postgresql-backup
kubectl logs -n sartor-system -l app.kubernetes.io/name=sartor-postgresql-backup   # has the names of the backups
```

**This doesn't protect you if the whole cluster or its storage is lost.** For that, keep a copy elsewhere:

- **The database:** set `postgresql.backup.storage.existingClaim` to a PersistentVolumeClaim on storage outside the cluster that the user 999 can write to. Or save it yourself:

  ```bash
  kubectl exec -n sartor-system sartor-postgresql-0 -- pg_dump -U sartor --no-owner sartor > sartor.sql
  ```
- **These Secrets, once, and not in the same place as the database:** `<fullname>-encryption-key` and `<fullname>-agent-ca`, and the one in `server.auth.existingSecret` with sign-in. They aren't in any backup. Without the first, stored webhooks can't be read, and without the second, every agent has to register again. If you set `server.webhooks.encryptionKey.existingSecret` or `server.agents.caSecret`, save those instead.

  ```bash
  kubectl get secret -n sartor-system sartor-encryption-key sartor-agent-ca -o yaml > sartor-secrets.yaml
  ```

**Restore.** This replaces everything in the database. If it fails, the database stays as it was.

1. Stop the server, and wait until it is gone. The restore refuses to start before that:

   ```bash
   kubectl scale -n sartor-system deploy/sartor-server --replicas=0
   kubectl wait -n sartor-system --for=delete pod -l app.kubernetes.io/name=sartor-server --timeout=2m
   ```
2. Put a backup from the volume into the database. A wrong name fails and lists the backups:

   ```bash
   kubectl create job sartor-restore -n sartor-system --from=cronjob/sartor-postgresql-backup --dry-run=client -o yaml |
     kubectl set env --local -f - RESTORE=sartor-20261231T021700Z.dump -o yaml | kubectl create -f -
   until [ -n "$(kubectl get -n sartor-system job/sartor-restore -o jsonpath='{.status.succeeded}{.status.failed}')" ]; do sleep 2; done
   kubectl logs -n sartor-system job/sartor-restore   # says "Restored", or why it failed
   kubectl delete -n sartor-system job/sartor-restore
   ```

   Or the file from above:

   ```bash
   { echo 'BEGIN; DROP SCHEMA public CASCADE; CREATE SCHEMA public;'; cat sartor.sql && echo 'COMMIT;'; } |
     kubectl exec -i -n sartor-system sartor-postgresql-0 -- psql -U sartor -q -v ON_ERROR_STOP=1 sartor
   ```
3. Start the server again, with your number of replicas:

   ```bash
   kubectl scale -n sartor-system deploy/sartor-server --replicas=1
   kubectl rollout status -n sartor-system deploy/sartor-server
   ```
4. **With [sign-in](#sign-in), always end all sessions and personal tokens,** because the backup can have some that were ended since. Don't rely on the server for that: it only notices a restore if Sartor wrote to Git after the backup.

   ```bash
   kubectl exec -n sartor-system deploy/sartor-server -- /server sessions end-all --restored
   ```

   With [SCIM](#people-and-groups-over-scim), this also removes everybody from the groups that the identity provider sent, so more is needed.

**After a lost cluster:**

1. Create the namespace and the Secrets from your copy: the two above, and with [sign-in](#sign-in) also the one in `server.auth.existingSecret`.
2. Install the chart with the same release name, namespace and values, but with `server.gitWriteback.enabled=false`. Without the old Secret of the agent, Sartor can't notice that the database is older than its last pull requests.
3. Restore as above. The new agent isn't known in that database, so give it a new token, with your `cluster.name` instead of `production`:

   ```bash
   server="kubectl exec -n sartor-system deploy/sartor-server -- /server"
   $server clusters token production --replace > token
   $server agent-ca hash --dir /etc/sartor/agent-ca > ca-hash
   kubectl create secret generic sartor-agent-token -n sartor-system --from-file=token --from-file=ca-hash \
     --dry-run=client -o yaml | kubectl apply -f -
   ```

   `clusters list` shows it as `connected` within two minutes.
4. If the UI is on without [sign-in](#sign-in), give it a [new key](#the-key-of-the-ui) at once with `kubectl create job ui-key-now -n sartor-system --from=cronjob/sartor-ui-key`, or wait up to an hour.
5. Merge or close the pull requests of Sartor that were opened after the backup, and then turn `server.gitWriteback.enabled` on again.

**What happens after a restore in the same cluster:**

- The clusters with an agent show the problem `databaseRestored`. Sartor compares every Tailoring with Git before it writes anything for it, so pull requests from after the backup are found and none is opened twice. The problem goes away by itself. That needs the Secret `<fullname>-agent-identity` of the agent, so keep it.
- **Check the API keys and clusters:** what was revoked after the backup is valid again. Keys that were created after it are gone. That can include the one of the UI, which is [replaced within an hour](#the-key-of-the-ui). An agent that registered after it needs a new token.
- Policies and overrides are those of the backup.

### A lost or changed password

PostgreSQL stores the password when it creates the database. A change of the Secret alone locks the server out: new server pods don't get ready, and their log says `password authentication failed`. The old pods keep running. Set the password of the Secret in the database too, with each `'` in it doubled. This doesn't ask for the old one:

```bash
kubectl exec -i -n sartor-system sartor-postgresql-0 -- psql -U postgres <<'SQL'
ALTER ROLE sartor PASSWORD 'NEW_PASSWORD';
SQL
kubectl rollout restart -n sartor-system deploy/sartor-server
```

If the Secret of the chart is gone, the chart refuses to make a new password for the old volume. Create a Secret under another name with the old or a new password, set `postgresql.auth.existingSecret` to it, upgrade, and for a new password run the commands above.

`helm rollback` also puts back the generated Secret as it was in that revision. If you changed the password since then, set it again. With `postgresql.auth.existingSecret` this can't happen.

### The encryption key of webhooks

The server encrypts the URLs and secrets of webhooks in the database with `SARTOR_ENCRYPTION_KEY`. The chart generates this key once, in the Secret `<fullname>-encryption-key`, and never changes it.

- **Back the key up. A backup of the database is not enough**, because stored webhooks can't be read without it. Keep it in another place than the database backups, or who gets one can read them:

  ```bash
  kubectl get secret -n sartor-system sartor-encryption-key -o jsonpath='{.data.key}' | base64 -d
  ```
- **For your own**, create a Secret once:

  ```bash
  kubectl create secret generic sartor-webhook-key -n sartor-system --from-literal=key="$(openssl rand -base64 32)"
  ```

  ```yaml
  server:
    webhooks:
      encryptionKey: {existingSecret: sartor-webhook-key}
  ```
- **With Argo CD**, [a Job](#argo-cd) creates the Secret of the chart instead. Tools that don't run Helm hooks [need your own](#without-helm-hooks).
- **A lost key.** The chart and the Job refuse to make a new one when they find the database volume, the certificate authority or a server from before. They can't notice this after an uninstall with both an external database and your own `server.agents.caSecret`. Create a Secret as above with the old key. If you have no copy, use a new key, and send the URL and the secret of each webhook to the API again.

`server.webhooks.allowedNetworks` lets webhooks and [integrations](#integrations) that Sartor calls reach private networks, and `deniedNetworks` refuses more. Both need an image with webhooks; with an older one, the [Job before the upgrade](#images) fails.

### External database

PostgreSQL 15 or later, with a database that belongs to Sartor's user. That user needs no other rights:

```sql
CREATE ROLE sartor LOGIN PASSWORD 'PASSWORD';
CREATE DATABASE sartor OWNER sartor;
```

```bash
kubectl create secret generic sartor-database -n sartor-system \
  --from-literal=url='postgres://sartor:PASSWORD@postgres.example.com:5432/sartor?sslmode=verify-full'
```

```yaml
postgresql:
  enabled: false
externalDatabase:
  existingSecret: sartor-database
  caSecret: ""   # a Secret with ca.crt, for a private certificate authority
```

- Encode special characters of the password in the URL, for example `@` as `%40`.
- With PgBouncer, use the session mode or connect to PostgreSQL directly. The transaction mode doesn't work, because the server takes a lock while it prepares the tables.
- After you change the Secret, restart the server.
- Moving from the bundled database to an external one doesn't copy the data. Save it with `pg_dump` and load the file with `psql`, as in [Backup and restore](#backup-and-restore).

### API keys

**Every request to the API needs a key in these modes**, except with [sign-in](#sign-in). The UI [creates its own](#the-key-of-the-ui). For everyone else, create one, which is shown only once:

```bash
kubectl exec -n sartor-system deploy/sartor-server -- /server keys create --name NAME --role viewer
```

`/server keys list` and `/server keys revoke` manage them.

**Keys in the Secret `server.apiKeySecretName` are different: every one of them has the role `admin`.** It can do everything and never expires, and there is no narrower role for a Secret key. Only the header `X-Sartor-Max-Role` (what `ui.maxRole` sets) can limit it, and only with a UI image that sends it. **So don't give the UI such a key.** With an older UI image, everyone who can open the UI would be an admin.

Without a database (`mode=controller`), keys from `server.apiKeySecretName` are the only kind there is, and they are all `admin` there too.

#### The key of the UI

With `ui.enabled=true` and no key of your own, a Job creates a key with the role `viewer` in the Secret `<fullname>-ui-api-key`. It is valid for 90 days. A CronJob looks at it every hour, and creates a new one 30 days before it expires. The UI then restarts by itself within about two minutes, and the old key is revoked within a few hours. This needs a [newer server image](#images).

**If the UI shows errors because its key is lost or not valid any more**, for example after you deleted the Secret or restored a backup, the CronJob replaces the key within an hour. `helm upgrade` does it at once, and so does this:

```bash
kubectl create job ui-key-now -n sartor-system --from=cronjob/sartor-ui-key
kubectl wait job/ui-key-now -n sartor-system --for=condition=Complete --timeout=5m && kubectl delete job/ui-key-now -n sartor-system
```

`helm upgrade --force` of Helm 3 empties the Secret too, and then creates a new key. After a lost or emptied Secret, the key before it stays valid until it expires; [`/server keys revoke`](#api-keys) ends it earlier.

**If you created `sartor-ui-api-key` yourself**, as the README of chart 0.3.9 said, keep `ui.apiKey.existingSecret`. To let the chart create the key instead, delete that Secret and then upgrade without the value. As long as the Secret exists, Helm refuses that. Afterwards, find the old key with `/server keys list` and revoke it.

**To turn it off**, set `ui.apiKey.generate=false`, together with a key of your own or with `ui.enabled=false`:

- **The chart revokes every key it created**, in a Job after the upgrade or a new install on the same database, and removes the Secret and everything that renews it. Keys that you created yourself stay, also with the name `ui`. With Argo CD, the Secret is only removed if the application prunes.
- If that Job fails, the upgrade or install does too. The keys may still be valid then: upgrade again, or use `/server keys setup --revoke`.
- Only `ui.enabled=false`, only a key of your own, or an uninstall removes the Secret, but the key stays valid until it expires. The same command revokes it.

**For your own key**, for example for the role `operator`, which `ui.maxRole` then has to allow:

```bash
kubectl create secret generic my-ui-key -n sartor-system \
  --from-literal=api-key="$(kubectl exec -n sartor-system deploy/sartor-server -- /server keys create --name my-ui --role viewer)"
```

```yaml
ui:
  enabled: true
  image: {tag: "6d8e6e5"}
  apiKey: {existingSecret: my-ui-key, generate: false}
  maxRole: viewer   # viewer, operator or admin; everyone who can open the UI gets this role
```

- It expires after 90 days (`--expires-in`), and nothing renews it. Restart the UI after you change the Secret.
- The key in the Secret must not end in a line break. `--from-literal`, as above, creates it correctly.
- `ui.maxRole` can only take rights away from the key, never add them.
- `generate: false` revokes the key that the chart created before. It needs the newer server image too; without one, leave it out.
- If the UI has a key from `server.apiKeySecretName`, remove it from `ui.apiKey` and from that Secret. It can't be narrowed.

### Sign-in

People can sign in to the UI with an identity provider that supports OpenID Connect (OIDC), such as Keycloak, Microsoft Entra ID or Okta, or [SAML](#saml). Then everybody has their own rights, and the UI sends no API key. It is off by default and works with `mode=all-in-one` and `server`. It needs images of the server and the UI [that have it](https://github.com/sartorproj/sartor/blob/main/docs/sign-in.md), and the chart tries both before it changes anything.

1. Give the UI a host name of its own with HTTPS, for example with `ui.ingress`. The UI passes `/api` on to the server, so it needs no other one.
2. Register Sartor at the identity provider as a confidential web application with the authorization code flow:
   - Redirect URI: `https://sartor.example.com/api/v2/auth/callback/main`, where `main` is the `id` below
   - Redirect URI after signing out: `https://sartor.example.com/sign-in`
   - The ID token needs a claim with the groups of the person.
3. Create a Secret with the client secret and a random key for cookies, and keep a copy:

   ```bash
   kubectl create secret generic sartor-auth -n sartor-system \
     --from-literal=main-client-secret=CLIENT_SECRET \
     --from-literal=cookie-key="$(openssl rand -hex 32)"
   ```
4. Turn it on:

   ```yaml
   server:
     auth:
       enabled: true
       publicURL: https://sartor.example.com
       existingSecret: sartor-auth
       adminGroup: {provider: main, id: platform-admins}
       providers:
         - id: main
           name: Example SSO                # the text of the button
           issuer: https://idp.example.com  # exactly as the provider writes it, often without a slash at the end
           clientID: sartor
   ui:
     enabled: true
     ingress:
       enabled: true
       hosts:
         - {host: sartor.example.com, paths: [{path: /, pathType: Prefix}]}
       tls:
         - {secretName: sartor-tls, hosts: [sartor.example.com]}
   ```
5. **Sign in at once as a member of `adminGroup`.** Everybody else has no rights until an [access rule](https://github.com/sartorproj/sartor/blob/main/docs/sign-in.md#rights) gives them some.

**What is checked before anything changes:** the settings, the Secret and whether each identity provider answers with this `issuer`. A mistake stops the upgrade, and Sartor goes on as before. The reason is in the error, or in the log of the Job:

```bash
kubectl logs -n sartor-system job/sartor-prepare -c check-sign-in
kubectl logs -n sartor-system job/sartor-prepare-ui   # the image of the UI, and server.auth.caSecret
```

- A provider that doesn't answer doesn't stop the upgrade, so that you can upgrade while it is down. If network policies limit the namespace, the pods of the server and of this Job need access to the provider.
- **A wrong client ID, client secret or redirect URI can't be noticed**, only when somebody signs in. See [When nobody can sign in as admin](#when-nobody-can-sign-in-as-admin).
- If the certificate of the provider is from a private authority, put that in a Secret with the key `ca.crt` and set `server.auth.caSecret`.

**What changes when you turn it on:**

- Every request needs a session, a personal token or an API key. The keys of others keep working, also those in `server.apiKeySecretName`, which are all `admin`. Look at both and remove what nobody needs.
- The UI stops sending its key. `ui.apiKey` and `ui.maxRole` have no effect any more, and the chart refuses a key of your own there. The key that the chart created is revoked as soon as every server lets people sign in. Its Secret stays, with the revoked key. The CronJob `<fullname>-ui-key` stays too, but only revokes, and can't read or change Secrets any more. A key of your own in the UI stays valid, so revoke it with `keys revoke`.
- The new pods of the UI wait until all pods of the server let people sign in. If the new server doesn't start, [the old UI and its key stay in use](#when-turning-it-on-or-off-fails). But the UI can't be used **for about half a minute** while both are replaced, or longer with several replicas: a server with sign-in refuses a key that the UI adds, and one without it needs that key.
- Audit events are also written to the log of the server (`--audit-log-stdout`), where admins of Sartor can't delete them if you collect it.

**Later changes:** the server uses a changed Secret within about two minutes and without a restart. If the new content is wrong, it logs that and keeps the old one, but the next start fails. With changed values, the server restarts, and sessions stay. A new `cookie-key` only interrupts who is just signing in. Don't change the `id` or the `issuer` of a provider: everybody would be somebody new.

If a proxy is in front of the UI, set its number for the addresses in audit events: `server.extraArgs: ["--trusted-proxies=2"]`, which is the nginx of the UI and one Ingress controller.

#### People and groups over SCIM

An identity provider can also send its people and groups to Sartor. Then somebody who is disabled there loses access at once, instead of at their next sign-in. **When you turn this on, only who and what it sends counts:** nobody else can sign in with this provider, their sessions stop, and access rules for a `group` of it have no effect any more. Sartor only knows the groups after the provider has sent them, so you can't add the new rules before. API keys keep working. So plan some time without access, and keep this order:

1. **At the identity provider,** prepare what it sends:
   - The `externalId` of a person has to be what `subjectClaim` has at the sign-in, by default `sub`.
   - The `externalId` of the admin group has to be the `id` in `server.auth.adminGroup`. Assign this group and its members to Sartor first. If the provider sends no `externalId` for groups, enter the `id` from `/api/v2/groups` there after step 5.
2. **Add a token and a recovery key to the Secret.** The recovery key is your way in until the groups are there:

   ```bash
   token=$(openssl rand -hex 32) key=$(openssl rand -hex 32)
   kubectl patch secret sartor-auth -n sartor-system -p "{\"stringData\":{\"main-scim-token\":\"$token\",\"recovery-key\":\"$key\"}}"
   echo "SCIM token: $token  Recovery key: $key"
   ```
3. **Turn it on** with `scim: {enabled: true}` at the provider in `server.auth.providers`, and upgrade.
4. **Enter at the identity provider** the address `https://sartor.example.com/scim/v2/main`, where `main` is the `id` of the provider, and the token. Let it send everything.
5. **Sign in with the recovery key.** Look at the warnings about the provider, or at `/api/v2/scim-providers`: `adminGroupProblem` says why the admin group doesn't count. Add an access rule for a `scimGroup` for each one for a `group`. `/api/v2/groups` has their ids.
6. **Sign in as a member of the admin group.** Only when that works, remove the recovery key, as [below](#when-nobody-can-sign-in-as-admin). Delete the old rules when you are sure that you keep SCIM.

To go back, remove `scim`. The old rules count again then, and those for a `scimGroup` don't.

- **The token is as powerful as an admin,** because it can put people in the admin group. To replace it, add a second one, name both in `scim: {enabled: true, tokenKeys: [main-scim-token, main-scim-token-2]}`, change it at the identity provider, and remove the first.
- **If the admin group is deleted and created again** at the identity provider, the new one isn't the admin group, also with the same `externalId`. Sign in with the recovery key and set `server.auth.adminGroup.id` to its `id` from `/api/v2/groups`, or add an access rule for it.
- **Everything below `/scim/` has to reach the server,** see [Proxies](#proxies-in-front-of-the-ui). Groups with many members need requests of up to 8 MB, which some Ingress controllers only allow with a setting, such as the annotation `nginx.ingress.kubernetes.io/proxy-body-size: 8m` for ingress-nginx.
- **After a restored backup,** the groups are empty, because somebody can be in one again that they have left since. So nobody has rights from them, also not from the admin group. Let the identity provider send **everything** again, not only what has changed. How to do that is in [the documentation of Sartor](https://github.com/sartorproj/sartor/blob/main/docs/sign-in.md#after-a-restore). Until then, the recovery key, API keys and access rules for a single person work.
- **Before you turn SCIM on again** after it was off, run `/server sessions end-all --restored --force`, and let the provider send everything. Sartor doesn't hear who leaves a group in between.

#### SAML

Use OIDC if the provider has both, because MCP clients can't sign in with SAML. Otherwise, the steps are the same as above, with these differences:

1. **At the identity provider,** enter these, where `main` is the `id` below:
   - Entity ID, which is also the address of Sartor's metadata: `https://sartor.example.com/api/v2/saml/main/metadata`
   - Address for answers (ACS), with HTTP-POST: `https://sartor.example.com/api/v2/saml/main/acs`
   - Sign the answers with SHA-256 or better, don't encrypt the assertions, and offer the sign-in with the HTTP-Redirect binding.
   - Send a persistent NameID, or an attribute that always stays the same for a person, for `subjectAttribute`. A transient NameID is refused.
   - Send an attribute with the groups of the person, but only those that Sartor needs. An answer with more than about 900 groups is refused.
2. **Save the metadata of the identity provider** as a file, and put it in the Secret in place of the client secret:

   ```bash
   kubectl create secret generic sartor-auth -n sartor-system \
     --from-file=main-saml-metadata.xml=metadata.xml \
     --from-literal=cookie-key="$(openssl rand -hex 32)"
   ```
3. **Set the provider:**

   ```yaml
   server:
     auth:
       providers:
         - id: main
           name: Example SSO
           type: saml
           issuer: https://idp.example.com/metadata   # the entityID in its metadata, exactly
           groupsClaim: groups                         # the name of the attribute with the groups
           saml: {subjectAttribute: ""}                # empty for the persistent NameID
   ```

- **Renew the metadata before the date in its `validUntil`, if it has one.** After it, nobody can sign in with this provider, but the server keeps running and can restart and be upgraded, and sessions, API keys and the recovery key work. Its log has a warning then.
- **Before the provider changes its certificate,** put metadata with both certificates in the Secret, and after it metadata with only the new one. The server uses it within about two minutes. That is also needed when only the certificate is new and its key stays the same.
- **When a certificate in the metadata expires within 30 days,** the log of the server has a warning. Get new metadata from the provider in time, because it can stop using the certificate on that day, as Keycloak does.
- **Metadata that is missing, broken or from another provider** stops the upgrade before anything changes. A server that restarts with it doesn't start.
- With [SCIM](#people-and-groups-over-scim), the `externalId` of a person has to be the persistent NameID, or the value of `subjectAttribute`.
- An image of the server without SAML stops the upgrade before anything changes. The log of the check then says `unknown field "saml"`.
- If a provider changes from OIDC to SAML, everybody is somebody new, because it sends another name for them. Access rules for a group still count if it has the same `id` in the attribute.
- Signing out only ends the session at Sartor.
- A proxy in front of the UI must not remove cookies or change their `SameSite`, and has to allow requests of up to 1 MiB to `/api/v2/saml/<id>/acs`. That is the default of nginx, of ingress-nginx and of the UI, so it only needs a setting if you have lowered the limit.
- When many people with many groups sign in at once, some see that signing in failed, with `error=busy` in the address. They can try again right away.
- The server never connects to the identity provider for SAML, so it needs no network access to it and no `caSecret`.

#### MCP clients

MCP clients that support OAuth can sign in at the identity provider themselves, instead of using a personal token:

```yaml
server:
  auth:
    mcp: {provider: main, scope: sartor}
```

1. Register the client at the identity provider.
2. Let it give out access tokens as a JWT, with this scope and the audience `https://sartor.example.com/mcp`. If its audience is something else, such as the ID of an app at Microsoft Entra ID, set `server.auth.mcp.audience`.
3. Enter `https://sartor.example.com/mcp` in the client. It finds the provider by itself.

- **The scope must be one that only tokens for Sartor have.** `openid`, `profile`, `email` and `offline_access` are refused, because tokens for every app can have them.
- A client can do what its owner can in the UI, except approving and creating personal tokens. Without SCIM, the owner must have signed in with a browser once, and again within `server.auth.personalTokens.maxAbsence`.
- If a token is refused, the log of the server says why with `server.extraArgs: ["--zap-log-level=debug"]`.

#### Proxies in front of the UI

`/scim/`, `/mcp` and `/.well-known/oauth-protected-resource`, with everything behind them, have to reach the server unchanged, with the `Authorization` header. The UI passes them on, so an Ingress that sends the whole host to the UI, as above, needs no more paths. A proxy in front of it must not ask for a sign-in of its own there, and must not add an API key anywhere.

#### When nobody can sign in as admin

Add a recovery key to the Secret. You need no access to Sartor for that, only to its namespace:

```bash
key=$(openssl rand -hex 32)
kubectl patch secret sartor-auth -n sartor-system -p "{\"stringData\":{\"recovery-key\":\"$key\"}}"
echo "$key"
```

Within about two minutes, the page for signing in has a field for it. It gives a session with the role `admin` for an hour. **Remove the key afterwards**, which also ends these sessions:

```bash
kubectl patch secret sartor-auth -n sartor-system --type=json -p '[{"op":"remove","path":"/data/recovery-key"}]'
```

An API key with the role `admin` works too, and `/server keys create` makes one at any time.

#### Turning it off

Set `server.auth.enabled=false`, or use `helm rollback`. The UI gets [a new key](#the-key-of-the-ui) and everybody who can open it has the role `viewer` again, so **limit who can reach it first**. It can't be used for up to about two minutes, until it has that key. Sessions and personal tokens don't work any more. Access rules and people stay in the database for the next time. Sessions that haven't expired work again then; `/server sessions end-all` ends them.

#### When turning it on or off fails

Until a new server is ready, the old one and the old UI go on as before: people can still sign in, or the UI still has its key. No new key is made while a server lets people sign in.

**But the old servers already use changed settings.** They read the providers, the `adminGroup` and the other settings of sign-in again while they run. So if an upgrade fails that changes them, the new ones count within about two minutes, and a new `adminGroup` already makes its members admins. If you don't want that, go back at once.

Do one of these:

- **Upgrade again**, with the values from before or with corrected ones.
- **Go back** with `helm rollback`. `helm upgrade --atomic` does that by itself.

If turning it off failed and you turn it on again, Helm can leave the Role, the RoleBinding and the ServiceAccount `<fullname>-ui-key` behind, and the other way round the ConfigMap `<fullname>-sign-in`. Nothing uses them, and the next change between on and off removes them. But if that change is a `helm rollback`, it can stop with an error such as `no ServiceAccount with the name "sartor-ui-key" found`, and everything stays as it was. Use `helm upgrade` then, or try the rollback again.

### Uninstall

**With [changes without Git](#changes-without-git), undo them before you uninstall,** and wait until that has finished. Afterwards nobody can: running pods keep the changed values until they are replaced, and new pods get those of their workload.

An uninstall and [going back to the controller](#back-to-the-controller) both keep the database volume, its generated password, the volume with the backups, the webhook encryption key (`<fullname>-encryption-key`), the certificate authority and the certificate of the agent, and a new install with the same release name and namespace uses them again. To delete them for good:

```bash
kubectl delete -n sartor-system --ignore-not-found pvc/sartor-postgresql pvc/sartor-postgresql-backup secret/sartor-postgresql secret/sartor-encryption-key secret/sartor-agent-ca secret/sartor-agent-identity
```

If you used [forecasts](#scaling-on-a-forecast), take their triggers out of all ScaledObjects [before the uninstall](#turning-forecasts-off). The stored forecasts stay too:

```bash
kubectl delete -n sartor-system --ignore-not-found configmap/sartor-agent-forecasts-{0..7}
```

### Permissions

- **Agent:** `get`, `list` and `watch` on namespaces, `list` and `watch` on workloads, autoscalers, resource quotas, limit ranges and [target kinds](#target-kinds), and on the HelmReleases and Kustomizations of Flux with `flux.enabled=true`. It reads Tailorings and FitProfiles, and writes only the status of Tailorings. With `agent.oomPatching.enabled=true`, it also reads pods and can `update` and `patch` Deployments, StatefulSets and DaemonSets in the whole cluster. With `agent.apply.enabled=true`, it can also change CPU and memory of pods in `agent.apply.namespaces`, with [these permissions](#changes-without-git), in the ClusterRoles `<fullname>-agent-apply` and `<fullname>-agent-apply-read`. With `agent.collectNodes.enabled=true`, it can also `list` pods, nodes, PodDisruptionBudgets, PersistentVolumeClaims, PersistentVolumes, CSINodes and Karpenter's NodePools in the whole cluster, and `get` the ConfigMap with the status of the Cluster Autoscaler, in the ClusterRole and the Role `<fullname>-agent-nodes`. `agent.record`, `agent.logs` and `agent.collectKargo` add [what is listed there](#what-changed-and-logs-for-alerts), in roles with the names `<fullname>-agent-recorder`, `-config`, `-logs` and `-kargo`. With `agent.forecast.enabled=true`, it can create ConfigMaps in its namespace, and read and change only `sartor-agent-forecasts-0` to `-7`. With `agent.forecast.measurePodStarts=true`, it can also `list` and `watch` pods in the whole cluster. It can `list` the Lease `fd3f361c.sartorproj.io` in all namespaces, to find a controller. Without that permission, the cluster shows the problem `controllerUnknown` and is analysed anyway. In its namespace, it can create Secrets, and read and change only the one with its certificate.
- **Server:** pull requests need no permission in the cluster. It reads the token of the Git provider from its own namespace, as the controller does.
- **Jobs:** the one before an install can create Secrets in the namespace, and read and change only the certificate authority. The one after it can read and change only the Secret with the token. These permissions are deleted when the Jobs succeed. Without access to the cluster, as with Argo CD, the first one can also read the Secrets with the password and the encryption key, the volume of the database and the Deployment of the server. The Jobs for the key of the UI can read and change only its Secret, and stay. With [sign-in](#sign-in), they have no permissions, and neither has the Job `<fullname>-prepare-ui`, which checks the image of the UI.
- With `rbac.create=false`, grant all of this yourself. The service accounts of the Jobs are `<fullname>-prepare`, `<fullname>-setup` and `<fullname>-ui-key`.

## Target kinds

Besides Deployments, StatefulSets and DaemonSets, Sartor can size other resources that own pods. This needs images newer than 0.3.0; the default tag, 0.2.0, is older. It changes the resource you own, not what an operator generates from it. Sartor has a preset for each of these, and all are on:

| Preset | Kinds |
|--------|-------|
| `altinity-clickhouse` | ClickHouseInstallation, ClickHouseKeeperInstallation (Altinity operator) |
| `argo-rollouts` | Rollout |
| `cloudnative-pg` | Cluster, Pooler |
| `elastic` | Elasticsearch (ECK) |
| `keda` | ScaledJob |
| `kubernetes-batch` | CronJob, Job |
| `opstree-redis` | Redis, RedisCluster, RedisReplication, RedisSentinel (Opstree operator) |
| `rabbitmq` | RabbitmqCluster |
| `spotahome-redis` | RedisFailover (Spotahome operator) |
| `strimzi` | Kafka, KafkaNodePool, KafkaConnect |

CronJobs, Jobs and ScaledJobs are sized from the highest usage in their last runs, 10 by default. A definition of your own with `runs: true` can set another number, from 3 to 100, with `lastRuns`. A Job that isn't created again on each deployment gets a recommendation, but no pull request, because Kubernetes doesn't allow changes to it.

[docs/target-kinds.md](https://github.com/sartorproj/sartor/blob/main/docs/target-kinds.md) in sartor tells how a Tailoring targets them, and describes every field of a definition.

Operators don't have to be installed. Access to a kind that the cluster doesn't have does nothing, and you can install the operator later.

**Turn a preset off** to give Sartor no access to its kinds. Sartor then treats what the operator generates, such as a StatefulSet, like any other workload:

```yaml
targetKinds:
  presets:
    strimzi: {enabled: false}
```

**Add your own definition** for another kind. The format is that of the presets in [`files/target-kinds`](files/target-kinds):

```yaml
targetKinds:
  definitions:
    - name: example
      kinds:
        - group: example.com
          kind: App
          resource: apps          # the plural name, used for the permissions
          versions: [v1]
          components:
            - name: server
              pods: {createdBy: Deployment, name: "{name}-server"}
              replicas: spec.replicas
              containers:
                - {name: server, resources: spec.resources}
```

- A definition for the kind of a preset **replaces** the preset's definition of that kind. The preset's other kinds stay.
- The controller, the server and the agent can read what you define, so check `group` and `resource`. The chart refuses Secrets.
- The chart refuses unknown presets and fields, and two definitions for one kind. Sartor itself checks the paths: with a wrong one, the new pods stop with a message that names the field, and the old ones keep running. `helm upgrade --wait` shows that as a failed upgrade. Correct it or roll back soon, because an old pod that restarts reads the new file too.
- With `rbac.create=false`, grant `get` and `list` on these kinds yourself.

## Discovery

`server.autoDiscover.enabled=true` lets the server scan all Deployments, StatefulSets, DaemonSets and [target kinds](#target-kinds), with or without a Tailoring, and serve what they could save on `/api/v1/discovery/report`. It needs a server image newer than 0.3.0. A scan only reads, but sends about 13 queries per workload to the metrics backend.

```yaml
server:
  enabled: true
  autoDiscover:
    enabled: true
    interval: 6h
    namespaces: [apps, shop]   # empty scans the whole cluster
    cluster: prod              # only for metrics of several clusters
```

- `cluster` is this cluster's value of the label in the Atelier's `prometheus.clusterLabel` or `metricsSource.clickhouse.clusterAttribute`. It is required when the Atelier sets one of them, and must be empty otherwise. The chart checks this when it creates the Atelier; with your own Atelier, a wrong value makes every scan fail with an error that says so.
- With `namespaces`, the server gets its permissions only in these namespaces, which must exist.
- With `mode=all-in-one` and `server`, the clusters with an agent are scanned too, from what their agents sent. Their results are only in the API v2 (`/api/v2/discovery`). `namespaces` counts for all clusters. The server scans its own cluster itself, so it still needs the permissions there.
- Without an Atelier, the server looks for a Prometheus or VictoriaMetrics in the cluster. That works with `namespaces` only when one of them runs it.

### GPUs

With a server image from commit `77ff2dd` of sartor on, which no release has yet, the discovery report also tells how NVIDIA GPUs are used, what to change and what that saves. **Nothing has to be turned on**: Sartor finds the GPUs in the metrics, and never changes them. It needs the metrics of the [DCGM exporter](https://github.com/NVIDIA/dcgm-exporter) and of kube-state-metrics; [docs/gpu.md](https://github.com/sartorproj/sartor/blob/main/docs/gpu.md) in sartor has the details.

**Machine types.** To price a node, Sartor needs its machine type. By default, kube-state-metrics doesn't export the node labels that have it. Allow them in the values of the kube-state-metrics chart, below `kube-state-metrics:` for kube-prometheus-stack. This works for every cluster in the metrics and needs no permission:

```yaml
metricLabelsAllowlist:
  - nodes=[node.kubernetes.io/instance-type,topology.kubernetes.io/region,nvidia.com/gpu.*,nvidia.com/mig.strategy,eks.amazonaws.com/nodegroup,karpenter.sh/nodepool,cloud.google.com/gke-nodepool,kubernetes.azure.com/agentpool]
```

If you can't change kube-state-metrics, let the server read the nodes from the Kubernetes API. That only works for the cluster it runs in:

```yaml
server:
  autoDiscover:
    enabled: true
    readNodes: true
```

- It grants the server `list` on `nodes`, in the whole cluster, also with `namespaces`. With `rbac.create=false`, grant it yourself; without it, the scan goes on and the report has a warning.
- With neither, Sartor takes the machine of the node's region with the same GPUs and the closest CPUs and memory, and marks it as estimated. If there is none, the node has no amount.

**Prices.** Without `atelier.spec.pricing`, the report has GPU hours and no amounts. With it, a node has the list price of its machine type in its own region; `provider` and `region` are only for nodes whose own aren't known. A machine type that isn't sold in the region has no price. `gpus` replaces the list price for the models you list:

```yaml
atelier:
  spec:
    pricing:
      provider: aws
      region: eu-west-1
      gpus:
        - {model: a100-80gb, perHour: "1.80"}   # one GPU for one hour, in quotes
```

- Such a node costs its GPUs times `perHour`, plus its CPU and memory. **So set their prices too**: a `provider`, or `cpuPerCoreHour` and `memoryPerGiBHour`. Without them, a node whose own provider isn't known has no amount, the CPU and memory savings have none either, and the condition `PricingValid` of the Atelier is `False` and says so.
- `model` is in lower case with hyphens, such as `h100-80gb` or `l4`. `perHour` must be above zero. The CRD refuses zero and a model that is listed twice.

**Who can see it.** Everyone who can read the report sees the GPU models and the names of nodes, node pools and workloads of **every** cluster in the metrics. `namespaces` limits the workloads, but not the clusters.

## RBAC

The controller gets:

- **ClusterRole**: `get`/`list` on the kinds of the [target kind](#target-kinds) presets that are on, and of your own definitions. get/list/watch/update/patch on Sartor CRs and their status/finalizers. Read-only on deployments/statefulsets/daemonsets, resource quotas and limit ranges, and get/list on autoscalers (HPAs, VPAs `autoscaling.k8s.io` and KEDA `scaledobjects.keda.sh`) to detect what already scales a workload. VPA and KEDA rules are harmless when those CRDs are not installed. `tokenreviews`/`subjectaccessreviews` create when `controller.metrics.secure=true`.
- **Role in the release namespace**: `get` on Secrets, leader-election leases, and events.

There is no cluster-wide access to Secrets, and no `list`/`watch` on Secrets anywhere. Credentials referenced by an Atelier (`prometheus.secretRef`, `metricsSource.clickhouse.secretRef`, `gitProvider.secretRef`, `argocd.secretRef`) must therefore live in the release namespace.

Workload `update`/`patch` and `pods` read are granted only when `controller.oomPatching.enabled=true`. `argoproj.io` Applications access is granted only when `argocd.enabled=true`, and `get` on the HelmReleases and Kustomizations of Flux only when `flux.enabled=true`, in the ClusterRole `<fullname>-flux-reader`.

The server, when enabled, gets read-only access to Sartor CRs, `get` on Secrets in the release namespace, and Applications access only when `argocd.enabled=true`.

`server.autoDiscover.enabled=true` adds `list` on deployments/statefulsets/daemonsets, HPAs, VPAs, KEDA ScaledObjects, target kinds, resource quotas and limit ranges, and on Services unless the chart creates the Atelier. It is granted cluster-wide, or only in `server.autoDiscover.namespaces` when set. `server.autoDiscover.readNodes=true` adds `list` on nodes, always cluster-wide, in the ClusterRole `<fullname>-server-discovery-nodes`.

## Metrics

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

## Values

`values.schema.json` validates values. Unknown keys under chart-owned objects are rejected, so a typo such as `oomPatching.enable` fails instead of being ignored.

| Parameter | Description | Default |
|-----------|-------------|---------|
| `mode` | `controller`, `all-in-one`, `server` or `agent`, see [Server and agents](#server-and-agents). Empty is `controller` | `""` |
| `cluster.name` | `--cluster-name`: name of this cluster in the database. Only with `all-in-one` and `server` | `local` |
| `postgresql.enabled` | Run PostgreSQL in the cluster, with `all-in-one` and `server` | `true` |
| `postgresql.image.*` | The official image, pinned by digest | `18.7-trixie` |
| `postgresql.auth.existingSecret` / `existingSecretKey` | Your own Secret with the password; empty generates one | `""` / `password` |
| `postgresql.storage.size` / `storageClassName` | Volume | `8Gi` / default class |
| `postgresql.backup.enabled` / `schedule` / `keep` | [Backup](#backup-and-restore) of the bundled database | `false` / `17 2 * * *` / `7` |
| `postgresql.backup.storage.existingClaim` / `size` / `storageClassName` | Volume for the backups, your own or a new one | `""` / `8Gi` / default class |
| `postgresql.networkPolicy.enabled` | Let only the server, the Jobs of the chart and the backup connect | `true` |
| `externalDatabase.existingSecret` / `existingSecretKey` | Secret with the URL of your own PostgreSQL, with `postgresql.enabled=false` | `""` / `url` |
| `externalDatabase.caSecret` | Secret with `ca.crt`, its certificate authority | `""` |
| `metrics.url` / `type` / `credentialsSecret` | [Metrics](#metrics): creates the Atelier, or is for the agent with `mode=agent` | `""` / `prometheus` / `""` |
| `integrations.existingSecret` | Secret with environment variables of the server for [integrations](#integrations), with `all-in-one` and `server` | `""` |
| `agent.server.addresses` | Addresses of the server, only with `mode=agent` | `[]` |
| `agent.server.caHash` | Hash of the certificate authority, if the Secret with the token has no `ca-hash` | `""` |
| `agent.server.tlsCASecret` | Secret with `ca.crt` for a `wss://` address | `""` |
| `agent.token` | The bootstrap token as a value, with `agent.server.caHash`. Only with `mode=agent` | `""` |
| `agent.tokenSecret` | Secret with `token` and `ca-hash`, only with `mode=agent` | `<fullname>-agent-token` |
| `agent.prometheus.url` / `credentialsSecret` / `insecureSkipVerify` | Metrics that the server asks for through the agent | `""` / `""` / `false` |
| `agent.clickhouse.config` / `credentialsSecret` | The same with [ClickHouse](#where-the-metrics-come-from) | `{}` / `""` |
| `agent.oomPatching.enabled` | `--enable-oom-patching` of the agent | `false` |
| `agent.collectNodes.enabled` | `--collect-nodes` of the agent, see [What keeps nodes running](#what-keeps-nodes-running) | `false` |
| `agent.collectNodes.clusterAutoscalerStatus.namespace` / `name` | The ConfigMap with the status of the Cluster Autoscaler | `kube-system` / `cluster-autoscaler-status` |
| `agent.apply.enabled` | [Changes without Git](#changes-without-git), after an approval. Needs Kubernetes 1.36 or newer | `false` |
| `agent.apply.namespaces` | `--apply-namespaces`: the only namespaces where the agent may change pods | `[]` |
| `agent.apply.maxDecreasePercent` | `--apply-max-decrease-percent`: how much less one change can give a container, from `0` to `90` | `50` |
| `agent.apply.floor` / `ceiling` | `--apply-floor` / `--apply-ceiling`: the least and the most a change can give a container, as `cpu` and `memory` | `{cpu: 10m, memory: 32Mi}` / `{}` |
| `agent.apply.readNodes` | Let the agent `list` all nodes and pods, to see if a node has room | `false` |
| `agent.forecast.enabled` | Lets KEDA [scale on a forecast](#scaling-on-a-forecast) (`--forecast-bind-address`) | `false` |
| `agent.forecast.address` | Address for the ScaledObjects, if it isn't that of the Service `sartor-forecast` | `""` |
| `agent.forecast.kedaNamespace` | Namespace of KEDA, whose pods may read the forecasts | `keda` |
| `agent.forecast.measurePodStarts` | Measure how long new pods take to be ready (`--measure-pod-starts`) | `false` |
| `agent.record.changes` / `config` | `--record-changes` / `--record-config` of the agent, see [What changed, and logs for alerts](#what-changed-and-logs-for-alerts) | `false` / `false` |
| `agent.logs.enabled` / `namespaces` | `--allow-pod-logs` / `--pod-log-namespaces`. Needs at least one namespace; `["*"]` means all | `false` / `[]` |
| `agent.collectKargo.enabled` | `--collect-kargo` of the agent | `false` |
| `agent.replicaCount` | Replicas; only one connects | `1` |
| `agent.resources` | Requests/limits | `10m`/`64Mi` requests, `256Mi` memory limit (`512Mi` with `agent.record.changes`) |
| `namespaceOverride` | Namespace to deploy into | release namespace |
| `clusterDomain` | Cluster DNS domain for fully qualified Service names | `cluster.local` |
| `global.imagePullSecrets` | Pull secrets for all pods | `[]` |
| `crds.install` / `crds.keep` | Render CRDs / keep them on uninstall | `true` / `true` |
| `rbac.create` | Create (Cluster)Roles and bindings | `true` |
| `controller.image.repository` | Controller image | `ghcr.io/sartorproj/sartor` |
| `controller.image.tag` | Image tag | chart `appVersion` |
| `controller.image.digest` | `sha256:` digest; pins the image | `""` |
| `controller.replicaCount` | Replicas (more than 1 needs leader election) | `1` |
| `controller.leaderElection.enabled` | `--leader-elect` | `true` |
| `controller.oomPatching.enabled` | `--enable-oom-patching` | `false` |
| `controller.gitWriteback.enabled` | `--enable-git-writeback` | `false` |
| `controller.gitWriteback.trackPullRequests` | `--track-pull-requests`: `true`, `false`, or empty to follow `gitWriteback.enabled` | `""` |
| `controller.gitWriteback.prCheckInterval` | `--pr-check-interval` (Go duration, at least `1m`); empty uses the controller's `5m` | `""` |
| `controller.analysisInterval` | `--analysis-interval` (Go duration) | `6h` |
| `controller.metrics.enabled` / `port` / `secure` | Metrics server | `true` / `8443` / `true` |
| `controller.metrics.readerSubjects` | Service accounts bound to the metrics-reader ClusterRole | `[]` |
| `controller.metrics.serviceMonitor.*` | prometheus-operator ServiceMonitor | disabled |
| `controller.extraArgs` | Additional flags (chart-managed flags are rejected) | `[]` |
| `controller.resources` | Requests/limits | `100m`/`128Mi` requests, `500m`/`512Mi` limits |
| `controller.podSecurityContext` / `securityContext` | Non-root UID/GID 65532, read-only root FS, drop ALL, seccomp `RuntimeDefault` | hardened |
| `controller.nodeSelector` / `tolerations` / `affinity` | Scheduling | empty |
| `atelier.create` | Create the [Atelier](#atelier), also without `metrics.url` | `false` |
| `atelier.name` / `atelier.spec` | Its name and spec | `default` / `{}` |
| `targetKinds.presets.<name>.enabled` | Use a preset of [target kinds](#target-kinds), and grant read access to its kinds | `true` |
| `targetKinds.definitions` | Your own definitions (`--target-kinds-config`) | `[]` |
| `argocd.enabled` | Grant Argo CD Applications access | `false` |
| `flux.enabled` | Read the HelmReleases and Kustomizations of [Flux](#flux): grants `get`, and sets `spec.flux.enabled` in the Atelier | `false` |
| `server.enabled` | Deploy the API server. Always on with `mode=all-in-one` and `server` | `false` |
| `server.apiKeySecretName` | Secret with API keys (release namespace), in entries named `api-key` or `key-*`. Every key in it has the role `admin` and never expires. Without it the API is unauthenticated; `""` turns authentication off. See [API keys](#api-keys). | `sartor-api-keys` |
| `server.cors` | `--enable-cors` | `false` |
| `server.autoDiscover.enabled` | `--auto-discover`, see [Discovery](#discovery) | `false` |
| `server.autoDiscover.interval` | `--auto-discover-interval` (Go duration, at least `5m`) | `6h` |
| `server.autoDiscover.namespaces` | `--auto-discover-namespaces`; empty scans all | `[]` |
| `server.autoDiscover.cluster` | `--auto-discover-cluster` | `""` |
| `server.autoDiscover.readNodes` | `--auto-discover-read-nodes`: `list` nodes for the machine types of [GPU](#gpus) nodes | `false` |
| `server.publicUrl` | `--public-url`: address of the UI for links in messages about alerts. Empty uses `server.auth.publicURL`, if set. Only with `mode=all-in-one` and `server` | `""` |
| `server.analysisInterval` | `--analysis-interval` (Go duration), only with `mode=all-in-one` and `server` | `6h` |
| `server.gitWriteback.enabled` | `--enable-git-writeback` of the server: [pull requests](#pull-requests) for all clusters with an agent, and also needed for [changes without Git](#changes-without-git). Only with `mode=all-in-one` and `server` | `false` |
| `server.gitWriteback.prCheckInterval` | `--pr-check-interval` (Go duration, at least `1m`); empty uses the server's `5m` | `""` |
| `server.agents.addresses` | `--agent-server-addresses`: shown to those who add a cluster with the API | `[]` |
| `server.agents.caSecret` | Your own [certificate authority](#the-certificate-authority) for agents | `""` |
| `server.agents.service.type` / `port` / `annotations` | Service for agents that connect directly | `ClusterIP` / `8443` / `{}` |
| `server.webhooks.encryptionKey.existingSecret` / `existingSecretKey` | Existing Secret for `SARTOR_ENCRYPTION_KEY`, see [The encryption key of webhooks](#the-encryption-key-of-webhooks). Empty generates one | `""` / `key` |
| `server.webhooks.allowedNetworks` / `deniedNetworks` | `--webhook-allowed-networks` / `--webhook-denied-networks` | `[]` / `[]` |
| `server.auth.enabled` | [Sign-in](#sign-in) with an identity provider, only with `mode=all-in-one` and `server` | `false` |
| `server.auth.publicURL` | Address where people open the UI | `""` |
| `server.auth.existingSecret` | Secret with the client secrets or SAML metadata, `cookie-key` and, only when it is needed, `recovery-key` | `""` |
| `server.auth.caSecret` | Secret with `ca.crt`, a private certificate authority of an identity provider | `""` |
| `server.auth.adminGroup.provider` / `id` | The group whose members are always admins | `""` / `""` |
| `server.auth.providers` | Identity providers: `id`, `issuer` and `clientID`, and optionally `name`, `clientSecretKey` (`<id>-client-secret`), `scopes` (`[profile, email]`), `subjectClaim` (`sub`) and `groupsClaim` (`groups`) | `[]` |
| `server.auth.providers[].type` | `oidc` or [`saml`](#saml). With `saml`, there is no `clientID`, `clientSecretKey`, `scopes` and `subjectClaim` | `oidc` |
| `server.auth.providers[].saml.metadataKey` / `subjectAttribute` | Key in `existingSecret` with the metadata of the provider, and the attribute that says who somebody is. Empty uses `<id>-saml-metadata.xml` and the persistent NameID | `""` / `""` |
| `server.auth.mcp.provider` | The `id` of the provider where [MCP clients](#mcp-clients) sign in. Empty turns it off | `""` |
| `server.auth.mcp.scope` | A scope that only tokens for Sartor have. Required with `provider` | `""` |
| `server.auth.mcp.resource` | Address of MCP, as clients know it. Empty uses `publicURL` with `/mcp` | `""` |
| `server.auth.mcp.audience` | What the provider writes in `aud` of these tokens. Empty uses `resource` | `""` |
| `server.auth.mcp.authorizationServer` | Address where clients sign in. Empty uses the `issuer` | `""` |
| `server.auth.session.maxAge` | How long a session lasts, from `5m` to `24h` | `8h` |
| `server.auth.personalTokens.maxAbsence` | Personal tokens stop working when their owner hasn't signed in for this long, from `1d` to `90d` | `7d` |
| `server.audit.retention` | `--audit-retention`, only with `mode=all-in-one` and `server`; in days, such as `90d`, or `0` to keep them all; empty uses the server's `400d` | `""` |
| `server.ingress.*` | Server Ingress | disabled |
| `ui.enabled` | Deploy the UI (requires the server) | `false` |
| `ui.apiUrl` | `SARTOR_API_URL` override | fully qualified server Service |
| `ui.apiKey.existingSecret` / `existingSecretKey` | Existing Secret for `SARTOR_API_KEY` | `""` / `api-key` |
| `ui.apiKey.value` | Chart-created Secret for `SARTOR_API_KEY` (prefer `existingSecret`) | `""` |
| `ui.apiKey.generate` | [Create a key](#the-key-of-the-ui) and renew it, with `mode=all-in-one` and `server` and without the two above. `false` also revokes those created before | `true` |
| `ui.maxRole` | `SARTOR_MAX_ROLE` (`viewer`, `operator` or `admin`) with `mode=all-in-one` and `server`. Everyone who can open the UI gets this role. Older UI images ignore it, so the UI's key itself must be no stronger. Above `viewer`, it needs a key of your own. Not used with [sign-in](#sign-in) | `viewer` |
| `ui.ingress.*` | UI Ingress | disabled |

See [`values.yaml`](values.yaml) for every option.

### UI

The `sartor-ui` image is nginx-unprivileged and serves the app plus a same-origin `/api/` proxy to the server. Its pod runs with:

- UID 101 and `runAsNonRoot` (any non-root UID works);
- a read-only root filesystem, with an emptyDir mounted at `/tmp`;
- all capabilities dropped.

- **API URL.** `SARTOR_API_URL` is a plain env value on the UI Deployment. The image has no default and answers 502 on `/api/` until the upstream resolves. It defaults to the fully qualified server Service, `http://<fullname>-server.<namespace>.svc.<clusterDomain>:<server.service.port>`, because nginx's runtime resolver skips DNS search domains. Set `clusterDomain` if your cluster doesn't use `cluster.local`, or `ui.apiUrl` to override the URL. Changing it rolls the pod.
- **API key.** `SARTOR_API_KEY` comes from a Secret through `secretKeyRef`. With `mode=all-in-one` and `server`, the chart [creates it](#the-key-of-the-ui) unless you set one:
  - `ui.apiKey.existingSecret` and `ui.apiKey.existingSecretKey` reference your own Secret (preferred);
  - `ui.apiKey.value` makes the chart create one. A `checksum/secret` pod annotation rolls the pod when the value changes.
- **Access control.** With [sign-in](#sign-in), everybody has their own rights and the UI sends no key. Without it, deploy the UI on a private network or behind an authenticating proxy; the server-side key proxy gives the API to anyone who can reach the UI. **Never expose it publicly**, and never expose the server's own Ingress publicly either. With `mode=all-in-one` and `server`, don't give it a key from `server.apiKeySecretName`: those are always `admin`.

## Development

A push to `main` publishes the chart when `version` in `Chart.yaml` isn't in the registry yet. A published version is never replaced, so raise `version` with every change that should be released.

CI (`.github/workflows/ci.yml`) lints and packages the chart, validates the rendered manifests with `kubeconform -strict`, runs the template tests in `tests/unit`, compares the CRDs, the target kind presets and the admission policy of the agent with sartor, and installs and upgrades the chart on kind clusters with Kubernetes 1.29 and 1.37. Run the same checks locally:

```bash
helm lint --strict .
helm template sartor . -n sartor-system | kubeconform -strict -summary -skip CustomResourceDefinition
helm plugin install https://github.com/helm-unittest/helm-unittest --version v1.0.3
helm unittest -f 'tests/unit/*_test.yaml' .
tests/presets-as-definitions.sh
scripts/sync-crds.sh --check
tests/install.sh   # needs a throwaway cluster that runs pods, such as kind: deletes the Sartor CRDs
```

`tests/install.sh` tests the modes with a server and an agent with the images of `files/crds/SARTOR_COMMIT`, or of the tag in `AGENT_IMAGE`. The UI has the tag in `UI_IMAGE`.

Don't edit `files/crds`, `files/target-kinds` and `files/agent` by hand. After sartor changed its CRDs, its presets or `config/agent/apply_policy.yaml`, run `scripts/sync-crds.sh main`; it also records the commit that CI compares with. A new preset needs a line in `values.yaml` and in the table above, and a new field of the format one in `values.schema.json`.

## License

Apache License 2.0. See [LICENSE](LICENSE).
