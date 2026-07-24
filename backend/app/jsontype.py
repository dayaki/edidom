"""A tiny SQLAlchemy TEXT-backed JSON column type.

SQLModel/SQLite store lists and dicts as JSON strings via this decorator so we
can keep segment arrays, job params, and ordered id lists on the row itself.
"""

from __future__ import annotations

import json
from typing import Any

from sqlalchemy import TEXT
from sqlalchemy.types import TypeDecorator


class JSONText(TypeDecorator):
    impl = TEXT
    cache_ok = True

    def process_bind_param(self, value: Any, dialect: Any) -> str | None:
        if value is None:
            return None
        return json.dumps(value)

    def process_result_value(self, value: Any, dialect: Any) -> Any:
        if value is None:
            return None
        return json.loads(value)
