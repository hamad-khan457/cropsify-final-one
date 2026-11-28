"""Train the assistant's intent and language classifier and measure it.

Reads data/nlp/intents.csv (intent, lang, text), reports stratified 5-fold
cross-validated accuracy, macro F1, per-class precision/recall/F1 and the confusion
matrix for intent, and the same for language (Urdu script by rule, Roman Urdu vs
English learnt), then fits on every row and writes:

  artifacts/nlp/intent.joblib    the served bundle (app/services/nlp.py)
  artifacts/nlp/metrics.json     the cross-validated figures

    python scripts/train_intent.py [--folds 5]
"""
from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

from app.services import nlp  # noqa: E402

METRICS_PATH = nlp.ARTIFACT_PATH.parent / "metrics.json"


def cross_validate(rows: list[dict], folds: int, with_embedding: bool = True, seed: int = 13) -> dict:
    from sklearn.metrics import accuracy_score, classification_report, confusion_matrix, f1_score
    from sklearn.model_selection import StratifiedKFold

    # Stratify on intent and language together, so every fold has each mix.
    strata = [f"{r['intent']}|{r['lang']}" for r in rows]
    texts, true_intent, pred_intent, true_lang, pred_lang, langs = [], [], [], [], [], []
    features = set()
    for train_idx, test_idx in StratifiedKFold(folds, shuffle=True, random_state=seed).split(rows, strata):
        b = nlp.fit([rows[i] for i in train_idx], with_embedding=with_embedding)
        for i in test_idx:
            out = nlp.classify_with(b, rows[i]["text"])
            features.add(out["features"])
            texts.append(rows[i]["text"])
            true_intent.append(rows[i]["intent"])
            pred_intent.append(out["intent"])
            true_lang.append(rows[i]["lang"])
            pred_lang.append(out["lang"])
            langs.append(rows[i]["lang"])

    by_lang = {}
    for lang in nlp.LANGUAGES:
        idx = [n for n, x in enumerate(langs) if x == lang]
        by_lang[lang] = {
            "rows": len(idx),
            "accuracy": round(accuracy_score([true_intent[n] for n in idx], [pred_intent[n] for n in idx]), 3),
            "macro_f1": round(f1_score([true_intent[n] for n in idx], [pred_intent[n] for n in idx],
                                       average="macro", labels=list(nlp.INTENTS)), 3)}
    labels = list(nlp.INTENTS)
    return {
        "folds": folds,
        "intent": {
            "features": "/".join(sorted(features)),
            "accuracy": round(accuracy_score(true_intent, pred_intent), 3),
            "macro_f1": round(f1_score(true_intent, pred_intent, average="macro", labels=labels), 3),
            "per_class": {k: {m: round(v, 3) for m, v in row.items()}
                          for k, row in classification_report(true_intent, pred_intent, labels=labels,
                                                              output_dict=True, zero_division=0).items()
                          if k in labels},
            "by_language": by_lang,
            "confusion": {"labels": labels,
                          "matrix": confusion_matrix(true_intent, pred_intent, labels=labels).tolist()},
            "errors": [{"text": x, "true": t, "predicted": p}
                       for x, t, p in zip(texts, true_intent, pred_intent) if t != p],
        },
        "language": {
            "accuracy": round(accuracy_score(true_lang, pred_lang), 3),
            "confusion": {"labels": list(nlp.LANGUAGES),
                          "matrix": confusion_matrix(true_lang, pred_lang, labels=list(nlp.LANGUAGES)).tolist()},
        },
    }


def main(argv: list[str] | None = None) -> int:
    import joblib

    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--folds", type=int, default=5)
    args = parser.parse_args(argv)

    rows = nlp.read_rows()
    metrics = cross_validate(rows, args.folds)
    # The fallback used when the embedding model is unavailable, measured the same way.
    text_only = cross_validate(rows, args.folds, with_embedding=False)["intent"]
    metrics["intent_text_only"] = {k: text_only[k] for k in ("features", "accuracy", "macro_f1")} | {
        "f1": {k: v["f1-score"] for k, v in text_only["per_class"].items()}}
    bundle = nlp.fit(rows)
    metrics.update(rows=len(rows), sklearn=bundle["sklearn"], trained_at=bundle["trained_at"],
                   counts={i: sum(1 for r in rows if r["intent"] == i) for i in nlp.INTENTS})

    nlp.ARTIFACT_PATH.parent.mkdir(parents=True, exist_ok=True)
    joblib.dump(bundle, nlp.ARTIFACT_PATH, compress=3)
    METRICS_PATH.write_text(json.dumps(metrics, ensure_ascii=False, indent=1), encoding="utf-8")

    i = metrics["intent"]
    print(f"{len(rows)} rows, {args.folds}-fold cross-validation")
    t = metrics["intent_text_only"]
    print(f"intent ({i['features']})  accuracy {i['accuracy']}  macro F1 {i['macro_f1']}")
    print(f"  fallback ({t['features']})  accuracy {t['accuracy']}  macro F1 {t['macro_f1']}")
    for lang, s in i["by_language"].items():
        print(f"  {lang:9} rows {s['rows']:3}  accuracy {s['accuracy']}  macro F1 {s['macro_f1']}")
    for name, s in i["per_class"].items():
        print(f"  {name:13} P {s['precision']:.3f}  R {s['recall']:.3f}  F1 {s['f1-score']:.3f}")
    print(f"language accuracy {metrics['language']['accuracy']}")
    print(f"wrote {nlp.ARTIFACT_PATH.relative_to(ROOT)} and {METRICS_PATH.relative_to(ROOT)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
