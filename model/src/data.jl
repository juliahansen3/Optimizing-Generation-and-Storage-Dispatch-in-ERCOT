# Shared inputs for every notebook in model/.
using CSV, DataFrames, TOML

const REPO  = normpath(joinpath(@__DIR__, "..", ".."))
const DATA  = joinpath(REPO, "Data Processing", "Data", "cleaned_data")
const ZONES = ["COAST", "EAST", "FWEST", "NORTH", "NCENT", "SOUTH", "SCENT", "WEST"]
const SHORT = Dict("Natural Gas - Combined Cycle" => "Gas CC", "Natural Gas - Non-Combined Cycle" => "Gas non-CC")
const COLORS = Dict("Natural Gas - Combined Cycle" => "#2a78d6", "Wind" => "#eb6834", "Solar" => "#1baf7a",
                    "Natural Gas - Non-Combined Cycle" => "#eda100", "Coal" => "#e87ba4", "Nuclear" => "#008300",
                    "Hydro" => "#6250d6")
const STACK = ["Nuclear", "Hydro", "Coal", "Natural Gas - Combined Cycle", "Natural Gas - Non-Combined Cycle", "Wind", "Solar"]

short(s) = get(SHORT, s, s)
readcsv(f; kw...) = CSV.read(joinpath(DATA, f), DataFrame; stripwhitespace = true, kw...)
const HOUR = Dict(Symbol("Hour Ending") => String)

# Output folder for a notebook. Results with ERCOT-actual renewables go under new_results_from_changed_renewables/.
function output_dir(name, renewables)
    dir = renewables == :output ? joinpath(@__DIR__, "..", "output", "new_results_from_changed_renewables", name) :
                                  joinpath(@__DIR__, "..", "output", name)
    mkpath(normpath(dir))
end

# Load generators, demand, costs, emissions and distances (and batteries if storage = true).
# renewables = :output   wind/solar available = ERCOT actual output / fleet nameplate * plant nameplate
# renewables = :cf       wind/solar available = capacity factor * plant nameplate (original version)
function load_data(; renewables = :output, storage = false)
    config = TOML.parsefile(joinpath(REPO, "config.toml"))
    gens = readcsv("generators_2025-08-04.csv"; types = Dict(:id => String))
    load = readcsv("native_load_2025_cleaned.csv"; types = HOUR)
    fuel = readcsv("Fuel_costs.csv")
    emis = readcsv("emission_costs.csv")
    dist = readcsv("distance_generator_zone.csv"; types = Dict(:generator_id => String))
    rename!(fuel, strip.(replace.(names(fuel), '﻿' => "")))

    hours = String.(load[!, "Hour Ending"])
    tech  = String.(gens[!, "Energy Source"])
    @assert nrow(gens) == 679 && allunique(gens.id)
    @assert length(hours) == 168 && allunique(hours)
    @assert dist.generator_id == gens.id

    cost_of = Dict(r.energy_source => Float64(r.marginal_cost_usd_per_mwh) for r in eachrow(fuel))
    emis_of = Dict(r.energy_source => r.value / 1000 for r in eachrow(emis))     # gCO2eq/kWh -> t/MWh

    # Hourly capacity (MWh): summer capacity for dispatchable plants, weather-dependent for wind and solar
    nameplate = Float64.(gens[!, "Nameplate Capacity (MW)"])
    summer    = Float64.(gens[!, "Summer Capacity (MW)"])
    if renewables == :output
        ren = readcsv("renewable_output_2025_08_04.csv"; types = HOUR)
        @assert ren[!, "Hour Ending"] == hours
        avail = Dict("Solar" => ren.solar_output_mw ./ sum(nameplate[tech .== "Solar"]),
                     "Wind"  => ren.wind_output_mw  ./ sum(nameplate[tech .== "Wind"]))
    else
        cf = readcsv("renewable_capacity_factors.csv"; types = HOUR)
        @assert cf[!, "Hour Ending"] == hours
        avail = Dict("Solar" => cf.solar_capacity_factor, "Wind" => cf.wind_capacity_factor)
    end
    cap = [haskey(avail, tech[i]) ? avail[tech[i]][t] * nameplate[i] : summer[i] for i in 1:nrow(gens), t in 1:168]

    d = (; hours, tech, ids = gens.id, cost_of, emis_of,
         c = [cost_of[s] for s in tech], e = [emis_of[s] for s in tech],
         dIJ = Matrix{Float64}(dist[!, ZONES]),
         D = permutedims(Matrix{Float64}(load[!, ZONES])),                         # zones x hours, MWh
         cap, α = config["transmission"]["alpha"], η = config["storage"]["eta"],
         TECHS = sort(unique(tech); by = s -> (cost_of[s], s)))                   # merit order
    storage || return d

    bat = readcsv("energy_storage_2025_08_04.csv"; types = Dict(:id => String))
    dgs = readcsv("distance_generator_storage.csv"; types = Dict(:generator_id => String))
    dsz = readcsv("distance_storage_zone.csv"; types = Dict(:battery_id => String))
    @assert nrow(bat) == 177 && dgs.generator_id == gens.id && dsz.battery_id == bat.id
    merge(d, (; bids = bat.id,
                dIK = Matrix{Float64}(dgs[!, bat.id]),
                dKJ = Matrix{Float64}(dsz[!, ZONES]),
                Pch = Float64.(bat[!, "Maximum Charge Rate (MW)"]),
                Pdis = Float64.(bat[!, "Maximum Discharge Rate (MW)"]),
                S = Float64.(bat[!, "Nameplate Energy Capacity (MWh)"])))
end

day_ticks(hours) = (1:24:length(hours), [h[1:5] for h in hours[1:24:end]])
