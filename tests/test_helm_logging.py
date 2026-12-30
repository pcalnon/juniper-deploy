"""The Helm chart's logging contract (LR-04, LR-90 and LR-C2 of juniper-ml's logging requirements).

Every Deployment runs in 12-factor mode unless it mounts a logs volume, no logs volume is shared by
replicas, production logs JSON, and audit records are kept 30 days in development and 90 in production.
Skips without the ``helm`` binary, as the other chart tests do.
"""

import shutil
import subprocess
from pathlib import Path

import pytest
import yaml
from constants import HELM_AUTH_SET_VALUES

CHART_DIR = Path(__file__).resolve().parent.parent / "k8s" / "helm" / "juniper"
APPS = {
    "juniper-data": "JUNIPER_DATA",
    "juniper-cascor": "JUNIPER_CASCOR",
    "juniper-canopy": "JUNIPER_CANOPY",
    "juniper-cascor-worker": "JUNIPER_CASCOR_WORKER",
}
RETENTION = "JUNIPER_CANOPY_AUDIT_LOG_RETENTION_DAYS"

pytestmark = pytest.mark.skipif(shutil.which("helm") is None, reason="helm binary not available; skipping chart-render test")


def _helm(*set_values: str, values: str | None = None) -> subprocess.CompletedProcess:
    cmd = ["helm", "template", "juniper-test", str(CHART_DIR)]
    if values:
        cmd += ["-f", str(CHART_DIR / values)]
    for kv in (*HELM_AUTH_SET_VALUES, *set_values):
        cmd += ["--set", kv]
    return subprocess.run(cmd, capture_output=True, text=True, check=False)


def _render(*set_values: str, values: str | None = None) -> list[dict]:
    result = _helm(*set_values, values=values)
    assert result.returncode == 0, f"helm template failed:\n{result.stderr}"
    return [doc for doc in yaml.safe_load_all(result.stdout) if doc]


def _containers(docs: list[dict]) -> dict[str, dict]:
    found = {}
    for doc in docs:
        if doc["kind"] == "Deployment":
            for container in doc["spec"]["template"]["spec"]["containers"]:
                if container["name"] in APPS:
                    found[container["name"]] = container
    return found


def _env(container: dict) -> dict[str, str]:
    names = [entry["name"] for entry in container["env"]]
    assert len(names) == len(set(names)), f"duplicate env names: {names}"
    return {entry["name"]: entry.get("value") for entry in container["env"]}


def _log_claims(docs: list[dict]) -> list[str]:
    return [doc["metadata"]["name"] for doc in docs if doc["kind"] == "PersistentVolumeClaim" and doc["metadata"]["name"].endswith("-logs")]


@pytest.mark.parametrize("values", [None, "values-production.yaml"])
def test_every_deployment_defaults_to_12factor_without_a_logs_volume(values):
    docs = _render(values=values)
    containers = _containers(docs)
    assert containers.keys() == APPS.keys()
    for name, container in containers.items():
        assert _env(container)[f"{APPS[name]}_LOG_MODE"] == "12factor", name
        assert container["securityContext"]["readOnlyRootFilesystem"] is True, name
        assert "logs" not in [mount["name"] for mount in container["volumeMounts"]], name
    assert _log_claims(docs) == []


def test_a_logs_volume_puts_cascor_and_only_cascor_in_custom_mode():
    docs = _render("cascor.persistence.logs.enabled=true")
    containers = _containers(docs)
    modes = {name: _env(container)[f"{APPS[name]}_LOG_MODE"] for name, container in containers.items()}
    assert modes == {name: "custom" if name == "juniper-cascor" else "12factor" for name in APPS}
    assert {"name": "logs", "mountPath": "/app/logs"} in containers["juniper-cascor"]["volumeMounts"]
    assert len(_log_claims(docs)) == 1


def test_a_mode_set_in_env_wins_over_the_volume():
    docs = _render("cascor.persistence.logs.enabled=true", "cascor.env.JUNIPER_CASCOR_LOG_MODE=12factor")
    assert _env(_containers(docs)["juniper-cascor"])["JUNIPER_CASCOR_LOG_MODE"] == "12factor"


@pytest.mark.parametrize(
    "service, variable",
    [("data", "JUNIPER_DATA_LOG_MODE"), ("cascor", "JUNIPER_CASCOR_LOG_MODE"), ("canopy", "JUNIPER_CANOPY_LOG_MODE"), ("worker", "JUNIPER_CASCOR_WORKER_LOG_MODE")],
)
def test_custom_mode_without_a_volume_fails_the_render(service, variable):
    result = _helm(f"{service}.env.{variable}=custom")
    assert result.returncode != 0
    assert f"{variable}=custom writes a log file" in result.stderr


@pytest.mark.parametrize("access_mode", ["ReadWriteOnce", "ReadWriteMany"])
def test_replicas_cannot_share_a_logs_volume(access_mode):
    result = _helm("cascor.persistence.logs.enabled=true", "cascor.replicaCount=2", f"cascor.persistence.logs.accessMode={access_mode}")
    assert result.returncode != 0
    assert "cascor.replicaCount=1" in result.stderr


@pytest.mark.parametrize("values, log_format, days", [(None, "text", "30"), ("values-production.yaml", "json", "90")])
def test_format_and_audit_retention_per_environment(values, log_format, days):
    containers = _containers(_render(values=values))
    assert {name: _env(container)[f"{APPS[name]}_LOG_FORMAT"] for name, container in containers.items()} == dict.fromkeys(APPS, log_format)
    assert _env(containers["juniper-canopy"])[RETENTION] == days
