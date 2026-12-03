# Assistant answer samples (Gate 2)

32 real questions through the full new pipeline (plan v2): English twins of all Urdu passages, title/crop/heading
index, the v2 rewrite, soft crop preference, decomposition for broad questions and the number check - on the
evaluation schema `assistant_kb_pivot`, branch `assistant-english-pivot`. Rewrites by Groq `openai/gpt-oss-120b`
(to save Gemini quota), answers by Gemini `gemini-3.5-flash-lite`. Each verdict was checked by hand against the
cited passages.

**Result: 26 good, 3 partial, 3 failed** (12 hard English questions, 10 Urdu, 10 Roman Urdu).

| # | Lang | Question | Verdict | Note |
|---|---|---|---|---|
| 1 | en | Give me a complete step-by-step guide to growing wheat in Punjab, with the important dates to remember. | **good** | Full guide from the wheat plan; also cites two unrelated passages (sugarcane calendar, pest-warning report). |
| 2 | en | How much urea and DAP should I apply to wheat on weak soil? | **good** | 2 bags DAP + 2 bags urea per acre on weak irrigated soil - matches the plan (p. 13). |
| 3 | en | When should I irrigate wheat that I sowed after rice? | **good** | 35-45 / 80-90 / 125-130 days after sowing - matches the plan (p. 17). |
| 4 | en | Which wheat varieties are recommended for rainfed areas? | **good** | All 7 rainfed varieties, as in the plan (p. 4). |
| 5 | en | What temperature does wheat need, and what happens if it gets too hot? | **good** | Temperature limits correct (FAO); does not say that heat at grain filling cuts yield. |
| 6 | en | Which areas of Pakistan are best for growing cotton? | **good** | Zones and provinces correct. |
| 7 | en | What crop should I grow after rice? | **partial** | Data gap, not a fault: the rotation data only says 'not rice after rice'. |
| 8 | en | When is cotton sown in Sindh? | **good** | Mid-March to early May (PMD crop calendar). |
| 9 | en | How do I protect my wheat from aphids? | **good** | Mustard/canola rows every 100 ft and the plan's non-chemical measures. |
| 10 | en | tell me about this crop what should i use on this | **FAILED** | Bug: the number check removed every sentence with a figure and left only the introduction. |
| 11 | en | Which crop can I grow on saline soil where wheat does not do well? | **FAILED** | Regression: the soft crop preference keeps only wheat and untagged passages, so the barley passage (the answer) is filtered out. The old pipeline answered 'barley'. |
| 12 | en | When should sugarcane be planted in autumn and in spring, and what seed rate should I use? | **good** | Spring 15 Feb - 31 Mar, autumn Sept-Oct, 60,000 buds per acre and three seed-rate methods - from the newly translated sugarcane calendar. |
| 13 | ur | گندم کی کاشت کا بہترین وقت اور شرح بیج کیا ہے؟ | **good** | Sowing windows and seed rates as in the wheat plan. |
| 14 | ur | کپاس میں گلابی سنڈی کا تدارک کیسے کریں؟ | **good** | Pheromone traps, PB rope, Trichogramma cards and ETL from the cotton plan. (The rewrite mistranslated گلابی سنڈی as 'pink sandfly'.) |
| 15 | ur | دھان کی پنیری کب منتقل کریں؟ | **partial** | Gives only Sindh and KP from the crop calendar; the Punjab plan's transplanting time is missing. |
| 16 | ur | آلو کی فصل کو کتنی کھاد ڈالیں؟ | **good** | The plan's three fertilizer schedules for medium soil. |
| 17 | ur | کماد کی کاشت کب کریں؟ | **FAILED** | The rewrite turned کماد (sugarcane) into 'maize'; the answer then declined. |
| 18 | ur | مونگ پھلی کی کاشت کا طریقہ کیا ہے؟ | **good** | Row and plant spacing, seed depth, ridge sowing - groundnut zarat-nama (newly translated). |
| 19 | ur | ٹماٹر کی پنیری کب لگائیں؟ | **good** | Provincial calendar plus the plan's nursery windows. |
| 20 | ur | مکئی کی بہاریہ کاشت کا وقت کیا ہے؟ | **good** | Late January to end of February, from both maize plans. (Safety line added though no spray is mentioned.) |
| 21 | ur | چنے کی فصل کو جھلساؤ سے کیسے بچائیں؟ | **good** | Gram blight measures from the gram plan. (Rewrite said 'scorching'.) |
| 22 | ur | بھنڈی کی کاشت کب کریں؟ | **good** | Mid-Feb to March and mid-June to mid-July - summer vegetables (newly translated). |
| 23 | roman_ur | gandum ko kitni dafa pani dena chahiye | **good** | Irrigation schedules by previous crop; the number check removed one sentence (a false alarm on '2023-2024'). |
| 24 | roman_ur | kapas mein safed makhi ka ilaj kya hai | **good** | Yellow sticky traps, chrysoperla cards, weed hosts - cotton plan. |
| 25 | roman_ur | chawal ki paneeri kab lagani hai | **good** | Coarse 20 May - 7 June, basmati 7-25 June - rice plan. |
| 26 | roman_ur | aloo ki fasal mein khad kitni dalen | **good** | The plan's potato fertilizer schedules, in bags. |
| 27 | roman_ur | ganne ki kasht ka sahi waqt kya hai | **partial** | Vague: says spring is preferred but omits the sowing windows the calendar gives. |
| 28 | roman_ur | makai mein fall armyworm ka ilaj | **good** | Scouting and the plan's insecticides with doses per acre. |
| 29 | roman_ur | masoor ki kasht kab karen | **good** | Sowing windows by district and rainfed/irrigated - lentil plans. |
| 30 | roman_ur | sarson ki kasht ka tareeqa batayen | **good** | 1-20 October irrigated, rainfed after rain up to 15 Nov - brassica leaflet (newly translated). |
| 31 | roman_ur | bajra kab kasht karna chahiye | **good** | Fodder Mar-May, seed July, by region - pearl millet leaflet (the rewrite said 'sorghum', the question's own crop word saved it). |
| 32 | roman_ur | gandum ki mukammal kasht ka tareeqa aur tareekhein batayen | **good** | Varieties and sowing methods from the wheat plan. |

## The answers

### 1. Give me a complete step-by-step guide to growing wheat in Punjab, with the important dates to remember.

*en · rewrite: "wheat growing guide Punjab important dates" (crop: wheat) · model: gemini:gemini-3.5-flash-lite · 46.7 s · verdict: **good***

Here is the complete step-by-step guide to growing wheat in Punjab, based on the approved official recommendations:

1. **Recommended Varieties**
For irrigated areas, the recommended wheat varieties from the Production plan for wheat 2023-24 (Agriculture Department Punjab) are Urooj-22, Nishan-21, Dilkash-20, Subhani-21, MH-21, Durum-2021, Sadiq-21, Nawab-21, NARC Super, Rehbar-21, Akbar-19, Bhakkar Star-19, Ghazi-19, Fakhar-e-Bhakkar-17, Anaj-17, Ujala-16, Zincol-16, Borlaug-16, Johar-16, and Faisalabad-2008 [1]. For rainfed (barani) areas, the approved varieties are Urooj-22, Nishan-21, MA-21, Markaz-19, Barani-17, Fateh Jang-16, and Pakistan-13 [1]. Note that Sadiq-21 and Nawab-21 suit south Punjab best, and Durum-2021 is a durum wheat for industrial use [1]. Faisalabad-2008 and Pakistan-13 are susceptible to rust, so grow them on a small area only [1]. Akbar-19, Nawab-21, and Zincol-16 are relatively rich in zinc [1].

2. **Sowing Time and Dates**
According to the provincial crop calendar (season: rabi), wheat in Punjab is sown from mid-October to early December [2]. 

3. **Seed Rate**
According to the Production plan for wheat 2023-24 (Agriculture Department Punjab), keep the seed rate at 40 to 45 kg per acre for sowing from 1 November to 20 November, and 50 kg per acre for sowing from 21 November to 10 December [3]. Ensure the germination rate is more than 85 percent [3].

4. **Land Preparation and Sowing Methods**
For irrigated areas, prepare the land well by ploughing 2–3 times in loamy fields to destroy weeds and make nutrients available [4]. Divide fields into small plots before rauni [4]. In the daab method, plough early in the morning and plank 2–3 times after rauni when the soil reaches vatar condition [4]. For sailaba areas, level the land, plough deep, and finish by ploughing twice in heavy/loamy soil or once in light/sandy soil followed by planking [4].

5. **Fertilizer Application**
Use fertilizers by getting your soil analyzed from the laboratory present in your district, keeping in view soil fertility, salinity, available water, cropping intensity, and the previous crop, as detailed in the Production plan for wheat 2023-24 (Agriculture Department Punjab) [5].

6. **Irrigation at Critical Stages**
According to the Agriculture Department Government of Punjab (2025), irrigate the crop at these critical stages:
- For wheat sown after cotton, maize, and sugarcane: give the first irrigation 20 to 25 days after sowing, the second irrigation at booting (gobh) 80 to 90 days after sowing, and the third irrigation at the milky stage 125 to 130 days after sowing [6].
- For wheat sown after paddy: give the first irrigation 35 to 45 days after sowing, the second 80 to 90 days after sowing, and the third after 125 to 130 days [6].
- For late-sown wheat: give the first irrigation 25 to 30 days after sowing, the second 70 to 80 days after sowing, and the third after 110 to 115 days [6].

7. **Weed Control and Pests**
For weed management, rotate crops and grow berseem in wheat fields every 2–3 years, run a harrow twice after the first irrigation when the soil is workable, or hoe by hand on small areas; use only registered herbicides at the label dose [7]. For aphid prevention, grow two rows of mustard or canola every 100 feet across the field [7]. Pest alerts for wheat rust should be monitored for timely management [8].

8. **Harvesting and Storage**
Harvest when the crop is fully ripe, arranging labor, threshing equipment, and tarpaulins beforehand, and stop harvesting in rain [7]. Tie small bundles with ears one way, keep threshing heaps small on high ground with a drainage ditch around them, and check machines to prevent grain loss [7]. Burning crop residue is strictly banned [7]. Clean stores and spray or fumigate them against insects before storing grain [7].

For any further assistance, contact the Agriculture Helpline at 0800-17000 (Monday to Saturday, 8:00 AM to 8:00 PM) [6] or your local agriculture extension office.

Sources: [1] Key facts from the Punjab production plans (English summary); [2] Crop calendar of Pakistan by province (sowing and harvest windows); [3] Production plan for wheat 2023-24, p. 7 (translated from Urdu); [4] Production plan for wheat 2023-24, p. 10 (translated from Urdu); [5] Production plan for wheat 2023-24, p. 12 (translated from Urdu); [6] Zarat Nama: sugarcane - timely sowing, full yield, p. 37 (translated from Urdu); [7] Key facts from the Punjab production plans (English summary); [8] Annual report 2024-25: Pest Warning and Quality Control of Pesticides, Punjab, p. 8

### 2. How much urea and DAP should I apply to wheat on weak soil?

*en · rewrite: "wheat fertilizer urea DAP application rate weak soil" (crop: wheat) · model: gemini:gemini-3.5-flash-lite · 3.9 s · verdict: **good***

For wheat on weak soil in irrigated areas, apply:

1. **2 bags of DAP** per acre [4].
2. **2 bags of urea** per acre [4].

*(Source: Production plan for wheat 2023-24, Agriculture Department Punjab, recommendations of the Soil Fertility Research Institute, Lahore) [1, 2, 4].*

Warnings: Some results are international guides (FAO, WHO): use them for general principles. Varieties, sowing dates and fertilizer or pesticide rates should come from the Pakistani results; where none is given, say so.

Sources: [4] Production plan for wheat 2023-24, p. 13 (translated from Urdu); [1] Production plan for wheat 2023-24, p. 14 (translated from Urdu); [2] Key facts from the Punjab production plans (English summary)

### 3. When should I irrigate wheat that I sowed after rice?

*en · rewrite: "wheat irrigation timing after rice" (crop: wheat) · model: gemini:gemini-3.5-flash-lite · 5.3 s · verdict: **good***

For wheat sown after rice (paddy), follow this irrigation schedule from the *Production plan for wheat 2023-24* [1, 2, 4]:

1. **First irrigation:** 35 to 45 days after sowing [1, 2, 4]. (Irrigate a bit late because paddy stubble has more vatar, keeping the soil soft and roots growing [1]).
2. **Second irrigation:** 80 to 90 days after sowing [1, 2, 4].
3. **Third irrigation:** 125 to 130 days after sowing (milky stage) [1, 2, 4].

For further guidance, contact the Agriculture Department Punjab helpline at **0800-17000** [2] or your local agriculture extension office.

Sources: [1] Production plan for wheat 2023-24, p. 17 (translated from Urdu); [2] Zarat Nama: sugarcane - timely sowing, full yield, p. 37 (translated from Urdu); [4] Key facts from the Punjab production plans (English summary)

### 4. Which wheat varieties are recommended for rainfed areas?

*en · rewrite: "wheat varieties recommended for rainfed areas" (crop: wheat) · model: gemini:gemini-3.5-flash-lite · 4.6 s · verdict: **good***

The recommended wheat varieties for rainfed (barani) areas are:
1. Urooj-22 [1, 3]
2. Nishan-21 [1, 3]
3. MA-21 [1, 3]
4. Markaz-19 [1, 3]
5. Barani-17 [1, 3]
6. Fateh Jang-16 [1, 3]
7. Pakistan-13 [1, 3]

Source: Production plan for wheat 2023-24 (2023-24) [1] and Production plan for wheat 2023-24, Agriculture Department Punjab, pp. 3-4 [3].

Sources: [1] Production plan for wheat 2023-24, p. 4 (translated from Urdu); [3] Key facts from the Punjab production plans (English summary)

### 5. What temperature does wheat need, and what happens if it gets too hot?

*en · rewrite: "wheat temperature requirement and effect of high temperature" (crop: wheat) · model: gemini:gemini-3.5-flash-lite · 12.8 s · verdict: **good***

As Cropsify farm assistant, here is the information regarding wheat temperature requirements based on FAO Irrigation and Drainage Paper 56 (typical values for the plains of Pakistan):

1. Wheat grows best at 15-25 °C [1].
2. Growth stops below 4 °C [1].
3. The crop is damaged below 3 °C or above 35 °C [1].

If you need further details, please contact your local agriculture extension office or the agriculture helpline at 0800-17000.

Warnings: Some results are international guides (FAO, WHO): use them for general principles. Varieties, sowing dates and fertilizer or pesticide rates should come from the Pakistani results; where none is given, say so.

Sources: [1] Crop climate, water and soil requirements (FAO-56 reference values)

### 6. Which areas of Pakistan are best for growing cotton?

*en · rewrite: "best areas in Pakistan for growing cotton" (crop: cotton) · model: gemini:gemini-3.5-flash-lite · 29.6 s · verdict: **good***

Here are the best areas for growing cotton in Pakistan:

1. **Main growing areas:** Indus Delta (AEZ-I), Southern Irrigated Plain (AEZ-II), Northern Irrigated Plain (AEZ-IV), Arid irrigated (PB-II), Cotton-sugarcane (PB-III), Semi-desert irrigated (PB-V), and Cotton mix cropping (PB-VII) [1]. 
2. **Also suitable:** Rod-i-Kohi (PB-IV) and Mix cropping (PB-VI) [1].
3. **Provincial regions:** Punjab (where approximately 70 percent of total domestic production is produced) [5], Sindh, Khyber Pakhtunkhwa, and Balochistan [2].

Source: Cropsify zone-crop suitability screen, built from the PARC and Punjab agro-ecological zones and FAO crop needs (2019) [1]; Pakistan Meteorological Department, National Agromet Centre seasonal crop calendars [2]; Production Plan Cotton 2024, Agriculture Department Government of Punjab [5].

Sources: [1] Agro-ecological zones of Pakistan and Punjab, and the crops each suits; [5] Production plan for cotton, p. 1 (translated from Urdu); [2] Crop calendar of Pakistan by province (sowing and harvest windows)

### 7. What crop should I grow after rice?

*en · rewrite: "crop rotation after rice" (crop: None) · model: gemini:gemini-3.5-flash-lite · 25.9 s · verdict: **partial***

1. Do not follow Rice (Basmati, fine) or Rice (coarse / IRRI type) with Rice (Basmati, fine) or Rice (coarse / IRRI type) straight after rice, with no rabi crop between, because it keeps the soil puddled and carries stem borer and blast into the next crop (Cropsify starter rules, not yet verified) [1, 2].
2. NOT VERIFIED: these are Cropsify starter rotation rules, not yet checked against PARC crop-rotation guidance [1, 2].

Warnings: Some results are international guides (FAO, WHO): use them for general principles. Varieties, sowing dates and fertilizer or pesticide rates should come from the Pakistani results; where none is given, say so.

Sources: [1] Crop rotation rules (Cropsify starter rules, not yet verified); [2] Crop rotation rules (Cropsify starter rules, not yet verified)

### 8. When is cotton sown in Sindh?

*en · rewrite: "cotton sowing time Sindh" (crop: cotton) · model: gemini:gemini-3.5-flash-lite · 27.5 s · verdict: **good***

1. In Sindh, cotton sowing is done from mid-March to early May [1].

Sources: [1] Crop calendar of Pakistan by province (sowing and harvest windows)

### 9. How do I protect my wheat from aphids?

*en · rewrite: "wheat aphid control" (crop: wheat) · model: gemini:gemini-3.5-flash-lite · 11.9 s · verdict: **good***

To protect your wheat from aphids, follow these steps according to the *Production plan for wheat 2023-24*:

1. **Plant mustard or canola:** Sow 2 lines of mustard or canola at a distance of 100 feet in the wheat field. Beneficial insects appear on mustard first, control the aphid population, and provide extra income [1, 3, 4].
2. **Promote cultural practices:** Promote timely sowing and ensure the balanced use of fertilizers to reduce aphid attacks [1]. 
3. **Control biologically:** Conserve beneficial insects such as ladybird beetles, chrysopa, spiders, syrphid flies, and parasitic insects [1].
4. **Use water spray:** In case of a severe attack, spray water with pressure [1].

Safety: wear gloves, a mask and full clothing when spraying, follow the label, and keep children and animals away. Agriculture helpline: 0800-17000.

Sources: [1] Production plan for wheat 2023-24, p. 20 (translated from Urdu); [3] Key facts from the Punjab production plans (English summary); [4] Production plan for wheat 2023-24, p. 22 (translated from Urdu)

### 10. tell me about this crop what should i use on this

*en · rewrite: "wheat fertilizer recommendations" (crop: wheat) · model: gemini:gemini-3.5-flash-lite · 24.4 s · verdict: **FAILED***

Since the crop is healthy, here is general care from the passages:

Warnings: Some figures in this answer could not be found in its sources and were left out; check doses and dates with the sources or the helpline. / This answer did not cite the knowledge base; treat it with care.

### 11. Which crop can I grow on saline soil where wheat does not do well?

*en · rewrite: "crops suitable for saline soil where wheat fails" (crop: None) · model: gemini:gemini-3.5-flash-lite · 8.4 s · verdict: **FAILED***

The provided passages do not state which alternative crop can be grown on saline soils where wheat does not do well. 

For guidance on suitable crops for your specific saline soil, please contact the agriculture helpline at **0800-17000** or your local agriculture extension office.

Warnings: Some results are international guides (FAO, WHO): use them for general principles. Varieties, sowing dates and fertilizer or pesticide rates should come from the Pakistani results; where none is given, say so. / This answer did not cite the knowledge base; treat it with care.

### 12. When should sugarcane be planted in autumn and in spring, and what seed rate should I use?

*en · rewrite: "sugarcane planting time autumn spring seed rate" (crop: sugarcane) · model: gemini:gemini-3.5-flash-lite · 6.0 s · verdict: **good***

Here is the planting schedule and seed rate for sugarcane based on the Agriculture Department Punjab production plan (2025-01-15) and provincial crop calendars:

**Sowing Times (Provinces):**
*   **Spring planting:** February to March (Punjab, Sindh, and Khyber Pakhtunkhwa) [2]. Specifically, spring sowing is from 15 February to 31 March, though this can be altered due to climate change [1].
*   **Autumn planting:** September to October (Punjab and Sindh) [2].

**Seed Rate (per acre):**
To cultivate sugarcane, 60 thousand buds per acre are needed [1]. This is obtained from the following seed rates:
1.  **By weight of cane:** About 100 to 120 maunds per acre [1].
2.  **By area:** 12 to 16 marla per acre [1].
3.  **By number of setts:** 20 thousand setts with 3 buds, or 30 thousand setts with 2 buds per acre [1].

Sources: [2] Crop calendar of Pakistan by province (sowing and harvest windows); [1] Zarat Nama: sugarcane - timely sowing, full yield, p. 6 (translated from Urdu)

### 13. گندم کی کاشت کا بہترین وقت اور شرح بیج کیا ہے؟

*ur · rewrite: "wheat sowing time and seed rate" (crop: wheat) · model: gemini:gemini-3.5-flash-lite · 21.3 s · verdict: **good***

فصلِ گندم کی کاشت اور شرحِ بیج کے لیے پروڈکشن پلان برائے گندم 2023-24 کے مطابق درج ذیل ہدایات پر عمل کریں:

**گندم کا بہترین وقتِ کاشت:**
1. **آبپاش علاقہ جات:** بہترین وقت یکم تا 20 نومبر ہے، تاہم 30 نومبر تک کاشت کی جا سکتی ہے [2]۔
2. **بارانی علاقہ جات:** سفارش کردہ وقت 15 اکتوبر تا 15 نومبر ہے [2]۔
3. مخصوص اقسام جیسے فخر بھکر-17 کو 25 اکتوبر تا 15 نومبر، نشان-21 کو یکم نومبر تا 30 نومبر اور بھکر سٹار-19 کو 10 نومبر تا 10 دسمبر تک کاشت کریں [2]۔

**شرحِ بیج (بشرطیکہ اُگاؤ 85 فیصد سے زیادہ ہو):**
1. **یکم نومبر تا 20 نومبر:** 40 تا 45 کلوگرام فی ایکڑ [1]۔
2. **21 نومبر تا 10 دسمبر:** 50 کلوگرام فی ایکڑ [1]۔

Sources: [2] Production plan for wheat 2023-24, p. 6; [1] Production plan for wheat 2023-24, p. 7

### 14. کپاس میں گلابی سنڈی کا تدارک کیسے کریں؟

*ur · rewrite: "cotton pink sandfly control" (crop: cotton) · model: gemini:gemini-3.5-flash-lite · 9.6 s · verdict: **good***

کپاس میں گلابی سنڈی کا تدارک درج ذیل طریقوں سے کریں:

1. جنسی پھندے اور ڈیلٹا ٹرایپ: اپریل سے نومبر تک 8 جنسی پھندے یا ڈیلٹا ٹرایپ فی ایکڑ لگائیں اور کیپسول ہر 15 دن کے بعد تبدیل کریں [1]۔
2. پی بی روپ: اگر کپاس کا رقبہ 50 ایکڑ سے زیادہ ہو تو پی بی روپ کا استعمال گلابی سنڈی کے تدارک کے لئے مفید ثابت ہوتا ہے [1]۔
3. ٹرائیکوگراما کارڈ: کپاس کے لئے 10 تا 15 کارڈز فی ایکڑ کافی ہوتے ہیں، اور ان کارڈز کو ہر سات دن کے وقفہ سے فصل پر استعمال کرنا چاہیے [3]۔
4. معاشی نقصان کی حد (ETL) اور زہر کا سپرے: اگست میں 5 سنڈیاں فی 100 نرم ٹینڈے یا 10 فیصد نقصان؛ ستمبر میں 5 فیصد نقصان ہے [4]۔ سفارش کردہ زہریں لیمبڈا سائی ہیلوتھرین 2.5 EC بحساب 330 ملی لٹر یا بائی فینتھرین 10 EC بحساب 250 ملی لٹر یا کلورینٹرانیلی پرول 200 SC بحساب 50 ملی لٹر یا سپینٹورام 120 SC بحساب 80 ملی لٹر فی ایکڑ سپرے کریں [4] (ماخذ: کپاس کی پیداوار کی منصوبہ بندی)۔

احتیاط: سپرے کرتے وقت دستانے، ماسک اور پورا لباس پہنیں، لیبل کی ہدایات پر عمل کریں اور بچوں اور جانوروں کو دور رکھیں۔ زرعی ہیلپ لائن: 0800-17000

Sources: [1] Production plan for cotton, p. 41; [3] Production plan for cotton, p. 42; [4] Production plan for cotton, p. 36

### 15. دھان کی پنیری کب منتقل کریں؟

*ur · rewrite: "when to transplant rice seedlings" (crop: rice_basmati) · model: gemini:gemini-3.5-flash-lite · 13.2 s · verdict: **partial***

کسلائی اور صوبے کے لحاظ سے دھان (موٹا چاول) کی پنیری منتقل کرنے کا وقت درج ذیل ہے (موسم: خریف، پاکستان میٹرولوجیکل ڈیپارٹمنٹ اور صوبائی زراعت محکمے):

1. سندھ: پنیری کی منتقلی جون سے جولائی میں کریں [6]۔
2. خیبر پختونخوا: پنیری کی منتقلی جون سے جولائی میں کریں [6]۔

Sources: [6] Crop calendar of Pakistan by province (sowing and harvest windows)

### 16. آلو کی فصل کو کتنی کھاد ڈالیں؟

*ur · rewrite: "potato fertilizer amount" (crop: potato) · model: gemini:gemini-3.5-flash-lite · 27.1 s · verdict: **good***

آلو کی فصل کے لیے اوسط زرخیزی والی زمین میں کھاد کی سفارشات (پیداوار پلان برائے آلو 2023-24) کے مطابق درج ذیل ہیں:

1. **پہلا طریقہ:** سوا دو بوری ڈی اے پی + دو بوری ایس او پی + ڈیڑھ بوری یوریا بوائی کے وقت، ایک بوری یوریا اگاؤ کے 30 دن بعد، اور ایک بوری یوریا اگاؤ کے 60 دن بعد [2]۔
2. **دوسرا طریقہ:** سوا دو بوری ڈی اے پی + دو بوری ایس او پی + اڑھائی بوری کیلشیم امونیم نائٹریٹ بوائی کے وقت، دو بوری کیلشیم امونیم نائٹریٹ اگاؤ کے 30 دن بعد، اور دو بوری کیلشیم امونیم نائٹریٹ اگاؤ کے 60 دن بعد [2]۔
3. **تیسرا طریقہ:** پانچ بوری نائٹروفاس + دو بوری ایس او پی بوائی کے وقت، ڈیڑھ بوری کیلشیم امونیم نائٹریٹ اگاؤ کے 30 دن بعد، اور دو بوری کیلشیم امونیم نائٹریٹ اگاؤ کے 60 دن بعد [2]۔

**نوٹ:** پوٹاش کے لیے ترجیحاً ایس او پی استعمال کریں۔ زنک سلفیٹ 21 فیصد یا زنک سلفیٹ 33 فیصد بحساب 6 کلوگرام فی ایکڑ بوقت بوائی استعمال کریں۔ اگر گوبر کی کھاد نہ ڈالی ہو تو عناصر صغیرہ (فیرس سلفیٹ بحساب 10 کلوگرام، مینگنیز سلفیٹ بحساب 4 کلوگرام اور بورک ایسڈ بحساب 2 کلوگرام فی ایکڑ) ڈالیں [1]۔ کھاد کی مطلوبہ مقدار کے لیے زمین کا تجزیہ ضرور کروائیں [2]۔

احتیاط: سپرے کرتے وقت دستانے، ماسک اور پورا لباس پہنیں، لیبل کی ہدایات پر عمل کریں اور بچوں اور جانوروں کو دور رکھیں۔ زرعی ہیلپ لائن: 0800-17000

Warnings: Some results are international guides (FAO, WHO): use them for general principles. Varieties, sowing dates and fertilizer or pesticide rates should come from the Pakistani results; where none is given, say so.

Sources: [2] Production plan for potato 2023-24, p. 6; [1] Production plan for potato 2023-24, p. 7

### 17. کماد کی کاشت کب کریں؟

*ur · rewrite: "maize sowing time" (crop: maize) · model: gemini:gemini-3.5-flash-lite · 11.3 s · verdict: **FAILED***

معلومات کے لیے براہ کرم مقامی زراعت توسیع دفتر سے رابطہ کریں یا زراعت ہیلپ لائن 0800-17000 پر کال کریں۔

Warnings: This answer did not cite the knowledge base; treat it with care.

### 18. مونگ پھلی کی کاشت کا طریقہ کیا ہے؟

*ur · rewrite: "groundnut cultivation method" (crop: groundnut) · model: gemini:gemini-3.5-flash-lite · 37.3 s · verdict: **good***

cropsify فارم اسسٹنٹ میں خوش آمدید۔ آپ کی رہنمائی کے لیے زارات نامہ (2023) کی ہدایات درج ذیل ہیں:

1. **طریقہ کاشت**: مونگ پھلی کی کاشت بذریعہ پور یا ڈرل قطاروں میں کریں۔ قطاروں کا باہمی فاصلہ ڈیڑھ (1.5) فٹ جبکہ پودوں کا باہمی فاصلہ 6 تا 8 انچ رکھیں۔ یاد رہے کہ بیج کی گہرائی 2 تا 3 انچ ہونی چاہیے [2]۔ بذریعہ چھٹہ ہرگز کاشت نہ کریں [2]۔

2. **وٹوں پر کاشت**: پیر مہر علی شاہ بارانی زرعی یونیورسٹی راولپنڈی کی حالیہ تحقیق کے مطابق اڑھائی فٹ کی وٹوں (Raised Bed) کے دونوں طرف مونگ پھلی کاشت کرنے سے پیداوار میں خاطر خواہ اضافہ کیا جا سکتا ہے [2]۔

Warnings: Some results are international guides (FAO, WHO): use them for general principles. Varieties, sowing dates and fertilizer or pesticide rates should come from the Pakistani results; where none is given, say so.

Sources: [2] Zarat Nama: groundnut - raise yield, earn profit, p. 7

### 19. ٹماٹر کی پنیری کب لگائیں؟

*ur · rewrite: "tomato transplant timing" (crop: tomato) · model: gemini:gemini-3.5-flash-lite · 12.1 s · verdict: **good***

ٹماٹر کی پنیری کی کاشت کا وقت صوبے کے لحاظ سے درج ذیل ہے (پاکستان میں صوبہ وار فصل کا کلینڈر، دونوں سیزن، [5]):

1. **پنجاب:** ستمبر سے اکتوبر [5]۔
2. **سندھ:** ستمبر سے اکتوبر [5]۔
3. **خیبر پختونخوا:** نومبر سے دسمبر [5]۔
4. **بلوچستان (گرم میدانی علاقے):** ستمبر سے اکتوبر [5]۔
5. **بلوچستان (سرد/پہاڑی علاقے):** مارچ سے اپریل [5]۔

مزید برآں، پروڈکشن پلان برائے ٹماٹر 2022-23 کے مطابق اقسام اور سیزن کے لحاظ سے نرسری کی کاشت کے اوقات درج ذیل ہیں [2]:
* موسم خزاں (پوٹھوہار، کٹھہ سگرال): 15 جولائی تا 15 ستمبر [2]۔
* موسم خزاں میں اگیتی کاشت (بیل نما ہائبرڈ اقسام): 15 اگست تا 15 ستمبر [2]۔
* میدانی علاقوں کے لیے لمبے قد والی اقسام بغیر ٹنل: 15 اگست تا 31 اگست [2]۔
* کھلے کھیت میں اگیتی کاشت (چھوٹے قد والی اقسام): یکم اکتوبر تا 15 اکتوبر / 15 اکتوبر تا 31 اکتوبر [2]۔
* پچھیتی کاشت (چھوٹے قد والی اقسام): یکم دسمبر تا 15 دسمبر [2]۔

Sources: [5] Crop calendar of Pakistan by province (sowing and harvest windows); [2] Production plan for tomato 2022-23, p. 4

### 20. مکئی کی بہاریہ کاشت کا وقت کیا ہے؟

*ur · rewrite: "maize sowing time spring" (crop: maize) · model: gemini:gemini-3.5-flash-lite · 24.9 s · verdict: **good***

مکئی کی بہاریہ کاشت کے لیے درج ذیل معلومات ہیں:

1. بہاریہ فصل کے لئے بہترین وقت کاشت جنوری کے آخری عشرہ سے لے کر فروری کے آخر تک ہے [1]۔
2. ایک اور حوالے کے مطابق بہاریہ فصل کا وقت آخر جنوری تا 28 فروری ہے [2]۔

*(یہ معلومات پروڈکشن پلان فار میز 2023-24 اور پروڈکشن پلان فار میز، ایڈیشن 2023-24 سے لی گئی ہیں)*

احتیاط: سپرے کرتے وقت دستانے، ماسک اور پورا لباس پہنیں، لیبل کی ہدایات پر عمل کریں اور بچوں اور جانوروں کو دور رکھیں۔ زرعی ہیلپ لائن: 0800-17000

Sources: [1] Production plan for maize 2023-24, p. 5; [2] Production plan for maize (hybrid and open-pollinated varieties), p. 4

### 21. چنے کی فصل کو جھلساؤ سے کیسے بچائیں؟

*ur · rewrite: "how to protect chickpea crop from scorching" (crop: chickpea) · model: gemini:gemini-3.5-flash-lite · 13.3 s · verdict: **good***

چنے کی فصل کو جھلساؤ (Gram Blight) سے بچانے کے لیے پروڈکشن پلان فار گرام (چکپی) 2023-24 (2023-24) کے مطابق یہ اقدامات کریں:

1. بیماری کے خلاف قوت مدافعت رکھنے والی اقسام کاشت کریں [1]۔
2. فصل کی گہائی کے بعد چنے کا بھوسہ کھیت میں نہ رہنے دیں؛ یہ عمل برسات کی بارشوں سے پہلے کر لینا ضروری ہے [1]۔
3. صحت مند بیج استعمال کریں اور بوائی سے پہلے بیج کو سفارش کردہ پھپھوندی کش زہر لگائیں [1]۔
4. کھیت میں جونہی بیماری کا حملہ نظر آئے، متاثرہ پودوں کو فوری اکھاڑ کر غیر کاشت کھیت میں دبا دیں [1]۔
5. کٹائی کے بعد کھیت میں گہرا ہل چلائیں تاکہ جراثیم زمین میں دب جائیں [1]۔
6. ٹیبوکونازول بحساب ایک گرام فی لٹر پانی یا ڈائی فینو کونازول بحساب 1.25 ملی لٹر فی لٹر پانی سپرے کریں [1]۔

احتیاط: سپرے کرتے وقت دستانے، ماسک اور پورا لباس پہنیں، لیبل کی ہدایات پر عمل کریں اور بچوں اور جانوروں کو دور رکھیں۔ زرعی ہیلپ لائن: 0800-17000

Sources: [1] Production plan for gram (chickpea) 2023-24, p. 10

### 22. بھنڈی کی کاشت کب کریں؟

*ur · rewrite: "okra sowing time" (crop: None) · model: gemini:gemini-3.5-flash-lite · 8.1 s · verdict: **good***

بھنڈی توری کی کاشت کے لیے درج ذیل اوقات موزوں ہیں (پروڈکشن پلان فار سمر ویجیٹیبلز 2024، 2024) [1]:

1. پہلی فصل: وسط فروری تا مارچ [1]۔
2. دوسری فصل: وسط جون تا وسط جولائی [1]۔

Sources: [1] Production plan for summer vegetables 2024, p. 19

### 23. gandum ko kitni dafa pani dena chahiye

*roman_ur · rewrite: "wheat irrigation frequency" (crop: wheat) · model: gemini:gemini-3.5-flash-lite · 25.2 s · verdict: **good***

Gandum ko paani dene ka tareeqa fasal ke pichhli fasal ke mutabiq hai (Production Plan for Wheat 2023-24):

1. **Cotton, maize, aur sugarcane ke baad:** 
   - Pehla paani: Tillering ke waqt yani sowing ke 20-25 din baad [2].
   - Doosra paani: 80-90 din baad (booting ke waqt) [2].
   - Teesra paani: Shuruat mein grain formation, yani 125-130 din baad (milky stage) [2].

2. **Paddy ke baad:**
   - Pehla paani: 35-45 din baad [3].
   - Doosra paani: 80-90 din baad (booting stage par) [3].
   - Teesra paani: Grain formation ki shuruat mein yani 125-130 din baad (milky stage) [3].

3. **Late sown fasal:**
   - Pehla paani: Tillering par (25-30 din baad) [3].
   - Doosra paani: Booting par (70-80 din baad) [3].
   - Teesra paani: Early grain formation stage par (110-115 din baad) (milky stage) [3].

4. **Thal region mein:**

Agar mazeed rahnumai chahiye toh Agriculture Helpline 0800-17000 par rabta karein [1].

Warnings: Some figures in this answer could not be found in its sources and were left out; check doses and dates with the sources or the helpline.

Sources: [2] Production plan for wheat 2023-24, p. 17 (translated from Urdu); [3] Production plan for wheat 2023-24, p. 17 (translated from Urdu); [1] Zarat Nama: sugarcane - timely sowing, full yield, p. 37 (translated from Urdu)

### 24. kapas mein safed makhi ka ilaj kya hai

*roman_ur · rewrite: "cotton whitefly control" (crop: cotton) · model: gemini:gemini-3.5-flash-lite · 11.1 s · verdict: **good***

Kapas mein safed makhi (whitefly) ke ilaj ke liye yeh chand tareeqay apnayein:

1. **Yellow Traps:** Khet mein 8-10 ya 10 yellow colored sticky card traps per acre lagayein (Production plan for cotton [1], [4]). Yeh cards khet ke sabhi tarfon aur darmiyan mein lagane chahiyen [1].
2. **Chrysoperla Cards:** Safed makhi ke liye 20 chrysoperla cards per acre lagayein (Production plan for cotton [4]).
3. **Weed Control:** Khet aur baagh ke andar aur bahar safed makhi ke host plants aur jarhi-butiyon (weeds) ko waqt par tabah karein [2], [3].
4. **Spray Time:** Safed makhi ke moassar control ke liye spray subah sooraj nikalne se pehle ya sooraj nikalne ke baad aik ghante tak karein [3]. Bar-bar aik hi qisam ka pesticide istemal karne ke bajaye badal kar istemal karein aur spray ke liye pani ki miqdar barhayein [3].

Economic damage threshold 5 adults ya nymphs per leaf hone par hi sifarish shuda zehar ka spray karein (Production plan for cotton [4], [5]). Zehar ki miqdar aur tasdeeq ke liye muqami zirat amla (Agriculture Department) se rabta karein ([4], [6]). Agar mazeed rehnumai darkar ho toh zirat helpline 0800-17000 ya apne qareebi ziratidaftar se rabta karein.

Sources: [1] Production plan for cotton, p. 40 (translated from Urdu); [4] Production plan for cotton, p. 31 (translated from Urdu); [2] Production plan for cotton, p. 51 (translated from Urdu); [3] Production plan for cotton, p. 29 (translated from Urdu); [5] Pest and disease control by crop (KP Zarat portal, cleaned); [6] Zarat Nama: groundnut - raise yield, earn profit, p. 23 (translated from Urdu)

### 25. chawal ki paneeri kab lagani hai

*roman_ur · rewrite: "rice nursery sowing time" (crop: rice_coarse) · model: gemini:gemini-3.5-flash-lite · 22.1 s · verdict: **good***

Chawal ki paneeri (nursery) lagane ke liye ye tareeqe aur waqt hain (Production plan for rice (paddy) 2023-24, 2023-24):

1. **Direct seeded ya aam tarika:** Agar aap ne khet mein direct beej dalna hai ya nursery tayaar karni hai, toh coarse varieties ke liye beej ki buwai ka behtareen waqt 20 May se 7 June hai, aur Basmati varieties ke liye 7-25 June hai [2].
2. **Sindh aur Khyber Pakhtunkhwa mein (Kharif):** Sindh aur KPK mein coarse / IRRI type chawal ki nursery May se June ke dauran boyi jati hai [6].
3. Agar aap plastic trays mein nursery tayaar kar rahe hain, toh 1 acre ke liye 8-10 kilograms beej istemal hota hai [3].

Mazeed rehnumai ke liye apne ilaqe ke local agriculture extension office ya helpline 0800-17000 par rabta karein.

Sources: [2] Production plan for rice (paddy) 2023-24, p. 15 (translated from Urdu); [6] Crop calendar of Pakistan by province (sowing and harvest windows); [3] Production plan for rice (paddy) 2023-24, p. 18 (translated from Urdu)

### 26. aloo ki fasal mein khad kitni dalen

*roman_ur · rewrite: "potato fertilizer amount" (crop: potato) · model: gemini:gemini-3.5-flash-lite · 6.0 s · verdict: **good***

Aloo ki fasal (potato crop) ke liye medium fertility zameen mein khad ki miqdar *Production plan for potato 2023-24* ke mutabiq yeh hai [3]:

1. **Pehle tarike ke mutabiq (per acre):**
   - **Waqt-e-kasht (at sowing):** 2.25 bags DAP + 2 bags SOP + 1.5 bags urea [3].
   - **Germination ke 30 din baad:** 1 bag urea [3].
   - **Germination ke 60 din baad:** 1 bag urea [3].

2. **Dusre tarike ke mutabiq (per acre):**
   - **Waqt-e-kasht:** 2.25 bags DAP + 2 bags SOP + 2.5 bags CAN [3].
   - **30 din baad:** 2 bags CAN [3].
   - **60 din baad:** 2 bags CAN [3].

3. **Tisre tarike ke mutabiq (per acre):**
   - **Waqt-e-kasht:** 5 bags nitrophos + 2 bags SOP [3].
   - **30 din baad:** 1.5 bags CAN [3].
   - **60 din baad:** 2 bags CAN [3].

Behtar pedawar ke liye zameen ka tajziya (soil analysis) zaroor karwayen [3]. Mazeed rehnumai ke liye agriculture helpline 0800-17000 ya apne qareebi agriculture extension office se rabta karein.

Warnings: Some results are international guides (FAO, WHO): use them for general principles. Varieties, sowing dates and fertilizer or pesticide rates should come from the Pakistani results; where none is given, say so.

Sources: [3] Production plan for potato 2023-24, p. 6 (translated from Urdu)

### 27. ganne ki kasht ka sahi waqt kya hai

*roman_ur · rewrite: "sugarcane sowing time" (crop: sugarcane) · model: gemini:gemini-3.5-flash-lite · 14.4 s · verdict: **partial***

Ganne ki kasht ke liye, **Production Plan Sugarcane 2025, Agriculture Department, Punjab** ke mutabiq spring sowing (bahar ki kasht) ko tarjeeh di jati hai [6], aur ratoon crop ke liye bhi january ke akhir se march ke shuru ka waqt behtareen hai [6]. 

Agar mazeed tafseel ya step-by-step guide chahiye toh aap apna maqami agriculture extension office se rabta kar sakte hain ya madad ke liye agriculture helpline **0800-17000** par call kar sakte hain.

Sources: [6] Zarat Nama: sugarcane - timely sowing, full yield, p. 19 (translated from Urdu)

### 28. makai mein fall armyworm ka ilaj

*roman_ur · rewrite: "maize fall armyworm control" (crop: maize) · model: gemini:gemini-3.5-flash-lite · 8.3 s · verdict: **good***

Makai (maize) mein fall armyworm ke control ke liye yeh qadam uthaein:

1. **Pest Scouting:** Hafte mein do baar field ki nigrani karein aur caterpillar nazar aate hi foran control shuru karein kyunke iska ilaj pehlay do marhalon mein mumkin hai [1].
2. **Spray / Zehar ka Istamal:** (Production plan for maize 2023-24 [2023-24]) ke mutabiq in mein se kisi aik zehar ka spray karein:
   - Spinetoram 120 SC: 80 millilitre fi acre [6]
   - Chlorantraniliprole 200 SC: 100 millilitre fi acre [6]
   - Emamectin benzoate 1.9 EC: 240 millilitre fi acre [6]
   - Lufenuron 5 percent EC: 240 millilitre fi acre [6]
   - Flubendiamide 480 SC: 50 millilitre fi acre [6]
   - Methoxyfenozide 240 SC: 200 millilitre fi acre [6]
   - Fipronil 0.3 percent G: 8 kilogram fi acre [6]
3. **Behtar Control ke liye Mixture:** Emamectin benzoate 1.9 EC aur Lufenuron 5 percent EC ko 200+200 millilitre fi acre mila kar spray karein, ya Fipronil + Emamectin benzoate 0.35 G 8 kilogram fi acre ke hisab se podon ke ghunghru (whorl) mein dalein [6].
4. **Waqt aur Tarika:** Spray subh 6 se 10 aur sham 3 se 6 baje ke darmiyan T-jet nozzle se karein [6].

*Note (KP Zarat portal [3]):* Chlorantraniliprole, emamectin benzoate aur lufenuron par kuch faslon ke liye "NOT VERIFIED" warning hai, isliye istemal se pehle registration zaroor check kar lein [3].

Ehtiyat: spray karte waqt dastane, mask aur poora libas pehnen, label ki hidayat par amal karen aur bachon aur janwaron ko door rakhen. Zarai helpline: 0800-17000.

Sources: [1] Production plan for maize (hybrid and open-pollinated varieties), p. 19 (translated from Urdu); [6] Production plan for maize 2023-24, p. 18 (translated from Urdu); [3] Pest and disease control by crop (KP Zarat portal, cleaned)

### 29. masoor ki kasht kab karen

*roman_ur · rewrite: "when to sow lentil" (crop: lentil) · model: gemini:gemini-3.5-flash-lite · 24.9 s · verdict: **good***

Masoor (lentil) ki kasht ke liye tareeq aur waqt:

1. Narowal, Rawalpindi, Sialkot, aur Chakwal ke ilaqon mein late October se first week of November tak kasht karen [1, 2].
2. Bhakkar, Rajan Pur, Muzaffargarh, Jhang, Mandi Bahauddin, Gujrat, Faisalabad aur Southern Punjab ke doosre ilaqon mein late October se 15 November tak kasht karen [1, 2].
3. Barani (rainfed) ilaqon mein late October se first week of November tak, aur irrigated ilaqon mein late October se mid-November tak kasht karen [3] (Production plan for lentil (masoor) 2023-24).
4. Barani ilaqon mein late October se 7 November tak aur irrigated ilaqon mein late October se 15 November tak kasht karen [6] (Publication: 2024-25).
5. Highly fertile zameen aur September mein boi gayi sugarcane (ganney) mein masoor ki kasht mid-November mein karen [1, 2].

Ehtiyat: spray karte waqt dastane, mask aur poora libas pehnen, label ki hidayat par amal karen aur bachon aur janwaron ko door rakhen. Zarai helpline: 0800-17000.

Sources: [1] Production plan for lentil (masoor), p. 4 (translated from Urdu); [2] Production plan for lentil (masoor) 2023-24, p. 4 (translated from Urdu); [3] Production plan for lentil (masoor) 2023-24, p. 15 (translated from Urdu); [6] Production plan for lentil (masoor), p. 16 (translated from Urdu)

### 30. sarson ki kasht ka tareeqa batayen

*roman_ur · rewrite: "mustard cultivation method" (crop: mustard_rapeseed) · model: gemini:gemini-3.5-flash-lite · 41.8 s · verdict: **good***

Salam! Cropsify farm assistant ki taraf se, sarson ki kasht ka mukammal tareeqa darj zail marahil ke mutabiq hai:

1. **Kasht ka Waqt aur Aasamane/Ilaqay:** Irrigated areas of Punjab mein mustard aur canola ki behtareen kasht ka waqt 1 October se 20 October tak hai, lekin mustard aur canola ko October ke aakhir tak bhi kasht kiya ja sakta hai (Oilseeds Research Institute Khanpur [2024-25] [1]). Rainfed areas mein barish ke baad moist (tar) condition mein 15 November tak kasht ki ja sakti hai (Oilseeds Research Institute Khanpur [2024-25] [1]).
2. **Zameen ka Intikhab aur Tayyari:** Mustard ke liye maira (loam) zameen munasib hai (Oilseeds Research Institute Khanpur [2024-25] [3]). Canola/mustard ke liye well-drained medium se heavy loamy zameen sab se behtareen hoti hai, jabkay highly saline aur waterlogged zameen munasib nahi hai (Production plan for oilseed crops [2023-24] [4]). Canal areas mein kasht se pehle aam hal se 2-3 hal chalayen, sohaga dein aur tar-vatar halat mein kasht mukammal karein (Oilseeds Research Institute Khanpur [2024-25] [3]). Laser land leveler ka istemal zameen ki hamvari ke liye karein (Production plan for oilseed crops [2023-24] [4]).
3. **Beej ki Miqdar (Seed Rate):** Tamam varieties ke liye 2 kg beej fi acre istemal karein, lekin agar zameen saline-sodic ho toh 4 kg fi acre beej boyein (Oilseeds Research Institute Khanpur [2024-25] [3]). Behtareen paidawar ke liye saaf suthra beej jis ki germination rate 80 percent se kam na ho, 1.5 se 2 kilograms fi acre istemal karein (Production plan for oilseed crops [2023-24] [4]). Rainfed areas mein 2 se 2.5 kilograms fi acre beej istemal karein (Production plan for oilseed crops [2023-24] [4]).
4. **Beej ki Treatment:** Fasal ko beemariyon se bachane ke liye kasht se pehle beej ko fungicide thiophanate methyl 1 gram fi kilogram beej ke hisab se lagayein (Production plan for oilseed crops [2023-24] [4]).
5. **Kasht ka Tareeqa:** Drill ke zariye kasht karein aur qataaron ka fasla 12 se 18 inches rakhein, aur agar drill na ho toh chhatta (broadcasting) bhi kar sakte hain (Oilseeds Research Institute Khanpur [2024-25] [3]). UAF-11, Barani Star, Chakwal Raya, Chakwal Sarson, Sarson DGL, Rohi Sarson, Khanpur Raya aur Super Raya ke liye qataaron ka aapas ka fasla 1.5 feet rakhein (Production plan for oilseed crops [2023-24] [4]). Beej ki gehrai 1 se 1.5 inches honi chahiye (Oilseeds Research Institute Khanpur [2024-25] [3]). Subah ya shaam ke waqt kasht karein (Oilseeds Research Institute Khanpur [2024-25] [3]).
6. **Thinning (Birraee):** Jab paudhe 4 patte nikaal lein toh thinning karein, kamzor aur beemar paudhe nikaal dein aur paudhon ka aapas ka fasla 4-6 inches rakhein (Production plan for oilseed crops [2023-24] [7]). Thinning pehli aabpashi se pehle lazmi karein (Production plan for oilseed crops [2023-24] [7]).

Ehtiyat: spray karte waqt dastane, mask aur poora libas pehnen, label ki hidayat par amal karen aur bachon aur janwaron ko door rakhen. Zarai helpline: 0800-17000.

Sources: [1] Brassica (raya, mustard, canola) production technology 2024-25, p. 1 (translated from Urdu); [3] Brassica (raya, mustard, canola) production technology 2024-25, p. 1 (translated from Urdu); [4] Production plan for oilseed crops 2023-24 (canola, mustard, raya, toria, taramira, linseed), p. 7 (translated from Urdu); [7] Production plan for oilseed crops 2023-24 (canola, mustard, raya, toria, taramira, linseed), p. 11 (translated from Urdu)

### 31. bajra kab kasht karna chahiye

*roman_ur · rewrite: "when to sow sorghum" (crop: sorghum) · model: gemini:gemini-3.5-flash-lite · 3.4 s · verdict: **good***

Bajra kasht karne ka waqt fasal ke maqsad aur ilaqay par munhasir hai (Production plan for kharif fodder crops 2023-24 aur Pearl millet production technology, Yousafwala Sahiwal):

1. **Chara (Fodder) ke liye:** March se May tak kasht karein [3].
2. **Beej (Seed) ke liye:** July mein kasht karein [3].
3. **Central Punjab (Nahar-abadi ilaqa):** Mid-May se June ke akhir tak [1].
4. **Southern Punjab:** July ka mahina sab se behtar hai taake saron ki hawaon se fasal girne se bach jaye [1].
5. **Barani ilaqa (Rainfed):** Pehli monsoon ki achhi barish aur zameen mein munasib wattar hone par [1].

Sources: [3] Production plan for kharif fodder crops 2023-24, p. 7 (translated from Urdu); [1] Pearl millet (bajra) production technology, p. 1 (translated from Urdu)

### 32. gandum ki mukammal kasht ka tareeqa aur tareekhein batayen

*roman_ur · rewrite: "wheat complete cultivation method" (crop: wheat) · model: gemini:gemini-3.5-flash-lite · 54.9 s · verdict: **good***

Salam! Cropsify farm assistant ki taraf se gandum ki mukammal kasht ke hawale se rahnumai hazir hai:

1. **Recommended varieties**: Irrigated areas ke liye chand sifarish karda varieties yeh hain: Urooj-22, Nishan-21, Dilkash-20, Subhani-21, Akbar-19, Bhakkar Star-19, Ghazi-19, Fakhar-e-Bhakkar-17 (Production plan for wheat 2023-24 [2023-24]) [1].

2. **Sowing of wheat after cotton, maize and sugarcane**: Vatar method, dry method, aur gap chhat method ke zariye kasht ki jati hai [2]. Vatar method mein pichhli fasal katne se 15-20 din pehle pani diya jata hai taake zameen vatar mein ho [2]. Dry method mein drilling ki jati hai aur seed ki depth 1 inch se zyada nahi honi chahiye, yeh method light loamy aur sandy soil ke liye munasib hai [2]. Gap chhat method mein beej ko 4-6 hours bhigo kar broadcast kiya jata hai, yeh kallar soils ke liye munasib hai [2]. (Production plan for wheat 2023-24 [2023-24]) [2].

3. **Seed Rate**: Sowing ke waqt ke lihaz se seed rate yeh hai: 1 November to 20 November ke liye 40 to 45 kg per acre, aur 21 November to 10 December ke liye 50 kg per acre (Production plan for wheat 2023-24 [2023-24]) [3]. Germination rate 85 percent se zyada hona chahiye [3]. Certified seed ke liye Punjab Seed Corporation aur registered private dealers se rabta karein [3].

Agar aapko mazeed maloomat chahiye ya koi aur sawal ho toh apne ilaqay ke agriculture extension office se rabta karein ya agriculture helpline 0800-17000 par call karein.

Sources: [1] Production plan for wheat 2023-24, p. 3 (translated from Urdu); [2] Production plan for wheat 2023-24, p. 10 (translated from Urdu); [3] Production plan for wheat 2023-24, p. 7 (translated from Urdu)


## Re-run after the Gate 2 fixes (commit 39aec8a)

Same 32 questions, with the fixes (crop preference as a boost, the question's own crop wins, number check never
empties an answer) and Gemini first for the rewrite as in production. **28 good, 4 partial, 0 failed.**

| # | Before | After |
|---|---|---|
| 10 healthy-wheat photo | FAILED (introduction only) | **good**: "no spray needed" and the wheat plan's care (land, seed rate, irrigation) |
| 17 کماد کی کاشت کب کریں | FAILED (read as maize, declined) | **good**: spring planting 15 February - 31 March |
| 15 دھان کی پنیری کب منتقل کریں | partial (Sindh/KP only) | **good**: coarse varieties 20 June - 7 July, nursery 25-35 days old (Punjab plan) |
| 14, 21, 31 | rewrite said "pink sandfly", "scorching", "sorghum" | rewrite says "pink bollworm", "gram blight", "pearl millet" |
| 11 saline soil | FAILED (filtered out) | partial: the barley passage is reachable now, but the answer hedges (an FAO-based source) |
| 31 bajra | good | partial: correct, but Gemini's stream stopped mid-sentence |
| 7, 27 | partial | partial (rotation data is thin; the sugarcane timing answer stays vague in Roman Urdu) |
