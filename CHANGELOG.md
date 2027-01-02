# Changelog

All notable changes to `juniper-deploy` will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

### Changed

- **The Helm chart stops juniper-data's old pod before it starts the new one** (chart 4.1.1, the `Recreate` strategy), so an
  upgrade that changes the pod takes juniper-data down until the new pod is ready. Kubernetes' default ran both at once on one
  datasets volume. juniper-data releases after 0.19.1 lock other files than 0.19.1 does (juniper-data#595), so the two would
  overwrite each other's metadata: side by side they kept 405 of 600 updates.
  - **If Helm 4 installed your release from an older chart, patch the Deployment once before you upgrade**, or `helm upgrade`
    fails with `spec.strategy.rollingUpdate: Forbidden`. The command is in `docs/USER_MANUAL.md`, "Managing the Release".

- **`juniper-canopy` is pinned to `0.14.0`**, in `docker-compose.yml` and `k8s/helm/juniper/values.yaml`. The pin was `0.12.0`,
  so this also brings 0.13.0's changes. The Overtoad asked for the pin on 2026-12-31.
  - **BREAKING with an API key, as in the `full` profile and the chart's defaults: the dashboard asks for a sign-in.** Enter
    the key in `secrets/canopy_api_key.txt`, or `secrets.data.canopy_api_key` under Helm. Scripts that send `X-API-Key` are
    unaffected, and the `demo` and `dev` profiles, which set no key, open as before.
  - **canopy uses the stack's Redis**: sign-ins and CSRF tokens outlive a restart of canopy, and the **Redis** tab reads `UP`.
    If Redis is down when canopy restarts, users sign in again.
  - canopy answers `400` to a domain name it is not told of; list yours in `JUNIPER_CANOPY_ALLOWED_HOSTS`. The chart does this
    for its ingress hosts.
  - `scripts/test_k8s.sh` checks that canopy reports Redis `UP` and that a sign-in outlives a restart of canopy.
  - **The image, verified on GHCR 2026-12-31**: the tag resolves to an index with linux/amd64 and linux/arm64,
    `sha256:bd93dee9…`, and `org.opencontainers.image.revision` is the release's commit (`72141160`).
    `scripts/test_canopy_recurrence_smoke.sh --published` and `scripts/test_k8s.sh --published` pass on it.

- **BREAKING: the Helm chart runs its own Redis, with TLS and a password** (chart 4.0.0; step 2 of juniper-ml's
  `notes/JUNIPER_2026-12-31_JUNIPER-CANOPY_REDIS-CONNECTION-DESIGN.md`). It replaces the Bitnami subchart.
  - The image is the official `redis:7.4-alpine`, pinned by digest; `bitnamilegacy/redis` gets no security fixes.
  - It serves TLS only. The chart makes the certificate at install and keeps it on upgrades, or takes yours from
    `redis.tls.existingSecret`, which Argo CD needs.
  - **`secrets.data.redis_password` is required while `redis.enabled` and `auth.requireAuth` are `true`**, and an `existingSecret` needs
    a `redis_password` key. The placeholder password is gone, and juniper-canopy gets the password in a file, no longer in
    `REDIS_URL`.
  - Its NetworkPolicy admits juniper-canopy alone; the subchart's admitted every pod.
  - It keeps nothing on disk, and drops what expires soonest when it reaches `redis.maxmemory` (64 MB).
  - The `redis.auth`, `redis.master` and `redis.architecture` values are gone, and so is
    `global.security.allowInsecureImages`, which only the subchart needed. The Service was `<release>-redis-master`.
  - `scripts/test_k8s.sh` checks all of this from juniper-canopy's pod and from a pod outside the release.

- **juniper-canopy gets a fixed key for its session cookies**, `JUNIPER_CANOPY_SESSION_SECRET_KEY_FILE`, so sign-ins kept in Redis
  outlive its restart (step 3 of `notes/JUNIPER_2026-12-31_JUNIPER-CANOPY_REDIS-CONNECTION-DESIGN.md`). 0.13.0 and earlier ignore it.
  - Compose: `scripts/prepare_secrets.bash` makes `secrets/canopy_session_key.txt` once per host. Run `make prepare-secrets` before
    a bare `docker compose up`: the file has to exist.
  - Helm (chart 4.1.0): the chart makes a Secret at install and keeps it on upgrades. `canopy.session.existingSecret` replaces it.

### Security

- **The compose stack's Redis takes a password** (step 2 of juniper-ml's
  `notes/JUNIPER_2026-12-31_JUNIPER-CANOPY_REDIS-CONNECTION-DESIGN.md`), from `secrets/redis_password.txt`; juniper-canopy gets the
  same file. `scripts/prepare_secrets.bash` writes it from `REDIS_PASSWORD` in `.env.secrets.enc`. **Until that entry exists
  the file is empty and Redis asks for no password, as before.** Run `make prepare-secrets` before a bare
  `docker compose up`: the file has to exist.
  - Redis runs as uid 1000, was 999, so that it can read the file. It stores nothing on disk.
  - `REDIS_MAX_MEMORY` (default `100mb`) now works; the documents named it, and nothing read it.

### Added

