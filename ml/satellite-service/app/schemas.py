"""The service's HTTP contract. Every request and response is checked here."""
from __future__ import annotations

from datetime import datetime

from pydantic import BaseModel, Field, field_validator, model_validator

from app import config


class HealthResponse(BaseModel):
    status: str
    service: str
    version: str
    model_version: str
    imagery_provider: str          # gee | earth-search | off
    imagery_configured: bool
    imagery_reason: str | None = None   # why it cannot run, when it cannot


class ClusterRequest(BaseModel):
    """Weak pixels of one pass (strategy step 4's output), as [lon, lat, ndvi, ndmi].

    ndmi may be null: a pixel whose moisture band was masked still has a usable NDVI.
    """

    pixels: list[list[float | None]] = Field(default_factory=list)
    srid: int = Field(description="The parcel's WGS 84 / UTM EPSG code, 32601-32660 or 32701-32760")
    pixel_size_m: float = Field(gt=0, le=1000)
    eps_pixels: float = Field(default=1.5, gt=0, le=10)
    min_points: int = Field(default=4, ge=1, le=100)

    @field_validator("srid")
    @classmethod
    def _utm_only(cls, srid: int) -> int:
        if not (32600 < srid <= 32660 or 32700 < srid <= 32760):
            raise ValueError("srid must be a WGS 84 / UTM zone (EPSG 326xx or 327xx)")
        return srid

    @field_validator("pixels")
    @classmethod
    def _check_pixels(cls, pixels: list[list[float | None]]) -> list[list[float | None]]:
        if len(pixels) > config.MAX_POINTS:
            raise ValueError(f"at most {config.MAX_POINTS} pixels per request")
        for i, p in enumerate(pixels):
            if len(p) < 3:
                raise ValueError(f"pixel {i}: expected [lon, lat, ndvi, ndmi], got {len(p)} values")
            if p[0] is None or p[1] is None or p[2] is None:
                raise ValueError(f"pixel {i}: lon, lat and ndvi are required")
            if not (-180 <= p[0] <= 180 and -90 <= p[1] <= 90):
                raise ValueError(f"pixel {i}: lon/lat out of range")
        return pixels


class Centroid(BaseModel):
    lat: float
    lng: float


class Cluster(BaseModel):
    indices: list[int]          # positions in the request's `pixels`
    pixel_count: int
    centroid: Centroid
    mean_ndvi: float
    mean_ndmi: float | None = None


class ClusterParams(BaseModel):
    eps_m: float
    min_points: int
    eps_pixels: float


class ClusterResponse(BaseModel):
    model: str
    params: ClusterParams
    clusters: list[Cluster]     # worst first: lowest mean NDVI, then largest
    noise: int


# ---------------------------------------------------------------------------
# POST /api/v1/analyse — strategy steps 3-6 for one parcel
# ---------------------------------------------------------------------------

_DATE = r"^\d{4}-\d{2}-\d{2}$"


def _check_pixel_list(pixels: list[list[float | None]]) -> list[list[float | None]]:
    if len(pixels) > config.MAX_POINTS:
        raise ValueError(f"at most {config.MAX_POINTS} pixels per pass")
    for i, p in enumerate(pixels):
        if len(p) < 3 or p[0] is None or p[1] is None or p[2] is None:
            raise ValueError(f"pixel {i}: expected [lon, lat, ndvi, ndmi] with lon, lat and ndvi set")
    return pixels


class AnalyseParcel(BaseModel):
    """Steps 1-2, done by the Node API: the boundary trimmed inwards, and its area."""

    ring: list[list[float]] = Field(min_length=4, description="Closed [lon, lat] ring of the trimmed boundary")
    area_m2: float = Field(gt=0, description="Area of the trimmed boundary, from PostGIS")
    full_area_m2: float | None = Field(default=None, gt=0,
                                       description="Area of the untrimmed boundary; sets the pixel size")
    srid: int

    @field_validator("srid")
    @classmethod
    def _utm_only(cls, srid: int) -> int:
        if not (32600 < srid <= 32660 or 32700 < srid <= 32760):
            raise ValueError("srid must be a WGS 84 / UTM zone (EPSG 326xx or 327xx)")
        return srid


class AnalysePass(BaseModel):
    """A pass the caller already has (tests, or a provider the caller runs itself)."""

    acquired_on: str = Field(pattern=_DATE)
    acquired_at: str | None = None
    image_ids: list[str] = Field(default_factory=list)
    pixels: list[list[float | None]] = Field(default_factory=list)

    _pixels = field_validator("pixels")(_check_pixel_list)


class AnalyseWindow(BaseModel):
    """Fetch every Sentinel-2 pass over the parcel in [since, until)."""

    since: datetime
    until: datetime

    @model_validator(mode="after")
    def _ordered(self):
        if self.since >= self.until:
            raise ValueError("since must be before until")
        return self


class PreviousPass(BaseModel):
    """The last usable pass before this batch, from the Node API's database."""

    acquired_on: str = Field(pattern=_DATE)
    pixels: list[list[float | None]] = Field(default_factory=list)

    _pixels = field_validator("pixels")(_check_pixel_list)


class AnalyseRequest(BaseModel):
    """Exactly one of `window` (this service fetches the imagery) or `passes`."""

    parcel: AnalyseParcel
    pixel_size_m: float | None = Field(default=None, gt=0, le=1000,
                                       description="Omit to let the service choose (10 m unless the parcel is large)")
    window: AnalyseWindow | None = None
    passes: list[AnalysePass] | None = Field(default=None, max_length=60)
    previous: PreviousPass | None = None

    @model_validator(mode="after")
    def _one_source(self):
        if (self.window is None) == (self.passes is None):
            raise ValueError("send exactly one of `window` (fetch imagery) or `passes` (imagery supplied)")
        return self


class PassStats(BaseModel):
    pixel_count: int
    ndvi_mean: float | None
    ndvi_min: float | None
    ndvi_max: float | None
    ndmi_mean: float | None
    stressed_pct: float | None


class Step3(BaseModel):
    received: int
    outside_trim: int
    pixels: list[list[float | None]]
    stats: PassStats
    cloud_pct: float
    status: str                 # usable | cloudy


class Step4(BaseModel):
    threshold: float
    weak_count: int
    removed_healthy: int


class Step5(BaseModel):
    model: str
    params: ClusterParams
    clusters_found: int
    noise: int
    too_small: int
    min_zone_ha: float


class Zone(BaseModel):
    zone_no: int
    model_version: str
    pixels: list[list[float | None]]
    area_ha: float
    pixel_count: int
    lat: float
    lng: float
    mean_ndvi: float
    mean_ndmi: float | None
    rest_mean_ndvi: float | None
    rest_share: float
    prev_mean_ndvi: float | None
    prev_acquired_on: str | None
    ndvi_drop_pct: float | None
    severity: str               # critical | high | medium
    likely_cause: str           # water_stress | rapid_decline | low_vigour
    cause_explanation: str
    confirmed: bool
    confirmation: str


class PassResult(BaseModel):
    acquired_on: str
    acquired_at: str | None = None   # the satellite's own time, ISO 8601
    image_ids: list[str]             # the source granules, so any figure can be traced
    step3: Step3
    step4: Step4 | None
    step5: Step5 | None
    zones: list[Zone]


class AnalyseResponse(BaseModel):
    model_version: str
    provider: str                # gee | earth-search | supplied
    pixel_size_m: float          # the grid the passes were sampled on
    passes: list[PassResult]     # oldest first
