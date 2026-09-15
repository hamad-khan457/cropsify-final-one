"""Crop rotation: what grew on the parcel before changes what should grow next.

Rules live in the rotation_rules table (previous crop -> next crop, verdict,
reason), load with the knowledge base and are edited through the admin API:

  blocked      the crop is removed when the rule matches LAST season's crop;
               against an older season it counts as discouraged
  discouraged  -0.15 on the suitability score, with the reason attached
  beneficial   +0.05, e.g. a legume before a cereal

A rule against an older season weighs half. `previous_crops` is most recent
first, and each entry is matched to crops by id or by name: "Gram" finds
chickpea, "Rice" finds both rice crops.
"""
from __future__ import annotations

import re

from app.data_loader import Store

DISCOURAGED_PENALTY = 0.15
BENEFICIAL_BONUS = 0.05
OLDER_SEASON_WEIGHT = 0.5
VERDICT_STRENGTH = {"beneficial": 1, "discouraged": 2, "blocked": 3}

# Parenthetical descriptors that name a product form, not a crop.
GENERIC_WORDS = {"fine", "coarse", "grain", "dry", "fodder", "irri type"}


def _key(text: str) -> str:
    return re.sub(r"\s+", " ", text.strip().casefold())


def crop_aliases(crop: dict) -> set[str]:
    """Every name a farmer might use for a crop: 'Chickpea / Gram' -> chickpea, gram."""
    names = {crop["id"], crop["id"].replace("_", " "), crop["name_en"]}
    if crop.get("name_ur"):
        names.add(crop["name_ur"])
    head, _, parenthetical = crop["name_en"].partition("(")
    names.add(head)
    names.update(head.split("/"))
    names.update(part for part in re.split(r"[,/]", parenthetical.rstrip(")"))
                 if _key(part) not in GENERIC_WORDS)
    return {_key(name) for name in names if name.strip()}


def resolve_previous(store: Store, names: list[str]) -> tuple[list[tuple[str, list[str]]], list[str]]:
    """([(name as given, matching crop ids)], names that match no crop)."""
    index: dict[str, set[str]] = {}
    for crop in store.crops.values():
        for alias in crop_aliases(crop):
            index.setdefault(alias, set()).add(crop["id"])
    resolved, unknown = [], []
    for name in names:
        ids = index.get(_key(name))
        if ids:
            resolved.append((name, sorted(ids)))
        else:
            unknown.append(name)
    return resolved, unknown


def assess(store: Store, previous: list[tuple[str, list[str]]], crop_id: str) -> dict:
    """What the parcel's history does to one candidate crop.

    {"blocked": reason or None, "delta": score change, "penalties": [...], "reasons": [...]}
    """
    out: dict = {"blocked": None, "delta": 0.0, "penalties": [], "reasons": []}
    for recency, (name, ids) in enumerate(previous):
        rules = [rule for prev in ids if (rule := store.rotation_rule(prev, crop_id))]
        if not rules:
            continue
        rule = max(rules, key=lambda r: VERDICT_STRENGTH[r["verdict"]])
        when = "last season" if recency == 0 else f"{recency + 1} seasons ago"
        note = f"rotation: {name} was grown {when} - {rule['reason']}"
        weight = 1.0 if recency == 0 else OLDER_SEASON_WEIGHT
        if rule["verdict"] == "blocked" and recency == 0:
            out["blocked"] = note
            return out
        if rule["verdict"] == "beneficial":
            out["delta"] += BENEFICIAL_BONUS * weight
            out["reasons"].append(note)
        else:
            out["delta"] -= DISCOURAGED_PENALTY * weight
            out["penalties"].append(note)
    return out
