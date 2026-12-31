#!/usr/bin/env bash
#####################################################################################################################################################################################################
# Project:       Juniper
# Application:   juniper-deploy
# File Name:     test_container_logs.sh
# Author:        Paul Calnon
#
# Date Created:  2026-12-30
#
# License:       MIT License
# Copyright:     Copyright (c) 2024-2026 Paul Calnon
#
# Description:
#    Container-log smoke (LR-C1 of juniper-ml's logging requirements; PR 4.1 of its logging plan).
#    Starts the five Juniper services with a READ-ONLY root filesystem and asserts, for each:
#
#      * it becomes healthy, so nothing at startup needs to write to the image layer;
#      * `docker compose logs` returns its records, each with an ISO 8601 UTC timestamp;
#      * no record reports a failed write;
#      * its container uses the rotated `local` log driver.
#
#    A service that opened a log file in its image layer fails here and passes everywhere else.
#
#    ISOLATION. Its own compose project, so its closing `down -v` removes only its own containers
#    and volumes. Every container is renamed, no host port is published, no subnet is pinned, both
#    snapshot roots and every key are scratch, and the operator's .env and secrets/ are not read.
#    Nothing is built: an image that is neither local nor pullable stops the run.
#
# Usage:
#    bash scripts/test_container_logs.sh [--timeout SECONDS] [--keep]
#
#      --timeout SECONDS   health wait for the bring-up (default 300)
#      --keep              leave the project and its scratch directory up for inspection
#
# Exit status:
#    0  every check passed
#    1  a check failed, or the stack did not come up
#    2  usage error, or an unmet precondition
#####################################################################################################################################################################################################

set -euo pipefail

REPO_ROOT="$(dirname "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)")"
# A constant, deliberately not configurable: the teardown runs `down -v` against it.
readonly PROJECT="juniper-container-logs-smoke"
readonly -a SERVICES=(juniper-data juniper-cascor juniper-cascor-worker juniper-recurrence juniper-canopy)

TIMEOUT=300
KEEP=0
while [[ $# -gt 0 ]]; do
    case "$1" in
        --timeout) TIMEOUT="${2:?--timeout requires SECONDS}"; shift 2 ;;
        --keep) KEEP=1; shift ;;
        -h|--help)
            awk 'NR > 2 && /^#####/ { exit } /^# Description:/ { on = 1 } on { sub(/^# ?/, ""); print }' "${BASH_SOURCE[0]}"
            exit 0 ;;
        *) echo "test_container_logs: unknown argument: $1 (see --help)" >&2; exit 2 ;;
    esac
done
if ! [[ "$TIMEOUT" =~ ^[0-9]+$ ]]; then
    echo "test_container_logs: --timeout must be a whole number of seconds, got: ${TIMEOUT}" >&2
    exit 2
fi
if ! docker compose version >/dev/null 2>&1 || ! docker info >/dev/null 2>&1; then
    echo "test_container_logs: the Docker daemon or the compose plugin is not usable" >&2
    exit 2
fi
if [[ -n "$(docker ps -a -q --filter "label=com.docker.compose.project=${PROJECT}")" ]]; then
    echo "test_container_logs: compose project ${PROJECT} already has containers (an earlier --keep run?). Nothing was touched." >&2
    exit 2
fi

EXIT_CODE=0
pass() { printf '  PASS %s\n' "$1"; }
fail() { printf '  FAIL %s\n' "$1"; EXIT_CODE=1; }

TMP_ROOT="${TMPDIR:-${REPO_ROOT}/tmp}"
mkdir -p "$TMP_ROOT"
WORK_DIR="$(mktemp -d "${TMP_ROOT}/container-logs-smoke.XXXXXX")"

compose() {
    docker compose -p "$PROJECT" --project-directory "$REPO_ROOT" --env-file "${WORK_DIR}/smoke.env" \
        -f "${REPO_ROOT}/docker-compose.yml" -f "${WORK_DIR}/override.yml" --profile full "$@"
}

# shellcheck disable=SC2317,SC2329  # reached only through `trap finish EXIT`
finish() {
    if [[ "$KEEP" -eq 1 ]]; then
        echo "--keep: project ${PROJECT} and ${WORK_DIR} are left in place."
        return
    fi
    compose down -v --remove-orphans >/dev/null 2>&1 || echo "teardown reported an error; inspect with: docker compose -p ${PROJECT} ps -a"
    rm -rf "$WORK_DIR"
}
trap finish EXIT
trap 'exit 130' INT TERM

