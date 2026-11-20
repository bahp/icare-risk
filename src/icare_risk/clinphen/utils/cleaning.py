from __future__ import annotations

from pathlib import Path
from typing import Any

import numpy as np
import pandas as pd
import yaml


DEFAULT_UNIT_ALIASES: dict[str, str] = {
    "degrees celsius": "c",
    "celsius": "c",
    "°c": "c",
    "degrees fahrenheit": "f",
    "fahrenheit": "f",
    "°f": "f",
    "percent": "%",
    "pct": "%",
    "litres/minute": "l/min",
    "l/min": "l/min",
    "breaths/minute": "breaths/min",
    "beats/minute": "bpm",
    "millimetres of mercury": "mmhg",
    "g/dl": "g/dl",
    "g/l": "g/l",
    "mg/l": "mg/l",
    "ug/l": "ug/l",
    "ng/l": "ng/l",
    "umol/l": "umol/l",
    "µmol/l": "umol/l",
    "μmol/l": "umol/l",
    "mg/dl": "mg/dl",
    "mmol/l": "mmol/l",
    "mmol/mol": "mmol/mol",
    "ratio": "ratio",
}

MISSING_UNIT_TOKENS: set[str] = {
    "",
    "none",
    "nan",
    "null",
    "not in enumerations list",
}

UNIT_CONVERTERS = {
    ("g/dl", "g/l"): lambda s: s * 10.0,
    ("g/l", "g/dl"): lambda s: s / 10.0,
    ("mg/dl", "umol/l"): lambda s: s * 88.4,
    ("umol/l", "mg/dl"): lambda s: s / 88.4,
    ("%", "mmol/mol"): lambda s: (s - 2.152) * 10.929,
    ("mmol/mol", "%"): lambda s: (s / 10.929) + 2.152,
    ("ng/ml", "ug/l"): lambda s: s,
    ("ug/l", "ng/ml"): lambda s: s,
    ("ng/l", "ug/l"): lambda s: s / 1000.0,
    ("ug/l", "ng/l"): lambda s: s * 1000.0,
    ("f", "c"): lambda s: (s - 32.0) * (5.0 / 9.0),
    ("c", "f"): lambda s: (s * (9.0 / 5.0)) + 32.0,
}

# Fallback plausible physiological bounds in harmonized units: code_str -> (low, high)
DEFAULT_PLAUSIBLE_RANGES: dict[str, tuple[float, float]] = {
    # Vitals
    "9096706": (2.0, 70.0),      # respiratory rate (breaths/min)
    "9111827": (40.0, 100.0),    # spo2 (%)
    "10933766": (25.0, 44.0),    # temperature (c)
    "13389125": (40.0, 280.0),   # systolic bp cuff (mmhg)
    "9096676": (40.0, 280.0),    # systolic bp (mmhg)
    "13472364": (15.0, 260.0),   # heart rate (bpm)
    "9097010": (3.0, 15.0),      # glasgow coma score
    "12684859": (0.0, 80.0),     # oxygen flow rate (l/min)
    "13388088": (21.0, 100.0),   # fio2 - delivered (%)

    # Pathology
    "wbc": (0.05, 400.0),        # 10*9/l
    "neut": (0.0, 300.0),        # 10*9/l
    "plt": (1.0, 2500.0),        # 10*9/l
    "cre": (10.0, 2500.0),       # umol/l
    "urea": (0.5, 100.0),        # mmol/l
    "bil": (1.0, 1200.0),        # umol/l
    "alb": (5.0, 70.0),          # g/l
    "crp": (0.0, 800.0),         # mg/l
    "pct": (0.0, 500.0),         # ug/l
    "lac": (0.1, 35.0),          # mmol/l
    "wlac": (0.1, 35.0),         # mmol/l
    "inr": (0.5, 20.0),          # ratio
    "hba1hb": (15.0, 220.0),     # mmol/mol
}


def _normalize_unit(u: Any, aliases: dict[str, str] | None = None) -> str | None:
    if pd.isna(u):
        return None
    s = str(u).strip().lower()
    if s in MISSING_UNIT_TOKENS:
        return None
    merged_aliases = {
        **DEFAULT_UNIT_ALIASES,
        **{
            str(k).strip().lower(): str(v).strip().lower()
            for k, v in (aliases or {}).items()
            if v is not None
        },
    }
    return merged_aliases.get(s, s)


