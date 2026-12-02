# Gold labels for the strict retrieval metric

Status: **accepted by Hamad at Gate 0** (plan v2, Phase 0, task 0.1), with the decisions below. The evaluation
reads them from `ml/assistant-service/data/eval/gold.json` (`scripts/eval_retrieval.py --gold`).

## How they were made

Strict hit = the top 5 contains a passage that **contains the answer**, not just any passage of the right document.
Each answerable question got an *answer key*: a regular expression the answering passage must match (Urdu and
English wording from the sources). Gold = every passage of the question's expected documents that matches the key.
In documents about many crops (the KP pest table, FAO/fertilizer guides, the Indian guide, the vegetables plan) the
passage must also name the question's crop. Passage ids are `<document>:<seq>`; the numbers below are the seq.

How to check: for a question, open the listed passages (`chunks.jsonl`, search the id) and say if one is missing or
one does not answer the question. Changing the key is usually the easiest fix.

## Decisions (Gate 0)

1. **`rice-bakanae-en`** - the knowledge base never says *bakanae*. The Punjab rice plan calls it **بکائنی** (passage
   `pb-pp-rice-2023-24:0035`) and the Indian PAU guide calls it *foot rot*. Gold uses all three names. Under the
   lenient metric this question passed whenever *any* rice-plan passage appeared. **Decided:** keep the question;
   gold = the بکائنی passages of the Punjab plan (primary) plus the Indian guide's *foot rot* passages
   `in-pau-kharif-2026:0065, 0068, 0075` (secondary; foreign, so only reachable when foreign sources are searched).
   The glossary maps bakanae ↔ بکائنی ↔ foot rot.
2. **`profit-en` / `profit-roman`** - the FAO farm-business guide never says *gross margin*; it explains an
   *enterprise budget* (total income minus variable costs). Gold uses that. Either keep the question (the answer
   should explain it in those terms) or reword it to *How do I work out the profit of a crop?* **Decided:** keep the
   question unchanged; gold = the enterprise-budget passages.
3. **Single-topic guides** (compost, PPE, conservation agriculture, farm business, the varieties booklet) - kept as they are. Dozens
   of passages genuinely answer the question, so strict is close to lenient there. The strict metric matters most
   for the production-plan questions, where e.g. wheat sowing accepts 9 of 49 passages and maize sowing 2.
4. Off-topic questions (5) have no gold; kept, and reported separately as a refusal test (correctly declined x/5).

## Proposed labels

