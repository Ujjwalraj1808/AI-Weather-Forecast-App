"""The model files committed to the repository are the ones the app and the Docker image serve."""

import json
from pathlib import Path

import pytest

from src.model.check import ModelCheckError, check

METRICS = Path("model_metrics.json")


def test_committed_model_is_servable():
    info = check()
    assert info["metrics"]["roc_auc"] >= 0.65
    assert info["model"] == "RandomForestClassifier"


def test_check_rejects_metrics_for_other_features(tmp_path):
    bad = json.loads(METRICS.read_text())
    bad["features"] = bad["features"][:-1]
    (tmp_path / "m.json").write_text(json.dumps(bad))
    with pytest.raises(ModelCheckError, match="features"):
        check(metrics_path=tmp_path / "m.json")


def test_check_rejects_model_below_quality_gate(tmp_path):
    bad = json.loads(METRICS.read_text())
    bad["metrics"]["roc_auc"] = 0.5
    (tmp_path / "m.json").write_text(json.dumps(bad))
    with pytest.raises(ModelCheckError, match="below the minimum"):
        check(metrics_path=tmp_path / "m.json")
