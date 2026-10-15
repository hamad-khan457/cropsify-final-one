"""AMIS.pk wholesale-market prices: which commodities feed which crop, fetching, parsing.

AMIS (Agriculture Marketing Information Service, Punjab) publishes a daily auction
price per commodity for each Punjab mandi: a minimum, a maximum and an FQP - the
fair-quality price - in rupees per 100 kg. There is no API. The page
ViewPrices.aspx?searchType=0&commodityId=<id> lists every market for one commodity
(the parameter names are AMIS's own; searchType=1 lists one *market*, and its id
then travels as `commodityId`).

The page is parsed, not trusted: a missing grid, an unreadable date or a unit other
than Rs/100Kg raises AmisFormatError rather than storing a wrong figure. This
matters doubly because AMIS is served over plain HTTP.
"""
from __future__ import annotations

import re
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
from datetime import date, datetime, timedelta, timezone
from html import unescape
from html.parser import HTMLParser

from app import config

SOURCE = "AMIS"
PROVINCE = "Punjab"          # every AMIS market is a Punjab mandi
KG_PER_UNIT = 100            # AMIS quotes per 100 kg
FETCH_WORKERS = 4            # polite to a slow government site, still well under a minute
PKT = timezone(timedelta(hours=5))

# crop_id -> the AMIS commodities pooled into its price, each on the product basis the
# crop's yield is recorded on (data/yield_observations.json): paddy for rice, seed
# cotton for cotton, dry chilli for chilli, whole grain for the pulses.
CROP_COMMODITIES: dict[str, tuple[int, ...]] = {
    "wheat": (1,),
    "rice_basmati": (5, 112),           # Paddy Basmati, Paddy Kainat
    "rice_coarse": (6,),                # Paddy (IRRI)
    "maize": (17,),
    "cotton": (49,),                    # Seed Cotton (Phutti)
    "chickpea": (9, 144),               # Gram Black Bareek, Gram Black Mota - desi gram
    "lentil": (15,),                    # Masoor Whole (local)
    "mungbean": (11,),                  # Moong
    "mustard_rapeseed": (122, 20, 117),  # Mustard seed, RapeSeed (Torya), Canola
    "sunflower": (116,),
    "groundnut": (63,),                 # AMIS does not say; mandi groundnut trades in shell
    # Potato Fresh, not Potato Store: a crop planted now is sold fresh off the field;
    # the store price is last season's cold-stored crop and runs at a fraction of it.
    "potato": (21,),
    "onion": (23,),
    "tomato": (26,),
    "chilli": (29,),                    # Red Chilli Whole (Dry)
    "sorghum": (19,),
    "pearl_millet": (18,),              # Millet
    "barley": (138,),
}

# Crops deliberately left on admin-entered prices, and why.
NOT_QUOTED: dict[str, str] = {
    "sugarcane": ("AMIS quotes chewing cane (gandheri), not mill cane; mills pay the "
                  "provincially notified rate, which an admin enters."),
    "berseem": "AMIS quotes unspecified 'Green Fodder', not berseem.",
    "soybean": "AMIS does not quote soybean.",
}

_UNIT = re.compile(r"Rs\s*/\s*100\s*Kg", re.I)
_DATED = re.compile(r"Dated:\s*(\d{1,2})-(\d{1,2})-(\d{4})")
_COMMODITY = re.compile(r"Commodity:\s*([^\[\n]+?)\s*\[")
_MARKET_LINK = re.compile(r"searchType=1&(?:amp;)?commodityId=(\d+)", re.I)
_NUMBER = re.compile(r"\d+(?:\.\d+)?")


class AmisFormatError(ValueError):
    """The page is not the price grid this parser was written against."""


@dataclass(frozen=True)
class Quote:
    market_id: int
    market_name: str
    min_pkr: float | None
    max_pkr: float | None
    fqp_pkr: float


@dataclass(frozen=True)
class CommodityPage:
    commodity_id: int
    commodity_name: str
    price_date: date
    quotes: tuple[Quote, ...]


def commodity_url(commodity_id: int) -> str:
    return f"{config.AMIS_BASE_URL}/ViewPrices.aspx?searchType=0&commodityId={commodity_id}"


def all_commodity_ids() -> list[int]:
    return sorted({cid for ids in CROP_COMMODITIES.values() for cid in ids})


def crop_for_commodity(commodity_id: int) -> str | None:
    for crop_id, ids in CROP_COMMODITIES.items():
        if commodity_id in ids:
            return crop_id
    return None


# --------------------------------------------------------------------------- #
# Parsing
# --------------------------------------------------------------------------- #

