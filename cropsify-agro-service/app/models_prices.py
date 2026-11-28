"""Schemas for market prices: the read API and the AMIS import result."""
from __future__ import annotations

from datetime import date
from typing import Literal

from pydantic import BaseModel, Field

PriceStatus = Literal["live", "stale", "manual", "placeholder", "missing"]


class MarketSummary(BaseModel):
    price_date: date
    quotes: int
    markets: int
    median_pkr_per_40kg: float
    low_pkr_per_40kg: float
    high_pkr_per_40kg: float


class PriceBoardRow(BaseModel):
    crop_id: str
    crop_name: str
    name_ur: str | None = None
    status: PriceStatus = Field(description=(
        "live: from AMIS within the last week; stale: from AMIS but older; manual: entered by "
        "an admin; placeholder: the unverified seed figure; missing: no price at all."))
    price_pkr_per_40kg: float | None = None
    input_cost_pkr_per_acre: float | None = None
    effective_from: date | None = None
    age_days: int | None = None
    province: str | None = Field(None, description="Null when the national figure is in force.")
    source: str | None = None
    notes: str | None = None
    latest_market: MarketSummary | None = Field(
        None, description="The latest day of Punjab mandi quotes behind this crop, if AMIS quotes it.")
    amis_coverage: str | None = Field(None, description="Why AMIS cannot price this crop, if it cannot.")


class PriceBoard(BaseModel):
    province: str | None
    as_of: date
    prices: list[PriceBoardRow]


class DailyMarketPrice(BaseModel):
    price_date: date
    quotes: int
    median_pkr_per_40kg: float
    low_pkr_per_40kg: float
    high_pkr_per_40kg: float


class PriceChange(BaseModel):
    price_pkr_per_40kg: float
    input_cost_pkr_per_acre: float
    effective_from: date
    province: str | None
    source: str
    status: PriceStatus


class PriceHistory(BaseModel):
    crop_id: str
    province: str | None
    since: date
    daily: list[DailyMarketPrice] = Field(description="Punjab mandi quotes, one line per day.")
    prices: list[PriceChange] = Field(description="The market_prices rows that took effect in the window.")


class MandiQuote(BaseModel):
    market_id: int
    market_name: str
    commodity_name: str
    min_pkr_per_40kg: float | None
    max_pkr_per_40kg: float | None
    fqp_pkr_per_40kg: float
    fqp_pkr_per_100kg: float


class MandiQuotes(BaseModel):
    crop_id: str
    price_date: date | None
    source: str
    unit_note: str
    summary: MarketSummary | None
    quotes: list[MandiQuote]


class AmisImportResult(BaseModel):
    source: str
    price_dates: list[str]
    commodities_fetched: int
    commodities_failed: dict[str, str]
    quotes_stored: int
    prices_created: list[str]
    prices_updated: list[str]
    prices_unchanged: list[str]
    skipped: dict[str, str]
    not_quoted_by_amis: dict[str, str]
    audit_id: int | None
