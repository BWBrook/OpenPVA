# OpenPVA <img src="man/figures/logo.png" align="right" height="150" alt="OpenPVA hex logo" />

<!-- badges: start -->
<p>
  <a href="https://github.com/BWBrook/OpenPVA/actions/workflows/ci-fast.yaml"><img src="https://github.com/BWBrook/OpenPVA/actions/workflows/ci-fast.yaml/badge.svg" alt="Package check" height="20" /></a>
  <a href="https://doi.org/10.5281/zenodo.24521838"><img src="https://zenodo.org/badge/DOI/10.5281/zenodo.24521838.svg" alt="DOI" height="20" /></a>
  <a href="https://github.com/BWBrook/OpenPVA/blob/main/LICENSE"><img src="https://img.shields.io/badge/License-MIT-1B6B78.svg" alt="License: MIT" height="20" /></a>
  <a href="https://www.r-project.org/"><img src="https://img.shields.io/badge/R-%E2%89%A5%204.1.0-276DC3.svg" alt="R >= 4.1.0" height="20" /></a>
</p>
<!-- badges: end -->

> *The modeller defines the biological programme; OpenPVA supplies the execution engine, reusable processes, scientific contracts, and reproducible analysis machinery.*

**OpenPVA** is a composable, individual-based Population Viability Analysis (PVA) engine written in pure base R. Instead of locking your species into a fixed menu-driven lifecycle, you assemble an explicit, ordered list of ordinary R processes—declaring what each step reads, writes, and creates—while the engine protects interval time, individual IDs, exact pedigree inbreeding, cohort accounting, and bit-identical parallel random streams.

<p align="center">
  <img src="man/figures/readme-hero.png" width="100%" alt="OpenPVA 3-panel output showing stochastic population trajectories, cumulative quasi-extinction risk with Wilson intervals, and an ensemble management comparison" />
</p>

