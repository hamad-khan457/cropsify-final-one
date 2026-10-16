"""Build data/districts.json from the two zone layers plus a centroid lookup.

Run:  python scripts/build_districts.py
"""
from __future__ import annotations

import json
from collections import OrderedDict
from pathlib import Path

DATA = Path(__file__).resolve().parents[1] / "data"

# Approximate district-headquarters coordinates (decimal degrees, WGS84).
# These are town centroids, not polygon centroids - good enough to route a
# parcel to a district/zone, not a substitute for a boundary shapefile.
CENTROIDS: dict[str, tuple[float, float]] = {
    # --- Punjab ---
    "Lahore": (31.5497, 74.3436),
    "Kasur": (31.1187, 74.4504),
    "Sheikhupura": (31.7131, 73.9783),
    "Nankana Sahib": (31.4504, 73.7076),
    "Faisalabad": (31.4180, 73.0790),
    "Toba Tek Singh": (30.9709, 72.4826),
    "Jhang": (31.2781, 72.3317),
    "Chiniot": (31.7202, 72.9785),
    "Sargodha": (32.0836, 72.6711),
    "Khushab": (32.2966, 72.3529),
    "Mianwali": (32.5839, 71.5370),
    "Bhakkar": (31.6250, 71.0654),
    "Layyah": (30.9693, 70.9428),
    "Muzaffargarh": (30.0736, 71.1805),
    "Dera Ghazi Khan": (30.0489, 70.6403),
    "Rajanpur": (29.1044, 70.3301),
    "Taunsa": (30.7050, 70.6500),
    "Multan": (30.1575, 71.5249),
    "Khanewal": (30.3017, 71.9321),
    "Lodhran": (29.5467, 71.6276),
    "Vehari": (30.0331, 72.3489),
    "Sahiwal": (30.6682, 73.1114),
    "Pakpattan": (30.3431, 73.3857),
    "Okara": (30.8138, 73.4534),
    "Bahawalpur": (29.3956, 71.6836),
    "Bahawalnagar": (29.9939, 73.2536),
    "Rahim Yar Khan": (28.4202, 70.2952),
    "Gujranwala": (32.1877, 74.1945),
    "Sialkot": (32.4927, 74.5319),
    "Narowal": (32.1015, 74.8730),
    "Gujrat": (32.5731, 74.0789),
    "Mandi Bahauddin": (32.5861, 73.4914),
    "Hafizabad": (32.0712, 73.6881),
    "Rawalpindi": (33.5651, 73.0169),
    "Attock": (33.7660, 72.3600),
    "Chakwal": (32.9328, 72.8630),
    "Jhelum": (32.9328, 73.7276),
    "Talagang": (32.9280, 72.4150),
    "Islamabad": (33.6844, 73.0479),
    "Murree": (33.9070, 73.3943),
    # --- Sindh ---
    "Karachi South": (24.8500, 67.0200),
    "Karachi West": (24.9300, 66.9800),
    "Thatta": (24.7461, 67.9243),
    "Sujawal": (24.6050, 68.0750),
    "Badin": (24.6560, 68.8370),
    "Hyderabad": (25.3960, 68.3778),
    "Tando Muhammad Khan": (25.1229, 68.5378),
    "Matiari": (25.5969, 68.4456),
    "Jamshoro": (25.4300, 68.2800),
    "Dadu": (26.7300, 67.7767),
    "Qambar Shahdadkot": (27.5850, 68.0000),
    "Larkana": (27.5590, 68.2120),
    "Shikarpur": (27.9556, 68.6382),
    "Jacobabad": (28.2769, 68.4514),
    "Kashmore": (28.4340, 69.5820),
    "Ghotki": (28.0040, 69.3160),
    "Sukkur": (27.7052, 68.8574),
    "Khairpur": (27.5295, 68.7592),
    "Naushahro Feroze": (26.8400, 68.1230),
    "Shaheed Benazirabad": (26.2442, 68.4100),
    "Sanghar": (26.0460, 68.9490),
    "Mirpur Khas": (25.5276, 69.0122),
    "Umerkot": (25.3614, 69.7360),
    "Tharparkar": (24.7500, 70.1800),
    # --- Khyber Pakhtunkhwa ---
    "Peshawar": (34.0151, 71.5249),
    "Mardan": (34.1989, 72.0231),
    "Charsadda": (34.1453, 71.7308),
    "Nowshera": (34.0153, 71.9747),
    "Swabi": (34.1202, 72.4700),
    "Abbottabad": (34.1688, 73.2215),
    "Mansehra": (34.3300, 73.1968),
    "Haripur": (33.9946, 72.9337),
    "Battagram": (34.6770, 73.0230),
    "Chitral": (35.8518, 71.7864),
    "Upper Dir": (35.2080, 71.8760),
    "Lower Dir": (34.9070, 71.8740),
    "Swat": (34.7717, 72.3600),
    "Shangla": (34.8800, 72.6600),
    "Malakand": (34.5670, 71.9330),
    "Buner": (34.4400, 72.4700),
    "Mohmand": (34.4600, 71.4300),
    "Khyber": (34.0500, 71.3000),
    "Kohat": (33.5869, 71.4414),
    "Kurram": (33.8600, 70.1000),
    "Orakzai": (33.7500, 70.9500),
    "Bannu": (32.9889, 70.6056),
    "Lakki Marwat": (32.6070, 70.9110),
    "Karak": (33.1170, 71.0930),
    "Dera Ismail Khan": (31.8313, 70.9017),
    "Tank": (32.2170, 70.3830),
    "North Waziristan": (32.9500, 70.0500),
    "South Waziristan": (32.3000, 69.6000),
    # --- Balochistan ---
    "Quetta": (30.1798, 66.9750),
    "Pishin": (30.5830, 66.9950),
    "Killa Abdullah": (30.7200, 66.6300),
    "Killa Saifullah": (30.7050, 68.3600),
    "Zhob": (31.3410, 69.4490),
    "Loralai": (30.3700, 68.5970),
    "Ziarat": (30.3820, 67.7260),
    "Mastung": (29.7990, 66.8450),
    "Kalat": (29.0260, 66.5900),
    "Khuzdar": (27.8120, 66.6100),
    "Sibi": (29.5430, 67.8770),
    "Harnai": (30.1000, 67.9400),
    "Barkhan": (29.8970, 69.5250),
    "Musakhel": (30.8500, 69.8200),
    "Kohlu": (29.8950, 69.2500),
    "Kharan": (28.5840, 65.4150),
    "Chagai": (29.3500, 64.7000),
    "Washuk": (27.8300, 65.2000),
    "Panjgur": (26.9700, 64.0900),
    "Kech (Turbat)": (26.0030, 63.0440),
    "Gwadar": (25.1264, 62.3225),
    "Awaran": (26.4560, 65.2320),
    "Lasbela": (25.8600, 66.6200),
    # --- Gilgit-Baltistan & AJK ---
    "Gilgit": (35.9208, 74.3082),
    "Skardu": (35.2971, 75.6333),
    "Hunza": (36.3167, 74.6500),
    "Ghizer": (36.1700, 73.3800),
    "Astore": (35.3690, 74.8580),
    "Diamer": (35.4400, 73.9000),
    "Muzaffarabad": (34.3700, 73.4711),
    "Poonch": (33.8500, 73.7500),
    "Bagh": (33.9800, 73.7700),
}

