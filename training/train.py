"""Train the Iris classifier and write model.joblib + metrics.json."""

import argparse
import json
import os
from pathlib import Path

import joblib
import sklearn
from sklearn.datasets import load_iris
from sklearn.linear_model import LogisticRegression
from sklearn.model_selection import train_test_split


def train(output_dir: Path, version: str) -> dict[str, object]:
    data = load_iris()
    x_train, x_test, y_train, y_test = train_test_split(
        data.data, data.target, test_size=0.2, random_state=42, stratify=data.target
    )
    clf = LogisticRegression(max_iter=200)
    clf.fit(x_train, y_train)
    accuracy = float(clf.score(x_test, y_test))

    output_dir.mkdir(parents=True, exist_ok=True)
    joblib.dump({"model": clf, "classes": list(data.target_names)}, output_dir / "model.joblib")
    metrics: dict[str, object] = {
        "accuracy": accuracy,
        "model_version": version,
        "sklearn_version": sklearn.__version__,
    }
    (output_dir / "metrics.json").write_text(json.dumps(metrics, indent=2))
    return metrics


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--output-dir", type=Path, default=Path("models"))
    parser.add_argument("--version", default=os.environ.get("MODEL_VERSION", "dev"))
    args = parser.parse_args()
    print(json.dumps(train(args.output_dir, args.version), indent=2))
