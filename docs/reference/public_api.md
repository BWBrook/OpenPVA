# Public API (OpenPVA 2.1.0)

The help pages under `man/` are the reference; this page is the map. Every
entry is exported.

| Area | Functions |
|---|---|
| State | `pva_population()`, `pva_state()`, `add_individuals()` |
| Process contract | `pva_process()`, `pva_result()`, `pva_events()`, `validate_processes()`, `execute_processes()` |
| Demography | `age_process()`, `survival_process()`, `staged_survival_process()`, `reproduction_process()`, `census_process()` |
| Reproduction helpers | `litter_poisson()`, `litter_binomial()`, `litter_categorical()`, `offspring_sex_bernoulli()`, `mate_random()`, `mate_from_field()`, `mate_min_kinship()` |
| Management and limits | `removal_process()`, `ceiling_process()`, `introduction_process()`, `pairing_process()` |
| Environment | `environment_process()`, `env_ar1()`, `env_trend()`, `spatial_correlation()`, `catastrophe_process()`, `beta_shapes()`, `shift_logit()` |
| Density feedback | `ceiling_density_multiplier()`, `beverton_holt_multiplier()`, `ricker_multiplier()` |
| Inbreeding and kinship | `summarise_pedigree()`, `kinship_matrix()`, `mean_kinship()`, `inbreeding_multiplier()`, `inbreeding_proxy_process()`, `sex_ratio_effective_size()` |
| Neutral loci | `summarise_markers()`, `marker_founder_shares()`, `genetic_metrics()` |
| Rates | `validate_age_sex_table()`, `age_sex_rate()` |
| Space | `patch_counts()`, `dispersal_process()`, `markov_dispersal_process()` |
| Scenarios | `scenario_spec()`, `run_scenario()` |
| Summaries and ensembles | `summarise_pva()`, `summarise_trajectory()`, `summarise_accounting()`, `run_pva_ensemble()` |
| Plots (S3 methods) | `plot()` for a `pva_run` and for a `pva_ensemble` |

## Outputs of `run_scenario()`

A `pva_run` is a list with:

- `census`: one row per run, census process and time, with `run`, `time`,
  `phase` (`initial` or `interval`), `process_name`, `occurrence` and one numeric column per
  metric;
- `events`: `run`, `time`, `phase`, `process_index`, `process_name`,
  `occurrence`, `event_type`, `value`, `label`, `origin_patch_id` and `destination_patch_id`;
- `accounting`: one row per run, interval and process, with `n_before`,
  `births`, `introductions`, `deaths_*` and `removals_*` by cohort, `n_after`;
- `states`: the final `pva_state` of each run, including its neutral genotypes;
- `ledgers`: for each run, every individual that ever lived, with `exit_time`,
  `exit_process` and `exit_type` (`NA` for survivors);
- `provenance`: root seed, generator kinds, the replicate streams, validation
  mode, the process plan and package and R versions.

The default retains census, events and accounting. Include `"state"` for final states and `"ledger"` for full histories. Provenance is always available. Whole-run risk summaries validate the selected census against every scheduled run and interval. Specify `process_name` if several censuses run per interval, and `occurrence` if a name repeats. Both summaries include a scheduled year-zero census by default.

## Event vocabulary

`death`, `removal`, `birth` and `introduction` are accounting events: their
values must equal the state change. Built-in processes also emit
`breeding_females`, `removal_shortfall`, `death_shortfall` (from a ceiling,
always zero), `pairs_formed`, `unpaired_eligible`, `catastrophe` and
`dispersal`. The latter counts movers. Each `patch_transition` row records an origin, destination and count, including stays among eligible individuals. Other event rows have missing patch IDs.

## Composing a species model

Use `mate_random()` for fresh two-sex mating or `mate_from_field()` for a recorded sire. Mating can precede a mortality process in the same interval. Use `mate_from_field(stale = "unpaired")` to treat a sire lost in a previous interval as absent for breeding. With `mate = NULL`, fecundity is female-dominant. A one-sex rate table requires `missing_sex = "zero"` to assign zero when the omitted sex is present. Environment variables evaluate in their listed order, so a shared weather draw can affect several rates.

Use `pva_state(pedigree = TRUE)` for exact kinship. Inspect `pedigree_F` for individual fitness costs. `kinship_matrix(state, ids, against = ids)` returns coancestries in the requested row and column order. A supplied matrix specifies related or inbred initial animals. The scalar effective-size approximation requires generation time in model intervals and explicit migration when introductions occur.

`mate_min_kinship()` gives each female the least related eligible male. Its default considers all living males. For monogamy, `pairing_process(priority = "kinship")` maximises pair count subject to `capacity` and `max_kinship`, then minimises total pair kinship. With `priority = "mean_kinship"`, the second objective is the selected breeders' summed mean kinship to the living population, with total pair kinship breaking ties. The comparison grid is 2^-30. Both mating rules accept `by = "patch_id"` and declare the grouping field as a requirement.

`pva_state(n_loci = L)` tracks neutral alleles. Each unknown parent contributes a new allele per locus. Introductions require two unknown parents. Initial families and offspring segregate on distinct substreams. `census_process(genetic_metrics())` records marker and pedigree metrics. At extinction, richness is zero and retention is zero if the initial population contributed alleles. Heterozygosity and founder genome equivalents are undefined. `summarise_trajectory()` accepts missing values only alongside zero abundance and reports both observations and extant replicates. Cumulative risk retains crossings through subsequent rescue.

For correlated environments, supply `env_ar1()` to `environment_process()`. Named stationary standard deviations follow the component labels. `spatial_correlation(patches, rho = ...)` supplies equicorrelation and `spatial_correlation(distances = ..., scale = ...)` supplies exponential decay. Add a deterministic level with `env_trend(level, anomaly = "<name>")`. Supply levels by interval in a vector or interval-by-patch matrix, or use a function of time with optional `dt` and `params`.

`plot(run)` draws the median with 50% and 90% trajectory ribbons. `plot(run, type = "risk")` gives cumulative first-passage risk with stepwise Wilson limits. The accounting view shows entries and losses and flags intervals with inconsistent receipts or negative cohort stocks. `plot(ensemble)` contrasts design rows and `print(ensemble)` gives the simulation count and root seed. Each plot returns its table invisibly. Use `abline()` or `legend()` in the active panel, or `plot(other_run, add = TRUE)` to overlay a run on the same axes.

`run_pva_ensemble()` accepts one design row per model and a builder and summary function. Fixed seeds reproduce the member and replicate streams across worker counts. Use `cache_key` to identify revisions of external data read by callbacks. See the [grizzly](../../inst/examples/grizzly/README.md) and [woodhen](../../inst/examples/woodhen/README.md) projects for runnable lifecycles.

## Documentation source

`scripts/rd_topics.R` holds the text and `scripts/build_rd.R` writes `man/`,
building every usage section from the function's formals.
