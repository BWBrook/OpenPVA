# Agent Modelling Guide for OpenPVA

This guide is for AI coding agents (and human script authors) building, checking, and running Population Viability Analyses with **OpenPVA**. For package development rules inside this repository, see [`AGENTS.md`](../AGENTS.md); for formal engine invariants, see [`docs/design/lifecycle_process_contract.md`](design/lifecycle_process_contract.md).

## 1. Core mental model

1. **A lifecycle is an ordinary ordered R list of `pva_process()` objects.** Order is biology: putting `survival_process()` before `age_process()` models pre-ageing mortality; putting `reproduction_process()` before `census_process()` produces a post-breeding census.
2. **State is columnar and explicit.** `pva_state()` holds:
   - `population`: named list of equal-length plain atomic vectors (no vector `names` or S3 attributes) for living individuals. Core fields are `id`, `sex` (`"F"`/`"M"`), `age` (non-negative integer), `alive`, `mother_id`, `father_id`, `origin`, `entry_time` (plus engine-owned `pedigree_F` when `pedigree = TRUE`).
   - `globals`: named list of shared interval/scenario variables (e.g. environmental anomalies, catastrophe flags, survey records).
   - Engine-owned internals: `next_id`, `kinship`, `markers` (`n_loci > 0`), `sires` (`mate_field`), and `survey_seed`. Never mutate these directly.
3. **Every process declares what it touches:** `requires`, `writes`, and `creates` (`population.<field>` or `globals.<name>`). In default `validation = "strict"`, undeclared mutations or unreconciled births/deaths/removals/introductions halt immediately and name the offending process.
4. **RNG is owned by the engine.** `run_scenario()` preassigns one L'Ecuyer-CMRG stream per replicate (`seed`), giving bit-identical results across serial, fork, and PSOCK workers while restoring the caller's `.Random.seed` and pending Box–Muller normal. Neutral-locus segregation uses an isolated substream; `survey_process()` uses isolated substream 5.

## 2. Exact signatures and common parameter traps

Verify argument names against live formals (`args(OpenPVA::fn)`). The most frequent signature mistakes agents make:

| Function | Exact signature / key arguments | Common trap to avoid |
|---|---|---|
| `env_ar1()` | `env_ar1(sd = 1, phi = 0, cor = NULL, names = NULL)` | Autocorrelation is `phi` (not `rho`), with `abs(phi) < 1`. |
| `catastrophe_process()` | `catastrophe_process(probability, mortality = NULL, eligible = NULL, name = "catastrophe", ...)` | Effect argument is `mortality` (fraction killed, or function), not `survival_multiplier`. |
| `ceiling_density_multiplier()` | `ceiling_density_multiplier(n, capacity)` | Second argument is `capacity` (not `ceiling` or `K`). |
| `beverton_holt_multiplier()` | `beverton_holt_multiplier(n, capacity, growth)` | Requires `growth >= 1` (`growth = 1` returns `1`). |
| `reproduction_process()` | `reproduction_process(breeding_probability, litter_size, offspring_sex, mate = NULL, require_mate = !is.null(mate), newborn_fields = NULL, newborn_field_names = character(), inherit = character(), ...)` | When the population has custom user columns (e.g. `mate_id`, `patch_id`), list their names in `newborn_field_names` (or `inherit`) and return them from `newborn_fields`. |
| `age_sex_rate()` | `age_sex_rate(table, value, missing_sex = c("error", "zero"))` | Pass `missing_sex = "zero"` for female-only fecundity tables in a two-sex population. |
| `survey_process()` / `survey_quota()` | `survey_process(detection, eligible = NULL, when = TRUE, field = "survey", ...)` and `survey_quota(rule, field = "survey", on_skip = "error")` | Place `survey_process()` **before** the management process consuming `survey_quota()`. On unvisited intervals (`when`), `on_skip = "error"` intentionally errors unless set to a count (e.g. `0L`) or callback. |
| `run_pva_ensemble()` | `run_pva_ensemble(design, build, n_runs, summarise = NULL, seed = NULL, seed_by = NULL, ...)` | `build` takes **one** argument (`row`, a named list of the design row) and returns a list containing `init_fun`, `processes`, and `n_steps` (a `scenario_spec()` object works because it is such a list). |
| `pva_state(..., mate_field = ...)` | `pva_state(population, globals = list(), pedigree = FALSE, kinship = NULL, max_dense_kinship = 2000L, n_loci = 0L, mate_field = NULL)` | Initial female `mate_field` IDs must reference living initial males. Use `mate_field` whenever sires may die between mating and birth across intervals. |

## 3. Standard agent verification workflow

Never present stochastic PVA results without running these five checks in order:

1. **Validate and visually inspect the lifecycle before simulating:**
   ```r
   init_state <- scenario$init_fun()
   if (!inherits(init_state, "pva_state")) init_state <- pva_state(init_state)
   validate_processes(scenario$processes, init_state)
   lc <- describe_lifecycle(scenario, state = init_state)
   print(lc)
   plot(lc)                       # base-R flow diagram
   cat(format_lifecycle(lc, "mermaid"), "\n")
   ```
