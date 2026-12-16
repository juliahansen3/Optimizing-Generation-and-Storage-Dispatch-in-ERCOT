# Optimizing Generation and Storage Dispatch in ERCOT

Course project for MIT 15.C57 – Optimization Methods. We model generation and battery storage dispatch on the ERCOT (Texas) grid as an optimization problem to meet electricity demand at minimum cost and minimal emissions.

## Data

Located in `Data Processing/Data/`:

- **Generator_Y2025.csv** – EIA-860 generator data
- **Plant_Y2025.csv** – EIA-860 plant data
- **Native_Load_2025.csv** – ERCOT hourly load by weather zone
- **Energy_STorage_Y2025.csv** - EIA-860 battery storage data 
- **solar_capacity.csv** - ERCOT solar capacity data, generated electricity is post curtailement 
- **wind_capacity.csv** - ERCOT wind capacity data, generated electricity is post curtailement 