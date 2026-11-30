"""Builds cropsify/assets/ml/treatments.json from crop_pest_disease_control.csv.

The disease model speaks in `crop__disease` labels (see cropsify/assets/ml/label.json);
the CSV is keyed by crop name and portal pest name. MAPPING below joins the two by
hand, one model label to one CSV record, because the names do not line up well enough
to match automatically (the model's "rice__rot" against the CSV's "Foot rot", say).

Rows GAP001-GAP023 were written for the model classes the portal data did not cover
(profile_key holds the class). A label may still map to a record from another crop
where its generic profile fits; the app labels that guidance "general", not
crop-specific. A label with no defensible match is left out, and the app says it has
no guidance rather than guessing.

Diagnosis and safety columns (affected_parts, spread, favourable_conditions,
application_method, timing, ppe, prevention) are copied as written. The three label
figures - dose, reentry_hours and phi_days - are copied only when the row names the
dose_source_url they were read from. A figure without one is dropped here, so an
unsourced dose can never reach the app; the app then says "follow the label".

A dose is quoted as the source prints it, and sources do not all measure per acre:
dose_unit says what it is per (DOSE_UNITS), and a dose without one stops the build.

Two outputs: the app's bundled table, and a smaller file the API reads for the
prevention advice it derives from a parcel's scan history.

Run from the repo root after editing the CSV or the mapping:

    python ml/knowledge/build_treatments.py
"""

import csv
import json
import re
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent.parent
CSV_PATH = HERE / "crop_pest_disease_control.csv"
LABELS_PATH = ROOT / "cropsify" / "assets" / "ml" / "label.json"
OUT_PATH = ROOT / "cropsify" / "assets" / "ml" / "treatments.json"
API_OUT_PATH = ROOT / "backend" / "src" / "modules" / "scan" / "disease-knowledge.json"

# Appended to every chemical_control cell. Stored once and shown once as a warning.
SAFETY_SUFFIX = (
    "Use only products registered in Pakistan; follow label dose and pre-harvest interval (PHI)."
)
# biological_control cells that mean "nothing to do", so no step is shown.
NO_BIOCONTROL = ("No proven biocontrol in routine use", "Not applicable", "Not established")

# Read off a product label or spray schedule. Kept only with the dose_source_url
# that says where; see the module docstring.
LABEL_FIGURES = ("dose", "reentry_hours", "phi_days")
# What a dose is measured against. The app reads the same codes, so a new one
# needs a wording in treatment_guide.dart as well.
DOSE_UNITS = ("acre", "litre_spray", "litre_dip", "kg_seed")