# ── Scratch keys, snapshot roots and override ──────────────────────────────────
# The services run as uid 1000. WORK_DIR stays 0700, so 0777 inside it exposes nothing.
for dir in cascor-snapshots recurrence-snapshots; do
    mkdir "${WORK_DIR}/${dir}"
    chmod 0777 "${WORK_DIR}/${dir}"
done
# cascor's accept-list, canopy's key for it and the worker's token are one value, as shipped.
for key in data cascor recurrence canopy redis session; do
    python3 -c 'import secrets; print(secrets.token_urlsafe(32))' > "${WORK_DIR}/${key}.key"
    chmod 0644 "${WORK_DIR}/${key}.key"
done
cat > "${WORK_DIR}/smoke.env" <<EOF
JUNIPER_DATA_API_KEYS_FILE=${WORK_DIR}/data.key
JUNIPER_CASCOR_API_KEYS_FILE=${WORK_DIR}/cascor.key
JUNIPER_CASCOR_API_KEY_FILE=${WORK_DIR}/cascor.key
CASCOR_AUTH_TOKEN_FILE=${WORK_DIR}/cascor.key
JUNIPER_RECURRENCE_API_KEYS_SOURCE=${WORK_DIR}/recurrence.key
CANOPY_API_KEY_FILE=${WORK_DIR}/canopy.key
REDIS_PASSWORD_FILE=${WORK_DIR}/redis.key
CANOPY_SESSION_KEY_FILE=${WORK_DIR}/session.key
JUNIPER_CASCOR_SNAPSHOTS_HOST_DIR=${WORK_DIR}/cascor-snapshots
JUNIPER_RECURRENCE_SNAPSHOTS_HOST_DIR=${WORK_DIR}/recurrence-snapshots
WORKER_REPLICAS=1
EOF
{
    echo "services:"
    for svc in "${SERVICES[@]}" redis; do
        echo "  ${svc}:"
        echo "    container_name: ${PROJECT}-${svc}"
        echo "    ports: !reset []"
        if [[ "$svc" != "redis" ]]; then
            # /tmp is the one writable path the Helm chart grants too.
            printf '    read_only: true\n    tmpfs: ["/tmp"]\n'
        fi
    done
    echo "networks:"
    for net in backend data frontend monitoring data-egress; do
        printf '  %s:\n    ipam: !reset {}\n' "$net"
    done
} > "${WORK_DIR}/override.yml"

# ── Bring-up ───────────────────────────────────────────────────────────────────
echo "Bring up ${SERVICES[*]} read-only as ${PROJECT}"
if ! compose pull --quiet --policy missing "${SERVICES[@]}" redis >/dev/null 2>&1; then
    echo "test_container_logs: an image is neither local nor pullable; this smoke builds nothing" >&2
    exit 2
fi
if ! up_log="$(compose up -d --no-build --wait --wait-timeout "$TIMEOUT" "${SERVICES[@]}" 2>&1)"; then
    fail "the stack did not come up healthy within ${TIMEOUT}s:"
    printf '%s\n' "$up_log" | tail -n 20
    compose ps -a || true
    compose logs --no-color --tail 40 "${SERVICES[@]}" || true
    exit 1
fi

# ── Checks ─────────────────────────────────────────────────────────────────────
for svc in "${SERVICES[@]}"; do
    cid="$(compose ps -q "$svc")"
    posture="$(docker inspect --format '{{.HostConfig.ReadonlyRootfs}} {{.State.Health.Status}} {{.HostConfig.LogConfig.Type}} {{index .HostConfig.LogConfig.Config "max-size"}} {{index .HostConfig.LogConfig.Config "max-file"}}' "$cid")"
    if [[ "$posture" =~ ^true\ healthy\ local\ [0-9]+m\ [0-9]+$ ]]; then
        pass "${svc}: healthy on a read-only root, rotated local driver (${posture})"
    else
        fail "${svc}: expected 'true healthy local <size> <files>', got '${posture}'"
    fi
    logs="$(compose logs --no-color --no-log-prefix "$svc" 2>&1)"
    records="$(grep -cE '[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}\.[0-9]{3}Z' <<< "$logs" || true)"
    if [[ "$records" -gt 0 ]]; then
        pass "${svc}: docker compose logs returns ${records} records"
    else
        fail "${svc}: docker compose logs returns no record with an ISO 8601 UTC timestamp:"
        head -n 10 <<< "$logs"
    fi
    if grep -iE 'read-only file system|errno 30|permission denied' <<< "$logs"; then
        fail "${svc}: a write failed (above)"
    else
        pass "${svc}: no failed write"
    fi
done

exit "$EXIT_CODE"