class _GridParser(HTMLParser):
    """Rows of the table inside <td id="ctl00_cphPage_Grd">: cell texts plus the row's links."""

    def __init__(self) -> None:
        super().__init__(convert_charrefs=True)
        self.rows: list[tuple[list[str], list[str]]] = []
        self._depth = 0            # <td>/<table> nesting below the grid cell; 0 = outside
        self._row: list[str] | None = None
        self._links: list[str] = []
        self._cell: list[str] | None = None

    def handle_starttag(self, tag, attrs):
        attrs = dict(attrs)
        if self._depth == 0:
            if tag == "td" and attrs.get("id") == "ctl00_cphPage_Grd":
                self._depth = 1
            return
        if tag in ("td", "table"):
            self._depth += 1
        if tag == "tr":
            self._row, self._links = [], []
        elif tag in ("td", "th") and self._row is not None:
            self._cell = []
        elif tag == "a" and self._row is not None and attrs.get("href"):
            self._links.append(attrs["href"])

    def handle_endtag(self, tag):
        if self._depth == 0:
            return
        if tag in ("td", "th") and self._cell is not None and self._row is not None:
            self._row.append(" ".join("".join(self._cell).split()))
            self._cell = None
        elif tag == "tr" and self._row is not None:
            self.rows.append((self._row, self._links))
            self._row = None
        if tag in ("td", "table"):
            self._depth -= 1

    def handle_data(self, data):
        if self._depth and self._cell is not None:
            self._cell.append(data)


def _number(cell: str) -> float | None:
    cleaned = cell.replace(",", "").strip()
    if not _NUMBER.fullmatch(cleaned):
        return None
    value = float(cleaned)
    return value if value > 0 else None


def parse_commodity_page(html: str, commodity_id: int) -> CommodityPage:
    """The day's quotes for one commodity. Markets that reported nothing are left out."""
    text = unescape(re.sub(r"<[^>]+>", " ", html))
    if not _UNIT.search(text):
        raise AmisFormatError(f"commodity {commodity_id}: the page does not state prices in Rs/100Kg")
    name = _COMMODITY.search(text)
    if name is None:
        raise AmisFormatError(f"commodity {commodity_id}: no commodity name on the page")

    parser = _GridParser()
    parser.feed(html)
    if not parser.rows:
        raise AmisFormatError(f"commodity {commodity_id}: no price grid on the page")

    header = " ".join(parser.rows[0][0])
    dated = _DATED.search(header)
    if dated is None or "FQP" not in header:
        raise AmisFormatError(f"commodity {commodity_id}: unexpected grid header '{header[:80]}'")
    try:
        price_date = date(int(dated[3]), int(dated[2]), int(dated[1]))
    except ValueError as exc:
        raise AmisFormatError(f"commodity {commodity_id}: unreadable date '{dated[0]}'") from exc

    quotes: list[Quote] = []
    for cells, links in parser.rows[1:]:
        # Market rows: "<n> <name>", Graph, Min, Max, FQP, Quantity. Others are section titles.
        market = next((m for link in links if (m := _MARKET_LINK.search(link))), None)
        if market is None or len(cells) < 5:
            continue
        fqp = _number(cells[4])
        if fqp is None:
            continue
        market_name = re.sub(r"^\d+\s*", "", cells[0]).strip()
        quotes.append(Quote(int(market[1]), market_name, _number(cells[2]), _number(cells[3]), fqp))

    return CommodityPage(commodity_id, " ".join(name[1].split()), price_date, tuple(quotes))


# --------------------------------------------------------------------------- #
# Fetching
# --------------------------------------------------------------------------- #

def fetch_page(commodity_id: int) -> str:
    request = urllib.request.Request(commodity_url(commodity_id),
                                     headers={"User-Agent": "Cropsify/1.0 (price import)"})
    with urllib.request.urlopen(request, timeout=config.AMIS_TIMEOUT_SECONDS) as res:
        return res.read().decode("utf-8", errors="replace")


def fetch_commodities(commodity_ids: list[int], fetch=None
                      ) -> tuple[dict[int, CommodityPage], dict[int, str]]:
    """(parsed pages, failures) - one commodity failing never stops the others."""
    fetch = fetch or fetch_page
    def one(cid: int) -> tuple[int, CommodityPage | None, str | None]:
        try:
            return cid, parse_commodity_page(fetch(cid), cid), None
        except AmisFormatError as exc:
            return cid, None, str(exc)
        except Exception as exc:   # network: timeout, refused, HTTP error
            return cid, None, f"commodity {cid}: fetch failed ({type(exc).__name__}: {exc})"

    pages: dict[int, CommodityPage] = {}
    failures: dict[int, str] = {}
    with ThreadPoolExecutor(max_workers=FETCH_WORKERS) as pool:
        for cid, page, failure in pool.map(one, commodity_ids):
            if page is not None:
                pages[cid] = page
            else:
                failures[cid] = failure
    return pages, failures


def today_pkt() -> date:
    """Today in Pakistan, where AMIS dates its quotes (UTC+5, no daylight saving)."""
    return datetime.now(PKT).date()
