# AGENTS: OpenPVA repository contract

This file is the project-level instruction for automated agents in `BWBrook/OpenPVA`.

## Product North Star

> The modeller defines the biological programme; OpenPVA supplies the execution
> engine, reusable processes, scientific contracts, and reproducible analysis
> machinery.

OpenPVA is a modern, open-R descendant of the GAPPS construction philosophy—built
so conservation biologists (and their AI agents) can compose transparent,
inspectable, individual-based Population Viability Analyses in ordinary R.

## Core architecture (OpenPVA 2.4.0)

- **One unified, pure-base-R engine:** `NeedsCompilation: no`, `Depends: R (>= 4.1.0)`,
  and runtime `Imports` restricted to base/recommended packages (`codetools`,
  `graphics`, `grDevices`, `parallel`, `stats`, `tools`, `utils`), with only
  `litedown` and `testthat` in `Suggests` (`VignetteBuilder: litedown`). Do not
  add `dplyr`, `tibble`, `ggplot2`, `renv` boilerplate, a YAML/external lifecycle DSL,
  a global registry, an S4/R6 hierarchy, or a second compiled sidecar engine unless a
  measured, unavoidable bottleneck proves pure R inadequate.
- **Ergonomic blueprint layer compiling to native processes:** `pva_model()` separates
  parameter-evidence, vital-rate, and initial cohort tables (`cohort_population()`) from
  an ordered, copy-on-modify `step_*()` pipeline using statically compiled one-sided `~`
  formulas (`R/formula.R`, `R/model.R`, `R/model_audit.R`). `compile_scenario()` lowers
  every authored model into standard `pva_process()` and `scenario_spec()` objects with
  zero hidden global state, zero runtime `eval()`, and seamless custom `step_process()`
  interoperability; `run_pva_ensemble()` accepts blueprints or named structural model lists
  directly (`seed_by = TRUE`).
- **Direct ordered process list:** A lifecycle is an ordinary ordered list of
  `pva_process()` objects declaring `requires`, `writes`, and `creates`. Community
  processes compose through the exact same public contract without controller edits.
- **Columnar living state:** `pva_population()` / `pva_state()` hold living
  individuals as plain equal-length atomic vectors; dead/removed records move to an
  optional life-history ledger (and departed sires referenced by living females
  under a declared `mate_field` are retained by the engine until no longer needed).
  Callbacks are vectorised over the living population and see a shared pre-process state.
- **Engine-owned invariants:** The engine owns interval time, consecutive IDs,
  preassigned per-replicate L'Ecuyer-CMRG RNG streams (bit-identical across
  serial, fork, and PSOCK workers; caller `.Random.seed` and Box–Muller cache
  preserved; substream 5 reserved for `survey_process()`), cohort-by-origin
  accounting, exact conditional pedigree inbreeding (value-semantic dense kinship
  store up to `max_dense_kinship`, switching cleanly to level-batched sparse
  ancestor tracing in `R/ancestry.R` above that threshold), and optional
  non-perturbing neutral-locus gene-drop genotypes (`R/markers.R`).

## Development and verification rules

- **No backwards compatibility layers:** Remove obsolete paths and update callers,
  tests, help pages, and docs together.
- **Documentation without `roxygen2`:** Update `scripts/rd_topics.R` and run
  `Rscript --vanilla scripts/build_rd.R` to regenerate `man/*.Rd` from live
  function formals.
- **Qualified calls:** Use `pkg::fun()` for non-base calls under `R/`, `tests/`,
  and `inst/examples/`; keep species models (`inst/examples/grizzly/`,
  `inst/examples/woodhen/`) outside the exported package namespace.
- **Standard local checks:**
  ```sh
  Rscript --vanilla scripts/run_tests.R
  R CMD build .
  R CMD check --as-cran --no-manual OpenPVA_*.tar.gz
  bash scripts/benchmark_gate.sh
  ```
- **Proportional rigour:** Protect likelihood/demographic maths, RNG parity,
  cohort accounting, pedigree oracles (`< 1e-13`), and CRAN check cleanliness
  (`0 errors, 0 warnings`). Do not turn the repository into a journal-manuscript
  project unless Barry explicitly triggers one.

## Delivery and authority

- Local commits and routine pushes to Barry's own repository are authorised
  reversible work (scan staged changes with `GIT_CONFIG_GLOBAL=/dev/null gitleaks protect --staged`
  before pushing).
- Obtain Barry's explicit approval before CRAN submission, Zenodo/GitHub release
  tagging, or external outreach.
