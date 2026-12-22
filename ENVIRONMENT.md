# `.env` reference

`make dev` sources `./.env` before deploying the `wt` stack and before running
`setup_girder.py`. The file is git-ignored; this is the tracked list of what it
has to contain.

> **Every line must start with `export`.** The Makefile runs
> `. ./.env && docker stack config …`, and sourcing a bare `FOO=bar` creates a
> *shell* variable, which a child process never sees. Without `export`, `docker
> stack config` interpolates **every** `${…}` to the empty string.
>
> Only `REDIS_PASSWORD` fails loudly, because it is the one declared
> `${REDIS_PASSWORD:?…}`. Everything else renders empty and deploys: host rules
> become ``Host(`girder.`)``, `GOSU_USER` becomes `1000:1000:`, and the ACME
> request asks for a certificate for `.` — a stack that comes up and serves
> nothing. If you see
> `required variable REDIS_PASSWORD is missing a value` while `grep REDIS_PASS
> .env` clearly shows it, this is why: check for the `export` prefix, not the
> value.

## Required

| Variable | Purpose |
|---|---|
| `domain` | Public domain, e.g. `sivacor.org`. Used for every Traefik host rule and for `worker.api_url`. |
| `docker_group` | **Discovered by the Makefile, do not set it.** Host GID of the `docker` group; becomes `local_worker`'s primary group (`user: 1000:${docker_group}`), which is how it reaches the socket. An explicit value still wins. See *Docker socket access* below. |
| `CF_DNS_API_TOKEN` | Cloudflare token for Traefik's ACME DNS-01 challenge. |
| `GIRDER_SMTP_USERNAME` / `GIRDER_SMTP_PASSWORD` | Outgoing mail credentials, for the relay `GIRDER_SMTP_HOST` names. |
| `GLOBUS_CLIENT_ID` / `GLOBUS_CLIENT_SECRET` | Globus OAuth. Required while `GIRDER_OAUTH_PROVIDERS` includes `globus`, which it does by default. |
| `ORCID_CLIENT_ID` / `ORCID_CLIENT_SECRET` | ORCID OAuth. Only used if `GIRDER_OAUTH_PROVIDERS` includes `orcid`; **production carries these with ORCID switched off**. |
| `GIRDER_ADMIN_PASSWORD` | Password of the `admin` account `setup_girder.py` creates. **Read only on a first-time setup**, and required only then: on a database that already has an admin the script never reads it, so an existing deployment's `.env` does not need it. Never printed. |
| `GIRDER_SIVACOR_TRO_GPG_FINGERPRINT` / `GIRDER_SIVACOR_TRO_GPG_PASSPHRASE` | TRS signing key, for `run_tro("sign")`. **Read only on a first-time setup.** `setup_girder.py` seeds these into `sivacor.tro_gpg_fingerprint` / `sivacor.tro_gpg_passphrase`, but it exits at its admin-user check on any database that already has an admin — so editing them here and re-running `make dev` changes nothing (it says so: *"nothing was changed"*). Change them through the settings API or `girder-shell` — the plugin's config page covers only the image allow-list and, since girder-sivacor#157, the TRS profile. Same applies to `sivacor.stata_license` from `STATA_LICENSE_HOSTPATH`. See *Deployment traps* 6 in `01_autoscaling_plan.md`. |
| `MASTER_KEY_HEX` | See below. |
| `REDIS_PASSWORD` | See below. **New — an existing `.env` without it will refuse to deploy.** |

## Optional

All of these have a default that reproduces current production behaviour, so an
existing `.env` needs none of them.

