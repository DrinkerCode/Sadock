from __future__ import annotations

from abc import ABC, abstractmethod
from typing import Any


class Part(ABC):
    name: str = "base"
    description: str = ""
    version: str = "0.1.0"
    requires: tuple[str, ...] = ()

    @abstractmethod
    async def handle(self, payload: dict[str, Any]) -> dict[str, Any]:
        raise NotImplementedError
