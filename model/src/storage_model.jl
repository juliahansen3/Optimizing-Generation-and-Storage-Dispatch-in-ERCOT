# Storage LP solved exactly by column generation on the generator -> battery arcs.
# Used by model_storage*.ipynb and model_storage*_dense_pareto.ipynb.
using JuMP, Gurobi

const TOL_RC = 1e-6     # $/MWh, smallest reduced cost accepted as optimal
const PENALTY = 1000.0  # $/MWh on unserved demand (capped run only)

# Build the restricted LP with all generator -> zone and battery -> zone arcs and,
# for each battery, its n0 nearest generators of each technology.
function build_storage_model(d; n0 = 5)
    I, J, K, T = length(d.ids), length(ZONES), length(d.bids), length(d.hours)
    model = direct_model(Gurobi.Optimizer())
    set_silent(model)

    @variable(model, x[1:I, 1:J, 1:T] >= 0)              # generator -> zone
    @variable(model, z[1:K, 1:J, 1:T] >= 0)              # battery -> zone (discharge)
    @variable(model, 0 <= s[k in 1:K, 1:T] <= d.S[k])    # state of charge, s[k,0] = 0

    # Generator -> battery columns y are added later by add_arc!
    @constraint(model, demand[j in 1:J, t in 1:T], sum(x[:, j, t]) + sum(z[:, j, t]) >= d.D[j, t])
    @constraint(model, capacity[i in 1:I, t in 1:T], sum(x[i, :, t]) <= d.cap[i, t])
    @constraint(model, charge[k in 1:K, t in 1:T], zero(AffExpr) <= d.Pch[k])
    @constraint(model, discharge[k in 1:K, t in 1:T], sum(z[k, :, t]) <= d.Pdis[k])
    @constraint(model, balance[k in 1:K, t in 1:T], s[k, t] - (t > 1 ? s[k, t-1] : 0.0) + sum(z[k, :, t]) == 0)

    m = (; model, d, x, z, s, demand, capacity, charge, balance, I, J, K, T,
         y = Dict{Tuple{Int,Int},Vector{VariableRef}}(),
         tf = [findfirst(==(s), d.TECHS) for s in d.tech],  # technology index of each generator
         β = Ref(0.0), capped = Ref(false), extra = Dict{Symbol,Any}())
    for k in 1:K, tech in d.TECHS
        idx = findall(==(tech), d.tech)
        foreach(i -> add_arc!(m, i, k), idx[sortperm(d.dIK[idx, k])][1:min(n0, end)])
    end
    m
end

ycost(m, i, k, β) = m.d.c[i] + m.d.α * m.d.dIK[i, k] + β * m.d.e[i]

# Add generator i -> battery k for all hours
function add_arc!(m, i, k)
    v = @variable(m.model, [1:m.T], lower_bound = 0, base_name = "y[$i,$k]")
    for t in 1:m.T
        set_normalized_coefficient(m.capacity[i, t], v[t], 1.0)
        set_normalized_coefficient(m.charge[k, t], v[t], 1.0)
        set_normalized_coefficient(m.balance[k, t], v[t], -m.d.η)
        set_objective_coefficient(m.model, v[t], ycost(m, i, k, m.β[]))
        m.capped[] && set_normalized_coefficient(m.extra[:techcap][m.tf[i], t], v[t], 1.0)
    end
    m.y[(i, k)] = v
end

# Objective C(x) + β E(x)
function set_beta!(m, β)
    d, x, z = m.d, m.x, m.z
    m.β[] = β
    pen = m.capped[] ? m.extra[:unserved] : VariableRef[]
    @objective(m.model, Min,
        sum((d.c[i] + d.α * d.dIJ[i, j] + β * d.e[i]) * x[i, j, t] for i in 1:m.I, j in 1:m.J, t in 1:m.T) +
        sum(ycost(m, i, k, β) * v[t] for ((i, k), v) in m.y for t in 1:m.T) +
        sum(d.α * d.dKJ[k, j] * z[k, j, t] for k in 1:m.K, j in 1:m.J, t in 1:m.T) +
        sum(PENALTY * u for u in pen; init = zero(AffExpr)))
end

