"""Password policy gate for CI (variant: minimum length 15, symbol not required).

Calls POST /api/admin/check-password with weak and strong examples. Exits with
code 1 if a weak password is accepted or a strong one is rejected.
"""

import os
import sys
import tempfile
from pathlib import Path

MIN_LENGTH = 15
WEAK = [
    "password",  # common password
    "Sh0rtPass",  # too short
    "Abcdefghij1234",  # 14 characters: one below the minimum
    "alllowercasepasswordwithoutdigits",  # long, but no upper case and no digit
    "ALLUPPERCASE1234567890",  # long, but no lower case
]
STRONG = [
    "Abcdefghij12345",  # exactly 15 characters, no symbol needed
    "CorrectHorse2026Battery",  # long, no symbol
    "Str0ng!Passw0rd#2026",  # symbols are allowed too
]


def main() -> int:
    sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
    os.environ.update(
        SECRET_KEY="x" * 40,
        DB_URL="sqlite://",
        STORAGE_BACKEND="local",
        BUCKET=tempfile.mkdtemp(),
        AUTH_POLICY_MIN_LENGTH=str(MIN_LENGTH),
        AUTH_POLICY_REQUIRE_SYMBOL="false",  # noqa: S106 (boolean flag, not a secret)
    )
    from fastapi.testclient import TestClient

    from app.main import create_app

    cases = [(p, False) for p in WEAK] + [(p, True) for p in STRONG]
    failures = 0
    with TestClient(create_app()) as client:
        for password, expected in cases:
            r = client.post("/api/admin/check-password", json={"password": password})
            accepted = r.json()["ok"]
            good = accepted == expected
            failures += 0 if good else 1
            print(
                f"{'PASS' if good else 'FAIL'}  length={len(password):2d}  "
                f"expected={'accept' if expected else 'reject'}  got={'accept' if accepted else 'reject'}"
            )
    print(f"policy: min_length={MIN_LENGTH}, symbol required=no, failures={failures}")
    return 1 if failures else 0


if __name__ == "__main__":
    raise SystemExit(main())