PROVINCE_OF_ZONE_FALLBACK = {
    "AEZ-I": "Sindh",
    "AEZ-II": "Sindh",
    "AEZ-III": "Punjab",
    "AEZ-IV": "Punjab",
    "AEZ-V": "Punjab",
    "AEZ-VI": "Khyber Pakhtunkhwa",
    "AEZ-VII": "Khyber Pakhtunkhwa",
    "AEZ-VIII": "Balochistan",
    "AEZ-IX": "Balochistan",
    "AEZ-X": "Punjab",
}

# Districts whose province is unambiguous regardless of which zone lists them.
PROVINCE_OVERRIDES = {
    "Peshawar": "Khyber Pakhtunkhwa", "Mardan": "Khyber Pakhtunkhwa",
    "Charsadda": "Khyber Pakhtunkhwa", "Nowshera": "Khyber Pakhtunkhwa",
    "Swabi": "Khyber Pakhtunkhwa", "Dera Ismail Khan": "Khyber Pakhtunkhwa",
    "Bannu": "Khyber Pakhtunkhwa", "Lakki Marwat": "Khyber Pakhtunkhwa",
    "Karak": "Khyber Pakhtunkhwa", "Tank": "Khyber Pakhtunkhwa",
    "Kohat": "Khyber Pakhtunkhwa", "Kurram": "Khyber Pakhtunkhwa",
    "Orakzai": "Khyber Pakhtunkhwa", "North Waziristan": "Khyber Pakhtunkhwa",
    "South Waziristan": "Khyber Pakhtunkhwa",
    "Sibi": "Balochistan", "Rahim Yar Khan": "Punjab", "Dadu": "Sindh",
    "Sanghar": "Sindh", "Muzaffargarh": "Punjab", "Bahawalpur": "Punjab",
    "Bahawalnagar": "Punjab", "Mianwali": "Punjab", "Islamabad": "Islamabad Capital Territory",
    "Gilgit": "Gilgit-Baltistan", "Skardu": "Gilgit-Baltistan",
    "Hunza": "Gilgit-Baltistan", "Ghizer": "Gilgit-Baltistan",
    "Astore": "Gilgit-Baltistan", "Diamer": "Gilgit-Baltistan",
    "Muzaffarabad": "Azad Jammu & Kashmir", "Poonch": "Azad Jammu & Kashmir",
    "Bagh": "Azad Jammu & Kashmir", "Murree": "Punjab",
    "Karachi South": "Sindh", "Karachi West": "Sindh",
    # In zones AEZ-III / AEZ-X, which fall back to Punjab, but not Punjab districts.
    "Mirpur Khas": "Sindh", "Umerkot": "Sindh", "Tharparkar": "Sindh",
    "Barkhan": "Balochistan", "Kohlu": "Balochistan", "Musakhel": "Balochistan",
}


