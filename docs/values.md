# Values

`values.schema.json` validates values. Unknown keys under chart-owned objects are rejected, so a typo such as `oomPatching.enable` fails instead of being ignored.

| Parameter | Description | Default |
|-----------|-------------|---------|
| `mode` | `controller`, `all-in-one`, `server` or `agent`, see [Server and agents](server-and-agents.md). Empty is `controller` | `""` |
| `cluster.name` | `--cluster-name`: name of this cluster in the database. Only with `all-in-one` and `server` | `local` |
| `postgresql.enabled` | Run PostgreSQL in the cluster, with `all-in-one` and `server` | `true` |
| `postgresql.image.*` | The official image, pinned by digest | `18.7-trixie` |
| `postgresql.auth.existingSecret` / `existingSecretKey` | Your own Secret with the password; empty generates one | `""` / `password` |
| `postgresql.storage.size` / `storageClassName` | Volume | `8Gi` / default class |
| `postgresql.backup.enabled` / `schedule` / `keep` | [Backup](server-and-agents.md#backup-and-restore) of the bundled database | `false` / `17 2 * * *` / `7` |
| `postgresql.backup.storage.existingClaim` / `size` / `storageClassName` | Volume for the backups, your own or a new one | `""` / `8Gi` / default class |
| `postgresql.networkPolicy.enabled` | Let only the server, the Jobs of the chart and the backup connect | `true` |
| `externalDatabase.existingSecret` / `existingSecretKey` | Secret with the URL of your own PostgreSQL, with `postgresql.enabled=false` | `""` / `url` |
| `externalDatabase.caSecret` | Secret with `ca.crt`, its certificate authority | `""` |
| `metrics.url` / `type` / `credentialsSecret` | [Metrics](configuration.md#metrics): creates the Atelier, or is for the agent with `mode=agent` | `""` / `prometheus` / `""` |
| `integrations.existingSecret` | Secret with environment variables of the server for [integrations](configuration.md#integrations), with `all-in-one` and `server` | `""` |
| `agent.server.addresses` | Addresses of the server, only with `mode=agent` | `[]` |
| `agent.server.caHash` | Hash of the certificate authority, if the Secret with the token has no `ca-hash` | `""` |
| `agent.server.tlsCASecret` | Secret with `ca.crt` for a `wss://` address | `""` |
| `agent.token` | The bootstrap token as a value, with `agent.server.caHash`. Only with `mode=agent` | `""` |
| `agent.tokenSecret` | Secret with `token` and `ca-hash`, only with `mode=agent` | `<fullname>-agent-token` |
| `agent.prometheus.url` / `credentialsSecret` / `insecureSkipVerify` | Metrics that the server asks for through the agent | `""` / `""` / `false` |
| `agent.clickhouse.config` / `credentialsSecret` | The same with [ClickHouse](server-and-agents.md#where-the-metrics-come-from) | `{}` / `""` |
| `agent.oomPatching.enabled` | `--enable-oom-patching` of the agent | `false` |
| `agent.collectNodes.enabled` | `--collect-nodes` of the agent, see [What keeps nodes running](server-and-agents.md#what-keeps-nodes-running) | `false` |
| `agent.collectNodes.clusterAutoscalerStatus.namespace` / `name` | The ConfigMap with the status of the Cluster Autoscaler | `kube-system` / `cluster-autoscaler-status` |
| `agent.drainNodes.enabled` | `--drain-nodes` of the agent, see [Emptying nodes](server-and-agents.md#emptying-nodes). Needs `agent.collectNodes.enabled` | `false` |
| `agent.apply.enabled` | [Changes without Git](server-and-agents.md#changes-without-git), after an approval, or automatically where a policy says so. Needs a cluster that can resize pods, by default from Kubernetes 1.33 | `false` |
| `agent.apply.namespaces` | `--apply-namespaces`: the only namespaces where the agent may change pods | `[]` |
| `agent.apply.maxDecreasePercent` | `--apply-max-decrease-percent`: how much less one change can give a container, from `0` to `90` | `50` |
| `agent.apply.floor` / `ceiling` | `--apply-floor` / `--apply-ceiling`: the least and the most a change can give a container, as `cpu` and `memory` | `{cpu: 10m, memory: 32Mi}` / `{}` |
| `agent.apply.readNodes` | Let the agent `list` all nodes and pods, to see if a node has room | `false` |
| `agent.forecast.enabled` | Lets KEDA [scale on a forecast](server-and-agents.md#scaling-on-a-forecast) (`--forecast-bind-address`) | `false` |
| `agent.forecast.address` | Address for the ScaledObjects, if it isn't that of the Service `sartor-forecast` | `""` |
| `agent.forecast.kedaNamespace` | Namespace of KEDA, whose pods may read the forecasts | `keda` |
| `agent.forecast.measurePodStarts` | Measure how long new pods take to be ready (`--measure-pod-starts`) | `false` |
| `agent.record.changes` / `config` | `--record-changes` / `--record-config` of the agent, see [What changed, and logs for alerts](server-and-agents.md#what-changed-and-logs-for-alerts) | `false` / `false` |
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
| `atelier.create` | Create the [Atelier](configuration.md#atelier), also without `metrics.url` | `false` |
| `atelier.name` / `atelier.spec` | Its name and spec | `default` / `{}` |
| `targetKinds.presets.<name>.enabled` | Use a preset of [target kinds](configuration.md#target-kinds), and grant read access to its kinds | `true` |
| `targetKinds.definitions` | Your own definitions (`--target-kinds-config`) | `[]` |
| `argocd.enabled` | Let the controller read Argo CD Applications | `false` |
| `flux.enabled` | Read the HelmReleases and Kustomizations of [Flux](configuration.md#flux): grants `get`, and sets `spec.flux.enabled` in the Atelier | `false` |
| `server.enabled` | Deploy the API server. Always on with `mode=all-in-one` and `server` | `false` |
| `server.apiKeySecretName` | Secret with API keys (release namespace), in entries named `api-key` or `key-*`. Every key in it has the role `admin` and never expires. Without it the API is unauthenticated; `""` turns authentication off. See [API keys](sign-in.md#api-keys). | `sartor-api-keys` |
| `server.cors` | `--enable-cors` | `false` |
| `server.autoDiscover.enabled` | `--auto-discover`, see [Discovery](configuration.md#discovery) | `false` |
| `server.autoDiscover.interval` | `--auto-discover-interval` (Go duration, at least `5m`) | `6h` |
| `server.autoDiscover.namespaces` | `--auto-discover-namespaces`; empty scans all | `[]` |
| `server.autoDiscover.cluster` | `--auto-discover-cluster` | `""` |
| `server.autoDiscover.readNodes` | `--auto-discover-read-nodes`: `list` nodes for the machine types of [GPU](configuration.md#gpus) nodes | `false` |
| `server.publicUrl` | `--public-url`: address of the UI for links in messages about alerts. Empty uses `server.auth.publicURL`, if set. Only with `mode=all-in-one` and `server` | `""` |
| `server.analysisInterval` | `--analysis-interval` (Go duration), only with `mode=all-in-one` and `server` | `6h` |
| `server.gitWriteback.enabled` | `--enable-git-writeback` of the server: [pull requests](server-and-agents.md#pull-requests) for all clusters with an agent, and also needed for [changes without Git](server-and-agents.md#changes-without-git). Only with `mode=all-in-one` and `server` | `false` |
| `server.gitWriteback.prCheckInterval` | `--pr-check-interval` (Go duration, at least `1m`); empty uses the server's `5m` | `""` |
| `server.agents.addresses` | `--agent-server-addresses`: shown to those who add a cluster with the API | `[]` |
| `server.agents.caSecret` | Your own [certificate authority](server-and-agents.md#the-certificate-authority) for agents | `""` |
| `server.agents.service.type` / `port` / `annotations` | Service for agents that connect directly | `ClusterIP` / `8443` / `{}` |
| `server.webhooks.encryptionKey.existingSecret` / `existingSecretKey` | Existing Secret for `SARTOR_ENCRYPTION_KEY`, see [The encryption key of webhooks](server-and-agents.md#the-encryption-key-of-webhooks). Empty generates one | `""` / `key` |
| `server.webhooks.allowedNetworks` / `deniedNetworks` | `--webhook-allowed-networks` / `--webhook-denied-networks` | `[]` / `[]` |
| `server.auth.enabled` | [Sign-in](sign-in.md#sign-in) with an identity provider, only with `mode=all-in-one` and `server` | `false` |
| `server.auth.publicURL` | Address where people open the UI | `""` |
| `server.auth.existingSecret` | Secret with the client secrets or SAML metadata, `cookie-key` and, only when it is needed, `recovery-key` | `""` |
| `server.auth.caSecret` | Secret with `ca.crt`, a private certificate authority of an identity provider | `""` |
| `server.auth.adminGroup.provider` / `id` | The group whose members are always admins | `""` / `""` |
| `server.auth.providers` | Identity providers: `id`, `issuer` and `clientID`, and optionally `name`, `clientSecretKey` (`<id>-client-secret`), `scopes` (`[profile, email]`), `subjectClaim` (`sub`) and `groupsClaim` (`groups`) | `[]` |
| `server.auth.providers[].type` | `oidc` or [`saml`](sign-in.md#saml). With `saml`, there is no `clientID`, `clientSecretKey`, `scopes` and `subjectClaim` | `oidc` |
| `server.auth.providers[].saml.metadataKey` / `subjectAttribute` | Key in `existingSecret` with the metadata of the provider, and the attribute that says who somebody is. Empty uses `<id>-saml-metadata.xml` and the persistent NameID | `""` / `""` |
| `server.auth.mcp.provider` | The `id` of the provider where [MCP clients](sign-in.md#mcp-clients) sign in. Empty turns it off | `""` |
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
| `ui.apiKey.generate` | [Create a key](sign-in.md#the-key-of-the-ui) and renew it, with `mode=all-in-one` and `server` and without the two above. `false` also revokes those created before | `true` |
| `ui.maxRole` | `SARTOR_MAX_ROLE` (`viewer`, `operator` or `admin`) with `mode=all-in-one` and `server`. Everyone who can open the UI gets this role. Above `viewer`, it needs a key of your own. Not used with [sign-in](sign-in.md#sign-in) | `viewer` |
| `ui.ingress.*` | UI Ingress | disabled |

See [`values.yaml`](../values.yaml) for every option.

## UI

The `sartor-ui` image is nginx-unprivileged and serves the app plus a same-origin `/api/` proxy to the server. Its pod runs with:

- UID 101 and `runAsNonRoot` (any non-root UID works);
- a read-only root filesystem, with an emptyDir mounted at `/tmp`;
- all capabilities dropped.

- **API URL.** `SARTOR_API_URL` is a plain env value on the UI Deployment. The image has no default and answers 502 on `/api/` until the upstream resolves. It defaults to the fully qualified server Service, `http://<fullname>-server.<namespace>.svc.<clusterDomain>:<server.service.port>`, because nginx's runtime resolver skips DNS search domains. Set `clusterDomain` if your cluster doesn't use `cluster.local`, or `ui.apiUrl` to override the URL. Changing it rolls the pod.
- **API key.** `SARTOR_API_KEY` comes from a Secret through `secretKeyRef`. With `mode=all-in-one` and `server`, the chart [creates it](sign-in.md#the-key-of-the-ui) unless you set one:
  - `ui.apiKey.existingSecret` and `ui.apiKey.existingSecretKey` reference your own Secret (preferred);
  - `ui.apiKey.value` makes the chart create one. A `checksum/secret` pod annotation rolls the pod when the value changes.
- **Access control.** With [sign-in](sign-in.md#sign-in), everybody has their own rights and the UI sends no key. Without it, deploy the UI on a private network or behind an authenticating proxy; the server-side key proxy gives the API to anyone who can reach the UI. **Never expose it publicly**, and never expose the server's own Ingress publicly either. With `mode=all-in-one` and `server`, don't give it a key from `server.apiKeySecretName`: those are always `admin`.