*Real OpenPVA output ([`scripts/make_readme_hero.R`](https://github.com/BWBrook/OpenPVA/blob/main/scripts/make_readme_hero.R)): 300 paired replicates of an island population with AR(1) environmental variation, cyclones, exact pedigree inbreeding depression, minimum-kinship mating, and imperfect biennial surveys (`p = 0.70`) triggering adaptive releases.*

## Why OpenPVA

- **Transparent, ordered biology:** A lifecycle is a plain R list of `pva_process()` objects. Repeat, reorder, omit, or add custom processes without touching the engine controller.
- **Engine-owned scientific invariants:** Strict validation after every process reconciles births, deaths, removals, introductions, and cohort stocks; preassigned L'Ecuyer-CMRG streams make serial, fork, and PSOCK parallel runs bit-identical.
- **Exact genetics & adaptive management out of the box:** Exact conditional pedigree inbreeding (dense matrix with automatic switch to level-batched sparse ancestor tracing), non-perturbing neutral-locus gene drop, kinship-aware and seasonal mating with cross-interval sire retention, and isolated-stream imperfect surveys driving management quotas.
- **Pure base R, zero runtime dependency bloat:** `NeedsCompilation: no`, `R (>= 4.1.0)`, and only base/recommended packages at runtime.

## Installation

Install the latest version from GitHub:

```r
# Using remotes or pak
remotes::install_github("BWBrook/OpenPVA")
```

Or install directly from a local checkout:

```sh
R CMD INSTALL .
```

## Quickstart

Build, run, check, and plot a two-sex stochastic PVA in ~25 lines of ordinary R:

```r
library(OpenPVA)

survival <- survival_process(
  probability = function(pop, state, context, params) {
    ifelse(pop$age == 0, params$juvenile, params$adult)
  },
  requires = "population.age",
  params = list(juvenile = 0.52, adult = 0.88)
)

breeding <- reproduction_process(
  breeding_probability = function(pop, state, context, params) as.numeric(pop$age >= 2),
  litter_size = litter_poisson(1.2),
  offspring_sex = offspring_sex_bernoulli(0.5),
  mate = mate_random(function(pop, state, context, params) pop$age >= 2),
  requires = "population.age"
)

scenario <- scenario_spec(
  name = "minimal-example",
  n_runs = 200,
  n_steps = 20,
  init_fun = function() pva_population(sex = rep(c("F", "M"), 10), age = 3),
  processes = list(survival, age_process(), breeding, census_process()),
  initial_census = census_process(),
  seed = 2026
)

result <- run_scenario(scenario)
summarise_pva(result, threshold = 10)
all(summarise_accounting(result)$reconciled)

plot(result, type = "trajectory", threshold = 10)
```

Custom biological or management rules compose through the exact same contract—no registration required:

```r
harvest_oldest <- pva_process(
  name = "harvest_oldest",
  run = function(state, context, params) {
    if (!length(state$population$id)) return(pva_result(state))
    oldest <- which.max(state$population$age)
    state$population$alive[oldest] <- FALSE
    pva_result(state, pva_events("removal", length(oldest), "harvest"))
  },
  requires = "population.age",
  writes = "population.alive"
)
```

If a custom process forgets its `removal` event or mutates an undeclared field, strict validation halts immediately and names the process.

## Capability map

| Ecological layer | Key building blocks |
|---|---|
| **State & cohorts** | `pva_population()`, `pva_state()` (`pedigree`, `n_loci`, `mate_field`), `add_individuals()` |
| **Demography & mating** | `survival_process()`, `staged_survival_process()`, `age_process()`, `reproduction_process()`, `pairing_process()`, `mating_process()`, `mate_random()`, `mate_min_kinship()`, `mate_from_field()` |
| **Environment & space** | `environment_process()`, `env_ar1()`, `spatial_correlation()`, `env_trend()`, `catastrophe_process()`, `dispersal_process()`, `markov_dispersal_process()`, `shift_logit()`, `qbeta_norm()` |
| **Management & MSE** | `removal_process()`, `ceiling_process()`, `introduction_process()`, `assign_process()`, `survey_process()` (isolated substream 5), `survey_quota()` |
| **Genetics & life tables** | `kinship_matrix()`, `mean_kinship()`, `summarise_pedigree()`, `summarise_markers()`, `marker_founder_shares()`, `genetic_metrics()`, `inbreeding_multiplier()`, `inbreeding_proxy_process()`, `life_table_metrics()` |
| **Execution, summaries & plots** | `scenario_spec()`, `run_scenario()`, `run_pva_ensemble()`, `summarise_pva()` (risk, EMA, MCSE), `summarise_trajectory()`, `summarise_accounting()`, `describe_lifecycle()`, `format_lifecycle()`, `plot()` |

## Examples & documentation

- **Online documentation site:** [bwbrook.github.io/OpenPVA](https://bwbrook.github.io/OpenPVA/) (grouped reference for all 62 exports, rendered vignettes & changelog)
- **Visual workflow walkthrough:** `vignette("workflow", package = "OpenPVA")` (lifecycle diagrams, life-table checks, accounting, adaptive surveys, ensembles & genetics)
- **GAPPS / Vortex / Leslie translation guide:** `vignette("rosetta", package = "OpenPVA")`
- **Agent modelling guide:** [For AI agents & script authors](https://github.com/BWBrook/OpenPVA/blob/main/docs/for-agents.md)
- **Grizzly bear seasonal lifecycle:** summer mating (`mating_process()`), autumn harvest, cross-interval sire retention, winter birth, and 3-year maternal dependency — [Grizzly model](https://github.com/BWBrook/OpenPVA/blob/main/inst/examples/grizzly/README.md)
- **Lord Howe Island woodhen recovery:** sex-specific survival, shared environmental stochasticity, territorial pairing, captive releases, and parameter-evidence table — [Woodhen model](https://github.com/BWBrook/OpenPVA/blob/main/inst/examples/woodhen/README.md)
- **Design & heritage documents:** [Vision and scope](https://github.com/BWBrook/OpenPVA/blob/main/docs/vision_and_scope.md) · [Lifecycle-process contract](https://github.com/BWBrook/OpenPVA/blob/main/docs/design/lifecycle_process_contract.md) · [Public API](https://github.com/BWBrook/OpenPVA/blob/main/docs/reference/public_api.md) · [GAPPS heritage](https://github.com/BWBrook/OpenPVA/blob/main/docs/gapps_heritage.md) · [GAPPS evidence review](https://github.com/BWBrook/OpenPVA/blob/main/docs/literature/gapps_evidence_review.md)

## Citation

If you use OpenPVA in research or conservation assessments, please cite the software archive (Zenodo Concept DOI [`10.5281/zenodo.24521838`](https://doi.org/10.5281/zenodo.24521838)) or run `citation("OpenPVA")` in R.

## Development

```sh
Rscript --vanilla scripts/run_tests.R       # install to temp library and run all tests
Rscript --vanilla scripts/build_rd.R        # regenerate man/*.Rd from scripts/rd_topics.R
R CMD build . && R CMD check --as-cran OpenPVA_*.tar.gz
```

Documentation is generated directly from live function formals via `scripts/build_rd.R` (`roxygen2` is not required); building the vignette requires the suggested package `litedown`.