def main() -> None:
    national = json.loads((DATA / "zones_national.json").read_text())["zones"]
    punjab = json.loads((DATA / "zones_punjab.json").read_text())["zones"]

    records: "OrderedDict[str, dict]" = OrderedDict()

    for zone in national:
        for name in zone["districts"]:
            rec = records.setdefault(
                name,
                {
                    "name": name,
                    "province": None,
                    "national_zones": [],
                    "punjab_zones": [],
                    "centroid": None,
                },
            )
            if zone["id"] not in rec["national_zones"]:
                rec["national_zones"].append(zone["id"])
            if rec["province"] is None:
                provs = zone["provinces"]
                rec["province"] = (
                    PROVINCE_OVERRIDES.get(name)
                    or (provs[0] if len(provs) == 1 else PROVINCE_OF_ZONE_FALLBACK[zone["id"]])
                )

    for zone in punjab:
        for name in zone["districts"]:
            rec = records.setdefault(
                name,
                {
                    "name": name,
                    "province": "Punjab",
                    "national_zones": [],
                    "punjab_zones": [],
                    "centroid": None,
                },
            )
            if zone["id"] not in rec["punjab_zones"]:
                rec["punjab_zones"].append(zone["id"])
            if zone["parent_national_zone"] not in rec["national_zones"]:
                rec["national_zones"].append(zone["parent_national_zone"])

    missing = []
    for name, rec in records.items():
        rec["province"] = PROVINCE_OVERRIDES.get(name, rec["province"])
        coords = CENTROIDS.get(name)
        if coords is None:
            missing.append(name)
        else:
            rec["centroid"] = {"lat": coords[0], "lon": coords[1]}

    out = {
        "meta": {
            "dataset": "districts",
            "version": "1.0.0",
            "description": "District -> agro-ecological zone lookup, generated from zones_national.json and zones_punjab.json.",
            "generated_by": "scripts/build_districts.py",
            "centroid_note": "Centroids are district-headquarters coordinates used for nearest-district lat/lon resolution. Replace with PostGIS polygon lookup for production accuracy.",
            "district_count": len(records),
        },
        "districts": list(records.values()),
    }
    (DATA / "districts.json").write_text(json.dumps(out, indent=2, ensure_ascii=False) + "\n")
    print(f"wrote {len(records)} districts")
    if missing:
        print("WARNING - no centroid for:", ", ".join(sorted(missing)))


if __name__ == "__main__":
    main()
