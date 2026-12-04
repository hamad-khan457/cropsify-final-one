"""Pydantic schemas for the Cropsify agro-zone & crop-cycle service."""
from __future__ import annotations

from datetime import date
from enum import Enum
from typing import Annotated, Any, Literal

from pydantic import BaseModel, Field


class Season(str, Enum):
    rabi = "rabi"
    kharif = "kharif"
    annual = "annual"
    both = "both"


class Province(str, Enum):
    punjab = "Punjab"
    sindh = "Sindh"
    kp = "Khyber Pakhtunkhwa"
    balochistan = "Balochistan"
    gb = "Gilgit-Baltistan"
    ajk = "Azad Jammu & Kashmir"
    ict = "Islamabad Capital Territory"


class Rating(str, Enum):
    primary = "primary"
    suitable = "suitable"
    marginal = "marginal"
    not_recommended = "not_recommended"


class ZoneLayer(str, Enum):
    national = "national"
    punjab = "punjab"


# --------------------------------------------------------------------------- #
# Crops
# --------------------------------------------------------------------------- #

class StageRange(BaseModel):
    min: int
    typical: int
    max: int


class StageDays(BaseModel):
    initial: StageRange
    development: StageRange
    mid_season: StageRange
    late_season: StageRange


class TotalDays(BaseModel):
    min: int
    typical: int
    max: int


class Kc(BaseModel):
    initial: float
    mid: float
    end: float


class Range(BaseModel):
    min: float
    max: float


class TemperatureProfile(BaseModel):
    base: float | None = None
    optimum_min: float | None = None
    optimum_max: float | None = None
    absolute_min: float | None = None
    absolute_max: float | None = None


class Crop(BaseModel):
    id: str
    name_en: str
    name_ur: str | None = None
    scientific_name: str | None = None
    category: str
    season: Season
    perennial: bool = False
    stage_days: StageDays
    total_growing_period_days: TotalDays
    kc: Kc
    rooting_depth_m: Range
    depletion_fraction_p: float
    water_requirement_mm: Range
    yield_response_factor_ky: float | None = None
    temperature_c: TemperatureProfile
    soil_ph: Range
    soil_texture_preferred: list[str] = []
    salinity_threshold_ec_ds_m: float | None = None
    notes: str | None = None
    sources: list[str] = []


class StageSchedule(BaseModel):
    """A crop's FAO stages projected onto real dates from a sowing date."""
    stage: str
    start_date: str
    end_date: str
    days: int
    kc: float | None = None
    description: str


class CropCycle(BaseModel):
    crop_id: str
    crop_name: str
    sowing_date: str
    harvest_date: str
    total_days: int
    stages: list[StageSchedule]
    water_requirement_mm: Range
    source: str = "FAO-56 stage lengths (typical) applied to the supplied sowing date"


# --------------------------------------------------------------------------- #
# Zones & districts
# --------------------------------------------------------------------------- #

class NationalZone(BaseModel):
    id: str
    number: int
    name: str
    provinces: list[str]
    districts: list[str]
    annual_rainfall_mm: Range
    climate: str
    temperature_c: dict[str, float]
    dominant_soils: list[str]
    irrigation: str
    assured_irrigation: str
    constraints: list[str]
    suitable_crops: list[str]
    dominant_crops: list[str]


class PunjabZone(BaseModel):
    id: str
    number: int
    roman: str
    name: str
    parent_national_zone: str
    districts: list[str]
    district_assignment: str
    annual_rainfall_mm: float
    rainfall_reported_as_published: bool
    temperature_c: dict[str, float]
    soil_texture: dict[str, float]
    dominant_soil: str
    electrical_conductivity_ds_m: Range | None = None
    suitable_crops: list[str]
    dominant_crops: list[str]


class Centroid(BaseModel):
    lat: float
    lon: float


class District(BaseModel):
    name: str
    province: str
    national_zones: list[str]
    punjab_zones: list[str]
    centroid: Centroid | None = None


class ZoneResolution(BaseModel):
    """What zone a parcel falls in, and how we decided."""
    district: str
    province: str
    national_zones: list[NationalZone]
    punjab_zones: list[PunjabZone]
    method: str
    distance_km: float | None = None
    warning: str | None = None
    point: Centroid | None = Field(None, description="The point zones were measured from: boundary centroid, lat/lon, or the district centroid.")
    other_districts: list[str] = Field([], description="Districts nearer than the resolved one to some boundary corner.")


# --------------------------------------------------------------------------- #
# Calendar
# --------------------------------------------------------------------------- #

class WindowPoint(BaseModel):
    month: int = Field(ge=1, le=12)
    fortnight: int = Field(ge=1, le=2)


class Window(BaseModel):
    start: WindowPoint
    end: WindowPoint
    label: str


class GrowthWindow(BaseModel):
    start_month: int = Field(ge=1, le=12)
    end_month: int = Field(ge=1, le=12)


class CalendarEntry(BaseModel):
    crop_id: str
    province: str
    season: Season
    variant: str | None = None
    sowing: Window
    growth: GrowthWindow
    harvest: Window
    source: str
    confidence: str


class CalendarEntryEnriched(CalendarEntry):
    crop_name: str
    total_growing_period_days: int


class TemplateActivity(BaseModel):
    """One step of a crop's season (data/activity_templates.json)."""
    activity_type: Literal["sowing", "fertilisation", "irrigation", "weeding", "pest_control", "harvest"]
    day: int = Field(ge=0, description="Days from sowing.")
    anchor: Literal["sowing", "season"] = Field(
        description="'sowing': use `day` as written. 'season': scale it by the plan's season "
                    "length / reference_season_days.")
    stage: Literal["initial", "development", "mid_season", "late_season"]
    title: str
    details: str
    source: str
    confidence: Literal["high", "medium", "low"]


