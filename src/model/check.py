"""Check that the committed model can be served. Run with: python -m src.model.check

The Docker image copies rain_model.pkl and model_metrics.json from the repository instead
of training during the build, so this runs at build time and fails the build if the
files are missing, were trained for different features, were pickled with another
scikit-learn version, or no longer meet the quality gate.
"""

import warnings

from sklearn.exceptions import InconsistentVersionWarning

from src.model.predict import METRICS_PATH, MODEL_PATH, load_model, load_model_info, predict_rain
from src.model.train import FEATURES, MIN_ROC_AUC


class ModelCheckError(Exception):
    pass


def check(model_path=MODEL_PATH, metrics_path=METRICS_PATH):
    """Raise ModelCheckError unless the model and its metrics are usable. Returns the metrics."""
    info = load_model_info(metrics_path)
    if info["features"] != FEATURES:
        raise ModelCheckError(
            f"{metrics_path} lists features {info['features']}, but the code expects "
            f"{FEATURES}. Retrain with: python -m src.model.train"
        )

    with warnings.catch_warnings():
        warnings.simplefilter("error", InconsistentVersionWarning)
        try:
            model = load_model(model_path)
        except InconsistentVersionWarning as exc:
            raise ModelCheckError(
                f"{model_path} was pickled with another scikit-learn version ({exc}). "
                "Retrain with: python -m src.model.train"
            ) from exc

    roc_auc = info["metrics"]["roc_auc"]
    if roc_auc < MIN_ROC_AUC:
        raise ModelCheckError(f"Saved ROC AUC {roc_auc} is below the minimum {MIN_ROC_AUC}.")

    probability = predict_rain(model, dict.fromkeys(FEATURES, 0.0))["probability"]
    if not 0.0 <= probability <= 1.0:
        raise ModelCheckError(f"Model returned an invalid probability: {probability}")
    return info


if __name__ == "__main__":
    result = check()
    print(
        f"Model OK: {result['model']}, trained {result['trained_at']}, "
        f"held-out ROC AUC {result['metrics']['roc_auc']}"
    )
