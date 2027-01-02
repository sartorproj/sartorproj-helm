# Upgrading

## From 0.3.19 to 0.3.20

**Nothing has to be done** unless you want emptying nodes. The default images stay on the build of chart 0.3.19 until you upgrade again after the matching server and agent images are published. If you set their tags, `--reuse-values` keeps yours.

- New, and off by default: [emptying nodes](server-and-agents.md#emptying-nodes) that Karpenter or the Cluster Autoscaler can then remove, with `agent.drainNodes.enabled`. It needs [newer images](server-and-agents.md#images) of the server and the agent. Without it, the agent gets no new permission.

**To go back to chart 0.3.19**, use `helm rollback`, for each release.

**To go back to chart 0.3.18 or older**, first [turn emptying nodes off](server-and-agents.md#emptying-nodes) for each cluster and wait until nothing runs. Otherwise a node can stay cordoned. Then use `helm rollback`, or `helm upgrade` with your values without `agent.drainNodes`.

## From 0.3.18 to 0.3.19

The default images move from `13a4efd` to `bc09a48`, for all four components, so their pods restart. `--reuse-values` works. With `crds.install=false`, apply `files/crds` yourself first. The permissions stay the same.

- **Update the agents too, in every cluster**, after the server. An agent in [another cluster](server-and-agents.md#another-cluster) is a release of its own. If you set the image tags yourself, set all of them to `bc09a48`, or remove them.
- **If the Secret for [integrations](configuration.md#incidentio) has both an API key and a signing secret of incident.io, Sartor starts to read incidents every minute**, without another setting. Webhooks go on as before, and nothing is there twice. To prevent it, add `SARTOR_INCIDENTIO_POLL_INTERVAL` with the value `0` to the Secret before the upgrade.
- **The same holds for PagerDuty,** with `SARTOR_PAGERDUTY_POLL_INTERVAL`. An API key alone is enough there too.
- New, and off until you add their keys: [alerts can be sent on](configuration.md#send-alerts-on) to incident.io and PagerDuty, with what Sartor found out about them.
- New: the chart accepts an API key of [incident.io](configuration.md#incidentio) or [PagerDuty](configuration.md#pagerduty) without a signing secret. Nothing has to reach the server then.
- [Changes without Git](server-and-agents.md#changes-without-git) now work in every cluster that can resize pods, by default from Kubernetes 1.33 instead of 1.36. The chart no longer refuses `agent.apply.enabled` on older ones, and leaves out the admission policy where the cluster doesn't have `MutatingAdmissionPolicy` in v1. With `agent.apply.enabled=false`, the default, the agent still has no permission to change a pod.
- New and off by default: with [`applyAutomatically`](https://github.com/sartorproj/sartor/blob/main/docs/policies.md#without-an-approval) in a policy, nobody has to approve what Sartor recommends. The chart has no value for it.
- **When metrics for an autoscaler, or quotas and LimitRanges, can't be read, nothing is recommended or written** until they can, and the workload says what failed. Before, the workload was sized as if there were none.
- **With changes without Git on, new pods get the values only after one running pod has had them for 10 minutes and is ready at the end.** The agent records when that happened. Proposals in Git for values that no pod could try say so.
- **On Kubernetes 1.38 or later, without `agent.apply.readNodes`, no pod can try a raise of requests, so new pods don't get it either, and the change fails after an hour.** Set `agent.apply.readNodes=true` if you use changes without Git there. See [Room on the nodes](server-and-agents.md#changes-without-git).

**To go back to chart 0.3.18**, use `helm rollback`, for each release. Before that:

- On Kubernetes before 1.36, [turn changes without Git off](server-and-agents.md#turning-changes-without-git-off). The older chart refuses them there.
- If the Secret has keys of incident.io or PagerDuty without a signing secret of that one, remove all keys that start with `SARTOR_INCIDENTIO_` or `SARTOR_PAGERDUTY_`, also those with `FORWARD`. The older chart refuses them in an upgrade, and the older server can't use them. Before that, put the routes of Alertmanager back if Sartor sends alerts on.

## From 0.3.17 to 0.3.18

The default images move from `a059f07` to `13a4efd`, for all four components, so their pods restart. The CRDs, the values and the permissions stay the same.

- **Update the agents too, in every cluster.** An agent in [another cluster](server-and-agents.md#another-cluster) is a release of its own, and doesn't change with the one of the server. Update the server first. Until an agent has the new build, it analyzes as before: queries over the memory limit of the metrics still fail there, and a workload without pods is still reported as one that wasn't found.
- **If Datadog is connected for logs, Sartor starts to read and store log lines from it**, without another setting. Before, it only tested the connection. Alerts read them when the agent can't read a pod's logs itself, also for alerts that are firing and began less than 6 hours ago. The server keeps them for 7 days, encrypted if it has an encryption key. `agent.logs.namespaces` doesn't limit this. To prevent it, remove the `SARTOR_DATADOG_` keys from the Secret in [`integrations.existingSecret`](configuration.md#integrations) before the upgrade.
- New, and off until you add their keys: [Loki and ClickHouse for logs](configuration.md#loki-and-clickhouse-for-logs), for the same alerts.
- **Alerts get a likely cause sooner.** The server now collects what explains an alert again after 15 seconds, and not only after 2 minutes. The agent can send a warning of Kubernetes, such as `BackOff`, a few seconds after the alert arrives.
- **A pull request with too little memory is closed again**, also when a request for approval of the higher values was already waiting. Before, it could stay open.
- **Queries that are too large** for Prometheus are read in shorter parts. The result is never lower than that of the whole window, so a recommendation can be a little higher than before.
- **With several clusters, the UI shows more of what is wrong:** deleted workloads, clusters that don't report, and missing FitProfiles. Deleted workloads no longer count in the savings that are still possible, so totals can change.
- **If you set the image tags yourself**, or upgrade with `--reuse-values` from values that have them, they stay as they are. Set all of them to `13a4efd`, or remove them.

**To go back to chart 0.3.17**, use `helm rollback`, for each release. Log lines that were stored from Datadog, Loki or ClickHouse are deleted after 7 days by either version.

## From 0.3.16 to 0.3.17

**The default images change**: the controller, the server, the agent and the UI now all have the same build of Sartor, for amd64 and arm64. Until now, the default was release 0.2.0. The UI comes from the [sartor repository](https://github.com/sartorproj/sartor/tree/main/ui) now, and needs the API v2, which that server doesn't have. `--reuse-values` works.

- **Remove `ui.image.tag` from your values**, or set it to the tag of the server. Images of the UI from before it moved are no longer supported, and may be removed from the registry. That also applies to the UI in older charts.
- **Without `mode`, and without tags of your own, the controller and the server move from 0.2.0 to this build.** Read [what changes with images newer than 0.3.0](#newer-images) first, above all with pull requests turned on or a Secret with API keys. The controller also gets `get` and `list` on the [target kinds](configuration.md#target-kinds); with `rbac.create=false`, grant them yourself.
- **With `argocd.enabled=true`, only the controller can read Applications, and the server gets no access to them.** The controller never used `update` and `patch`, and the API v1 routes that synced and refreshed Applications are gone. If you keep an older server tag (up to 0.3.0, or a build before `a059f07`) and use Sync or Refresh in the API v1, grant `get`, `list`, `watch`, `update` and `patch` on `argoproj.io` Applications to the server ServiceAccount yourself. For API changes, see [Upgrading from the API v1](https://github.com/sartorproj/sartor/blob/main/docs/api-v2.md#upgrading-from-the-api-v1).
- **If you set the tags of the server and the agent before**, remove them too. `--reuse-values` keeps them, so with it set all three tags to the `appVersion` of the new chart instead. To stay on another build, set all three to that one. The chart refuses the UI with a server up to 0.3.0.

To keep the old controller, set `controller.image.tag=0.2.0`, and without the UI also `server.image.tag=0.2.0`.

**To go back to chart 0.3.16 or older**, use `helm rollback`. With release 0.2.0, [some status is lost](#from-02x-to-03x). The older default image of the UI may be gone: then turn the UI off, or set `ui.image.tag` and `server.image.tag` to a newer build.

## From 0.3.12 to 0.3.16

There are no published 0.3.13, 0.3.14 and 0.3.15.

**For most installs, nothing has to be done and nothing changes**, except with `crds.install=false`: then apply `files/crds` yourself. The rendered resources are the same except for the chart version in their labels, new optional fields in the CRDs, and the new CRD `appliedresources`. `--reuse-values` works.

**The exception: a Secret in `integrations.existingSecret` that has only some of the keys that a tool needs now stops the upgrade.** An example is `SARTOR_SLACK_CHANNEL` without `SARTOR_SLACK_BOT_TOKEN`. It worked before: the server left the tool out and only logged it. Helm says which key is missing. Add it, or remove the other keys of that tool, which was off anyway.

New, and all off by default:

- [Integrations](configuration.md#integrations): the keys for Slack, Microsoft Teams, Datadog, Alertmanager, incident.io and PagerDuty, and `server.publicUrl` for links in messages.
- [What the agent can collect for alerts](server-and-agents.md#what-changed-and-logs-for-alerts): `agent.record`, `agent.logs` and `agent.collectKargo`.
- [Metrics from Datadog](configuration.md#datadog).
- [Scaling on a forecast](server-and-agents.md#scaling-on-a-forecast) with KEDA, preferably 2.17 or newer: `agent.forecast`.
- [Changes without Git](server-and-agents.md#changes-without-git), on Kubernetes 1.36 or newer: `agent.apply`. Without it, the agent gets no new permission and no admission policy is installed.

**They need [newer images](server-and-agents.md#images)** of the server and the agent, so set the new tags in the same upgrade. An older agent or server exits with `flag provided but not defined`.

**With the new images, pull requests leave some values alone:** a request or limit that is higher in Git than what is running isn't lowered any more. [Turn that off](configuration.md#higher-values-in-git) where the cluster never follows Git.

**To go back to chart 0.3.12 or older**, first turn off what you use of these two:

- [Forecasts for KEDA](server-and-agents.md#turning-forecasts-off): take the triggers out of the ScaledObjects.
- [Changes without Git](server-and-agents.md#turning-changes-without-git-off): undo them.

Then use `helm rollback`, or `helm upgrade` with your values without the new ones. An older chart refuses the values in `agent.apply`.

## From 0.3.10 to 0.3.12

There is no published 0.3.11.

**Nothing has to be done**, except with `crds.install=false`: then apply `files/crds` yourself. `--reuse-values` works. With `mode=all-in-one` or `server`, the server (on Kubernetes 1.30 and later) and the UI restart once, and the new pods of the UI wait until the server answers and accepts their key. The other resources stay the same, except for the chart version in their labels, new optional fields in the CRDs, and when the Jobs for the [key of the UI](sign-in.md#the-key-of-the-ui) run.

- New with `mode=all-in-one` and `server`: people can [sign in](sign-in.md#sign-in) with an identity provider, over OpenID Connect or [SAML](sign-in.md#saml), with `server.auth`, and `server.audit.retention` says how long audit events are kept. Both are off, or the default of the server, until you set them.
- With these modes, a pod of the server now waits five seconds before it stops, so that a restart loses no requests. That needs Kubernetes 1.30 or later. The restart of this upgrade can still lose some, because the old pods don't wait yet.
- **If you use `helm template | kubectl apply`,** pass the version of your cluster, such as `--kube-version 1.29`. Without it, Helm renders for the version that it was built for. With a newer Helm on Kubernetes 1.29 or older, the API then refuses the Deployment of the server because of `preStop.sleep`. With an older Helm, such as 3.14, the server doesn't wait before it stops.
- With `ui.apiKey.generate=false`, a new install on a database that was kept also revokes the [key of the UI](sign-in.md#the-key-of-the-ui) from before.
- With these modes, the liveness probe of the UI is now a command of the chart. From `ui.livenessProbe`, only `httpGet.path` and the times still count. A `tcpSocket`, `exec` or `grpc` of your own is replaced.

**To go back to chart 0.3.10 or older**, [turn sign-in off](sign-in.md#turning-it-off) first, or use `helm rollback`. An older chart refuses the values in `server.auth`. If the upgrade to 0.3.12 itself fails, only use `helm rollback`, not an upgrade with the older chart.

## From 0.3.9 to 0.3.10

**Nothing has to be done and nothing changes**, except with `crds.install=false`: then apply `files/crds` yourself. The rendered resources are the same except for the chart version in their labels and the new optional field `spec.autoscaling.forecast` in the CRD of the Tailoring, and `--reuse-values` works.

- New: `metrics.url`, which creates the Atelier, or tells an agent where the metrics are. See [Metrics](configuration.md#metrics). If you have `atelier.create` or `agent.prometheus.url`, keep it; there is no need to change.
- New: `integrations.existingSecret`, see [Integrations](configuration.md#integrations), and `agent.token`, which connects [another cluster](server-and-agents.md#another-cluster) with one command.
- New with `mode=all-in-one` and `server`: the UI [creates its own key](sign-in.md#the-key-of-the-ui), and Argo CD needs [no Secrets made by hand](installation.md#argo-cd). A key in `ui.apiKey.existingSecret` and your own Secrets stay in use.
- Without `ui.apiKey.existingSecret`, Helm refuses to replace a Secret `sartor-ui-api-key` that you created. The error says what to do.

**To go back to chart 0.3.9 or older**, use `helm rollback`, or `helm upgrade` with your values without these. If the Atelier came from `metrics.url`, set `atelier.create` and `atelier.spec` first, or the older chart deletes it.

## From 0.3.7 to 0.3.9

Version 0.3.8 was never published.

**Without `mode`, nothing has to be done and nothing changes**, except with `crds.install=false`: then apply `files/crds` yourself. The rendered resources are the same except for the chart version in their labels and new optional fields in the CRDs. The Tailoring gets `spec.autoscaling`, `spec.writeBack.autoscaler`, `status.scaling.conversion`, `status.policies`, and `id` and `autoscaling` in `status.changes[]`, and the Atelier `spec.prSettings.maxChangePercent`. `--reuse-values` works, and the default image tag stays 0.2.0.

**The modes `all-in-one`, `server` and `agent` are no longer a preview.** The default is still the controller. To change to the server, follow [From the controller to the server](server-and-agents.md#from-the-controller-to-the-server). New in these modes:

- [Pull requests](server-and-agents.md#pull-requests), off by default: `server.gitWriteback`.
- A report on [what keeps nodes running](server-and-agents.md#what-keeps-nodes-running), off by default: `agent.collectNodes.enabled`, with `mode=all-in-one` or `agent`. It needs [newer images](server-and-agents.md#images) of the server and the agent. An older agent exits with `flag provided but not defined`.
- Workloads that a [policy](server-and-agents.md#recommendations) selects are analysed without a Tailoring.
- [Metrics from ClickHouse](server-and-agents.md#where-the-metrics-come-from) through the agent: `agent.clickhouse`.
- [A daily backup](server-and-agents.md#backup-and-restore) of the bundled database: `postgresql.backup`.
- Higher memory limits after OOM kills: `agent.oomPatching.enabled`.
- `server.agents.addresses`, which the API shows to those who add a cluster.

**With an image from commit `51b994d` of sartor on**, which has [fixed scaling targets](configuration.md#hpas-and-keda), in every mode, also with only the controller:

- **Some limits rise.** When an HPA or ScaledObject already has a fixed cpu or memory target (`AverageValue`), a recommended limit stays at least 20% above it, but not above the current limit. A memory request that follows the limit rises too. With write-back on, this can open pull requests.
- **The condition `ScalingPointShifted` is `True` more often**, so an alert on it can fire more.
- **`spec.autoscaling` takes effect at once.** `utilizationTargets: convert` lets pull requests change scaling targets, and `cpuRequestFloor: scalingPoint` can raise the recommended cpu request. Nothing sets them by default.
- **Pull requests take smaller steps.** Where neither the FitProfile nor a policy sets `maxChangePercent`, a pull request now changes each value by at most 50%, and the next one continues after the cooldown. Raises after an OOM kill or with heavy throttling aren't limited by this default. **To keep the behaviour from before**, set [`prSettings.maxChangePercent: 100`](configuration.md#how-far-a-pull-request-goes) in the Atelier, in the same upgrade.

If you already use one of the modes with a server or an agent:

- **Set newer image tags in the same upgrade.** The chart needs a server that can open pull requests, also when that is off. With an older one, [the Job before the upgrade](server-and-agents.md#images) fails and nothing changes.
- **Upgrade the release with the server first**, then those with `mode=agent`.
- **The agent can `list` and `watch` all namespaces now**, because an annotation on a namespace can stop pull requests. Before, it could only read `kube-system`. With `rbac.create=false`, grant it yourself.

**To go back to chart 0.3.7 or older**, first set `server.gitWriteback.enabled=false`, if you had turned it on. Then use `helm rollback`, or `helm upgrade` with your values without `server.gitWriteback`, `server.agents.addresses`, `agent.clickhouse`, `agent.oomPatching`, `agent.collectNodes`, `postgresql.backup` and `atelier.spec.prSettings.maxChangePercent`. The volume with the backups stays.

## From 0.3.6 to 0.3.7

**Nothing has to be done and nothing changes.** The rendered resources are the same except for the chart version in their labels and the new optional field `status.summary` in the CRD of the Tailoring, and `--reuse-values` works. The default image tag stays 0.2.0.

- New: `mode=all-in-one`, `server` and `agent`, with a database and for several clusters. In 0.3.7 they were a preview that only recommends. See [Server and agents](server-and-agents.md). To turn it on in an existing release, use `--reset-then-reuse-values` (Helm 3.14 or later) or your values file, because `--reuse-values` leaves out the new default values.

**To go back to chart 0.3.6 or older**, use `helm rollback`, or `helm upgrade` with your values without `mode`, `cluster`, `postgresql`, `externalDatabase`, `agent` and `server.agents`. The volume and the Secrets listed [there](installation.md#uninstall) stay.

## From 0.3.5 to 0.3.6

**Nothing has to be done and nothing changes.** The Deployments, the permissions and the CRDs stay as they are, and `--reuse-values` works. The default image tag stays 0.2.0.

- New: `server.autoDiscover.readNodes`, off by default, and a section about [GPUs](configuration.md#gpus).
- The chart now checks `atelier.spec.pricing` itself: a `region` without a `provider`, and GPU prices that aren't quoted or have a wrong model name. The CRD refuses these too, but on a first install only after everything else is installed.

**To go back to chart 0.3.5 or older**, use `helm rollback`, or `helm upgrade` with your values without `readNodes`. With `--reuse-values`, the older charts can refuse the new value: `Additional property readNodes is not allowed`.

## From 0.3.4 to 0.3.5

**Nothing has to be done and nothing changes**, with two exceptions. The Deployments and the permissions stay as they are, and `--reuse-values` works.

- With `crds.install=false`, apply `files/crds` yourself.
- With `type: gitlab` in the Atelier and `controller.gitWriteback.enabled=true`, the chart now refuses release tags up to 0.3.0. These images only support GitHub: they give recommendations, but every write-back fails with `git provider "gitlab" is not supported yet`. Use a newer image, or turn write-back off. The chart can't check an Atelier that you created yourself.

The default image tag stays 0.2.0. With images newer than 0.3.0:

- Sartor can open merge requests on [GitLab](configuration.md#gitlab).
- Tailorings can write to HelmReleases and Kustomizations of Flux, and show whether Flux or Argo CD deploys the workload. Neither needs a new value or permission. [`flux.enabled`](configuration.md#flux) adds warnings, for example about a suspended HelmRelease.
- Tailorings can write the values of several containers of a Helm chart, with `spec.writeBack.containers`.
- The Atelier CRD also gets `spec.pricing.gpus`, your own prices of GPUs.

**Before you go back to chart 0.3.4 or older**, change the Tailorings that use `spec.writeBack.type: flux-helmrelease` or `flux-kustomization`, `spec.writeBack.flux` or `spec.writeBack.containers`. The older CRDs don't have them, so these Tailorings would be invalid or lose the fields.

## From 0.3.3 to 0.3.4

**With the default image tag, 0.2.0, nothing has to be done and nothing changes**, except with `crds.install=false`: then apply `files/crds` yourself.

- Sartor sizes CronJobs, Jobs and ScaledJobs from the peak usage of their last runs. The Tailoring CRD gets the status fields for it. Without them, the savings of jobs are missing.
- Your own definitions can set `lastRuns`.

## From 0.3.2 to 0.3.3

**With the default image tag, 0.2.0, nothing has to be done and nothing changes**, except with `crds.install=false`: then apply `files/crds` yourself.

With images newer than 0.3.0, Sartor can size more than Deployments, StatefulSets and DaemonSets, for example an Argo Rollout or a CloudNativePG Cluster. See [Target kinds](configuration.md#target-kinds).

- **The controller gets more read access:** `get` and `list` on the kinds of the ten presets, in the whole cluster. With discovery, the server gets `list` on them. There is no new write access. Turn a preset off to leave its kinds out.
- **Older release tags get no such access.** With them, the chart also refuses to turn a preset off and to add definitions, because these images exit with `flag provided but not defined`.
- The Tailoring CRD now accepts other kinds in `spec.target`, whatever the image. An older controller reports such a Tailoring as `TargetNotFound`, with the message `unsupported target kind`. Others are not affected.
- With the default `targetKinds`, the Deployments stay as they are. `--reuse-values` works.

## From 0.3.1 to 0.3.2

Nothing has to be done, except with `crds.install=false`: then apply `files/crds` yourself.

- The Tailoring CRD gets `spec.writeBack.includeInitContainers`, which lets Sartor write the values of native sidecars, and `role` in `status.lastAnalysis`, which tells sidecars and init containers from the others. Existing Tailorings write the same containers as before.
- `server.apiKeySecretName` can now be empty, which turns authentication off.

## From 0.3.0 to 0.3.1

Only the Tailoring CRD changes: it gets `status.observedTarget` and `status.changes[].target`, which name the workload that an analysis and a pull request belong to. Nothing has to be done, except with `crds.install=false`: then apply `files/crds` yourself.

Without these fields, a controller that knows them can't record the target. After you edit a Tailoring, its recommendation then can't be applied until the next analysis.

## From 0.2.x to 0.3.x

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

**The new features need images newer than 0.3.0, and the default image tag of charts up to 0.3.16 is 0.2.0.** The chart refuses these settings while a component they concern has a release tag up to 0.3.0:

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
| `mode: all-in-one`, `server`, `agent` | server and agent | There is no agent, and the server ignores the database. The chart also [tries the image](server-and-agents.md#images) of the server before it installs anything |

Set `controller.image.tag` and `server.image.tag` to a newer version to use them. The chart can't tell what other tags (`main`, a commit, `latest`) and digests contain, so it accepts them, and it doesn't check an Atelier that you create yourself.

**It can't check Tailorings either.** The CRDs accept `spec.writeBack.type: flux-helmrelease` and `flux-kustomization` and `spec.writeBack.containers` whatever the image, but images up to 0.3.0 can't write them. With write-back on, such a Tailoring gets its recommendation, but no pull request: it shows `WriteBackFailed`, with `unsupported writeBack type` or `helmValuePath is required`. Others are not affected.

`helm rollback` also puts the older CRDs back, and the API server then drops the status fields that they don't have. After going back to a chart 0.2.x or to images up to 0.3.0, the recommendation history and the pull request changes are lost. Tailorings and their recommendations stay.

### Newer images

When you move to sartor images newer than 0.3.0, as chart 0.3.17 does by default:

- Upgrade the controller and the server together, with the same tag. While they differ, for example after a rollback of only one, the MCP tool `apply_recommendations` can refuse workloads with sidecars or init containers until the controller has analysed them again. It never writes a wrong container.
- With `controller.gitWriteback.enabled=true` the controller also tracks its pull requests, with one request to the git provider per open pull request every 5 minutes. `controller.gitWriteback.trackPullRequests=false` turns this off, and with it verified savings.
- **Check the Secret with the API keys.** The server no longer starts without authentication when it can't tell whether keys are configured. It stops with an error when it can't read the Secret (with `rbac.create=false`, grant it `get`), when no entry named `api-key` or `key-*` has a value, and when `server.apiKeySecretName` names a Secret other than the default that doesn't exist. Installs without API keys stay open as before.
- Changed API keys apply within 30 seconds, without a restart. That includes creating the Secret, which turns authentication on: give the UI a key too (`ui.apiKey`).
- The server also serves a read-only MCP endpoint on `/mcp`. It requires an API key when API keys are configured, like the rest of the API. `server.extraArgs: ["--enable-mcp=false"]` turns it off.
- If your Atelier has `spec.opencost.enabled: true`, the controller now checks that connection every 5 minutes; before, the setting had no effect there.
- Read the release notes of [sartor](https://github.com/sartorproj/sartor/releases) for changed recommendations.
