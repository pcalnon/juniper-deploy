#!/usr/bin/env python
#####################################################################################################################################################################################################
# Project:       Juniper
# Application:   juniper-deploy
# File Name:     test_compose_logging.py
# Author:        Paul Calnon
#
# Date Created:  2026-12-30
#
# License:       MIT License
# Copyright:     Copyright (c) 2024-2026 Paul Calnon
#
# Description:
#    docker-compose.yml's logging contract (LR-04, LR-34 and LR-C1 of juniper-ml's
#    notes/JUNIPER_2026-12-24_JUNIPER-ECOSYSTEM_LOGGING-REQUIREMENTS.md): every service rotates its
#    container log, every Juniper service names its mode, a mode that writes files is offered only
#    where a volume holds them, and no two services share a log volume.
#    scripts/test_container_logs.sh checks the running containers.
#
#####################################################################################################################################################################################################

import re
from pathlib import Path

import pytest
import yaml

COMPOSE = yaml.safe_load((Path(__file__).resolve().parents[1] / "docker-compose.yml").read_text(encoding="utf-8"))
SERVICES = COMPOSE["services"]
APP_BY_IMAGE = {
    "juniper-data": "DATA",
    "juniper-cascor": "CASCOR",
    "juniper-cascor-worker": "CASCOR_WORKER",
    "juniper-recurrence": "RECURRENCE",
    "juniper-canopy": "CANOPY",
}


def _app(name: str) -> "str | None":
    """The JUNIPER_<APP>_ segment for a service, or None. demo-seed runs a script of its own, not juniper-data."""
    image = SERVICES[name]["image"].rsplit("/", 1)[-1].split(":", 1)[0]
    return None if name == "demo-seed" else APP_BY_IMAGE.get(image)


APP_SERVICES = sorted(name for name in SERVICES if _app(name))


def _log_volumes(name: str) -> "list[str]":
    return [v.split(":")[0] for v in SERVICES[name].get("volumes", []) if v.endswith(":/app/logs")]


def test_the_app_services_are_the_ones_expected():
    assert APP_SERVICES == [
        "juniper-canopy",
        "juniper-canopy-demo",
        "juniper-canopy-dev",
        "juniper-cascor",
        "juniper-cascor-demo",
        "juniper-cascor-worker",
        "juniper-data",
        "juniper-recurrence",
    ]


@pytest.mark.parametrize("name", sorted(SERVICES))
def test_every_service_rotates_its_container_log(name):
    logging = SERVICES[name].get("logging") or {}
    assert logging.get("driver") in {"local", "json-file"}, f"{name} uses the daemon's default driver, which may never rotate"
    assert {"max-size", "max-file"} <= set(logging.get("options") or {}), f"{name} sets no rotation limit"


@pytest.mark.parametrize("name", APP_SERVICES)
def test_every_app_service_defaults_to_12_factor(name):
    mode = SERVICES[name]["environment"].get(f"JUNIPER_{_app(name)}_LOG_MODE")
    assert mode in {"12factor", f"${{JUNIPER_{_app(name)}_LOG_MODE:-12factor}}"}, f"{name}: {mode!r}"


@pytest.mark.parametrize("name", APP_SERVICES)
def test_only_a_service_with_a_log_volume_offers_custom_mode(name):
    """`custom` opens a file. Without a volume that is the image layer, lost with the container."""
    offers_a_choice = SERVICES[name]["environment"][f"JUNIPER_{_app(name)}_LOG_MODE"].startswith("${")
    assert offers_a_choice == bool(_log_volumes(name))


def test_no_two_services_share_a_log_volume():
    mounted = [volume for name in SERVICES for volume in _log_volumes(name)]
    assert mounted and len(mounted) == len(set(mounted)), mounted
    assert set(mounted) <= set(COMPOSE["volumes"])


@pytest.mark.parametrize("name", APP_SERVICES)
def test_the_prefixed_host_variable_wins(name):
    """An operator who sets JUNIPER_<APP>_LOG_LEVEL in .env gets it; a legacy name is only a fallback."""
    for variable, value in SERVICES[name]["environment"].items():
        if "_LOG_" in variable and value.startswith("${"):
            assert re.match(rf"\$\{{{variable}:-", value), f"{name}: {variable} is read from {value}"
