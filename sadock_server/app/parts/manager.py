from __future__ import annotations

import importlib
import inspect
import pkgutil
from typing import Any

import app.parts as parts_package
from app.parts.base import Part


class PartManager:
    def __init__(self) -> None:
        self._parts: dict[str, Part] = {}
        self._factories: dict[str, Any] = {}
        self._loaded: dict[str, bool] = {}
        self._discovered: dict[str, dict[str, Any]] = {}

    def register(self, part: Part) -> None:
        self._parts[part.name] = part
        self._loaded[part.name] = True

    def register_factory(self, name: str, factory: Any) -> None:
        self._factories[name] = factory

    def list_parts(self) -> list[dict[str, Any]]:
        return self.status()

    def status(self) -> list[dict[str, Any]]:
        result = []
        for name, part in self._parts.items():
            result.append(
                {
                    "name": name,
                    "description": part.description,
                    "version": part.version,
                    "loaded": self._loaded.get(name, True),
                    "requires": list(getattr(part, "requires", ())),
                }
            )
        for name, info in sorted(self._discovered.items()):
            if name not in self._parts:
                result.append(
                    {
                        "name": name,
                        "description": info.get("description", ""),
                        "version": info.get("version", ""),
                        "loaded": False,
                        "requires": info.get("requires", []),
                        "module": info.get("module", ""),
                        "registered": False,
                    }
                )
        return result

    def discover(self) -> list[dict[str, Any]]:
        """Scan app.parts for Part classes and validate registration status."""
        discovered: dict[str, dict[str, Any]] = {}
        package_path = parts_package.__path__
        for module_info in pkgutil.iter_modules(package_path):
            if module_info.name in ("base", "manager"):
                continue
            module = importlib.import_module(f"{parts_package.__name__}.{module_info.name}")
            for _name, member in vars(module).items():
                if not inspect.isclass(member) or not issubclass(member, Part):
                    continue
                if member is Part or getattr(member, "name", "base") == "base":
                    continue
                part_name = member.name
                try:
                    signature = inspect.signature(member)
                    instantiable = all(
                        parameter.default is not inspect.Parameter.empty
                        for parameter in signature.parameters.values()
                    )
                except (TypeError, ValueError):
                    instantiable = False
                discovered[part_name] = {
                    "module": module.__name__,
                    "class": member.__name__,
                    "description": member.description,
                    "version": member.version,
                    "requires": list(getattr(member, "requires", ())),
                    "instantiable": instantiable,
                    "registered": part_name in self._parts,
                }
        self._discovered = discovered
        return self.status()

    async def load(self, name: str) -> dict[str, Any]:
        if name in self._parts:
            self._loaded[name] = True
            return self._part_status(name)
        info = self._discovered.get(name)
        if info and info.get("instantiable"):
            module = importlib.import_module(info["module"])
            part_cls = getattr(module, info["class"])
            part = part_cls()
            self.register(part)
            return self._part_status(name)
        raise KeyError(f"Part cannot be loaded without dependencies: {name}")

    async def unload(self, name: str) -> dict[str, Any]:
        if name not in self._parts:
            raise KeyError(f"Unknown part: {name}")
        self._loaded[name] = False
        return self._part_status(name)

    async def reload(self, name: str) -> dict[str, Any]:
        if name not in self._parts:
            raise KeyError(f"Unknown part: {name}")
        factory = self._factories.get(name)
        if factory is not None:
            self._parts[name] = factory()
        self._loaded[name] = True
        return self._part_status(name)

    async def handle(self, name: str, payload: dict[str, Any]) -> dict[str, Any]:
        part = self._parts.get(name)
        if part is None:
            raise KeyError(f"Unknown part: {name}")
        if not self._loaded.get(name, True):
            raise KeyError(f"Part is unloaded: {name}")
        return await part.handle(payload)

    def _part_status(self, name: str) -> dict[str, Any]:
        part = self._parts[name]
        return {
            "name": name,
            "description": part.description,
            "version": part.version,
            "loaded": self._loaded.get(name, True),
            "requires": list(getattr(part, "requires", ())),
        }
