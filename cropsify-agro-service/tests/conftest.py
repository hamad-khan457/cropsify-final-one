"""Settings for the whole test run, applied before app.config is imported."""
import os

# The app's startup would otherwise load the real embedding model in every test module;
# tests install their own encoder (tests/test_kb.py) or load the model where they need it.
os.environ.setdefault("KB_EMBED_WARMUP", "0")
