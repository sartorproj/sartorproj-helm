# Configuration

## Metrics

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

## Integrations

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
| [Loki](#loki-and-clickhouse-for-logs), for logs | `SARTOR_LOKI_URL` | `SARTOR_LOKI_USERNAME` and `SARTOR_LOKI_PASSWORD`, or `SARTOR_LOKI_TOKEN`. `SARTOR_LOKI_TENANT`, `SARTOR_LOKI_CLUSTER`, and the names of the labels: `SARTOR_LOKI_NAMESPACE_LABEL`, `SARTOR_LOKI_POD_LABEL`, `SARTOR_LOKI_CONTAINER_LABEL`, `SARTOR_LOKI_CLUSTER_LABEL` |
| [ClickHouse](#loki-and-clickhouse-for-logs), for logs | `SARTOR_CLICKHOUSE_URL` | `SARTOR_CLICKHOUSE_USERNAME`, `SARTOR_CLICKHOUSE_PASSWORD`, `SARTOR_CLICKHOUSE_DATABASE`, `SARTOR_CLICKHOUSE_TABLE`, `SARTOR_CLICKHOUSE_CLUSTER`, and the names of the columns: `SARTOR_CLICKHOUSE_TIME_COLUMN`, `SARTOR_CLICKHOUSE_SECONDS_COLUMN`, `SARTOR_CLICKHOUSE_BODY_COLUMN`, `SARTOR_CLICKHOUSE_NAMESPACE_COLUMN`, `SARTOR_CLICKHOUSE_POD_COLUMN`, `SARTOR_CLICKHOUSE_CONTAINER_COLUMN`, `SARTOR_CLICKHOUSE_CLUSTER_COLUMN` |
| Alertmanager | `SARTOR_ALERTMANAGER_TOKEN`, 32 random characters or more | `SARTOR_ALERTMANAGER_TOKEN_PREVIOUS`, `SARTOR_ALERTMANAGER_CLUSTER_LABEL`, `SARTOR_ALERTMANAGER_CLUSTER` |
| [incident.io](#incidentio) | `SARTOR_INCIDENTIO_API_KEY` to read incidents, or `SARTOR_INCIDENTIO_SIGNING_SECRET` for webhooks, or both | `SARTOR_INCIDENTIO_POLL_INTERVAL`, `SARTOR_INCIDENTIO_POLL_LOOKBACK`, `SARTOR_INCIDENTIO_SIGNING_SECRET_PREVIOUS`, `SARTOR_INCIDENTIO_CLUSTER_LABEL`, `SARTOR_INCIDENTIO_CLUSTER` |
| [PagerDuty](#pagerduty) | `SARTOR_PAGERDUTY_API_KEY` to read incidents, or `SARTOR_PAGERDUTY_SIGNING_SECRET` for webhooks, or both | `SARTOR_PAGERDUTY_REGION` (`us` or `eu`), `SARTOR_PAGERDUTY_POLL_INTERVAL`, `SARTOR_PAGERDUTY_POLL_LOOKBACK`, `SARTOR_PAGERDUTY_SIGNING_SECRET_PREVIOUS` |
| [Alerts to incident.io](#send-alerts-on) | `SARTOR_INCIDENTIO_FORWARD_SOURCE_ID`, `SARTOR_INCIDENTIO_FORWARD_TOKEN` | `SARTOR_INCIDENTIO_FORWARD_API_KEY`, and `…_SEVERITIES`, `…_MATCH` and `…_LOG_LINES` with `SARTOR_INCIDENTIO_FORWARD` in front |
| [Alerts to PagerDuty](#send-alerts-on) | `SARTOR_PAGERDUTY_FORWARD_ROUTING_KEY` | `SARTOR_PAGERDUTY_FORWARD_REGION` (`us` or `eu`), and `…_SEVERITIES`, `…_MATCH` and `…_LOG_LINES` with `SARTOR_PAGERDUTY_FORWARD` in front |

A tool is on when its keys are there, and off without them. For metrics from Datadog, see [Datadog](#datadog), and for metrics from ClickHouse [Metrics](#metrics).

- Only with `mode=all-in-one` and `server`. The values aren't stored in the release.
- Every key starts with `SARTOR_`. With access to the cluster, Helm refuses other keys, and those that the chart sets itself, such as `SARTOR_DATABASE_URL`. It also names a key that a tool needs and that is missing. Without access, as with Argo CD, the log of the server says so.
- **Links in messages:** set `server.publicUrl` to the address of the UI, such as `https://sartor.example.com`. If it is empty, messages about alerts use `server.auth.publicURL` of [sign-in](sign-in.md#sign-in), and have no links without that either.
- After you change the Secret, restart the server: `kubectl rollout restart -n sartor-system deploy/sartor-server`.
- For several Secrets, or to use other names, use `server.extraEnv`.
- The [documentation of Sartor](https://github.com/sartorproj/sartor/blob/main/docs/configuration.md) lists the variables that your version knows. It ignores others.
- **Alertmanager in this cluster:** set `SARTOR_ALERTMANAGER_CLUSTER` to the value of `cluster.name`, by default `local`. It is the cluster of alerts that have no label with one. Leave it out if Alertmanager gets alerts from several clusters, and give them that label instead.
- **A service on a private address** that Sartor itself calls also needs its network in `server.webhooks.allowedNetworks`, for example `["10.20.0.0/16"]`.

**Alertmanager sends to the server, and incident.io and PagerDuty can**, to `/api/v2/alert-receivers/alertmanager`, `…/incidentio` and `…/pagerduty`. These paths need no API key, but check the token or the signature.

- Alertmanager in the cluster uses the Service: `http://sartor-server.sartor-system.svc:8080/api/v2/alert-receivers/alertmanager`.
- The webhooks of incident.io and PagerDuty come from the internet, so they need an address with a public certificate, such as with `server.ingress`. Expose only the path `/api/v2/alert-receivers/` there, and not the whole API.

### incident.io

With a signing secret, incident.io sends its incidents to the server as webhooks. With an API key, Sartor also reads the incidents itself, by default every minute. An API key alone is accepted too: then incident.io doesn't have to reach the server, so you need no public address and no webhook. Create a key under **Settings → API keys** in incident.io with the permission **View data**, and with **View on-call resources** too if you have webhooks or [send alerts there](#send-alerts-on):

```bash
kubectl create secret generic sartor-integrations -n sartor-system \
  --from-literal=SARTOR_INCIDENTIO_API_KEY="$INCIDENT_IO_API_KEY" \
  --from-literal=SARTOR_INCIDENTIO_SIGNING_SECRET="$INCIDENT_IO_SIGNING_SECRET"
```

```yaml
integrations:
  existingSecret: sartor-integrations
```

| Key | Default | What it does |
|---|---|---|
| `SARTOR_INCIDENTIO_POLL_INTERVAL` | `1m` | How often incidents are read, from `30s` to `1h`. `0` turns it off. Then the signing secret is needed. With [`integrations.existingSecret`](#integrations), Helm refuses an API key, interval `0`, and no signing secret |
| `SARTOR_INCIDENTIO_POLL_LOOKBACK` | `720h` | How long ago an incident can have changed last to be read the first time, from `1h` to `2160h` |

- **With both the API key and the signing secret**, Sartor reads incidents and receives webhooks. An install that has both already starts to read them with [the update to chart 0.3.19](upgrading.md#from-0318-to-0319). Set `SARTOR_INCIDENTIO_POLL_INTERVAL` to `0` if you don't want that.
- **Alerts** of incident.io only come with webhooks. Most installs get theirs from Alertmanager.
- The server has to reach `api.incident.io` on port 443.

The [documentation of Sartor](https://github.com/sartorproj/sartor/blob/main/docs/incident-io.md) has the rest, such as private incidents and limits.

### PagerDuty

It works like [incident.io](#incidentio), with a **Read-only API Key** as `SARTOR_PAGERDUTY_API_KEY`, a signing secret of webhooks as `SARTOR_PAGERDUTY_SIGNING_SECRET`, or both. If the address of your account has `eu` in it, also set `SARTOR_PAGERDUTY_REGION` to `eu`.

| Key | Default | What it does |
|---|---|---|
| `SARTOR_PAGERDUTY_POLL_INTERVAL` | `1m` | How often incidents are read, from `30s` to `1h`. `0` turns it off. Then the signing secret is needed. With [`integrations.existingSecret`](#integrations), Helm refuses an API key, interval `0`, and no signing secret |
| `SARTOR_PAGERDUTY_POLL_LOOKBACK` | `720h` | How long ago a change to an incident can be to be read the first time, from `1h` to `2160h` |

**An install that has both keys already** starts to read incidents with [the update to chart 0.3.19](upgrading.md#from-0318-to-0319). Set `SARTOR_PAGERDUTY_POLL_INTERVAL` to `0` if you don't want that. The [documentation of Sartor](https://github.com/sartorproj/sartor/blob/main/docs/pagerduty.md) has the rest.

### Send alerts on

Sartor can send the alerts of Alertmanager to incident.io or PagerDuty, with what it found out about them: the likely cause, changes, events and log lines. This is off without these keys, and apart from reading incidents, so the one works without the other. Connect Alertmanager first.

> [!WARNING]
> **This calls people,** and was tested with copies of both services, not with real accounts. Try it with a service that calls nobody, or with `…_SEVERITIES` and `…_MATCH`, before you take incident.io or PagerDuty out of the routes of Alertmanager. Until you do, people hear of each alert twice. Keep an alert that says when Sartor or Alertmanager is down, and that Alertmanager sends itself.

```bash
kubectl create secret generic sartor-integrations -n sartor-system \
  --from-literal=SARTOR_ALERTMANAGER_TOKEN="$ALERTMANAGER_TOKEN" \
  --from-literal=SARTOR_PAGERDUTY_FORWARD_ROUTING_KEY="$ROUTING_KEY" \
  --from-literal=SARTOR_PAGERDUTY_FORWARD_SEVERITIES=critical
```

| Key | Default | What it is |
|---|---|---|
| `SARTOR_INCIDENTIO_FORWARD_SOURCE_ID` | | The id of an alert source of the type **HTTP**, the last part of its address |
| `SARTOR_INCIDENTIO_FORWARD_TOKEN` | | The token of this alert source |
| `SARTOR_INCIDENTIO_FORWARD_API_KEY` | | A key with only **View data** and **View on-call resources**. With it, Sartor adds to an alert what it finds out later |
| `SARTOR_PAGERDUTY_FORWARD_ROUTING_KEY` | | The key of the integration **Events API v2** of a service, or of an event orchestration |
| `SARTOR_PAGERDUTY_FORWARD_REGION` | `us` | `eu` if the address of your account has `eu` in it |
| `…_FORWARD_SEVERITIES` | all | Only these, such as `critical,warning`. There are `critical`, `warning`, `info` and `unknown` |
| `…_FORWARD_MATCH` | all | Only alerts with these labels, such as `team="shop",env!="dev"`, as in Alertmanager |
| `…_FORWARD_LOG_LINES` | `10` | How many log lines are sent along, up to 50. `0` sends none |

- Names of workloads, labels, events and log lines go to that service. Sartor removes the secrets that it recognizes, which can't be all.
- For links to the alert in Sartor, set `server.publicUrl`.
- Alerts that fire already aren't sent when you turn it on. Those that are open there stay open when you turn it off.

The [documentation of Sartor](https://github.com/sartorproj/sartor/blob/main/docs/alert-enrichment.md) says how alerts are sent, and what to do when one doesn't arrive.

### Loki and ClickHouse for logs

**Alerts read these logs, and those of Datadog, when the [agent](server-and-agents.md#what-changed-and-logs-for-alerts) can't read a pod's logs itself**: there is no agent, its access to logs is off, or the pod is gone. The server then stores the lines for 7 days, encrypted if it has an encryption key. `agent.logs.namespaces` doesn't limit this: if the logs of a namespace must not be in Sartor, don't let the login for the service read them. You can test the connection in the UI under Integrations, Connections. With an [older image](server-and-agents.md#images) of your own choice, the server ignores the keys.

```bash
kubectl create secret generic sartor-integrations -n sartor-system \
  --from-literal=SARTOR_LOKI_URL=http://loki.monitoring.svc:3100 \
  --from-literal=SARTOR_LOKI_CLUSTER=example-cluster
```

```yaml
integrations:
  existingSecret: sartor-integrations
server:
  webhooks:
    allowedNetworks: ["10.96.12.34/32"]   # kubectl get service loki -n monitoring -o jsonpath='{.spec.clusterIP}'
```

- **In your cluster or network, the address needs `server.webhooks.allowedNetworks`.** Without it, the test says "The address isn't allowed". The exception also counts for webhooks, so name only the addresses that you need.
- Logs have to say from which cluster they are, with the name that it has in Sartor. If none does and all are from one cluster, set `SARTOR_LOKI_CLUSTER` or `SARTOR_CLICKHOUSE_CLUSTER` to its name, which is the value of `cluster.name` for this one.
- Helm doesn't notice when `SARTOR_LOKI_URL` or `SARTOR_CLICKHOUSE_URL` is missing. What is missing or wrong is under Integrations, Connections, and in the log of the server.

Which labels and columns are needed, and which rights: [Loki](https://github.com/sartorproj/sartor/blob/main/docs/loki.md), [ClickHouse](https://github.com/sartorproj/sartor/blob/main/docs/clickhouse-logs.md).

### Your own NetworkPolicies

The chart only has a NetworkPolicy for its PostgreSQL, and limits nothing else. If your namespace limits traffic, allow this for the pods of the server (`app.kubernetes.io/name: sartor-server`), next to what it needs already, such as DNS, the Kubernetes API, the database, the agents on port 8443 and your metrics:

| Direction | For | Allow |
|---|---|---|
| In | Alertmanager, and incident.io and PagerDuty with webhooks | Port 8080, from Alertmanager and from your ingress controller |
| Out | Slack | `slack.com`, port 443 |
| Out | Microsoft Teams | The host in the URL of your workflow, port 443 |
| Out | Datadog | `api.` and your site, such as `api.datadoghq.eu`, port 443 |
| Out | incident.io, with an API key or to send alerts there | `api.incident.io`, port 443 |
| Out | PagerDuty, with an API key | `api.pagerduty.com`, or `api.eu.pagerduty.com` with the region `eu`, port 443 |
| Out | PagerDuty, to send alerts there | `events.pagerduty.com`, or `events.eu.pagerduty.com` with the region `eu`, port 443 |
| Out | Services in your network or cluster that Sartor calls, such as a webhook receiver, Prometheus, Loki or ClickHouse | Their pods or addresses, and the port of the pod, not of the Service |

A NetworkPolicy can't name hosts, and the addresses of these services change. Allow port 443 to all public addresses, or use a network plugin that knows host names. Sartor doesn't use a proxy for them. The agent needs none of this: it only connects to the server, the Kubernetes API and the metrics in its cluster.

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

### Higher values in Git

When a request or limit is higher in Git than what is running, Sartor leaves it alone, because the cluster may just not have it yet. Where a cluster never follows Git, such values would stay forever. Turn the rule off there:

```yaml
atelier:
  spec:
    prSettings:
      keepHigherGitValues: false # true by default
```

With a server, this counts for all clusters. For only some of them, set `keepHigherGitValues` in the `settings` of a [policy](https://github.com/sartorproj/sartor/blob/main/docs/policies.md) instead. [Higher values in Git](https://github.com/sartorproj/sartor/blob/main/docs/configuration.md#higher-values-in-git) in sartor has the rules.

### GitLab

Needs an image newer than 0.3.0, such as the default, and GitLab 16.0 or later for a self-hosted one.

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

Sartor writes to the files of [HelmReleases](https://github.com/sartorproj/sartor/blob/main/docs/configuration.md#flux-helmrelease) and [Kustomizations](https://github.com/sartorproj/sartor/blob/main/docs/configuration.md#flux-kustomization), and shows in each Tailoring whether Flux or Argo CD [deploys the workload](https://github.com/sartorproj/sartor/blob/main/docs/configuration.md#who-deploys-a-workload). That needs no value and no permission.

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

A target such as 70% cpu is a percentage of the request, so with a lower request pods are added earlier. Sartor sizes requests with that in mind. It can also replace the percentage with the amount it stands for, in the same commit as the new requests: 70% of `500m` becomes a fixed `350m`. **This is off by default, and needs no value of the chart and no other permission.**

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

With a [server](server-and-agents.md), a policy sets it for many workloads:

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
- **It changes pull requests only with [write-back](installation.md#safe-defaults) on.** Otherwise the recommendation stays as it is.
- **The file of the autoscaler** is in `writeBack.autoscaler`, for a workload without a Tailoring in the `writeBack` of its override. Helm charts have to take the whole list of metrics, not only a percentage. When Sartor can't change a target, it says why in the same places.
- **To turn it off**, set `keep` before you revert a merged pull request. Otherwise Sartor proposes the same change again.

All rules are in [the documentation of Sartor](https://github.com/sartorproj/sartor/blob/main/docs/configuration.md#autoscalingpolicy).

## Target kinds

Besides Deployments, StatefulSets and DaemonSets, Sartor can size other resources that own pods. It changes the resource you own, not what an operator generates from it. Sartor has a preset for each of these, and all are on:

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

**Add your own definition** for another kind. The format is that of the presets in [`files/target-kinds`](../files/target-kinds):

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

`server.autoDiscover.enabled=true` lets the server scan all Deployments, StatefulSets, DaemonSets and [target kinds](#target-kinds), with or without a Tailoring, and serve what they could save on `/api/v2/discovery/workloads`. `/api/v2/discovery` has the totals, and `/api/v2/discovery/skipped` what it left out. It needs a server image newer than 0.3.0. A scan only reads, but sends about 13 queries per workload to the metrics backend.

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