def load_cleaning_config(
    config_path: str | Path,
    domain: str,
) -> dict[str, Any]:
    """Load unit_aliases, target_units, plausible_ranges, and replacements from YAML."""
    with open(config_path, "r", encoding="utf-8") as f:
        raw = yaml.safe_load(f) or {}

    unit_aliases: dict[str, str] = {
        str(k).strip().lower(): str(v).strip().lower()
        for k, v in (raw.get("unit_aliases") or {}).items()
        if v is not None
    }

    dom = raw.get(domain) or {}
    specs = dom.get("specs") or {}

    target_units: dict[str, str] = {}
    plausible_ranges: dict[str, tuple[float, float]] = {}
    code_replacements: dict[str, dict[Any, Any]] = {}

    for code, cfg in specs.items():
        if not isinstance(cfg, dict):
            continue
        key = str(code).strip().lower()
        if cfg.get("unit") is not None:
            target_units[key] = str(cfg["unit"]).strip().lower()
        if cfg.get("range") is not None:
            low, high = cfg["range"]
            plausible_ranges[key] = (float(low), float(high))
        if cfg.get("replace"):
            code_replacements[key] = dict(cfg["replace"])

    column_replacements: dict[str, dict[Any, Any]] = {
        str(col): dict(repl)
        for col, repl in (dom.get("column_replacements") or {}).items()
        if repl
    }

    return {
        "unit_aliases": unit_aliases,
        "target_units": target_units,
        "plausible_ranges": plausible_ranges,
        "column_replacements": column_replacements,
        "code_replacements": code_replacements,
    }


def apply_replacements(
    df: pd.DataFrame,
    code_col: str,
    value_col: str,
    column_replacements: dict[str, dict[Any, Any]] | None = None,
    code_replacements: dict[str, dict[Any, Any]] | None = None,
) -> pd.DataFrame:
    """Apply optional column-level and code-specific replacements before harmonization."""
    if not column_replacements and not code_replacements:
        return df

    out = df.copy()

    if column_replacements:
        for col, mapping in column_replacements.items():
            if col in out.columns and mapping:
                norm_map = {k: (np.nan if v is None else v) for k, v in mapping.items()}
                out[col] = out[col].replace(norm_map)

    if code_replacements and code_col in out.columns and value_col in out.columns:
        code_norm = out[code_col].astype(str).str.strip().str.lower()
        for code, mapping in code_replacements.items():
            if not mapping:
                continue
            mask = code_norm == str(code).strip().lower()
            if mask.any():
                norm_map = {k: (np.nan if v is None else v) for k, v in mapping.items()}
                out.loc[mask, value_col] = out.loc[mask, value_col].replace(norm_map)

    return out


