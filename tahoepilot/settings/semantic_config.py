"""Metric catalog inputs from ``<config dir>/semantic.toml``.

Read by ``tahoepilot/tools/data/metrics.py``. Relative paths resolve against the project
root; ``~`` is expanded. The file is the only source.

A metric catalog is one or more folders, each with ``final_root.csv``,
``root_member.csv`` and ``root_member_assign.json``, merged in order.
``metric_catalogs`` names them (for example ``hive``, ``bi``, ``mixed``) and
``metric_catalog`` picks the one agents use; a run can pick another with the
run-context key ``metric_catalog``. Without ``metric_catalogs`` there is one
catalog, ``default``, made of the files ``metric_root`` / ``metric_member`` /
``metric_assign``.
"""

from __future__ import annotations

import tomllib
from dataclasses import dataclass, field
from functools import lru_cache
from pathlib import Path

from pydantic import BaseModel

from tahoepilot.settings.paths import config_file, resolve_project_path


class SemanticConfig(BaseModel):
    """``semantic.toml`` as written."""

    models_dir: str = "semantic_models"
    metric_root: str = "config/metrics/final_root.csv"
    metric_member: str = "config/metrics/root_member.csv"
    metric_assign: str = "config/metrics/root_member_assign.json"
    #: Catalog name -> its folders, merged in order: a later root or member row
    #: replaces an earlier one with the same id, a later model entry an earlier one.
    metric_catalogs: dict[str, list[str]] = {}
    #: The catalog agents use; empty means the first of ``metric_catalogs``.
    metric_catalog: str = ""


#: The catalog name used when ``metric_catalogs`` is not set.
DEFAULT_CATALOG = "default"


@dataclass(frozen=True)
class CatalogFiles:
    """The three files of one catalog folder (or of the legacy single catalog)."""

    root: Path
    member: Path
    assign: Path

    @classmethod
    def in_folder(cls, folder: Path) -> CatalogFiles:
        return cls(folder / "final_root.csv", folder / "root_member.csv", folder / "root_member_assign.json")


@dataclass(frozen=True)
class SemanticPaths:
    """Resolved absolute paths built from :class:`SemanticConfig`."""

    models_dir: Path
    metric_root: Path
    metric_member: Path
    metric_assign: Path
    #: Catalog name -> its files, in merge order.
    catalogs: dict[str, tuple[CatalogFiles, ...]] = field(default_factory=dict)
    #: The catalog agents use unless a run picks another.
    default_catalog: str = DEFAULT_CATALOG


@lru_cache(maxsize=1)
def get_semantic_config() -> SemanticConfig:
    path = config_file("semantic.toml")
    if not path.is_file():
        return SemanticConfig()
    with path.open("rb") as f:
        return SemanticConfig.model_validate(tomllib.load(f))


def get_semantic_paths(cfg: SemanticConfig | None = None) -> SemanticPaths:
    semantic = cfg or get_semantic_config()
    root = resolve_project_path(semantic.metric_root)
    member = resolve_project_path(semantic.metric_member)
    assign = resolve_project_path(semantic.metric_assign)
    if semantic.metric_catalogs:
        catalogs = {
            name: tuple(CatalogFiles.in_folder(resolve_project_path(raw)) for raw in folders)
            for name, folders in semantic.metric_catalogs.items()
        }
    else:
        catalogs = {DEFAULT_CATALOG: (CatalogFiles(root, member, assign),)}
    empty = sorted(name for name, files in catalogs.items() if not files)
    if empty:
        raise ValueError(f"semantic.toml: metric_catalogs {empty} list no folder")
    default = semantic.metric_catalog.strip() or next(iter(catalogs))
    if default not in catalogs:
        raise ValueError(
            f"semantic.toml: metric_catalog {default!r} is not one of {sorted(catalogs)}"
        )
    return SemanticPaths(
        models_dir=resolve_project_path(semantic.models_dir),
        metric_root=root,
        metric_member=member,
        metric_assign=assign,
        catalogs=catalogs,
        default_catalog=default,
    )
