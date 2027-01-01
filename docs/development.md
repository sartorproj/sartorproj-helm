# Development

A push to `main` publishes the chart when `version` in `Chart.yaml` isn't in the registry yet. A published version is never replaced, so raise `version` with every change that should be released.

CI (`.github/workflows/ci.yml`) lints and packages the chart, validates the rendered manifests with `kubeconform -strict`, runs the template tests in `tests/unit`, compares the CRDs, the target kind presets and the admission policy of the agent with sartor, and installs the chart on kind clusters with Kubernetes 1.29 and 1.37. Run the same checks locally:

```bash
helm lint --strict .
helm template sartor . -n sartor-system | kubeconform -strict -summary -skip CustomResourceDefinition
helm plugin install https://github.com/helm-unittest/helm-unittest --version v1.0.3
helm unittest -f 'tests/unit/*_test.yaml' .
tests/presets-as-definitions.sh
scripts/sync-crds.sh --check
PARTS=smoke tests/install.sh   # needs a throwaway cluster that runs pods, such as kind: deletes the Sartor CRDs
```

Upgrades, rollbacks and every feature take about an hour, so `.github/workflows/install.yml` tests them every night, for a release tag, and when you start it with **Run workflow** on the Actions page. It runs the other parts of `tests/install.sh`, each in a job of its own: `controller`, `all-in-one`, `ui`, `sign-in` and `sign-in-failures`. Without `PARTS`, the script runs all of them after each other. Run the parts that your change can break before you merge it, because publishing doesn't wait for the nightly run. A failed one shows in the badge in the README, and GitHub notifies whoever last changed its schedule.

When a check fails, the script shows the pods, events and logs. A command that doesn't end is stopped and named.

`tests/install.sh` tests the modes with a server and an agent with the images of `files/crds/SARTOR_COMMIT`, or of the tag in `AGENT_IMAGE`. The UI has the tag in `UI_IMAGE`, with the same default.

Don't edit `files/crds`, `files/target-kinds` and `files/agent` by hand. After sartor changed its CRDs, its presets or `config/agent/apply_policy.yaml`, run `scripts/sync-crds.sh main`; it also records the commit that CI compares with, and makes it the default tag of all images (`appVersion`). Take a commit whose four images are published. A new preset needs a line in `values.yaml` and in the [table of values](values.md), and a new field of the format one in `values.schema.json`.