class ActivityTemplate(BaseModel):
    """A crop's season step by step, from provincial production-technology guidance."""
    id: str
    crop_id: str
    province: str
    water_regime: Literal["irrigated", "rainfed"]
    title: str
    reference_season_days: int = Field(gt=0)
    sowing_months: list[Annotated[int, Field(ge=1, le=12)]] | None = Field(
        default=None,
        description="The months the guide's sowing step was written for. A plan sowing in "
                    "none of them is not given the guide.")
    source: str
    confidence: Literal["high", "medium", "low"]
    activities: list[TemplateActivity]
    fallback_for: str | None = Field(
        default=None,
        description="Set when this is another province's guide lent to a province with none of "
                    "its own: the province that was asked for. `province` is the guide's own.")


# --------------------------------------------------------------------------- #
# Suitability & the filter
# --------------------------------------------------------------------------- #

class SuitabilityRow(BaseModel):
    zone_layer: ZoneLayer
    zone_id: str
    zone_name: str
    parent_national_zone: str | None = None
    crop_id: str
    crop_name: str
    season: Season
    score: float
    rating: Rating
    reasons: list[str]


class IrrigationSource(str, Enum):
    canal = "canal"
    tubewell = "tubewell"
    drip = "drip"
    sprinkler = "sprinkler"
    rainfed = "rainfed"
    other = "other"


class LatLon(BaseModel):
    lat: float = Field(ge=23.0, le=37.5)
    lon: float = Field(ge=60.0, le=78.0)


class FilterRequest(BaseModel):
    """Everything is optional - supply what you know about the parcel."""
    district: str | None = Field(None, description="District name, e.g. 'Okara'.")
    lat: float | None = Field(None, ge=23.0, le=37.5, description="Parcel latitude (WGS84).")
    lon: float | None = Field(None, ge=60.0, le=78.0, description="Parcel longitude (WGS84).")
    boundary: list[LatLon] | None = Field(None, min_length=3, max_length=1000, description="Parcel boundary polygon. Its centroid places the parcel; corners nearer another district are reported.")
    zone_id: str | None = Field(None, description="Skip resolution and filter on this zone directly, e.g. 'AEZ-IV' or 'PB-X'.")
    season: Season | None = Field(None, description="Restrict to rabi or kharif crops.")
    sowing_month: int | None = Field(None, ge=1, le=12, description="Planned sowing month. A crop whose window misses it loses 0.10 (within a month) or 0.25 (further); it is removed only if it has no sowing window in the season.")
    sowing_within_days: int | None = Field(None, ge=1, le=365, description="Only crops whose sowing window is open at some point in the next N days.")
    reference_date: date | None = Field(None, description="'Today' for sowing_within_days; defaults to the current date.")
    irrigation: IrrigationSource | None = Field(None, description="Water source. Without available_water_mm the water is estimated from it: canal assured; tubewell, drip, sprinkler zone rainfall + a share of each crop's need; rainfed zone rainfall only.")
    previous_crops: list[str] = Field([], max_length=6, description="What grew on the parcel before, most recent first - crop ids or names.")
    max_duration_days: int | None = Field(None, ge=1, description="Only crops whose typical cycle fits in this many days.")
    min_score: float = Field(0.4, ge=0.0, le=1.0, description="Drop zone/crop pairs scoring below this.")
    soil_texture: str | None = Field(None, description="Parcel soil texture, e.g. 'sandy loam'.")
    soil_ph: float | None = Field(None, ge=0.0, le=14.0)
    soil_ec_ds_m: float | None = Field(None, ge=0.0, description="Soil salinity from the farmer's lab report.")
    available_water_mm: float | None = Field(None, ge=0.0, description="Water the parcel can actually get this season (rain + irrigation).")
    limit: int = Field(15, ge=1, le=100)


class FilterHit(BaseModel):
    crop_id: str
    crop_name: str
    name_ur: str | None = None
    season: Season
    zone_id: str
    zone_name: str
    zone_layer: ZoneLayer
    score: float
    rating: Rating
    total_growing_period_days: int
    water_requirement_mm: Range
    calendar: CalendarEntry | None = None
    reasons: list[str]
    penalties: list[str] = []


class ExcludedCrop(BaseModel):
    crop_id: str
    crop_name: str
    reason: str


class ZoneCandidate(BaseModel):
    zone_id: str
    zone_name: str
    zone_layer: ZoneLayer
    distance_km: float | None = Field(None, description="From the parcel to the zone centroid (mean of its district centroids).")


class ZoneSelection(ZoneCandidate):
    """The one zone the crops were scored in, and the zones passed over."""
    reason: str
    alternatives: list[ZoneCandidate] = []


class FilterResponse(BaseModel):
    resolution: ZoneResolution | None
    applied_filters: dict[str, Any]
    count: int
    results: list[FilterHit]
    excluded: list[ExcludedCrop] = Field([], description="Crops of the zone that were considered and removed, with why.")
    zone_selection: ZoneSelection | None = None
    water_basis: str | None = Field(None, description="Whether the water check used a measured figure or an estimate from the irrigation source.")
    warnings: list[str] = []


class HealthResponse(BaseModel):
    status: str
    service: str
    version: str
    datasets: dict[str, int]
    wheat_model: dict | None = None
