# Sartor Helm Chart

Helm chart for [Sartor](https://github.com/sartorproj/sartor), a Kubernetes controller that recommends CPU/memory requests from Prometheus-compatible metrics (Prometheus, VictoriaMetrics) or ClickHouse and opens GitOps pull requests on GitHub or merge requests on GitLab.

The chart installs:

- **CRDs**: Atelier (cluster-scoped), FitProfile and Tailoring, rendered from `files/crds` (copied verbatim from `sartorproj/sartor` `config/crd/bases`; `files/crds/SARTOR_COMMIT` names the commit).
- **Read access to [target kinds](#target-kinds)**, such as Argo Rollouts, CronJobs and the resources of common operators.
- **Controller** (`ghcr.io/sartorproj/sartor`): on, except with the modes below.
- **API server** (`ghcr.io/sartorproj/sartor-server`): optional, off by default.
- **UI** (`ghcr.io/sartorproj/sartor-ui`): optional, off by default, requires the server.
- **Atelier**, Sartor's configuration: optional, off by default. See [Atelier](#atelier).
- **PostgreSQL and the agent** (`ghcr.io/sartorproj/sartor-agent`): only with `mode=all-in-one`, `server` or `agent`, a preview. See [Server and agents](#server-and-agents-preview).

## Safe defaults

A default install is **recommend-only**: the controller analyses workloads and records recommendations in `Tailoring` status. It does not patch workloads or open pull requests. Each write path is a separate opt-in:

| Value | Controller flag | Default | What it allows | Extra RBAC |
|-------|-----------------|---------|----------------|------------|
| `controller.oomPatching.enabled` | `--enable-oom-patching` | `false` | Raise memory limits of OOM-killed containers in workloads with a non-paused Tailoring | `pods` get/list/watch; `deployments`, `statefulsets`, `daemonsets` update/patch (cluster-wide) |
| `controller.gitWriteback.enabled` | `--enable-git-writeback` | `false` | Open/update one pull request, or merge request on [GitLab](#gitlab), per non-paused Tailoring | none (writes go to the git provider) |
| `controller.gitWriteback.trackPullRequests` | `--track-pull-requests` | same as `gitWriteback.enabled` | Read from the git provider whether Sartor's pull requests were merged or closed | none |
| `controller.analysisInterval` | `--analysis-interval` | `6h` | How often a Tailoring is re-analysed | - |

The flags are always rendered explicitly, except `--track-pull-requests`, which is only passed when its value is set. `controller.extraArgs` cannot override them; the chart fails to render instead.

> These three flags need a controller build that includes them (sartorproj/sartor PRs for the OOM opt-in, analysis interval and git write-back). Older controller images exit with `flag provided but not defined`.

## Install

The chart is published as an OCI artifact, so there is no repository to add. It needs Helm 3.8 or later:

```bash
helm install sartor oci://ghcr.io/sartorproj/charts/sartor --version 0.3.7 -n sartor-system --create-namespace --wait
```

From a checkout, use `.` instead of the address and the version. `--wait` is needed on the first install when the chart also creates the [Atelier](#atelier).

The chart deploys into the release namespace (`namespaceOverride` changes it). It does not create the namespace; use `--create-namespace`.

## Upgrading

### From 0.3.6 to 0.3.7

**Nothing has to be done and nothing changes.** The rendered resources are the same except for the chart version in their labels and the new optional field `status.summary` in the CRD of the Tailoring, and `--reuse-values` works. The default image tag stays 0.2.0.

- New: `mode=all-in-one`, `server` and `agent`, a preview with a database and for several clusters. See [Server and agents](#server-and-agents-preview). To turn it on in an existing release, use `--reset-then-reuse-values` (Helm 3.14 or later) or your values file, because `--reuse-values` leaves out the new default values.

**To go back to chart 0.3.6 or older**, use `helm rollback`, or `helm upgrade` with your values without `mode`, `cluster`, `postgresql`, `externalDatabase`, `agent` and `server.agents`. The volume and the Secrets listed [there](#uninstall-and-going-back) stay.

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

Sartor reads its configuration from one cluster-wide `Atelier`. Create it yourself, or let the chart do it:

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

## Server and agents (preview)

| `mode` | Installs | For |
|--------|----------|-----|
| empty or `controller` | What the rest of this page describes | One cluster, without a database |
| `all-in-one` | API server, PostgreSQL and agent | One cluster, or the first of several |
| `server` | API server and PostgreSQL | A cluster that only runs the server |
| `agent` | Agent | Each further cluster |

An agent sends the server what it needs to know about the workloads of its cluster, over a connection that it opens itself. The database keeps the history of recommendations and changes for 400 days, and API keys with roles. **The server analyses the Tailorings of all clusters with an agent**, every `server.analysisInterval` (`6h`), and the agent writes a short form of the result into `status.summary` of each. The controller doesn't run in these modes.

**It is a preview: it only recommends, and its values can still change.** The chart refuses write-back, OOM patching and `--mcp-allow-writes` together with it.

### Images

**No release of Sartor supports this yet**, so set the tags to a newer build:

```yaml
mode: all-in-one
cluster:
  name: production   # how this cluster is called in the database
server:
  image: {tag: TAG}
agent:
  image: {tag: TAG}
```

The chart refuses release tags up to 0.3.0, also the default one. For other tags and digests it starts the server image once, in a Job that runs before anything is installed or upgraded. With an older image, also one that can't analyse yet, that Job fails and Helm stops with `pre-upgrade hooks failed` or `pre-install hooks failed`. Its log says `flag provided but not defined`:

```bash
kubectl logs -n sartor-system job/sartor-prepare -c check-image
```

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

3. On the other cluster:

   ```bash
   kubectl create namespace sartor-system
   kubectl create secret generic sartor-agent-token -n sartor-system --from-file=token --from-file=ca-hash
   ```

   ```yaml
   mode: agent
   agent:
     image: {tag: TAG}
     server:
       addresses: ["grpcs://sartor.example.com:8443"]   # several are tried in this order
   ```

The Secret is only needed until the cluster is registered. The agent then has a certificate of its own in the Secret `<fullname>-agent-identity`, and renews it.

- For a `wss://` address with a private certificate authority, set `agent.server.tlsCASecret` to a Secret with `ca.crt`.
- `agent.prometheus.url` lets the server read the metrics of that cluster [through the agent](#where-the-metrics-come-from).
- A cluster has one agent. More replicas are standbys.

### Recommendations

The server needs an [Atelier](#atelier) in its own cluster. Its settings apply to all clusters.

- **Results** are in the UI and the API, and in short form in `status.summary` of the Tailoring. `applicable` in the API is `false` with the reason `recommendOnly`, because the server doesn't write to Git yet.
- **A new Tailoring** is analysed within 10 minutes, so that many new ones don't query the metrics at once. An edited one keeps its result until its next analysis, at most `server.analysisInterval` later. Only another target counts at once.
- **Workloads without a Tailoring** are missing in the UI and the API unless you turn on [discovery](#discovery) with `server.autoDiscover.enabled=true`. It is off by default.
- **If an analysis fails**, for example because the metrics can't be read, the last result stays. The reason is in the condition `Analyzed` of the workload in the API, not in `clusters list`.

**When you switch from the controller:**

- There are no recommendations for a few minutes, until the agent is registered and the server has analysed.
- `kubectl get tailoring -o yaml` still shows the last result of the controller in `status.lastAnalysis`. The current one is in `status.summary`.
- Pull requests that the controller opened stay listed with their last state. The server doesn't follow them.

**When you go back to the controller,** the history keeps the server's value of that day until the controller's next analysis.

### Never a controller and an agent in the same cluster

Two analyses of the same Tailorings would contradict each other. Within a release this can't happen: the chart never installs the controller together with an agent or with the analysis of the server.

**A controller of another release** is found by the agent, by the controller's Lease. The server then doesn't analyse that cluster, and `clusters list` shows a problem with a controller. The analysis starts within about three minutes after the controller is gone.

**A controller without `--leader-elect` can't be found** (`controller.leaderElection.enabled=false`), and both would analyse the cluster. Look for one before you connect a cluster:

```bash
kubectl get deploy -A -l app.kubernetes.io/name=sartor-controller
```

What to do with that controller:

- **Change that release** to `mode=all-in-one` or `mode=agent` instead of installing a second one. The CRDs and Tailorings stay.
- **Or uninstall it** first. With the default `crds.keep=true`, the CRDs and Tailorings stay. An Atelier of that release is deleted with it, so set `atelier` in the release with the server.
- If you need the controller, for example because it opens pull requests, keep it. The server then shows that cluster without analysing it.

### Where the metrics come from

The usage of each cluster comes from one of two places:

| Source | Reads |
|--------|-------|
| `agent` | A Prometheus-compatible API that the agent reaches, at `agent.prometheus.url`. The credentials in `agent.prometheus.credentialsSecret` stay in that cluster |
| `central` | The metrics backend of the Atelier |
| `auto` (default) | `agent` if `agent.prometheus.url` is set, else `central` |

```bash
server="kubectl exec -n sartor-system deploy/sartor-server -- /server"
$server clusters list                                             # METRICS shows which one is used
$server clusters metrics staging --source central --label stage   # change one or both
```

- With `central` and more than one cluster, the Atelier needs `prometheus.clusterLabel` or `metricsSource.clickhouse.clusterAttribute`. The value of that label is the name of the cluster, or what `--label` says.
- ClickHouse works only as `central`.
- There is no fallback to the other source, because results from two of them can't be compared.

### The certificate authority

It signs the certificates of the server and the agents. A Job creates it before the first install, in the Secret `<fullname>-agent-ca`, and never replaces it. **Back this Secret up:** with another authority, every agent has to register again. For your own, create a Secret of the type `kubernetes.io/tls` and set `server.agents.caSecret`.

### The bundled PostgreSQL

It is one pod with the official image, pinned by digest, and a volume of 8 GiB (`postgresql.storage`). It meets the Pod Security Standard `restricted`. Only the server and the Job that registers the agent can connect to it, if your network plugin supports network policies. The connection isn't encrypted; use an [external database](#external-database) if you need that.

- **It isn't highly available and has no backup.** While it is down, the API answers with errors and agents can't connect.
- **Password.** The chart generates one and keeps it across upgrades, in the Secret `<fullname>-postgresql`. For your own, create a Secret with the key `password` and set `postgresql.auth.existingSecret`.
- **Argo CD, `helm template` and other tools that render without access to the cluster need `postgresql.auth.existingSecret`.** The chart can't read the generated password there, and stops instead of making a new one every time.
- **Backup**, and restore into an empty database of a new install, while the server is scaled to 0:

  ```bash
  kubectl exec -n sartor-system sartor-postgresql-0 -- pg_dump -U sartor --clean --if-exists sartor > sartor.sql
  kubectl exec -i -n sartor-system sartor-postgresql-0 -- psql -U sartor -v ON_ERROR_STOP=1 --single-transaction sartor < sartor.sql
  ```
- **The size** can be raised if the StorageClass allows it. The major version of PostgreSQL stays 18, because another one can't read the files.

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

The server encrypts the URLs and secrets of webhooks in the database with `SARTOR_ENCRYPTION_KEY`. The chart generates this key once, in the Secret `<fullname>-encryption-key`, and never changes it. Images without webhooks ignore it.

- **Back the key up. A backup of the database is not enough**, because stored webhooks can't be read without it. Keep it in another place than the database backups, or who gets one can read them:

  ```bash
  kubectl get secret -n sartor-system sartor-encryption-key -o jsonpath='{.data.key}' | base64 -d
  ```
- **Argo CD and other tools that render without access to the cluster need your own Secret.** Create it once:

  ```bash
  kubectl create secret generic sartor-webhook-key -n sartor-system --from-literal=key="$(openssl rand -base64 32)"
  ```

  ```yaml
  server:
    webhooks:
      encryptionKey: {existingSecret: sartor-webhook-key}
  ```
- **A lost key.** The chart refuses to make a new one when it finds the database volume, its certificate authority or a server from before. It can't notice this after an uninstall with both an external database and your own `server.agents.caSecret`. Create a Secret as above with the old key. If you have no copy, use a new key, and send the URL and the secret of each webhook to the API again.

`server.webhooks.allowedNetworks` lets webhooks reach private networks, and `deniedNetworks` refuses more. Both need an image with webhooks; with an older one, the [Job before the upgrade](#images) fails.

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
- Moving from the bundled database to an external one doesn't copy the data; use the backup commands above.

### API keys

**Every request to the API needs a key in these modes**, also those of the UI. Create one, which is shown only once:

```bash
kubectl exec -n sartor-system deploy/sartor-server -- /server keys create --name NAME --role viewer
```

`/server keys list` and `/server keys revoke` manage them.

**Keys in the Secret `server.apiKeySecretName` are different: every one of them has the role `admin`.** It can do everything and never expires, and there is no narrower role for a Secret key. Only the header `X-Sartor-Max-Role` (what `ui.maxRole` sets) can limit it, and only with a UI image that sends it. **So don't give the UI such a key.** With an older UI image, everyone who can open the UI would be an admin.

Give the UI a key from the database instead, with the role `viewer` by default. That stays safe however old the UI image is:

```bash
# Install the server first, without the UI (ui.enabled stays false). This is also the first key, so from now on every request needs one.
kubectl exec -n sartor-system deploy/sartor-server -- /server keys create --name ui --role viewer > /tmp/ui-key
kubectl create secret generic sartor-ui-api-key -n sartor-system --from-literal=api-key="$(cat /tmp/ui-key)"
rm /tmp/ui-key
```

```yaml
ui:
  enabled: true
  image: {tag: TAG}
  apiKey: {existingSecret: sartor-ui-api-key}
  maxRole: viewer   # viewer, operator or admin; everyone who can open the UI gets this role
```

The key in the Secret must not end in a line break. `--from-literal`, as above, creates it correctly.

The key is shown only once and expires after 90 days by default (`--expires-in`). If `ui.maxRole` is `operator` or `admin`, create the key with that role instead: the header can only take rights away, never add them. If the UI already has a key from `server.apiKeySecretName`, replace it as above and remove that key from the Secret; it can't be narrowed.

Without a database (`mode=controller`), keys from `server.apiKeySecretName` are the only kind there is, and they are all `admin` there too.

### Uninstall and going back

`mode=controller` brings the controller back, with the Atelier and the Tailorings as they are. Your other settings can stay. An uninstall and going back both keep the database volume, its generated password, the webhook encryption key (`<fullname>-encryption-key`), the certificate authority and the certificate of the agent, and a new install with the same release name and namespace uses them again. To delete them for good:

```bash
kubectl delete -n sartor-system pvc/sartor-postgresql secret/sartor-postgresql secret/sartor-encryption-key secret/sartor-agent-ca secret/sartor-agent-identity
```

### Permissions

- **Agent:** `list` and `watch` on workloads, autoscalers, resource quotas, limit ranges and [target kinds](#target-kinds), and on the HelmReleases and Kustomizations of Flux with `flux.enabled=true`. It reads Tailorings and FitProfiles, and writes only the status of Tailorings. It can `list` the Lease `fd3f361c.sartorproj.io` in all namespaces, to find a controller. Without that permission, the cluster shows the problem `controllerUnknown` and is analysed anyway. In its namespace, it can create Secrets, and read and change only the one with its certificate.
- **Jobs:** the one before an install can create Secrets in the namespace, and read and change only the certificate authority. The one after it can read and change only the Secret with the token. These permissions are deleted when the Jobs succeed.
- With `rbac.create=false`, grant all of this yourself. The service accounts of the Jobs are `<fullname>-prepare` and `<fullname>-setup`.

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
kubectl delete crd ateliers.autoscaling.sartorproj.io fitprofiles.autoscaling.sartorproj.io tailorings.autoscaling.sartorproj.io
```

## Values

`values.schema.json` validates values. Unknown keys under chart-owned objects are rejected, so a typo such as `oomPatching.enable` fails instead of being ignored.

| Parameter | Description | Default |
|-----------|-------------|---------|
| `mode` | `controller`, `all-in-one`, `server` or `agent`, see [Server and agents](#server-and-agents-preview). Empty is `controller` | `""` |
| `cluster.name` | `--cluster-name`: name of this cluster in the database. Only with `all-in-one` and `server` | `local` |
| `postgresql.enabled` | Run PostgreSQL in the cluster, with `all-in-one` and `server` | `true` |
| `postgresql.image.*` | The official image, pinned by digest | `18.7-trixie` |
| `postgresql.auth.existingSecret` / `existingSecretKey` | Your own Secret with the password; empty generates one | `""` / `password` |
| `postgresql.storage.size` / `storageClassName` | Volume | `8Gi` / default class |
| `postgresql.networkPolicy.enabled` | Let only the server and the setup Job connect | `true` |
| `externalDatabase.existingSecret` / `existingSecretKey` | Secret with the URL of your own PostgreSQL, with `postgresql.enabled=false` | `""` / `url` |
| `externalDatabase.caSecret` | Secret with `ca.crt`, its certificate authority | `""` |
| `agent.server.addresses` | Addresses of the server, only with `mode=agent` | `[]` |
| `agent.server.caHash` | Hash of the certificate authority, if the Secret with the token has no `ca-hash` | `""` |
| `agent.server.tlsCASecret` | Secret with `ca.crt` for a `wss://` address | `""` |
| `agent.tokenSecret` | Secret with `token` and `ca-hash`, only with `mode=agent` | `<fullname>-agent-token` |
| `agent.prometheus.url` / `credentialsSecret` / `insecureSkipVerify` | Metrics that the server asks for through the agent | `""` / `""` / `false` |
| `agent.replicaCount` | Replicas; only one connects | `1` |
| `agent.resources` | Requests/limits | `10m`/`64Mi` requests, `256Mi` memory limit |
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
| `atelier.create` | Create the [Atelier](#atelier) | `false` |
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
| `server.analysisInterval` | `--analysis-interval` (Go duration), only with `mode=all-in-one` and `server` | `6h` |
| `server.agents.caSecret` | Your own [certificate authority](#the-certificate-authority) for agents | `""` |
| `server.agents.service.type` / `port` / `annotations` | Service for agents that connect directly | `ClusterIP` / `8443` / `{}` |
| `server.webhooks.encryptionKey.existingSecret` / `existingSecretKey` | Existing Secret for `SARTOR_ENCRYPTION_KEY`, see [The encryption key of webhooks](#the-encryption-key-of-webhooks). Empty generates one | `""` / `key` |
| `server.webhooks.allowedNetworks` / `deniedNetworks` | `--webhook-allowed-networks` / `--webhook-denied-networks` | `[]` / `[]` |
| `server.ingress.*` | Server Ingress | disabled |
| `ui.enabled` | Deploy the UI (requires the server) | `false` |
| `ui.apiUrl` | `SARTOR_API_URL` override | fully qualified server Service |
| `ui.apiKey.existingSecret` / `existingSecretKey` | Existing Secret for `SARTOR_API_KEY` | `""` / `api-key` |
| `ui.apiKey.value` | Chart-created Secret for `SARTOR_API_KEY` (prefer `existingSecret`) | `""` |
| `ui.maxRole` | `SARTOR_MAX_ROLE` (`viewer`, `operator` or `admin`) with `mode=all-in-one` and `server`. Everyone who can open the UI gets this role. Older UI images ignore it, so the UI's key itself must be no stronger | `viewer` |
| `ui.ingress.*` | UI Ingress | disabled |

See [`values.yaml`](values.yaml) for every option.

### UI

The `sartor-ui` image is nginx-unprivileged and serves the app plus a same-origin `/api/` proxy to the server. Its pod runs with:

- UID 101 and `runAsNonRoot` (any non-root UID works);
- a read-only root filesystem, with an emptyDir mounted at `/tmp`;
- all capabilities dropped.

- **API URL.** `SARTOR_API_URL` is a plain env value on the UI Deployment. The image has no default and answers 502 on `/api/` until the upstream resolves. It defaults to the fully qualified server Service, `http://<fullname>-server.<namespace>.svc.<clusterDomain>:<server.service.port>`, because nginx's runtime resolver skips DNS search domains. Set `clusterDomain` if your cluster doesn't use `cluster.local`, or `ui.apiUrl` to override the URL. Changing it rolls the pod.
- **API key (optional).** `SARTOR_API_KEY` comes from a Secret through `secretKeyRef`:
  - `ui.apiKey.existingSecret` and `ui.apiKey.existingSecretKey` reference your own Secret (preferred);
  - `ui.apiKey.value` makes the chart create one. A `checksum/secret` pod annotation rolls the pod when the value changes.
- **Access control.** Deploy the UI on a private network or behind an authenticating proxy; the server-side key proxy gives the API to anyone who can reach the UI. **Never expose it publicly**, and never expose the server's own Ingress publicly either. With `mode=all-in-one` and `server`, give the UI a database key with the role `viewer` (see [API keys](#api-keys)), not a key from `server.apiKeySecretName`: those are always `admin`.

## Development

A push to `main` publishes the chart when `version` in `Chart.yaml` isn't in the registry yet. A published version is never replaced, so raise `version` with every change that should be released.

CI (`.github/workflows/ci.yml`) lints and packages the chart, validates the rendered manifests with `kubeconform -strict`, runs the template tests in `tests/unit`, compares the CRDs and target kind presets with sartor, and installs and upgrades the chart on kind clusters with Kubernetes 1.29 and 1.37. Run the same checks locally:

```bash
helm lint --strict .
helm template sartor . -n sartor-system | kubeconform -strict -summary -skip CustomResourceDefinition
helm plugin install https://github.com/helm-unittest/helm-unittest --version v1.0.3
helm unittest -f 'tests/unit/*_test.yaml' .
tests/presets-as-definitions.sh
scripts/sync-crds.sh --check
tests/install.sh   # needs a throwaway cluster that runs pods, such as kind: deletes the Sartor CRDs
```

`tests/install.sh` tests the modes with a server and an agent with the images of `files/crds/SARTOR_COMMIT`, or of the tag in `AGENT_IMAGE`.

Don't edit `files/crds` and `files/target-kinds` by hand. After sartor changed its CRDs or presets, run `scripts/sync-crds.sh main`; it also records the commit that CI compares with. A new preset needs a line in `values.yaml` and in the table above, and a new field of the format one in `values.schema.json`.

## License

Apache License 2.0. See [LICENSE](LICENSE).