def summarize_cleaning_findings(
    df_clean: pd.DataFrame,
    code_col: str,
    value_col: str,
    unit_col: str | None = None,
    target_unit_col: str = "_target_unit",
    info_cols: list[str] | None = None,
    out_value_col: str = "value_harmonized",
    out_unit_col: str = "unit_harmonized",
    flag_col: str = "is_strange_value",
    reason_col: str = "strange_reason",
) -> pd.DataFrame:
    """Summarize each clinical code with explicit counts per cleaning issue."""
    tmp = df_clean.copy()
    tmp["_code"] = tmp[code_col].astype(str).str.strip().str.lower()
    reasons = tmp[reason_col].fillna("").astype(str)

    valid_info_cols = [c for c in (info_cols or []) if c in tmp.columns and c != code_col]

    # Explicit per-row indicator flags for each reason
    tmp["_above_range"] = reasons.str.contains("above_range", regex=False).astype(int)
    tmp["_below_range"] = reasons.str.contains("below_range", regex=False).astype(int)
    tmp["_missing_unit"] = reasons.str.contains("missing_or_invalid_unit", regex=False).astype(int)
    tmp["_unmapped_unit"] = reasons.str.contains("unmapped_unit:", regex=False).astype(int)
    tmp["_non_numeric"] = reasons.str.contains("non_numeric", regex=False).astype(int)

    # Distinguish truly missing/blank units from non-empty unrecognized unit strings
    if unit_col and unit_col in tmp.columns:
        raw_u = tmp[unit_col]
        is_blank = raw_u.isna() | (raw_u.astype(str).str.strip() == "")
        tmp["_missing_unit"] = (tmp["_missing_unit"].astype(bool) & is_blank).astype(int)
        tmp["_invalid_unit"] = (tmp[flag_col].astype(bool) & (~is_blank) & (
            reasons.str.contains("missing_or_invalid_unit", regex=False)
            | reasons.str.contains("unmapped_unit:", regex=False)
        )).astype(int)

        flagged = tmp[tmp[flag_col].astype(bool)]
        raw_flagged_units = (
            flagged.groupby("_code", dropna=False)[unit_col]
            .agg(
                lambda s: " | ".join(
                    f"{'<NA>' if pd.isna(u) or str(u).strip() == '' else str(u).strip()} ({int(cnt):,})"
                    for u, cnt in s.value_counts(dropna=False).items()
                )
            )
            .reset_index(name="raw_units_flagged")
        )
    else:
        tmp["_invalid_unit"] = tmp["_unmapped_unit"]
        raw_flagged_units = pd.DataFrame({"_code": [], "raw_units_flagged": []})

    agg_dict: dict[str, tuple[str, object]] = {
        "total_rows": (value_col, "size"),
        "flagged_rows": (flag_col, lambda s: int(s.astype(bool).sum())),
        "above_range": ("_above_range", "sum"),
        "below_range": ("_below_range", "sum"),
        "invalid_unit": ("_invalid_unit", "sum"),
        "missing_unit": ("_missing_unit", "sum"),
        "non_numeric": ("_non_numeric", "sum"),
        "usable_harmonized": (out_value_col, lambda s: int(s.notna().sum())),
        "units_seen": (
            out_unit_col,
            lambda s: ", ".join(sorted(s.dropna().astype(str).unique())),
        ),
    }

    if target_unit_col in tmp.columns:
        agg_dict["target_unit"] = (
            target_unit_col,
            lambda s: " | ".join(
                dict.fromkeys(x.strip() for x in s.dropna().astype(str) if x.strip() != "")
            ),
        )

    for col in valid_info_cols:
        agg_dict[col] = (
            col,
            lambda s: " | ".join(
                dict.fromkeys(
                    x.strip() for x in s.dropna().astype(str) if x.strip() != ""
                )
            ),
        )

    summary = tmp.groupby("_code", dropna=False).agg(**agg_dict).reset_index()

    if not raw_flagged_units.empty:
        summary = summary.merge(raw_flagged_units, on="_code", how="left")
        summary["raw_units_flagged"] = summary["raw_units_flagged"].fillna("")

    summary["pct_flagged"] = np.where(
        summary["total_rows"] > 0,
        (summary["flagged_rows"] / summary["total_rows"] * 100).round(2),
        0.0,
    )
    summary["clean_rows"] = (summary["total_rows"] - summary["flagged_rows"]).clip(lower=0)

    count_cols = [
        "total_rows",
        "flagged_rows",
        "pct_flagged",
        "above_range",
        "below_range",
        "invalid_unit",
        "missing_unit",
        "non_numeric",
        "clean_rows",
        "usable_harmonized",
    ]
    for c in count_cols:
        if c in summary.columns and c != "pct_flagged":
            summary[c] = summary[c].astype(int)

    ordered_cols = (
        ["_code"]
        + valid_info_cols
        + ["target_unit"]
        + count_cols
        + ["raw_units_flagged", "units_seen"]
    )
    ordered_cols = [c for c in ordered_cols if c in summary.columns]

    return (
        summary[ordered_cols]
        .sort_values(["flagged_rows", "_code"], ascending=[False, True])
        .reset_index(drop=True)
    )
    

