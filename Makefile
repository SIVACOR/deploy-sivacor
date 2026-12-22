.PHONY: clean dirs dev images wkd \
	restart_worker restart_girder status update_src 

SUBDIRS = src volumes/base volumes/licenses volumes/tmp
TAG = latest
MEM_LIMIT = 2048
NODE = node --max_old_space_size=${MEM_LIMIT}
NG = ${NODE} ./node_modules/@angular/cli/bin/ng
YARN = /usr/local/bin/yarn

images:
	docker pull traefik:alpine
	docker pull mongo:4.4
	docker pull redis:latest
	docker pull node:carbon-slim
	docker pull xarthisius/girder:$(TAG)

# The autoscaler's diagnostics directory is the one bind-mount source that lives
# OUTSIDE this checkout, so $(SUBDIRS) cannot create it -- and a missing bind source
# does not degrade the controller, Swarm REJECTS the task outright:
#
#   invalid mount config for type "bind": bind source path does not exist
#
# The stack then looks healthy except for `wt_autoscaler 0/1`, i.e. a fleet that boots
# nothing while everything else is green. Found on the test mirror on 2026-08-19, the
# first rebuild after the controller moved onto this image, and it would recur on every
# rebuild after that -- the home directory is new each time. The path is read from .env so it tracks whatever docker-stack.autoscaler.yml
# is given, and defaults to the same value that file does.
#
# chown 1000:1000, not `id -u`: the girder-sivacor image runs as uid 1000 (girder)
# whoever deploys it, and the failure of getting this wrong is the quiet one the
# compose comment describes -- one warning per reap and an empty directory when someone
# finally goes looking for a dump.
#
# The redis data directory is the same kind of outside-the-checkout bind source, and
# its default is where production mounts its external volume. NOT chowned: the redis
# entrypoint fixes ownership of /data itself, and re-owning a live broker's data from
# here is exactly the kind of thing a redeploy must never do. `mkdir -p` on the
# existing production directory is a no-op.
#
# The GPG keyring is deliberately checked, not created. An empty directory would
# satisfy the bind mount, local_worker would start, and every submission would then
# fail at its very last step, run_tro("sign") -- after the whole analysis had run.
dirs: $(SUBDIRS)
	@touch traefik/acme.json && chmod 600 traefik/acme.json
	@if [ -f ./.env ]; then . ./.env; fi; \
	  d="$${SIVACOR_DIAGNOSTICS_HOSTPATH:-/home/ubuntu/sivacor-diagnostics}"; \
	  sudo mkdir -p "$$d" && sudo chown 1000:1000 "$$d"; \
	  r="$${REDIS_DATA_HOSTPATH:-/home/ubuntu/redis_data}"; \
	  sudo mkdir -p "$$r"; \
	  g="$${GNUPG_HOSTPATH:-/home/ubuntu/.gnupg}"; \
	  if ! sudo test -d "$$g"; then \
	    echo "No GPG keyring at $$g. It holds the TRS signing key that signs every TRO;" >&2; \
	    echo "create it, or point GNUPG_HOSTPATH in .env at the one you have." >&2; \
	    exit 1; \
	  fi

$(SUBDIRS):
	@sudo mkdir -p $@
	@sudo chown -R $$(id -u):$$(id -g) $@

# The Web Key Directory the `openpgpkey` service serves (build-wkd.sh has the
# layout). Rebuilt on every deploy from the deployment's own keyring, so it can
# only ever publish the key this deployment signs with, and a test mirror never
# publishes production's.
#
# Exported AS THE KEYRING'S OWNER, never as root: gpg may write trustdb or lock
# files into its homedir, and a root-owned one there would make local_worker
# (uid 1000) fail at run_tro("sign") -- the same last-step failure `dirs` guards
# against. Only the public key is exported, so no agent is started.
#
# The fingerprint comes from .env, which girder only reads on first setup
# (ENVIRONMENT.md); if the key is ever rotated through the settings API, update
# GIRDER_SIVACOR_TRO_GPG_FINGERPRINT too, or this keeps publishing the old one.
# An unknown fingerprint exports nothing and build-wkd.sh refuses, so a typo
# stops the deploy instead of publishing an empty directory.
wkd: dirs
	@. ./.env; \
	  g="$${GNUPG_HOSTPATH:-/home/ubuntu/.gnupg}"; \
	  fpr="$${GIRDER_SIVACOR_TRO_GPG_FINGERPRINT:?is not set in .env}"; \
	  sudo -u "#$$(sudo stat -c %u "$$g")" gpg --homedir "$$g" --batch \
	    --export-options export-minimal --export "$$fpr" | \
	  ./build-wkd.sh "$$domain" volumes/wkd