# model label -> (record_id, mapping note or None)
MAPPING = {
    "chili__curl_virus": ("GAP013", None),
    "chili__leaf_spot": ("GAP014", None),
    "citrus__canker": ("GAP015", None),
    "citrus__greening": ("GAP001", None),
    "citrus__leaf_spot": ("GAP016", None),
    "cotton__bacterial_blight": ("PD0288", None),
    "cotton__curl_virus": ("PD0287", None),
    "cotton__fusarium_wilt": ("PD0285", None),
    "cotton__herbicide_damage": ("GAP002", None),
    "cotton__leaf_hopper": ("PD0280", None),
    "cotton__leaf_variegation": ("GAP003", None),
    "maize__leaf_blight": ("PD0338", None),
    "maize__leaf_spot": ("PD0338", None),
    "maize__rust": ("GAP017", None),
    "mango__anthracnose": ("PD0559", None),
    "mango__canker": ("GAP018", None),
    "mango__cutting_weevil": ("GAP019", None),
    "mango__dieback": ("PD0559", None),
    "mango__gall_midge": ("GAP004", None),
    "mango__powdery_mildew": ("PD0558", None),
    "mango__sooty_mould": ("GAP005", None),
    "potato__early_blight": ("PD0195", None),
    "potato__late_blight": ("PD0197", None),
    "rice__bacterial_blight": ("PD0417", None),
    "rice__blast": ("PD0419", None),
    "rice__leaf_spot": ("PD0418", None),
    "rice__rot": ("PD0420", "Matched to the rice foot-rot entry; the model's 'rot' class may also "
                            "cover sheath rot, which a local adviser should confirm."),
    "rice__smut": ("PD0415", None),
    "rice__tungro": ("PD0406", "Tungro is a virus with no cure. Treatment is controlling the green "
                               "leafhopper that spreads it and uprooting infected hills early."),
    "sugarcane__banded_chlorosis": ("GAP006", None),
    "sugarcane__brown_rust": ("PD0481", None),
    "sugarcane__dried": ("GAP007", None),
    "sugarcane__grassy_shoot": ("GAP008", None),
    "sugarcane__leaf_spot": ("PD0482", None),
    "sugarcane__pokkah_boeng": ("GAP009", None),
    "sugarcane__red_rot": ("PD0479", None),
    "sugarcane__rust": ("PD0481", None),
    "sugarcane__sett_rot": ("GAP010", None),
    "sugarcane__smut": ("PD0483", None),
    "sugarcane__yellow_disease": ("GAP020", None),
    "tomato__curl_virus": ("GAP021", None),
    "tomato__early_blight": ("PD0221", None),
    "tomato__late_blight": ("PD0224", None),
    "tomato__leaf_spot": ("PD0225", None),
    "tomato__mosaic_virus": ("GAP022", None),
    "tomato__yellow_disease": ("GAP011", None),
    "wheat__aphid": ("PD0531", None),
    "wheat__black_rust": ("PD0542", "Black (stem) rust is managed with the same fungicides as the "
                                    "yellow and brown rusts."),
    "wheat__blast": ("PD0547", None),
    "wheat__brown_rust": ("PD0542", None),
    "wheat__leaf_spot": ("PD0545", None),
    "wheat__mite": ("GAP023", None),
    "wheat__powdery_mildew": ("PD0543", None),
    "wheat__rot": ("PD0544", None),
    "wheat__smut": ("PD0541", None),
    "wheat__stem_fly": ("GAP012", None),
    "wheat__yellow_rust": ("PD0542", None),
}


def split_actions(text: str) -> list[str]:
    """Splits a ';'-separated cell into actions, ignoring ';' inside brackets."""
    parts, depth, cur = [], 0, []
    for ch in text:
        if ch == "(":
            depth += 1
        elif ch == ")":
            depth = max(0, depth - 1)
        if ch == ";" and depth == 0:
            parts.append("".join(cur))
            cur = []
        else:
            cur.append(ch)
    parts.append("".join(cur))
    out = []
    for p in parts:
        p = p.strip().rstrip(".").strip()
        if p:
            out.append(p[0].upper() + p[1:] + ".")
    return out


def text_or_none(row: dict, column: str) -> str | None:
    """A cell's text, or None when the column is blank or missing."""
    value = (row.get(column) or "").strip()
    return value or None


def whole_number(record_id: str, column: str, value: str | None) -> int | None:
    if value is None:
        return None
    if not re.fullmatch(r"\d{1,4}", value):
        raise SystemExit(f"{record_id}: {column} must be a whole number, got {value!r}")
    return int(value)


def label_figures(row: dict) -> tuple[dict, list[str]]:
    """The dose, re-entry and PHI figures, or None for each without a source.

    Returns the figures and the names of any that were dropped for want of a
    dose_source_url, so the build can report them.
    """
    source = text_or_none(row, "dose_source_url")
    if source and not re.match(r"https?://", source):
        raise SystemExit(f"{row['record_id']}: dose_source_url must be a web address, got {source!r}")
    raw = {c: text_or_none(row, c) for c in LABEL_FIGURES}
    if not source:
        return ({"dose": None, "dose_unit": None, "reentry_hours": None, "phi_days": None,
                 "dose_source_url": None},
                [c for c, v in raw.items() if v is not None])
    unit = text_or_none(row, "dose_unit")
    if raw["dose"] and unit not in DOSE_UNITS:
        raise SystemExit(f"{row['record_id']}: dose_unit must be one of {DOSE_UNITS}, got {unit!r}")
    return ({
        "dose": raw["dose"],
        "dose_unit": unit if raw["dose"] else None,
        "reentry_hours": whole_number(row["record_id"], "reentry_hours", raw["reentry_hours"]),
        "phi_days": whole_number(row["record_id"], "phi_days", raw["phi_days"]),
        "dose_source_url": source,
    }, [])


