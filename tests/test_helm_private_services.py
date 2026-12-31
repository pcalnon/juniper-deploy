#!/usr/bin/env python
#####################################################################################################################################################################################################
# Project:       Juniper
# Application:   juniper-deploy
# File Name:     test_helm_private_services.py
# Author:        Paul Calnon
#
# Date Created:  2026-12-31
#
# License:       MIT License
# Copyright:     Copyright (c) 2024-2026 Paul Calnon
#
# Description:
#    juniper-cascor and juniper-canopy refuse to bind 0.0.0.0 until something attests that only
#    loopback reaches them (audit finding SEC-F22). The chart makes that attestation itself, so
#    these tests pin that it is made when, and only when, the rendered objects make it true: a
#    ClusterIP Service, no Ingress route, and a NetworkPolicy that admits named callers alone.
#
#    They read the render, not a cluster. scripts/test_k8s.sh checks the enforcement on kind.
#
#    Skips when the `helm` binary is not available.
#
#####################################################################################################################################################################################################

import shutil
import subprocess
from pathlib import Path

import pytest
import yaml
from constants import HELM_AUTH_SET_VALUES

CHART_DIR = Path(__file__).resolve().parent.parent / "k8s" / "helm" / "juniper"
FLAGS = {"cascor": "JUNIPER_CASCOR_LOOPBACK_PUBLISH_ATTESTED", "canopy": "JUNIPER_CANOPY_LOOPBACK_PUBLISH_ATTESTED"}
OPEN = "any pod"
PROMETHEUS = {"app.kubernetes.io/name": "prometheus"}

pytestmark = pytest.mark.skipif(shutil.which("helm") is None, reason="helm binary not available; skipping chart-render test")


def _render(*set_values: str, overlay: str | None = None) -> list[dict]:
    cmd = ["helm", "template", "juniper-test", str(CHART_DIR)]
    if overlay:
        cmd += ["-f", str(CHART_DIR / overlay)]
    for kv in (*HELM_AUTH_SET_VALUES, *set_values):
        cmd += ["--set", kv]
    result = subprocess.run(cmd, capture_output=True, text=True, check=False)
    assert result.returncode == 0, f"helm template failed:\nstderr={result.stderr}"
    # The policies `helm test` adds, and removes again, are not part of the running release.
    return [doc for doc in yaml.safe_load_all(result.stdout) if doc and "helm.sh/hook" not in (doc["metadata"].get("annotations") or {})]


def _pod_spec(docs: list[dict], component: str) -> dict:
    return next(d for d in docs if d["kind"] == "Deployment" and d["metadata"]["name"].endswith(f"-{component}"))["spec"]["template"]["spec"]


def _attested(docs: list[dict], component: str) -> list[str]:
    """Every value the container gets for its flag: a list, because two entries of one name are a fault."""
    return [e["value"] for e in _pod_spec(docs, component)["containers"][0]["env"] if e["name"] == FLAGS[component]]


def _callers(docs: list[dict], component: str) -> list:
    """The label sets the component's own NetworkPolicy admits; OPEN for a rule that names no caller."""
    policy = next(d for d in docs if d["kind"] == "NetworkPolicy" and d["metadata"]["name"].endswith(f"-{component}"))
    assert "Ingress" in policy["spec"]["policyTypes"]
    return [peer["podSelector"]["matchLabels"] for rule in policy["spec"]["ingress"] for peer in rule.get("from") or [{"podSelector": {"matchLabels": OPEN}}]]


@pytest.mark.parametrize("overlay", [None, "values-production.yaml", "values-demo.yaml"])
def test_every_shipped_values_file_is_private_and_attested(overlay):
    docs = _render(overlay=overlay)
    assert not [d for d in docs if d["kind"] == "Ingress"]
    assert _callers(docs, "canopy") == ([PROMETHEUS] if overlay == "values-production.yaml" else [])
    assert OPEN not in _callers(docs, "cascor")
    for component in FLAGS:
        service = next(d for d in docs if d["kind"] == "Service" and d["metadata"]["name"].endswith(f"-{component}"))
        assert service["spec"]["type"] == "ClusterIP"
        assert _attested(docs, component) == ["true"]


@pytest.mark.parametrize("component", sorted(FLAGS))
@pytest.mark.parametrize("setting", ["networkPolicies.enabled=false", "{}.ingress.enabled=true", "{}.service.type=NodePort", "{}.service.type=LoadBalancer"])
def test_no_attestation_when_the_service_is_reachable(component, setting):
    docs = _render(setting.format(component))
    assert _attested(docs, component) == []
    # The other service is attested on its own settings.
    other = next(name for name in FLAGS if name != component)
    assert _attested(docs, other) == ([] if setting.startswith("networkPolicies") else ["true"])


def test_a_published_canopy_admits_its_ingress_controller():
    assert _callers(_render("canopy.ingress.enabled=true"), "canopy") == [OPEN]


def test_cascor_with_no_client_admits_nobody():
    """An empty `from` admits every pod, and the attestation would be false."""
    docs = _render("canopy.enabled=false", "worker.enabled=false")
    assert _callers(docs, "cascor") == []
    assert _attested(docs, "cascor") == ["true"]


@pytest.mark.parametrize("component", sorted(FLAGS))
def test_an_operator_attestation_wins_and_is_not_duplicated(component):
    assert _attested(_render(f"{component}.env.{FLAGS[component]}=false"), component) == ["false"]


def test_cascor_ingress_renders_without_canopy_ingress():
    """cascor's rules sat inside canopy's ingress block, which is now off by default."""
    docs = _render("cascor.ingress.enabled=true", "cascor.ingress.className=mine")
    ingress = next(d for d in docs if d["kind"] == "Ingress")
    assert [rule["host"] for rule in ingress["spec"]["rules"]] == ["cascor.juniper.local"]
    assert ingress["spec"]["ingressClassName"] == "mine"


def test_canopy_mounts_every_secret_file_its_env_names():
    """canopy was told of juniper-data's key file, which its volume did not carry."""
    spec = _pod_spec(_render(), "canopy")
    named = {e["value"].rsplit("/", 1)[1] for e in spec["containers"][0]["env"] if e["value"].startswith("/etc/juniper/secrets/")}
    mounted = {item["path"] for v in spec["volumes"] if v["name"] == "secrets" for item in v["secret"]["items"]}
    assert "juniper_data_api_key" in named
    assert named <= mounted
