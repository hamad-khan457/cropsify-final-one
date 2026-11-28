# Pakistan district crop yields (official sources)

District-level area, production and yield for 50 crops in all four provinces of Pakistan, built for Cropsify's yield pipeline. Every row traces to an official government publication.

## Sources

| Source | Coverage | Used for |
|---|---|---|
| Ministry of National Food Security & Research (MNFSR), *Crops Area & Production (District Wise) 2024-25* | All provinces, districts, 2023-24 and 2024-25 | 4-year averages, all crops |
| MNFSR, *Crops Area & Production (District Wise) 2022-23* | All provinces, districts, 2021-22 and 2022-23 | 4-year averages, all crops |
| Crop Reporting Service Punjab, *Final Rabi Estimates* 2017-18, 2019-20 | Punjab districts, wheat, 2016-17 to 2019-20 | Longer wheat history for the ML model's trend |

The MNFSR publications compile figures from the provincial Crop Reporting Services.

## Files

| File | What it is |
|---|---|
| `district_crop_yield_avg_4yr.csv` | **Main lookup.** One row per province + district + crop: average yield over 2021-22 to 2024-25, plus min/max, `n_years` and `years_used` |
| `province_national_crop_yield_avg_4yr.csv` | Same, at province level and for `Pakistan` (area-weighted). Use as the fallback when a district has no data |
| `wheat_district_history.csv` | Every usable wheat year per district (Punjab back to 2016-17, 8 years; other provinces 4 years). Input for the wheat model's trend (needs at least 5 years) |
| `district_crop_yields_by_year.csv` | Full year-by-year data with quality flags and source/page for every row |

## Units: read this before computing revenue

- `yield_t_ha`: tonnes per hectare.
- `yield_maund_acre`: **official statistical maund = 37.3242 kg**, the unit used in Crop Reporting Service reports. Matches published district yields exactly.
- `yield_40kg_per_acre`: **40 kg units, the unit mandi rates are quoted in** ("per 40 kg / per mann"). **Use this one for revenue = yield × mandi rate.**
- `area_ha`, `production_t`: hectares and tonnes (converted from the publications' '000 units where needed).
- Conversion used: 1 ha = 2.47105 acres.

Crop-specific notes:
- **Cotton (lint)**: production is lint (published as bales of 170 kg lint). Mandi rates for cotton are usually for seed cotton (phutti), and lint is roughly one third of seed cotton by weight. Confirm which one the mandi rate refers to before multiplying.
- **Rice**: production is clean (milled) rice, as published. Mandi paddy prices refer to unmilled paddy, which weighs more than the clean rice it yields. Confirm the mandi rate's unit before multiplying.
- **Fodder** and **sugarcane** are green weight.
- `All fruits` and `All vegetables (excl. potato)` are aggregates, not single crops.

## Quality checks performed

1. **Province totals.** For every table, the district values were summed and compared with the province "Total" rows printed in the PDF: 174 / 174 matched for 2022-23 and 164 / 169 for 2024-25. The 5 mismatches are errors in the printed Total rows themselves (digits split by spaces such as "5 9.08", and one typo); the district rows are correct.
2. **National headlines.** District sums reproduce the ministry's national figures: wheat 2023-24 31.81 Mt (published 31.8), wheat 2024-25 28.48 Mt (28.5), rice 2024-25 9.72 Mt (9.72), sugarcane 2024-25 84.24 Mt (84.24), maize 2024-25 9.03 Mt (9.0).
3. **Two sources agree.** For Punjab wheat 2022-23 and 2023-24, the CRS and MNFSR district figures match within 0.1% for every district.
4. **Printed yields.** Computed `yield_maund_acre` matches the yields printed in the CRS reports exactly (spot-checked districts across 2016-17 to 2019-20).

## Flags (`district_crop_yields_by_year.csv`)

| flag | meaning | in averages? |
|---|---|---|
| *(empty)* | normal row | yes |
| `not_grown_or_not_reported` | area or production is 0 | no |
| `suspect_high_outlier_excluded` | yield more than 3× the district's median for that crop (data-entry error in the publication, e.g. area and production swapped) | no |
| `suspect_low_outlier_excluded` | yield less than ⅓ of the district's median, outside the 2022 flood year | no |
| `low_yield_2022_flood_year_kept` | very low yield in Sindh / Balochistan in 2022-23, the 2022 flood year; a real loss, kept | yes |
| `older_year_printed_in_publication` | a page in the publication printed an older year than its headline years (e.g. Sindh mango pages show 2020-21). Kept with the year as printed | yes, if inside the 4-year window |

Known errors in the source publications that are flagged and excluded: turmeric 2024-25 in Khyber Pakhtunkhwa (production equals the area value) and Narowal rice 2022-23 / 2023-24 (area and production swapped between years).

## District names

Names are standardized across sources (`district`), and the spelling printed in the source is kept in `district_original`. Examples: M. Garh → Muzaffargarh, D.G. Khan → Dera Ghazi Khan, D.Ikhan → Dera Ismail Khan, N. Feroze → Naushahro Feroze, Kambar Shahdat Kot → Qambar Shahdadkot, Bolan → Kachhi, Turbat → Kech (Turbat).

Islamabad is listed under Punjab, as in both sources. New districts (Murree, Talagang, Wazirabad, Kot Addu since 2022-23; Taunsa since 2024-25) have fewer years; check `n_years`.

## How the pipeline should use this

1. Look up `district_crop_yield_avg_4yr.csv` by province + district + crop.
2. If there's no row, or `n_years` < 2, fall back to `province_national_crop_yield_avg_4yr.csv` (province first, then `Pakistan`).
3. Wheat with the ML model: build the trend from `wheat_district_history.csv` (needs 5+ years, so Punjab districts qualify). Otherwise use the 4-year average.
4. Expected production for a parcel = `avg_yield_40kg_per_acre` × parcel area in acres, in 40 kg units. Revenue = that × the mandi rate per 40 kg.
