# Cost–Emissions Trade-offs in ERCOT Generation and Battery Storage Dispatch

Course project for MIT 15.C57 (Optimization Methods).

## Goal

We take ERCOT's actual demand and weather for one summer week (August 4–10, 2025) as given and ask:

1. What is the cheapest way to dispatch the existing generator fleet to meet hourly demand in each of the 8 weather zones?
2. How does the existing battery fleet (177 batteries, ≈ 16 GWh) change cost and emissions?
3. What is the trade-off between cost and emissions as a carbon price β rises (the Pareto frontier)?
4. How does the optimal dispatch compare with what ERCOT actually did?

We study the trade-off itself, not how to beat ERCOT's dispatch.

## Model

A linear program (Julia, JuMP, Gurobi) minimizing cost + β × emissions over 168 hours:

- **Generators** (679 groups by plant and technology) send energy to zones or to batteries. Output is limited by summer capacity, or for wind and solar by hourly availability.
- **Batteries** charge from generators and discharge to zones. They have power limits, energy capacity, a state of charge that starts empty, and charging efficiency η = 0.83.
- **Cost** = marginal generation cost (fuel + variable O&M) + a distance cost α = 0.001223 $/MWh per km on every arc, based on ERCOT's average transmission losses.
- **Emissions** = output × each technology's emission factor (t CO₂eq/MWh).

With storage, the model has about 21 million variables. We solve it exactly by column generation on the generator → battery arcs (`model/src/storage_model.jl`). We checked the result against one full LP solve.

Parameters (α, η, marginal costs) and their sources are in `config.toml`.

## Limitations

- **No transmission limits.** Every generator can reach every zone, and distance only adds a cost. Congestion, which in reality forces more expensive local units to run, is not modeled.
- **No unit commitment.** There are no start-up costs, minimum run levels, ramp limits, reserves or outages. Thermal plants run anywhere between 0 and full summer capacity every hour.
- **Wind and solar are fixed inputs.** Their availability is ERCOT's actual output, which is already net of curtailment. The model cannot add renewable output, so emission cuts come only from switching thermal plants and from storage timing.
- **One week and perfect foresight.** Batteries know the whole week's demand in advance.
- **Fleet totals differ from ERCOT's.** Our fleet comes from EIA-860 and does not exactly match ERCOT's. For example, the model has hydro always available, but Texas hydro had little water in August 2025.

## Repository layout

```
config.toml                      α, η and marginal costs (with sources)
Data Processing/
  Data/                          raw inputs (EIA-860, ERCOT load, wind, solar, fuel mix)
  Data/cleaned_data/             model inputs
  cleaning/                      Python scripts that build cleaned_data/ from Data/
model/
  src/data.jl                    loads the cleaned data and builds model parameters
  src/storage_model.jl           storage LP and column generation
  *.ipynb                        one notebook per model (see below)
  output/                        results (CSVs and figures)
```

**Data.** Raw files: EIA-860 generators, plants and batteries (`Generator_Y2025.csv`, `Plant_Y2025.csv`, `Energy_Storage_Y2025.csv`), ERCOT hourly load by weather zone (`Native_Load_2025.csv`), ERCOT hourly wind and solar output, which is post-curtailment (`wind_capacity.csv`, `solar_capacity.csv`), and ERCOT's fuel mix report (`IntGenbyFuel2025.xlsx`).

**Cleaning scripts** (Python 3.10+, pandas, numpy, openpyxl):

| Script | Output |
|---|---|
| `merge_ercot.py` | ERCOT generators and batteries operating before Aug 2025 (`generators_2025-08-04.csv`, `energy_storage_2025_08_04.csv`) |
| `distance_matrix.py` | generator → zone, generator → battery and battery → zone distances (km) |
| `renewable_output.py` | ERCOT's hourly wind and solar output for the week |
| `ercot_fuel_mix.py` | ERCOT's hourly generation by fuel for the week |

**Notebooks** (`model/`):

| Notebook | What it does |
|---|---|
| `model_no_storage_no_emission` | Baseline: minimum-cost dispatch without storage or carbon price |
| `model_no_storage_emission_pareto` | Cost vs. emissions frontier without storage (β sweep, checked against MultiObjectiveAlgorithms.jl) |
| `model_storage` | Adds batteries. Results at β = 0, frontier with vs. without storage, and a run capped at ERCOT's actual output by fuel |
| `model_storage_*dense_pareto` | Dense β sweep and exact search for every kink in the storage frontier |
| `model_vs_ercot` | Compares the model with ERCOT's actual fuel mix and battery operation |

Each model has two versions, which differ only in how wind and solar availability is set:

- `*_changed_renewables.ipynb` (**current**): ERCOT's actual hourly output, split across our plants in proportion to nameplate capacity. Results are in `model/output/new_results_from_changed_renewables/`.
- Without the suffix (original): hourly capacity factor × each plant's nameplate. Results are in `model/output/`. This version understates solar, because the capacity factors are based on ERCOT's larger installed fleet.

## How to run

1. Install Julia 1.12 and a Gurobi license (free academic licenses are available).
2. Install the packages:
   ```
   cd model
   julia --project=. -e 'using Pkg; Pkg.instantiate()'
   ```
   To run the notebooks in Jupyter, also install IJulia and select the Julia 1.12 kernel.
3. Run the notebooks in this order, since later notebooks read earlier results:
   1. `model_no_storage_no_emission`
   2. `model_no_storage_emission_pareto`
   3. `model_storage`
   4. `model_storage_*dense_pareto`
   5. `model_vs_ercot` (current version only)

   Run times on a laptop (Apple M-series, 24 GB): 1–4 minutes for each no-storage notebook, 3–11 minutes for `model_storage`, and 20–25 minutes for the dense sweep.

To rebuild the cleaned data, run the scripts in `Data Processing/cleaning/` (`python <script>.py --help` lists the options). Start with `merge_ercot.py`, then `distance_matrix.py`.