- **The Helm chart tells juniper-canopy the names its ingress serves**: `JUNIPER_CANOPY_ALLOWED_HOSTS`, a JSON list of
  `canopy.ingress.hosts`, set while the ingress is enabled. juniper-canopy releases after 0.12.0 answer 400 to a domain
  name they are not told of (juniper-canopy#896); 0.12.0 ignores the variable. A value in `canopy.env` replaces it.
- **CI runs the unit tests on Python 3.12, 3.13, 3.14 and 3.15, and the 3.15 leg blocks nothing.**
  Phase 1 of the ecosystem's Python 3.15 migration: the Overtoad's request of 2026-11-14 that 3.15
  checks report results without blocking commits, merges or deployments, and the ruling the same
  day that juniper-deploy gets a 3.12-3.15 matrix. `ci.yml`'s `tests` job, which ran on 3.12 alone,
  becomes a matrix:
  - **The 3.12 leg still posts `Unit Tests`**, the version-less context ruleset 14715370 requires.
    The job name is an expression on `matrix.python-version`, which GitHub uses verbatim instead of
    appending the leg's values. The other legs post `Unit Tests (Python 3.13)`, `(Python 3.14)` and
    `(Python 3.15)`. The ruleset required none of them at first. Since 2026-11-15 it also requires
    `Unit Tests (Python 3.13)` and `(Python 3.14)` (the Overtoad's ruling, "Require both"), and
    `(Python 3.15)` is in no ruleset.
  - **3.13 and 3.14 block merges** through the Quality Gate, which reads `needs.tests.result`. 3.15
    is an `include` entry with `experimental: true` under the job-level
    `continue-on-error: ${{ matrix.experimental == true }}`, so a red 3.15 leg leaves the job's
    result at `success`: the pattern juniper-data#538 measured (run 43655144734).
  - The workflow script-path lint, the juniper-ci-tools install and the AGENTS.md header lint check
    the repository, not the interpreter, so they run on the 3.12 leg only.
  - Unchanged: every other job, which still runs on `env.PYTHON_VERSION` (3.12), `Dockerfile.test`
    (`python:3.12-slim`, what `make test` runs) and every image. `Pre-commit` has since gained 3.13
    and 3.14 legs (the next entry); no pre-commit leg runs 3.15 in phase 1, by the Overtoad's ruling.
  - `docs/testing/TESTING_QUICK_START.md` describes the matrix.

- **CI's `Pre-commit` job runs on Python 3.12, 3.13 and 3.14, and every leg blocks merges.** The
  Overtoad asked on 2026-11-15 that it "also run on 3.13 and 3.14, with these checks treated the same
  as the existing 3.12 check"; every other Juniper repository already runs its pre-commit on
  3.12-3.14. `ci.yml`'s `pre-commit` job, which ran on `env.PYTHON_VERSION` (3.12) alone, becomes a
  three-leg matrix:
  - **The 3.12 leg still posts `Pre-commit`**, the version-less context ruleset 14715370 requires.
    The job name is an expression on `matrix.python-version`, as the `tests` job's is. The other legs
    post `Pre-commit (Python 3.13)` and `Pre-commit (Python 3.14)`, which the ruleset has also
    required since 2026-11-15, after this change merged.
  - **All three legs block**, through the Quality Gate's hard check of `needs.pre-commit.result`:
    no leg is `experimental`, and the job has no `continue-on-error`.
  - Each leg sets up its own Python and keys its hook cache on that version, because pre-commit
    builds the Python hook environments (pre-commit-hooks, shellcheck-py, yamllint) with the
    interpreter it runs under.
  - No pre-commit leg runs 3.15 (the Overtoad's phase-1 ruling of 2026-11-14). `AGENTS.md` § CI/CD
    Pipeline names the three contexts.

- **An AppArmor-interface preflight runs before every bring-up (`scripts/preflight_apparmor.sh`;
  `make apparmor-preflight`).** On yamaguchi, `make up` created every container and started none:
  *"Could not check if docker-default AppArmor profile was loaded: open
  /sys/kernel/security/apparmor/profiles: no such file or directory"*. The cause was a missing mount,
  not a missing profile. A root `umount -a`-like event on 2026-10-27 took securityfs off
  `/sys/kernel/security`. PID 1 mounts it at boot and nothing remounts it. dockerd decides once, at
  start, that the host supports AppArmor, so it kept checking the absent interface before every
  start. Analysis and remedy are in juniper-ml:
  `notes/JUNIPER_2026-11-07_JUNIPER-ECOSYSTEM_YAMAGUCHI-SECURITYFS-UNMOUNT-ROOT-CAUSE-ANALYSIS.md` and
  `…-API-FILESYSTEM-REMOUNT-RUNBOOK.md`.
  - `make up`, `demo`, `dev`, `monitor` and `obs-demo` run the preflight after the existing three and
    before `docker compose up`.
  - It reads the AppArmor module parameter, the mount table, the interface file, and
    `docker info`'s SecurityOptions. It needs no root and changes nothing.
  - It **fails** when AppArmor is enabled and the interface is missing, whether dockerd still uses
    AppArmor (every start fails) or no longer does (containers would run unconfined).
  - It **warns** when the interface is back but dockerd never re-detected it.
  - It **skips** when the kernel has no AppArmor. Bypass: `JUNIPER_APPARMOR_OK=1`.
  - Gate: `tests/test_apparmor_preflight.py` (18 tests, hermetic). Fixtures are yamaguchi's real
    mount lines and SecurityOptions.
  - `util/ad-hoc/2026-11-07_apparmor_preflight_mutation_check.py` kills 14 of 14 seeded defects. The
    first run killed 13: its survivor, reading the mount's source field instead of its type, passed
    because every fixture named both `securityfs`. A `securityfs none` case closed it.
  - On yamaguchi in the incident state, `pytest tests/` fails the same 17 tests with and without this
    change: helm is a snap there, and snap-confine fails for the same missing mount.

- **The test-runner image carries an authenticated canopy → juniper-recurrence → juniper-data smoke
  (W1.11; F-P4 / F-DEP1 of juniper-ml
  `notes/JUNIPER_2026-10-03_JUNIPER-RECURRENCE_EQUITIES-END-TO-END-AUDIT-AND-DEVELOPMENT-PLAN.md`).**
  `tests/test_canopy_recurrence_equities_smoke.py` drives canopy as an operator does: select
  Recurrence (LMU), stage `equities_seq`, Start. The dataset request is the plan's recurrence-ready
  bundle at its smallest: AAPL, `fundamentals_fill: drop`, `log_return`, 2023-01-03 to 2024-06-03.
  It then checks three hops:
  1. Start answers 200, and the fit reports a regression metrics block: `mse` / `rmse` / `mae` /
     `r2`, all finite, `rmse = sqrt(mse)`, no `accuracy`.
  2. juniper-data minted the fit's dataset from the request canopy staged.
  3. juniper-data labels that dataset `regression` at generator 6.0.0 or later.

  Details:
  - **Check 3 reads the producer's metadata, and fails by design against juniper-data 0.16.0.**
    X8 (juniper-data#437) changed the stored meta, not the arrays: a recurrence fit reads
    `y_reg_*` under 5.0.0 and 6.0.0 alike, so the metrics block cannot tell the two contracts
    apart. Against published juniper-data 0.16.0, checks 1 and 2 pass, and check 3 fails with a
    message that names the version, the label and the `dataset_id` it saw.
  - **Authenticated.** The `test-runner` service mounts `canopy_api_key` and
    `juniper_data_api_keys`, the secrets those services validate against, and reads them through
    a new `*_FILE` indirection in `tests/conftest.py`
    (`JUNIPER_TEST_{DATA,CASCOR,CANOPY}_API_KEY_FILE`). Its environment carries paths, never key
    values.
  - The `test-runner` also waits for juniper-recurrence to be healthy. canopy connects to it
    lazily, so nothing else orders the two.
  - The image's `CMD`, `publish-image.yml`'s `LIVE_MODULES` and
    `util/check_image_test_suite.py`'s `MODULES` gain the module (51 → 54 tests). Nothing tied
    those three lists together before; `tests/test_live_suite_wiring.py` now fails when they
    differ. It also fails when a `*_API_KEY_FILE` variable names a secret the runner does not
    mount, the cascor failure class this file already records twice.
- **`scripts/test_canopy_recurrence_smoke.sh`** runs that module in the test-runner against a
  copy of the stack it brings up as its own compose project. The copy is isolated enough to run
  beside a live stack:
  - every container is renamed and no host port is published;
  - the pinned subnets are released to Docker's pool;
  - the snapshot roots and API keys are scratch, and `.env` is not read.

  The rendered config is checked for all of this before anything starts. `up --no-build` means
  nothing is built from a sibling checkout. `--image SERVICE=REF` / `--data-image REF` swap a
  service image. `--published` runs every pin by the digest GHCR serves for its tag.
  - **A local tag is not a release.** On the host this was written on, all four local Juniper
    tags were `docker compose build` outputs carrying release tags: `juniper-data:0.16.0` was
    revision `29be6d3` and `juniper-recurrence:0.5.0` was `be081fa`. None matched GHCR, and under
    Docker's containerd image store each still showed a digest. `--published` reads no local tag
    and changes none.
  - **Measured 2026-10-08**, with every pin as GHCR serves it unless noted:
    - **juniper-data built from `main` `462da218`** (the W1.11 slip rule's "smoke green against a
      `main` checkout of juniper-data"): 3 passed. The other images were canopy 0.8.1 `a1a0f13c`,
      recurrence 0.5.0 `4f601b1` and cascor 0.11.0 `5eb6f144`.
    - **juniper-data 0.16.0 (`39d1cab2`)**: 2 passed, and the label check failed with
      `juniper-data 0.16.0 served equities_seq at generator 5.0.0 with task_type
      'classification' (n_classes 2)`.
    - Every run tore its project down completely.
  - **canopy did not refuse the pair under 0.16.0.** The fit completed (219 windows), so the
    plan's F-P4 "canopy's regression gate refuses the pair against the published image" did not
    reproduce on the REST control path. canopy's compatibility gate reads its own registry, which
    labels `equities_seq` `regression` in 0.8.1 and on `main`. Its own contract test records that
    juniper-data's `GeneratorInfo` does not carry `task_type`. The disagreement is real, but it
    lives only in juniper-data's metadata, which is what check 3 reads.

- **`scripts/verify_published_images.py` reports a STALE pin, not only a missing one** (#226).
  The D-1 gate (#217) proved every ref *resolves* on both arches; it could not say whether a ref
  is the newest release, which is how `juniper-canopy:0.8.0` stayed pinned for three days after
  `0.8.1` shipped with every check green. The currency check reads the registry's tag list
  rather than the Releases API (a Release can exist whose image publish failed), compares
  versions as tuples of ints (`"0.10.0" < "0.9.0"` lexicographically), and is **advisory by
  default**: a `::warning::` and exit 0, with `--fail-on-stale` to make it an error and
  `--no-currency` to skip it. A missing ref breaks `up` for everyone; a stale one ships an older
  but working stack, so failing by default would block every unrelated PR the moment an upstream
  release landed. *Entry added after the fact — #226 landed without one.*
- **`juniper-recurrence` model snapshots are a bind mount of the host's snapshot store (W1.12,
  F-DEP2).** The service declared no volume and no `JUNIPER_RECURRENCE_SNAPSHOTS_DIR`, so a
  snapshot it saved lived in the container's writable layer and died on recreate. It now declares
  `JUNIPER_RECURRENCE_SNAPSHOTS_DIR=/app/recurrence-snapshots` and binds
  `${JUNIPER_RECURRENCE_SNAPSHOTS_HOST_DIR:-../juniper-recurrence/recurrence-snapshots}` there,
  mirroring cascor's mount for the same three reasons: it survives `docker compose down -v` and
  `make clean`, it is the directory the host's CLI and systemd tiers use, and it sits inside the
  Juniper tree the offline backup walks. Decision of record: juniper-recurrence
  `juniper_recurrence/settings.py` (`snapshots_dir`), ruled in §11.1 of juniper-ml
  `notes/JUNIPER_2026-09-16_JUNIPER-RECURRENCE_MODEL-PERSISTENCE-DESIGN.md`. One service
  definition covers every profile it runs in (`full`, `demo`, `dev`, `test`). The Helm chart
  carries no recurrence workload, so it is unchanged.
  - **No restore on boot.** The mount makes snapshot files outlive the container, not the model:
    a restarted or recreated service starts `idle`, and `restored` is reached only by
    `POST /v1/model/snapshots/{id}/restore` with an id from `GET /v1/model/snapshots`. Stated next
    to the mount and in the README's new *Persistent Storage* section.
  - **Inert under the pinned image.** The published `juniper-recurrence:0.5.0` (revision
    `4f601b1`) predates the snapshot routes of juniper-recurrence#172, which is unreleased.
    Probed, it has no `routers.snapshots` module and no `snapshots_dir` setting, and it answers
    `GET /v1/model/snapshots` with 404. The mount takes effect with the first recurrence release
    that carries #172. No pin moves here.
  - **Operator action.** No checkout tracks `../juniper-recurrence/recurrence-snapshots` yet
    (cascor's root is a tracked `cascor-snapshots/.gitkeep`), so the snapshot preflight now fails
    `make up` / `demo` / `dev` / `monitor` / `obs-demo` until it exists. Run
    `mkdir -p ../juniper-recurrence/recurrence-snapshots` once, or point
    `JUNIPER_RECURRENCE_SNAPSHOTS_HOST_DIR` elsewhere. Without the preflight, the daemon would
    create it root-owned inside the juniper-recurrence checkout, and every save would fail.
  - `.env.example` documents the override; `docs/REFERENCE.md` gains a *Snapshot Storage* table.
- **`scripts/test_recurrence_snapshots.sh`**: the save → restart → recreate → list → restore smoke.
  A plain `restart` keeps the container's writable layer, so it passes with or without the mount.
  The smoke therefore also recreates the container (`up --force-recreate`), asserts the container
  id changed, checks that the saved `.npz` is on the host side of the mount, and asserts `idle`
  after both. Its own compose project, a scratch snapshot root and throwaway keys keep it off the
  operator's stack, archive and secrets. Measured locally: against an image built from
  juniper-recurrence `be081fa`, all 8 steps pass; with the mount removed, it fails at the
  recreate; against the published 0.5.0, it fails at step 3 with the missing-routes diagnosis.
- `tests/test_compose_recurrence_snapshot_mount.py` pins the mount and the declared path, which
  must agree (the cascor failure class). `tests/test_snapshot_root_preflight.py` is the first test
  of the snapshot-root preflight: both roots, per-root artifact counts, NOTDIR / READONLY / bypass,
  the compose census, and the bring-up wiring.

### Changed

- **The Helm chart names every service's log mode, and juniper-cascor's logs volume is off by default** (PR 4.2 of
  juniper-ml's `notes/JUNIPER_2026-12-26_JUNIPER-ECOSYSTEM_LOGGING-IMPLEMENTATION-PLAN.md`; LR-04, LR-90, LR-C2).
  - **UPGRADE: `helm upgrade` deletes the `<release>-juniper-cascor-logs` claim**, and with most storage classes the
    volume. juniper-cascor 0.17 has written nothing there, because it picks 12-factor mode in a container; an older
    release's files are lost unless you copy them first. `cascor.persistence.logs.enabled=true` keeps the claim, and
    now also puts juniper-cascor in `custom` mode so that it writes there.
  - **Mode.** `JUNIPER_<APP>_LOG_MODE` is `12factor`, or `custom` for juniper-cascor with its logs volume. `custom`
    without a volume fails the render, and so do two or more juniper-cascor replicas with the logs volume.
  - **Production values** set the worker's format to `json`, as the other services' already was.
  - **Audit retention.** `JUNIPER_CANOPY_AUDIT_LOG_RETENTION_DAYS` is `30`, and `90` in production. juniper-canopy
    applies it only to `custom` mode's files; here the cluster's log store must keep the records that long.
  - **Checks.** `tests/test_helm_logging.py`, and a step in `scripts/test_k8s.sh` that reads every service's records from
    `kubectl logs`. `k8s-smoke.yml` runs the script on kind when the chart changes; it is not a required check.
  - `scripts/test_k8s.sh` gains `--published`, and its default run now installs the images it builds: it loaded `latest`
    while the chart asked for the pinned release tags. It installs without Redis, whose pinned `bitnami/redis` tag is no
    longer on Docker Hub, with the worker's HTTP probes, because the default probe needs a `kill` binary the worker image
    lacks, and with the SEC-F22 loopback attestation, which the chart does not make. A default install still meets all
    three. The script also looks its Deployments up by label: it asked for `juniper-juniper-data`, which the chart names
    `juniper-data`.

- **Every compose service rotates its container log and names its log mode** (PR 4.1 of juniper-ml's
  `notes/JUNIPER_2026-12-26_JUNIPER-ECOSYSTEM_LOGGING-IMPLEMENTATION-PLAN.md`; LR-04, LR-34, LR-C1).
  - **Rotation.** Each service sets `logging:` to Docker's `local` driver with 5 files of 10 MB. Docker's default driver
    never rotated them. An existing container keeps its old driver until it is recreated; recreating it drops its old
    log, as it always did.
  - **Mode.** `JUNIPER_<APP>_LOG_MODE` is `12factor`, which every image already picked for itself inside a container.
    The cascor services take `JUNIPER_CASCOR_LOG_MODE=custom`, because only they have a log volume.
  - **One log volume per cascor instance.** `juniper-cascor-demo` mounts the new `juniper-cascor-demo-logs`; both
    services shared `juniper-cascor-logs`.
  - **Prefixed host variables.** `JUNIPER_CASCOR_LOG_LEVEL`, `JUNIPER_RECURRENCE_LOG_LEVEL` and
    `JUNIPER_CANOPY_LOG_FORMAT` replace `CASCOR_LOG_LEVEL`, `RECURRENCE_LOG_LEVEL` and `CANOPY_LOG_FORMAT`, which are
    still read when the prefixed name is unset. `docs/OBSERVABILITY_GUIDE.md` and `.env.example` already told operators
    to set two of the prefixed names, which compose ignored. New: canopy's and the worker's level, and the worker's and
    recurrence's format.
  - **Checks.** `tests/test_compose_logging.py`, and `scripts/test_container_logs.sh`, which starts the five services on
    a read-only root and reads their records from `docker compose logs`. `container-logs-smoke.yml` runs it when the
    compose file changes; it is not a required check.

- **`juniper-cascor` is pinned to `0.17.2` and `juniper-data` to `0.19.1`, the security patches for SEC-F35**, in
  `docker-compose.yml` and `k8s/helm/juniper/values.yaml`. The pins were `0.17.1` and `0.19.0`. The Overtoad asked for both
  releases on 2026-12-30. Both images are on GHCR; on that day both PyPI uploads still waited at their `pypi` gates.
  - **`GET /v1/health/live` no longer returns an exception's text** in its 503 body, on either service. The route answers
    without authentication.
  - **A line break in a logged string no longer starts a second record** on either service's 12-factor text console.
    Ten line breaks logged through cascor's `configure_logging` forged ten records on the 0.17.1 image and none on 0.17.2;
    data's 0.19.1 image, which runs `juniper-logging` 0.2.1, forged none. cascor's own `+[...]` engine lines are not covered.
  - No setting, port or volume changes.
  - **The images, verified on GHCR 2026-12-30**: each tag resolves to an index with linux/amd64 and linux/arm64, and
    `org.opencontainers.image.revision` is the release's commit. cascor `sha256:f174021a…` (`0a164ac6`), data
    `sha256:a69971de…` (`6063b435`). `scripts/test_container_logs.sh` passes on both.

- **The images of the logging plan's phase 3 are pinned: `juniper-canopy` `0.12.0`, `juniper-data` `0.19.0`,
  `juniper-recurrence` `0.11.0`, `juniper-cascor` `0.17.1` and `juniper-cascor-worker` `0.10.0`**, in
  `docker-compose.yml` and, for all but recurrence, which Helm does not deploy, `k8s/helm/juniper/values.yaml`. The pins
  were `0.11.0`, `0.18.1`, `0.10.0`, `0.17.0` and `0.9.0`. The Overtoad approved the five releases on 2026-12-30, and all
  are on PyPI and GHCR since that day (juniper-ml's
  `notes/JUNIPER_2026-12-26_JUNIPER-ECOSYSTEM_LOGGING-IMPLEMENTATION-PLAN.md` §3.1).
  - **BREAKING for a reader of container logs.** Application records of canopy, data, recurrence and the worker go to
    stdout in one shape, `[file: function:line] (2026-12-30T21:51:41.560Z) [LEVEL] message`; data's, recurrence's and the
    worker's went to stderr in another. uvicorn's own startup lines stay on stderr. `docker compose logs` shows both.
    cascor's records keep the shape 0.17.0 gave them.
  - **canopy writes no log file.** `logs/system.log`, `logs/training.log` and `logs/ui.log` are gone, and its audit events
    go to stdout marked `[audit]`, unless `JUNIPER_CANOPY_LOG_MODE=custom`.
  - **An unknown level or format name stops canopy, data, recurrence and the worker at startup**; it was read as INFO or
    text. The names are TRACE, VERBOSE, DEBUG, INFO, STATUS, AUDIT, WARNING, ERROR, CRITICAL and FATAL, and `text` or
    `json`. Every default in this repository is one of them.
  - **recurrence's new `serve` default, `127.0.0.1`, does not reach this stack**: compose sets
    `JUNIPER_RECURRENCE_HOST` to `0.0.0.0`.
  - **cascor refuses a trained candidate whose largest weight or bias exceeds 20** (juniper-cascor#856); 0.17.0 accepted
    up to 1000 locally and 100 from a worker.
  - **Not in these images**: the fix that keeps exception text out of `/v1/health/live`'s 503 body (SEC-F35,
    juniper-cascor#863 and juniper-data#591) merged after both releases.
  - **The images, verified on GHCR 2026-12-30**: each tag resolves to an index with linux/amd64 and linux/arm64, and
    `org.opencontainers.image.revision` is the release's commit. canopy `sha256:267cf7b5…` (`71059480`), data
    `sha256:2f82bcf8…` (`5f943657`), recurrence `sha256:1490b58c…` (`8bed5925`), cascor `sha256:41b9c035…` (`3d1598e5`),
    worker `sha256:c318d0f5…` (`f5ca2cd0`). Every one runs `juniper-logging` 0.1.2.

- **`juniper-cascor-worker` pinned to `0.9.0`** in `docker-compose.yml` and `k8s/helm/juniper/values.yaml` (the
  Overtoad approved the phase 2 releases on 2026-12-27). The pin was `0.7.0`; it skips 0.8.0. 0.9.0 is the Release
  `v0.9.0` (commit `64c204a1`, 2026-12-29), on GHCR from `publish-image.yml` run 52434770151. Its PyPI upload,
  `publish.yml` run 52434770136, waited at its `pypi` gate when this pin was made; the stack pulls only the image.
  - **What changes for this stack**: the worker applies the cascor service's `candidate_weight_selection` (`"best"` as
    well as `"last"`) and its candidate patience and convergence threshold, which juniper-cascor 0.17.0 (pinned above)
    sends; with the 0.7.0 worker such pools trained locally on the service. Through juniper-cascor-model 0.3.0 each
    candidate logs at the worker's level, with ISO 8601 UTC timestamps, to stdout only inside the container.
  - **The image, verified on GHCR 2026-12-29**: tags `0.9.0` / `0.9` / `latest` resolve to one index, digest
    `sha256:6cb98974a04cbae31cd96ddf40e76c93b483f8fe44e46cd5c3dcc97c3f450451` (linux/amd64 and linux/arm64);
    `org.opencontainers.image.revision` is `64c204a1`. Run with no network (linux/amd64), it reports Python 3.14.11,
    `juniper-cascor-worker` 0.9.0, `juniper-cascor-model` 0.3.0, `juniper-logging` 0.1.1 and `torch` 2.15.0+cpu.

- **`juniper-cascor` pinned to `0.17.0`** in `docker-compose.yml` (both cascor services) and
  `k8s/helm/juniper/values.yaml` (the Overtoad approved the release on 2026-12-27). The pin was `0.16.1`. 0.17.0 is the
  Release `v0.17.0` (commit `cbc17ce8`, 2026-12-29), on GHCR from `publish-image.yml` run 52425324005. Its PyPI upload,
  `publish.yml` run 52425324222, waited at its `pypi` gate when this pin was made; the stack pulls only the image.
  - **Default results change.** A trained candidate keeps the weights of its best epoch (`candidate_weight_selection`,
    default `"best"`; juniper-cascor#836, #837). Set `"last"` for 0.16.x's results.
  - **The cascor containers write no log file.** juniper-logging's mode heuristic picks 12-factor inside a container
    (`/.dockerenv`), so records go to stdout only and the `juniper-cascor-logs` volume (and the Helm logs PVC) stays
    empty; read `docker compose logs` instead. `JUNIPER_CASCOR_LOG_MODE=custom` restores a file,
    `juniper_cascor.<pid>.log`. Every record carries an ISO 8601 UTC timestamp with milliseconds, and
    `JUNIPER_CASCOR_LOG_LEVEL` now outranks the logging YAML (juniper-cascor#846 to #851, juniper-ml's logging plan
    phase 2).
  - **The image, verified on GHCR 2026-12-29**: tags `0.17.0` / `0.17` / `latest` resolve to one index, digest
    `sha256:9ea6fea7662e09ef6c872754cc805cc3af9bf57b41202436a40956712748881f` (linux/amd64 and linux/arm64);
    `org.opencontainers.image.version` is `0.17.0` and `revision` is `cbc17ce8`. Run with no network (linux/amd64), it
    reports Python 3.14.11, `juniper-cascor` 0.17.0, `juniper-logging` 0.1.1, `juniper-service-core` 0.8.2,
    `juniper-data` 0.18.1, `juniper-observability` 0.5.0, `sentry-sdk` 3.1.0 and `juniper-data-client` 0.6.0; started,
    it logs `2026-12-29T01:38:11.061Z - juniper_cascor.api - INFO - JuniperCascor API v0.17.0 starting` to stdout and
    leaves `/app/logs` empty.

- **`juniper-recurrence` pinned to `0.10.0`** in `docker-compose.yml` (merge approval for the logging work arc,
  2026-12-26). The pin was `0.9.2`. 0.10.0 is the Release `juniper-recurrence-v0.10.0` (commit `58a79831`,
  2026-12-26), on PyPI since 23:43Z.
  - **What changes for this stack: nothing in its settings.** 0.10.0 ranks environment variables (and `_FILE` secrets)
    above the experiment YAML's `service:` block for every setting (juniper-recurrence#282). This stack configures
    the service through environment variables only and mounts no experiment YAML, so every setting resolves as it did
    under 0.9.2.
  - **The image, verified on GHCR 2026-12-26**: tag `0.10.0` resolves to index
    `sha256:7ac1d7a8016f65a4d05714deda12f9560850268c4d94eab45b12f7fdf910e04b` with linux/amd64 and linux/arm64; the
    `version` label is `0.10.0` and `revision` is `58a79831` on both. Run with no network (linux/amd64), it reports
    Python 3.13.18, `juniper-recurrence-model` 0.8.0, `juniper-service-core` 0.7.2, `juniper-observability` 0.4.2,
    `juniper-model-core` 0.3.1, `juniper-data-client` 0.6.0 and no `sentry-sdk`.
  - **The snapshot smoke passes with this pin** (2026-12-26, linux/amd64): `scripts/test_recurrence_snapshots.sh`, all
    8 steps, against `juniper-recurrence:0.10.0` and `juniper-data:0.18.1`.
  - Prose that named 0.9.2 as the pinned recurrence image (`docker-compose.yml`'s snapshot comment, `README.md`,
    `docs/REFERENCE.md`, `docs/USER_MANUAL.md` and the header comment of `scripts/test_recurrence_snapshots.sh`) now
    names 0.10.0.

- **`juniper-cascor-worker` pinned to `0.7.0`** in `docker-compose.yml` and `k8s/helm/juniper/values.yaml` (Overtoad
  approval 2026-12-26). The pin was `0.6.1`. 0.7.0 is the Release `v0.7.0` (commit `38fad3e0`, 2026-12-26), on PyPI
  since 03:24Z. Notes: juniper-ml's `notes/releases/RELEASE_NOTES_juniper-cascor-worker_v0.7.0.md`.
  - **What changes for this stack.** The WebSocket worker now honors `JUNIPER_CASCOR_WORKER_HEALTH_BIND` and
    `JUNIPER_CASCOR_WORKER_HEALTH_PORT` (juniper-cascor-worker#251). The Helm chart sets both when
    `worker.healthcheck.enabled` is on; under 0.6.1 the health server ignored them and stayed on `127.0.0.1:8210`, out
    of the kubelet's reach. Compose sets neither, and its healthcheck probes `127.0.0.1:8210`, the unchanged default.
    The image also moves torch 2.14.0 -> 2.15.0 and `juniper-cascor-model` 0.1.0 -> 0.1.1 (a candidate logs at the
    worker's level instead of four INFO lines per epoch). The environment-variable names, entrypoint and wire are
    unchanged.
  - **The image, verified on GHCR 2026-12-26**: tags `0.7.0` / `0.7` / `latest` resolve to one index, digest
    `sha256:0dd2333e1d2586f205fe187e4b8b16b1f5213c94fb74b9ef643df0dbeead3185`; linux/amd64 `sha256:7b10045b…` and
    linux/arm64 `sha256:14b894f5…`; `org.opencontainers.image.version` is `0.7.0` and `revision` is `38fad3e0`. Run with
    no network (linux/amd64), it reports Python 3.14.11, `juniper-cascor-worker` 0.7.0 (`__version__` agrees),
    `juniper-cascor-model` 0.1.1, `juniper-cascor-protocol` 0.2.0, `juniper-config-tools` 0.1.1, torch 2.15.0+cpu,
    numpy 2.5.5 and websockets 17.4. Started as deployed, its health server answers `/v1/health` with 200 on
    `127.0.0.1:8210` by default and listens on `0.0.0.0:8299` given those two variables; 0.6.1 given the same two
    still listens on `127.0.0.1:8210`.

- **`juniper-cascor` pinned to `0.16.1`** in `docker-compose.yml` (both cascor services) and
  `k8s/helm/juniper/values.yaml` (Overtoad approval 2026-12-26). The pin was `0.16.0`. 0.16.1 is the Release `v0.16.1`
  (commit `5c9d6599`, 2026-12-26), on GHCR from `publish-image.yml` run 51934414036. Its PyPI upload, `publish.yml` run
  51934413919, waited at its `pypi` gate when this pin was made; the stack pulls only the image.
  - **What changes for this stack: one fix, in a feature that is off by default.** The worker connection rate limiter
    admits a new source `burst` times, not one fewer (juniper-cascor#827, fixed by #828): with
    `JUNIPER_CASCOR_WORKER_RATE_LIMIT_ENABLED=true` and a burst of 1, a new source's first connection was refused. No file
    here enables the limiter. The tag also carries juniper-cascor#829, a change to its host systemd unit only.
  - **The image, verified on GHCR 2026-12-26**: tags `0.16.1` / `0.16` / `latest` resolve to one index, digest
    `sha256:6fdc272e941b456a3e41163e3dbe36e6b318187d4de01a0888f9eade20424bc5`; linux/amd64 `sha256:bad6735d…` and
    linux/arm64 `sha256:1f401b78…`; `org.opencontainers.image.version` is `0.16.1` and `revision` is `5c9d6599`. Pulled
    and run with no network (linux/amd64), it reports Python 3.14.11, `juniper-cascor` 0.16.1, `juniper-service-core`
    0.8.1, `juniper-data` 0.18.1, `juniper-observability` 0.4.4, `sentry-sdk` 3.1.0, `fastapi` 0.168.5, `uvicorn` 0.58.0
    and `juniper-data-client` 0.6.0, and its `src/api/workers/security.py` carries the fix.

- **`juniper-cascor` pinned to `0.16.0`** in `docker-compose.yml` (both cascor services) and
  `k8s/helm/juniper/values.yaml` (Overtoad approval 2026-12-25). The pin was `0.15.2`. 0.16.0 is the Release `v0.16.0`
  (commit `cdad021c`, 2026-12-26 UTC), on GHCR from `publish-image.yml` run 51871502442, and on PyPI from `publish.yml`
  run 51871502502 (2026-12-26 03:22Z).
  - **What changes for this stack: cascor's own worker pool is gone** (juniper-cascor#824, stage 5 of juniper-ml's
    `notes/JUNIPER_2026-12-19_JUNIPER-ECOSYSTEM_CASCOR-WORKER-POOL-MIGRATION-PLAN.md`). `/ws/v1/workers` is served only by
    juniper-service-core's shared pool, which 0.15.x already used by default, so the worker wire is unchanged.
    **`JUNIPER_CASCOR_REMOTE_WORKERS_POOL=own` now stops the service at startup** with a settings validation error; no
    file in this repository sets the variable. Rolling back to the `own` pool means pinning `0.15.2` again.
  - It also carries juniper-cascor#814's logging fixes: an unwritable log directory no longer stops the service.
  - **The image, verified on GHCR 2026-12-26**: tags `0.16.0` / `0.16` / `latest` resolve to one index, digest
    `sha256:0122d3445c82c6e493857474b9b30fafd624d83b9b5f302b871b76b76b869a83`; linux/amd64 `sha256:70e8202f…` and
    linux/arm64 `sha256:5b4a6a84…`; `org.opencontainers.image.version` is `0.16.0` and `revision` is `cdad021c`. Pulled
    and run with no network (linux/amd64), it reports Python 3.14.11, `juniper-cascor` 0.16.0, `juniper-service-core`
    0.8.1, `juniper-data` 0.18.1, `juniper-observability` 0.4.4, `sentry-sdk` 3.1.0, `fastapi` 0.168.5, `uvicorn` 0.58.0
    and `juniper-data-client` 0.6.0, and `src/api/workers/` holds no `coordinator.py` or `registry.py`.
  - The `juniper-cascor-worker` pin stays at `0.6.1`; 0.7.0 (Release 2026-12-26) is not moved here.
  - Restores the `0.15.2` entry below, which juniper-deploy#301's merge dropped.

- **`juniper-canopy` pinned to `0.11.0`, `juniper-data` to `0.18.1` and `juniper-recurrence` to `0.9.2`**, in
  `docker-compose.yml` (the three canopy services, `juniper-data`, `demo-seed` and `juniper-recurrence`) and, for canopy
  and data, `k8s/helm/juniper/values.yaml` (the Overtoad's plan of 2026-12-23). The pins were `0.10.0`, `0.18.0` and
  `0.9.1`. The three are on GHCR and, since 2026-12-24, on PyPI: Releases `v0.11.0` (commit `27a53431`), `v0.18.1`
  (`1f29e0b6`) and `juniper-recurrence-v0.9.2` (`cd67807a`).
  - **What the releases share: each package now admits `juniper-service-core` 0.8**, which juniper-cascor 0.15.0 and later
    require, so the four install in one environment. **The images do not move**: each lock still pins service-core 0.7.2,
    and in this stack each service runs in its own image.
  - **What changes for this stack in canopy 0.11.0.** A demo Stop or Reset ends at the running candidate's next optimizer
    step; a Start issued while a Reset is still stopping the training thread waits for it and then trains; canopy forwards
    `equities_seq`'s `feature_set`; and canopy starts with a Sentry DSN set. The lock moves 23 of its 61 pins.
  - **juniper-data 0.18.1 has no code change.** Its lock moves 23 of 61 pins, `pyarrow` 26.0.1 -> 27.0.0 among them.
    **juniper-recurrence 0.9.2** changes only its service-core range; its lock and `Dockerfile` are 0.9.1's.
  - **The images, verified on GHCR 2026-12-24**: for each, the version, minor and `latest` tags resolve to one index with
    linux/amd64 and linux/arm64, and the `version` and `revision` labels name the release and its commit on both.
    canopy `sha256:2f0726bbd89c0ddb89a0dca2fa4b784ec1822b53ecac89ed5c5888772203638f`; data
    `sha256:aedcaa4f538c397be371d6a9f2414afe3040dc3edc19af753aafd23ac77fd17c`; recurrence
    `sha256:eea257f2442a72ff543afa97e0d6dc50e09b8b31d89eee543e601e7e72e963c7`. Run with no network (linux/amd64), canopy
    reports Python 3.14.11, `juniper-observability` 0.4.4, `sentry-sdk` 3.1.0 and `fastapi` 0.168.1; data Python 3.14.11,
    `juniper-observability` 0.4.4, `sentry-sdk` 3.1.0, `fastapi` 0.168.3 and `pyarrow` 27.0.0; recurrence Python 3.13.18,
    `juniper-recurrence-model` 0.8.0, `juniper-observability` 0.4.2 and no `sentry-sdk`. All three hold
    `juniper-service-core` 0.7.2.
  - **Both smokes pass with these pins** (2026-12-24, linux/amd64): `scripts/test_recurrence_snapshots.sh`, all 8 steps, and
    `scripts/test_canopy_recurrence_smoke.sh --published`, which ran the digests above beside `juniper-cascor` 0.15.1's. The
    host had 2 CPUs, so the canopy smoke ran with `RESOURCES_HEAVY_CPUS=2.0` (default 4.0).
  - Prose that named 0.9.1 as the pinned recurrence image (`docker-compose.yml`'s snapshot comment, `README.md`,
    `docs/REFERENCE.md`, `docs/USER_MANUAL.md` and the header comment of `scripts/test_recurrence_snapshots.sh`) now
    names 0.9.2.

- **`juniper-cascor` pinned to `0.15.2`** in `docker-compose.yml` (both cascor services) and
  `k8s/helm/juniper/values.yaml` (Overtoad approval 2026-12-24). The pin was `0.15.1`. 0.15.2 is the Release `v0.15.2`
  (commit `0022c110`, 2026-12-25 UTC), on GHCR from `publish-image.yml` run 51694160783. Its PyPI upload, `publish.yml`
  run 51694160269, waited at its `pypi` gate when this pin was made; the stack pulls only the image.
  - **What changes for this stack: one runtime pin.** 0.15.2 has no source change. It publishes the
    `juniper-service-core>=0.8.1` floor for pip installs (the image already ran 0.8.1 under 0.15.1), and its locks move
    `juniper-data` 0.18.0 -> 0.18.1.
  - **The image, verified on GHCR 2026-12-25**: tags `0.15.2` / `0.15` / `latest` resolve to one index, digest
    `sha256:93879cc3d7dcceae2d20ace7e401e1f6b591d6f391f0f2c6d9c7e72019eff97f`; linux/amd64 `sha256:09314191…` and
    linux/arm64 `sha256:dcc0733a…`; `org.opencontainers.image.version` is `0.15.2` and `revision` is `0022c110`. Pulled
    and run with no network (linux/amd64), it reports Python 3.14.11, `juniper-cascor` 0.15.2, `juniper-service-core`
    0.8.1, `juniper-data` 0.18.1, `juniper-observability` 0.4.4, `sentry-sdk` 3.1.0, `fastapi` 0.168.4, `uvicorn` 0.58.0
    and `juniper-data-client` 0.6.0.

- **`juniper-cascor` pinned to `0.15.1`** in `docker-compose.yml` (both cascor services) and
  `k8s/helm/juniper/values.yaml` (Overtoad approval 2026-12-24). The pin was `0.15.0`. 0.15.1 is the Release `v0.15.1`
  (commit `8c5af6ef`, 2026-12-24), on GHCR from `publish-image.yml` run 51584030429. Its PyPI upload, `publish.yml` run
  51584030285, waited at its `pypi` gate when this pin was made; the stack pulls only the image.
  - **What changes for this stack: a worker that disconnects is logged at INFO, not ERROR.** 0.15.1 has no source change;
    its image lock pins `juniper-service-core` 0.8.1, was 0.8.0, so the shared worker pool logs `Worker <id>
    disconnected` instead of `Unexpected error in worker stream for <id>` with a traceback (pcalnon/juniper-ml#3072).
    The requeue and deregister on disconnect are unchanged. With `JUNIPER_CASCOR_REMOTE_WORKERS_POOL=own` cascor's own
    copy of the stream still logs the ERROR.
  - **The image, verified on GHCR 2026-12-24**: tags `0.15.1` / `0.15` / `latest` resolve to one index, digest
    `sha256:c4df41ebefbe90f4bee466e52e2c1dd1f92be50b28437386f7c63ef0701723e8`; linux/amd64 `sha256:ea50946d…` and
    linux/arm64 `sha256:85a0ee7b…`; `org.opencontainers.image.version` is `0.15.1` and `revision` is `8c5af6ef`. Pulled
    and run with no network (linux/amd64), it reports Python 3.14.11, `juniper-cascor` 0.15.1, `juniper-service-core`
    0.8.1, `juniper-observability` 0.4.4, `sentry-sdk` 3.1.0, `fastapi` 0.168.4, `uvicorn` 0.58.0 and
    `juniper-data-client` 0.6.0: every runtime pin but service-core is 0.15.0's.

- **`juniper-cascor` pinned to `0.15.0`** in `docker-compose.yml` (both cascor services) and
  `k8s/helm/juniper/values.yaml` (Overtoad approval 2026-12-23). The pin was `0.14.0`. 0.15.0 is the Release `v0.15.0`
  (commit `8a449e35`, 2026-12-23), on GHCR from `publish-image.yml` run 51216001499 and on PyPI from `publish.yml` run
  51216001559.
  - **What changes for this stack: `/ws/v1/workers` is served by juniper-service-core's worker pool.**
    juniper-cascor 0.15.0 defaults `JUNIPER_CASCOR_REMOTE_WORKERS_POOL` to `shared` (stage 4 of juniper-ml's
    `notes/JUNIPER_2026-12-19_JUNIPER-ECOSYSTEM_CASCOR-WORKER-POOL-MIGRATION-PLAN.md`, juniper-cascor#812), and this
    file sets no value, so the stack takes the default. The wire does not change: `juniper-cascor-worker:0.6.1` works
    against it unchanged, and the stage 4 soak ran that worker version against both pools (200 rounds each, 40
    mid-round worker kills, every task trained, identical correlations). **Rollback without a re-pin: set
    `JUNIPER_CASCOR_REMOTE_WORKERS_POOL=own`** on the `juniper-cascor` service.
  - **The image, verified on GHCR 2026-12-23**: tags `0.15.0` / `0.15` / `latest` resolve to one index, digest
    `sha256:d66c4874d17dc1d5d216b44efb17d7af5090948f52aabafdc34e96f6f774d63f`; linux/amd64 `sha256:158f1ac9…` and
    linux/arm64 `sha256:dbae4953…`; `org.opencontainers.image.version` is `0.15.0` and `revision` is `8a449e35`. Pulled
    and run with no network (linux/amd64), it reports Python 3.14.11, `juniper-cascor` 0.15.0, `juniper-service-core`
    0.8.0, `juniper-observability` 0.4.4, `sentry-sdk` 3.1.0, `fastapi` 0.168.4, `uvicorn` 0.58.0 and
    `juniper-data-client` 0.6.0, and `Settings().remote_workers_pool` is `shared`.

- **`juniper-recurrence` pinned to `0.9.1`** in `docker-compose.yml` (Overtoad ruling 2026-12-22). The pin was `0.9.0`.
  0.9.1 is the Release `juniper-recurrence-v0.9.1` (commit `6255f456`, 2026-12-20), on GHCR since that day
  (`publish-image.yml` run 50689591179) and on PyPI since 2026-12-21 03:41Z.
  - **What 0.9.1 is.** A patch whose only change is to the README, the package's PyPI description: it drops a
    `**Version**` line that no release kept in step (pcalnon/juniper-ml#2944). Its `requires_dist` equals 0.9.0's.
  - **The image runs the same packages as 0.9.0's.** `requirements.lock` and the `Dockerfile` are identical at the two
    tags, so the lock still pins `juniper-recurrence-model` 0.8.0. Model 0.8.1, released the same day, fixes a path
    the service never reaches (`LMURegressor` always passes a 2-D `y`), and this image does not carry it.
  - **The image, verified on GHCR 2026-12-22**: tags `0.9.1` / `0.9` / `latest` resolve to one index, digest
    `sha256:bfc9d5d154d49b6e46af626e05db4dbdebdfde4b1b78912e37c35222ecb9d02b`; linux/amd64 `sha256:b997e679…` and
    linux/arm64 `sha256:a0c458c4…`; on both, `org.opencontainers.image.version` is `0.9.1` and `revision` is
    `6255f456`. Pulled by that digest and run with no network, it reports Python 3.13.18, `juniper-recurrence` 0.9.1,
    `juniper-recurrence-model` 0.8.0, `juniper-model-core` 0.3.1, `juniper-data-client` 0.6.0,
    `juniper-observability` 0.4.2 and `juniper-service-core` 0.7.2, and no `sentry-sdk`.
  - **Rolling the pin back to 0.9.0 is safe**: the two images differ only in the app's version string and README.
  - **Smokes not re-run for this pin.** The runtime packages did not move, so this pin owes no smoke of its own; the
    recurrence smokes the 0.9.0 pin owes are still owed at the next bring-up.
  - Prose that named 0.9.0 as the pinned image (`docker-compose.yml`'s snapshot comment, `README.md`,
    `docs/REFERENCE.md`'s `JUNIPER_RECURRENCE_SNAPSHOTS_DIR` row, `docs/USER_MANUAL.md`'s snapshot-smoke entry and the
    header comment of `scripts/test_recurrence_snapshots.sh`) now names 0.9.1. `README.md`'s revision-label example
    now gives 0.9.1's `6255f456` beside 0.9.0's `bb6116e6`.
- **`juniper-data` pinned to `0.18.0`**, in `docker-compose.yml` (the `juniper-data` and `demo-seed` services) and in
  `k8s/helm/juniper/values.yaml` (Overtoad ruling 2026-12-11, "Move it now"). The pin was `0.17.1`. 0.18.0 is the
  Release `v0.18.0` (commit `5d842200`, 2026-12-05), on GHCR since that day (`publish-image.yml` run 47500120331) and
  on PyPI since 2026-12-07 17:11Z.
  - **What 0.18.0 is.** A minor release that carries security fixes. The Overtoad ruled the cut on 2026-12-04 and
    2026-12-05.
  - **BREAKING (default), W5.7: an equities request that loses a symbol it named now gets 422.** 0.17.1 minted a
    silently partial dataset instead. A request that gets no usable data for any symbol still gets the older 400.
    A deployment can restore the old behavior by setting `JUNIPER_DATA_EQUITIES_ALLOW_TRUNCATION`, and this file does
    not set it. `tests/test_canopy_recurrence_equities_smoke.py` asks for one symbol (`AAPL`), so its outcome does not
    change: losing that symbol leaves no data, which was a 400 before and still is.
  - **`equities_seq` takes an opt-in `feature_set`** (juniper-data#560). A request that omits it gets the same
    `dataset_id` as before.
  - **R-OBS-SC-2 reaches the data image.** It now runs `juniper-observability` 0.4.4 and `juniper-service-core` 0.7.2;
    0.17.1's ran 0.4.1 and 0.7.1.
    - Observability's `configure_sentry` scrubs credential headers and cookies from what reaches Sentry. That applies
      when `JUNIPER_DATA_SENTRY_DSN` is set; this file passes it through, empty by default.
    - Service-core 0.7.2 rounds a throttled failed-auth caller's `Retry-After` up instead of truncating it.
  - **`sentry-sdk` 2.71.0 -> 3.0.2, a redesign.** On `main` before 0.18.0, a lock pairing sentry-sdk 3 with
    observability 0.4.2 stopped the service from starting once a DSN was set. 0.18.0 floors observability 0.4.3, which
    passes 3.x's options, and adds a test that starts the app on the real SDK (juniper-data's 0.18.0 notes, R15).
  - **The image's lock moved:** 56 pins differ from 0.17.1's (juniper-data's 0.18.0 notes). Among them:
    - Python 3.14.8 -> 3.14.10;
    - `fastapi` 0.142.2 -> 0.165.0 and `pydantic` 2.13.5 -> 2.14.4;
    - `pandas` 3.0.6 -> 3.1.2, `numpy` 2.5.3 -> 2.5.5 and `yfinance` 1.7.0 -> 1.8.0;
    - `huggingface-hub` 1.33.0 -> 2.5.0, which brings `httpx2` / `httpcore2` in place of `httpx` / `httpcore`.

    The image's runtime contract is unchanged: its `Dockerfile` is identical between the tags. Both images run
    `python -m juniper_data` as user `juniper`, expose 8100 and carry the same `/v1/health` healthcheck. The
    environment variables this file sets keep their names.
  - **`demo-seed` keeps the same ref as `juniper-data`.** It runs only standard-library Python from the image.
  - **The image, verified on GHCR 2026-12-11**: tags `0.18.0` / `0.18` / `latest` resolve to one index, digest
    `sha256:332d76a1a5b4ad255dcc46644fe6f4e872006ff9efde0459670895568e680bbb`, with linux/amd64 `sha256:55258d2d…` and
    linux/arm64 `sha256:1b632c6b…`. On both, `org.opencontainers.image.version` is `0.18.0` and `revision` is
    `5d842200`, the `v0.18.0` tag's commit. Pulled by that digest and run with no network, it reports Python 3.14.10,
    `juniper-data` 0.18.0, `juniper-observability` 0.4.4, `juniper-service-core` 0.7.2, `fastapi` 0.165.0, `pydantic`
    2.14.4 and `sentry-sdk` 3.0.2.
  - `scripts/verify_published_images.py --fail-on-stale` now exits 0: all 6 refs resolve on both arches, and none is
    behind its latest release. On the previous pin it exits 1 and names `juniper-data:0.17.1 -> 0.18.0 available`.
  - **`Chart.yaml` is not bumped**, as in juniper-deploy#258 and #278. No prose here names the pinned data version.
  - **Smokes not re-run for this pin.** The data and canopy smokes each start a stack, and the Overtoad's ruling limits
    this change to the targeted static tests. The image's runtime packages moved, so they are owed a run at the next
    bring-up, together with the recurrence smokes the 0.9.0 pin owes.
- **`juniper-recurrence` pinned to `0.9.0`** in `docker-compose.yml` (Overtoad ruling 2026-12-09, "Move it now"). The
  pin was `0.8.1`. 0.9.0 is on GHCR since 2026-12-08 (`publish-image.yml` run 47956228163) and on PyPI since 08:09Z
  that day.
  - **What 0.9.0 is.** A minor release (juniper-recurrence#268; Release `juniper-recurrence-v0.9.0`, commit
    `bb6116e6`). It adds an opt-in `alignment` input to `POST /v1/train`, `POST /v1/crossval` and the `train` CLI,
    reported in every `diagnostics` block (juniper-recurrence#247). A request that omits it keeps the drive every
    earlier release used. It floors `juniper-recurrence-model>=0.8.0,<0.9.0`, `juniper-service-core>=0.7.2,<0.8.0` and,
    under `[observability]`, `juniper-observability[prometheus]>=0.4.2`.
  - **Unlike 0.8.1, this image runs different packages from the previous pin's.** Three lock pins moved:
    `juniper-recurrence-model` 0.6.0 -> 0.8.0, `juniper-observability` 0.4.1 -> 0.4.2 and `juniper-service-core`
    0.7.1 -> 0.7.2. The `Dockerfile` and the other 28 pins are unchanged, and no setting or environment variable was
    added, renamed or removed (`settings.py` changed one comment). Through the model, a fit can differ from 0.8.1's on
    the same request: when GCV's intercept-only fit beats every grid point, the readout now returns that fit
    (juniper-recurrence#246), and a memory column whose train spread is tiny against its feature's scale is held at
    its train mean (#245).
  - **R-OBS-SC-2 reaches the recurrence image.** Service-core 0.7.2 rounds a throttled failed-auth caller's
    `Retry-After` up instead of truncating it, and this app's `SecurityMiddleware` builds that throttle. Observability
    0.4.2's `configure_sentry` fix does not apply here: the image has no `sentry-sdk`, and the app never configures
    Sentry.
  - **Responses carry `diagnostics.alignment`.** The field is new and required in 0.9.0's response models.
    `juniper-recurrence-client`, which canopy uses, returns the bodies as served and reads none of their fields, so it
    is unaffected (juniper-recurrence's 0.9.0 notes). The client cannot send `alignment` yet
    (juniper-recurrence#267).
  - **The image, verified on GHCR 2026-12-10**: tags `0.9.0` / `0.9` / `latest` resolve to one index, digest
    `sha256:4ddeff9a50d8fb4f64ad62675dbca0d7da5d44bab414d781c08a09e395baecdb`; linux/amd64 `sha256:fc70b43c…` and
    linux/arm64 `sha256:7b0f42e2…`; on both, `org.opencontainers.image.version` is `0.9.0` and `revision` is
    `bb6116e6`, the `juniper-recurrence-v0.9.0` tag's commit. Pulled by that digest and run with no network, it reports
    Python 3.13.18, `juniper-recurrence` 0.9.0, `juniper-recurrence-model` 0.8.0, `juniper-model-core` 0.3.1,
    `juniper-data-client` 0.6.0, `juniper-observability` 0.4.2 and `juniper-service-core` 0.7.2, and no `sentry-sdk`.
  - **Rolling the pin back.** A snapshot saved under 0.9.0 with `alignment="current"` restores under 0.8.1 without an
    error, as a `"previous"` model whose predictions differ: model 0.6.0's loader ignores the key. Do not restore such
    a snapshot after a rollback. A snapshot saved with the default restores the same under either image, because the
    model persists its coefficients and the held columns' infinite std. A snapshot saved by 0.8.1 restores under 0.9.0
    as `"previous"`. Sources: juniper-recurrence-model's 0.7.0 and 0.8.0 notes.
  - `scripts/verify_published_images.py --fail-on-stale` no longer names `juniper-recurrence`. It still exits 1, naming
    `juniper-data:0.17.1 -> 0.18.0 available`. juniper-data 0.18.0 is on GHCR since 2026-12-05 and on PyPI since
    2026-12-07, and moving that pin is a separate call.
  - **The Helm chart is untouched**: `k8s/helm/juniper/values.yaml` carries no recurrence image.
  - **Smokes not re-run for this pin.** `scripts/test_recurrence_snapshots.sh` and
    `scripts/test_canopy_recurrence_smoke.sh` each start a stack, and the Overtoad's ruling limits this change to the
    targeted static tests. This image's runtime is not 0.8.1's, so both smokes are owed a run at the next bring-up.
  - Prose that named 0.8.1 as the pinned image (`docker-compose.yml`'s snapshot comment, `README.md`,
    `docs/REFERENCE.md`'s `JUNIPER_RECURRENCE_SNAPSHOTS_DIR` row, `docs/USER_MANUAL.md`'s snapshot-smoke entry and the
    header comment of `scripts/test_recurrence_snapshots.sh`) now names 0.9.0; the routes still shipped in 0.6.0.
    `README.md`'s revision-label example now gives 0.9.0's `bb6116e6` beside 0.8.1's `2a467adb`.
- **`juniper-recurrence` pinned to `0.8.1`** in `docker-compose.yml` (Overtoad ruling 2026-11-23, "Move it now"). The
  pin was `0.8.0`. 0.8.1 has been on GHCR since 2026-11-04, and juniper-deploy#278 left the pin in place, so
  `scripts/verify_published_images.py --fail-on-stale` exited 1 on every run.
  - **What 0.8.1 is.** A patch that only corrects a floor: `juniper-model-core[crossval]>=0.3.0,<0.4.0`
    (juniper-recurrence#229). 0.8.0's `POST /v1/crossval` passes `groups=`, which model-core has only from 0.3.0, while
    0.8.0 declared `>=0.2.0`. Between the `juniper-recurrence-v0.8.0` and `juniper-recurrence-v0.8.1` tags, the service
    package changed only `.dockerignore`, `CHANGELOG.md`, `_version.py`, `pyproject.toml` and a test. Its
    `requirements.lock`, which the image installs, and its `Dockerfile` are unchanged, so the image runs the same Python
    packages as 0.8.0's.
  - **The image, verified on GHCR 2026-11-23**: tags `0.8.1` / `0.8` / `latest` resolve to one index, digest
    `sha256:daf5cb978ed5cc5aba6f2ebd81beac84b985aeb353e3d1b80f4a14f7cb44e549`; linux/amd64 `sha256:5ff33c28…` and
    linux/arm64 `sha256:87af8fad…`; `org.opencontainers.image.version` is `0.8.1` and `revision` is `2a467adb`, the
    `juniper-recurrence-v0.8.1` tag's commit. `publish-image.yml` (run 41935261283) is green. Pulled by that digest and
    run with no network, it reports Python 3.13.18, `juniper-recurrence` 0.8.1, `juniper-recurrence-model` 0.6.0,
    `juniper-model-core` 0.3.1, `juniper-data-client` 0.6.0, `juniper-observability` 0.4.1 and `juniper-service-core`
    0.7.1, and no `sentry-sdk`.
  - **Not R-OBS-SC-2.** Like 0.8.0's, this image holds observability 0.4.1 and service-core 0.7.1. The 0.4.2 and 0.7.2
    patches reach the recurrence image only with its next release, cut from a lock on them.
  - `scripts/verify_published_images.py --fail-on-stale` now exits 0: all 6 refs resolve on both arches, and none is
    behind its latest release. On the previous pin it exits 1 and names `juniper-recurrence:0.8.0 -> 0.8.1 available`.
  - **The Helm chart is untouched**: `k8s/helm/juniper/values.yaml` carries no recurrence image.
  - **Smokes not re-run for this pin.** `scripts/test_recurrence_snapshots.sh` and
    `scripts/test_canopy_recurrence_smoke.sh` each start a stack, and none was started for this change. The image's
    runtime is 0.8.0's, so this pin owes them nothing that the 0.8.0 pin did not.
  - Prose that named 0.8.0 as the pinned image (`docker-compose.yml`'s snapshot comment, `README.md`,
    `docs/REFERENCE.md`'s `JUNIPER_RECURRENCE_SNAPSHOTS_DIR` row, `docs/USER_MANUAL.md`'s snapshot-smoke entry and the
    header comment of `scripts/test_recurrence_snapshots.sh`) now names 0.8.1; the routes still shipped in 0.6.0.
    `README.md`'s revision-label example now gives 0.8.1's `2a467adb` beside 0.8.0's `6a98515e`.
- **`juniper-cascor` pinned to `0.14.0` and `juniper-canopy` to `0.10.0`**, in `docker-compose.yml` (the
  `juniper-cascor` and `juniper-cascor-demo` services, and `juniper-canopy`, `juniper-canopy-demo` and
  `juniper-canopy-dev`) and in `k8s/helm/juniper/values.yaml`. They are the first cascor and canopy releases whose
  images lock `juniper-observability` 0.4.2 and `juniper-service-core` 0.7.2, so with these pins the stack's cascor and
  canopy images carry R-OBS-SC-2: 0.4.2's `configure_sentry` scrubs transactions as well as error events and filters
  four more credential headers. Each release also carries its own `Retry-After` round-up (cascor#757, canopy#817) and
  its FastAPI telemetry opt-out (cascor#755, canopy#816). The Overtoad ruled both cuts, with this pin after them, on
  2026-11-13, and their versions on 2026-11-14 (juniper-ml
  `notes/JUNIPER_2026-10-04_JUNIPER-ECOSYSTEM_CONSOLIDATED-DEVELOPMENT-PLAN.md`, R-OBS-SC-2).
  - **juniper-cascor 0.14.0** is a minor release: Release `v0.14.0` (2026-11-15, commit `bf6f0108`), PyPI
    2026-11-15 05:24Z. Its PyPI files are a second build of that commit: they differ from TestPyPI's as archives,
    but every file in them is identical (cascor's publish run builds once per publish job; a fix is in progress).
    Besides the two pins, the CPU lock its image installs moved 15 more packages, among them `fastapi`
    0.162.0 -> 0.162.2, `pydantic` 2.14.1 -> 2.14.3, `sentry-sdk` 2.73.0 -> 2.74.0, `python-dateutil` 3.0.0 -> 4.0.0
    and `cachetools` 7.2.5 -> 8.0.0, and it dropped `six`.
  - **juniper-canopy 0.10.0** is a minor release: Release `v0.10.0` (2026-11-15, commit `57d90dec`), PyPI
    2026-11-15 05:17Z, the same files TestPyPI took. Its lock moved 19 more packages, among them `fastapi` 0.143.3 ->
    0.162.5 with `starlette` 1.8.0 -> 1.10.0, `dash` 4.4.1 -> 4.5.0, `sentry-sdk` 2.72.0 -> 2.74.0 and
    `importlib-metadata` 9.0.1 -> 10.2.0, and it added `lazy-importer`.
  - **Verified on GHCR before pinning**, with `docker buildx imagetools inspect`. Each index carries `linux/amd64` and
    `linux/arm64`, and every revision label is its Release's commit:

    | Image | Index digest | Revision |
    | --- | --- | --- |
    | `juniper-cascor:0.14.0` | `sha256:6b3e64bd76ef3db9be14c3c62f3af43ce145f3013fd723c2084a21afb006fafb` | `bf6f0108` (`v0.14.0`) |
    | `juniper-canopy:0.10.0` | `sha256:d9a966ff7d4f34c9eb793942a9739c3bfe7ad1923717d4c2d84247ae0295ae28` | `57d90dec` (`v0.10.0`) |

    Each published image, pulled by that digest and run with no network, reports `juniper-observability` 0.4.2,
    `juniper-service-core` 0.7.2, `juniper-data-client` 0.6.0 and `sentry-sdk` 2.74.0 on Python 3.14.10 (canopy's
    also `juniper-cascor-client` 0.8.0). `scripts/verify_published_images.py --fail-on-stale` finds all 6 refs on
    both arches and these two current. It still exits 1 for `juniper-recurrence:0.8.0` (0.8.1 is published), a pin
    this change does not touch. On the previous pins it also names `juniper-cascor:0.13.0 -> 0.14.0` and
    `juniper-canopy:0.9.0 -> 0.10.0`.
- **`agents-md-touch-up.yml` pins `actions/checkout` to a commit SHA (Overtoad ruling 2026-11-03).** It checked out with
  the `v7.0.1` tag, the only tag-only `actions/checkout` in `.github/workflows/`. It now uses
  `3d3c42e5aac5ba805825da76410c181273ba90b1  # v7.0.1`, the commit that tag resolves to and the pin every other
  workflow here uses, so behaviour is unchanged. A census of the nine Juniper repositories' `main` on 2026-11-01 found
  249 `actions/checkout` uses, 242 pinned to that SHA; the seven tag-only ones were this workflow's copies, one per
  repository. juniper-data#503 pinned juniper-data's, and this change is one of the seven that pin the rest.
- **`juniper-cascor` pinned to `0.13.0`**, in `docker-compose.yml` (the `juniper-cascor` and `juniper-cascor-demo`
  services) and in `k8s/helm/juniper/values.yaml`. Its final evaluation reports `accuracy` (cascor#731), which
  juniper-ml's experiment suites record as `test_accuracy` (juniper-ml#2381; register row APD-ML-002). The Overtoad
  asked for the pin on 2026-10-30, under the recurrence × equities arc (juniper-ml
  `notes/JUNIPER_2026-10-04_JUNIPER-ECOSYSTEM_CONSOLIDATED-DEVELOPMENT-PLAN.md`, R-CASCOR).
  - **juniper-cascor 0.13.0** is a minor release: Release `v0.13.0` (2026-10-28, commit `61a67c53`), PyPI
    2026-10-28 11:43Z. Besides #731, the lock its image installs moved: `juniper-data-client` 0.5.0 -> 0.6.0,
    `fastapi` 0.142.2 -> 0.162.0 with `starlette` 1.7.0 -> 1.10.0, `pydantic` 2.13.5 -> 2.14.1,
    `python-dateutil` 2.9.0.post0 -> 3.0.0 and `pillow` 12.3.0 -> 13.0.0, among others. The wheel's declared
    requirements are unchanged from 0.12.0.
  - **Verified on GHCR before pinning**, with `docker buildx imagetools inspect`. The index carries
    `linux/amd64` and `linux/arm64`, and both revision labels are the release tag's commit:

    | Image | Index digest | Revision |
    | --- | --- | --- |
    | `juniper-cascor:0.13.0` | `sha256:721417527c4f429c43c314e6acda15a12b048e166ab781e4f3ef3463baef5913` | `61a67c53` (`v0.13.0`) |

    Running the published image reports `juniper-cascor` 0.13.0 with `juniper-observability` 0.4.1,
    `juniper-service-core` 0.7.1 and `juniper-data-client` 0.6.0, on Python 3.14.10.
    `scripts/verify_published_images.py --fail-on-stale` passes: all 6 refs resolve on both arches, none
    behind its latest release. On the previous pins it exits 1 with `juniper-cascor:0.12.0 -> 0.13.0 available`.
- **Temporary files go in the repo's gitignored `tmp/`, never `/tmp` (Overtoad directive, 2026-10-26), and the
  Overtoad's rulings on it are applied.** `/tmp/` is ignored, the scripts fall back to the repo's `tmp/`, the build
  context's `.dockerignore` lists `tmp/`, and `AGENTS.md` § Temporary files carries the rule and the rulings,
  retention included. `juniper-check-doc-links` passes `--exclude tmp` in CI; nothing keeps pytest out of it, and
  counting scripts are to choose their scope as to `tmp/` deliberately (the Overtoad's revised ruling). To stay
  under the memory budget, `AGENTS.md` § Quick Reference → Key Files moved verbatim to `docs/REFERENCE.md`.
- **`juniper-data` pinned to `0.17.1` and `juniper-cascor` to `0.12.0`**, in `docker-compose.yml`
  (the `juniper-data` and `demo-seed` services; `juniper-cascor` and `juniper-cascor-demo`) and in
  `k8s/helm/juniper/values.yaml`. Both are the releases that put the shared security patches into
  the images: `juniper-observability` 0.4.1 (`configure_sentry` stops sending frame-local
  variables, which could hold the real API key, to Sentry) and `juniper-service-core` 0.7.1.
  Item 3 of the Cursor flood-3 follow-up (juniper-ml
  `notes/JUNIPER_2026-10-08_JUNIPER-ECOSYSTEM_CURSOR-FLOOD-3-DISPOSITION.md` §8).
  - **juniper-data 0.17.1** is a lock-only security patch: no application code changed.
  - **juniper-cascor 0.12.0** is a minor release, 66 first-parent commits after 0.11.0. Among them:
    - a non-ASCII `X-API-Key` is a 401, not a 500 (cascor#689);
    - `FailedAuthThrottle.check()` is bounded (cascor#710);
    - the image no longer ships the test suite, and `.dockerignore` holds below the build-context
      root (cascor#660, cascor#661);
    - `GET /v1/training/status` reports `current_dataset` (cascor#676).
  - **cascor's BLAS default changed, and this file does not override it.** 0.12.0 sets
    `OMP_NUM_THREADS` / `MKL_NUM_THREADS` / `OPENBLAS_NUM_THREADS` to **2** wherever they are
    unset (Overtoad decision D1). `JUNIPER_CASCOR_BLAS_THREADS=<n>` picks another width, and `0` /
    `off` / `none` restore the runtime default. Neither cascor service here sets any of them.
  - **Verified on GHCR before pinning**, with `docker buildx imagetools inspect`. Each index
    carries `linux/amd64` and `linux/arm64`, and each revision label is its release tag's commit:

    | Image | Index digest | Revision |
    | --- | --- | --- |
    | `juniper-data:0.17.1` | `sha256:c5a4b7fda73acbddd5d8eedffb9f6517ff582847aa58089f6f3fcaddd5dcdef2` | `381e660b` (`v0.17.1`) |
    | `juniper-cascor:0.12.0` | `sha256:1cc2723b0b03a2fed8a27ede66f959502791c63bac988327cf07d069c7083016` | `41ea53e5` (`v0.12.0`) |

    Running each published image reports its own version with `juniper-observability` 0.4.1 and
    `juniper-service-core` 0.7.1. `scripts/verify_published_images.py --fail-on-stale` passes:
    all 6 refs resolve on both arches, none behind its latest release.
- **`juniper-recurrence` pinned to `0.8.0`** (W5.2 / P5 of juniper-ml
  `notes/JUNIPER_2026-10-03_JUNIPER-RECURRENCE_EQUITIES-END-TO-END-AUDIT-AND-DEVELOPMENT-PLAN.md`;
  approved 2026-10-20 with the session's merge approval, the ruling 0.7.0 reopened, taken with juniper-ml's
  `[recurrence]` floor moving to `>=0.8.0` in juniper-ml#2292). The pin was `0.7.0`.
  - **What 0.8.0 is.** W5.2 of the plan: `POST /v1/crossval` selects over juniper-recurrence-model 0.6.0's
    composed `trainval` pool, so the reserved `test` partition is never in a fold; a multi-ticker artifact's
    folds are cut on the global date per entity (`ticker_code` / `window_end_date`) with the embargo purged
    per entity; `embargo` defaults to the look-back; the optional `embargo_days`; a `folding` block on the
    response and on `GET /v1/crossval/status`; `dataset.split` reads `trainval`. The `[torch]` extra resolves
    again (0.7.0's was disjoint from its base floor; the image ships no torch and was unaffected). This changes
    the image's runtime: its lock pins model 0.6.0 (0.5.0 before). The snapshot routes, the auth posture, the
    port and the environment variables are unchanged.
  - **The image, verified on GHCR 2026-10-20**: tags `0.8.0` / `0.8` / `latest` resolve to one index,
    digest `sha256:f3bc2a4c1a6cee7d65a2589ddc955e7d9b6f2ad2a37db87bb83d1c9651cf854b`; linux/amd64 `sha256:481360f6494d8ecf040ec7234626b438ff184ee587d9d110abcd8a0df4ed2201` and linux/arm64 `sha256:79f1d241aeaee956c21d0c09ddceb4498dd29a3bb1942e4f20d57498ae52b735`;
    `org.opencontainers.image.version` is `0.8.0` and `revision` is `6a98515e`, the `juniper-recurrence-v0.8.0`
    tag's commit. `publish-image.yml` (run 39411081827) is green.
  - **The Helm chart is untouched**: `k8s/helm/juniper/values.yaml` carries no recurrence image.
  - **Smokes not re-run for this pin.** This change's host cannot pull from GHCR. Both
    `scripts/test_recurrence_snapshots.sh` and `scripts/test_canopy_recurrence_smoke.sh` are owed on the
    0.8.0 image at the next bring-up on a host whose Docker reaches GHCR (they were last green on 0.6.0's
    image, 2026-10-18; the 0.7.0 pin shipped the same way). The crossval change alters fold membership and
    the response shape (`folding`), not the snapshot routes.
  - Prose that named 0.7.0 as the pinned image (`docker-compose.yml`'s snapshot comment, `README.md`,
    `docs/REFERENCE.md`'s `JUNIPER_RECURRENCE_SNAPSHOTS_DIR` row, the header comment of
    `scripts/test_recurrence_snapshots.sh`) now names 0.8.0; the routes still shipped in 0.6.0.

- **`juniper-recurrence` pinned to `0.7.0`** (P5 of juniper-ml
  `notes/JUNIPER_2026-10-03_JUNIPER-RECURRENCE_EQUITIES-END-TO-END-AUDIT-AND-DEVELOPMENT-PLAN.md`;
  approved 2026-10-19 with the session's merge approval, the ruling 0.7.0 reopened, taken with juniper-ml's
  `[recurrence]` floor moving to `>=0.7.0` in juniper-ml#2260). The pin was `0.6.1`.
  - **What 0.7.0 is.** W5.8 (B), W5.9 and W5.10 of the plan: the service's `default_ridge` becomes
    `"gcv"` on juniper-recurrence-model 0.5.0, which standardises the linear readout's memory block with
    the train-fold statistics for any non-zero ridge (`ridge = 0` unchanged), so a `POST /v1/crossval`
    that names no ridge no longer blows up on the equities row (the W5.1 note's −2.1e4 becomes −0.195 on
    the E-H artifact); `POST /v1/train` and every crossval fold carry a `diagnostics` block (`readout`,
    `theta`, `ridge_mode` / `ridge_selected`, `gamma`, `gcv_at_edge` / `null_model`). Unlike 0.6.1 this
    changes the image's runtime: its lock pins model 0.5.0 (0.4.0 before). The snapshot routes, the auth
    posture, the port and the environment variables are unchanged.
  - **The image, verified on GHCR 2026-10-19**: tags `0.7.0` / `0.7` / `latest` resolve to one index,
    digest `sha256:8dbb693db50c6945fb8a7c8e2866a282dde7f9830b652c9c902c632d6bbd1acd`; linux/amd64
    `sha256:fbbd1c06…` and linux/arm64 `sha256:e60a91b0…`; `org.opencontainers.image.version` is `0.7.0`
    and `revision` is `5c576da4`, the `juniper-recurrence-v0.7.0` tag's commit. `publish-image.yml`
    (run 39194767477) is green.
  - **The Helm chart is untouched**: `k8s/helm/juniper/values.yaml` carries no recurrence image.
  - **Smokes not re-run for this pin.** This change's host cannot pull from GHCR. Both
    `scripts/test_recurrence_snapshots.sh` and `scripts/test_canopy_recurrence_smoke.sh` are owed on the
    0.7.0 image at the next bring-up on a host whose Docker reaches GHCR -- the first real-runtime change
    since they last passed (0.6.0's image, 2026-10-18); the default-ridge change alters numbers, not routes.
  - **Not 0.8.0.** juniper-recurrence 0.8.0 (W5.2: entity-grouped chronological CV over the `trainval`
    pool) is on an open PR behind the model 0.6.0 PyPI gate; the pin follows when it publishes. Note that
    0.7.0's own `[torch]` extra cannot resolve (its model floor was left at `<0.5.0`); the image installs
    the base distribution without torch and is unaffected.
  - Prose that named 0.6.1 as the pinned image (`docker-compose.yml`'s snapshot comment, `README.md`,
    `docs/REFERENCE.md`'s `JUNIPER_RECURRENCE_SNAPSHOTS_DIR` row, the header comment of
    `scripts/test_recurrence_snapshots.sh`) now names 0.7.0; the routes still shipped in 0.6.0.

- **`juniper-recurrence` pinned to `0.6.1`** (M1 of juniper-ml
  `notes/JUNIPER_2026-10-03_JUNIPER-RECURRENCE_EQUITIES-END-TO-END-AUDIT-AND-DEVELOPMENT-PLAN.md`;
  Overtoad ruling 2026-10-18, taken once juniper-ml's `[recurrence]` floor moved to `>=0.6.1` in
  juniper-ml#2243). The pin was `0.6.0`.
  - **What 0.6.1 is.** A packaging-metadata patch: it floors `juniper-recurrence-model>=0.4.0` and
    `juniper-data-client>=0.6.0`, the Overtoad's 2026-10-10 ruling that 0.6.0 shipped without
    (juniper-recurrence#206). The image's runtime does not change: `requirements.lock` already
    pinned model 0.4.0 and data-client 0.6.0 in 0.6.0's image. The pin follows so that the deployed
    tag and the index agree on which release carries the floors.
  - **The image, verified on GHCR 2026-10-18**: tags `0.6.1` / `0.6` / `latest` resolve to one
    index, digest `sha256:d00478fb119044c748547fd9ba1578bb176c000a13fec42407f4dfe1bb00857d`;
    linux/amd64 `sha256:57ebf305…` and linux/arm64 `sha256:ca3ac933…`;
    `org.opencontainers.image.version` is `0.6.1` and `revision` is `cad03ed5`, the
    `juniper-recurrence-v0.6.1` tag's commit. `publish-image.yml` (run 39152653744) passed its
    serve check on each pushed digest and labels the image CPU-only.
  - **The Helm chart is untouched**: `k8s/helm/juniper/values.yaml` carries no recurrence image.
  - **Smokes not re-run for this pin.** `scripts/test_recurrence_snapshots.sh` (8/8) and
    `scripts/test_canopy_recurrence_smoke.sh` (3/3) passed on 0.6.0's image on 2026-10-18; this
    change's host cannot pull from GHCR, and the 0.6.1 image differs from 0.6.0's only in the
    package's metadata. Re-run both at the next bring-up on a host whose Docker reaches GHCR.
  - Prose that named 0.6.0 as the pinned image (`docker-compose.yml`'s snapshot comment, `README.md`,
    `docs/REFERENCE.md`'s `JUNIPER_RECURRENCE_SNAPSHOTS_DIR` row, the header comment of
    `scripts/test_recurrence_snapshots.sh`) now names 0.6.1 and says the routes shipped in 0.6.0.
    The script's 404 message, which says the routes first shipped in 0.6.0, is unchanged.

- **`juniper-recurrence` pinned to `0.6.0` and `juniper-canopy` to `0.9.0`** (W1.13 of juniper-ml
  `notes/JUNIPER_2026-10-03_JUNIPER-RECURRENCE_EQUITIES-END-TO-END-AUDIT-AND-DEVELOPMENT-PLAN.md`,
  the P1 release train). The sites are `docker-compose.yml` (recurrence: one; canopy: three, the
  `juniper-canopy`, `juniper-canopy-demo` and `juniper-canopy-dev` services) and
  `k8s/helm/juniper/values.yaml` (`canopy.image.tag`). These are the last two pins W1.13 owns:
  juniper-data moved to `0.17.0` in W1.11, and the cascor pins are not this plan's.
  - **What the stack gains.**
    - **recurrence 0.6.0** is the first release with the snapshot routes (juniper-recurrence#172).
      This stack's bind mount, `JUNIPER_RECURRENCE_SNAPSHOTS_DIR` and
      `scripts/test_recurrence_snapshots.sh` were inert under `0.5.0`, and are live from this pin
      (W1.12). It also adds operation identity (`operation_id`, `expect_operation_id`, the
      `training` / `restoring` / `failed` / `restored` states), the 120 s juniper-data timeout, and
      W1.14: a 5xx no longer relays the data client's text, and a padded key is refused at load.
      Its image runs juniper-data-client 0.6.0's W1.4 validator.
    - **canopy 0.9.0** follows a timed-out recurrence fit by operation, names a busy 409's holder,
      sends the seed plus edits only, shows the service's 4xx detail and version, and carries
      four security fixes (Overtoad-rated High).
    The comments at `docker-compose.yml`'s recurrence mount, `README.md`, `docs/REFERENCE.md` and
    `scripts/test_recurrence_snapshots.sh`, which said the pinned image predates the snapshot routes,
    now say that 0.6.0 is the first image with them.
  - **The images were checked before this merged.**
    - **`juniper-recurrence:0.6.0`**: tags `0.6.0` / `0.6` / `latest` resolve to one index,
      `sha256:bb2f4ac5…`, which covers `linux/amd64` + `linux/arm64` plus attestations. Its
      `org.opencontainers.image.version` is `0.6.0`, and its `revision` is `535d1e78`, the
      `juniper-recurrence-v0.6.0` tag's commit. The publish workflow's
      `util/check_image_serves.py` passed on each pushed digest.
    - **`juniper-canopy:0.9.0`**: tags `0.9.0` / `0.9` / `latest` resolve to one index,
      `sha256:b262d978…`, which covers `linux/amd64` + `linux/arm64` plus attestations. Its
      `org.opencontainers.image.version` is `0.9.0`, and its `revision` is `bd001153`, the `v0.9.0`
      tag's commit. That commit carries juniper-canopy#750, so the image's lock pins
      juniper-data-client `0.6.0`. The publish workflow's serve check passed on each pushed digest.
    - `docker compose config --images`, rendered across the `full`, `demo`, `dev` and `test`
      profiles, names `juniper-canopy:0.9.0` three times and `juniper-recurrence:0.6.0` once.

- **`juniper-data` pinned to `0.17.0`** (W1.11, F-DEP1 / F-P4 of juniper-ml
  `notes/JUNIPER_2026-10-03_JUNIPER-RECURRENCE_EQUITIES-END-TO-END-AUDIT-AND-DEVELOPMENT-PLAN.md`):
  `docker-compose.yml` (two sites: the `juniper-data` service and `demo-seed`, which reuses its
  image) and `k8s/helm/juniper/values.yaml`. The recurrence and canopy pins do not move here; they
  belong to the plan's W1.13 release train.
  - **Why.** 0.16.0 serves `equities_seq` at generator `5.0.0` with `task_type: classification` and
    `n_classes: 2`. juniper-data#437 (X8) relabelled it `regression` at `6.0.0` on `main`, 22
    minutes after v0.16.0 was cut, so 0.17.0 is the first release that carries it. Under the
    0.16.0 pin, this stack serves the old label to canopy and juniper-recurrence by construction.
  - **The arrays do not change, only the metadata.** A recurrence fit reads `y_reg_*` under both
    versions. What moves is the stored meta (`task_type`, `n_classes` and `class_distribution`
    become null) and the `dataset_id`, which hashes the generator version. A cached 5.0.0 artifact
    therefore cannot answer a 6.0.0 request.
  - Also in the release, from juniper-data#451: under `fundamentals_fill="drop"`, an `equities` or
    `equities_seq` request whose `purchase_date` is a weekday or more after `start_date` is now
    refused with a 400 (W1.8). Nothing in this repo sends one.
  - **Drafted before the image existed, checked after it.** On 2026-10-08, `0.17.0` was on
    neither PyPI, GitHub Releases nor GHCR (GHCR tags: `0.14.0`, `0.15.0`, `0.16.0`), so the
    *Published Image Refs* job failed this tree until publication. Release `v0.17.0` was cut
    2026-10-08 23:48Z at `f13a83ee`, and PyPI has served it since 2026-10-10 09:02Z. This stack
    runs the image, not the wheel. The GHCR image was checked before this was marked ready
    (2026-10-10):
    - it is multi-arch (`linux/amd64` + `linux/arm64` + two attestation manifests; index
      `sha256:3ab1ef79…`);
    - its `org.opencontainers.image.revision` label is `f13a83ee`, the `v0.17.0` tag's commit, on
      both platforms;
    - pulled by digest and run with its own `CMD`, it answers `GET /v1/health` with 200
      (`"version":"0.17.0"`), and juniper-data's own publish-path check,
      `util/check_image_serves.py`, exits 0 on it;
    - it carries no `juniper_data/tests/`;
    - its generator registry declares `equities_seq` at `6.0.0` / `regression`, available.

    End to end, the canopy → juniper-recurrence → juniper-data smoke (#245,
    `scripts/test_canopy_recurrence_smoke.sh --published`) passed 3/3 on this pin, with every
    image run by the digest GHCR serves for its tag: juniper-canopy `0.8.1`, juniper-recurrence
    `0.5.0`, juniper-cascor `0.11.0` and this `0.17.0`. Its third test reads juniper-data's stored
    metadata for the fit's dataset: `regression`, generator `6.0.0`, `n_classes` null.

    `scripts/verify_published_images.py --fail-on-stale` exits 0 on this tree, with all six refs
    current. Before the change it reported `STALE PIN — 0.17.0 is published, this pins 0.16.0`
    and exited 1.

- **`juniper-data` pinned to `0.16.0`**: `docker-compose.yml` (two sites: the `juniper-data`
  service and `demo-seed`, which reuses its image) and `k8s/helm/juniper/values.yaml`. Release
  `v0.16.0` was cut 2026-09-24 at `39d1cab2`, and PyPI has served it since 18:35Z. This stack runs
  the image, not the wheel. The GHCR image was checked before the bump:
  - it is multi-arch (`linux/amd64` + `linux/arm64` + two attestation manifests; index
    `sha256:e8bddbe5…`);
  - its `org.opencontainers.image.revision` label is `39d1cab2`, the `v0.16.0` tag's commit;
  - pulled and run with its own `CMD`, it answers `GET /v1/health` with 200 (`"version":"0.16.0"`),
    and juniper-data's own publish-path check, `util/check_image_serves.py`, exits 0 on it;
  - it carries no `juniper_data/tests/`.

  What 0.16.0 changes for a deployment:
  - **The image now installs the equities dependencies** (juniper-data#421), so `GET /v1/generators`
    reports `equities` and `equities_seq` as available. **They still cannot run in this stack.**
    The generator fetches prices from Yahoo Finance and share history from SEC EDGAR at request
    time, with a cache only under the container's home directory, which no volume persists.
    `juniper-data` is attached only to `backend` and `data`, both `internal: true`, so it has no
    route out. Measured on the published image with one `equities_seq` request (one ticker,
    2023-01-03 to 2024-06-03, a fresh container each time):
    - on a network with egress, it answers `201`;
    - on an `--internal` network, it answers **`400 {"detail":"Invalid request parameters"}`**,
      while its log shows `DNSError … Could not resolve host: query2.finance.yahoo.com`.

    Under 0.15.0 every such request failed on the missing `yfinance` (per juniper-data#421). Under
    0.16.0 it fails on the network, and the response blames the caller's parameters. This is what
    `juniper-recurrence`'s `/train` and `/crossval` would hit for `equities_seq`. The Overtoad ruled
    for a dedicated egress network. See `data-egress` under *Fixed*.
  - **`equities_seq` is still `5.0.0` / `classification` here.** X8 (juniper-data#437: `regression`
    at `6.0.0`) merged after the cut and ships in the next data release. `juniper-canopy` already
    labels the dataset `regression`.
  - **`arc_agi` moves to `generator_version` `4.0.0`** (juniper-data#430). A seeded request
    therefore resolves to a new `dataset_id`, and no longer gets an artifact cached with the old
    class metadata. Nothing in this repo requests `arc_agi`.
  - **Conditional requests** (juniper-data#428): `ETag`s on the single-dataset reads, and
    `PATCH …/tags` honours an optional `If-Match`, where a stale one gets `412`. **Breaking**
    upstream: `access_count` / `last_accessed_at` leave every metadata representation and move to
    `GET /v1/datasets/{dataset_id}/access`. Nothing in this repo reads the counters or PATCHes
    tags.
  - `demo-seed` requests `spiral` only, so none of this reaches it.

  The two compose sites move together because `tests/test_published_image_refs.py`'s
  `test_shared_images_are_pinned_to_one_version` requires it. `scripts/verify_published_images.py
  --fail-on-stale` reported `STALE PIN — 0.16.0 is published, this pins 0.15.0` and exited 1 before
  the change. It exits 0 after it, with all six refs current.

- **`juniper-cascor-worker` pinned to `0.6.1`**: `docker-compose.yml` and
  `k8s/helm/juniper/values.yaml`. Release `v0.6.1` was cut 2026-09-22 and PyPI serves it. The GHCR
  image was checked before the bump:
  - it is multi-arch (`linux/amd64` + `linux/arm64` + two attestation manifests);
  - its `org.opencontainers.image.revision` label is `38f39cb8`, the `v0.6.1` tag's commit;
  - pulled and run, it prints `__version__` `0.6.1` with torch `2.14.0+cpu`.

  The `0.6.0` image it replaces reported `__version__` `0.4.0`, because its `__init__.py` hard-coded
  a literal that was never bumped. juniper-cascor-worker#192 derives it from the installed
  metadata, so it can no longer disagree. That is also why the check above uses the revision
  label, not `__version__`. `verify_published_images.py` had flagged the pin as stale since the
  tag appeared (#226's check).

- **`juniper-data` pinned to `0.15.0`** — `docker-compose.yml` (two sites: the `juniper-data`
  service and `demo-seed`, which reuses its image) and `k8s/helm/juniper/values.yaml`. Release
  `v0.15.0` was cut 2026-09-22 and PyPI serves it. The GHCR image was checked before the bump:
  it is multi-arch (`linux/amd64` + `linux/arm64` + two attestation manifests); its
  `org.opencontainers.image.revision` label is `46894ba1`, the `v0.15.0` tag's commit; pulled
  and run, it answers `GET /v1/health` with 200 (`"version":"0.15.0"`); and it carries **no**
  `juniper_data/tests/`, so the image half of juniper-data#405 is in effect. (The 0.15.0 *wheel* on PyPI does still carry the suite —
  juniper-data#420 fixed that after the tag was cut — but this stack runs the image, not the
  wheel.)

  What 0.15.0 changes for a deployment: `allow_truncation` becomes a tri-state (APD-DATA-052),
  so a request's explicit `false` now refuses truncation even where the operator opted in.
  Neither `JUNIPER_DATA_CSV_IMPORT_ALLOW_TRUNCATION` nor `JUNIPER_DATA_EQUITIES_ALLOW_TRUNCATION`
  is set anywhere in this repo, so the one changed combination is unreachable on the shipped
  stack. The `equities` / `equities_seq` generators move from `generator_version` `3.0.0` to
  `5.0.0` (measured in both images: juniper-data#395's causal share history, then #404's
  scale-typo fix), but that cannot reach this stack either. The image does not install the
  equities dependencies — there is no `yfinance` in its lock, and `EQUITIES_DEPS_AVAILABLE` is
  `False` — so neither generator can run here, at 0.14.0 or now. That is a pre-existing gap for
  `juniper-recurrence`, which reads `equities_seq` from this service. `arc_agi` now declares
  `task_type` `structured` instead of `classification`, but its generator version stays
  `3.0.0`, so a seeded `arc_agi` request resolves to the same `dataset_id` as before and an
  artifact cached by the 0.14.0 image keeps its old class metadata. `demo-seed` requests
  `spiral` only, so none of this reaches it.

  The two compose sites move together because `tests/test_published_image_refs.py`'s
  `test_shared_images_are_pinned_to_one_version` requires it. `scripts/verify_published_images.py`
  reported this pin as `STALE PIN — 0.15.0 is published, this pins 0.14.0` before the change and
  reports it current after it.

- **`juniper-canopy` pinned to `0.8.1`** — `docker-compose.yml` (three sites: the `juniper-canopy`
  service, the demo variant and the dev variant) and `k8s/helm/juniper/values.yaml`. Release
  `v0.8.1` was cut 2026-09-18 and is the fix for `juniper-canopy#631`, where every published wheel
  back to 0.5.0 omitted ten top-level `src/*.py` modules that thirteen of its own shipped files
  import. Its GHCR image is published and multi-arch (`linux/amd64` + `linux/arm64` + two
  attestation manifests), re-probed before the bump.

  The three compose sites move together because `tests/test_published_image_refs.py`'s
  `test_shared_images_are_pinned_to_one_version` requires it.

  **Why this needed a human to notice.** The `Published Image Refs` gate added in #217 asserts
  that a pinned ref *resolves* — it does not assert that the ref is the *newest release*. So the
  stack pinned a superseded canopy for three days with every check green and nothing naming it.
  A resolution gate cannot detect staleness. That check now exists — see #226 under *Added*.
- **`scripts/preflight_snapshot_root.sh` checks every bind-mounted snapshot root**, not only
  `/app/cascor-snapshots`. A `SNAPSHOT_ROOTS` table names each root's mount target, the artifact
  it counts (`.h5` for cascor, `.npz` for recurrence), and the variable its `[MISSING]` remedy
  names. Output for the cascor root is unchanged.

### Fixed

- **`scripts/test_k8s.sh` sends canopy's API key when it opens the dashboard.** The script installs canopy with a key, and
  juniper-canopy 0.13.0 answers 401 to a dashboard request without one (juniper-canopy#897). Older releases accept the key.
- **A default Helm install starts its workers and Redis again** (chart 2.1.0; the Overtoad approved both fixes on
  2026-12-31).
  - **Worker probe.** `worker.healthcheck.enabled` defaults to `true`, so kubelet probes the worker's HTTP health server
    (worker image >= 0.4.0). The old default ran a `kill` binary that the worker image does not have, so no worker pod
    ever became ready. With the flag off, the fallback probe now runs the shell's built-in `kill`.
  - **Redis image.** `redis.image.repository` is `bitnamilegacy/redis`: Docker Hub no longer serves the tag the subchart
    pins under `bitnami/redis`. The legacy repository is frozen and gets no security fixes. Naming it takes
    `global.security.allowInsecureImages: true`, which turns off the Bitnami subcharts' check for substituted images.
  - `scripts/test_k8s.sh` installs with Redis and the default worker probe. It still makes the SEC-F22 attestation the
    chart does not make, so a default install still needs one before juniper-cascor and juniper-canopy start.

- **The informational Python 3.15 leg no longer shows as a failed check when it fails** (the
  Overtoad's report of 2026-11-15: the 3.15 checks "are supposed to produce an informational message
  without affecting the ability of code to commit, push, PR, or merge"). #274's job-level
  `continue-on-error` keeps the Quality Gate green, but a failing `Unit Tests (Python 3.15)` check
  still concluded `failure`: a red X and "Some checks were not successful" on the pull request, a
  merge state of `UNSTABLE`, and a failure for `gh pr checks` and any tool that reads every check.
  The 3.15 leg passed on #274 and passes on `main`, so the symptom is latent here.
  - Every step of `ci.yml`'s `tests` job now carries an `id` and
    `continue-on-error: ${{ matrix.experimental == true }}`, so on the 3.15 leg a failing step
    neither stops the job nor turns its check red. A last step,
    `Report the informational Python 3.15 result`, reports each failed step as a `::warning`
    annotation and as a table in the job summary, and emits a `::notice` when every step passed.
  - The three lint steps still run on the 3.12 leg alone. On the 3.15 leg they are `skipped`,
    which the report does not count as a failure.
  - The 3.12, 3.13 and 3.14 legs are unchanged, because the expression is false on them: the 3.12
    leg still posts the required `Unit Tests`, and no check changes its name.
  - Measured on juniper-ml#2578 (head `91591864`): its `Regression Tests (Python 3.15)` check
    concluded `success` while two of its steps failed, and carried a warning annotation naming
    them.
  - Applied with the script juniper-ml#2578 adds,
    `util/ad-hoc/2026-11-15_py315_informational_green_legs.py`. It edits the workflow as text and
    re-parses it, and refuses unless the job keeps the same steps in the same order plus the report
    step, every step carries the expression, the ids are unique and no other job changed.

- **`scripts/test_recurrence_snapshots.sh` pulls a missing image instead of building it from a
  sibling checkout (#250).** Its `compose up` passed no `--no-build`. Both services it brings up
  carry a `build:` block whose context is a sibling checkout, so with an image missing from the
  local store, Compose tried to build juniper-data from `../juniper-data`. Beside a worktree, where
  that path does not exist, the smoke failed before step 2 with `unable to prepare context`
  (measured on turing, 2026-10-18).
  - **Step 2 now resolves the two images the bring-up needs and prints them.** It uses each one if
    it is in the local store and pulls it if not, with three attempts `RECURRENCE_SMOKE_PULL_RETRY_DELAY`
    seconds apart (default 5, in `scripts/config.sh`), because a pull through a VPN tunnel has been
    seen to fail with `unexpected EOF`. An image that is neither local nor pullable stops the run
    with exit 2, before anything starts.
  - **Both `up` calls pass `--no-build`**: the bring-up in step 2 and the recreate in step 7.
  - **Tests**: `tests/test_recurrence_snapshot_smoke_images.py` runs the script against a stub
    `docker`. It pins the refusal (three pull attempts, then exit 2, and no `up`), the pull of a
    missing image, the reuse of a local one, and `--no-build` on every `compose up` in both
    recurrence smokes. All four fail against the previous script.

- **The stack can generate `equities` / `equities_seq`: `juniper-data` gets an outbound-only
  network, `data-egress`** (Overtoad ruling 2026-09-24).
  - **Before this change.** Since the `0.16.0` pin above, the image carries the equities
    dependencies, and the generators fetch from Yahoo Finance and SEC EDGAR at request time.
    `juniper-data`'s networks, `backend` and `data`, are both `internal: true`, so every such
    request failed at DNS. The API answered `400 {"detail":"Invalid request parameters"}`, while
    `GET /v1/generators` listed both generators as available.
  - **It fixes `mnist` and `arc_agi` too.** Both fetch from the Hugging Face Hub at request time.
    With no route out, the published 0.16.0 image answers `500` after about 23 s for each, while
    listing both as available. So the stack could not fetch them from the Hub under any pinned
    version. (`arc_agi`'s `source: local` needs no network.) Measured in the stack after #234, with
    the route: mnist `201` (48,000/6,000/6,000 rows, 37 s), arc_agi `201` (1,374/172/171, 4 s).
  - **The network.** `data-egress` is a plain bridge on `172.27.0.0/16`, pinned like the other four
    so that dynamic IPAM cannot land on one of them. Only `juniper-data` attaches, and it publishes
    no port. Prometheus is not on it, so no `METRICS_TRUSTED_IPS` allowlist changes. `backend` and
    `data` stay internal. Two limits:
    - **Egress is unrestricted**: any port, any destination, including the LAN and, on a cloud VM,
      its metadata endpoint. Compose cannot express a port or CIDR filter. The Helm rule below is
      narrower.
    - **No published port is not the same as no way in.** Docker 28 and later drop direct-routed
      traffic to unpublished container ports. Older Docker (this repo supports >= 24.0), on a host
      whose FORWARD policy is ACCEPT, does not, so a LAN host that routes `172.27.0.0/16` via the
      Docker host could reach `juniper-data:8100`. The internal networks never had that exposure.
  - **Validated in the stack**, not only in a lone container. `docker compose up juniper-data` ran
    from this tree, then one authenticated `equities_seq` request (one ticker, 2023-01-03 to
    2024-06-03) was made from inside the service:
    - this tree: `201`, 219/35/36 rows;
    - `main`'s compose file: `400`, with `Could not resolve host: query2.finance.yahoo.com`.

    The Docker host itself could already reach `juniper-data` on its `backend` and `data` addresses
    (measured on Docker 29.7.2: `/v1/health` answered 200 on all three), so the new network adds no
    reachability from the Docker host. For other hosts, see the second limit above.
  - **The guards.** The service's compose comment said a `ports:` mapping would be "silently
    ineffective", because every network it was on was internal. That is no longer true, so the
    comment now says a mapping would bind.
    - `tests/test_compose_data_egress.py` (new, 9 tests) pins nine things:
      - `juniper-data` publishes no port;
      - `data-egress`'s whole definition, exactly. Checking keys one by one let other options undo
        the route: `internal`, masquerade, `gateway_mode_ipv4: routed` (no NAT), `nat-unprotected`
        (it reopens direct routing), `inhibit_ipv4`, and interpolations of any of them;
      - `data-egress` has no other member;
      - every service attaches to declared networks, by names the file declares. That rules out a
        `network_mode: service:` sidecar and a service on an undeclared, dynamically addressed
        network such as `default`;
      - no service uses `extends`, and the file has no top-level `include`. Both merge services or
        networks the attachment checks cannot see;
      - no declared network is `external` or renamed. An alias could make another key the same
        Docker network;
      - `juniper-data` overrides no DNS or hosts (`dns`, `extra_hosts`, …). Either reproduces the
        measured DNS failure;
      - `juniper-data` is on exactly `backend`, `data` and `data-egress`, and the first two stay
        internal (the literal `true`).

      These are checks on the file as written, not a Compose engine. Out of scope: another compose
      file passed with `-f`, and the daemon's own configuration.
    - `tests/test_compose_metrics_subnet_alignment.py` now also fails when a network is declared
      without being added to `EXPECTED_NETWORKS`. Before, a new network could ship on dynamic IPAM
      unchecked.
    - A mutation check planted twenty-five defects, and the test that names each one caught it
      (juniper-ml `util/ad-hoc/2026-09-24_data_egress_mutation_check.py`). Eighteen of them are
      gaps that three independent validation rounds found in this PR's earlier versions of the
      tests.
  - **Docs.** `README.md`, `docs/REFERENCE.md` (both network tables and the test inventory) and
    `docs/DEVELOPER_CHEATSHEET.md` list the fifth network.
  - **The Helm chart had the same gap.** The Overtoad applied the same ruling there; see the next
    entry.

- **Helm: `juniper-data`'s NetworkPolicy allows HTTPS to public addresses** (the k8s half of
  `data-egress` above; Overtoad ruling 2026-09-24). With `networkPolicies.enabled` (the default), the
  deny-all and data policies allowed `juniper-data` DNS only. So in k8s, as in compose, every
  equities, mnist and arc_agi fetch was blocked while `/v1/generators` reported the generators
  available.
  - **The rule.** `networkpolicy-data.yaml` gains one egress rule: TCP 443 to `0.0.0.0/0`. It
    excludes RFC 1918, CGNAT (`100.64.0.0/10`, where some CNIs place pod or service CIDRs) and
    link-local (`169.254.0.0/16`, cloud metadata). No other policy changes.
  - **What the exclusions do not cover.** They keep the rule off cluster addresses only on a
    cluster that uses those ranges. On a cluster whose API server has a public IP on 443 (a GKE or
    AKS public endpoint), or whose pod or service ranges are public, the rule reaches them. So the
    **data pod now sets `automountServiceAccountToken: false`** (Overtoad ruling 2026-09-24):
    juniper-data never calls the Kubernetes API, and a reachable API server now finds no token to
    accept.
  - **IPv4 only.** On an IPv6-only cluster the fetches stay blocked. On a dual-stack pod, a fetch
    that tries IPv6 first waits out its timeout before falling back: the SEC fetch uses a 30 s
    `urlopen` timeout.
  - **Checks.** `helm lint` and `helm template` pass. `tests/test_helm_networkpolicy_data_egress.py`
    (new, 6 tests; renders with `helm template`, skips without helm) is a STATIC MODEL of part of
    Kubernetes' NetworkPolicy semantics, not a cluster. It models:
    - a pod's egress is the union over every NetworkPolicy that selects it, whatever that policy's
      own labels, and a pod no Egress policy selects is unrestricted;
    - a policy selects pods in its own namespace only;
    - `policyTypes` defaults as Kubernetes does: empty or absent means Ingress, plus Egress only
      when the policy has egress rules.

    **It FAILS on constructs it does not model**, rather than passing them:
    - `matchExpressions` selectors;
    - `*List` wrappers;
    - non-core network-policy kinds;
    - `hostNetwork` on a Juniper pod.

    It pins five things:
    - the data pod is governed, and its effective egress is exactly DNS plus that one rule, with no
      `endPort`;
    - every other Juniper pod is governed, with no `ipBlock` or peerless non-DNS egress. Juniper
      pods here are Deployments, StatefulSets, DaemonSets, ReplicaSets, Jobs, CronJobs and Pods;
    - the data pod mounts no service-account token, by automount or by a projected volume;
    - with `networkPolicies.enabled=false`, no policy of any type selects a Juniper pod;
    - no other network-policy kind is rendered.

    **Accepted limits:**
    - The DNS rule has no peer, so ports 53 are open to any address.
    - The Redis subchart's own policy allows its pods all egress.
    - Only the default values are rendered.
    - Enforcement by a real CNI is untested.

    A mutation check planted thirty-four defects, and the test that names each one caught it
    (juniper-ml `util/ad-hoc/2026-09-24_helm_data_egress_mutation_check.py`). The tests reached
    this shape through three rounds of validation, each refuting the previous version:
    - #232's version matched the rule's wording, and eight broader rules passed it;
    - #233's version looked at one policy at a time. A widened deny-all, a second or unlabelled
      policy, a widened selector, or a data policy that no longer applied all passed;
    - #235's version mis-defaulted `policyTypes` and ignored namespaces, `hostNetwork` and List
      wrappers. It also weakened the policies-off check to Egress policies only. #236 fixes all
      of it.
  - *Corrected after independent validation.* As first merged, this entry said the rule "cannot
    reach cluster-internal services", and #231's said its network was "a route out, not a way in".
    Both overclaimed.
  - **Not proven live.** No cluster was available, so the rule is verified as rendered, not as
    enforced by a CNI.
  - `docs/USER_MANUAL.md`'s network-policy table lists the new egress.
- **`make obs-demo` brought services up without the snapshot-root preflight**, although the
  script's own header listed it, and the demo profile starts `juniper-cascor-demo` and, now with a
  mount, `juniper-recurrence`. It runs after the image preflight, as in the other bring-up targets.
- `scripts/preflight_snapshot_root.sh --help` printed a fixed line range that stopped before the
  last exit code. It now prints from *Description* to the end of the header.
- **`AGENTS.md` called `Sequence Safety` advisory ("Advisory only", "no branch-ruleset
  change").** Ruleset `juniper-deploy-rules` (14715370) requires that context on `main`, so a
  red run blocks the merge. The section is now titled *(required check)*. It says neither
  workflow sits in the `required-checks` Quality Gate, so a green Quality Gate does not mean
  mergeable, and it gives the ruleset query. It also says an Overtoad label greens the check for
  one PR, while `main-verify.yml` runs after the merge and honours only the commit trailers. The
  same claim is corrected in the `docs/REFERENCE.md` tree and in `main-verify.yml`'s header, and
  in `sequence-safety.yml`'s concurrency comment and References lines. Comment text only in the
  workflows; the parsed YAML is unchanged.
- **`main-verify.yml` said its catch-up base is the most recent SUCCESSFUL run.** The resolver
  takes the newest completed run whose `Assert screens reached a verdict` step passed (a finding
  is a verdict, so it advances the base), then falls back to the last successful run, then
  `github.event.before`, then `HEAD^1`. Run-level success was the rule before the screened tier
  was ported here, and five comments still stated it: the header's job description, its Security
  Notes, the `actions: read` comment, and the comments in the resolver and screens steps. All five
  now state the tiers the code runs. Comments only: the YAML differs only in shell comment lines
  inside two `run:` blocks, and `tests/test_main_verify_catchup_base.py`, which runs the
  resolver's own shell, passes unchanged. Found by the Cursor flood-3 evaluation: juniper-ml
  `notes/JUNIPER_2026-10-08_JUNIPER-ECOSYSTEM_CURSOR-FLOOD-3-DISPOSITION.md` §4.
- **`claude.yml`'s header said `ANTHROPIC_API_KEY` is set at the organization level.** Juniper
  repos are user-owned, so no organization secret can reach them; the key is a repository secret
  here, added 2026-10-10. The header now says so, and so does `docs/REFERENCE.md` § Claude Code
  Workflow, which repeated the claim. Same record, §4.

### Security

- **BREAKING, Helm chart 3.0.0: the dashboard is private, and a default install starts juniper-cascor and
  juniper-canopy** (audit finding SEC-F22; the Overtoad's ruling of 2026-12-31). The dashboard's browser routes drive
  training without an API key. The chart published them through an ingress that was on by default, and canopy's
  NetworkPolicy admitted every pod. Both services also refused to start until someone set an attestation by hand.
  - **`canopy.ingress.enabled` defaults to `false`**, in `values-production.yaml` too. Open the dashboard with
    `kubectl port-forward svc/juniper-canopy 8050:8050`. canopy's NetworkPolicy now admits Prometheus alone, and only
    with `kube-prometheus-stack.enabled`; a Prometheus installed separately needs a policy of its own.
  - **The chart sets `JUNIPER_<SVC>_LOOPBACK_PUBLISH_ATTESTED=true`** for cascor and canopy while the service is
    ClusterIP, has no ingress and `networkPolicies.enabled` is true. Otherwise it attests nothing and the service still
    refuses to start. A value in the service's `env` wins. The chart cannot check that the cluster's network plugin
    enforces NetworkPolicy.
  - **To publish the dashboard**, put a proxy that signs users in ahead of it, enable the ingress, and set
    `canopy.env.JUNIPER_CANOPY_AUTH_PROXY_ATTESTED: "true"`. An upgrade that relied on the default ingress needs the
    first and second of these; `values-production.yaml` no longer carries the example host and TLS block.
  - `values-demo.yaml` no longer turns the network policies off, so the demo starts too.
  - **canopy mounts `juniper_data_api_key`.** Its env named the file, but the volume left it out, so canopy sent
    juniper-data no key. An `existingSecret` must hold that key, as cascor already required.
  - cascor's NetworkPolicy admits nobody when canopy, the workers and Prometheus are all off. It rendered an empty
    `from`, which admits every pod.
  - `cascor.ingress.enabled` works without canopy's ingress; its rules sat inside canopy's block.
  - `helm test` works with the network policies on: two hook policies open the way for the test pod while it runs.
  - `scripts/test_k8s.sh` installs with the chart's own policies and attestations. It checks that a pod in another
    namespace reaches neither service and that `kubectl port-forward` opens the dashboard.
    `tests/test_helm_private_services.py` (new) pins when the chart attests.

- **BREAKING: the Helm chart requires authentication by default (chart 2.0.0; audit finding SEC-F23).**
  Until now the chart set no `JUNIPER_<SVC>_REQUIRE_AUTH` flag and defaulted every key in `secrets.data`
  to `""`, so `helm install` with the chart's defaults ran juniper-data, juniper-cascor and juniper-canopy
  with every route unauthenticated, canopy behind an Ingress that is enabled by default. `docker-compose.yml`
  has defaulted the same three flags to `true` since the fail-open fix; this is the chart's half.
  - New value `auth.requireAuth` (default `true`) sets `JUNIPER_DATA_REQUIRE_AUTH`,
    `JUNIPER_CASCOR_REQUIRE_AUTH` and `JUNIPER_CANOPY_REQUIRE_AUTH` on the three Deployments. An entry of
    the same name in a service's `env` map replaces it.
  - With `secrets.create=true` the chart refuses to render while a key the enabled services need is empty,
    and the error names the key: `juniper_data_api_keys`, `juniper_cascor_api_keys`, `canopy_api_key`,
    `juniper_data_api_key` (what cascor and canopy send to juniper-data) and, with workers enabled,
    `cascor_auth_token`. It checks that each is set, not that the client keys are among the server keys.
    With `secrets.existingSecret` the chart cannot read the keys and does not judge them.
  - **An install or upgrade with the default values now fails** until the keys are supplied (a values file
    kept out of git, `--set-file`, or `existingSecret`). `--set auth.requireAuth=false` restores the old,
    open behavior and has to be asked for. `values-demo.yaml` and `values-production.yaml` set no keys, so
    both need them as well.
  - juniper-canopy gets `JUNIPER_CANOPY_JUNIPER_DATA_API_KEY_FILE`, pointing at `juniper_data_api_key`. The
    chart gave canopy no key for its juniper-data calls, so they were refused whenever juniper-data had one.
  - `scripts/test_k8s.sh` generates the keys per run. `NOTES.txt` states the posture after an install.
  - Tests: `tests/test_helm_require_auth.py` (new); `tests/test_helm_chart_probes.py` and
    `tests/test_helm_networkpolicy_data_egress.py` pass placeholder keys from `tests/constants.py`.
  - Docs: `docs/USER_MANUAL.md`, `docs/QUICK_START.md`, `docs/DEVELOPER_CHEATSHEET.md`.

- **The `Gitleaks` job loaded zero rules and could not fail; it now loads gitleaks' built-in
  ruleset.** `.gitleaks.toml` held an `[allowlist]` and no `[extend]` table, and a gitleaks v8
  config without `[extend] useDefault = true` loads only its own `[[rules]]`, of which it had none.
  Every push, pull-request and dispatched scan therefore passed vacuously: a fabricated GitHub
  token went through the config while gitleaks' built-in config flags it (the defect
  juniper-ml#2203 fixed there). The table is added; the age-key and SOPS-ciphertext allowlist is
  kept, and the header's usage lines no longer name a `.gitleaks-baseline.json` that does not exist.
  - **History measured.** A `workflow_dispatch` run scans every commit reachable from every remote
    branch and tag. Measured with gitleaks 8.24.3 over exactly that scope (32 head/tag SHAs, 334
    commits): 2 findings, both false positives -- a placeholder API key in the README's curl
    example and the illustrative value in `docs/SECRETS_ONBOARDING.md`'s "add a new secret"
    how-to. Each is a commit-scoped entry in the new `.gitleaksignore`, under a comment naming its
    class; the rescan finds none. No finding was in a tracked `.env*` file.
  - **The engine is pinned**: `GITLEAKS_VERSION: "8.24.3"` on the gitleaks-action step, the version
    its v3.0.0 installs by default, so a bump of the action SHA cannot change it silently.
  - Pins: `tests/test_gitleaks_config.py` (new, 8 tests): the config extends the defaults and has
    no global `[allowlist].paths`; the real engine fires the built-in `github-pat` rule on a
    runtime-built fabricated token through the auto-discovered and the explicit config (with a
    no-config control); the ignore file is commit-scoped and classed; CI pins the engine and runs
    this file. Its real-engine cases skip in the Unit Tests job (no binary) and run in the
    Gitleaks job, after the action, with `GITLEAKS_PARITY_REQUIRED=1`, which turns a missing binary
    into a failure.
- **A pull request's Gitleaks scan covers its whole `base..head`, merge commits included.** Ruling
  10 in section 8 of juniper-ml's `notes/JUNIPER_2026-11-06_JUNIPER-ECOSYSTEM_CURSOR-FLOOD-4-DISPOSITION.md`
  ports juniper-data#530 here, as juniper-data-client#260 and juniper-cascor-client#196 ported it.
  On `pull_request`, gitleaks-action v3.0.0 lists the pull request's commits with one unpaginated
  request (30 per page) and scans `--no-merges --first-parent` across that page: it never reaches
  commit 31, it drops every commit a merge brought into the branch, and no pull-request scan saw
  what a merge commit changed itself. The `Gitleaks` job (a required check; its name, permissions
  and checkout are unchanged) now skips the action on `pull_request` and runs two steps instead:
  an install of the same gitleaks 8.24.3, checked against the release's SHA-256, and a scan of
  every commit in the event's `base..head` with `--remerge-diff`, behind a `git` filter that
  deletes git's `remerge` notes, refusing octopus merges and SHAs the checkout does not hold. Both
  shell blocks are juniper-data's, unchanged. `push` and `workflow_dispatch` still run the action.
  - **Latent here while the job existed.** Of the 271 pull requests before this change (#1 to
    #275, read on 2026-11-15), the largest had 9 commits. The action's window misses one commit
    each of #14, #19 and #24 (2026-04-05, each brought in by a merged stacked pull request), all
    three before #63 added this job (2026-05-10). Since then every merge in a pull request merges
    `main`, so no commit was lost; what no scan saw is what those 41 merge commits changed
    themselves (#263, three commits and a merge of `main`, logged `3 commits scanned.`).
  - **Reports.** On a pull request the redacted report is `gitleaks.sarif` in a new
    `gitleaks-report` artifact, which a new `Upload Gitleaks Report` step uploads under
    `if: always()`, so a failed scan still leaves it. The action's `gitleaks-results.sarif`
    artifact is no longer produced on a pull request; `push` and `workflow_dispatch` still upload
    it, and there the new step finds no file and uploads nothing (`if-no-files-found: ignore`).
  - **Pins.** `tests/test_gitleaks_pr_scan.py` (new, 25 cases, started from juniper-data-client's
    final file): six static cases, including what keeps a leak blocking (the job's name with no
    `if` or `continue-on-error`, none on the install, the scan or the self-test, the self-test's
    whole command, and the upload's `if: always()`, path, artifact name and place after the scan);
    eleven that run the scan step's own shell with a stand-in engine; and eight with the real
    engine, in scratch repositories that carry this repository's `.gitleaks.toml` and
    `.gitleaksignore`. A new `Gitleaks pull-request scan self-test (real engine)` step runs the file
    with `GITLEAKS_PARITY_REQUIRED=1`; the Unit Tests job collects it on every leg, where the eight
    skip. `util/ad-hoc/2026-11-14_verify_gitleaks_pr_scan_tests_are_not_vacuous.py` is its
    mutation check (65 mutations); CI does not call it.
  - The action step's comments said v2.3.9 and Node 20; they now describe the pinned v3.0.0.
    `FORCE_JAVASCRIPT_ACTIONS_TO_NODE24` stays. `docs/REFERENCE.md` gains § Secret Scan (Gitleaks).
  - Unchanged: a commit a force-push removed before any run scanned it is still never scanned
    (juniper-data#536 tracks that gap), and a pull request's own `.gitleaks.toml` or
    `.gitleaksignore` still governs its scan.

## [0.3.0] - 2026-09-17

### Added

- **Container-registry Wave 3 — every Juniper `image:` is a published GHCR release ref.**
  All nine sites in `docker-compose.yml` moved from `<name>:latest` — a *local build-output
  tag*, not a version, so the stack could not be brought up on any host that had not just
  built it — to `ghcr.io/pcalnon/<name>:X.Y.Z` (data 0.14.0, cascor 0.11.0, worker 0.6.0,
  recurrence 0.5.0, canopy 0.8.0). Nine sites, five unique images, each re-probed against
  GHCR for tag presence and an `amd64,arm64` manifest. `build:` is kept for local dev;
  `demo-seed` (no `build:` of its own) is pinned to the same ref as the `juniper-data`
  service it reuses. Design of record: `juniper-ml/notes/JUNIPER_2026-09-05_JUNIPER-ECOSYSTEM_CONTAINER-REGISTRY-PUBLISHING-PLAN.md`
  §5 Wave 3.
- **`Published Image Refs` CI gate** (`scripts/verify_published_images.py`, plan D-1) — every
  pinned ref is checked against GHCR's manifest API for existence *and* both architectures.
  Catches a compose ref that was never published, or published single-arch, which compose
  would otherwise report as a pull failure at `up` time on the host that needed it. Six
  negative controls; exits 2 rather than 0 when it matches zero refs, so a wholesale revert
  to `:latest` cannot read as a pass. Offline companion `tests/test_published_image_refs.py`
  pins the ref shape and the per-service census.
- **The test-runner image is published** to `ghcr.io/pcalnon/juniper-deploy-test`
  (`.github/workflows/publish-image.yml`, multi-arch, release-driven), so the live-stack
  suite can be run against a deployed stack from a host with no juniper-deploy checkout.
  `util/check_image_test_suite.py` asserts on the publish path that the packaged suite
  actually collects, with the expected count derived from the checkout rather than hardcoded.
- **`.dockerignore`** — the build context holds `secrets/` with eight live credential files,
  and Docker does not honour `.gitignore`. `Dockerfile.test` copies an explicit allowlist and
  this file covers the same ground independently.

### Fixed

- **The containerized test runner had been broken for six months and ran zero tests.**
  Commit `65def44` (2026-03-13, *"fix: resolve conftest import errors in test suite"*) added
  `tests/conftest.py`'s `from constants import ...` **and** `pyproject.toml`'s
  `pythonpath = ["tests"]` together — repairing the host path while silently breaking the
  container path, because `Dockerfile.test` never copied `pyproject.toml`. Every run died at
  `ImportError while loading conftest ... ModuleNotFoundError: No module named 'constants'`
  before executing a single test. `Dockerfile.test` now copies it.
- **The Helm chart's four Juniper images were unreachable and their tags were stale.**
  `registry: ""` made `juniper.image` render a bare `juniper-data:0.6.0`, which Kubernetes
  resolves against `docker.io/library` — so the chart only deployed where the images had been
  side-loaded by hand. Each block now sets `registry: "ghcr.io/pcalnon"` and its published
  tag (data 0.6.0 → 0.14.0, cascor 0.4.0 → 0.11.0, canopy 0.4.0 → 0.8.0, worker
  0.3.0 → 0.6.0). Set per-block and **not** as `global.imageRegistry`: that key is a Bitnami
  convention the bundled redis subchart also honours, and setting it rewrites redis to
  `ghcr.io/pcalnon/bitnami/redis:...`, which does not exist and makes `helm template` fail
  outright.

### Changed

- **`Dockerfile.test` packages the live-stack suite only** — `test_health`,
  `test_availability`, `test_data_service`, `test_full_stack` (51 tests) — and its `CMD`
  targets them. The other ~269 tests are repo-hygiene checks that assert things about
  `docker-compose.yml`, the `Makefile`, `.github/workflows/`, the Helm chart and the
  prometheus rules; they read 15+ repo paths, are meaningless pointed at a deployed stack,
  and packaging them would mean copying essentially the whole repo into a public image. They
  continue to run in CI on a checkout. `docker compose --profile test up` previously ran
  nothing at all (see the six-month breakage above), so there is no behaviour regressed.
- `Dockerfile.test` now carries the standard build args and OCI labels
  (`org.opencontainers.image.source` and friends), matching the five service Dockerfiles —
  without them a GHCR package has no link back to this repo and `make doctor` has no
  revision to compare.


### Fixed

- **Containerized snapshots were never persisted, and canopy's snapshot list was always empty.**
  `juniper-cascor-snapshots` mounted at `/app/data`, while the cascor service writes
  `/app/cascor-snapshots` and the CLI tier writes `/app/src/cascor_snapshots` — one directory away in
  both cases — and compose set no snapshot variable at all. So every containerized snapshot went to
  the container's writable layer and died on recreate, silently, because the save path only warns.
  The same gap left `juniper-canopy` (which LISTS snapshots by reading a local directory, defaulting
  to `./snapshots` relative to its own CWD) with nothing mounted anywhere, so the dashboard returned
  `{"snapshots": [], "message": "No snapshots available"}` while cascor held the `.h5`. Predates the
  storage-convention work; not a regression.
- **The Helm chart carried the identical defect** — `cascor-deployment.yaml` mounted the snapshots
  PVC at `/app/data`, so a 10Gi volume sat idle while the pod wrote to its ephemeral layer. Now
  `/app/cascor-snapshots`. `values.yaml` records that the cluster path is an **accepted exception**
  to backup-captured snapshots: a PVC is invisible to a tree-walking backup, `ReadWriteOnce` cannot
  be shared across nodes, and `helm uninstall` destroys it.

### Changed

- **Snapshots are now a BIND MOUNT of the host's shared root, not a named volume**
  (`${JUNIPER_CASCOR_SNAPSHOTS_HOST_DIR:-../juniper-cascor/cascor-snapshots}:/app/cascor-snapshots`),
  on both cascor services and on the canonical `juniper-canopy`, with
  `JUNIPER_CASCOR_SNAPSHOTS_DIR` / `JUNIPER_CANOPY_SNAPSHOT_DIR` **declared** rather than derived.
  Three properties the named volume did not have: it survives `docker compose down -v` and
  `make clean` (snapshots are protected project assets); it is the same directory the host's CLI and
  systemd tiers use, so a model saved by a container is restored by a host run and vice versa; and it
  sits inside the Juniper tree the whole-tree offline backup walks. The `juniper-cascor-snapshots`
  volume is retired — it held nothing.
  - This is a deliberate **departure from the file's own convention**, which is otherwise
    "config in via a read-only in-project bind, data out via a named volume". No named volume can
    satisfy backup capture or survive `-v`. Recorded here so a later reviewer does not correct it back.
  - Canopy's mount is read-write because it appends `snapshot_history.jsonl` and mkdirs the root; it
    has no delete path (no `unlink`/`rmtree`/`os.remove` in `src/main.py`), so this cannot become a
    UI delete button over the archive. `juniper-canopy-demo` / `-dev` run `JUNIPER_CANOPY_DEMO_MODE`
    and are deliberately left unmounted.

### Added

- **`scripts/preflight_snapshot_root.sh`** + `make snapshot-preflight`, wired into `up` / `demo` /
  `dev` / `monitor` ahead of `docker compose up`. Compose resolves a relative bind source against the
  **compose file's** directory, and where a wrong `build.context` fails loudly, a wrong bind source
  fails *quietly* — the daemon creates it **root-owned** and the stack comes up healthy over an empty
  archive, EPERMing the uid-1000 container on every save. The preflight verifies existence, type,
  writability, `.h5` presence, and that the root sits inside the Juniper tree; bypass with
  `JUNIPER_SNAPSHOT_ROOT_OK=1`. It caught the failure on its first run against a worktree checkout.
- `.env.example` gains `JUNIPER_CASCOR_SNAPSHOTS_HOST_DIR` (and a demo-only override) — the first
  path-valued variable in this repo's configuration surface, documented with the
  resolved-against-the-project-directory semantics and the must-be-absolute-for-a-remote-context caveat.

### Added

- **Image-provenance preflight for the bring-up path** (`make up` / `demo` / `dev` / `monitor` / `obs-demo`) — the **inverse** of the build-freshness preflight below: that one stops `make build` from baking images out of stale checkouts; this one stops `docker compose up` from **running** images that no longer match the code on disk ("checkout updated but image not rebuilt"). Builds on the existing build-provenance stamps (`scripts/provenance_sha.sh` → `GIT_SHA` build arg → OCI `org.opencontainers.image.revision` label) and shares `scripts/doctor.sh`'s comparison conventions (prefix-compare for 7/8-char short SHAs, `-dirty` semantics) — doctor stays the interactive running-stack auditor; this is the enforcing bring-up gate:
  - **`scripts/preflight_image_provenance.sh`** (new): renders `docker compose config --format json` for the profiles about to come up, pairs every service's `image:` with its `build.context`'s **enclosing** git repo (nested contexts resolve; shared images — `juniper-cascor:latest` ×2, `juniper-canopy:latest` ×3 — are checked once), reads each **built** image's revision label (`docker image inspect`, not the running container — `up` recreates from the built tag), and classifies: `MATCH` (ok) / `STALE` or orphaned-`DIRTY` on a default-branch checkout (**fail, exit 1** — behind-count when the revision is in local history, `make build` fix hint) / in-flight `DIRTY`, non-default `BRANCH` mismatch, `NO-IMAGE` (compose builds it fresh), label-less or daemon-unreachable `UNVERIFIED` (warn only). Escape hatch: `JUNIPER_IMAGE_STALE_OK=1` env or `--allow-stale`; offline `--config-json` + `--image-provenance-map` modes drive the CI gate without a Docker daemon.
  - **`Makefile`**: runs after the bind-posture preflight and before `docker compose ... up` in all five bring-up targets, plus a standalone `make image-preflight`.
  - **`tests/test_image_provenance_preflight.py`** (new gate, 20 tests): hermetic (synthetic git repos + provenance map, no daemon): match passes (incl. 7/8-char prefix); default-branch stale and unknown-revision fail loudly; both escape hatches downgrade; feature-branch / unbuilt / label-less / match-but-dirty-checkout / in-flight-dirty warn; orphaned-dirty fails; shared-image dedupe; image-only and build-only services skipped; exit-2 usage contract; and a Makefile-wiring gate pinning bind-preflight → image-preflight → `up` order in every bring-up target.
- **Build-freshness preflight for `make build` / `make build-no-cache`** (incident of record 2026-07-07: `make build` silently built images from juniper-cascor / juniper-canopy checkouts 3 / 5 commits behind their already-merged sibling PRs cascor#393 / canopy#432, shipping the old single-flag SEC-F22 bind-guard against #148's new two-flag env — juniper-cascor crash-looped on start and blocked canopy + both workers). The compose stack builds first-party images from **local sibling checkouts** (`build.context: ../juniper-cascor` etc.), so image freshness is bounded by local-checkout freshness, not GitHub main; this preflight makes that boundary visible and enforced:
  - **`scripts/preflight_build_freshness.sh`** (new): renders `docker compose config --format json`, resolves every unique `build.context` to its **enclosing** git repository (contexts may be nested subdirectories, e.g. `../juniper-recurrence/juniper-recurrence`, and are checked once per repo), fetches the origin default branch (local-path remotes work offline; a fetch failure degrades to a warning), and classifies each: `FRESH` (ok) / `STALE` / `DIVERGED` (**fail, exit 1** — names the repo and the `git -C <repo> pull --ff-only` fix) / `AHEAD`, non-default `BRANCH`, `DIRTY` tree, `UNVERIFIED`, `MISSING` (warn only — deliberate dev flows never block). Escape hatch: `JUNIPER_BUILD_STALE_OK=1` env or `--allow-stale`; offline `--config-json` + `--no-fetch` modes drive the CI gate. Mirrors `preflight_bind_posture.sh` (bash orchestration + stdlib-python JSON parse, no jq; exit 0/1/2 contract).
  - **`Makefile`**: the preflight runs as the first recipe line of `build` and `build-no-cache` (a failure aborts before `docker compose build`), plus a standalone `make build-preflight`.
  - **`tests/test_build_freshness_preflight.py`** (new gate): drives the script's offline mode against synthetic git repos (hermetic — the "origins" are local paths, so the default-fetch path is exercised without network): fresh passes; behind fails loudly with the fix hint; the escape hatch downgrades; branch/ahead/dirty/non-git/missing only warn; diverged fails; nested contexts dedupe to one enclosing-repo check; plus a shipped-compose coverage-domain drift gate and a Makefile-wiring gate (unwiring the preflight fails CI).

### Fixed

- **`scripts/doctor.sh` — service list derived from the compose render, not hardcoded** (drift spotted while grounding the image-provenance preflight). Doctor's hardcoded 4-entry `SERVICES` array had drifted: `juniper-recurrence` and the `juniper-cascor-demo` / `juniper-canopy-demo` / `juniper-canopy-dev` variants were never checked. Worse, every built service is profile-gated while the `docker compose ps -q <service>` lookup passed **no** `--profile` flags — compose could not resolve the service name, so the "prefer the running container's image" branch never fired and doctor silently always inspected the built `:latest` tag instead. Now doctor derives `(service, image, build-context)` rows from `docker compose config --format json` (all profiles by default; same mechanism as the preflight family), resolves each build context to its **enclosing** git repo (nested contexts like `../juniper-recurrence/juniper-recurrence` work), and passes the same profile args to the `ps` lookup so the running container's image really is preferred when up. Classification (FRESH / STALE / UNKNOWN / DIRTY, prefix compare, `-dirty` precedence) and exit semantics are unchanged; coverage went from 4 services to all 8. Offline `--config-json` + `--image-provenance-map` seams added for CI. New hermetic gate `tests/test_doctor_provenance_derivation.py` (13 tests: per-service rows incl. shared images + nested contexts, classification parity, skip rules, exit codes, and a shipped-compose coverage-domain drift gate); `tests/test_makefile_doctor.py`'s hardcoded-list lint replaced with a derivation-mechanism lint that also forbids reintroducing a `SERVICES=(` array.

### Security

- **SEC-F22 / D2 — explicit two-flag bind attestation + verifiable preflight** (design of record: `juniper-ml/notes/JUNIPER_2026-07-03_JUNIPER-CANOPY_CONTROL-SURFACE-AUTH-AND-NAT-DESIGN.md` §4 Option A / §8 D2; trust contract `notes/DEPLOYMENT_TRUST_CONTRACT_2026-07-04.md` §3/§5). The canopy + cascor containers bind `0.0.0.0` inside their netns (`..._HOST=0.0.0.0`), so the app-layer startup bind-guard (sibling canopy/cascor PRs) would hard-fail unless the bind posture is attested. This PR ships the **deploy side** of that contract:
  - **`docker-compose.yml`**: every canopy/cascor service (`juniper-cascor`, `juniper-cascor-demo`, `juniper-canopy`, `juniper-canopy-demo`, `juniper-canopy-dev`) now sets `JUNIPER_<SVC>_LOOPBACK_PUBLISH_ATTESTED: "true"` — attesting the reachable surface is the loopback-only host publish (`${BIND_HOST:-127.0.0.1}:` in `ports:`). `JUNIPER_<SVC>_AUTH_PROXY_ATTESTED` (the Phase-4 / D7 attestation-only proxy flag) is deliberately set **nowhere** (no fronting proxy exists). The stale single-flag `FRONTING_AUTH_ATTESTED` sketch is removed from the trust contract.
  - **`scripts/preflight_bind_posture.sh`** (new — **verifiable**): renders `docker compose config --format json` and asserts every published host port of each `..._LOOPBACK_PUBLISH_ATTESTED=true` service binds a loopback IP (`127.0.0.0/8` / `::1`). A service that attests loopback-publish but publishes a non-loopback host IP without also setting `..._AUTH_PROXY_ATTESTED=true` fails loudly (exit 1) — catching the silent `BIND_HOST=0.0.0.0` footgun BEFORE bring-up. Parse-only (`docker compose config` never touches the running stack); an offline `--config-json` mode drives the CI gate.
  - **`Makefile`**: the preflight runs before `docker compose up` in `up` / `demo` / `dev` / `monitor` / `obs-demo` (a failure aborts the target), plus a standalone `make preflight` that checks every profile.
  - **`tests/test_compose_bind_posture_attestation.py`** (new gate, mirrors `test_compose_metrics_subnet_alignment.py`): the shipped compose is loopback-published for every attested service; canopy + cascor both carry the flag; `AUTH_PROXY_ATTESTED` is set nowhere; no stale `FRONTING_AUTH_ATTESTED`; and the preflight PASSES the shipped config while BITING (exit 1) on an injected non-loopback publish.
  - **Merge coupling**: this deploy PR **must merge together with** the sibling canopy + cascor bind-guard PRs (the compose attests the posture the apps enforce). **Deploy-gated** (Overtoad-approved env/deploy change — not rolled out by merge).
- **SEC-F19 / D5 — deterministic metrics subnets** (design of record: `juniper-ml/notes/JUNIPER_2026-07-03_JUNIPER-CANOPY_CONTROL-SURFACE-AUTH-AND-NAT-DESIGN.md` §5 Option C1, §8 D5; audit `juniper-ml/notes/JUNIPER_2026-07-02_JUNIPER-ECOSYSTEM_STACK-SECURITY-AUDIT-PLAN.md` §5.2 HO-3). Pinned each of the four compose networks to a static `ipam.config.subnet` — `backend 172.28.0.0/16` + `data 172.29.0.0/16` (both `internal: true`), `frontend 172.30.0.0/16`, `monitoring 172.31.0.0/16` — and re-pinned `.env.observability`'s `*_METRICS_TRUSTED_IPS` to **exactly** the subnets each scrape target shares with Prometheus (`juniper-data` → 172.28/172.29; `juniper-cascor` / `juniper-canopy` → 172.28/172.29/172.30; each plus loopback). This removes the dynamic-IPAM drift that let the live bridge move to `172.23.0.0/16` — outside the old `172.18–21` allowlist — yielding either a 403 scrape failure (availability) or a whole-subnet-trust widening (authorization). Subnets are the **top four /16s of Docker's default address pool**, chosen to avoid Docker's bottom-up auto-assignment; collision-checked 2026-07-04 against the host daemon (`docker network inspect` — only `172.17.0.0/16` allocated). The allowlist is reframed (compose + `.env.observability` comments) as **network-scope authorization** (which subnets may scrape), backed by `internal: true` isolation + the fail-closed `MetricsAuthMiddleware` — **not** per-host authentication; the middleware is unchanged. New drift gate `tests/test_compose_metrics_subnet_alignment.py` asserts the pinned `ipam` subnets and the allowlist CIDRs agree so they cannot silently diverge; `tests/test_compose_metrics_trusted_ips_wired.py` updated to the pinned CIDRs. **Deploy-gated** (Overtoad-approved env/deploy change — not rolled out by merge).
- **SEC-F22 / SEC-F19 / D8 — deployment trust contract (Phase 0).** New `notes/DEPLOYMENT_TRUST_CONTRACT_2026-07-04.md` records the stack's trust model: network position **is** the trust boundary; the control surface is loopback-bound by default (DEPLOY-08, `tests/test_compose_security_config.py`); `BIND_HOST=0.0.0.0` (`.env.example:11`) is supported **only** behind a fronting authenticating proxy (deferred, D7 — not present in this repo yet); the per-IP WS caps are DoS-dampening, not authentication; the metrics allowlist is network-scope authorization. The enforcing app-layer **bind-guard** (D2, canopy + cascor) is the deferred complement — **no merged PR as of 2026-07-04** (verified: cascor has it in-flight/uncommitted, canopy none).

### Changed

- **CFG-06** (follow-up #2 of 3 from the cascor-worker design doc §7 rollout plan): worker container-side env-var names migrated from legacy `CASCOR_*` / `CASCOR_WORKER_*` to canonical `JUNIPER_CASCOR_WORKER_*` across both deploy surfaces. Worker image >= 0.4.0 emits `DeprecationWarning` for any remaining legacy name; this change stops the warnings firing in default deploys.
  - **`docker-compose.yml`** (worker service block at lines 224-233): `CASCOR_SERVER_URL` → `JUNIPER_CASCOR_WORKER_SERVER_URL`; `CASCOR_HEARTBEAT_INTERVAL` → `JUNIPER_CASCOR_WORKER_HEARTBEAT_INTERVAL`. The host-side `${CASCOR_WORKER_*_URL}` / `${CASCOR_WORKER_*_HEARTBEAT_INTERVAL}` interpolations are intentionally left as-is (operator-facing rename is a separate concern). `CASCOR_AUTH_TOKEN_FILE` is **intentionally not renamed** in this PR — the secret-file handling path (`_FILE` suffix) needs separate verification before the canonical rename.
  - **`k8s/helm/juniper/values.yaml`** (`worker.env` map): `CASCOR_HEARTBEAT_INTERVAL` → `JUNIPER_CASCOR_WORKER_HEARTBEAT_INTERVAL`.
  - **`k8s/helm/juniper/templates/worker-deployment.yaml`** (worker container `env:`): `CASCOR_SERVER_URL` → `JUNIPER_CASCOR_WORKER_SERVER_URL`; `CASCOR_AUTH_TOKEN` → `JUNIPER_CASCOR_WORKER_AUTH_TOKEN` (plain env var via `secretKeyRef`, no `_FILE` complication); `CASCOR_WORKER_HEALTH_BIND` → `JUNIPER_CASCOR_WORKER_HEALTH_BIND`; `CASCOR_WORKER_HEALTH_PORT` → `JUNIPER_CASCOR_WORKER_HEALTH_PORT`.
  - **`tests/test_helm_chart_probes.py`**: positive + negative health-env-var assertions updated to the canonical names (lines 185-186, 195-196).
  - **`tests/test_compose_security_config.py`**: `forbidden_env_vars` invariant extended with `JUNIPER_CASCOR_WORKER_AUTH_TOKEN` so the new canonical name is also blocked from being set as a plain env var (DEPLOY-09 + DEPLOY-11 invariant — secret may only be `_FILE`-mounted).
  - Full deploy test suite: 60 passed, 27 skipped (docker-stack tests, unaffected), 0 failed. `docker compose --profile full config` renders cleanly.
  - **Out of scope**: operator-facing documentation (`AGENTS.md`, `README.md`, `docs/REFERENCE.md`) updates live in follow-up #3 (next PR) per the design doc §7 split.
- **CFG-06 docs sweep** (follow-up #3 — juniper-deploy half; cascor-worker half shipped via [cascor-worker #87](https://github.com/pcalnon/juniper-cascor-worker/pull/87)). `docs/REFERENCE.md` "Kubernetes Secret Keys" table updated: the `cascor_auth_token` row now references the canonical `JUNIPER_CASCOR_WORKER_AUTH_TOKEN` env var (was `CASCOR_AUTH_TOKEN`) matching the rename shipped in [#80](https://github.com/pcalnon/juniper-deploy/pull/80)'s `worker-deployment.yaml` edit. `AGENTS.md` + `README.md` "Docker Secret env-var mappings" tables describe compose-only `*_FILE` mounts and remain accurate (compose's `CASCOR_AUTH_TOKEN_FILE` was intentionally left unchanged in #80).

### Added

- **OQ-2: build-provenance `-dirty` detection — `make doctor` / `make health` now flag images built from uncommitted code.** New `scripts/provenance_sha.sh` prints a repo's short HEAD SHA suffixed with `-dirty` when its working tree has uncommitted *tracked* changes (untracked artifacts like `*.egg-info`, `__pycache__`, `.env` are ignored via `--untracked-files=no`, so they don't spuriously mark every developer build dirty). The Makefile's `PROVENANCE_ENV` stamps SHAs through it, so an image built from a dirty tree carries an `abc1234-dirty` revision label. `scripts/doctor.sh` recognizes the marker and reports **DIRTY** (exiting non-zero) — checked *before* the FRESH prefix-compare, which would otherwise pass `abc1234-dirty` as a match for `abc1234`; `scripts/health_check.sh`'s DRIFT column shows **DIRTY** likewise. Closes OQ-2 of the build-provenance design (ratified 2026-06-14 but previously unshipped). Tests: `tests/test_provenance_sha.py` (clean / dirty-tracked / untracked-only / non-repo) + extended `tests/test_makefile_doctor.py`.

- **Build-provenance drift checker — `make doctor`** (juniper-ml design [#412](https://github.com/pcalnon/juniper-ml/pull/412), Part 7). New `scripts/doctor.sh` reads each Juniper image's `org.opencontainers.image.revision` OCI label via `docker inspect` (the running container's image when up, else the built `:latest`) and compares it to the sibling source repo's `git rev-parse --short HEAD`, reporting **FRESH / STALE / UNKNOWN** per service and exiting non-zero when any image is STALE. `docker inspect` is used rather than `/v1/health` so the check works for services whose port is not host-published (e.g. juniper-data). `scripts/health_check.sh` gains companion **GIT_SHA + DRIFT** columns (sourced from the new `/v1/health` `git_sha` field). Follow-up to the build-args wiring in [#118](https://github.com/pcalnon/juniper-deploy/pull/118); fully populated once the service provenance PRs land and images are rebuilt. Regression test: `tests/test_makefile_doctor.py` (9 tests).

- **METRICS-MON R1.3 / seed-04 (Helm chart 1.0.0 → 1.1.0)**: opt-in HTTP probe wiring for the `juniper-cascor-worker` Deployment, gated by the new `worker.healthcheck.enabled` flag (default **`false`**). When flag is `false`, `worker-deployment.yaml` continues to render the legacy `exec: kill -0 1` probes — operators on older worker images are unaffected. When the flag is `true`, the chart:
  - exposes a named container port `health` on `worker.healthcheck.port` (default `8210`);
  - injects `CASCOR_WORKER_HEALTH_BIND=0.0.0.0` and `CASCOR_WORKER_HEALTH_PORT=<port>` into the worker pod env (the worker image at >= 0.4.0 binds localhost-only by default);
  - replaces the `exec` probes with `httpGet` probes against `/v1/health/live` and `/v1/health/ready` per the R1.2 contract.
  This flag remains `false` in chart 1.1.0; chart 1.2.0 will flip the default to `true` after staging burn-in (two-step rollout per the design doc, §8). New regression tests in `tests/test_helm_chart_probes.py` assert both flag states render correctly. See [`notes/code-review/METRICS_MONITORING_R1.3_WORKER_HEARTBEAT_DESIGN_2026-04-27.md`](https://github.com/pcalnon/juniper-ml/blob/main/notes/code-review/METRICS_MONITORING_R1.3_WORKER_HEARTBEAT_DESIGN_2026-04-27.md) in juniper-ml. Companion app PRs (merged 2026-04-27/28): pcalnon/juniper-cascor#150, pcalnon/juniper-cascor-worker#37.
- Track 5C — DEPLOY-07: Compose-level resource limits via three new YAML anchors (`x-resources-heavy`, `x-resources-light`, `x-resources-tiny`) in `docker-compose.yml`. Heavy tier (juniper-cascor, juniper-cascor-demo, juniper-cascor-worker) gets `${RESOURCES_HEAVY_CPUS:-4.0}` / `${RESOURCES_HEAVY_MEMORY:-8G}` limits; light tier (juniper-data, juniper-canopy variants, prometheus, grafana) gets `${RESOURCES_LIGHT_CPUS:-1.0}` / `${RESOURCES_LIGHT_MEMORY:-2G}`; tiny tier (alertmanager, redis) gets `${RESOURCES_TINY_CPUS:-0.5}` / `${RESOURCES_TINY_MEMORY:-256M}`. Override any value via the corresponding env var. One-shot containers (`demo-seed`, `test-runner`) intentionally skipped.
- Track 5C — DEPLOY-12: Host-side service ports added to `scripts/config.sh` as `JUNIPER_DATA_PORT`, `JUNIPER_CASCOR_PORT`, `JUNIPER_CANOPY_PORT` with `${VAR:-default}` substitution. `scripts/wait_for_services.sh` now uses these instead of the inline `8100` / `8050` literals it had before.
- Track 5C — DEPLOY-09 + DEPLOY-11: Regression test `test_secrets_only_no_plain_api_key_env_vars` in `tests/test_compose_security_config.py` ensures no compose service ever re-introduces a plain `*_API_KEY*` or `CASCOR_AUTH_TOKEN` env var.

### Changed

- Track 5C — DEPLOY-09: Removed the plain `CASCOR_AUTH_TOKEN: "${CASCOR_WORKER_AUTH_TOKEN:-}"` env var from the `juniper-cascor-worker` service in `docker-compose.yml`. The token is now read exclusively from the Docker secret file at `/run/secrets/cascor_auth_token` (mount + `CASCOR_AUTH_TOKEN_FILE` env var pointing at it remain). Closes the leak path through `docker inspect`, container env dumps, and accidentally-committed `.env` files.
- Track 5C — DEPLOY-11: Same hardening applied to API-key wiring across `juniper-data`, `juniper-cascor`, and `juniper-canopy` — the plain `JUNIPER_DATA_API_KEYS`, `JUNIPER_CASCOR_API_KEYS`, `JUNIPER_DATA_API_KEY`, and `JUNIPER_CASCOR_API_KEY` env vars were removed. Each service now reads from its `*_FILE` variant only. The `secrets.example/*` placeholder files keep the auth-on default working out of the box.
- Track 5C — DEPLOY-15: Pinned Helm chart image tags off `latest` in `k8s/helm/juniper/values.yaml`: `data.image.tag` `latest` → `0.6.0`; `cascor.image.tag` `latest` → `0.4.0`; `canopy.image.tag` `latest` → `0.4.0`; `worker.image.tag` `latest` → `0.3.0`. Bump these in lockstep with each app's release. Reproducible deployments are now the default.
- Track 5C — DEPLOY-06 + DEPLOY-16: Set a non-empty placeholder default for `kube-prometheus-stack.grafana.adminPassword` (`change-me-juniper-grafana`) and added the `admin.existingSecret` / `admin.userKey` / `admin.passwordKey` indirection so production deployments can point at a Kubernetes Secret. Empty default previously installed Grafana with a predictable credential.
- Track 5C — DEPLOY-10: Demo profile services (`juniper-cascor-demo`, `juniper-canopy-demo`, `juniper-canopy-dev`) now ship with `*_RATE_LIMIT_ENABLED=true` / `*_RATE_LIMIT_REQUESTS_PER_MINUTE=60` defaults, matching the full profile. Auth remains intentionally disabled in demo mode (open-by-design), but rate limiting prevents a single client from knocking the demo over.

### Changed (BREAKING — Helm chart major version bump 0.2.1 → 1.0.0)

- **METRICS-MON R1.2 / seed-02 / seed-03**: corrected `livenessProbe.httpGet.path` and `readinessProbe.httpGet.path` defaults in `k8s/helm/juniper/values.yaml` to point at the per-service R1.2 probe endpoints. Before this change three of the six probe paths pointed at `/v1/health` (the legacy combined no-op endpoint) instead of the new `/v1/health/live` (in-process liveness tick) and `/v1/health/ready` (503-on-not_ready) endpoints introduced in juniper-data v0.4.x, juniper-cascor v0.4.x, and juniper-canopy v0.4.x.
  - **juniper-data**: liveness `/v1/health` → `/v1/health/live`; readiness `/v1/health` → `/v1/health/ready`
  - **juniper-cascor**: liveness `/v1/health` → `/v1/health/live`; readiness already `/v1/health/ready`
  - **juniper-canopy**: liveness `/v1/health` → `/v1/health/live`; readiness `/v1/health` → `/v1/health/ready`
  - Helm chart `version` and `appVersion` bumped from `0.2.1` to `1.0.0` to signal the breaking probe-path default change. Operators with overridden `values-*.yaml` files are unaffected; operators relying on chart defaults must re-render.
  - New regression test `tests/test_helm_chart_probes.py` runs `helm template` and asserts each Juniper Deployment uses the R1.2 probe paths (skipped when `helm` binary is unavailable).
  - See [`notes/code-review/METRICS_MONITORING_R1.2_PROBE_DESIGN_2026-04-27.md`](https://github.com/pcalnon/juniper-ml/blob/main/notes/code-review/METRICS_MONITORING_R1.2_PROBE_DESIGN_2026-04-27.md) in juniper-ml for the cross-repo contract; companion app PRs merged 2026-04-27: pcalnon/juniper-data#51, pcalnon/juniper-cascor#147, pcalnon/juniper-canopy#183. `docker-compose.yml` healthchecks (which target `/v1/health` directly) are unchanged — Compose has no live/ready distinction.

### Added

- Track 5B/5C — CI-03: New `tests` job in `.github/workflows/ci.yml` that installs `requirements-test.txt` and runs `pytest tests/`. Wires the existing 1,427 lines of test code into CI for the first time; live-service tests skip cleanly via the `require_*` fixtures. Added to the `required-checks` quality gate alongside `pre-commit`, `sops-validation`, and `validate-compose`.
- Track 5B/5C — DEPLOY-08: Introduced a `BIND_HOST` environment variable (default `127.0.0.1`) that governs the host-side bind address of every published port in `docker-compose.yml` (`juniper-data`, `juniper-cascor`, `juniper-cascor-demo`, `juniper-canopy`, `juniper-canopy-demo`, `juniper-canopy-dev`). Cascor and canopy ports are now loopback-only out of the box; set `BIND_HOST=0.0.0.0` to publish externally.
- Regression tests `test_published_ports_default_to_loopback_bind` (DEPLOY-08) and `test_canopy_dev_can_reach_juniper_data` (DEPLOY-13) in `tests/test_compose_security_config.py`.
- Track 5A — DEPLOY-02: AlertManager service added to `docker-compose.yml` (image `prom/alertmanager:v0.27.0`, profile `observability`, host port `${ALERTMANAGER_PORT:-9093}`, healthcheck on `/-/healthy`). Closes the gap where `prometheus.yml` references `alertmanager:9093` but no container existed to serve it. Added `ALERTMANAGER_PORT` documentation to `.env.example`.
- Hardcoded-values refactor (Wave 1 + Wave 4): introduced YAML merge-key healthcheck anchors in `docker-compose.yml` (`x-healthcheck-defaults`, `x-healthcheck-cascor`, `x-healthcheck-canopy`, `x-healthcheck-worker`, `x-healthcheck-redis`) and rewired all 8 container healthchecks to consume them via `<<: *anchor`. New env vars `WORKER_REPLICAS` and `HEALTHCHECK_*` (interval/timeout/retries/start_period, plus per-service overrides) interpolate into the anchors for runtime tuning without editing the compose file.
- New `scripts/config.sh` (Wave 1) and expanded `tests/constants.py` (Wave 3) — sourced by shell scripts and used by integration tests to eliminate inline literals (service URLs, port numbers, retry tuning, healthcheck endpoints).
- Documentation headers added to `prometheus/prometheus.yml` and `grafana/provisioning/datasources/prometheus.yml` mapping the remaining inline literals to their corresponding env vars and explaining why each value cannot be interpolated by the upstream image.

### Changed

- Track 5A — DEPLOY-01: Renamed compose secret `juniper_data_api_key` (singular) to `juniper_data_api_keys` (plural) to match the application config (`JUNIPER_DATA_API_KEYS_FILE` already pointed at `/run/secrets/juniper_data_api_keys`). Updated the secret definition's default path to `secrets.example/juniper_data_api_keys.txt`, renamed the override env var to `JUNIPER_DATA_API_KEYS_FILE`, updated the `tests/test_compose_security_config.py` assertions, and updated the CI stub filename in `.github/workflows/ci.yml`.
- Track 5A — DEPLOY-03: Prometheus volume mount changed from a single-file bind (`./prometheus/prometheus.yml:/etc/prometheus/prometheus.yml:ro`) to a directory bind (`./prometheus:/etc/prometheus:ro`) so the `recording_rules.yml` and `alert_rules.yml` files referenced by `prometheus.yml`'s `rule_files:` block are reachable inside the container.
- Hardcoded-values refactor (Wave 3 + Wave 4): replaced inline service URLs, port numbers, retry counts, and healthcheck endpoints across `up.sh`, `down.sh`, `status.sh`, and `restart.sh` with values sourced from `scripts/config.sh`. `replicas: 2` for the worker service is now `replicas: ${WORKER_REPLICAS:-2}`.
- `tests/constants.py` expanded to centralize the per-service expected ports, healthcheck paths, and Docker network names referenced by integration tests.
- AGENTS.md "Environment Variables" section gained a new "Healthcheck Tuning" subsection documenting the merge-key anchors and the override variables.
- Aligned Helm chart version with app version: `k8s/helm/juniper/Chart.yaml` `version` bumped `0.1.0` -> `0.2.0` to match `appVersion`. Establishes the going-forward convention that chart `version` and `appVersion` track together.
- Track 5B/5C — DEPLOY-13: `juniper-canopy-dev` now attaches to the `backend`, `data`, and `frontend` networks (was `frontend` only) so the dev profile can reach `juniper-data` (which is on `backend`/`data`). Closes the broken-by-design isolation in the dev profile.
- Track 5B/5C — DEPLOY-05: Helm chart `k8s/helm/juniper/values.yaml` now sets `redis.auth.enabled: true` with a placeholder default password (`change-me-juniper-redis`); production deployments should override via `redis.auth.existingSecret`. The `juniper.redis.url` helper template injects the password into the rendered `REDIS_URL` when auth is enabled, so canopy connects with credentials end-to-end.

### Fixed

- `CHANGELOG.md` 0.2.0 section: corrected Redis image version reference from "Redis 7-alpine" to "Redis 7.4-alpine" to match the pinned `redis:7.4-alpine` in `docker-compose.yml`.

### Notes

- Wave 5 verified: `docker compose config` succeeds, `promtool check config` succeeds against `prometheus/prometheus.yml`, and override smoke tests pass for `WORKER_REPLICAS=5` and `HEALTHCHECK_INTERVAL=42s`.
- All 29 integration tests pass (42 skipped — they require running services); pre-commit (9 hooks: shellcheck, yamllint, helm-lint, sops-check) is clean.
- No service behavior changes — every healthcheck merges to the same final command/interval/timeout/retries/start_period as before the refactor.

## [0.2.0] - 2026-04-08

### Added

- Demo, dev, and full Docker Compose profiles for different operational modes
- Observability stack: Prometheus v3.10.0, AlertManager v0.28.1, Grafana 12.4.0 with `observability` profile
- Auto-provisioned Grafana dashboards for all Juniper services (overview, data, cascor, canopy)
- Grafana dashboard provider configuration and home dashboard (`juniper-overview.json`)
- Grafana datasource with stable UID (`prometheus`), `httpMethod: POST`, and `timeInterval: 10s`
- Prometheus alerting rules, recording rules, and AlertManager routing configuration
- Enhanced Prometheus scrape configuration with per-job intervals, service/environment labels, and self-monitoring
- Redis service for juniper-canopy session/cache store (full and test profiles)
- `juniper-cascor-worker` service for distributed training (Phase 3, full and test profiles)
- Kubernetes Helm chart for Juniper stack deployment (Phase 4)
- Docker secrets support for API keys and Grafana admin password (`secrets/` directory)
- SOPS encryption configuration for environment secret files
- `Makefile` developer interface with 23 targets wrapping Docker Compose commands
- `make monitor` target for full stack with observability (Prometheus + Grafana)
- `make prepare-secrets` target to create placeholder secret files
- `health_check.sh` script for formatted health report output
- `wait_for_services.sh` script for polling health endpoints until ready
- `test_demo_profile.sh` integration test script (7-step demo validation)
- `test_health_enhanced.sh` enhanced health check validation (8-step schema checks)
- `Dockerfile.test` for containerized integration test execution via `test` profile
- Integration test suite: `test_health.py`, `test_data_service.py`, `test_full_stack.py`, `test_availability.py`
- `test_compose_security_config.py` Docker security regression tests
- CI/CD pipeline (`.github/workflows/ci.yml`) with pre-commit, compose validation, and Docker integration jobs
- Dependabot configuration for pip and GitHub Actions dependency updates
- CODEOWNERS file for code review routing
- Comprehensive documentation suite: `QUICK_START.md`, `ENVIRONMENT_SETUP.md`, `USER_MANUAL.md`, `DEVELOPER_CHEATSHEET.md`, `OBSERVABILITY_GUIDE.md`, `REFERENCE.md`, `TESTING_QUICK_START.md`
- `AGENTS.md` with thread handoff and worktree procedures
- This CHANGELOG

### Changed

- Remapped juniper-cascor host port from 8200 to 8201 (`CASCOR_HOST_PORT` env var) to avoid conflicts
- Updated canopy environment variables to `JUNIPER_CANOPY_*` prefix
- Updated cascor environment variable prefixes: `CASCOR_HOST` -> `JUNIPER_CASCOR_HOST`, `CASCOR_PORT` -> `JUNIPER_CASCOR_PORT`, `CASCOR_LOG_LEVEL` -> `JUNIPER_CASCOR_LOG_LEVEL`
- Updated JuniperCanopy references to juniper-canopy (naming convention alignment)
- Updated health scripts for enhanced ReadinessResponse format
- Pinned all third-party Docker images to specific versions (Prometheus v3.10.0, Grafana 12.4.0, Redis 7.4-alpine)
- SHA-pinned all GitHub Actions (checkout@v6.0.2, setup-python@v6.2.0, cache@v5.0.4)

### Fixed

- Enforced network isolation on backend and data Docker networks (marked as `internal: true`)
- Defined `SECRETS_DIR` and `SECRETS_FILES` Makefile variables used by `prepare-secrets` target
- Removed non-existent `COPY conftest.py .` from `Dockerfile.test` (conftest.py is inside `tests/`)
- Corrected AGENTS.md profile table: removed Cassandra (not in compose), fixed Redis profile assignment
- Corrected AGENTS.md port binding documentation: Redis has no host port binding
- Corrected AGENTS.md Makefile target references: `make obs`/`make obs-demo` -> `make monitor`
- Removed predictable Grafana admin password fallback (now requires Docker secret)
- Prevented compose startup failures when secrets directory is missing
- Closed secret-leak bypass and shell injection vulnerabilities
- Strengthened SOPS validation for encrypted environment files
- Added missing redis service and secret definitions
- Resolved pre-commit failures (check-yaml, shellcheck, yamllint)
- Fixed per-service skip-gating in integration tests
- Aligned compose security tests with actual docker-compose configuration

### Security

- Docker network isolation: `frontend` (bridge), `backend` (internal), `data` (internal), `monitoring` (bridge)
- Restricted port bindings to `127.0.0.1` for internal services (juniper-data, Prometheus, AlertManager, Grafana)
- Container hardening: `no-new-privileges:true` and `cap_drop: ALL` for all Juniper application containers
- Redis accessible only within Docker network (no host port binding)
- Grafana admin password via Docker secret only (no environment variable fallback)
- Rate limiting enabled by default for juniper-cascor and juniper-canopy
- CORS origins defaults set to empty (restrictive) for all services
- API key headers added to Prometheus scrape configuration
- SOPS pre-commit hook blocks unencrypted `.env` files from commit
