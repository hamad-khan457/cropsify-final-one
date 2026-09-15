"""Zone data invariants - checked on the JSON seed files and on the loaded knowledge base."""
from __future__ import annotations

import json
from collections import defaultdict
from pathlib import Path

import pytest

from app.data_loader import get_store

DATA = Path(__file__).resolve().parents[1] / "data"

# Districts that sit in more than one Punjab sub-zone today. FAO's CA6938EN draws the
# zones on a raster and publishes no district table, so these lists are indicative;
# the recommender scores the nearest of the listed sub-zones and names the others.
# SHRINK-ONLY: remove an entry when its district is settled, never add one.
KNOWN_PUNJAB_OVERLAPS = {
    "Bahawalpur": {"PB-I", "PB-II"},
    "Bahawalnagar": {"PB-I", "PB-II", "PB-VII"},
    "Rahim Yar Khan": {"PB-I", "PB-II", "PB-III"},
    "Khanewal": {"PB-III", "PB-VII"},
    "Muzaffargarh": {"PB-III", "PB-V"},
    "Layyah": {"PB-V", "PB-IX"},
    "Bhakkar": {"PB-V", "PB-IX"},
    "Sahiwal": {"PB-VI", "PB-VII", "PB-VIII"},
    "Faisalabad": {"PB-VI", "PB-VIII"},
    "Khushab": {"PB-IX", "PB-XI"},
    "Mianwali": {"PB-IX", "PB-XI"},
    "Hafizabad": {"PB-X", "PB-XII"},
}


def _from_json():
    punjab = json.loads((DATA / "zones_punjab.json").read_text(encoding="utf-8"))["zones"]
    national = json.loads((DATA / "zones_national.json").read_text(encoding="utf-8"))["zones"]
    return punjab, {z["id"]: z for z in national}


def _from_store():
    store = get_store()
    return list(store.punjab_zones.values()), store.national_zones


@pytest.fixture(params=["json", "store"])
def zones(request):
    return _from_json() if request.param == "json" else _from_store()


def test_every_punjab_subzone_shares_a_district_with_its_parent(zones):
    punjab, national = zones
    for zone in punjab:
        parent = national[zone["parent_national_zone"]]
        assert set(zone["districts"]) & set(parent["districts"]), (
            f"{zone['id']} lists {zone['districts']} but its parent {parent['id']} "
            f"lists {parent['districts']}")


def test_no_district_joins_a_second_punjab_subzone(zones):
    punjab, _ = zones
    memberships = defaultdict(set)
    for zone in punjab:
        for name in zone["districts"]:
            memberships[name].add(zone["id"])
    for name, zone_ids in memberships.items():
        if len(zone_ids) > 1:
            assert zone_ids <= KNOWN_PUNJAB_OVERLAPS.get(name, set()), (
                f"{name} is in {sorted(zone_ids)} - a district may belong to one Punjab sub-zone")


def test_pb_xiv_is_the_murree_tract_under_barani_lands(zones):
    punjab, _ = zones
    xiv = next(z for z in punjab if z["id"] == "PB-XIV")
    assert xiv["parent_national_zone"] == "AEZ-V"
    assert sorted(xiv["districts"]) == ["Islamabad", "Murree"]


def test_potohar_districts_resolve_to_one_zone_per_layer():
    store = get_store()
    for name, punjab_zone in (("Islamabad", "PB-XIV"), ("Rawalpindi", "PB-XIII"), ("Attock", "PB-XIII")):
        district = store.district(name)
        assert district["punjab_zones"] == [punjab_zone], name
        assert district["national_zones"] == ["AEZ-V"], name