services: dirs wkd

# Discovered here, not stored in .env: the docker group's GID is a property of THIS
# host, and a stale value in .env is invisible until analysis containers stop
# starting. local_worker's `user:` needs it because Swarm has no group_add. Exported
# after sourcing .env so an explicit value there still wins if a host needs one.
#
# SIVACOR_MANAGER_TENANT_IP is the same kind of value and the same kind of hazard,
# which is why it is discovered the same way. It is the address the autoscaler writes
# into worker user-data, so a stale one produces workers that boot fine and then fail
# to reach the broker -- and on the test mirror it changes on every rebuild, which
# made it a standing per-session edit (10.3.37.91 -> .197 -> ...).
#
# `route get` rather than a named interface: the plan's old recipe was
# `ip -4 addr show dev enp1s0`, and the interface name is not a constant across hosts.
# On an OpenStack instance the NIC carries the FIXED (tenant) address -- a floating IP
# is NAT'd by the neutron router and never appears on the interface -- so the source
# address of any outbound route is exactly the value wanted here, and the floating IP
# cannot be picked up by accident.
#
# SIVACOR_WORKER_IMAGE is derived from GIRDER_SIVACOR_IMAGE because they are the SAME
# image: one girder-sivacor build serves girder, beat, local_worker and every worker VM.
# Two independently-settable variables holding one value is a drift generator -- update
# the pin for the manager, forget the fleet, and you get manager/worker version skew,
# silently, which is the P0.3 plugin/stack failure with a different pair of nouns. An
# explicit value still wins, for the one legitimate case: deliberately testing a new
# worker image against the current manager.
#
# The nested fallback repeats docker-stack.yml's own default rather than resolving to
# empty. Empty is not neutral here -- the autoscaler skips the injection when the value
# is blank (`if worker_image:`), so the VM falls through to worker-cloud-init.sh's
# built-in default, and an unpinned deployment would quietly run a DIFFERENT image on
# its workers than on its manager. Shell `:-` nests; compose interpolation does not,
# which is why this cannot live in the compose file.
#
# SIVACOR_MANAGER_QUEUES defaults by topology, because the right answer depends on
# whether anything else runs submissions. Without the fleet the manager is the only
# worker, so it must consume `sivacor` or no submission ever starts. With the fleet it
# must NOT, or it keeps running analysis containers itself. Production and the mirror
# both set it explicitly, so neither is reached by this default. The compose file's
# own fallback stays the fleet value, so a bare `docker stack deploy` never turns the
# manager back into a worker.
#
# SIVACOR_DEPLOYMENT defaults to `domain` for the same reason those two are derived:
# it is a property of this deployment, and the failure it prevents is silent. It is the
# tag the autoscaler puts on the instances it owns and requires of the ones it will
# delete, so production and the test mirror -- one OpenStack project, D3 -- stop seeing
# each other's workers as capacity to count and SHUTOFFs to reap. Derived rather than
# defaulted inside the compose file because compose interpolation does not nest
# (`${A:-${B}}` is not portable), and set here rather than left to `.env` so a host that
# forgets the line still gets a distinct namespace instead of a shared one.
# SIVACOR_MCP_IMAGE is the MCP server's switch as well as its pin, the way
# SIVACOR_AUTOSCALING is the fleet's: set, docker-stack.mcp.yml is merged; unset, it is
# not. Unsetting it later does NOT remove a running wt_mcp -- `docker stack deploy`
# without --prune leaves services absent from the file alone -- so turning it off is
# `docker service rm wt_mcp` (ENVIRONMENT.md, "MCP server").
dev: services
	. ./.env && export docker_group="$${docker_group:-$$(getent group docker | cut -d: -f3)}" && \
	  export SIVACOR_MANAGER_TENANT_IP="$${SIVACOR_MANAGER_TENANT_IP:-$$(ip -4 route get 1.1.1.1 | awk '{for(i=1;i<=NF;i++) if($$i=="src") {print $$(i+1); exit}}')}" && \
	  export SIVACOR_DEPLOYMENT="$${SIVACOR_DEPLOYMENT:-$${domain}}" && \
	  export SIVACOR_WORKER_IMAGE="$${SIVACOR_WORKER_IMAGE:-$${GIRDER_SIVACOR_IMAGE:-docker.io/xarthisius/girder-sivacor:latest}}" && \
	  if [ -n "$${SIVACOR_AUTOSCALING:-}" ]; then q=local,sivacor.static-01; else q=local,sivacor,sivacor.static-01; fi && \
	  export SIVACOR_MANAGER_QUEUES="$${SIVACOR_MANAGER_QUEUES:-$$q}" && \
	  autoscaler=""; \
	  if [ -n "$${SIVACOR_AUTOSCALING:-}" ]; then \
	    autoscaler="--compose-file docker-stack.autoscaler.yml"; \
	    echo "--- autoscaling: ON (fleet instances will be created and deleted) ---"; \
	    echo "--- fleet owned by: sivacor-deployment:$${SIVACOR_DEPLOYMENT} ---"; \
	    echo "--- worker image: $${SIVACOR_WORKER_IMAGE} ---"; \
	  else \
	    echo "--- autoscaling: off (set SIVACOR_AUTOSCALING=1 in .env to enable) ---"; \
	  fi; \
	  mcp=""; \
	  if [ -n "$${SIVACOR_MCP_IMAGE:-}" ]; then \
	    mcp="--compose-file docker-stack.mcp.yml"; \
	    echo "--- MCP server: ON at https://mcp.$${domain}/mcp, image $${SIVACOR_MCP_IMAGE} ---"; \
	    echo "--- (sign-in stays closed until Girder's mcp_auth.enabled; see ENVIRONMENT.md) ---"; \
	  else \
	    echo "--- MCP server: off (set SIVACOR_MCP_IMAGE in .env to enable) ---"; \
	  fi; \
	  echo "--- docker group on this host: $${docker_group} ---" && \
	  echo "--- manager tenant ip: $${SIVACOR_MANAGER_TENANT_IP} ---" && \
	  echo "--- manager queues: $${SIVACOR_MANAGER_QUEUES} ---" && \
	  docker stack config --compose-file docker-stack.yml $${autoscaler} $${mcp} | docker stack deploy --compose-file - wt
	cid=$$(docker ps --filter=name=wt_girder -q);
	while [ -z $${cid} ] ; do \
		  echo $${cid} ; \
		  sleep 1 ; \
	    cid=$$(docker ps --filter=name=wt_girder -q) ; \
	done; \
	true
	. ./.env && ./setup_girder.py

