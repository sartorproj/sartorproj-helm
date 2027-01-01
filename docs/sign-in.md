# API keys and sign-in

## API keys

**Every request to the API needs a key in these modes**, except with [sign-in](#sign-in). The UI [creates its own](#the-key-of-the-ui). For everyone else, create one, which is shown only once:

```bash
kubectl exec -n sartor-system deploy/sartor-server -- /server keys create --name NAME --role viewer
```

`/server keys list` and `/server keys revoke` manage them.

**Keys in the Secret `server.apiKeySecretName` are different: every one of them has the role `admin`.** It can do everything and never expires, and there is no narrower role for a Secret key. Only the header `X-Sartor-Max-Role` (what `ui.maxRole` sets) can limit it, and only with a UI image that sends it. **So don't give the UI such a key.** With an older UI image, everyone who can open the UI would be an admin.

Without a database (`mode=controller`), keys from `server.apiKeySecretName` are the only kind there is, and they are all `admin` there too.

### The key of the UI

With `ui.enabled=true` and no key of your own, a Job creates a key with the role `viewer` in the Secret `<fullname>-ui-api-key`. It is valid for 90 days. A CronJob looks at it every hour, and creates a new one 30 days before it expires. The UI then restarts by itself within about two minutes, and the old key is revoked within a few hours. This needs a [newer server image](server-and-agents.md#images).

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
  image: {tag: "6b90660"}
  apiKey: {existingSecret: my-ui-key, generate: false}
  maxRole: viewer   # viewer, operator or admin; everyone who can open the UI gets this role
```

- It expires after 90 days (`--expires-in`), and nothing renews it. Restart the UI after you change the Secret.
- The key in the Secret must not end in a line break. `--from-literal`, as above, creates it correctly.
- `ui.maxRole` can only take rights away from the key, never add them.
- `generate: false` revokes the key that the chart created before. It needs the newer server image too; without one, leave it out.
- If the UI has a key from `server.apiKeySecretName`, remove it from `ui.apiKey` and from that Secret. It can't be narrowed.

## Sign-in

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

### People and groups over SCIM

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

### SAML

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

### MCP clients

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

### Proxies in front of the UI

`/scim/`, `/mcp` and `/.well-known/oauth-protected-resource`, with everything behind them, have to reach the server unchanged, with the `Authorization` header. The UI passes them on, so an Ingress that sends the whole host to the UI, as above, needs no more paths. A proxy in front of it must not ask for a sign-in of its own there, and must not add an API key anywhere.

### When nobody can sign in as admin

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

### Turning it off

Set `server.auth.enabled=false`, or use `helm rollback`. The UI gets [a new key](#the-key-of-the-ui) and everybody who can open it has the role `viewer` again, so **limit who can reach it first**. It can't be used for up to about two minutes, until it has that key. Sessions and personal tokens don't work any more. Access rules and people stay in the database for the next time. Sessions that haven't expired work again then; `/server sessions end-all` ends them.

### When turning it on or off fails

Until a new server is ready, the old one and the old UI go on as before: people can still sign in, or the UI still has its key. No new key is made while a server lets people sign in.

**But the old servers already use changed settings.** They read the providers, the `adminGroup` and the other settings of sign-in again while they run. So if an upgrade fails that changes them, the new ones count within about two minutes, and a new `adminGroup` already makes its members admins. If you don't want that, go back at once.

Do one of these:

- **Upgrade again**, with the values from before or with corrected ones.
- **Go back** with `helm rollback`. `helm upgrade --atomic` does that by itself.

If turning it off failed and you turn it on again, Helm can leave the Role, the RoleBinding and the ServiceAccount `<fullname>-ui-key` behind, and the other way round the ConfigMap `<fullname>-sign-in`. Nothing uses them, and the next change between on and off removes them. But if that change is a `helm rollback`, it can stop with an error such as `no ServiceAccount with the name "sartor-ui-key" found`, and everything stays as it was. Use `helm upgrade` then, or try the rollback again.