def crop_key(crop_name: str) -> str:
    """'Potato (White)' -> 'potato', matching the model's crop prefix."""
    return re.sub(r"\s*\(.*\)", "", crop_name).strip().lower()


def main() -> None:
    with CSV_PATH.open(encoding="utf-8-sig", newline="") as f:
        records = {row["record_id"]: row for row in csv.DictReader(f)}
    classes = json.loads(LABELS_PATH.read_text(encoding="utf-8"))["classes"]

    unknown = sorted(set(MAPPING) - set(classes))
    if unknown:
        raise SystemExit(f"MAPPING names labels the model does not have: {unknown}")

    treatments = {}
    dropped: dict[str, list[str]] = {}
    for label in classes:
        if label not in MAPPING:
            continue
        record_id, mapping_note = MAPPING[label]
        row = records[record_id]
        # The suffix marks a cell that names a pesticide; one that does not (a
        # disorder with "No chemical control") gets no pesticide warning.
        chemical_safety = SAFETY_SUFFIX in row["chemical_control"]
        chemical = row["chemical_control"].replace(SAFETY_SUFFIX, "").strip()
        biological = row["biological_control"].strip()
        figures, unsourced = label_figures(row)
        if unsourced:
            dropped[record_id] = unsourced
        prevention = text_or_none(row, "prevention")
        treatments[label] = {
            "record_id": record_id,
            "source_crop": row["crop_name"],
            "crop_specific": crop_key(row["crop_name"]) == label.split("__")[0],
            "category": row["category"],
            "standard_name": row["standard_name"],
            "causal_agent": row["causal_agent_or_species"],
            "symptoms": row["symptoms_damage"],
            "threshold": row["economic_threshold"],
            "cultural": split_actions(row["cultural_control"]),
            "biological": None if biological.startswith(NO_BIOCONTROL) else biological,
            "chemical": chemical or None,
            "chemical_safety": chemical_safety,
            "data_note": row["data_note"].strip() or None,
            "mapping_note": mapping_note,
            "sources": [s.strip() for s in row["source_urls"].split(" ; ") if s.strip()],
            "affected_parts": text_or_none(row, "affected_parts"),
            "spread": text_or_none(row, "spread"),
            "favourable_conditions": text_or_none(row, "favourable_conditions"),
            "application_method": text_or_none(row, "application_method"),
            "timing": text_or_none(row, "timing"),
            # PPE only means something next to a pesticide step.
            "ppe": text_or_none(row, "ppe") if chemical_safety else None,
            **figures,
            "prevention": split_actions(prevention) if prevention else [],
        }

    diseases = [c for c in classes if not c.endswith("__healthy")]
    unmapped = [c for c in diseases if c not in treatments]
    out = {
        "generated_from": "ml/knowledge/crop_pest_disease_control.csv",
        "safety_note": SAFETY_SUFFIX,
        "treatments": treatments,
        "unmapped": unmapped,
    }
    OUT_PATH.write_text(json.dumps(out, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")

    # The API needs only what it reasons over: the prevention list and where it came from.
    api_out = {
        "generated_from": "ml/knowledge/crop_pest_disease_control.csv",
        "diseases": {
            label: {k: t[k] for k in ("record_id", "standard_name", "source_crop", "crop_specific",
                                      "prevention", "sources")}
            for label, t in treatments.items()
        },
    }
    API_OUT_PATH.write_text(json.dumps(api_out, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")

    sourced = sum(1 for t in treatments.values() if t["dose"])
    print(f"{len(treatments)} of {len(diseases)} disease labels mapped -> {OUT_PATH.relative_to(ROOT)}")
    print(f"  {sourced} carry a sourced dose; the rest say 'follow the label'")
    print(f"  prevention for {sum(1 for t in treatments.values() if t['prevention'])} -> "
          f"{API_OUT_PATH.relative_to(ROOT)}")
    if dropped:
        print("  dropped for want of dose_source_url:",
              "; ".join(f"{rid} ({', '.join(cols)})" for rid, cols in sorted(dropped.items())))
    print("unmapped:", ", ".join(unmapped))


if __name__ == "__main__":
    main()
