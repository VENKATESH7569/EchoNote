from __future__ import annotations

import os
import sys
from pathlib import Path


def _bootstrap() -> int:
    # Ensure src/ is importable when launched directly from source checkout
    repo_src = Path(__file__).resolve().parent / "src"
    if repo_src.exists() and str(repo_src) not in sys.path:
        sys.path.insert(0, str(repo_src))

    os.environ.setdefault("QT_ENABLE_HIGHDPI_SCALING", "1")
    from echonote.app import main

    return main()


if __name__ == "__main__":
    raise SystemExit(_bootstrap())
