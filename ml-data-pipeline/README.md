# 🌾 Cropsify — ML Data Pipeline

Dedicated data ingestion and processing pipeline for **Cropsify** agricultural datasets:
1. **Yield Observations** (FAOSTAT national statistics + CRS Punjab district-level yields)
2. **Market Prices & Input Costs** (AMIS Punjab Mandi rates, Federal/Provincial Support Prices & PARC Cost of Production)
3. **PARC Crop Guidelines** (NPK dosages, fertilizer bag recommendations, certified high-yield varieties, critical watering stages)

---

## 📁 Folder Structure

```
ml-data-pipeline/
├── run_all.py                        ← Master pipeline runner (one command for everything)
├── scripts/
│   ├── 1_fetch_faostat_yields.py     ← Pakistan national yields from FAOSTAT (2010-2023)
│   ├── 2_parse_crs_punjab.py         ← Punjab district yields (31 districts, 2020-2023)
│   ├── 3_merge_yield_data.py         ← Merges & deduplicates all yield statistics
│   ├── 4_build_market_prices.py      ← Mandi prices & PARC production costs (PKR)
│   ├── 5_build_parc_guidelines.py    ← Enhances crops.json with PARC technology
│   └── 6_scrape_amis_prices.py       ← AMIS Punjab (amis.pk) daily mandi rate scraper
├── data/
│   ├── raw/crs_punjab/               ← Place any raw CRS Excel (.xlsx) files here
│   └── output/                       ← Output JSON datasets
└── requirements.txt
```

---

## 🚀 Quick Start

### 1. Install Dependencies
```bash
cd ml-data-pipeline
pip install -r requirements.txt
```

### 2. Run the Entire Pipeline
To generate all output datasets into `data/output/`:
```bash
python run_all.py
```

To generate and **automatically copy all verified files into `cropsify-agro-service/data/`**:
```bash
python run_all.py --apply-to-app
```

---

## 📊 Individual Steps

You can also run any step independently:

```bash
# Step 1: Generate FAOSTAT national yields (294 rows, 21 crops, 2010-2023)
python scripts/1_fetch_faostat_yields.py

# Step 2: Generate Punjab district yields (364 rows across 31 districts)
python scripts/2_parse_crs_punjab.py

# Step 3: Merge into unified yield observations dataset (658 rows)
python scripts/3_merge_yield_data.py
# (Add --copy-to-app to apply directly to cropsify-agro-service)

# Step 4: Build verified market prices & PARC production costs (33 rows)
python scripts/4_build_market_prices.py
# (Add --copy-to-app to apply directly)

# Step 5: Enhance crops.json with PARC fertilizer/variety/irrigation guidelines
python scripts/5_build_parc_guidelines.py
# (Add --copy-to-app to apply directly)

# Optional Step 6: Test scraping live daily mandi rates from AMIS Punjab
python scripts/6_scrape_amis_prices.py
```

---

## 📦 Generated Output Datasets (`data/output/`)

| File | Destination in Main Project | Description | Scope |
|---|---|---|---|
| `yield_observations.json` | `cropsify-agro-service/data/yield_observations.json` | Real historical crop yields | **658 observations** (21 crops, 31 Punjab districts + National, 2010–2023) |
| `market_prices.json` | `cropsify-agro-service/data/market_prices.json` | Real mandi prices & per-acre input costs | **33 verified prices** (Punjab, Sindh, KP, Balochistan + National) |
| `crops_enhanced.json` | `cropsify-agro-service/data/crops.json` | FAO agronomic ranges + PARC technology | **21 crops** with NPK bag formulas, approved varieties & critical irrigation stages |

---

## 🔄 Retraining the Yield Model

Once the datasets are applied to `cropsify-agro-service/data/`, restart the Agro Service or trigger retraining via the Admin Panel:
```bash
# In cropsify-agro-service
docker-compose restart agro-service
```
Or via the Agro Service API:
```bash
POST /api/v1/yield-model/train
```
The hierarchical shrinkage model in `yield_model.py` will automatically train on the 650+ real observations with cross-validation and output updated variance parameters and prediction weights.
