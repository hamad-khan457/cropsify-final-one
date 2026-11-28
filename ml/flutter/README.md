# Moved into the app

The reference Dart inference code that lived here is now the real thing:

| Was | Is |
|---|---|
| `ml/flutter/disease_detection_service.dart` | `cropsify/lib/data/ml/disease_detection_service.dart` |
| `ml/flutter/scan_result_model.dart` | `cropsify/lib/data/models/scan_result_model.dart` |

Two copies of inference code drift, and the copy that drifts is always the one nobody runs. Edit the
files under `cropsify/` and nothing else.

`ml/model/` stays the home of the artifacts. `cropsify/assets/ml/label.json` is a committed copy;
`cropsify/assets/ml/*.tflite` is gitignored, so after cloning:

```bash
cp ml/model/cropsify_disease_b3_fp16.tflite cropsify/assets/ml/
```

## What the weights expect

- 300 × 300 RGB, **`[0, 255]` float32 — do not normalise.** `label.json` says so explicitly; dividing by
  255 costs accuracy silently.
- 67 classes named `crop__disease`, across 10 crops. `crop_mask` maps each crop to its class indices.
- Field accuracy: **75.1%** open, **90.3%** crop-conditioned. Both numbers are shown to the user.

Retraining: replace `ml/model/cropsify_disease_b3_fp16.tflite` and `label.json` together, copy both into
`cropsify/assets/ml/`, and check `crop_mask` still matches `classes` — the service trusts the indices.