| Variable | Default | Purpose |
|---|---|---|
| `GIRDER_API_KEY` | unset | See below — **not required** for the co-located worker. |
| `GIRDER_ADMIN_EMAIL` | `admin@sivacor.org` | Contact + envelope-sender address, and the `admin` account's email at first setup (`root@sivacor.org` if unset). Deliberately **not** derived from `domain`: it has to be a mailbox the `mail.spacemail.com` account is authorized to send as, so on a test domain the default is usually still what you want. |
| `GIRDER_SIVACOR_IMAGE` | `docker.io/xarthisius/girder-sivacor:latest` | Backend image for `girder`, `beat` and `local_worker`. Point at a branch tag to test one. |
| `AEA_SIVACOR_IMAGE` | `xarthisius/aea-sivacor:latest` | Frontend image for `submit`. |
| `SIVACOR_MANAGER_QUEUES` | `local,sivacor,sivacor.static-01` without `SIVACOR_AUTOSCALING`; `local,sivacor.static-01` with it (derived by the Makefile) | `local_worker`'s `--queues`. `local` must always stay: it is Girder core's own queue (`deleteFolderTask`, `importDataTask`), core returns 503 if nothing consumes it — breaking submission deletion — and the retention sweep and reaper ride it too. `sivacor` is the shared dispatch queue: consuming it makes the manager run analysis containers itself, which is right only when there is no fleet. `sivacor.static-01` drains chains already pinned to the manager. Production and the mirror both set this explicitly. A bare `docker stack deploy` without the Makefile falls back to the fleet value, so it never turns the manager back into a worker. **A stack without the fleet must also leave `sivacor.targeted_assignment` unarmed** — armed, submissions go to private queues that only fleet workers consume. |
| `DOCKER_HOST_TMP_ROOT` | `/home/ubuntu/deploy-sivacor/volumes` | Host path `lib.py` builds sibling-container bind-mount sources from. Matches the production checkout; set it per host if yours differs. A wrong value does not error — Docker creates an empty directory at the missing mount source, and Stata then reports no valid license. |
| `STATA_LICENSE_HOSTPATH` | `…/deploy-sivacor/volumes/licenses/stata.lic.19` | Same caveat. `setup_girder.py` seeds `sivacor.stata_license` from it on first setup, and leaves the setting out if the file is absent. |
| `REDIS_DATA_HOSTPATH` | `/home/ubuntu/redis_data` | Host directory holding the broker's data — production's default is where its external volume is mounted. `make dirs` creates it (no `chown`: the redis entrypoint fixes ownership). **Changing it on a live deployment starts the broker on an empty directory**: queued submissions and pending logs are lost unless the data is moved first. |
| `GNUPG_HOSTPATH` | `/home/ubuntu/.gnupg` | Host GPG keyring holding the TRS signing key, bind-mounted into `local_worker` only — off-box workers hold no key. It is the deployment's identity: every TRO is signed with it. Must be readable by uid 1000. `make dirs` **refuses to deploy** if it is missing rather than creating it, because an empty directory would start fine and fail every submission at `run_tro("sign")`, after the analysis had run. `make wkd` also exports the public half of `GIRDER_SIVACOR_TRO_GPG_FINGERPRINT` from it on every deploy, for the Web Key Directory (see *Host rules and TLS*). |
| `GIRDER_SMTP_HOST` / `GIRDER_SMTP_PORT` / `GIRDER_SMTP_ENCRYPTION` | `mail.spacemail.com` / `465` / `ssl` | Outgoing mail relay, for `girder`, `beat` and `local_worker` alike. |
| `SIVACOR_IMAGE_TAGS_URL` | unset | Seeds `sivacor.image_tags_url` **on first setup only**. Unset leaves it empty, so the deployment never fetches and its allow-list is `sivacor.image_tags`, whose built-in value is stale — curate it on the plugin's config page. **A rebuilt SIVACOR deployment should set it**, preferably to a pinned commit of `sivacor-repo-choice`'s `allowed_repos.yaml`. |
| `SIVACOR_SUPPORT_EMAIL` | unset | Seeds `sivacor.support_email` **on first setup only**, so a third-party deployment does not send its users to SIVACOR's support. Unset leaves the setting at the plugin default, `support@sivacor.org`; later changes go through the settings API. Not `GIRDER_ADMIN_EMAIL`, which is the mail sender. |
| `GIRDER_OAUTH_PROVIDERS` | `globus` | Comma-separated login providers (`globus`, `orcid`) seeded into `oauth.providers_enabled` **on first setup only**. Explicit rather than derived from which client ids are set, because production carries ORCID credentials with ORCID deliberately off. `setup_girder.py` refuses a provider whose `*_CLIENT_ID` is unset, before creating anything — an enabled provider with no app makes the login page show *Authentication Error*. |
| `GIRDER_EMAIL_TO_CONSOLE` | unset | Any **non-empty** value makes `notifications.py:_submitEmail` print the message to stdout and return before touching SMTP. Lets a test stack run with blank `GIRDER_SMTP_*`. Read the mail with `docker service logs -f wt_girder` — the `jobs.job.update.after` handler runs in the Girder server, so that is where submission mail is emitted, not the worker. **Note:** it is a bare truthiness check, so `false` also redirects; leave it unset to send for real. |
| `TRAEFIK_LOG_LEVEL` | `INFO` | Traefik's own default is `ERROR`, which makes certificate problems invisible. Use `DEBUG` to see lego's DNS-01 challenge steps when a cert is not appearing. Passed as a CLI flag because `traefik/config.yml` is a bind mount and is never interpolated. |
| `DOCS_URL` | `https://docs.sivacor.org/` | Where the apex host redirects. Also seeds `sivacor.docs_url`, the docs link in mail, **on first setup only** and only if set. Change the redirect later and the mail link stays where it was: that one goes through the settings API. |
| `FEEDBACK_URL` | the Qualtrics form | Where `feedback.$domain` redirects. |
| `SIVACOR_MCP_IMAGE` | unset (**off**) | The MCP server's image, and its switch: set, `make dev` merges `docker-stack.mcp.yml` and runs `wt_mcp` at `https://mcp.$domain/mcp`. Pin a digest (`docker.io/xarthisius/sivacor-mcp@sha256:…`). No image is published by CI, so there is no default to fall back on. **Running the service opens nothing**: sign-in is Girder's `mcp_auth.enabled`. Unsetting it later does not remove a running `wt_mcp` (no `--prune`). See *MCP server* below. |
| `SIVACOR_AUTOSCALING` | unset (**off**) | Any non-empty value makes `make dev` merge `docker-stack.autoscaler.yml` and run the fleet controller. Off, the stack needs no OpenStack credentials at all. |
| `OS_CLOUD` | — | Entry in `clouds.yaml`. **Required when `SIVACOR_AUTOSCALING` is set**, unused otherwise. |
| `SIVACOR_MANAGER_TENANT_IP` | discovered | Manager's tenant address, **not** its floating IP — written into worker user-data. The Makefile derives it like `docker_group`; an explicit value wins. Only consulted with `SIVACOR_AUTOSCALING`. |
| `SIVACOR_DEPLOYMENT` | `$domain` (derived by the Makefile) | Which fleet this controller owns. Every instance it creates is tagged `sivacor-deployment:<this>`, and it **refuses to count or delete** any `sivacor-worker` instance without that tag. Load-bearing because production and the test mirror share **one OpenStack project**: with a single shared tag each controller reads the other's workers as available capacity (their claim markers live in the other deployment's Girder), so a queued submission gets no VM, and each reaps the other's `SHUTOFF`s. Only override it to run two fleets on one domain. |
| `SIVACOR_AUTOSCALER_IMAGE` | — | **Retired 2026-08-13 (P0.5).** The controller now runs from `GIRDER_SIVACOR_IMAGE`, like `beat` and `local_worker`. Setting this has no effect. |
| `OS_CLOUDS_FILE` | `/home/ubuntu/.config/openstack/clouds.yaml` | Host path bind-mounted read-only into the autoscaler, at `/etc/sivacor/clouds.yaml` and found via `OS_CLIENT_CONFIG_FILE`. Must be readable by uid 1000. |
| `SIVACOR_WORKER_QUEUES` | unset (`sivacor,<private queue>`) | A worker VM's celery `--queues`. Unset keeps both the shared dispatch queue and its own, which is what every worker has always done. Set it to **`private`** — the literal word — once **this** deployment has armed `sivacor.targeted_assignment` and nothing publishes to `sivacor` (P2 rollout step 4 in `03_worker_sizing_plan.md`). A variable rather than an edit to `worker-cloud-init.sh` because that file is one checkout bind-mounted by both deployments, which sit at different points of the rollout: narrowing it in the file strands every submission on whichever one is still flag-off. **It ends the one-flag rollback** — a worker that no longer consumes `sivacor` cannot serve a submission dispatched the old way — so set it only when you no longer intend to disarm. Named after `SIVACOR_MANAGER_QUEUES` but **not** a queue list like it: a worker's own queue is `sivacor.<its uuid>`, which cannot be written down off-box, and a `.env` saying `sivacor.$WORKER_UUID` arrives verbatim (injected values are shell-quoted) — the worker would then consume a queue nobody publishes to and idle while looking healthy. Hence one word. Any other value is passed through verbatim for a hand-made debug worker, and the VM warns at boot if it does not include its own queue. |
| `SIVACOR_PROVISION_DEADLINE_MINUTES` | unset (**off**) | Reap instances that never announce readiness. Off is the safe default; arming it against a worker image that does not announce deletes every healthy instance. |
| `SIVACOR_MAX_INSTANCES` | `5` | Fleet cap. Configure **below** the OpenStack quota — the same 25 instances carry the manager, the test mirror and any debug VM. |
| `SIVACOR_MAX_VCPUS` / `SIVACOR_MAX_RAM_GB` | unset (check off) | The other two quota dimensions (S6 in `03_worker_sizing_plan.md`, superseding D3). Unset means the check does not run, which is correct while every worker is the same shape: the instance count binds at the bottom rung and only there. Once the fleet is heterogeneous the count stops bounding cost — at 125 GiB the RAM quota binds at **nine** instances, not 25, and a controller enforcing `SIVACOR_MAX_INSTANCES` alone would take an OpenStack rejection instead. Set them **below** the real quota, for the same reason `SIVACOR_MAX_INSTANCES` is below it: live quota 2026-08-20 is 25 / 320 vCPU / 1220 GiB, and the two managers already hold 3 / 12 / 45 GiB of it. `QuotaExceeded` remains the outer net either way; these just stop it being the *first* thing that notices. |
| `SIVACOR_OS_FLAVOR` | `m3.medium` | **Now only a fallback, and only on the unarmed path.** Once targeted assignment is armed the flavour comes from the `sivacor.worker_sizes` catalogue, per submission. This still applies to demand read from queue *depth*, which carries no size, so it is what the shared-queue path boots. Production sets it to `m3.large`; the **test mirror sets nothing**, so it falls through to the `m3.medium` default — which matters when validating a size feature on the mirror, because the fallback and the catalogue then disagree. |
| `SIVACOR_MAX_LIFETIME_HOURS` | `180` | Delete a live instance older than this whatever it claims to be doing. Must stay above the server's `sivacor.max_runtime` (168h, seeded by `setup_girder.py`) — 12h of headroom for boot, a cold pull and the post-run upload. A stuck VM costs 8 SU/hr for the whole window. |
| `SIVACOR_BREAKER_THRESHOLD` | `3` | Stop creating after N consecutive instances fail to register. |
| `SIVACOR_INTERVAL` | `30` | Seconds between control-loop ticks. |
| `SIVACOR_OS_KEYPAIR` | unset | SSH key for workers. Keyless is legitimate but undebuggable; the controller warns. A key cannot be added to a running instance. |
| `SIVACOR_DIAGNOSTICS_DIR` / `SIVACOR_DIAGNOSTICS_HOSTPATH` | `/var/lib/sivacor/diagnostics` (in-container) / `/home/ubuntu/sivacor-diagnostics` (host) | Where the controller dumps an instance's **console log, Nova fault and action log immediately before deleting it**, whenever the reap is not a clean finish. A fleet worker has no floating IP and its journal dies with its disk, so this is its only post-mortem — and `delete_server` destroys the console buffer, which is why capture happens in the delete path rather than on a schedule. Added after 2026-08-10/11, when three submissions were reaped for "no heartbeat" and every VM that could have explained why had already been deleted. **`chown 1000:1000` the host directory** (the container runs as uid 1000) or capture warns and writes nothing. The directory **must also exist before deploy**, and that failure is the loud one, not the quiet one: Swarm rejects a task whose bind source is missing (`bind source path does not exist`), so `wt_autoscaler` never starts and sits at `0/1` while every other service is green — a fleet that boots nothing, looking idle. `make dirs` now creates and chowns it, reading this variable from `.env`; it was a manual step until 2026-08-19 and was missed on the first mirror rebuild after the controller moved onto this image. Dumps are `0600` and `user_data` is stripped, but treat them as secret-bearing: a console buffer is uncurated. Unset `SIVACOR_DIAGNOSTICS_DIR` to disable. |
| `SIVACOR_OS_IMAGE` / `SIVACOR_OS_FLAVOR` / `SIVACOR_OS_NETWORK` / `SIVACOR_OS_SECGROUPS` | `Featured-Ubuntu24` / `m3.medium` / `auto_allocated_network` / none | Worker instance shape. **`m3.medium` is a floor, and not for CPU**: JS2 gives 20 GB of root disk to `m3.tiny`/`small`/`quad` and 60 GB to everything above, and analysis images are pulled at run time. Larger flavors buy CPU and RAM, never disk. |
| `SIVACOR_WORKER_IMAGE` | **derived from `GIRDER_SIVACOR_IMAGE`** | The image worker VMs boot, injected into user-data. **Do not set it in `.env`.** It is the *same* image as the manager's — one `girder-sivacor` build serves `girder`, `beat`, `local_worker` and every VM — so the Makefile derives it, and two independently-set variables holding one value would just be a way to get manager/worker version skew silently. Set it only to test a new worker image against the current manager, and remember to remove it. |
| `SIVACOR_REDIS_URL` | `redis://:$REDIS_PASSWORD@redis:6379/` (set in the stack) | How the **controller** reaches the broker. Distinct from `SIVACOR_MANAGER_TENANT_IP`, which is how **workers** reach it. |
| `SIVACOR_DISPATCH_QUEUE` | `sivacor` (set in the stack) | Name of the shared dispatch queue. **Read independently by the plugin and the controller**, so it is the same two-processes-must-agree hazard as `sivacor.targeted_assignment`: change it in one place and Girder publishes where nothing consumes, or the controller measures a queue nobody uses — both of which look like a healthy idle fleet. Leave it alone unless you are renaming the queue everywhere at once. |
| `SIVACOR_GIRDER_HOST` | `girder.$domain` (set in the stack) | Host the controller writes into worker user-data so a VM can reach Girder. Derived from `domain`; set it only when the API is served from somewhere else. |
| `SIVACOR_WORKER_TEMPLATE` | `/etc/sivacor/worker-cloud-init.sh` (set in the stack) | Path *inside the controller container* to the cloud-init template, bind-mounted from the checkout. **Required** — the controller refuses to start without it. Remember what the bind mount means: **one checkout serves both deployments**, so editing the template to change per-deployment behaviour reaches production on its next worker boot. That is why queue narrowing is a variable and not an edit. |
| `SIVACOR_EPHEMERAL_WORKER` | unset on the manager; `1` on a fleet VM | Makes a worker serve exactly one submission and exit. **Never set it on the manager** — `local_worker` is long-lived and must keep consuming. Set by cloud-init on autoscaled instances, not by you. Truthiness here is a real allow-list (`1`/`true`/`yes`), unlike `GIRDER_EMAIL_TO_CONSOLE`'s bare check, so `false` is correctly false. |

