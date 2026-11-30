# Disease data to research against Pakistani sources

**For:** an AI research assistant (or a person) with web access.
**Project:** Cropsify, a farm app for Pakistan. Its on-phone disease model recognises 57 crop
disease and pest classes. For each one the app shows symptoms, causes and step-by-step treatment,
but three things are still missing because nobody has checked them against Pakistani sources:

1. **Dose per acre** of each recommended chemical (SRS Module 6, FE-3).
2. **Re-entry interval** (hours before people may enter the sprayed field) and **pre-harvest interval
   (PHI)** (days between the last spray and harvest) (FE-4).
3. **A reference photo** of each disease that may legally be bundled in the app (FE-2).

Until a figure is filled in with its source, the app tells farmers "follow the label". That is safe,
so **leaving a figure blank is always better than guessing it**.

## The rules

- **Pakistani sources only for doses, re-entry and PHI.** Acceptable, in order of preference:
  1. Punjab Agriculture Department crop production plans and spray schedules (agripunjab.gov.pk,
     including the Urdu "Production Plan" PDFs per crop and season);
  2. Ayub Agricultural Research Institute (AARI), Faisalabad; Pest Warning & Quality Control of
     Pesticides, Punjab;
  3. Department of Plant Protection (DPP), Ministry of National Food Security & Research: the list
     of pesticides **registered in Pakistan** (to confirm a product is registered);
  4. Sindh Agriculture Department, KP Agriculture (zarat.kp.gov.pk), Balochistan Agriculture;
  5. PARC / NARC, NIAB, University of Agriculture Faisalabad extension publications;
  6. The label of a product registered in Pakistan (manufacturer's Pakistan site or label image).
- **Not acceptable:** Indian sources (e.g. PAU Ludhiana, TNAU), US/EU extension services, generic
  blogs, AI-generated pages, forum posts. These may name products or doses not registered in
  Pakistan.
- **Every figure needs the exact URL it was read from** (`dose_source_url`). A PDF is fine; add the
  page number in the notes. One URL per row: if dose and PHI come from different pages, use the page
  with the dose and put the other URL in the notes.
- **Units:**
  - `dose_per_acre`: product, formulation and amount per **acre**, e.g. `Imidacloprid 20 SL: 250 ml/acre in 100 L water`.
    Convert from per hectare only if the source gives hectares (1 ha = 2.471 acres), and say so in the notes.
  - `reentry_hours`: whole hours. `phi_days`: whole days. Digits only, e.g. `24` and `14`.
- **If nothing reliable is found, skip the row:** leave the figures blank and write the reason in
  `notes_or_skip_reason`, e.g. "no Pakistani schedule names a dose", "virus, no chemical
  treatment", "product not on the DPP registered list".
- **Several products:** give the first-listed Punjab recommendation. Do not combine doses from
  different sources in one row.
- **Do not change** any other column (`record_id`, `model_labels`, symptoms...). They are matched to
  the app by `record_id`.

## Reference photos (FE-2)

- One photo per model label showing the disease on that crop, under a licence that **allows
  redistribution in an app**: CC0, public domain, CC BY or CC BY-SA. Not CC BY-NC (the app may be
  sold) and not "all rights reserved".
- Good places: Wikimedia Commons, PlantVillage images (check each image's licence), Bugwood /
  forestryimages.org (check the licence per image), government extension pages that state an open
  licence.
- The photo need not be from Pakistan, but the crop and disease must match. Record the page URL,
  the direct file URL, the author and the licence. Skip a label rather than use a photo whose
  licence is unclear.

## What to fill in and send back

Two CSV files sit next to this one. Fill in the empty columns and return them.

- **`disease_data_to_research.csv`:** one row per treatment entry (52 rows). Fill
  `product_and_active_ingredient`, `dose_per_acre`, `reentry_hours`, `phi_days`, `dose_source_url`,
  `notes_or_skip_reason`. The `chemicals_named_now` column is what the app already recommends, so
  start from those products.
- **`disease_images_to_research.csv`:** one row per model label (57 rows). Fill `image_page_url`,
  `image_file_url`, `author`, `licence`, `notes_or_skip_reason`.

The returned figures are then merged by hand into `crop_pest_disease_control.csv` (columns `dose`,
`dose_unit`, `reentry_hours`, `phi_days`, `dose_source_url`). `dose_unit` is one of `acre`,
`litre_spray`, `litre_dip` or `kg_seed`. Then the app's build (`python ml/knowledge/build_treatments.py`)
copies every figure that has a source URL and drops any without one.

## The 52 entries

`record_id` matches the CSV. "Chemicals named now" is the app's current advice, without the
"use registered products" warning that follows every entry.

| record_id | Disease (crop - class) | Cause | Chemicals named now |
|---|---|---|---|
| GAP013 | Chili - curl virus | Chilli leaf curl begomovirus; vector whitefly Bemisia tabaci | No cure for the virus; control whitefly with imidacloprid/thiamethoxam seedling drench then flonicamid, pyriproxyfen, spirotetramat or acetamiprid. |
| GAP014 | Chili - leaf spot | Cercospora capsici; Xanthomonas euvesicatoria (bacterial) | Fungal: mancozeb, chlorothalonil or difenoconazole/azoxystrobin at 10–14 day intervals. Bacterial: copper oxychloride or copper hydroxide (with mancozeb for better effect). |
| GAP001 | Citrus - greening | Candidatus Liberibacter asiaticus; vector Asian citrus psyllid (Diaphorina citri) | Manage the vector during each new flush (spring, monsoon, autumn): soil drench of imidacloprid or thiamethoxam on young trees, or foliar thiamethoxam, spirotetramat, lambda-cyhalothrin or horticultural mineral oil on flush; coordinate sprays across neighbouring orchards. |
| GAP015 | Citrus - canker | Xanthomonas citri subsp. citri | Copper oxychloride or copper hydroxide sprays on each new flush and at fruit set (about every 3–4 weeks in rainy periods); control leaf miner on flush with imidacloprid, abamectin or spinosad. |
| GAP016 | Citrus - leaf spot | Alternaria alternata (tangerine pathotype); Mycosphaerella (Zasmidium) citri | Copper oxychloride or copper hydroxide on spring flush; for Alternaria, azoxystrobin, pyraclostrobin or difenoconazole alternated with copper during wet weather. |
| GAP002 | Cotton - herbicide damage | Drift or residue of 2,4-D, dicamba or other auxin herbicides; glyphosate; PPO or other contact herbicides; contaminated sprayer tanks | No chemical cure. Avoid extra herbicide or growth-regulator sprays on stressed plants. |
| GAP003 | Cotton - leaf variegation | Several causes: genetic chimera (harmless), nutrient deficiency (Mg, Mn, Zn, K), early virus infection (cotton leaf curl, tobacco streak), herbicide or chemical injury | Nutrient cause: foliar magnesium sulphate (about 1%), zinc sulphate (about 0.5%) or a chelated micronutrient mix. Virus cause: no cure; control whitefly with Punjab-recommended products (flonicamid, pyriproxyfen, spirotetramat, diafenthiuron). |
| PD0280 | Cotton - leaf hopper | Cicadellidae (e.g. Amrasca biguttula) | At threshold (cotton 1 nymph/adult per leaf; maize 5/leaf): imidacloprid, thiamethoxam, acetamiprid or flonicamid. |
| PD0285 | Cotton - fusarium wilt | Fusarium oxysporum (forma speciales) | No curative fungicide; seed treatment thiophanate-methyl or carbendazim reduces early infection; drench patches. |
| PD0287 | Cotton - curl virus | Cotton leaf curl begomovirus complex | Manage the whitefly vector with Punjab-recommended products (see whitefly row). |
| PD0288 | Cotton - bacterial blight | Xanthomonas / Pseudomonas spp. | Copper-based bactericides (copper oxychloride/hydroxide) at first symptoms (Punjab recommends copper fungicides for rice BLB). |
| GAP017 | Maize - rust | Puccinia sorghi (common rust); P. polysora (southern rust) | Triazole or strobilurin fungicides — propiconazole, tebuconazole, azoxystrobin or pyraclostrobin(+triazole) — at first pustules on upper leaves, repeat after 14 days if wet. |
| PD0338 | Maize - leaf blight, Maize - leaf spot | Alternaria, Cercospora, Helminthosporium, Septoria, Colletotrichum spp. | Mancozeb 80 WP, chlorothalonil, propineb, copper oxychloride or azoxystrobin+difenoconazole at first symptoms; repeat at 10–14 days if weather is humid. |
| GAP004 | Mango - gall midge | Procontarinia spp. (e.g. P. mangiferae, P. matteiana) — Cecidomyiidae | At the start of a new flush or panicle emergence, when adults emerge: a systemic insecticide such as imidacloprid or thiamethoxam, or a soil-surface application under the canopy to target emerging adults; repeat only if new galls keep appearing. |
| GAP005 | Mango - sooty mould | Capnodium, Meliola and other sooty fungi growing on honeydew | Spray a dilute starch (maida) solution — about 1 kg starch boiled in 5 L water, diluted to 20 L — which dries and peels off with the mould (TNAU); add an insecticide against the honeydew producer (e.g. imidacloprid or thiamethoxam for hoppers). Fungicides alone do not solve the problem. |
| GAP018 | Mango - canker | Xanthomonas citri pv. mangiferaeindicae | Copper oxychloride or copper hydroxide sprays at new flush, flowering and fruit set, roughly monthly in wet weather. |
| GAP019 | Mango - cutting weevil | Deporaus marginatus | Spray a pyrethroid (e.g. lambda-cyhalothrin) or other registered insecticide on new flush when cut leaves appear. |
| PD0558 | Mango - powdery mildew | Erysiphales (Erysiphe, Podosphaera, Blumeria, Oidium spp.) | At panicle emergence and again after 15 days: wettable sulphur 80 WP (not above ~35 °C), hexaconazole, difenoconazole or tebuconazole. |
| PD0559 | Mango - anthracnose, Mango - dieback | Colletotrichum spp. | Copper oxychloride or mancozeb during flushing/flowering; carbendazim/thiophanate-methyl, azoxystrobin or difenoconazole at panicle and fruit set. |
| PD0195 | Potato - early blight | Alternaria solani | Mancozeb, chlorothalonil or propineb protectant sprays; difenoconazole or azoxystrobin when spreading. |
| PD0197 | Potato - late blight | Phytophthora infestans | Preventive protectants before symptoms at 7-day intervals: mancozeb, propineb or chlorothalonil (500–700 g/acre); in high-risk weather switch to premixes metalaxyl-M+mancozeb or cymoxanil+mancozeb (700 g/acre) or mandipropamid 250 SC (200 ml/acre); never under-dose metalaxyl (PAU). |
| PD0406 | Rice - tungro | Nilaparvata lugens, Sogatella furcifera, Nephotettix spp. | At threshold (15–20 per plant): pymetrozine, dinotefuran or buprofezin directed at the plant base. |
| PD0415 | Rice - smut | Ustilago, Urocystis, Sporisorium spp. | Seed treatment with a systemic fungicide (tebuconazole, carboxin+thiram, difenoconazole) before sowing; hot-water treatment of cane setts. |
| PD0417 | Rice - bacterial blight | Xanthomonas / Pseudomonas spp. | Copper-based bactericides (copper oxychloride/hydroxide) at first symptoms (Punjab recommends copper fungicides for rice BLB). |
| PD0418 | Rice - leaf spot | Alternaria, Cercospora, Helminthosporium, Septoria, Colletotrichum spp. | Mancozeb 80 WP, chlorothalonil, propineb, copper oxychloride or azoxystrobin+difenoconazole at first symptoms; repeat at 10–14 days if weather is humid. |
| PD0419 | Rice - blast | Magnaporthe oryzae | On appearance, per acre (Punjab): kasugamycin 6 WP 250 g, trifloxystrobin+tebuconazole 75 WG 65 g, azoxystrobin 25 SC 200 ml or difenoconazole 250 EC 125 ml. |
| PD0420 | Rice - rot | Rhizoctonia, Fusarium, Pythium, Phytophthora, Sclerotium, Macrophomina spp. | Seed treatment thiophanate-methyl (Topsin-M) or carbendazim (as in the KP portal), or metalaxyl for Pythium/Phytophthora; soil drench at disease patches. |
| GAP006 | Sugarcane - banded chlorosis | Low-temperature (cold/frost) injury to the young spindle leaves | No chemical control. |
| GAP007 | Sugarcane - dried | Several causes: water stress, red rot, wilt, termites, root or stem borers, root rot, smut, rodents | Depends on cause: termites — fipronil or imidacloprid in irrigation water; borers — carbofuran 3G 12–14 kg/acre where above threshold (Punjab); root drying from soil fungi — thiophanate-methyl drench (KP field advice). No chemical cure for red rot or water stress. |
| GAP008 | Sugarcane - grassy shoot | Sugarcane grassy shoot phytoplasma; spread mainly through infected setts and by leafhoppers | No chemical cure. Heat therapy of seed setts before planting — moist hot air at 54 °C for 2.5 hours or aerated steam at 50 °C for 1 hour (TNAU) — kills the phytoplasma in setts; control leafhopper vectors with imidacloprid or thiamethoxam where they are abundant. |
| GAP009 | Sugarcane - pokkah boeng | Fusarium verticillioides (F. moniliforme), F. sacchari and related Fusarium spp. | At first symptoms spray carbendazim 0.1%, copper oxychloride 0.2% or mancozeb 0.3% (TNAU), 2–3 sprays at about 15-day intervals. |
| GAP010 | Sugarcane - sett rot | Ceratocystis paradoxa (Thielaviopsis paradoxa) | Dip setts before planting in carbendazim (about 0.1%) or propiconazole for 10–15 minutes. |
| GAP020 | Sugarcane - yellow disease | Sugarcane yellow leaf virus (SCYLV); spread by infected setts and the aphid Melanaphis sacchari | No cure for the virus; control aphids where numerous with imidacloprid or thiamethoxam. |
| PD0479 | Sugarcane - red rot | Colletotrichum falcatum | Sett treatment with thiophanate-methyl/carbendazim before planting (KP field advice uses thiophanate-methyl for root drying). |
| PD0481 | Sugarcane - brown rust, Sugarcane - rust | Puccinia / Uromyces / Phakopsora spp. | On appearance: propiconazole 25 EC, tebuconazole, hexaconazole or tebuconazole+trifloxystrobin. |
| PD0482 | Sugarcane - leaf spot | Alternaria, Cercospora, Helminthosporium, Septoria, Colletotrichum spp. | Mancozeb 80 WP, chlorothalonil, propineb, copper oxychloride or azoxystrobin+difenoconazole at first symptoms; repeat at 10–14 days if weather is humid. |
| PD0483 | Sugarcane - smut | Ustilago, Urocystis, Sporisorium spp. | Seed treatment with a systemic fungicide (tebuconazole, carboxin+thiram, difenoconazole) before sowing; hot-water treatment of cane setts. |
| GAP011 | Tomato - yellow disease | Tomato yellow leaf curl begomovirus; vector whitefly Bemisia tabaci | No cure for the virus. Protect young plants from whitefly: imidacloprid or thiamethoxam drench at transplanting, then foliar flonicamid, pyriproxyfen, spirotetramat or acetamiprid as needed; rotate modes of action. |
| GAP021 | Tomato - curl virus | Tomato leaf curl begomoviruses; vector whitefly Bemisia tabaci | No cure; control whitefly with imidacloprid/thiamethoxam drench at transplanting followed by flonicamid, pyriproxyfen, spirotetramat or acetamiprid; rotate. |
| GAP022 | Tomato - mosaic virus | Tomato mosaic tobamovirus (and TMV); spread by seed, hands, tools and plant debris | No chemical cure. Seed treatment: 10% trisodium phosphate soak for 15 minutes or dry heat at 70 °C for 2–4 days kills seed-borne virus. |
| PD0221 | Tomato - early blight | Alternaria solani | Mancozeb, chlorothalonil or propineb protectant sprays; difenoconazole or azoxystrobin when spreading. |
| PD0224 | Tomato - late blight | Phytophthora infestans | Preventive protectants before symptoms at 7-day intervals: mancozeb, propineb or chlorothalonil (500–700 g/acre); in high-risk weather switch to premixes metalaxyl-M+mancozeb or cymoxanil+mancozeb (700 g/acre) or mandipropamid 250 SC (200 ml/acre); never under-dose metalaxyl (PAU). |
| PD0225 | Tomato - leaf spot | Alternaria, Cercospora, Helminthosporium, Septoria, Colletotrichum spp. | Mancozeb 80 WP, chlorothalonil, propineb, copper oxychloride or azoxystrobin+difenoconazole at first symptoms; repeat at 10–14 days if weather is humid. |
| GAP012 | Wheat - stem fly | Atherigona spp. (e.g. A. naqvii, A. oryzae) and related stem flies | Seed treatment with imidacloprid 70 WS or thiamethoxam 70 WS before sowing in fields with a history of shoot fly; foliar spray of a pyrethroid at early tillering only if dead hearts exceed threshold. |
| GAP023 | Wheat - mite | Petrobia latens (brown wheat mite); Aceria tosichella (wheat curl mite, vector of wheat streak mosaic virus) | Brown wheat mite only if above threshold and no rain is expected: a registered acaricide such as abamectin or dimethoate per label. No effective chemical control for curl mite. |
| PD0531 | Wheat - aphid | Aphididae (e.g. Myzus, Aphis, Lipaphis, Schizaphis spp.) | Spray only above threshold: imidacloprid 200 SL, thiamethoxam 25 WG, acetamiprid 20 SP or flonicamid 50 WG; rotate modes of action. |
| PD0541 | Wheat - smut | Ustilago, Urocystis, Sporisorium spp. | Seed treatment with a systemic fungicide (tebuconazole, carboxin+thiram, difenoconazole) before sowing; hot-water treatment of cane setts. |
| PD0542 | Wheat - black rust, Wheat - brown rust, Wheat - yellow rust | Puccinia striiformis f. sp. tritici; P. triticina | Spray at first appearance, especially before flag leaf: propiconazole 25 EC (about 200 ml/acre) or tebuconazole+trifloxystrobin 75 WG, azoxystrobin+tebuconazole, picoxystrobin+propiconazole. |
| PD0543 | Wheat - powdery mildew | Erysiphales (Erysiphe, Podosphaera, Blumeria, Oidium spp.) | On first appearance: wettable sulphur 80 WP, hexaconazole, myclobutanil, difenoconazole or tebuconazole; cereals: propiconazole/tebuconazole. |
| PD0544 | Wheat - rot | Fusarium graminearum, F. culmorum, F. pseudograminearum | Seed treatment tebuconazole/difenoconazole; at flowering metconazole/prothioconazole/tebuconazole in high-risk weather. |
| PD0545 | Wheat - leaf spot | Alternaria, Cercospora, Helminthosporium, Septoria, Colletotrichum spp. | Mancozeb 80 WP, chlorothalonil, propineb, copper oxychloride or azoxystrobin+difenoconazole at first symptoms; repeat at 10–14 days if weather is humid. |
| PD0547 | Wheat - blast | Magnaporthe oryzae pathotype Triticum | Strobilurin+triazole sprays at heading where the disease is present. |

**Entries likely to have no dose at all** (no chemical cure; say so and skip): herbicide damage
(GAP002), dried sugarcane (GAP007), and the virus entries, where only the insect vector is sprayed.
For a virus, a dose for the vector's insecticide is useful if a Pakistani schedule gives one; note
that the dose is for the vector.