def harmonize_and_flag_values(
    df: pd.DataFrame,
    code_col: str,
    value_col: str,
    unit_col: str,
    info_cols: list[str] | None = None,
    target_units: dict[str, str] | None = None,
    plausible_ranges: dict[str, tuple[float, float]] | None = None,
    unit_aliases: dict[str, str] | None = None,
    column_replacements: dict[str, dict[Any, Any]] | None = None,
    code_replacements: dict[str, dict[Any, Any]] | None = None,
    out_value_col: str = "value_harmonized",
    out_unit_col: str = "unit_harmonized",
    flag_col: str = "is_strange_value",
    reason_col: str = "strange_reason",
    verbose: bool = True,
    max_verbose_rows: int | None = 15,
    return_summary: bool = False,
) -> pd.DataFrame | tuple[pd.DataFrame, pd.DataFrame]:
    """Harmonize units per code and flag implausible/strange values.

    Flags rows in `flag_col` (with human-readable reasons in `reason_col`) for:
    - non-numeric values
    - missing/unrecognized units
    - unmapped unit conversion pairs
    - values outside `plausible_ranges` (after unit harmonization)

    Optionally includes `info_cols` (e.g. description/name columns) in the
    summary and verbose output, and returns `(cleaned_df, summary_df)` when
    `return_summary=True`.
    """
    out = apply_replacements(
        df,
        code_col=code_col,
        value_col=value_col,
        column_replacements=column_replacements,
        code_replacements=code_replacements,
    )
    if out is df:
        out = df.copy()

    ranges = {
        str(k).strip().lower(): tuple(v)
        for k, v in (plausible_ranges or {}).items()
        if v is not None
    }
    norm_target_units = {
        str(k).strip().lower(): str(v).strip().lower()
        for k, v in (target_units or {}).items()
        if v is not None
    }

    code_str = out[code_col].astype(str).str.strip().str.lower()
    raw_num = pd.to_numeric(out[value_col], errors="coerce")
    norm_unit = out[unit_col].apply(lambda u: _normalize_unit(u, unit_aliases))

    reasons = pd.Series("", index=out.index, dtype="object")

    def _add_reason(mask: pd.Series, label: str) -> None:
        if not mask.any():
            return
        existing = reasons.loc[mask]
        reasons.loc[mask] = np.where(
            existing == "",
            label,
            existing + ";" + label,
        )

    non_num_mask = out[value_col].notna() & raw_num.isna()
    _add_reason(non_num_mask, "non_numeric")

    missing_unit_mask = norm_unit.isna()
    _add_reason(missing_unit_mask, "missing_or_invalid_unit")

    modal_units = (
        pd.DataFrame({"_code": code_str, "_unit": norm_unit})
        .dropna(subset=["_unit"])
        .groupby("_code")["_unit"]
        .agg(lambda s: s.mode().iloc[0])
        .to_dict()
    )

    resolved_target: dict[str, str] = {}
    for c in code_str.dropna().unique():
        if c in norm_target_units:
            resolved_target[c] = (
                _normalize_unit(norm_target_units[c], unit_aliases)
                or norm_target_units[c]
            )
        elif c in modal_units:
            resolved_target[c] = modal_units[c]

    target_series = code_str.map(resolved_target)
    harmonized_vals = raw_num.copy()
    harmonized_units = pd.Series(pd.NA, index=out.index, dtype="object")

    same_mask = norm_unit.notna() & target_series.notna() & (norm_unit == target_series)
    harmonized_units.loc[same_mask] = target_series.loc[same_mask]

    diff_mask = norm_unit.notna() & target_series.notna() & (norm_unit != target_series)
    if diff_mask.any():
        for (src_u, dst_u), idx in (
            out.loc[diff_mask]
            .groupby([norm_unit.loc[diff_mask], target_series.loc[diff_mask]])
            .groups.items()
        ):
            converter = UNIT_CONVERTERS.get((src_u, dst_u))
            if converter is not None:
                harmonized_vals.loc[idx] = converter(raw_num.loc[idx])
                harmonized_units.loc[idx] = dst_u
            else:
                harmonized_units.loc[idx] = norm_unit.loc[idx]
                _add_reason(out.index.isin(idx), f"unmapped_unit:{src_u}->{dst_u}")

    # Check plausible bounds on harmonized numeric values
    for c, (low, high) in ranges.items():
        c_mask = (code_str == c) & harmonized_vals.notna()
        if not c_mask.any():
            continue
        _add_reason(c_mask & (harmonized_vals < low), f"below_range(<{low})")
        _add_reason(c_mask & (harmonized_vals > high), f"above_range(>{high})")

    out["_target_unit"] = target_series
    out[out_value_col] = harmonized_vals
    out[out_unit_col] = harmonized_units
    out[reason_col] = reasons
    out[flag_col] = reasons != ""

    valid_info_cols = [
        c for c in (info_cols or []) if c in out.columns and c != code_col
    ]

    summary_df = summarize_cleaning_findings(
        out,
        code_col=code_col,
        value_col=value_col,
        unit_col=unit_col,
        target_unit_col="_target_unit",
        info_cols=valid_info_cols,
        out_value_col=out_value_col,
        out_unit_col=out_unit_col,
        flag_col=flag_col,
        reason_col=reason_col,
    )
    out.drop(columns=["_target_unit"], inplace=True)

    if verbose:
        n_total = len(out)
        n_flagged = int(out[flag_col].sum())
        pct_all = (n_flagged / n_total * 100) if n_total else 0.0
        print(f"[{code_col}] {n_flagged:,}/{n_total:,} rows flagged ({pct_all:.2f}%)")
        flagged_summary = summary_df[summary_df["flagged_rows"] > 0]
        if not flagged_summary.empty:
            to_show = (
                flagged_summary
                if max_verbose_rows is None
                else flagged_summary.head(max_verbose_rows)
            )
            print_cols = (
                ["_code"]
                + valid_info_cols
                + [
                    "target_unit",
                    "flagged_rows",
                    "pct_flagged",
                    "above_range",
                    "below_range",
                    "invalid_unit",
                    "missing_unit",
                    "non_numeric",
                    "raw_units_flagged",
                ]
            )
            print_cols = [c for c in print_cols if c in to_show.columns]
            print(to_show[print_cols].to_string(index=False))
            if max_verbose_rows is not None and len(flagged_summary) > max_verbose_rows:
                print(
                    f" ... ({len(flagged_summary) - max_verbose_rows} more codes with flags; "
                    f"pass max_verbose_rows=None to show all)"
                )

    if return_summary:
        return out, summary_df
    return out