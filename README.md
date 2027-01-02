# Sartor Helm Chart

[![CI](https://github.com/sartorproj/sartorproj-helm/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/sartorproj/sartorproj-helm/actions/workflows/ci.yml)
[![Upgrades and features](https://github.com/sartorproj/sartorproj-helm/actions/workflows/install.yml/badge.svg?branch=main)](https://github.com/sartorproj/sartorproj-helm/actions/workflows/install.yml)
[![License](https://img.shields.io/github/license/sartorproj/sartorproj-helm)](LICENSE)

Helm chart for [Sartor](https://github.com/sartorproj/sartor), which recommends CPU and memory requests for Kubernetes workloads from their real usage, and can open pull requests with them on GitHub or GitLab. The chart installs it for one cluster, or as a server with agents in many clusters. **A default install only recommends:** it changes no workload and writes nothing to Git. [Each of these is a value of its own](docs/installation.md#safe-defaults).

## Quick start

You need Helm 3.8 or later and the address of your metrics, in Prometheus or VictoriaMetrics. This installs the server, a database, the agent for this cluster and the UI, and shows what every workload could save. It only reads:

```bash
helm install sartor oci://ghcr.io/sartorproj/charts/sartor --version 0.3.19 -n sartor-system --create-namespace --wait \
  --set mode=all-in-one \
  --set metrics.url=http://prometheus.monitoring.svc:9090 \
  --set server.autoDiscover.enabled=true \
  --set ui.enabled=true
```

The images are for amd64 and arm64 nodes. [All of them are one build of Sartor](docs/server-and-agents.md#images), so you don't need to set tags.

**See the result** at <http://localhost:5173>. The first recommendations are there about a minute after the install:

```bash
kubectl port-forward -n sartor-system svc/sartor-ui 5173
```

The UI has its own [API key](docs/sign-in.md#the-key-of-the-ui), which can only read and is renewed by itself. **Everyone who can open the UI can read what it shows**, so don't expose it publicly.

**Without the UI,** leave out `ui.enabled` and use the API:

```bash
KEY=$(kubectl exec -n sartor-system deploy/sartor-server -- /server keys create --name me --role viewer)
kubectl port-forward -n sartor-system svc/sartor-server 8080 &
curl --retry 5 --retry-connrefused -H "Authorization: Bearer $KEY" localhost:8080/api/v2/discovery/workloads
```

**Then, as you need it:** [more clusters](docs/server-and-agents.md#another-cluster), [pull requests](docs/server-and-agents.md#pull-requests), [sign-in](docs/sign-in.md#sign-in), [integrations](docs/configuration.md#integrations), [Argo CD](docs/installation.md#argo-cd).

## Choose a mode

| `mode` | Installs | For |
|--------|----------|-----|
| empty or `controller` | Controller, and optionally the API server and the UI | One cluster, without a database |
| `all-in-one` | API server, PostgreSQL and agent | One cluster, or the first of several |
| `server` | API server and PostgreSQL | A cluster that only runs the server |
| `agent` | Agent | Each further cluster |

Without `mode`, the chart installs the controller. It sizes the workloads that have a Tailoring:

```bash
helm install sartor oci://ghcr.io/sartorproj/charts/sartor --version 0.3.19 -n sartor-system --create-namespace --wait
```

### Images

By default, the controller, the server, the agent and the UI have the same build of [Sartor](https://github.com/sartorproj/sartor), the one that the chart is tested with. To use another, set the same tag for all that you run, always with quotes in YAML. [Which build has what](docs/server-and-agents.md#images).

## Common tasks

### Another cluster

Create a token on the cluster of the server, and install the chart with `mode=agent` on the other one. The agent opens the connection itself, so the other cluster needs no open port. [The commands](docs/server-and-agents.md#another-cluster).

### From the controller to the server

The server takes over the last recommendations, the history and the open pull requests from the controller. The CRDs, the Tailorings and the Atelier stay. [Step by step](docs/server-and-agents.md#from-the-controller-to-the-server).

### Argo CD

It needs no values of its own. Use the sync option `ServerSideApply=true`, because the CRDs are large, and back up the two Secrets that the chart creates. [What is different](docs/installation.md#argo-cd).

### Upgrading

Read [what to do for each version](docs/upgrading.md) in between. With [0.3.19](docs/upgrading.md#from-0318-to-0319), polling for incident.io and PagerDuty starts after the upgrade when the Secret already has both an API key and a signing secret. With 0.3.18, [update the agents of other clusters too](docs/upgrading.md#from-0317-to-0318), and alerts read logs from Datadog if it is connected. With 0.3.17, [the default images changed](docs/upgrading.md#from-0316-to-0317).

### Uninstall

```bash
helm uninstall sartor -n sartor-system --wait
```

This keeps the database, its password and some other Secrets for a new install. [How to delete those too](docs/installation.md#uninstall).

## Documentation

- **[Installation](docs/installation.md):** [safe defaults](docs/installation.md#safe-defaults), [install](docs/installation.md#install), [Argo CD](docs/installation.md#argo-cd), [RBAC](docs/installation.md#rbac), [metrics of the controller](docs/installation.md#metrics-of-the-controller), [CRDs](docs/installation.md#crds), [uninstall](docs/installation.md#uninstall)
- **[Upgrading](docs/upgrading.md):** what to do for each version
- **[Configuration](docs/configuration.md):** [metrics](docs/configuration.md#metrics), [integrations](docs/configuration.md#integrations), [Atelier](docs/configuration.md#atelier), [GitLab](docs/configuration.md#gitlab), [ClickHouse and prices](docs/configuration.md#clickhouse-and-prices), [Flux](docs/configuration.md#flux), [HPAs and KEDA](docs/configuration.md#hpas-and-keda), [target kinds](docs/configuration.md#target-kinds), [discovery](docs/configuration.md#discovery), [GPUs](docs/configuration.md#gpus)
- **[Server and agents](docs/server-and-agents.md):** [images](docs/server-and-agents.md#images), [another cluster](docs/server-and-agents.md#another-cluster), [pull requests](docs/server-and-agents.md#pull-requests), [approvals](docs/server-and-agents.md#approvals), [what keeps nodes running](docs/server-and-agents.md#what-keeps-nodes-running), [scaling on a forecast](docs/server-and-agents.md#scaling-on-a-forecast), [changes without Git](docs/server-and-agents.md#changes-without-git), [what changed, and logs for alerts](docs/server-and-agents.md#what-changed-and-logs-for-alerts), [from the controller to the server](docs/server-and-agents.md#from-the-controller-to-the-server), [external database](docs/server-and-agents.md#external-database), [permissions](docs/server-and-agents.md#permissions)
- **Keep it running:** [backup and restore](docs/server-and-agents.md#backup-and-restore), [a lost or changed password](docs/server-and-agents.md#a-lost-or-changed-password), [the encryption key of webhooks](docs/server-and-agents.md#the-encryption-key-of-webhooks), [the certificate authority](docs/server-and-agents.md#the-certificate-authority)
- **[API keys and sign-in](docs/sign-in.md):** [API keys](docs/sign-in.md#api-keys), [the key of the UI](docs/sign-in.md#the-key-of-the-ui), [sign-in](docs/sign-in.md#sign-in) with OpenID Connect, [SAML](docs/sign-in.md#saml), [people and groups over SCIM](docs/sign-in.md#people-and-groups-over-scim), [MCP clients](docs/sign-in.md#mcp-clients), [when nobody can sign in as admin](docs/sign-in.md#when-nobody-can-sign-in-as-admin)
- **[Values](docs/values.md):** the most important ones in a table. [`values.yaml`](values.yaml) has all

Sartor itself is described in [its own documentation](https://github.com/sartorproj/sartor#documentation).

## Contributing

[Development](docs/development.md) describes the checks and how a version is published. Report bugs in the [issues](https://github.com/sartorproj/sartorproj-helm/issues).

## License

Apache License 2.0. See [LICENSE](LICENSE).
