"""The bundled crop list must stay the agro service's.

The knowledge base tags passages with crop ids and validates a search's crops filter
against data/crops.json - a copy of the agro service's file, so this service needs no
call to it and no access to its database. A crop added there and not here would be
rejected by the search; this test fails first. In a checkout without the sibling
service (the assistant's own image) it is skipped.
"""
from __future__ import annotations

import json

import pytest

from app.crops import crop_ids
from tests.harness import ROOT

# ml/assistant-service -> the repository root; in the image (/srv) there is none.
REPO = ROOT.parents[1] if len(ROOT.parents) > 1 else ROOT
AGRO_CROPS = REPO / "cropsify-agro-service" / "data" / "crops.json"


def _ids(path):
    data = json.loads(path.read_text(encoding="utf-8"))
    rows = data["crops"] if isinstance(data, dict) else data
    return frozenset(r["id"] for r in rows)


def test_the_bundled_crop_list_is_not_empty():
    assert "wheat" in crop_ids() and len(crop_ids()) >= 10


@pytest.mark.skipif(not AGRO_CROPS.exists(), reason="the agro service is not beside this one")
def test_the_bundled_crop_list_matches_the_agro_service():
    assert crop_ids() == _ids(AGRO_CROPS)
