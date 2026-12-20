import json
import os
from functools import lru_cache
from pathlib import Path
from typing import Any

import joblib


class ModelService:
    def __init__(self, model_dir: Path) -> None:
        artifact: dict[str, Any] = joblib.load(model_dir / "model.joblib")
        self._model = artifact["model"]
        self._classes: list[str] = artifact["classes"]
        metrics = json.loads((model_dir / "metrics.json").read_text())
        self.version: str = metrics["model_version"]

    def predict(self, features: list[float]) -> tuple[str, dict[str, float]]:
        probs = self._model.predict_proba([features])[0]
        scores = {name: float(p) for name, p in zip(self._classes, probs, strict=True)}
        return max(scores, key=lambda k: scores[k]), scores


@lru_cache
def get_service() -> ModelService:
    return ModelService(Path(os.environ.get("MODEL_DIR", "models")))
