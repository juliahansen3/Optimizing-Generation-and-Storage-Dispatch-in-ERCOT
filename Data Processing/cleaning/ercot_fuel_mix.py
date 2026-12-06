"""Hourly ERCOT generation by fuel for August 4-10, 2025. Requires Python 3.10+, pandas, openpyxl.

Input:  IntGenbyFuel2025.xlsx, ERCOT "Fuel Mix Report" (Interval Generation by Fuel), from
        https://www.ercot.com/gridinfo/generation  ->  Fuel Mix Report  ->  IntGenbyFuel2025.xlsx
        One sheet per month; one row per (date, fuel) with 96 columns of 15-minute energy (MWh),
        labelled by interval end ("0:15" ... "23:45", "0:00" = 24:00 of the same date).

Output: ercot_fuel_mix_2025_08_04.csv, one row per hour, with
        "Hour Ending" in the same format as native_load_2025_cleaned.csv ("08/04/2025 01:00" ...
        "08/10/2025 24:00") and one column per ERCOT fuel, in MWh (sum of the hour's four intervals).

ERCOT fuel categories: Biomass, Coal, Gas (non-combined-cycle), Gas-CC, Hydro, Nuclear, Other,
Solar, Wind, WSL. WSL ("wholesale storage load") is negative: energy drawn by storage while
charging. Battery discharge is not reported separately; it is included in "Other".
"""
import argparse
from pathlib import Path

import pandas as pd

DATA_DIR = Path(__file__).resolve().parent.parent / "data"
START, END = pd.Timestamp("2025-08-04"), pd.Timestamp("2025-08-10")
FUELS = ["Biomass", "Coal", "Gas", "Gas-CC", "Hydro", "Nuclear", "Other", "Solar", "Wind", "WSL"]


def build(input_path, output_path):
    raw = pd.read_excel(input_path, sheet_name="Aug")
    raw["Date"] = pd.to_datetime(raw["Date"])
    week = raw.loc[raw["Date"].between(START, END)].copy()

    intervals = list(raw.columns[4:])
    if len(intervals) != 96 or intervals[0] != "0:15" or intervals[-1] != "0:00":
        raise ValueError(f"Unexpected interval columns: {intervals[:2]} ... {intervals[-2:]}")
    if set(week["Fuel"]) != set(FUELS) or week.duplicated(["Date", "Fuel"]).any():
        raise ValueError(f"Unexpected fuels: {sorted(set(week['Fuel']))}")
    if not week["Settlement Type"].eq("FINAL").all():
        raise ValueError("Some days are not final settlement")
    if (week[intervals].sum(axis=1) - week["Total"]).abs().max() > 1e-3:
        raise ValueError("15-minute values do not add up to the daily Total column")

    rows = []
    for date, day in week.groupby("Date"):
        day = day.set_index("Fuel")
        for he in range(1, 25):
            cols = intervals[4 * (he - 1): 4 * he]
            row = {"Hour Ending": f"{date:%m/%d/%Y} {he:02d}:00"}
            row.update({fuel: day.loc[fuel, cols].sum() for fuel in FUELS})
            rows.append(row)
    out = pd.DataFrame(rows)
    if len(out) != 7 * 24:
        raise ValueError(f"Expected 168 hours, got {len(out)}")
    out.to_csv(output_path, index=False, float_format="%.3f")
    print(f"{len(out)} hours written to {output_path}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--input", type=Path, default=DATA_DIR / "IntGenbyFuel2025.xlsx")
    parser.add_argument("--output", type=Path,
                        default=DATA_DIR / "cleaned_data" / "ercot_fuel_mix_2025_08_04.csv")
    args = parser.parse_args()
    build(args.input, args.output)
