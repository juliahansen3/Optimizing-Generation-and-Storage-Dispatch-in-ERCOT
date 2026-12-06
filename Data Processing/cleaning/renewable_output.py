"""ERCOT's actual hourly solar and wind output for August 4-10, 2025. Requires Python 3.10+ and pandas.

Inputs (ERCOT hourly reports, one row per hour of 2025):
  solar_capacity.csv  column ERCOT.PVGR.GEN  (system-wide solar output, MW)
  wind_capacity.csv   column ERCOT.WIND.GEN  (system-wide wind output, MW)
  Timestamps are hour ending: "08/04/2025 01:00:00" is hour ending 1 of Aug 4 and
  "08/11/2025 00:00:00" is hour ending 24 of Aug 10.

Output: renewable_output_2025_08_04.csv with "Hour Ending" in the same format as
native_load_2025_cleaned.csv ("08/04/2025 01:00" ... "08/10/2025 24:00"), solar_output_mw, wind_output_mw.

The models use it as renewable availability: for each solar (or wind) plant i in hour t,
  available[i,t] = output[t] / (sum of our fleet's nameplate for that technology) * nameplate[i]
so fleet-wide availability equals ERCOT's actual output and each plant gets a share
proportional to its nameplate.
"""
import argparse
from pathlib import Path

import pandas as pd

DATA_DIR = Path(__file__).resolve().parent.parent / "data"
FIRST, LAST = pd.Timestamp("2025-08-04 01:00"), pd.Timestamp("2025-08-11 00:00")


def hourly(path, column):
    raw = pd.read_csv(path, encoding="utf-8-sig", usecols=["Time (Hour-Ending)", column])
    raw = raw.dropna(subset=["Time (Hour-Ending)"])
    raw["time"] = pd.to_datetime(raw["Time (Hour-Ending)"], format="%m/%d/%Y %H:%M:%S")
    week = raw.loc[raw["time"].between(FIRST, LAST)].sort_values("time")
    if len(week) != 168 or week["time"].duplicated().any():
        raise ValueError(f"{path.name}: expected 168 unique hours, got {len(week)}")
    if week[column].isna().any() or (week[column] < 0).any():
        raise ValueError(f"{path.name}: missing or negative {column}")
    return week


def label(t):
    """Hour-ending label; midnight is hour 24 of the previous day."""
    if t.hour == 0:
        return f"{t - pd.Timedelta(days=1):%m/%d/%Y} 24:00"
    return f"{t:%m/%d/%Y %H}:00"


def build(data_dir, output_path):
    solar = hourly(data_dir / "solar_capacity.csv", "ERCOT.PVGR.GEN")
    wind = hourly(data_dir / "wind_capacity.csv", "ERCOT.WIND.GEN")
    if not (solar["time"].values == wind["time"].values).all():
        raise ValueError("Solar and wind hours do not match")
    out = pd.DataFrame({"Hour Ending": [label(t) for t in solar["time"]],
                        "solar_output_mw": solar["ERCOT.PVGR.GEN"].to_numpy(float),
                        "wind_output_mw": wind["ERCOT.WIND.GEN"].to_numpy(float)})
    out.to_csv(output_path, index=False)
    print(f"{len(out)} hours written to {output_path}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--data-dir", type=Path, default=DATA_DIR)
    parser.add_argument("--output", type=Path,
                        default=DATA_DIR / "cleaned_data" / "renewable_output_2025_08_04.csv")
    args = parser.parse_args()
    build(args.data_dir, args.output)
