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

## 1a. Two ways to write the same model

- **Authored (`pva_model() |> step_*()`), the default for routine biology.** Inputs (parameters, rate tables, initial cohorts, custom-field defaults) are held apart from an ordered pipeline of steps, and rules are one-sided formulas. `compile_scenario()` checks every name, derives each process's `requires`, and returns an ordinary `pva_scenario`. Prefer it whenever the rules are expressions over parameters, population fields, globals, `time`, `N` and `rate()` lookups: it removes the hand-typed `requires`, `params = list(...)` and `init_fun` that agents most often get wrong, and it gives a parameter-provenance audit for free.
- **Native (`scenario_spec(processes = list(...))`).** Use it for anything a pure formula cannot say: random draws beyond `env_ar1()`, stateful or iterative rules, bespoke selection. Mix the two freely: `step_process()` inserts a native or custom process at an exact position, and any step argument also accepts an R callback of the constructor's signature.

Authored-model rules that matter:

1. A formula may contain only: declared parameters; population fields; globals written by an earlier step or started in `pva_model(globals = )`; `time`, `dt`, `n_steps`, `N`; `rate("<column>")` (options `table = `, `missing_sex = "zero"`, `by = `); operators, `[`, `if`/`ifelse`; and the pure functions listed in `?lifecycle_steps` (including `shift_logit()`, `inbreeding_multiplier()`, the density multipliers and `patch_counts(patches)`). Allowlisted functions may be namespace-qualified, for example `stats::plogis()`. Formulas reject assignments, function definitions and RNG calls.
2. Names must be unambiguous across parameters, fields, globals and the reserved words `time`, `dt`, `n_steps`, `N`, `observed`, `rate`. Do not name a parameter `age` or `N`.
3. `~` binds tighter than `<-` and `=`, so there is no way to write an assignment in a formula by accident; a formula must be one-sided.
4. A formula that reads only parameters is folded to a constant at compile time. Constructor-time helper arguments (`env_ar1(sd = ~env_sd)`, `litter_binomial(~size, ~mean)`, `step_pairing(capacity = ~K_pairs)`, `step_dispersal(transition = ~moves)`) must fold.
5. A comparison used as a probability is 0 or 1 (`~ age >= maturity`). Inside `survey_quota()`, `observed` and `obs$count` give the count. The record also exposes `obs$visited`, `obs$ids` and `obs$time`. Put the survey before its quota.
6. Declare every custom field once in `pva_model(fields = list(mate_id = NA_integer_))` with a typed default. Newborns and released animals get the defaults; use `inherit = "patch_id"` for fields copied from the mother.
7. `enabled = ~flag` selects steps at compile time. An enabled `step_process()` factory runs once per compilation and must construct its process deterministically. With a Box–Muller caller, OpenPVA inspects user initializers and factories in a fresh R worker so a callback that resets the RNG preserves the caller’s pending normal draw. `when` schedules a step by zero-based interval, formula or callback. A skipped survey records `survey_skip` and clears the observation. A skipped catastrophe writes `FALSE` to its flag. Give a scheduled environmental global an initial value in `globals` if later steps need to read it on every interval.
8. Overrides (`compile_scenario(model, overrides = list(...))`, or design columns in `run_pva_ensemble(design, build = model)`) must name a parameter **and** be able to matter: overriding a parameter used only by a disabled step is an error. In a design, set such cells to `NA`. Declared parameters take precedence over descriptive columns (`label`, `scenario`) and may also define a `seed_by` block. A named list of structural alternatives reserves `model` for selection.
9. In a parameter-evidence CSV, read `value` as text (for example, `read.csv(path, colClasses = c(value = "character"))`) and use `type = "character"` on rows containing codes such as `001`. Numeric and logical rows may specify their types too.
10. Cohort tables expand in row order; the `(age, females, males)` layout lists all females first. Random draws are taken in individual order, so two models are bit-identical only if their initial individuals are in the same order.
11. Bit-identity with a hand-written model is the expected standard, not an approximation: write the formula in the same arithmetic order as the native expression.

## 2. Exact signatures and common parameter traps

Verify argument names against live formals (`args(OpenPVA::fn)`). The most frequent signature mistakes agents make:

