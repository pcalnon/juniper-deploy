#!/usr/bin/env python
#####################################################################################################################################################################################################
# Project:       Juniper
# Application:   juniper-deploy
# File Name:     test_helm_redis.py
# Author:        Paul Calnon
#
# Date Created:  2026-12-31
#
# License:       MIT License
# Copyright:     Copyright (c) 2024-2026 Paul Calnon
#
# Description:
#    Render tests for the Helm chart's Redis (juniper-ml's
#    notes/JUNIPER_2026-12-31_JUNIPER-CANOPY_REDIS-CONNECTION-DESIGN.md §4): the password stays in
#    files, the server's key stays in its own pod, and only juniper-canopy may connect.
#    scripts/test_k8s.sh checks a running one.
#
#    Skips when the `helm` binary is not available.
#
#####################################################################################################################################################################################################

import base64
import contextlib
import shutil
import ssl
import subprocess
from pathlib import Path

import pytest
import yaml
from constants import HELM_AUTH_SET_VALUES

CHART_DIR = Path(__file__).resolve().parent.parent / "k8s" / "helm" / "juniper"
PASSWORD = "redis-render-test"

pytestmark = pytest.mark.skipif(shutil.which("helm") is None, reason="helm binary not available; skipping chart-render test")


def _render(*set_values: str) -> dict[tuple[str, str], dict]:
    """Map each rendered object to its kind and its component label (the kind and name without one)."""
    cmd = ["helm", "template", "rel", str(CHART_DIR), "--namespace", "ns"]
    for kv in (*HELM_AUTH_SET_VALUES, f"secrets.data.redis_password={PASSWORD}", *set_values):
        cmd += ["--set", kv]
    result = subprocess.run(cmd, capture_output=True, text=True, check=False)
    assert result.returncode == 0, f"helm template failed:\nstderr={result.stderr}"
    docs = [doc for doc in yaml.safe_load_all(result.stdout) if doc]
    return {(doc["kind"], doc["metadata"].get("labels", {}).get("app.kubernetes.io/component", doc["metadata"]["name"])): doc for doc in docs}


def _pod(docs: dict, component: str) -> dict:
    return docs["Deployment", component]["spec"]["template"]["spec"]


def _volume_keys(pod: dict, secret: str) -> set[str] | None:
    """The keys of ``secret`` the pod mounts; None for all of them."""
    keys: set[str] = set()
    for volume in pod["volumes"]:
        source = volume.get("secret", {})
        if source.get("secretName") == secret:
            if "items" not in source:
                return None
            keys |= {item["key"] for item in source["items"]}
    return keys


def test_canopy_gets_a_tls_address_and_files_not_the_password():
    docs = _render()
    env = {entry["name"]: entry.get("value") for entry in _pod(docs, "canopy")["containers"][0]["env"]}
    service = docs["Service", "redis"]["metadata"]["name"]
    assert env["REDIS_URL"] == f"rediss://{service}:6379/0"
    mounts = {mount["mountPath"] for mount in _pod(docs, "canopy")["containers"][0]["volumeMounts"]}
    for name in ("REDIS_PASSWORD_FILE", "REDIS_CA_FILE"):
        assert str(Path(env[name]).parent) in mounts, f"{name} names a path canopy does not mount"
    assert PASSWORD not in yaml.safe_dump([doc for (kind, _), doc in docs.items() if kind != "Secret"])


def test_only_the_redis_pod_mounts_the_servers_key():
    docs = _render()
    secret = docs["Secret", "redis"]["metadata"]["name"]
    assert _volume_keys(_pod(docs, "redis"), secret) is None
    assert _volume_keys(_pod(docs, "canopy"), secret) == {"ca.crt"}
    assert not any(_volume_keys(_pod(docs, other), secret) for other in ("data", "cascor", "worker"))


def test_the_certificate_is_signed_by_the_ca_and_names_the_service(tmp_path):
    docs = _render()
    data = {name: base64.b64decode(value) for name, value in docs["Secret", "redis"]["data"].items()}
    for name, value in data.items():
        (tmp_path / name).write_bytes(value)
    server = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    server.load_cert_chain(tmp_path / "tls.crt", tmp_path / "tls.key")
    client = ssl.create_default_context(cafile=str(tmp_path / "ca.crt"))
    to_server, to_client = ssl.MemoryBIO(), ssl.MemoryBIO()
    client_side = client.wrap_bio(to_client, to_server, server_hostname=docs["Service", "redis"]["metadata"]["name"])
    server_side = server.wrap_bio(to_server, to_client, server_side=True)
    for side in (client_side, server_side, client_side, server_side):
        with contextlib.suppress(ssl.SSLWantReadError):  # it waits for the other side's next message
            side.do_handshake()
    assert client_side.getpeercert()["subjectAltName"]


def test_only_canopy_may_connect():
    policy = _render()["NetworkPolicy", "redis"]["spec"]
    (rule,) = policy["ingress"]
    (peer,) = rule["from"]
    assert peer == {"podSelector": {"matchLabels": {"app.kubernetes.io/component": "canopy", "app.kubernetes.io/instance": "rel"}}}
    assert [port["port"] for port in rule["ports"]] == [6379]


def test_an_existing_tls_secret_replaces_the_charts():
    docs = _render("redis.tls.existingSecret=mine")
    assert ("Secret", "redis") not in docs
    assert _volume_keys(_pod(docs, "redis"), "mine") is None
    assert _volume_keys(_pod(docs, "canopy"), "mine") == {"ca.crt"}


def test_canopy_mounts_the_key_that_signs_its_sessions():
    for docs, secret in ((_render(), "rel-juniper-canopy-session"), (_render("canopy.session.existingSecret=mine"), "mine")):
        canopy = _pod(docs, "canopy")
        env = {entry["name"]: entry.get("value") for entry in canopy["containers"][0]["env"]}
        key_file = Path(env["JUNIPER_CANOPY_SESSION_SECRET_KEY_FILE"])
        assert str(key_file.parent) in {mount["mountPath"] for mount in canopy["containers"][0]["volumeMounts"]}
        assert _volume_keys(canopy, secret) == {key_file.name}
        made = docs.get(("Secret", "canopy"))
        assert (made is None) == (secret == "mine")
        assert made is None or (made["metadata"]["name"] == secret and len(base64.b64decode(made["data"][key_file.name])) == 64)


def test_redis_off_leaves_nothing_behind():
    docs = _render("redis.enabled=false")
    assert not [key for key in docs if key[1] == "redis"]
    canopy = _pod(docs, "canopy")
    assert not [entry for entry in canopy["containers"][0]["env"] if entry["name"].startswith("REDIS_")]
    assert not [volume for volume in canopy["volumes"] if "redis" in volume["name"]]
