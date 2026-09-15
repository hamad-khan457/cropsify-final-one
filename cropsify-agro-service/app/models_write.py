"""Write schemas for the admin API.

The field rules mirror the CHECK and foreign-key constraints in app/tables.py, so
a bad edit comes back as a readable 422 before it reaches PostgreSQL. The
database constraints stay in place as the backstop.
"""
from __future__ import annotations

from typing import Any, Literal

from pydantic import BaseModel, ConfigDict, Field, model_validator

from app.models import Season

STAGES = ("initial", "development", "mid_season", "late_season")


class _Strict(BaseModel):
    # An unknown field is a typo or a stale client, not something to drop silently.
    model_config = ConfigDict(extra="forbid")


# --------------------------------------------------------------------------- #
# Crops
# --------------------------------------------------------------------------- #

class DayRange(_Strict):
    min: int
    typical: int
    max: int

    @model_validator(mode="after")
    def _ordered(self) -> DayRange:
        if not self.min <= self.typical <= self.max:
            raise ValueError(f"min <= typical <= max is required "
                             f"(got {self.min}, {self.typical}, {self.max})")
        return self


class StageDaysUpsert(_Strict):
    initial: DayRange
    development: DayRange
    mid_season: DayRange
    late_season: DayRange


class KcUpsert(_Strict):
    initial: float
    mid: float
    end: float


class RangeUpsert(_Strict):
    min: float
    max: float


class SoilPhUpsert(_Strict):
    min: float = Field(ge=0, le=14)
    max: float = Field(ge=0, le=14)


class TemperatureUpsert(_Strict):
    base: float | None = None
    optimum_min: float | None = None
    optimum_max: float | None = None
    absolute_min: float | None = None
    absolute_max: float | None = None


class CropUpsert(_Strict):
    id: str = Field(pattern=r"^[a-z][a-z0-9_]*$", max_length=64,
                    description="Permanent identifier, e.g. 'rice_basmati'. Never renamed.")
    name_en: str
    name_ur: str | None = None
    scientific_name: str | None = None
    category: str
    season: Season
    perennial: bool = False
    stage_days: StageDaysUpsert
    total_growing_period_days: DayRange
    kc: KcUpsert
    rooting_depth_m: RangeUpsert
    depletion_fraction_p: float
    water_requirement_mm: RangeUpsert
    yield_response_factor_ky: float | None = None
    temperature_c: TemperatureUpsert
    soil_ph: SoilPhUpsert
    soil_texture_preferred: list[str] = []
    salinity_threshold_ec_ds_m: float | None = None
    notes: str | None = None
    sources: list[str] = []
    active: bool | None = Field(
        None, description="false retires the crop: hidden from current reads, kept for history "
                          "and as_of reads. Omit to keep the current value (new crops are active).")

    @model_validator(mode="after")
    def _stages_sum_to_total(self) -> CropUpsert:
        summed = sum(getattr(self.stage_days, stage).typical for stage in STAGES)
        total = self.total_growing_period_days.typical
        if summed != total:
            raise ValueError(f"stage_days typical values sum to {summed} but "
                             f"total_growing_period_days.typical is {total}")
        return self


# --------------------------------------------------------------------------- #
# Calendar - flat, one field per column, so a form can bind to it directly
# --------------------------------------------------------------------------- #

class CalendarEntryUpsert(_Strict):
    crop_id: str
    province: str
    season: Season
    variant: str | None = None
    sowing_start_month: int = Field(ge=1, le=12)
    sowing_start_fortnight: int = Field(ge=1, le=2)
    sowing_end_month: int = Field(ge=1, le=12)
    sowing_end_fortnight: int = Field(ge=1, le=2)
    growth_start_month: int = Field(ge=1, le=12)
    growth_end_month: int = Field(ge=1, le=12)
    harvest_start_month: int = Field(ge=1, le=12)
    harvest_start_fortnight: int = Field(ge=1, le=2)
    harvest_end_month: int = Field(ge=1, le=12)
    harvest_end_fortnight: int = Field(ge=1, le=2)
    sowing_label: str
    harvest_label: str
    source: str
    confidence: str


# --------------------------------------------------------------------------- #
# Zone crop lists and district assignments
# --------------------------------------------------------------------------- #

def _duplicates(values: list[str]) -> list[str]:
    return sorted({v for v in values if values.count(v) > 1})


class ZoneCropUpsert(_Strict):
    """A zone's full crop list, in display order. Replaces the existing list."""
    suitable_crops: list[str]
    dominant_crops: list[str] = []

    @model_validator(mode="after")
    def _consistent(self) -> ZoneCropUpsert:
        for name in ("suitable_crops", "dominant_crops"):
            if dup := _duplicates(getattr(self, name)):
                raise ValueError(f"{name} lists {dup} more than once")
        if stray := [c for c in self.dominant_crops if c not in self.suitable_crops]:
            raise ValueError(f"dominant crops must also be suitable: {stray}")
        return self


class DistrictUpsert(_Strict):
    """A district's zones (replacing the current assignment) and, optionally, its details.

    province, lat and lon are required only when the district does not exist yet.
    """
    province: str | None = None
    lat: float | None = Field(None, ge=23.0, le=37.5)
    lon: float | None = Field(None, ge=60.0, le=78.0)
    national_zones: list[str] = []
    punjab_zones: list[str] = []

    @model_validator(mode="after")
    def _consistent(self) -> DistrictUpsert:
        for name in ("national_zones", "punjab_zones"):
            if dup := _duplicates(getattr(self, name)):
                raise ValueError(f"{name} lists {dup} more than once")
        if not self.national_zones and not self.punjab_zones:
            raise ValueError("a district must belong to at least one zone")
        return self


# --------------------------------------------------------------------------- #
# Request envelopes and the write result
# --------------------------------------------------------------------------- #

class AdminRequest(_Strict):
    admin_user_id: str = Field(min_length=1, max_length=128,
                               description="The admin the Node gateway authenticated.")


class CropWrite(AdminRequest):
    crop: CropUpsert


class CalendarWrite(AdminRequest):
    entry: CalendarEntryUpsert


class ZoneCropsWrite(AdminRequest):
    crops: ZoneCropUpsert


class DistrictWrite(AdminRequest):
    district: DistrictUpsert


class RotationRuleUpsert(_Strict):
    previous_crop_id: str
    next_crop_id: str
    verdict: Literal["blocked", "discouraged", "beneficial"]
    reason: str = Field(min_length=1, max_length=1000,
                        description="Shown to the farmer, e.g. 'rice straight after rice carries stem borer'.")
    source: str = Field(min_length=1, max_length=500)


class RotationRuleWrite(AdminRequest):
    rule: RotationRuleUpsert


class AdminWriteResult(BaseModel):
    action: Literal["create", "update", "delete", "restore", "import", "train", "activate"]
    table: str
    record_id: str
    audit_id: int
    record: dict[str, Any] | None = Field(
        None, description="The record as stored after the write; null after a delete.")