| Function | Exact signature / key arguments | Common trap to avoid |
|---|---|---|
| `env_ar1()` | `env_ar1(sd = 1, phi = 0, cor = NULL, names = NULL)` | Autocorrelation is `phi` (not `rho`), with `abs(phi) < 1`. |
| `catastrophe_process()` | `catastrophe_process(probability, mortality = NULL, eligible = NULL, name = "catastrophe", ...)` | Effect argument is `mortality` (fraction killed, or function), not `survival_multiplier`. |
| `ceiling_density_multiplier()` | `ceiling_density_multiplier(n, capacity)` | Second argument is `capacity` (not `ceiling` or `K`). |
| `beverton_holt_multiplier()` / `ricker_multiplier()` | `beverton_holt_multiplier(n, capacity, growth)` / `ricker_multiplier(n, capacity, growth)` | Requires `growth >= 1` (`growth = 1` returns `1`). Both divide the *affected vital rate* by `growth` at `n == capacity`. For uniform fertility scaling, pass `growth = R0` (not per-interval or annual `lambda`) for replacement at capacity; calibrate other feedback structures with `life_table_metrics()`. |
| `assign_process()` / `step_assign()` | `step_assign(model, field, value, ..., event = "assigned", ..., role = NULL)` | When `role = NULL`, retains inferred role (usually `"management"`, or `"spatial"` for `"patch_id"`). Pass `role = "demography"` when assigning biological transitions such as egg hatching or maturation. |
| `step_dispersal()` | `step_dispersal(model, transition = NULL, destination = NULL, patches = NULL, ...)` | `transition` folds a static matrix at compile time. For runtime/time-varying movement matrices, store the matrix in `state$globals` via `step_environment()` and pass a `destination` callback with `requires = "globals.<name>"` and `uses = character()`. |
| `summarise_pva()` / `summarise_trajectory()` / `plot(run)` | `summarise_pva(result, ..., dt = NULL)` / `plot(run, ..., time_axis = c("auto", "elapsed", "interval"))` | Existing `year`, `horizon` and `time_to_threshold_*` columns remain integer interval indices for compatibility; `dt`, `elapsed`, `horizon_elapsed` and `elapsed_to_threshold_*` report elapsed time using `dt` (automatically for `pva_run`, `NA_real_` on bare census frames unless `dt` is passed). `plot(run)` defaults to elapsed time (`xlab = "Elapsed time"`); pass `time_axis = "interval"` or an explicit `xlab = "Years"`. |
| `reproduction_process()` | `reproduction_process(breeding_probability, litter_size, offspring_sex, mate = NULL, require_mate = !is.null(mate), newborn_fields = NULL, newborn_field_names = character(), inherit = character(), ...)` | When the population has custom user columns (e.g. `mate_id`, `patch_id`), list their names in `newborn_field_names` (or `inherit`) and return them from `newborn_fields`. |
| `age_sex_rate()` | `age_sex_rate(table, value, missing_sex = c("error", "zero"), by = NULL)` | Pass `missing_sex = "zero"` for female-only fecundity tables in a two-sex population. Tables may use `age_min`/`age_max` or an `age` column (`"0"`, `"1-2"`, `"3+"`), and `sex = "All"`. |
| `pva_model()` | `pva_model(params = list(), rates = NULL, init, n_steps, fields = list(), globals = list(), name = "model", dt = 1, pedigree = FALSE, n_loci = 0L, mate_field = NULL, initial_census = TRUE)` | `init` and `n_steps` are required. `initial_census = TRUE` reuses the model's last `step_census()` for year zero. For a dynamic `init`, the compiler checks one isolated draw. Replicates call the initializer afresh. |
| `compile_scenario()` | `compile_scenario(model, overrides = list(), n_runs = 100L, seed = NULL, name = NULL, validation = c("strict", "fast"))` | Compilation always validates the field plan. The chosen mode becomes the scenario's default for `run_scenario()`, where an explicit `validation` argument overrides it. |
| `step_survival()` | `step_survival(model, probability, eligible = NULL, cause = "natural", stage = NULL, post_share = NULL, field = "survival_draw", name, when = TRUE, enabled = TRUE, requires = character(), uses = NULL)` | `stage = "pre"`/`"post"` with `post_share` gives staged survival. `requires` is needed only for R callbacks, never for formulas. |
| `step_introduce()` | `step_introduce(model, count, fields, source = "introduction", name = "introduction", ...)` | `fields` is a plain list recycled over the releases, e.g. `list(sex = c("F", "M"), age = 2L)`; model `fields` defaults fill the rest. |
| `step_process()` | `step_process(model, process, enabled = TRUE, when = TRUE, uses = NULL)` | Supply a `pva_process` or a deterministic factory `function(params)`. For indirect parameter reads, declare their names in `uses`. A callback needs `requires` for its state reads. Its actual outputs are checked during execution. |
| `survey_process()` / `survey_quota()` | `survey_process(detection, eligible = NULL, when = TRUE, field = "survey", ...)` and `survey_quota(rule, field = "survey", on_skip = "error")` | Place `survey_process()` **before** the management process consuming `survey_quota()`. On unvisited intervals (`when`), `on_skip = "error"` intentionally errors unless set to a count (e.g. `0L`) or callback. |
| `run_pva_ensemble()` | `run_pva_ensemble(design, build, n_runs, summarise = NULL, seed = NULL, seed_by = NULL, ...)` | `build` is a `pva_model`, a named list of models (with a `model` design column), or a function of **one** argument (`row`, a named list of the design row) returning a list containing `init_fun`, `processes`, and `n_steps`. A builder that returns a `scenario_spec()` works because it is such a list, but its own `n_runs`, `seed` and `name` are ignored. |
| `pva_state(..., mate_field = ...)` | `pva_state(population, globals = list(), pedigree = FALSE, kinship = NULL, max_dense_kinship = 2000L, n_loci = 0L, mate_field = NULL)` | Initial female `mate_field` IDs must reference living initial males. Use `mate_field` whenever sires may die between mating and birth across intervals. |