| Question | Lang | Key (regex) | Gold passages | n |
|---|---|---|---|---|
| `wheat-sowing-en` When should wheat be sown in Punjab? | en | `وقت کاشت\|sowing time` | `pb-pp-wheat-2023-24` 7, 8, 14, 19, 27, 28, 46; `pb-key-facts-en` 1, 2 | 9 |
| `wheat-sowing-ur` گندم کی کاشت کا بہترین وقت کیا ہے | ur | `وقت کاشت\|sowing time` | `pb-pp-wheat-2023-24` 7, 8, 14, 19, 27, 28, 46; `pb-key-facts-en` 1, 2 | 9 |
| `wheat-sowing-roman` gandum ki kasht kab karni chahiye | roman_ur | `وقت کاشت\|sowing time` | `pb-pp-wheat-2023-24` 7, 8, 14, 19, 27, 28, 46; `pb-key-facts-en` 1, 2 | 9 |
| `wheat-irrigation-en` How many irrigations does wheat need and at which growth stages? | en | `پہلا پانی\|1st irrigation\|irrigation schedule\|wheat.{0,40}(irrigat\|water)` | `pb-pp-wheat-2023-24` 23, 24, 48; `pb-key-facts-en` 5 | 4 |
| `wheat-irrigation-roman` gandum ko pani kab dena hai | roman_ur | `پہلا پانی\|1st irrigation\|irrigation schedule` | `pb-pp-wheat-2023-24` 23, 24, 48; `pb-key-facts-en` 5 | 4 |
| `wheat-weeds-ur` گندم میں جڑی بوٹیوں کی تلفی کیسے کریں | ur | `جڑی بوٹیوں کی تلفی\|weed` | `pb-pp-wheat-2023-24` 25, 36, 40, 41; `pb-key-facts-en` 1, 2, 6 | 7 |
| `wheat-storage-en` How do I store wheat grain safely after harvest? | en | `safe storage\|storage (structure\|bins?\|methods?\|practices?\|losses)\|godown\|warehouse\|fumigat` | `pk-wheat-post-harvest-1999` 19, 28, 29, 30, 31, 32, 35, 38, 41, 50, 51 | 11 |
| `wheat-aphid-en` aphid control in wheat | en | `تیل[ااے]\|aphid` | `pb-pp-wheat-2023-24` 28, 32, 47; `kp-pest-disease-control` 270; `pb-key-facts-en` 1, 6 | 6 |
| `wheat-rust-ur` گندم کی کنگی کی بیماری کا علاج | ur | `کنگی\|rust` | `pb-pp-wheat-2023-24` 2, 4, 27, 33; `kp-pest-disease-control` 281, 291; `pb-key-facts-en` 3 | 7 |
| `wheat-fertilizer-en` How much urea and DAP should I apply to wheat per acre? | en | `یوریا\|ڈی اے پی\|urea\|DAP` | `pb-pp-wheat-2023-24` 10, 18, 19, 21; `pb-key-facts-en` 4 | 5 |
| `wheat-harvest-ur` گندم کی کٹائی اور گہائی کب اور کیسے کریں | ur | `فصل کی برداشت\|گہائی\|threshing\|harvesting (time\|method)\|combine` | `pb-pp-wheat-2023-24` 13, 14, 29, 36, 37, 38, 48; `pk-wheat-post-harvest-1999` 2, 22, 24, 25, 26, 27, 28, 29, 38, 40; `pb-key-facts-en` 1, 6 | 19 |
| `rice-transplant-en` When should the rice nursery be transplanted? | en | `پنیری کی (کاشت\|منتقلی\|تیاری)\|پنیری.{0,40}(وقت\|تاریخ\|دن)\|nursery.{0,40}transplant` | `pb-pp-rice-2023-24` 3, 4, 7, 8, 9, 11, 12, 16, 20, 21, 22, 32, 38, 66 | 14 |
| `rice-nursery-ur` دھان کی پنیری کب کاشت کریں | ur | `پنیری کی (کاشت\|منتقلی\|تیاری)\|پنیری.{0,40}(وقت\|تاریخ\|دن)` | `pb-pp-rice-2023-24` 3, 4, 7, 8, 9, 11, 12, 16, 20, 21, 22, 32, 38, 66 | 14 |
| `rice-nursery-roman` chawal ki paneeri kab lagani hai | roman_ur | `پنیری کی (کاشت\|منتقلی\|تیاری)\|پنیری.{0,40}(وقت\|تاریخ\|دن)` | `pb-pp-rice-2023-24` 3, 4, 7, 8, 9, 11, 12, 16, 20, 21, 22, 32, 38, 66 | 14 |
| `rice-varieties-en` Which basmati rice varieties are grown in Punjab? | en | `باسمتی\|basmati` | `pb-pp-rice-2023-24` 2, 4, 5, 6, 8, 13, 15, 17, 20, 22, 24, 27, 31, 33, 35, 36, 40, 55, 59, 65; `pb-rice-varieties` 1, 2, 3 | 23 |
| `rice-borer-ur` دھان میں تنے کی سنڈی کا تدارک | ur | `تنے کی سنڈی\|stem borer\|borer` | `pb-pp-rice-2023-24` 5, 10, 36, 37, 38, 39, 45, 46, 54, 55, 56; `kp-pest-disease-control` 153, 166, 200, 217, 259 | 16 |
| `rice-zinc-en` zinc deficiency in rice and how to correct it | en | `زنک\|zinc` | `pb-pp-rice-2023-24` 1, 17, 18, 27, 66; `fao-fertilizer-use-pakistan-2004` 42, 63; `zz-fao-plant-nutrition-2006` 54, 266, 432, 483, 484, 547, 554, 589, 769 | 16 |
| `rice-bakanae-en` bakanae disease of rice | en | `بکائنی\|foot rot\|bakan` | `pb-pp-rice-2023-24` 12, 30, 34, 35, 55 (primary); `in-pau-kharif-2026` 65, 68, 75 (secondary) | 8 |
| `cotton-pbw-en` How do I control pink bollworm in cotton? | en | `گلابی سنڈی\|pink bollworm` | `pb-pp-cotton` 5, 6, 26, 64, 69, 72, 73, 77, 78, 80, 81, 82, 90; `kp-pest-disease-control` 124 | 14 |
| `cotton-pbw-ur` کپاس میں گلابی سنڈی کا علاج | ur | `گلابی سنڈی\|pink bollworm` | `pb-pp-cotton` 5, 6, 26, 64, 69, 72, 73, 77, 78, 80, 81, 82, 90; `kp-pest-disease-control` 124 | 14 |
| `cotton-whitefly-roman` kapas mein safed makhi ka ilaj kya hai | roman_ur | `سفید مکھی\|whitefly` | `pb-pp-cotton` 7, 26, 47, 48, 53, 70, 72, 89; `kp-pest-disease-control` 117, 132, 134 | 11 |
| `cotton-sowing-en` cotton sowing time and seed rate | en | `وقت کاشت\|شرح بیج` | `pb-pp-cotton` 2, 3, 4, 5, 7, 24, 47, 69, 88, 89 | 10 |
| `cotton-sowing-ur` کپاس کی کاشت کا وقت اور شرح بیج | ur | `وقت کاشت\|شرح بیج` | `pb-pp-cotton` 2, 3, 4, 5, 7, 24, 47, 69, 88, 89 | 10 |
| `cotton-fertilizer-en` fertilizer recommendation for cotton in Pakistan | en | `یوریا\|ڈی اے پی\|نائٹروجن\|cotton.{0,80}(nitrogen\|urea\|DAP)` | `pb-pp-cotton` 8, 9, 14, 29, 36, 37, 38, 40, 41, 53, 65; `fao-fertilizer-use-pakistan-2004` 7 | 12 |
| `maize-sowing-en` When is spring maize sown? | en | `وقت کاشت\|spring maize.{0,60}sow` | `pb-pp-maize-2023-24` 5; `pb-pp-maize` 5 | 2 |
| `maize-sowing-ur` مکئی کی کاشت کب کریں | ur | `وقت کاشت` | `pb-pp-maize-2023-24` 5; `pb-pp-maize` 5 | 2 |
| `maize-faw-roman` makai mein fall armyworm ka ilaj | roman_ur | `fall armyworm\|لشکری سنڈی\|فال آرمی` | `pb-pp-maize-2023-24` 20, 22, 23, 33; `pb-pp-maize` 8, 25, 26, 36; `kp-pest-disease-control` 159 | 9 |
| `maize-population-en` plant population of hybrid maize per acre | en | `پودوں کی تعداد\|plant population\|plants per acre` | `pb-pp-maize-2023-24` 7, 32; `pb-pp-maize` 7, 8, 9, 36 | 6 |
| `potato-sowing-en` potato seed rate and planting time | en | `وقت کاشت\|شرح بیج` | `pb-pp-potato-2023-24` 6, 7, 29 | 3 |
| `potato-blight-ur` آلو کی فصل کو پچھیتے جھلساؤ سے کیسے بچائیں | ur | `پچھیتا\|late blight` | `pb-pp-potato-2023-24` 11; `kp-pest-disease-control` 42, 52 | 3 |
| `potato-sowing-roman` aloo ki kasht kab karen | roman_ur | `وقت کاشت` | `pb-pp-potato-2023-24` 6 | 1 |
| `potato-fertilizer-roman` aloo ki fasal mein khad kitni dalen | roman_ur | `یوریا\|ڈی اے پی\|کھادوں کی سفارش\|کھاد کی مقدار` | `pb-pp-potato-2023-24` 8 | 1 |
| `gram-blight-en` chickpea blight control | en | `جھلساؤ\|blight` | `pb-pp-gram-2023-24` 2, 3, 4, 5, 6, 7, 15; `kp-pest-disease-control` 113, 283 | 9 |
| `gram-sowing-ur` چنے کی کاشت کا طریقہ | ur | `وقت کاشت\|طریقہ کاشت\|شرح بیج` | `pb-pp-gram-2023-24` 7, 8, 11 | 3 |
| `lentil-en` lentil varieties and sowing time | en | `وقت کاشت\|اقسام\|variet\|sowing` | `pb-pp-lentil-2023-24` 1, 2, 3, 5, 10, 11, 12, 17, 22; `pb-pp-lentil` 1, 2, 3, 4, 5, 10, 11, 12, 17, 22 | 19 |
| `lentil-ur` مسور کی کاشت کب کریں | ur | `وقت کاشت` | `pb-pp-lentil-2023-24` 5; `pb-pp-lentil` 5 | 2 |
| `mung-en` mung bean sowing time | en | `وقت کاشت` | `pb-pp-mung-mash-2023-24` 6, 8, 18 | 3 |
| `mung-roman` moong ki fasal ko pani kab lagayen | roman_ur | `آبپاشی` | `pb-pp-mung-mash-2023-24` 12, 13, 20, 30 | 4 |
| `canola-en` canola sowing time in Punjab | en | `وقت کاشت\|sowing time` | `pb-pp-oilseeds-2023-24` 9, 10, 14, 26; `pb-brassica-tech-2024-25` 1, 2, 3 | 7 |
| `mustard-ur` سرسوں اور رایا کی کاشت | ur | `وقت کاشت\|طریقہ کاشت\|sowing` | `pb-pp-oilseeds-2023-24` 9, 10, 11, 12, 14, 26, 27; `pb-brassica-tech-2024-25` 1, 2, 3 | 10 |
| `sunflower-en` spring sunflower sowing | en | `بہاری\|spring\|وقت کاشت` | `pb-pp-sunflower-2025` 2, 3, 4, 6, 7, 8, 20, 25 | 8 |
| `sunflower-ur` سورج مکھی کی کاشت کا وقت | ur | `وقت کاشت` | `pb-pp-sunflower-2025` 2, 3, 6, 7, 20, 25 | 6 |
| `groundnut-en` groundnut cultivation in barani areas | en | `وقت کاشت\|شرح بیج\|طریقہ کاشت` | `pb-zarat-nama-groundnut-2023` 6, 7, 9, 12, 24, 25, 32, 45, 48, 50, 52 | 11 |
| `groundnut-ur` مونگ پھلی کی کاشت | ur | `وقت کاشت\|طریقہ کاشت\|شرح بیج` | `pb-zarat-nama-groundnut-2023` 6, 7, 9, 12, 24, 25, 32, 45, 48, 50, 52 | 11 |
| `sugarcane-en` sugarcane planting time, autumn and spring | en | `وقت کاشت\|ستمبر کاشت\|خزاں\|موسم بہار\|بہاریہ` | `pb-zarat-nama-sugarcane-2025` 1, 5, 6, 9, 12, 13, 16, 18, 22, 24, 25, 26, 29, 37, 40, 41, 42, 44, 45 | 19 |
| `sugarcane-ur` کماد کی کاشت کا طریقہ | ur | `طریقہ کاشت\|کاشت کا طریقہ\|وقت کاشت` | `pb-zarat-nama-sugarcane-2025` 1, 5, 11, 25, 26, 29, 31, 36, 37 | 9 |
| `sugarcane-roman` ganne ki kasht ka sahi waqt | roman_ur | `وقت کاشت\|ستمبر کاشت\|خزاں\|موسم بہار\|بہاریہ` | `pb-zarat-nama-sugarcane-2025` 1, 5, 6, 9, 12, 13, 16, 18, 22, 24, 25, 26, 29, 37, 40, 41, 42, 44, 45 | 19 |
| `tomato-en` tomato nursery and transplanting | en | `پنیری\|nursery\|transplant` | `pb-pp-tomato-2022-23` 8, 12, 13, 16 | 4 |
| `tomato-ur` ٹماٹر کی کاشت | ur | `وقت کاشت\|پنیری\|طریقہ کاشت` | `pb-pp-tomato-2022-23` 3, 8, 12, 13, 16 | 5 |
| `chilli-virus-en` chilli leaf curl virus control | en | `وائرس\|virus\|leaf curl\|پتہ مروڑ` | `pb-pp-chilli-2022-23` 9, 11, 12; `kp-pest-disease-control` 58 | 4 |
| `chilli-ur` مرچ کی کاشت | ur | `وقت کاشت\|پنیری\|طریقہ کاشت` | `pb-pp-chilli-2022-23` 1, 5, 7, 8, 9, 10 | 6 |
| `okra-en` okra cultivation | en | `بھنڈی\|okra` | `pb-summer-vegetables-2024` 25, 26, 27, 28, 29, 42, 43, 44, 47, 49, 51 | 11 |
| `okra-ur` بھنڈی کی کاشت | ur | `بھنڈی` | `pb-summer-vegetables-2024` 25, 26, 27, 28, 29, 42, 43, 44, 47, 49, 51 | 11 |
| `onion-en` onion transplanting time | en | `transplant` | `kp-onion` 3, 5 | 2 |
| `sorghum-en` sorghum fodder cultivation | en | `وقت کاشت\|شرح بیج\|sowing\|seed rate` | `pb-pp-kharif-fodder-2023-24` 1, 3, 8, 9, 12, 14, 15, 19, 21, 24, 25, 27, 29, 30, 32, 33, 34; `pb-sorghum-tech` 6 | 18 |
| `millet-ur` باجرے کی کاشت | ur | `وقت کاشت\|شرح بیج\|طریقہ کاشت` | `pb-pearl-millet-tech` 2, 3 | 2 |
| `fodder-roman` garmiyon mein chara kaun sa kasht karen | roman_ur | `وقت کاشت\|شرح بیج` | `pb-pp-kharif-fodder-2023-24` 1, 3, 8, 9, 12, 14, 15, 19, 21, 24, 25, 27, 29, 30, 32, 33, 34; `pb-sorghum-tech` 6 | 18 |
| `berseem-en` berseem sowing and number of cuttings | en | `cutting\|cuts` | `kp-berseem` 3 | 1 |
| `barley-en` barley cultivation | en | `sowing\|seed rate\|variet` | `kp-barley` 3, 4 | 2 |
| `soybean-en` soybean sowing | en | `sowing\|seed rate\|sown` | `kp-soybean` 3 | 1 |
| `compost-en` How do I make compost on the farm? | en | `(making\|prepar\w*\|method\w*\|process) .{0,30}compost\|compost(ing)? (method\|process\|heap\|pit\|procedure)\|steps? .{0,20}compost` | `zz-fao-composting-2003` 3, 5, 7, 8, 10, 11, 12, 13, 14, 15, 18, 19, 21, 25, 26, 28, 30, 31, 32, 33, 34, 38, 39, 40, 42 ... (+34) | 59 |
| `compost-roman` compost khad ghar par kaise banayein | roman_ur | `(making\|prepar\w*\|method\w*\|process) .{0,30}compost\|compost(ing)? (method\|process\|heap\|pit\|procedure)\|steps? .{0,20}compost` | `zz-fao-composting-2003` 3, 5, 7, 8, 10, 11, 12, 13, 14, 15, 18, 19, 21, 25, 26, 28, 30, 31, 32, 33, 34, 38, 39, 40, 42 ... (+34) | 59 |
| `compost-ur` کمپوسٹ کھاد کیسے تیار کریں | ur | `(making\|prepar\w*\|method\w*\|process) .{0,30}compost\|compost(ing)? (method\|process\|heap\|pit\|procedure)\|steps? .{0,20}compost` | `zz-fao-composting-2003` 3, 5, 7, 8, 10, 11, 12, 13, 14, 15, 18, 19, 21, 25, 26, 28, 30, 31, 32, 33, 34, 38, 39, 40, 42 ... (+34) | 59 |
| `soil-sample-en` How do I take a soil sample for testing? | en | `(take\|taking\|collect\w*) .{0,30}sample\|sampling (procedure\|depth\|pattern)\|composite sample\|sample.{0,40}(depth\|cm)` | `zz-fao-soil-testing-2020` 9, 19, 22, 34, 37, 94, 95, 97, 113 | 9 |
| `soil-sample-ur` مٹی کا نمونہ کیسے لیں | ur | `(take\|taking\|collect\w*) .{0,30}sample\|sampling (procedure\|depth\|pattern)\|composite sample\|sample.{0,40}(depth\|cm)` | `zz-fao-soil-testing-2020` 9, 19, 22, 34, 37, 94, 95, 97, 113 | 9 |
| `crop-water-en` How do I calculate a crop's water requirement? | en | `ET ?crop\|crop water need\|Kc ?[×x*]\|ETo ?[×x*]` | `zz-fao-irrigation-crop-water-2002` 21, 103, 151, 209, 211, 213, 215, 217, 219, 221, 253, 357 | 12 |
| `furrow-en` furrow irrigation design and spacing | en | `furrow (spacing\|length\|shape\|slope\|design)\|spacing (of\|between) furrows` | `zz-fao-irrigation-surface-2002` 7, 11, 15, 40, 43, 45, 53, 54, 55, 57, 58, 59, 61, 62, 63, 85, 105, 106, 108, 109 | 20 |
| `basin-roman` khet ko kiyariyan bana kar pani kaise dein | roman_ur | `basin (irrigation\|size\|layout\|shape)\|size of (the )?basins?` | `zz-fao-irrigation-surface-2002` 7, 11, 15, 28, 33, 72, 74, 75, 76, 77, 79, 83, 84, 85, 86, 100, 277, 353 | 18 |
| `inm-en` integrated nutrient management with organic and mineral fertilizers | en | `integrated (plant )?nutrient` | `zz-fao-plant-nutrition-2006` 4, 10, 16, 19, 25, 339, 393, 420, 442, 707, 756, 758, 780 | 13 |
| `nitrogen-en` symptoms of nitrogen deficiency in crops | en | `nitrogen.{0,80}deficien\|deficien.{0,80}nitrogen` | `fao-fertilizer-use-pakistan-2004` 63 | 1 |
| `ppe-en` What protective clothing should I wear when spraying pesticides? | en | `coverall\|gloves\|respirator\|goggles\|face shield\|boots` | `zz-fao-who-pesticide-ppe-2020` 9, 10, 14, 16, 17, 19, 34, 43, 47, 49, 55, 57, 58, 59, 63, 71, 75, 77, 78, 79, 81, 82, 83, 84, 85 ... (+24) | 49 |
| `ppe-ur` زرعی زہر سپرے کرتے وقت حفاظتی لباس | ur | `coverall\|gloves\|respirator\|goggles\|face shield\|boots` | `zz-fao-who-pesticide-ppe-2020` 9, 10, 14, 16, 17, 19, 34, 43, 47, 49, 55, 57, 58, 59, 63, 71, 75, 77, 78, 79, 81, 82, 83, 84, 85 ... (+24) | 49 |
| `ppe-roman` spray karte waqt kya pehnna chahiye | roman_ur | `coverall\|gloves\|respirator\|goggles\|face shield\|boots` | `zz-fao-who-pesticide-ppe-2020` 9, 10, 14, 16, 17, 19, 34, 43, 47, 49, 55, 57, 58, 59, 63, 71, 75, 77, 78, 79, 81, 82, 83, 84, 85 ... (+24) | 49 |
| `banned-en` Which pesticides are banned in Pakistan? | en | `ban` | `pk-banned-pesticides` 1 | 1 |
| `pwqcp-en` pesticide sampling and quality control by the Punjab pest warning department | en | `sampl` | `pb-pwqcp-annual-report-2024-25` 2, 35, 36, 39, 40, 41, 45, 46, 48, 49 | 10 |
| `profit-en` How do I calculate the gross margin of a crop? | en | `enterprise budget\|total income.{0,60}variable cost\|profitability of an enterprise` | `zz-fao-farm-business-school-2011` 68, 147, 148, 161, 265, 266, 273, 274 | 8 |
| `profit-roman` fasal ka munafa kaise hisab karein | roman_ur | `enterprise budget\|total income.{0,60}variable cost\|profitability of an enterprise` | `zz-fao-farm-business-school-2011` 68, 147, 148, 161, 265, 266, 273, 274 | 8 |
| `records-en` keeping farm records of costs and income | en | `record.?keeping\|farm records\|keep(ing)? records` | `zz-fao-farm-business-school-2011` 8, 139, 140, 141, 142, 143, 144, 145, 148, 149, 152, 154, 155, 156, 159, 162, 165, 166, 167, 168, 169, 171, 250, 259, 260 | 25 |
| `grain-drying-en` safe moisture content for drying grain before storage | en | `safe moisture\|moisture content.{0,60}(storage\|safe\|%)\|(drying\|dried).{0,60}moisture` | `pk-wheat-post-harvest-1999` 28, 29, 35, 47 | 4 |
| `zero-till-en` benefits of zero tillage and keeping crop residue | en | `zero.?till\|no.?till` | `in-bisa-conservation-agriculture-2020` 18, 26, 29, 32, 36, 37, 39, 40, 43, 48, 59, 60, 62, 63, 69, 76, 86, 89, 100, 103, 105, 106, 113, 114, 115 ... (+31) | 56 |
| `happy-seeder-en` sowing wheat into rice residue with a happy seeder | en | `happy seeder` | `in-bisa-conservation-agriculture-2020` 43, 65, 69, 84, 106, 107, 110, 113, 116, 127, 128, 136, 137, 139, 176, 256, 503, 536 | 18 |
| `agro-wheat-temp-en` What temperature and weather does wheat need? | en | `Wheat \(` | `zz-agro-crop-requirements` 1 | 1 |
| `agro-cotton-zone-en` Which areas of Pakistan are best for growing cotton? | en | `Where Cotton` | `pk-agro-zones` 27 | 1 |
| `agro-cotton-zone-roman` kapas ke liye kaunsa ilaqa acha hai | roman_ur | `Where Cotton` | `pk-agro-zones` 27 | 1 |
| `agro-after-rice-en` What crop should I sow after rice? | en | `rotation after Rice` | `pk-agro-rotation` 1, 2 | 2 |
| `agro-cotton-sindh-en` When is cotton sown in Sindh? | en | `Cotton \(` | `pk-agro-crop-calendar` 13 | 1 |
| `agro-sugarcane-water-en` How much water does sugarcane need in a season? | en | `Sugarcane \(.{0,200}Water\|sugarcane` | `zz-fao-irrigation-crop-water-2002` 125, 180, 261, 264, 270, 271; `zz-agro-crop-requirements` 6 | 7 |
| `agro-saline-en` Which crop can I grow on saline soil where wheat fails? | en | `salinity tolerance\|saline patches` | `zz-agro-crop-requirements` 19 | 1 |
| `agro-maize-harvest-kp-en` When is maize harvested in Khyber Pakhtunkhwa? | en | `Maize` | `pk-agro-crop-calendar` 2 | 1 |
| `agro-faisalabad-zone-en` Which crops suit the Faisalabad area? | en | `Districts.{0,200}Faisalabad` | `pk-agro-zones` 4, 16, 18 | 3 |
| `agro-potato-temp-roman` aalu ko kitna garam mausam chahiye | roman_ur | `Potato \(` | `zz-agro-crop-requirements` 13 | 1 |
