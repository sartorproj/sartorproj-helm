# Server and agents

| `mode` | Installs | For |
|--------|----------|-----|
| empty or `controller` | The [controller](installation.md) | One cluster, without a database |
| `all-in-one` | API server, PostgreSQL and agent | One cluster, or the first of several |
| `server` | API server and PostgreSQL | A cluster that only runs the server |
| `agent` | Agent | Each further cluster |

An agent sends the server what it needs to know about the workloads of its cluster, over a connection that it opens itself. The database keeps the history of recommendations and changes for 400 days, and API keys with roles. **The server analyses the Tailorings of all clusters with an agent**, every `server.analysisInterval` (`6h`), and the agent writes a short form of the result into `status.summary` of each. The controller doesn't run in these modes.

**By default it only recommends.** Turn on [pull requests](#pull-requests), [changes without Git](#changes-without-git) and `agent.oomPatching.enabled` separately. The values of the controller for this, `controller.gitWriteback.enabled` and `controller.oomPatching.enabled`, have to be off.

If the controller runs in your cluster now, see [From the controller to the server](#from-the-controller-to-the-server).

## Images

**All images have the same build by default**, the one in `appVersion` of `Chart.yaml`, and it has all that these pages describe. No release of Sartor has the modes yet. With an older build of your own choice, this is what works:

| You use | Server and agent from commit |
|---|---|
| The modes, without what is below | `51b994d` |
| [What keeps nodes running](#what-keeps-nodes-running), `agent.collectNodes.enabled` | `8c71bf4` |
| [Emptying nodes](#emptying-nodes), `agent.drainNodes.enabled` | `SARTOR_COMMIT` |
| [Forecasts](#scaling-on-a-forecast) that are only shown, and `agent.forecast.measurePodStarts` | `3183539` |
| [Changes without Git](#changes-without-git), `agent.apply.enabled` | `c1ff3ae`. On Kubernetes before 1.36, or with `applyAutomatically`, `bc09a48` |
| The [key of the UI](sign-in.md#the-key-of-the-ui) that the chart creates, or [Argo CD](installation.md#argo-cd) without Secrets of your own | `169b3ff`. With an older one, use your own Secrets |
| [Sign-in](sign-in.md#sign-in) with OIDC | `dc9580a`. The chart checks it |
| [Approvals](#approvals) of changes | `b3b3694`, and sign-in |
| Sign-in with [SCIM](sign-in.md#people-and-groups-over-scim) or for [MCP clients](sign-in.md#mcp-clients) | `efe506e`. The chart checks it |
| Sign-in with [SAML](sign-in.md#saml) | `6d8e6e5`. The chart checks it |
| [Forecasts](#scaling-on-a-forecast) that KEDA uses, `agent.forecast.enabled` | `c1ff3ae` |
| [Integrations](configuration.md#integrations), `server.publicUrl`, [what changed, and logs for alerts](#what-changed-and-logs-for-alerts), [Datadog](configuration.md#datadog) | `c1ff3ae` |
| [incident.io](configuration.md#incidentio) with only an API key | `bc09a48` |
| [PagerDuty](configuration.md#pagerduty) with only an API key | `bc09a48` |
| [Loki and ClickHouse for logs](configuration.md#loki-and-clickhouse-for-logs) | `d8b924b`. For alerts that read them, or the logs of Datadog, `13a4efd` |

```yaml
mode: all-in-one
cluster:
  name: production   # how this cluster is called in the database
```

To use another build, set `server.image.tag`, `agent.image.tag` and `ui.image.tag` to the same commit. The UI needs the API v2 of the server, which releases up to 0.3.0 don't have, so the chart refuses the two together. Keep quotes around the tags: without them, a tag of only digits, as some commit ids are, becomes another number. In these modes, the chart refuses release tags up to 0.3.0. For other tags and digests it starts the server image once, in a Job that runs before anything is installed or upgraded. With an older image, also one that can't open pull requests yet, that Job fails and Helm stops with `pre-upgrade hooks failed` or `pre-install hooks failed`. Its log says `flag provided but not defined`:

```bash
kubectl logs -n sartor-system job/sartor-prepare -c check-image
```

If this container succeeded, look at `-c check-commands`: the image is then too old only for the key of the UI or for Secrets made by the Job.

**Going back to an older image** works with the same database, but [make a backup](#backup-and-restore) before each upgrade anyway. In a test, the servers of `5fe83c4` and `8c71bf4` started and answered on a database that `169b3ff` had set up. Until you upgrade again:

- API keys limited to namespaces, or to clusters by a pattern such as `prod-*`, lose access: they see nothing.
- Access rules don't count. Everyone has only the role of their key.

Also turn off what the older image doesn't know, by the table above. If a later version changes the database so that an older server can't use it, that server doesn't start, and its log says `this server is too old for the database`.

Choose `cluster.name` before you install. With another name later, the history starts again under that name.

## This cluster

With `all-in-one`, a Job registers the cluster after the install, and the agent connects within about three minutes:

```bash
kubectl exec -n sartor-system deploy/sartor-server -- /server clusters list
```

- The Job runs again on each upgrade, and changes nothing if the cluster is registered.
- **To keep a cluster out, use `clusters revoke NAME`.** After `clusters remove NAME`, the next upgrade registers it again.
- If the Job fails, Helm says `post-install hooks failed`. `kubectl logs -n sartor-system job/sartor-setup` has the reason.

## Another cluster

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
   helm install sartor oci://ghcr.io/sartorproj/charts/sartor --version 0.3.19 -n sartor-system --create-namespace --wait \
     --set mode=agent \
     --set 'agent.server.addresses={grpcs://sartor.example.com:8443}' \
     --set agent.token="$(cat token)" --set agent.server.caHash="$(cat ca-hash)" \
     --set metrics.url=http://prometheus.monitoring.svc:9090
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
     server:
       addresses: ["grpcs://sartor.example.com:8443"]   # several are tried in this order
   ```

The Secret is only needed until the cluster is registered. The agent then has a certificate of its own in the Secret `<fullname>-agent-identity`, and renews it.

- For a `wss://` address with a private certificate authority, set `agent.server.tlsCASecret` to a Secret with `ca.crt`.
- `metrics.url`, or `agent.prometheus` and `agent.clickhouse` with more settings, lets the server read the metrics of that cluster [through the agent](#where-the-metrics-come-from).
- You can also add clusters with the API (`POST /api/v2/clusters`). It returns the commands for step 3, with the addresses in `server.agents.addresses`.
- A cluster has one agent. More replicas are standbys.

## Recommendations

The server needs an [Atelier](configuration.md#atelier) in its own cluster. Its settings apply to all clusters.

- **Results** are in the UI and the API, and in short form in `status.summary` of the Tailoring. Without [pull requests](#pull-requests), `applicable` in the API is `false` with the reason `recommendOnly`.
- **A new Tailoring** is analysed within 10 minutes, so that many new ones don't query the metrics at once. An edited one keeps its result until its next analysis, at most `server.analysisInterval` later. Only another target counts at once.
- **[Policies and overrides](https://github.com/sartorproj/sartor/blob/main/docs/policies.md)** set how many workloads are sized, and are managed with the API. The server also analyses the workloads that a policy selects and that have no Tailoring.
- **Other workloads without a Tailoring** are missing in the UI and the API unless you turn on [discovery](configuration.md#discovery) with `server.autoDiscover.enabled=true`. It is off by default.
- **If an analysis fails**, for example because the metrics can't be read, the last result stays. The reason is in the condition `Analyzed` of the workload in the API, not in `clusters list`.

## Pull requests

```yaml
server:
  gitWriteback:
    enabled: true
```

The server then opens pull requests, or merge requests on [GitLab](configuration.md#gitlab), for **all** clusters with an agent. The provider and its token come from the Atelier in the cluster of the server. The repository and the file come from each Tailoring, or for a workload without one from `writeBack` in its override. The agents know nothing about Git.

- **To leave out some workloads or clusters**, use a policy with `"mode": "recommend"`, `spec.paused`, or the annotation `sartor.sartorproj.io/write-back: disabled` on the workload or its namespace. [Who may write to Git](https://github.com/sartorproj/sartor/blob/main/docs/policies.md#who-may-write-to-git) in sartor has the rules.
- **The state** of each pull request is in the API under `/api/v2/changes`, up to whether the workload behaves well afterwards.
- `server.extraArgs: ["--mcp-allow-writes"]` also lets MCP clients with the role `operator` open them. The chart refuses it while `server.gitWriteback.enabled` is off.
- **[Changes without Git](#changes-without-git) need `server.gitWriteback.enabled` too**, also when no Git provider is set up. Despite its name, it lets the server make changes at all.

## Changes without Git

An agent can change the CPU and memory of pods itself, without a pull request and without a restart, after somebody has approved the change or where a policy allows it without an approval. **This is off by default,** and while it's off, the agent has no permission to change a pod. In the release that runs the agent of the cluster:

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

- **A cluster that can resize pods,** by default from Kubernetes 1.33. The agent asks the cluster, and the page of the cluster in the UI says what it found. On an older one the chart installs too, and the agent changes nothing: what Sartor would have applied automatically goes to Git as before, and other changes say what is missing.
- **For new pods to start with the values, `MutatingAdmissionPolicy` in `admissionregistration.k8s.io/v1`,** by default from Kubernetes 1.36. Without it, the agent changes each new pod once it has started, and can't give pods less memory. [What the cluster has to support](https://github.com/sartorproj/sartor/blob/main/docs/agent.md#what-the-cluster-has-to-support) in sartor has the details. If you render the chart without a cluster, pass its version with `--kube-version`: the chart then adds the admission policy from 1.36 on. **After you update a cluster to 1.36, run `helm upgrade` again.** Until then the agent changes nothing, because the admission policy is missing.
- **[Sign-in](sign-in.md#sign-in), and somebody who may approve:** a person with the role `approver` or `admin` for these namespaces. With `mode=agent` the chart can't see the settings of the server, so check there that sign-in and `server.gitWriteback.enabled` are on.
- **A policy with `"applyWith": "agent"`** for the workloads. Without one, nothing is changed. [Changes without Git](https://github.com/sartorproj/sartor/blob/main/docs/policies.md#changes-without-git) in sartor has an example. With [`applyAutomatically`](https://github.com/sartorproj/sartor/blob/main/docs/policies.md#without-an-approval) in it too, nobody has to approve what Sartor recommends. That is off by default.
- **The namespaces have to exist** before every install and upgrade. Before you delete one, remove it from the list and upgrade. Otherwise every later upgrade fails with `namespaces "shop" not found`, also one that is about something else.

It needs no Git provider and no token. With `mode=server`, `metrics.url` and only agents of other clusters that make such changes, the chart can't know that and asks for the token of a Git provider. Set `atelier.spec.gitProvider.secretRef.name=sartor-git` then. The Secret doesn't have to exist until you want pull requests.

**What changes for you as an operator:**

- **Git and the cluster differ.** The Deployment, StatefulSet or DaemonSet is never edited, so Argo CD and Flux show no difference. `kubectl get pod` shows other values than the workload. If the workload gets other values, for example from Git, those win.
- **The chart installs an admission policy** where the cluster supports it, `sartor-applied-resources`. It gives new pods in these namespaces the approved values, also while the agent and the server are away. If the policy fails, pods start with the values of their workload. There is one for each cluster, so only one release in a cluster can turn this on. Don't edit it or its binding: the agent changes nothing while they differ from those in the chart. An upgrade alone may not repair them. Delete both, and then run `helm upgrade` with your values again. Until then, new pods get the values of their workload:

  ```bash
  kubectl delete mutatingadmissionpolicy,mutatingadmissionpolicybinding sartor-applied-resources
  ```

- **The agent gets new permissions,** see below. It changes CPU and memory only within its own limits, `maxDecreasePercent`, `floor` and `ceiling`, whatever the server says. It has to trust the server that somebody approved, or that a policy allows the change without that. So only name namespaces where you would accept wrong values within these limits.
- **It undoes a change by itself** when pods get worse, without asking again.
- **Each of these namespaces gets an object `AppliedResources`** with the name `applied`. It shows what was changed, and why some pods don't have the values yet: `kubectl get appliedresources applied -n shop -o yaml`.

| Permission of the agent | Where |
|---|---|
| `list` pods and events, and `patch` `pods/resize`, which accepts nothing but CPU and memory | only `agent.apply.namespaces` |
| `create`, `get` and `update` its `AppliedResources` | only `agent.apply.namespaces` |
| `list` and `watch` `AppliedResources`, and `get` the admission policy and its binding | the whole cluster |
| `list` nodes and pods, only with `agent.apply.readNodes=true` | the whole cluster |

**Room on the nodes.** To give running pods more, the agent has to know if their node has room, and for that it must be able to list all nodes and pods. That is wider than the rest, so it's a separate setting, `agent.apply.readNodes`. `agent.collectNodes.enabled` grants the same. Without it, the agent only tries up to Kubernetes 1.37, and takes the values back if there is no room. From Kubernetes 1.38 on, without `readNodes`, no pod can try such a change, so new pods don't get it either, and it fails after an hour. Set `agent.apply.readNodes=true`. The notice `NodesNotReadable` in the UI and in `AppliedResources` says so.

**To stop at once** in a namespace, also when the server or the agent is away:

```bash
kubectl patch appliedresources applied -n shop --type merge -p '{"stopped":true,"stoppedBy":null}'
```

New pods then get the values of their workload again. Running pods keep what they have. The agent changes nothing more there and undoes nothing, until you set `stopped` back to `false`. In the UI, people with the role `operator`, `approver` or `admin` can also stop or pause a namespace or a cluster.

### Turning changes without Git off

1. Delete the policies with `"applyWith": "agent"`, so that nobody is asked for new changes.
2. Undo the changes that you don't want to keep, in the UI or with the API. Running pods get the values of their workload back, as far as that works without a restart.
3. **Wait until each undo has finished:** the change is then `Undone`, in the UI and in `AppliedResources`. The next step takes away the permissions that an undo needs. While the changes of a namespace or cluster are stopped, an undo waits, so let them go on first. The agent also has to be connected.
4. Set `agent.apply.enabled=false`. This removes the admission policy and the permissions. With `mode=all-in-one` and no Git provider, **set `server.gitWriteback.enabled=false` too**, in the same upgrade. Otherwise the chart asks for the token that pull requests need, and refuses the upgrade, so everything stays on. If agents of other clusters still make such changes, leave `server.gitWriteback.enabled` on and set `atelier.spec.gitProvider.secretRef.name=sartor-git` instead.

Without an undo, running pods keep the changed values until they are replaced, and new pods get those of their workload. The objects `AppliedResources` stay, also after an uninstall. If you turn this on again, new pods get the values of the changes in them that you haven't undone. To start from nothing, delete them while it's off: `kubectl delete appliedresources applied -n shop`.

When you remove one namespace from the list, the same is true for that namespace, so undo its changes first.

### Approvals

With [sign-in](sign-in.md#sign-in), a policy can require that a person approves each change before the server writes it to Git. Somebody with the role `approver` or `admin` does that in the UI, and nobody can approve what they asked for themselves:

```bash
curl --fail-with-body -X PUT -H "Authorization: Bearer $SARTOR_API_KEY" -H "Content-Type: application/json" \
  https://sartor.example.com/api/v2/policies/approvals -d '{
    "priority": 100, "scope": {"include": [{"clusters": ["production"]}]},
    "guardrails": {"approval": {"required": true}}}'
```

- It counts for all pull requests of the server, but not for those of `mode=controller`.
- **If you turn sign-in off,** nothing is lost, but these changes wait until it is on again or the policy is gone.
- [Approvals](https://github.com/sartorproj/sartor/blob/main/docs/policies.md#approvals) in sartor has the rules.

## What keeps nodes running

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

## Emptying nodes

Sartor can empty a node whose pods fit elsewhere, so that Karpenter or the Cluster Autoscaler removes it: it cordons the node and evicts its pods, one after the other. It respects every PodDisruptionBudget, and never deletes a pod or a node.

```yaml
agent:
  collectNodes:
    enabled: true
  drainNodes:
    enabled: true
```

**That alone changes nothing.** An admin also has to turn it on for the cluster, in the UI under *Nodes, Emptying* or in the API. Begin with the dry run there, which shows the exact plan. After that, somebody who can [sign in](sign-in.md#sign-in) has to approve each plan.

With this setting, the agent can `patch` nodes and create `pods/eviction` in the whole cluster, and use the Lease `sartor-consolidation` in `kube-system`. Kubernetes can't limit `patch` to the cordon. Without the setting, it has none of this.

**Before you turn it off or uninstall the release**, set the mode of the cluster to `off`, and wait until nothing runs. Otherwise a node can stay cordoned, because the agent can't uncordon it without the permissions. `kubectl get nodes -l sartor.sartorproj.io/drain` lists such nodes, and `kubectl uncordon` ends it.

[Emptying nodes](https://github.com/sartorproj/sartor/blob/main/docs/consolidation.md#emptying-nodes) in sartor has the rules, what keeps a node, and what rolling back does: evicted pods can't be put back.

## What changed, and logs for alerts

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

## Scaling on a forecast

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

### Turning forecasts off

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

## From the controller to the server

The server takes over what the controller knows from the status of each Tailoring: the last recommendation, the daily history, open pull requests, `sartor-ignore` and cooldowns. **Open pull requests don't have to be merged or closed before.** The CRDs, the Tailorings and the Atelier stay.

1. **Before.** Check that the controller of this release has `controller.leaderElection.enabled=true`, the default, and that [no other controller](#never-a-controller-and-an-agent-in-the-same-cluster) runs. If the UI is on, remove a key from `server.apiKeySecretName` from `ui.apiKey`, so that the UI gets [its own](sign-in.md#the-key-of-the-ui).

2. **Change the mode, still without pull requests:**

   ```yaml
   mode: all-in-one
   cluster:
     name: production              # can't be changed later without losing the history
   controller:
     gitWriteback: {enabled: false}
     oomPatching: {enabled: false}
   agent:
     oomPatching: {enabled: false}  # true if controller.oomPatching.enabled was true
   postgresql:
     backup: {enabled: true}
   ```

   ```bash
   helm upgrade sartor oci://ghcr.io/sartorproj/charts/sartor --version 0.3.19 -n sartor-system -f values.yaml --wait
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

4. **Look at the recommendations**, in the UI or the API. The API doesn't answer without a key any more, so give your clients an [API key](sign-in.md#api-keys). The UI creates its own.

5. **Turn pull requests on** with `server.gitWriteback.enabled=true`, if the controller opened them before. Before the first one for a Tailoring, the server compares what it knows with Git. In this cluster, the branches keep the names that the controller gave them.

**Further clusters** that have a controller: [connect](#another-cluster) them with `mode: agent` in the release that has the controller now, and otherwise in the same way. With `server.gitWriteback.enabled=true`, the server opens pull requests for a new cluster as soon as it has taken over. To look first, create a policy with `"mode": "recommend"` for that cluster and delete it later.

## Back to the controller

1. **Stop the writes of the server:** upgrade with `server.gitWriteback.enabled=false`, and wait until the new pod is ready. Otherwise, the server and the controller could both write for a moment.
2. **Look at the open pull requests:**
   - The controller finds those on branches such as `sartor/<namespace>/<name>`. It doesn't know those whose branch names the cluster, which the server uses in clusters that never had a controller. Merge or close them, or the controller opens others next to them.
   - What you closed with `sartor-ignore` while the server was in charge isn't ignored any more. Set `spec.paused: true` in these Tailorings.
   - Workloads that only have a policy or an override are not analysed any more. The controller needs a Tailoring.
3. **Set `mode: controller`**, and `controller.gitWriteback.enabled` and `controller.oomPatching.enabled` as they were before. With [sign-in](sign-in.md#sign-in), also set `server.auth.enabled=false`: nobody can sign in without a database, so the chart refuses it. **Limit who can reach the UI and the server first.** Your other settings can stay. In a cluster with `mode: agent`, remove the release with the agent if the controller has its own.

The controller goes on with the history and the pull requests in the status, and analyses everything within about 10 minutes. What the server did in between is only in its database, which [stays](installation.md#uninstall). You can change to the server again at any time in the same way; it then adds what the controller did.

## Never a controller and an agent in the same cluster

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

## Where the metrics come from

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

**ClickHouse through the agent.** `config` has the fields of `metricsSource.clickhouse` in an [Atelier](configuration.md#clickhouse-and-prices), except `secretRef`. If several clusters write to the same tables, set `clusterAttribute`, and `cluster` to the value for this one:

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

## The certificate authority

It signs the certificates of the server and the agents. A Job creates it before the first install, in the Secret `<fullname>-agent-ca`, and never replaces it. **Back this Secret up:** with another authority, every agent has to register again. For your own, create a Secret of the type `kubernetes.io/tls` and set `server.agents.caSecret`.

## The bundled PostgreSQL

It is one pod with the official image, pinned by digest, and a volume of 8 GiB (`postgresql.storage`). It meets the Pod Security Standard `restricted`. Only the server and the Jobs of the chart can connect to it, if your network plugin supports network policies. The connection isn't encrypted; use an [external database](#external-database) if you need that.

- **It isn't highly available**, and has no backup unless you [turn it on](#backup-and-restore). While it is down, the API answers with errors and agents can't connect.
- **Password.** The chart generates one and keeps it across upgrades, in the Secret `<fullname>-postgresql`. For your own, create a Secret with the key `password` and set `postgresql.auth.existingSecret`.
- **With Argo CD**, [a Job](installation.md#argo-cd) creates that Secret instead. Tools that don't run Helm hooks [need your own](installation.md#without-helm-hooks).
- **The size** can be raised if the StorageClass allows it. The major version of PostgreSQL stays 18, because another one can't read the files.

## Backup and restore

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
4. **With [sign-in](sign-in.md#sign-in), always end all sessions and personal tokens,** because the backup can have some that were ended since. Don't rely on the server for that: it only notices a restore if Sartor wrote to Git after the backup.

   ```bash
   kubectl exec -n sartor-system deploy/sartor-server -- /server sessions end-all --restored
   ```

   With [SCIM](sign-in.md#people-and-groups-over-scim), this also removes everybody from the groups that the identity provider sent, so more is needed.

**After a lost cluster:**

1. Create the namespace and the Secrets from your copy: the two above, and with [sign-in](sign-in.md#sign-in) also the one in `server.auth.existingSecret`.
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
4. If the UI is on without [sign-in](sign-in.md#sign-in), give it a [new key](sign-in.md#the-key-of-the-ui) at once with `kubectl create job ui-key-now -n sartor-system --from=cronjob/sartor-ui-key`, or wait up to an hour.
5. Merge or close the pull requests of Sartor that were opened after the backup, and then turn `server.gitWriteback.enabled` on again.

**What happens after a restore in the same cluster:**

- The clusters with an agent show the problem `databaseRestored`. Sartor compares every Tailoring with Git before it writes anything for it, so pull requests from after the backup are found and none is opened twice. The problem goes away by itself. That needs the Secret `<fullname>-agent-identity` of the agent, so keep it.
- **Check the API keys and clusters:** what was revoked after the backup is valid again. Keys that were created after it are gone. That can include the one of the UI, which is [replaced within an hour](sign-in.md#the-key-of-the-ui). An agent that registered after it needs a new token.
- Policies and overrides are those of the backup.

## A lost or changed password

PostgreSQL stores the password when it creates the database. A change of the Secret alone locks the server out: new server pods don't get ready, and their log says `password authentication failed`. The old pods keep running. Set the password of the Secret in the database too, with each `'` in it doubled. This doesn't ask for the old one:

```bash
kubectl exec -i -n sartor-system sartor-postgresql-0 -- psql -U postgres <<'SQL'
ALTER ROLE sartor PASSWORD 'NEW_PASSWORD';
SQL
kubectl rollout restart -n sartor-system deploy/sartor-server
```

If the Secret of the chart is gone, the chart refuses to make a new password for the old volume. Create a Secret under another name with the old or a new password, set `postgresql.auth.existingSecret` to it, upgrade, and for a new password run the commands above.

`helm rollback` also puts back the generated Secret as it was in that revision. If you changed the password since then, set it again. With `postgresql.auth.existingSecret` this can't happen.

## The encryption key of webhooks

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
- **With Argo CD**, [a Job](installation.md#argo-cd) creates the Secret of the chart instead. Tools that don't run Helm hooks [need your own](installation.md#without-helm-hooks).
- **A lost key.** The chart and the Job refuse to make a new one when they find the database volume, the certificate authority or a server from before. They can't notice this after an uninstall with both an external database and your own `server.agents.caSecret`. Create a Secret as above with the old key. If you have no copy, use a new key, and send the URL and the secret of each webhook to the API again.

`server.webhooks.allowedNetworks` lets webhooks and [integrations](configuration.md#integrations) that Sartor calls reach private networks, and `deniedNetworks` refuses more. Both need an image with webhooks; with an older one, the [Job before the upgrade](#images) fails.

## External database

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

## Permissions

- **Agent:** `get`, `list` and `watch` on namespaces, `list` and `watch` on workloads, autoscalers, resource quotas, limit ranges and [target kinds](configuration.md#target-kinds), and on the HelmReleases and Kustomizations of Flux with `flux.enabled=true`. It reads Tailorings and FitProfiles, and writes only the status of Tailorings. With `agent.oomPatching.enabled=true`, it also reads pods and can `update` and `patch` Deployments, StatefulSets and DaemonSets in the whole cluster. With `agent.apply.enabled=true`, it can also change CPU and memory of pods in `agent.apply.namespaces`, with [these permissions](#changes-without-git), in the ClusterRoles `<fullname>-agent-apply` and `<fullname>-agent-apply-read`. With `agent.collectNodes.enabled=true`, it can also `list` pods, nodes, PodDisruptionBudgets, PersistentVolumeClaims, PersistentVolumes, CSINodes and Karpenter's NodePools in the whole cluster, and `get` the ConfigMap with the status of the Cluster Autoscaler, in the ClusterRole and the Role `<fullname>-agent-nodes`. With `agent.drainNodes.enabled=true`, it can also `patch` nodes and evict pods in the whole cluster, and use one Lease in `kube-system`, in the ClusterRole and the Role `<fullname>-agent-drain`. `agent.record`, `agent.logs` and `agent.collectKargo` add [what is listed there](#what-changed-and-logs-for-alerts), in roles with the names `<fullname>-agent-recorder`, `-config`, `-logs` and `-kargo`. With `agent.forecast.enabled=true`, it can create ConfigMaps in its namespace, and read and change only `sartor-agent-forecasts-0` to `-7`. With `agent.forecast.measurePodStarts=true`, it can also `list` and `watch` pods in the whole cluster. It can `list` the Lease `fd3f361c.sartorproj.io` in all namespaces, to find a controller. Without that permission, the cluster shows the problem `controllerUnknown` and is analysed anyway. In its namespace, it can create Secrets, and read and change only the one with its certificate.
- **Server:** pull requests need no permission in the cluster. It reads the token of the Git provider from its own namespace, as the controller does.
- **Jobs:** the one before an install can create Secrets in the namespace, and read and change only the certificate authority. The one after it can read and change only the Secret with the token. These permissions are deleted when the Jobs succeed. Without access to the cluster, as with Argo CD, the first one can also read the Secrets with the password and the encryption key, the volume of the database and the Deployment of the server. The Jobs for the key of the UI can read and change only its Secret, and stay. With [sign-in](sign-in.md#sign-in), they have no permissions, and neither has the Job `<fullname>-prepare-ui`, which checks the image of the UI.
- With `rbac.create=false`, grant all of this yourself. The service accounts of the Jobs are `<fullname>-prepare`, `<fullname>-setup` and `<fullname>-ui-key`.
