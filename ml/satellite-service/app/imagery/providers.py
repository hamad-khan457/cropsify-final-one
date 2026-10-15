"""Which imagery provider this service uses, decided once from the environment.

SATELLITE_PROVIDER = gee | earth-search | off pins it. Unset, Earth Engine is used
when its project and key are both set and Earth Search otherwise, so monitoring
runs on real data without anyone registering a Google Cloud project.
"""
from __future__ import annotations

from dataclasses import dataclass

from app import config
from app.imagery import gee
from app.imagery.earthsearch import EarthSearchProvider


@dataclass(frozen=True)
class Choice:
    name: str              # gee | earth-search | off
    configured: bool
    reason: str | None     # why it cannot run, when it cannot


def choose() -> Choice:
    pinned = config.SATELLITE_PROVIDER
    if pinned == "off":
        return Choice("off", False, "SATELLITE_PROVIDER=off")
    if pinned == "gee" or (not pinned and gee.is_configured()):
        return Choice("gee", gee.is_configured(), None if gee.is_configured() else gee.unconfigured_reason())
    if pinned and pinned != "earth-search":
        return Choice("off", False, f"SATELLITE_PROVIDER={pinned} is not gee, earth-search or off")
    return Choice("earth-search", True, None)


def provider_for(choice: Choice):
    """The provider object for a usable choice."""
    return gee.GeeProvider() if choice.name == "gee" else EarthSearchProvider()
