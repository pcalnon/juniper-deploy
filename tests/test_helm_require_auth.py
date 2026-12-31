#!/usr/bin/env python
#####################################################################################################################################################################################################
# Project:       Juniper
# Application:   juniper-deploy
# File Name:     test_helm_require_auth.py
# Author:        Paul Calnon
#
# Date Created:  2026-12-30
#
# License:       MIT License
# Copyright:     Copyright (c) 2024-2026 Paul Calnon
#
# Description:
#    Render tests for the Helm chart's authentication posture (values: auth.requireAuth).
#
#    Until this value existed the chart set no JUNIPER_<SVC>_REQUIRE_AUTH flag and defaulted every
#    key in secrets.data to "", so `helm install` with the chart's defaults ran juniper-data,
#    juniper-cascor and juniper-canopy with every route unauthenticated (audit finding SEC-F23).
#    docker-compose.yml has defaulted the same three flags to true since the fail-open fix; these
#    tests pin the chart's half:
#
#      - auth.requireAuth defaults true, and each service gets JUNIPER_<SVC>_REQUIRE_AUTH from it;
#      - with secrets.create=true the render fails, naming the key, while a key the enabled
#        services need is empty;
#      - auth.requireAuth=false is the one way to an open install, and it has to be asked for.
#
#    Skips when the `helm` binary is not available.
#
#####################################################################################################################################################################################################

import shutil
import subprocess
from pathlib import Path

import pytest
import yaml
from constants import HELM_AUTH_SECRET_KEYS, HELM_AUTH_SET_VALUES

CHART_DIR = Path(__file__).resolve().parent.parent / "k8s" / "helm" / "juniper"
RELEASE_NAME = "juniper-test"
REQUIRE_AUTH_ENV = {
    "juniper-data": "JUNIPER_DATA_REQUIRE_AUTH",
    "juniper-cascor": "JUNIPER_CASCOR_REQUIRE_AUTH",
    "juniper-canopy": "JUNIPER_CANOPY_REQUIRE_AUTH",
}

pytestmark = pytest.mark.skipif(
    shutil.which("helm") is None,
    reason="helm binary not available; skipping chart-render test",
)


def _helm_template(*set_values: str, values_file: str | None = None) -> subprocess.CompletedProcess:
    cmd = ["helm", "template", RELEASE_NAME, str(CHART_DIR)]
    if values_file:
        cmd += ["-f", str(CHART_DIR / values_file)]
    for kv in set_values:
        cmd += ["--set", kv]
    return subprocess.run(cmd, capture_output=True, text=True, check=False)


def _render(*set_values: str, values_file: str | None = None) -> list[dict]:
    result = _helm_template(*set_values, values_file=values_file)
    assert result.returncode == 0, f"helm template failed:\nstderr={result.stderr}"
    return [doc for doc in yaml.safe_load_all(result.stdout) if doc]


def _service_env(docs: list[dict]) -> dict[str, list[dict]]:
    """Map each Juniper service container's name to its rendered ``env`` list."""
    found: dict[str, list[dict]] = {}
    for doc in docs:
        if doc.get("kind") != "Deployment":
            continue
        for container in doc["spec"]["template"]["spec"]["containers"]:
            if container["name"] in REQUIRE_AUTH_ENV:
                found[container["name"]] = container.get("env") or []
    return found


def _env_values(env: list[dict], name: str) -> list[str]:
    return [entry.get("value") for entry in env if entry["name"] == name]


def test_default_values_do_not_render():
    """`helm install` with the chart's defaults must not produce an install at all."""
    result = _helm_template()
    assert result.returncode != 0, "the chart rendered with its default values, so a default install would run"
    assert "auth.requireAuth is true" in result.stderr
    assert "secrets.data.juniper_data_api_keys is empty" in result.stderr


@pytest.mark.parametrize("missing", HELM_AUTH_SECRET_KEYS)
def test_each_needed_key_is_refused_when_empty(missing):
    """Every other key is set, so the failure can only be about ``missing``, and it has to say so."""
    others = [kv for kv in HELM_AUTH_SET_VALUES if not kv.startswith(f"secrets.data.{missing}=")]
    assert len(others) == len(HELM_AUTH_SET_VALUES) - 1
    result = _helm_template(*others)
    assert result.returncode != 0, f"the chart rendered with secrets.data.{missing} empty"
    assert f"secrets.data.{missing} is empty" in result.stderr


def test_a_whitespace_key_counts_as_empty():
    others = [kv for kv in HELM_AUTH_SET_VALUES if not kv.startswith("secrets.data.canopy_api_key=")]
    result = _helm_template(*others, "secrets.data.canopy_api_key=   ")
    assert result.returncode != 0
    assert "secrets.data.canopy_api_key is empty" in result.stderr


def test_services_get_require_auth_true_by_default():
    env = _service_env(_render(*HELM_AUTH_SET_VALUES))
    assert set(env) == set(REQUIRE_AUTH_ENV), f"expected all three services, got {sorted(env)}"
    for service, name in REQUIRE_AUTH_ENV.items():
        assert _env_values(env[service], name) == ["true"], f"{service}: {name} is {_env_values(env[service], name)}"


def test_require_auth_false_renders_without_keys_and_says_false():
    """The open install still exists, but only when asked for, and the flag the pod gets says so."""
    env = _service_env(_render("auth.requireAuth=false"))
    for service, name in REQUIRE_AUTH_ENV.items():
        assert _env_values(env[service], name) == ["false"], f"{service}: {name} is {_env_values(env[service], name)}"


def test_existing_secret_renders_without_keys_and_keeps_the_flag():
    """The chart cannot read an operator's own Secret, so it does not judge it; the services still fail closed."""
    docs = _render("secrets.create=false", "secrets.existingSecret=operator-secret")
    assert not [doc for doc in docs if doc.get("kind") == "Secret" and "juniper_data_api_keys" in (doc.get("data") or {})], "the chart still created its own Secret"
    env = _service_env(docs)
    for service, name in REQUIRE_AUTH_ENV.items():
        assert _env_values(env[service], name) == ["true"]


def test_worker_token_is_not_needed_without_workers():
    """values-demo.yaml disables the worker, so the demo needs every key but the worker's."""
    rest = [kv for kv in HELM_AUTH_SET_VALUES if not kv.startswith("secrets.data.cascor_auth_token=")]
    _render(*rest, values_file="values-demo.yaml")
    _render(*rest, "worker.enabled=false")


def test_an_operator_env_entry_is_not_duplicated():
    """A service's ``env`` map may already name the flag; two entries of one name is an invalid pod spec."""
    env = _service_env(_render(*HELM_AUTH_SET_VALUES, "data.env.JUNIPER_DATA_REQUIRE_AUTH=false"))
    assert _env_values(env["juniper-data"], "JUNIPER_DATA_REQUIRE_AUTH") == ["false"]
    assert _env_values(env["juniper-cascor"], "JUNIPER_CASCOR_REQUIRE_AUTH") == ["true"]


def test_canopy_gets_the_key_it_sends_to_juniper_data():
    """With juniper-data requiring a key, canopy needs one to send. The chart gave it none before."""
    env = _service_env(_render(*HELM_AUTH_SET_VALUES))
    assert _env_values(env["juniper-canopy"], "JUNIPER_CANOPY_JUNIPER_DATA_API_KEY_FILE") == ["/etc/juniper/secrets/juniper_data_api_key"]
    assert _env_values(env["juniper-cascor"], "JUNIPER_DATA_API_KEY_FILE") == ["/etc/juniper/secrets/juniper_data_api_key"]
