import json
from pathlib import Path

MIN_ACCURACY = 0.90


def test_model_meets_accuracy_gate(model_dir: Path) -> None:
    """The ML-specific CI gate: a model below the threshold must not ship."""
    metrics = json.loads((model_dir / "metrics.json").read_text())
    assert metrics["accuracy"] >= MIN_ACCURACY