2. **Check deterministic expectations against `life_table_metrics()`:**
   Verify λ, R₀, and `generation_time` match the intended vital rates and census convention (`timing = "post_breeding"` vs `"pre_breeding"`, `plus_group = TRUE/FALSE`) before interpreting stochastic risk.
3. **Run a small smoke test under `validation = "strict"` and verify accounting:**
   ```r
   smoke <- run_scenario(scenario, validation = "strict")
   stopifnot(all(summarise_accounting(smoke)$reconciled))
   ```
   Only switch to `validation = "fast"` for large production runs *after* `strict` passes cleanly.
4. **Use common random numbers when comparing management or structural options:**
   In `run_pva_ensemble()`, `seed_by = NULL` assigns a distinct seed to every row. To share common replicate streams across strategies, include a shared grouping column in `design` and pass it to `seed_by` (e.g., a constant column `pair = 1L` with `seed_by = "pair"` to pair every row, or `seed_by = "climate"` to pair management strategies within each climate regime).
5. **Preserve provenance and uncertainty:**
   Report `p_ever_below` with Wilson limits (`p_ever_below_lower`, `p_ever_below_upper`), `ema` / `ema_mcse`, `n_runs`, `seed`, and `attr(ensemble, "provenance")`. Subsetting `ensemble[, cols]` retains class `pva_ensemble` and its `provenance` attribute.

## 4. Minimal composition templates

### Two-sex stochastic model with environment, pedigree, and adaptive survey

```r
library(OpenPVA)

make_scenario <- function(n_runs = 200L, seed = 2026L) {
  init_fun <- function() {
    pva_state(
      pva_population(sex = rep(c("F", "M"), each = 15L), age = rep(1:5, 6L)),
      pedigree = TRUE,
      n_loci = 10L
    )
  }

  processes <- list(
    environment_process(list(env = env_ar1(sd = 0.35, phi = 0.4))),
    survival_process(
      probability = function(pop, state, context, params) {
        base <- ifelse(pop$age == 0L, 0.55, 0.85)
        dens <- ceiling_density_multiplier(length(pop$id), capacity = 90)
        inb  <- inbreeding_multiplier(pop$pedigree_F, lethal_equivalents = 3.14)
        shift_logit(base, state$globals$env) * dens * inb
      },
      requires = c("population.age", "population.pedigree_F", "globals.env")
    ),
    age_process(),
    reproduction_process(
      breeding_probability = function(pop, state, context, params) as.numeric(pop$age >= 2L) * 0.8,
      litter_size = litter_poisson(1.15),
      offspring_sex = offspring_sex_bernoulli(0.5),
      mate = mate_min_kinship(function(pop, state, context, params) pop$age >= 2L, max_kinship = 0.25),
      requires = "population.age"
    ),
    survey_process(detection = 0.70, when = seq.int(0L, 39L, by = 2L), field = "obs"),
    introduction_process(
      count = survey_quota(
        rule = function(obs, state, context, params) if (obs$count < 24L) 6L else 0L,
        field = "obs",
        on_skip = 0L
      ),
      fields = function(n, state, context, params) {
        list(sex = rep(c("F", "M"), length.out = n), age = rep(2L, n))
      },
      name = "adaptive_release"
    ),
    census_process(genetic_metrics())
  )

  scenario_spec(
    name = "island-adaptive",
    n_runs = n_runs,
    n_steps = 40L,
    init_fun = init_fun,
    processes = processes,
    initial_census = census_process(genetic_metrics()),
    seed = seed
  )
}
```

### Custom process respecting the strict contract

```r
selective_cull <- pva_process(
  name = "selective_cull",
  run = function(state, context, params) {
    pop <- state$population
    eligible <- which(pop$age >= params$min_age)
    n_take <- min(length(eligible), params$quota)
    if (!n_take) return(pva_result(state))
    chosen <- eligible[order(pop$age[eligible], decreasing = TRUE)][seq_len(n_take)]
    state$population$alive[chosen] <- FALSE
    pva_result(state, pva_events("removal", n_take, "selective_cull"))
  },
  params = list(min_age = 5L, quota = 2L),
  requires = "population.age",
  writes = "population.alive",
  description = "Remove up to quota oldest individuals above min_age."
)
```

## 5. Edge-case checklist

- **Extinct replicates (`N == 0`):** Every custom callback must safely return a length-0 vector or unmodified `pva_result(state)` when `length(pop$id) == 0L`. (Built-in `shift_logit()` and `.per_individual()` handle empty `logical(0)` from `ifelse()` safely.)
- **Repeated standalone `execute_processes()` with surveys:** Always pass the returned `out$state` into the next step; re-entering the same initial state at the same caller RNG position derives the same survey stream.
- **Pedigree scaling:** Dense kinship is used up to `max_dense_kinship = 2000L`, switching automatically to level-batched sparse ancestor tracing above that threshold. Keep `max_dense_kinship` at default unless profiling large populations.
- **Genetics without perturbing demography:** Enabling `n_loci > 0` never alters demographic draws in a seeded run; use `census_process(genetic_metrics())` to record `mean_inbreeding`, `expected_heterozygosity`, and `allelic_richness` over time alongside `n_alive`.