# Reduced cost of every generator -> battery variable, in the model or not
function reduced_costs(m, β)
    π, σ, μ = dual.(m.capacity), dual.(m.charge), dual.(m.balance)
    ν = m.capped[] ? dual.(m.extra[:techcap]) : zeros(length(m.d.TECHS), m.T)
    [ycost(m, i, k, β) - π[i, t] - σ[k, t] + m.d.η * μ[k, t] - ν[m.tf[i], t] for i in 1:m.I, k in 1:m.K, t in 1:m.T]
end

# Solve, add every arc with a negative reduced cost, repeat. Stops when all reduced costs >= 0 (optimal).
function solve_cg!(m, β; verbose = true)
    set_beta!(m, β)
    log = DataFrame(iteration = Int[], objective = Float64[], solve_s = Float64[], arcs = Int[],
                    min_reduced_cost = Float64[], arcs_added = Int[])
    for it in 1:50
        optimize!(m.model)
        @assert termination_status(m.model) == MOI.OPTIMAL
        rc = reduced_costs(m, β)
        new = [(i, k) for i in 1:m.I, k in 1:m.K if !haskey(m.y, (i, k)) && minimum(@view rc[i, k, :]) < -TOL_RC]
        push!(log, (it, objective_value(m.model), solve_time(m.model), length(m.y), minimum(rc), length(new)))
        verbose && println("iteration $it: objective = $(round(objective_value(m.model), digits = 2)), ",
                           "arcs = $(length(m.y)), min reduced cost = $(round(minimum(rc), sigdigits = 3)), adding $(length(new))")
        isempty(new) && return log
        foreach(a -> add_arc!(m, a...), new)
    end
    error("Column generation did not converge in 50 iterations")
end

# Current solution as arrays plus cost and emission totals
function solution(m)
    d = m.d
    X, Zv, Sv = value.(m.x), value.(m.z), value.(m.s)
    Yg, Yk, ydist = zeros(m.I, m.T), zeros(m.K, m.T), 0.0     # charging by generator / by battery
    for ((i, k), v) in m.y, t in 1:m.T
        q = value(v[t])
        q == 0 && continue
        Yg[i, t] += q
        Yk[k, t] += q
        ydist += d.α * d.dIK[i, k] * q
    end
    gen   = dropdims(sum(X; dims = 2); dims = 2) .+ Yg
    toZ   = dropdims(sum(X; dims = 1); dims = 1)
    fromB = dropdims(sum(Zv; dims = 1); dims = 1)
    dis   = dropdims(sum(Zv; dims = 2); dims = 2)
    xdist = d.α * sum(d.dIJ[i, j] * X[i, j, t] for i in 1:m.I, j in 1:m.J, t in 1:m.T)
    zdist = d.α * sum(d.dKJ[k, j] * Zv[k, j, t] for k in 1:m.K, j in 1:m.J, t in 1:m.T)
    gen_cost = sum(d.c .* gen)
    (; X, Zv, Sv, Yg, Yk, gen, toZ, fromB, dis, gen_cost, ydist, zdist,
       dist_cost = xdist + ydist + zdist, cost = gen_cost + xdist + ydist + zdist, E = sum(d.e .* gen),
       objective = objective_value(m.model), λ = dual.(m.demand))
end

# Cap each technology's hourly output (to zones + into batteries) at ERCOT's actual output G[f, t].
# Unserved demand is allowed at PENALTY $/MWh so the model stays feasible.
function cap_at_ercot!(m, G)
    gens_of = [findall(==(f), m.tf) for f in eachindex(m.d.TECHS)]
    arcs_of = [[v for ((i, k), v) in m.y if m.tf[i] == f] for f in eachindex(m.d.TECHS)]
    m.extra[:techcap] = @constraint(m.model, [f in eachindex(m.d.TECHS), t in 1:m.T],
        sum(m.x[i, j, t] for i in gens_of[f], j in 1:m.J) + sum(v[t] for v in arcs_of[f]; init = zero(AffExpr)) <= G[f, t])
    m.extra[:unserved] = @variable(m.model, [1:m.J, 1:m.T], lower_bound = 0)
    for j in 1:m.J, t in 1:m.T
        set_normalized_coefficient(m.demand[j, t], m.extra[:unserved][j, t], 1.0)
    end
    m.capped[] = true
end