## 3. Standard agent verification workflow

Never present stochastic PVA results without running these five checks in order:

1. **Validate and visually inspect the lifecycle before simulating:**
   For an authored model, `describe_model(model)` prints the cohorts, each step's formulas with bound values and the parameter table (check that nothing you meant to use is `unused`), and `describe_lifecycle(model)` / `plot(model)` give the process view. For a hand-written scenario:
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
   In `run_pva_ensemble()`, `seed_by = NULL` assigns a distinct seed to every row. `seed_by = TRUE` pairs every row on one seed, and `seed_by = "climate"` pairs management strategies within each climate regime. Pairing aligns the *starting* replicate streams only: environmental draws share substream 0 with demography, so paired rows' environmental sequences diverge once their populations differ. Do not describe paired runs as experiencing identical years.
5. **Preserve provenance and uncertainty:**
   Report `p_ever_below` with Wilson limits (`p_ever_below_lower`, `p_ever_below_upper`), `ema` / `ema_mcse`, `n_runs`, `seed`, and `attr(ensemble, "provenance")`. Subsetting `ensemble[, cols]` retains class `pva_ensemble` and its `provenance` attribute.

## 4. Minimal composition templates

### Authored model: tables, steps, audit, paired ensemble

```r
library(OpenPVA)

rates <- data.frame(age = c("0", "1", "2+"), sex = "All",
                    p_surv = c(0.55, 0.85, 0.85), p_breed = c(0, 0, 0.8), litter = c(0, 0, 1.15))

model <- pva_model(
  params = list(env_sd = 0.35, env_phi = 0.4, capacity = 90, lethal_equivalents = 3.14,
                maturity = 2, detect = 0.7, trigger = 24, release_size = 6, releases = TRUE),
  rates = rates,
  init = data.frame(sex = rep(c("F", "M"), each = 15L), age = rep(1:5, 6L)),
  n_steps = 40L, pedigree = TRUE, n_loci = 10L, name = "island-adaptive"
) |>
  step_environment(env = env_ar1(sd = ~ env_sd, phi = ~ env_phi)) |>
  step_survival(~ shift_logit(rate("p_surv"), env) *
                  ceiling_density_multiplier(N, capacity) *
                  inbreeding_multiplier(pedigree_F, lethal_equivalents)) |>
  step_age() |>
  step_reproduction(~ rate("p_breed"), litter_poisson(~ rate("litter")),
                    offspring_sex_bernoulli(0.5),
                    mate = mate_min_kinship(~ age >= maturity, max_kinship = 0.25)) |>
  step_survey(~ detect, when = ~ time %% 2 == 0, field = "obs", enabled = ~ releases) |>
  step_introduce(survey_quota(~ if (observed < trigger) release_size else 0,
                              field = "obs", on_skip = 0L),
                 fields = list(sex = c("F", "M"), age = 2L),
                 name = "adaptive_release", enabled = ~ releases) |>
  step_census(genetic_metrics())

describe_model(model)                                   # audit first
scenario <- compile_scenario(model, n_runs = 200L, seed = 2026L)
smoke <- run_scenario(scenario)
stopifnot(all(summarise_accounting(smoke)$reconciled))

design <- data.frame(label = c("no action", "release 6", "release 10"),
                     releases = c(FALSE, TRUE, TRUE), release_size = c(NA, 6, 10))
ensemble <- run_pva_ensemble(design, model, n_runs = 200L, seed = 2026L, seed_by = TRUE,
                             summarise = function(run, row) summarise_pva(run, threshold = 15))
```

The native template below builds the same kind of model by hand.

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