**One variable that looks missing and is not:** `SIVACOR_VOLUME_ID`. The controller injects it
per instance when that submission was granted a scratch volume, and cloud-init resolves the
device from it **by matching disk serials**, not by constructing one path -- it used to build
`/dev/disk/by-id/scsi-0QEMU_QEMU_HARDDISK_<id>`, which broke on 2026-09-04 when
`SIVACOR_OS_IMAGE` moved to a vanilla Ubuntu cloud image: no `hw_disk_bus` property means Nova
defaults to virtio, and the link is then `virtio-<first 20 chars of the id>`. **The disk bus is a
property of whatever image you name here**, so neither bus nor a full-length serial may be
assumed. **Empty is the
supported default** and is what every ordinary worker gets — the whole volume block in
`worker-cloud-init.sh` is inert without it. Setting it in `.env` would pin every worker in
the fleet to one volume; there is no case for that.

## Host rules and TLS

Every host rule **and the ACME certificate** derive from `domain`, so
`domain=test.sivacor.org` moves the whole stack to `*.test.sivacor.org` with no
file edits. Two things to know:

- A wildcard covers exactly one label. `*.sivacor.org` does **not** match
  `submit.test.sivacor.org`, which is why `tls.domains[0].main`/`.sans` are
  templated rather than pinned.
- Exactly one router requests the certificate — **`girder`**. Every other router
  carries a bare `tls=true` and is served from the resulting store by SNI, so
  those three labels decide TLS for the entire stack.

> **Why `girder` and not `traefik-secure`.** The request used to sit on the
> `traefik-secure` router, defined by labels on the `traefik` service — which
> carries `traefik.enable=false`. That flag makes the swarm provider discard
> **every** label on the service, so the router was never built, no certificate
> was ever requested, and `acme.json` stayed at `"Certificates": null` **with
> nothing logged** — nothing failed, nothing was attempted. Long-running
> deployments looked fine only because Traefik keeps renewing certificates
> already in its store; a fresh host had nothing to renew and silently served
> Traefik's self-signed default.
>
> The `traefik-secure` / `traefik` router labels are still on that service and
> still inert. Setting `traefik.enable=true` would activate them and publish the
> dashboard (behind the basicauth middleware already defined there), which looks
> like the original intent. Left off for now — the cert no longer depends on it.

The apex → docs and `feedback.$domain` → Qualtrics redirects used to live in
`traefik/extra.yml` as a **file provider**, which `docker stack config` never
interpolates — so they hardcoded `sivacor.org` and made any non-production host
serve production host rules and request ACME certs for them. They are now
traefik labels on the `vocabulary` service and follow `domain`. `extra.yml` and
the `file` provider are gone.

They sit on `vocabulary` only because a router needs *some* service to attach
to; `redirectregex` matches `^(.*)` and answers 302 before the backend is
consulted, which is how the old file-provider version worked with a service that
had zero servers. They also no longer carry their own `certResolver` — the
wildcard covers both the apex (as `main`) and `feedback.$domain` (as `*.`), so
this is two fewer certificates to issue.