restart_girder:
	docker exec --user=root -ti $$(docker ps --filter=name=wt_girder -q) touch /venv/lib/python3.12/site-packages/requests/__init__.py

restart_worker:
	docker exec --user=root -ti $$(docker ps --filter=name=wt_girder -q) pip install -e /gwvolman
	docker service update --force --image=$$(docker service inspect wt_celery_worker --format={{.Spec.TaskTemplate.ContainerSpec.Image}}) wt_celery_worker

tail_girder_err:
	docker exec -ti $$(docker ps --filter=name=wt_girder -q) \
		tail -n 200 /home/girder/.girder/logs/error.log

reset_girder:
	docker exec -ti $$(docker ps --filter=name=wt_girder -q) \
		python3 -c 'from girder.models import getDbConnection;getDbConnection().drop_database("girder")'

clean:
	-docker stack rm wt
	limit=15 ; \
	until [ -z "$$(docker service ls --filter label=com.docker.stack.namespace=wt -q)" ] || [ "$${limit}" -lt 0 ]; do \
	  sleep 2 ; \
	  limit="$$((limit-1))" ; \
	done; true
	limit=15 ; \
	until [ -z "$$(docker network ls --filter label=com.docker.stack.namespace=wt -q)" ] || [ "$${limit}" -lt 0 ]; do \
	  sleep 2 ; \
	  limit="$$((limit-1))" ; \
	done; true
	for dir in volumes/mountpoints/* ; do \
	  for subdir in $$dir/* ; do \
	    sudo umount -lf $$subdir || true ; \
	  done \
	done; true
	for dir in ps workspaces homes base versions runs mountpoints ; do \
	  sudo rm -rf volumes/$$dir ; \
	done; true
	-docker volume rm wt_mongo-cfg wt_mongo-data
	rm -rf traefik/certs || true
