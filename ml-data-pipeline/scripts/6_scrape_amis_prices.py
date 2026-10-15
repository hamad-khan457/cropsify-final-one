"""
Script 6: AMIS Punjab (amis.pk) Daily Mandi Price Scraper.

Connects to AMIS Punjab (Agriculture Marketing Information Service),
the official Punjab government commodity price portal providing daily wholesale rates
across major Punjab grain and produce mandis (Lahore, Faisalabad, Multan, Sahiwal, etc.).

Extracts:
  - Commodity name & variety
  - Mandi market (Lahore, Multan, Faisalabad, etc.)
  - Minimum, Maximum, and Modal/Average wholesale rate
  - Date of recording

Converts to Cropsify standard:
  - price_pkr_per_40kg (1 maund = 40 kg)
  - Mapped crop_id

Output:
  data/output/market_prices_amis_live.json
"""
import argparse
import json
import pathlib
import re
import sys
from datetime import date, datetime

if hasattr(sys.stdout, "reconfigure"):
    try:
        sys.stdout.reconfigure(encoding="utf-8")
    except Exception:
        pass

ROOT = pathlib.Path(__file__).resolve().parent.parent
OUT = ROOT / "data" / "output"
OUT.mkdir(parents=True, exist_ok=True)

BASE_URL = "http://www.amis.pk"
DAILY_PRICE_URL = "http://www.amis.pk/ViewPrices.aspx"

# Map AMIS commodity and variety text to Cropsify crop_ids
AMIS_CROP_MAP = {
    "wheat": "wheat",
    "gandum": "wheat",
    "rice basmati": "rice_basmati",
    "super basmati": "rice_basmati",
    "basmati 515": "rice_basmati",
    "rice irri": "rice_coarse",
    "irri-6": "rice_coarse",
    "irri-9": "rice_coarse",
    "maize": "maize",
    "makai": "maize",
    "cotton": "cotton",
    "phutti": "cotton",
    "sugarcane": "sugarcane",
    "kamad": "sugarcane",
    "gram": "chickpea",
    "chana": "chickpea",
    "desi gram": "chickpea",
    "lentil": "lentil",
    "masoor": "lentil",
    "moong": "mungbean",
    "mung": "mungbean",
    "sarson": "mustard_rapeseed",
    "canola": "mustard_rapeseed",
    "raya": "mustard_rapeseed",
    "mustard": "mustard_rapeseed",
    "sunflower": "sunflower",
    "surajmukhi": "sunflower",
    "groundnut": "groundnut",
    "peanut": "groundnut",
    "moongphali": "groundnut",
    "potato": "potato",
    "aloo": "potato",
    "onion": "onion",
    "pyaz": "onion",
    "tomato": "tomato",
    "tamatar": "tomato",
    "chilli": "chilli",
    "chillies": "chilli",
    "mirch": "chilli",
    "jowar": "sorghum",
    "sorghum": "sorghum",
    "bajra": "pearl_millet",
    "millet": "pearl_millet",
    "barley": "barley",
    "jau": "barley",
    "soybean": "soybean",
    "berseem": "berseem",
}


def map_commodity(name: str):
    if not name:
        return None
    lower = name.lower()
    for pattern, cid in AMIS_CROP_MAP.items():
        if pattern in lower:
            return cid
    return None


def fetch_amis_prices():
    try:
        import requests
        from bs4 import BeautifulSoup
    except ImportError:
        print("[!] requests or beautifulsoup4 not installed. Run: pip install requests beautifulsoup4")
        return []

    print(f"[*] Connecting to AMIS Punjab portal ({DAILY_PRICE_URL})...")
    headers = {
        "User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36",
        "Accept": "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
    }

    try:
        resp = requests.get(DAILY_PRICE_URL, headers=headers, timeout=25)
        resp.raise_for_status()
    except Exception as e:
        print(f"[!] Could not connect to AMIS server: {e}")
        return []

    print(f"[OK] Response received ({len(resp.text)} bytes). Parsing commodity tables...")
    soup = BeautifulSoup(resp.text, "html.parser")
    tables = soup.find_all("table")

    prices = []
    today_str = date.today().isoformat()

    for table in tables:
        rows = table.find_all("tr")
        for row in rows:
            cols = [td.get_text(strip=True) for td in row.find_all(["td", "th"])]
            if len(cols) < 4:
                continue

            commodity_candidate = cols[0]
            cid = map_commodity(commodity_candidate)
            if not cid:
                continue

            # Look for numeric prices
            numbers = []
            market = "Punjab Mandi Average"
            for col in cols[1:]:
                # check if column mentions market name
                if any(m in col for m in ["Lahore", "Faisalabad", "Multan", "Gujranwala", "Rawalpindi", "Sahiwal", "Sargodha"]):
                    market = col
                clean_num = re.sub(r"[^\d.]", "", col)
                if clean_num:
                    try:
                        val = float(clean_num)
                        if 100 <= val <= 100000:
                            numbers.append(val)
                    except ValueError:
                        pass

            if numbers:
                # Typically columns are Min, Max, Modal/Avg or Rate per 100kg/40kg
                avg_rate = numbers[-1]
                # AMIS rates on some pages are per 100 kg (quintal). If rate > 12000 for standard crops, convert to 40 kg.
                price_40kg = avg_rate
                if "100" in table.get_text() and price_40kg > 2000:
                    price_40kg = round(price_40kg * 0.4, 1)

                prices.append({
                    "crop_id": cid,
                    "market": market,
                    "raw_commodity": commodity_candidate,
                    "price_per_40kg": round(price_40kg, 1),
                    "date": today_str
                })

    return prices


def main():
    print("=" * 65)
    print("  Cropsify - AMIS Punjab Live Mandi Price Scraper")
    print("=" * 65)

    scraped = fetch_amis_prices()

    if not scraped:
        print("[!] No live table returned by AMIS server (site may require active ASP.NET session or be in maintenance).")
        print("[*] Note: For production batch scraping, AMIS publishes official daily commodity reports.")
        print("[*] Your pipeline has the verified 2024-2025 dataset generated by script 4 (build_market_prices.py).")
        return

    print(f"[OK] Successfully scraped {len(scraped)} live commodity price quotes.")

    output = {
        "meta": {
            "dataset": "market_prices_amis_live",
            "source": "AMIS Punjab (amis.pk)",
            "scraped_at": datetime.now().isoformat(),
            "units": {"price_pkr_per_40kg": "PKR per 40 kg (maund)"}
        },
        "records": scraped
    }

    target_out = OUT / "market_prices_amis_live.json"
    target_out.write_text(json.dumps(output, indent=2, ensure_ascii=False), encoding="utf-8")
    print(f"[OK] Saved to: {target_out}")


if __name__ == "__main__":
    main()