`openpgpkey.$domain` serves the **Web Key Directory** (SIVACOR/documentation#36):
the TRS signing key, cut to one user ID per file, under
`/.well-known/openpgpkey/$domain/hu/`, so a verifier can run
`gpg --locate-external-keys editors@sivacor.org` and get the key from the domain
rather than from the TRO it is checking. Three things to know:

- It must be the `openpgpkey.` subdomain, not the apex. The `*.` record makes that
  name resolve, and once it does gpg uses only the subdomain URL and never falls
  back (checked with gpg 2.4.4) — the apex is GitHub Pages on production anyway.
- `make wkd` (part of `make dev`) rebuilds the tree in `volumes/wkd/` from **this
  deployment's** keyring and `GIRDER_SIVACOR_TRO_GPG_FINGERPRINT`, and publishes
  only user IDs at `$domain`. The test mirror's addresses are not at
  `test.sivacor.org`, so it publishes none and answers 404 — correct, since it is
  not the authority for them.
- The fingerprint is read from `.env`, which Girder itself reads only on first
  setup. **After rotating the key through the settings API, update `.env` too**, or
  the directory keeps publishing the old key. Check after any deploy with
  `gpg --auto-key-locate clear,wkd,nodefault --locate-external-keys editors@$domain`.

Every other path on that host, `/` included, is a 302 to `${DOCS_URL}docs/keys/`
(SIVACOR/documentation#45), so a person who follows the host name lands on the key's
documentation rather than nginx's welcome page. `DOCS_URL` must therefore end in `/`.

## Docker socket access — the host's GID, discovered at deploy time

`local_worker` is the one Swarm service that needs the docker socket, and it gets it
from its **primary group**: `user: "1000:${docker_group}"`, where the Makefile fills
`docker_group` from `getent group docker` on the deploying host. The host's GID does
**not** need to match anything baked into the image.

This replaces an older arrangement, recorded here because the old advice still
circulates: the image used to bake `groupadd -g 112 docker` as a literal, so the socket
worked only on a host whose docker GID was 112, and `GOSU_USER` /`docker_group` were
vestigial. A fresh JS2 Ubuntu 24.04 host came up with **127**, which is what retired the
"JS2 is always 112" assumption. The image's GID is now a build arg (`DOCKER_GID`,
default 112) and only a fallback; **do not `groupmod` the host to 112**.

- **Swarm cannot use `--group-add`** — `docker stack config` rejects compose's
  `group_add` — so the primary group is the only lever, hence the `user:` line.
- **The worker VM** passes `--group-add <discovered GID>` on `docker run` in
  `worker-cloud-init.sh` instead.
- **`GOSU_USER` on `girder` is still inert**: nothing in the image reads it (no `gosu`,
  no entrypoint script). It is WholeTale-era config kept only because removing it is a
  separate change.

If an analysis container cannot start with `PermissionError(13)` from docker-py, check
`docker service inspect wt_local_worker --format '{{.Spec.TaskTemplate.ContainerSpec.User}}'`
against `getent group docker | cut -d: -f3`.

## Pointing the UI at the right API

`submit` gets `PUBLIC_SIVACOR_API_URL=https://girder.${domain}/api/v1` from the
stack file, so it follows `domain` like everything else. Three things make this
worth knowing:

- **It is a runtime variable, not a build-time one.** The UI reads it through
  `$env/dynamic/public` and runs under `adapter-node` (`CMD ["node", "build"]`),
  so retargeting a deployment never needs an image rebuild.
- **A wrong name fails silently and dangerously.** `src/lib/api.ts:54` is
  `env.PUBLIC_SIVACOR_API_URL || 'https://girder.sivacor.org/api/v1'` — so a typo
  points the test UI straight at **production**, with no error. Several `.env*`
  files in `aea-sivacor` define a bare `SIVACOR_API_URL`, which is **not read**:
  `$env/dynamic/public` uses SvelteKit's `publicPrefix` (`PUBLIC_`), which is
  unrelated to the `envPrefix: 'SIVACOR_'` in `svelte.config.js`.
- **Verify what the browser actually got**, rather than trusting the container
  env — SvelteKit serves the public env as a real endpoint:

  ```sh
  curl -s https://submit.$domain/_app/env.js
  # export const env={"PUBLIC_SIVACOR_API_URL":"https://girder.test.sivacor.org/api/v1"}
  ```

Keep the `/api/v1` suffix: `api.ts:190` does `BASE_URL.replace('/api/v1', '')` to
build folder links.

> **Unrelated trap in the same service.** `svelte.config.js` sets adapter-node's
> `envPrefix: 'SIVACOR_'`, so the adapter reads `SIVACOR_PORT` / `SIVACOR_HOST` —
> **not** `PORT` / `HOST`. The `ENV PORT=3000` and `ENV HOST=0.0.0.0` lines in
> `aea-sivacor/Dockerfile` are therefore dead, and only work by coincidence
> because they match adapter-node's own defaults. Verified: `PORT=4000` is
> ignored and the app stays on 3000. If you ever need to move the port, set
> `SIVACOR_PORT` and update the Traefik `loadbalancer.server.port` label to match.

## `MASTER_KEY_HEX`

Wrapping key for the AES-GCM envelope encryption of a submission's env secrets.
The **server encrypts and the worker decrypts**, so `girder`, `local_worker` and
`beat` must all be given the same value.

Generate with:

```sh
openssl rand -hex 32
```

Both `girder_sivacor/utils.py` and `worker_plugin/lib.py` fall back to the same
hardcoded dummy key when it is unset, which is why an unconfigured deployment
appears to work: the two sides agree by accident, using a key that is public.

**Rotation hazard:** changing this value makes any *already stored* encrypted
secret undecryptable. Check for pending submissions holding secrets before
rotating, and do it in a quiet window.

## `REDIS_PASSWORD`

Redis is the celery broker/backend and the log pubsub. Off-box workers reach it
directly, so `6379` is now published and it runs with `--requirepass`. The
celery message carries an **admin-scoped Girder token in plaintext**, which makes
broker confidentiality a security boundary, not a nicety.

```sh
openssl rand -base64 24 | tr -d '/+='
```

Keep it URL-safe — it is interpolated into `redis://:PASSWORD@host:6379/` in nine
places, and `/`, `+`, `@` or `:` would need percent-encoding.

Declared as `${REDIS_PASSWORD:?…}`, so `docker stack config` **hard-fails** when
it is unset rather than rendering `--requirepass ""` — which would disable auth
on a published port. This is why an existing `.env` must gain the variable before
the next `make dev`.

> **Swarm cannot bind a published port to one interface.** `host_ip` is rejected
> by `docker stack config`, so `6379` listens on *every* address of the node,
> floating IP included. The tenant-only restriction **must** come from the JS2
> security group — allow 6379 from the project CIDR and nothing else. Verify from
> outside the project that it is unreachable; `requirepass` is the second layer,
> not the first.

Rotating it restarts every service that talks to Redis and drops whatever is
queued, so do it in a quiet window.

## `GIRDER_API_KEY`

**Not needed for `local_worker`, and normally left unset.**

The periodic sweeps on `sivacor.maintenance` (retention cleanup and the
stranded-submission reaper) are published by `beat` with no submission
attached, so they have no worker token to inherit. But the only consumer of
that queue is `local_worker`, which has `GIRDER_MONGO_URI` and Girder's model
layer — so it mints its own short-lived admin token
(`Token().createToken(admin, days=1)`) instead of being handed a standing
credential. Nothing to configure.

Set this only for a worker that consumes `sivacor.maintenance` **without**
MongoDB access — not a configuration that exists today. When set it takes
precedence over the local token.

```sh
curl -X POST -H "Girder-Token: $TOKEN" \
  "https://girder.$domain/api/v1/api_key?name=maintenance"
```

If neither is available (no `GIRDER_API_URL`, no key, no model layer) both
sweeps log a skip and return — they do not fail the worker, so the symptom is
silently unbounded submission retention and stranded jobs that never
transition out of `RUNNING`.

## Queues

`local_worker` consumes three queues; each is load-bearing:

| Queue | Why |
|---|---|
| `local` | Girder core's own task queue (`deleteFolderTask`, `importDataTask`, …). Core's `ensure_local_worker_available()` returns **HTTP 503** if nothing consumes it, so dropping it breaks submission deletion. |
| `sivacor` | Shared dispatch queue that new submissions are published to. |
| `sivacor.static-01` | This worker's private queue. After its first step a submission's chain is pinned here, because every later step works out of a local directory. Pinned by `SIVACOR_WORKER_QUEUE`. |

Periodic housekeeping (retention sweep, stranded-submission reaper) rides
`local`. All that matters is that it stays off `sivacor`, whose depth an
autoscaler reads as a count of submissions waiting for a worker. A dedicated
`sivacor.maintenance` queue was tried and dropped: `--concurrency` is one pool
shared across every queue a worker consumes, so a separate queue name gives the
reaper no reserved execution slot. Real isolation would need a separate worker
process, and at `-c 4` with a 30-minute threshold re-firing every 10 minutes,
the sweeps do not need one.


## Girder settings — the other plane, and the whole list

**This file is a `.env` reference, and `.env` is only half of the configuration.** Twenty-four
`sivacor.*` settings live in **MongoDB**, not in the environment, and the two planes behave
differently in the way that matters most: a `.env` change needs `make dev`, while almost
every setting below is read **per request or per controller tick**, so it takes effect
without a restart. The sections after this one cover the settings a *feature* introduced;
this is the complete list, so nothing is only documented in a plan.

**Values below are production's, read live 2026-08-22**, with the code default in brackets
where it differs (`girder_sivacor/settings.py` is the authority for defaults).

| Setting | Production | Effect |
|---|---|---|
| `sivacor.retention_days` | **14** [7] | Days before a submission folder **and its job** are deleted. **Also the window `/sivacor/volume_usage` can see** — shortening it silently shortens the accounting history. |
| `sivacor.max_runtime` | **168** h [24] | A run is stopped after this. Must stay *below* `SIVACOR_MAX_LIFETIME_HOURS` (180) or the VM is deleted under a live run. |
| `sivacor.heartbeat_timeout` | 30 min | No activity for this long ⇒ `reaped_no_heartbeat`. Generous on purpose: only the container run ticks it, so quiet stretches are whole pipeline steps. |
| `sivacor.assignment_timeout` | 60 min | Only meaningful under targeted assignment: how long a submission may wait for an instance before failing as `reaped_no_worker`. |
| `sivacor.targeted_assignment` | **true** | Whether the controller places submissions instead of publishing to the shared queue. **One setting because two processes must agree.** Disarming is no longer safe here — see *Queues*. **Public since girder-sivacor#160**: served unauthenticated by `GET /system/public_settings`, still admin-only to change. The UI reads it there: when it is `false`, the submission form offers neither worker size nor scratch disk (aea-sivacor#53), since the shared queue honours neither. A missing key, from a Girder before #160, keeps both. |
| `sivacor.worker_sizes` | 30/60 self-service, 125/250 gated | The size catalogue. See *Worker sizes* below. |
| `sivacor.worker_size_group_name` | `Large Workers` | Group whose members may pick a gated rung. Admins bypass. |
| `sivacor.volumes_enabled` | **true** | Scratch-volume master switch. See *Extra scratch disk*. |
| `sivacor.volume_total_gb` | **100** | Bounds a **single** request. See *Extra scratch disk*. |
| `sivacor.banner_enabled` | false | Shows `banner_message` across the UI. |
| `sivacor.banner_message` | `""` (cleared 2026-08-22) | **Read it before enabling.** The message persists after the banner is switched off, so flipping `banner_enabled` on republishes whatever was last written. It held an August 4–5 maintenance notice for two weeks after that window passed, invisible only because the banner was off. Clear it when you disable it, not when you next need it. |
| `sivacor.image_tags` | 10 repos — the built-in default, i.e. **not stored** | The analysis-image allow-list: what the submission form offers and what `submit_job` accepts. **Since girder-sivacor#156 it is the list itself** whenever `image_tags_url` is empty, and only the fallback for a failed fetch otherwise. Before that it was only ever *read*, as a fetch fallback; it was never overwritten. Its built-in value is stale: 10 images against the 18 `sivacor-repo-choice` serves. It has no Dynare, no Julia and no `stata19-mp`, and its R images stop at 4.5.2 while its Stata 18/19.5 tags are old. **Read *Upgrading past girder-sivacor#156* below before moving an image pin.** Editable on the plugin's config page. |
| `sivacor.image_tags_url` | did not exist (added by girder-sivacor#156) | YAML allow-list fetched every 4 h, with failed fetches retried after 5 min; `sivacor.image_tags` is served meanwhile, and the config page shows the error. **Empty (the default) means never fetch.** Before #156 every deployment fetched `sivacor-repo-choice`'s `main`, hardcoded. Point it at a **pinned commit** rather than a branch: a branch lets a merge there reach the deployment within 4 hours, with no deploy. Seeded from `SIVACOR_IMAGE_TAGS_URL` on first setup only. Editable on the plugin's config page. |
| `sivacor.tro_gpg_fingerprint` | set | TRS signing key. Seeded from `.env` **on first setup only** — see *Required*. |
| `sivacor.tro_gpg_passphrase` | set | Same. Never log it. |
| `sivacor.tro_profile` | 7 fields | The TRS certificate: identity, capabilities, owner, contact. Every TRO this deployment signs names it as the system that certified the run, and its capabilities back every claim in that TRO, so declare only what the deployment actually enforces. **Since girder-sivacor#157 it is editable on the plugin's config page**, as free-text JSON. Before that it took the settings API or `girder-shell`. Since #157 the validator also **requires the capabilities every run claims**: `trov:CanIsolateEnvironment`, `trov:CanPreventAuthorIntervention` and `trov:CanEnforceCapabilitiesTechnically`. A profile without one is refused when saved. A profile stored before #157 is not re-validated, so it is reported on the config page and in girder's startup log instead. `trov:CanProvideInternetIsolation` is optional: without it, `submit_job` refuses any stage that asks for network isolation. The page and the log also warn when the profile's `@id` (or its url) names `sivacor.org` on a deployment whose `core.server_root` is not under `sivacor.org`, or is unset. |
| `sivacor.stata_license` | set | Contents of `stata.lic`, fetched at run time by the step that needs it. Empty ⇒ Stata images cannot run. Seeded from `STATA_LICENSE_HOSTPATH` on first setup only. |
| `sivacor.mlm_license_file` | did not exist (added by girder-sivacor#158) | `MLM_LICENSE_FILE` for MATLAB (dynare) stages. Defaults to `27007@rtlicense1.uits.indiana.edu`, the server every container used to get hardwired, so an existing deployment is unchanged. A deployment with its own MATLAB license sets it through the settings API. Read by the worker at run time, so fleet workers need no cloud-init change. Blank values are refused; a missing one falls back to the default. A stage's own `MLM_LICENSE_FILE` still wins. Since #158 **only MATLAB stages get the variable**, and it is **masked** in the TRO's recorded `DockerRunArgs` on every deployment, the default included. Not seeded by `setup_girder.py`. |
| `sivacor.editors_group_name` | `Editors` | Group with editor privileges. |
| `sivacor.uploads_folder_name` | `Uploads` | Per-user upload folder name. |
| `sivacor.support_email` | [`support@sivacor.org`] (added after the 2026-08-22 read) | Where researcher-facing messages, mail and the web UI's Contact Support send people. **Public**: served unauthenticated by `GET /system/public_settings`, which is how the UI reads it. Deliberately separate from `core.contact_email_address`, which `GIRDER_ADMIN_EMAIL` pins as the mail *sender*. Seeded from `SIVACOR_SUPPORT_EMAIL` on first setup only, and only if that is set. |
| `sivacor.docs_url` | did not exist (added by girder-sivacor#160) | The documentation link in the three researcher mail templates and in the admin alert mails. Defaults to `https://docs.sivacor.org`, the URL that used to be hardcoded, so an upgrade changes nothing. A setting rather than derived from `$domain`, because there is one docs site and a test stack has none of its own. Must be an http(s) URL with a host; blank is refused. **Public**, like `support_email`. Seeded from `DOCS_URL` on first setup only, and only if that is set. |
| `sivacor.pseudonym_salt` | generated on first use (added after the 2026-08-22 read) | HMAC key for the pseudonyms a redacted chain job carries in place of a user id. **A secret** in the same class as `tro_gpg_passphrase`: never log, export or copy it. Never rotate it either, because that splits every cohort in two. **Deleting it is the kill switch**: every pseudonym ever written becomes unlinkable. |
| `sivacor.submission_collection_name` | `Submissions` | Collection holding submission folders. Renaming it orphans every existing submission. **Public since girder-sivacor#188**: the MCP server and the editor CLI find submission folders under it. |

**Write them as a urlencoded form, never as JSON.**

```sh
API=https://girder.$domain/api/v1
get()  { curl -s -H "Girder-Token: $TOKEN" "$API/system/setting?key=$1"; }
set_() { curl -s -X PUT -H "Girder-Token: $TOKEN" \
           --data-urlencode "key=$1" --data-urlencode "value=$2" "$API/system/setting"; }
```

**A JSON body returns 200 having changed nothing.** `PUT /system/setting` with
`Content-Type: application/json` is accepted and ignored, so the only symptom is a value
that never changes. A silent no-op has cost a whole end-to-end run twice, on `deploy-dev`
in 2026-08 (`aea-sivacor/e2e/lib.mjs`, `setSetting`). What that first helper sent was never
committed, so whether a JSON body was the cause there is not known. Measured directly
against the girder container (not through Traefik) on Girder 5.0.23
(`girder-sivacor:latest`, 2026-11-10):

| Request | Result |
|---|---|
| urlencoded body, `key`+`value` or `list` | stored |
| JSON body | **200, nothing stored** |
| query parameters, no body (`curl -X PUT -G`) | stored only with `-H 'Content-Length: 0'`; without it, **411** sent straight to Girder |
| `value=true` vs `value="true"` | a boolean vs a string, which a type-checking validator rejects |

This section used to blame the silent no-op on a *urlencoded* body and recommend the `-G`
form. On that version neither holds. Whatever the cause was then, read back what you wrote,
as `setup_girder.py` and `setSetting` both do. Note also that booleans must be real JSON
(`true`, not `"true"`), because where a validator does not check the type, a truthy string
arms the path it is trying to protect.

**On the manager, `girder-shell` is the better route** — no token, no URL encoding, and
there is no request body to get wrong:

```sh
docker exec -ti $(docker ps --filter=name=wt_girder -q) girder-shell
```
```python
from girder.models.setting import Setting
Setting().get("sivacor.banner_message")
Setting().set("sivacor.banner_message", "")   # returns the stored document
```

`set()` returns the document it wrote, so its output **is** the read-back — one step rather
than two, and it types the value the way Python does, so `""` is an empty string and `False`
is a boolean with no JSON round-trip to get wrong. It also bypasses the validators only in
the sense that it calls them directly; a bad value still raises. Use the REST route from off
the box, this one from on it.

**`setup_girder.py` will not update any of these on an existing deployment.** It exits at
its admin-user check on a database that already has an admin, saying *"nothing was
changed"*. So the `.env` variables that *seed* settings —
`GIRDER_SIVACOR_TRO_GPG_*`, `STATA_LICENSE_HOSTPATH` — are first-time-only, and every later
change goes through the API or `girder-shell`. The exceptions are the image allow-list and, since
girder-sivacor#157, the TRS profile (`sivacor.tro_profile`), which share a config page
(Admin console → Plugins → SIVACOR, `#plugins/sivacor/config`).

### Upgrading past girder-sivacor#156 — store the allow-list first

Images before #156 fetch the allow-list from `sivacor-repo-choice`'s `main`, hardcoded, and
read `sivacor.image_tags` only if that fails. Images from #156 on fetch **nothing** unless
`sivacor.image_tags_url` is set, and serve `sivacor.image_tags` as the list. On a deployment
that never stored that setting — production's 2026-08-22 reading suggests neither does —
moving the `GIRDER_SIVACOR_IMAGE` pin past #156 shrinks the allow-list to the stale built-in
default. The form then stops offering Dynare, Julia, `stata19-mp` and every R release after
4.5.2, and `submit_job` refuses them.

The new URL setting cannot be set ahead of the upgrade: the old image rejects a key it has
no validator for (`Invalid setting key`). Store the *list* instead. The old image accepts
that and ignores it while its fetch succeeds, and the new one serves it the moment it
starts:

```sh
# on the manager, BEFORE moving the image pin past #156; once per deployment
docker exec -i $(docker ps -q -f name=wt_girder) girder-shell <<'PY'
import requests, yaml
from girder.models.setting import Setting
from girder_sivacor.settings import PluginSettings as P
print("already stored:", Setting().findOne({"key": P.IMAGE_TAGS}) is not None)
url = "https://raw.githubusercontent.com/SIVACOR/sivacor-repo-choice/refs/heads/main/allowed_repos.yaml"
tags = yaml.load(requests.get(url, timeout=10).text, Loader=yaml.BaseLoader)  # strings, as #156 parses
print(len(tags), "images"); _ = Setting().set(P.IMAGE_TAGS, tags)
PY
```

Check after the upgrade that `curl -s https://girder.$domain/api/v1/sivacor/image_tags`
lists the same images as before. Then choose on the config page:
- **URL empty:** keep curating the list there.
- **Pinned commit:** follow `sivacor-repo-choice`, but only when you move the pin.
- **`main`:** the old behaviour, including its no-deploy path to production.

Both `.env` files pin the image by digest, so neither deployment crosses #156 by accident.

### Girder *core* settings, set from the environment

Distinct from the above: `docker-stack.yml` sets a handful of Girder **core** settings via
`GIRDER_SETTING_<KEY>` environment variables, which Girder reads at startup. They are not
`sivacor.*`, they are not in the table above, and they are how mail gets out — the channel
that tells a researcher their run finished.

Written out in full rather than abbreviated, so grepping for the name you see in
`docker-stack.yml` finds it here.

| Variable | Fed from | Purpose |
|---|---|---|
| `GIRDER_SETTING_CORE_SMTP_HOST` | `GIRDER_SMTP_HOST` | Mail relay (default `mail.spacemail.com`). |
| `GIRDER_SETTING_CORE_SMTP_PORT` | `GIRDER_SMTP_PORT` | Relay port (default `465`). |
| `GIRDER_SETTING_CORE_SMTP_USERNAME` | `GIRDER_SMTP_USERNAME` | Relay credential. |
| `GIRDER_SETTING_CORE_SMTP_PASSWORD` | `GIRDER_SMTP_PASSWORD` | Relay credential. **Secret** — it is in the service definition, so `docker service inspect` prints it. |
| `GIRDER_SETTING_CORE_SMTP_ENCRYPTION` | `GIRDER_SMTP_ENCRYPTION` | TLS/SSL/none (default `ssl`). Blank credentials plus `GIRDER_EMAIL_TO_CONSOLE` is the test-stack combination. |
| `GIRDER_SETTING_CORE_EMAIL_FROM_ADDRESS` | `GIRDER_ADMIN_EMAIL` | Envelope sender. Must be a mailbox the SMTP account may send as. |
| `GIRDER_SETTING_CORE_CONTACT_EMAIL_ADDRESS` | `GIRDER_ADMIN_EMAIL` | The address users are told to write to. |
| `GIRDER_SETTING_CORE_EMAIL_HOST` | `https://girder.$domain` | **Base URL Girder puts in the links it mails** — password resets, verification. Wrong here means mail that arrives and cannot be acted on, which no test of *sending* catches. |
| `GIRDER_SETTING_CORE_SERVER_ROOT` | `https://girder.$domain` | **Girder's API root**, and so the OAuth callback URL it sends to Globus/ORCID. That URL has to match the provider app's registered redirect URI, or login fails. Before this was set, Girder derived the same value from each request; production derived `https://girder.sivacor.org`, checked 2026-11-10. Also what girder-sivacor#157 compares the TRS profile's host against: unset, every startup warns that the deployment signs as SIVACOR. |
| `GIRDER_SETTING_CORE_REGISTRATION_POLICY` | stack file | Whether accounts self-register. Changing it changes who can reach the platform at all. |
| `GIRDER_SETTING_USER_QUOTA_DEFAULT_USER_QUOTA` | stack file | Per-user storage ceiling (docs say 10 GB). Unrelated to `sivacor.volume_total_gb`: this is the assetstore, that is scratch disk. |
| `GIRDER_LOCAL_FONTELLO_ARCHIVE` | stack file | Path to a vendored icon-font archive so the web client build does not fetch `fontello.com`. Infrastructure, not policy — leave it. It is listed here only so that finding it in the stack file does not send you looking for a setting it isn't. |

Because these are read at startup, changing one **does** need a redeploy — the opposite of
the `sivacor.*` plane above, which is the distinction worth keeping straight.

## Worker sizes, and who may pick a large one

Two Girder settings, not environment variables, because two processes have to agree
about them — see `03_worker_sizing_plan.md` P0.3 and S5.

| Setting | Default | What it does |
|---|---|---|
| `sivacor.worker_sizes` | one rung, `60 GB / m3.large / 16 vCPU`, ungated | The catalogue a submission may ask for. Each entry is `{memory_gb, flavor, vcpus, gated}`. `memory_gb` is the value on the wire and in an exported workflow; `flavor` never leaves the server. Read **once at startup** by the controller and validated against Nova, so editing it needs `docker service update --force wt_autoscaler`. |
| `sivacor.worker_size_group_name` | `Large Workers` | The group whose members may select a `gated` rung. Site admins bypass it. |

**You have to create the group yourself.** Nothing creates it — that is the point of
using a group, so granting access is an operator action in the Girder UI rather than a
code change. Until it exists, every gated rung is refused to every non-admin, which is
the safe direction but is indistinguishable from "you are not a member" to the
researcher. Girder's log says which it is: grep for `so no user may select a gated
worker size`.

Adding or removing a catalogue entry is a **compatibility event**: `memory_gb` is an
enum, so a workflow exported with `memory_gb: 125` fails to import once 125 is
withdrawn. That is deliberate — the alternative is silently re-mapping a run onto
hardware it was never tested on — but it means the catalogue is a published contract.
A submission already waiting for a withdrawn rung is failed promptly, naming the sizes
that remain, rather than ageing out against `sivacor.assignment_timeout`.

## Extra scratch disk (Cinder volumes) — approval is per user

Two Girder settings and one **per-user field**, not environment variables. Design and
rationale: `05_cinder_volumes_plan.md` V1/V3/V8.

| Setting | Default | What it does |
|---|---|---|
| `sivacor.volumes_enabled` | `false` | Master switch. With it off, a submission asking for `resources.disk_gb` is refused at submit time and one that does not ask is unaffected. Must be a real boolean — `"false"` is truthy, and the validator rejects a string for that reason. |
| `sivacor.volume_total_gb` | `0` | Gigabytes this deployment may spend on scratch volumes. **Set it well below the real quota** — see below. In C1 this bounds a single request; fleet-wide accounting against it is C3. |

**Both default off, and that is two separate acts.** Flipping the switch without
funding it refuses every request with a *capacity* message rather than silently
spending quota. "Not turned on" and "turned on and budgeted nothing" are different
states and read differently to the researcher.

**Know what the quota is shared with before setting `volume_total_gb`.** Read live
2026-08-21: the project has **10 volumes / 2000 GB**, of which **2 volumes and 1000 GB
are permanently spoken for** — production's `sivacor` volume is **800 GB and holds the
filesystem assetstore**, and the test mirror's `docker` volume is 200 GB. So the whole
feature has **8 volumes and 1000 GB**, and those gigabytes are the same ones production
would need to grow its assetstore. Deriving this setting from the quota guarantees a
collision with that. The **volume count** is the tighter of the two limits: with
`SIVACOR_MAX_INSTANCES=5`, five concurrent volumes fit inside 8 with three to spare, and
three is the entire margin for a leak.

```sh
openstack quota show --volume      # limits
openstack volume list --long       # what is already spent, and on what
```

**Approving a user is a REST call, and it is the only way.** The ceiling lives on the
user document (`sivacorMaxVolumeGb`); absent or `0` means not approved, which is every
account until you say otherwise. There is no Girder UI for it, and nothing else grants
it.

```sh
# grant 200 GB
curl -s -X PUT -H "Girder-Token: $TOKEN" \
  "$API/sivacor/user/<userId>/volume_quota?maxGb=200"
# revoke
curl -s -X PUT -H "Girder-Token: $TOKEN" \
  "$API/sivacor/user/<userId>/volume_quota?maxGb=0"
# what does a caller see for themselves?
curl -s -H "Girder-Token: $TOKEN" "$API/sivacor/volume_quota"
```

**A field rather than a group, unlike the worker-size gate**, because a group has no
per-member payload and the requirement here is a per-user *number* — "Alice may have
200 GB, Bob 50" is not expressible as membership.

**Site admins are NOT exempt here**, which is the opposite of `sivacor.worker_sizes`'
group gate. An admin who wants a volume sets their own field: the same operator action,
with the same record of what was granted, and it means the value an admin tests with is
the value a researcher would get.

**A request is rounded up to a multiple of 10 GB** before it is checked against the
ceiling, so a 195 GB ceiling grants at most 190. Rounding first is deliberate —
checking first would let a request slip past the ceiling it was checked against.

**Before granting a ceiling, read what the existing ones cost** (C5.2, live since
2026-08-22):

```sh
curl -s -H "Girder-Token: $TOKEN" "$API/sivacor/volume_usage" \
  | jq '.totals, (.users[] | {login, ceiling_gb, gb_hours, live_gb, submissions})'
```

Admin-only, and **derived rather than stored**: it reads job documents, so it reaches back
exactly as far as `sivacor.retention_days` and no further. Two readings that will otherwise
mislead you:

- **`gb_hours: 0` means *nothing retained*, not *nothing spent*.** A deleted submission takes
  its spend with it. The first production reading showed 0 across both approved accounts
  while a 20 GB volume had demonstrably run — that submission had been deleted.
- **Rows with zeroes are the point, not noise.** An approved account that has never used its
  allowance still holds it against the quota, and omitting it is how a second grant gets
  approved over the top of a first. The first reading of this endpoint found an approved
  account no document had recorded.

`gb_hours` brackets the *submission*, not the volume: the volume is created moments before
its instance and destroyed at the **reap**, up to ~20 min after the run ends. Good to within
a reap tail — a budget figure, not a billing record.

### Fleet-side variables

| Variable | Default | What it does |
|---|---|---|
| `SIVACOR_MAX_VOLUMES` | unset (off) | Cinder volumes this fleet may hold at once. A **third** headroom dimension after S6's vCPU and RAM. |
| `SIVACOR_MAX_VOLUME_GB` | unset (off) | Gigabytes it may hold. The **fourth**. |
| `SIVACOR_VOLUME_ORPHAN_GRACE_MINUTES` | unset (**off**) | How long an *unattached* volume of ours may exist before the sweep reclaims it. **Off means nothing looks for a leak.** |
| `SIVACOR_VOLUME_SIZE_GB` | unset | **Inert since C3.** Was the fixed size every worker got; the size now comes from each submission. Logged as a warning if set — remove it. |

**Set both below the real quota, and know what shares it.** Read live 2026-08-21: 10
volumes / 2000 GB for the project, of which **two volumes and 1000 GB are permanent** —
production's `sivacor` volume is 800 GB and holds the filesystem assetstore, the
mirror's `docker` is 200 GB. So the fleet has 8 volumes and 1000 GB, and with
`SIVACOR_MAX_INSTANCES=5` the **count** binds first, leaving three spare as the whole
margin for a leak. Deriving these from the quota would collide with the assetstore's
ability to grow.

```sh
openstack quota show --volume    # limits
openstack volume list --long     # what is spent, and on what
```

**Volumes require targeted assignment.** The size comes from the submission, and demand
read from queue *depth* has no submission behind it — so on an unarmed deployment no
volume is ever created, whatever a submission asked for. Arm
`sivacor.targeted_assignment` before enabling volumes, or a researcher's request is
accepted and silently not honoured.

**Turn the orphan sweep on, and set the grace in minutes.** It is the only thing that
notices a volume nothing is using. Since C2 the reap path deliberately does **not** try
to delete an attached volume — Nova refuses the detach while the server is in
`task_state deleting`, Cinder refuses to delete an attached volume, and attempting it
produced a `holds quota until reclaimed by hand` warning on *every* reap for a volume
Nova removed seconds later. `delete_on_termination` reclaims those, and is measured
doing so. The sweep is what catches the case where it does not.

**The grace is correctness, not politeness.** The create path makes the volume *before*
the instance — it has to, because the boot block needs the volume id in its user-data —
so every healthy volume is briefly unattached. Measured on the mirror: created 16:39:21,
attached by 16:40:02. A grace shorter than a boot would delete volumes that are about to
be used. **15 minutes** is a sane starting point: comfortably clear of a boot, and well
inside the eight-volume count quota.

Each reclaim is logged as a **warning**, not an info line, and names
`delete_on_termination` — because every one of them is either a leak that happened or the
bug that caused one, and a silent sweep is indistinguishable from a leak nobody noticed.

**A quota stop names which limit stopped it.** `volumes N+1 > M` or
`volume GB N+D > M`, never `max_instances` — the misattribution fixed on 2026-08-20 in
its original two dimensions. It is head-of-line by design (S7): a submission that does
not fit holds the line rather than being skipped, because skipping starves it.

## MCP server — researchers' own submissions from an AI assistant

`wt_mcp` lets a researcher drive **their own** submissions from an MCP client (Claude,
the MCP Inspector): list images and limits, submit a package uploaded in the web UI,
watch it, cancel it, read its logs and signed TRO. Every tool calls Girder as the
signed-in user, with an OAuth token Girder's `mcp_auth` plugin issued, so it can do
nothing the web UI could not. It cannot delete a submission, set secrets, or return a
TRO's HMAC key. Design: `12_mcp_server_plan.md` in development_notes; the server is
`sivacor.mcp` in sivacor-editor-tools.

**Two switches, and the order matters.**

1. **The service** — `SIVACOR_MCP_IMAGE` in `.env`, then `make dev`. Safe on its own:
   with sign-in closed, no client can obtain a token, and every request is refused.
2. **Sign-in** — the Girder setting `mcp_auth.enabled`. **Off by default and not
   seeded by `setup_girder.py`.** Turn it on only after the published privacy policy says
   what an AI assistant receives (12-P5 in the plan: §2, §5, §6 and §9 of the policy, with
   the banner §11 promises).

**What it needs from the backend image.** `GIRDER_SIVACOR_IMAGE` must carry
`girder-mcp-auth` (girder-sivacor#186, which also raises Girder to ≥ 5.0.25). The
per-user hourly submit limit (#187) and the published collection name (#188) are
needed as well. The first build with all three is `sha-b3ac986`,
`docker.io/xarthisius/girder-sivacor@sha256:f56b31c6dd3d919b3c978459b539b3c763e0bd4857980bc44da406c647f66b73`,
checked on 2026-12-22 to contain Girder 5.0.27 and `girder-mcp-auth` 0.2.0 with its web
client built. **Moving that pin is a whole-backend release**, not an MCP change: it ships
everything merged since the current pin. With `mcp_auth.enabled` off, the plugin is
inert.

**The image.** Build it from a sivacor-editor-tools checkout and push it yourself. Then pin
the digest the push prints:

```sh
docker build -t xarthisius/sivacor-mcp:sha-$(git rev-parse --short HEAD) .
docker push xarthisius/sivacor-mcp:sha-$(git rev-parse --short HEAD)
# -> export SIVACOR_MCP_IMAGE=docker.io/xarthisius/sivacor-mcp@sha256:...
```

**Girder settings on an existing deployment.** `setup_girder.py` seeds the first three
below only on a new database, and only when `SIVACOR_MCP_IMAGE` is set. Production
takes them by hand, with the `get`/`set_` helpers from *Girder settings* above:

```sh
get oauth.allowed_redirects            # READ THIS FIRST -- see below
set_ mcp_auth.issuer https://girder.$domain
set_ mcp_auth.resource_servers "[{\"url\": \"https://mcp.$domain/mcp\", \"name\": \"SIVACOR\"}]"
set_ oauth.allowed_redirects "[\"https://submit.$domain\", \"http://localhost:4200\", \"https://girder.$domain\"]"
get mcp_auth.issuer; get mcp_auth.resource_servers; get oauth.allowed_redirects
# later, as its own step, once the privacy policy is live:
set_ mcp_auth.enabled true
```

| Setting | Value | Why |
|---|---|---|
| `mcp_auth.issuer` | `https://girder.$domain` | The OAuth issuer, a bare origin. Must equal the service's `GIRDER_URL`. |
| `mcp_auth.resource_servers` | `[{url: https://mcp.$domain/mcp, name: SIVACOR}]` | **Exactly** the service's `MCP_URL`, as users type it. A mismatch is `invalid_target`, which claude.ai shows only as *couldn't finish connecting*. |
| `oauth.allowed_redirects` | submit UI, `localhost:4200`, Girder | MCP sign-in returns through `https://girder.$domain/api/v1/mcp_auth/continue/`. **Read the current value first.** If it is non-empty and lacks Girder's origin, MCP sign-in through Globus is refused. If it is **empty**, sign-in works, but every OAuth redirect on the site is open. Setting it closes that, and a missing entry then breaks the researchers' own login. So **log in through the submit UI immediately after setting it**, and put back the old value if that fails. |
| `mcp_auth.enabled` | `true`, last | Turning it **off later revokes nothing**: access tokens already issued keep working against the API for up to an hour (their lifetime). To cut clients off at once, revoke their grants on the plugin's admin page as well. |
| `mcp_auth.proxy_count` | leave at 1 | Traefik is the one proxy in front of Girder. The plugin's admin page warns if what it sees disagrees. |
| `mcp_auth.client_hosts` | leave empty | Any client may register; the consent screen is the gate. Restricting it to `claude.ai` also disables dynamic client registration, which the Inspector and Claude Code need. |
| `mcp_auth.allow_admins` | leave false | **Administrators cannot sign in through MCP**, by design. Test as an ordinary account. |

**Checking it.** These need no token:

```sh
docker service ps wt_mcp                      # 1/1, no restarts
curl -s https://mcp.$domain/.well-known/oauth-protected-resource/mcp   # names https://girder.$domain and the `sivacor` scope
```

Then, once sign-in is on, run the 12-P4 matrix from the plan as a non-admin account. It covers
connect, consent, `list_images`, submit, `get_status`, `cancel`, `get_artifacts`, refresh
and revoke.

**Turning it off.**
- **Sign-in:** `set_ mcp_auth.enabled false`, and revoke grants if it has to be immediate.
- **The service:** remove `SIVACOR_MCP_IMAGE` from `.env` **and**
  `docker service rm wt_mcp`. `make dev` deploys without `--prune`, so it never removes a
  service by itself.

**Never scale `wt_mcp` above 1.** The MCP SDK keeps sessions in process memory, and
Traefik has no sticky sessions here.

## The autoscaler

Runs the P3 controller as a stack service instead of a checkout plus a terminal on
the manager. `replicas: 1`, pinned to the manager node.

### Opt in with `SIVACOR_AUTOSCALING`

It lives in **`docker-stack.autoscaler.yml`**, a separate overlay merged on top of the
base stack, and `make dev` includes it only when `SIVACOR_AUTOSCALING` is set:

```sh
export SIVACOR_AUTOSCALING=1     # in .env
```

`make dev` prints which mode it is in — `--- autoscaling: ON ---` or `--- autoscaling:
off ---` — so the state is readable from the deploy rather than inferred.

**Why a separate file rather than a flag on the service.** `docker stack config`
interpolates the *whole* input before deploying anything, so the `OS_CLOUD:?` guard
would fail the **entire stack** when unset, not just that one service. Inline, the
stack could not be brought up at all without OpenStack credentials — which breaks
non-fleet deployments, and breaks the production rollout, where the stack deliberately
comes up **before** a fleet exists. Splitting also means unsetting the flag genuinely
removes `wt_autoscaler`, because `docker stack deploy` deletes services absent from the
merged file.

**Without the flag, the base stack needs no OpenStack anything** — no `clouds.yaml`, no
`OS_CLOUD`, no `SIVACOR_MANAGER_TENANT_IP`. Its only required variables are
`docker_group` and `REDIS_PASSWORD`.

For purely local development, `deploy-dev/` remains the right stack and is untouched by
any of this.

**⚠️ It is the highest-privilege service in the stack.** It holds an OpenStack
application credential and can create *and delete* instances across the whole
project — including the manager it runs on, and any hand-made debug VM.
`SIVACOR_MAX_INSTANCES` bounds what it creates; nothing bounds what it can delete
except the `sivacor-worker` tag it filters on. Treat `clouds.yaml` here the way the
GPG keyring is treated on `local_worker`.

**Never raise `replicas`.** Two controllers see the same queue depth and the same
fleet and both act on it: every submission gets two instances, and the allocation
burns at ~8 SU/hr per surplus VM until somebody notices. There is no leader election
and no locking — `replicas: 1` *is* the mutual exclusion.

### What it needs, and where each piece comes from

| | |
|---|---|
| OpenStack | `clouds.yaml` bind-mounted read-only + `OS_CLOUD`. `OS_*` variables work too — openstacksdk reads either — but a bind mount keeps one more credential out of `.env`. |
| Broker | `SIVACOR_REDIS_URL`, over the `celery` overlay by service name. |
| Job documents | `GIRDER_MONGO_URI`, over the `mongo` overlay. **No Girder API key.** |
| Notifications | `GIRDER_NOTIFICATION_REDIS_URL`, same value again. Creating the head step's child job makes Girder emit a user notification; unset, `girder.notification` tries `localhost:6379` and logs a `ConnectionError` traceback on every assignment. Caught, so the chain still goes out — but a traceback per submission in the log an operator reads to judge fleet health is not free. |
| Publishing chains | `GIRDER_WORKER_BROKER` + `GIRDER_WORKER_BACKEND`, the same values `girder` and `local_worker` get. Only used once targeted assignment is armed, and then load-bearing: the controller builds the submission's chain itself and publishes it to the chosen instance's private queue. Missing, the claim still succeeds and the publish raises — the submission is bound to a worker that is never told, and waits for the reaper. |
| Whether it assigns at all | The Girder setting `sivacor.targeted_assignment`, read from Mongo every tick. **Deliberately not an environment variable**: `submit_job` reads the same value to decide whether *it* publishes, and any state where the two disagree is broken — both publishing puts two workers on one workspace, neither means nothing runs while the fleet reads as healthy and idle. One document cannot disagree with itself. Flipping it takes effect within one interval, with no redeploy, and the controller logs the transition. |
| Which shapes it may boot | The Girder setting `sivacor.worker_sizes`, read **once at startup** and validated against Nova. Editing it therefore requires `docker service update --force wt_autoscaler`; the arm flag above does not. The asymmetry is deliberate: the arm flag must be per-tick so both processes agree within one interval, while the catalogue must not be, because the startup check is what stands between a flavour typo and a tripped circuit breaker — three failed creates stop the whole fleet — and a per-tick check would either re-hit Nova every 30 s or be skipped. Confirm a restart took by grepping for `worker sizes validated against Nova`. Read through Girder's model layer, so a deployment that never wrote the setting gets the plugin's own default rather than an empty catalogue. |
| Worker template | `./worker-cloud-init.sh` bind-mounted read-only. Not baked into the image: it is a deployment artifact that changes far more often than the controller, and two artifacts that must agree is the trap that ruled out a Packer image. |
| Worker secrets | `MASTER_KEY_HEX` + `REDIS_PASSWORD`, injected into user-data. Must match the manager byte for byte. |

### `SIVACOR_MANAGER_TENANT_IP` is discovered, not configured

`make dev` derives it from `ip -4 route get 1.1.1.1` and prints
`--- manager tenant ip: ... ---`. An explicit value in `.env` still wins, exactly as
with `docker_group`.

It is discovered for the same reason: it is a property of *this* host, it changes on
every test-mirror rebuild, and a stale value fails silently — workers boot fine and
then cannot reach the broker. Storing it in `.env` made it a standing per-session edit.

`route get` rather than a named interface, because `enp1s0` is not a constant across
hosts. On an OpenStack instance the NIC carries the **fixed** address; a floating IP is
NAT'd by the neutron router and never appears on the interface, so the source address
of an outbound route is exactly the tenant IP and the floating IP cannot be picked up
by mistake.

The `:?` guard in `docker-stack.yml` stays, so a hand-run `docker stack deploy` that
bypasses the Makefile still fails loudly instead of deploying a worker template
pointing at nothing.

**One place still holds a hardcoded copy**: `worker-cloud-init.sh`'s `MANAGER_TENANT_IP`
in the config block. That is only a fallback for a manual `launch-worker.py` run
without `--manager-ip`; the autoscaler always injects the discovered value, so the
stack path no longer depends on it.

### Two Redis paths, deliberately

`SIVACOR_REDIS_URL` is how the *controller* reaches the broker; the stack points it at
the `redis` service name on the overlay. `SIVACOR_MANAGER_TENANT_IP` is what gets
written into *worker* user-data, and a worker is off-box, so it must be the manager's
tenant address — never `redis`, never the floating IP.

Keeping them separate is what lets the autoscaler run on **production without
publishing Redis 6379**, which the P0 rollout deliberately does not do yet.

### Why the database and not the REST API

Two reasons, and the second is the one that bit:

1. **No credential to bootstrap.** An admin API key cannot exist until after Girder
   has been started once, so a fresh deployment could not bring the stack up in a
   single pass.
2. **No endpoint semantics to get wrong.** `GET /job` defaults `userId` to the
   authenticated caller and submissions belong to the researchers who made them, so
   it returned `200` and an empty list on every tick — silently, for the controller's
   entire life. A query has no hidden scoping.

This does **not** contradict the rule that housekeeping sweeps must stay HTTP calls.
That rule is about *writes*: failing a submission has to fire
`jobs.job.update.after`, which is bound only in the Girder server process. The
autoscaler only reads.

### Pin the image before merging to main

CI pushes `latest` from `main`, and both stack files default to `latest` — so merging
would change what production runs without anyone deploying. Since P0.5 the controller
shares the **girder-sivacor** image, so this is now the same pin that governs `girder`,
`beat` and `local_worker`, and one variable covers all four:

```sh
docker service inspect --format '{{.Spec.TaskTemplate.ContainerSpec.Image}}' wt_autoscaler
# -> export GIRDER_SIVACOR_IMAGE=docker.io/xarthisius/girder-sivacor@sha256:...
```

`girder-sivacor`'s workflow pushes an immutable `sha-<short>` tag for exactly this
purpose. It did **not** before 2026-08-13 — it pushed `latest` only, so pinning by tag
was impossible and this instruction could not be followed for anything on that image.
Adding it was part of P0.5, because consolidating onto a `latest`-only image would have
put the fleet controller behind the very failure mode this section warns about.

### Logs are secret-bearing until proven otherwise

`-v` raises only this package's logger, and the library loggers are pinned at INFO so
request bodies can no longer be logged — a Nova `POST /servers` body is base64, not
encryption, and one decode yields `MASTER_KEY_HEX` and `REDIS_PASSWORD` in cleartext.
That happened once. The container's default is quiet; add `-v` to the service's
`command:` when debugging, and check the output before pasting it anywhere.
