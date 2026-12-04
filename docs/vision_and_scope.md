# OpenPVA North Star

## Mission

> The modeller defines the biological program; OpenPVA supplies the execution
> engine, reusable processes, scientific contracts, and reproducible analysis
> machinery.

OpenPVA is a modern, open-R system for constructing, running, checking, and
communicating population viability analyses. Its central product is not one
fixed life cycle or one species model. It is an inspectable execution framework
in which biological and management processes are ordinary R components whose
order, inputs, state effects, stochasticity, and outputs are explicit.

## Scientific purpose

OpenPVA supports descriptive, predictive, and decision-scenario population
models. It does not make a causal or predictive model credible merely by running
it. Credibility depends on the estimand, sampling and observation processes,
parameter evidence, structural assumptions, validation, and scope of inference.

For a typical PVA, the modeller remains responsible for defining:

- the population, spatial and temporal scales of inference;
- the individual, stage, patch, or population units;
- lifecycle order and biological processes;
- vital-rate, density, environmental, genetic, movement, and management models;
- observation error, detection, missingness, and sampling bias where relevant;
- validation data, sensitivity questions, and decision thresholds.

OpenPVA is responsible for executing that program consistently, protecting
state and random-number contracts, recording provenance, validating process
requirements, and returning trajectories, events, diagnostics, and summaries
without hiding assumptions.

## Product promise

A modeller should be able to:

1. author a model from parameter, vital-rate and cohort tables and an ordered
   list of steps without writing functions, and see where every input goes
   before anything runs;
2. compose an ordered lifecycle from reusable or project-defined R processes;
3. replace, repeat, omit, or add a process without editing the engine controller;
4. inspect what each process requires and writes;
5. test stochastic simulations against independent expected-value calculations
   where matched life-table or matrix assumptions permit it;
6. reproduce runs from explicit parameters, seeds, versions, and provenance;
7. validate transformations, accounting identities, special cases, hindcasts,
   and decision-relevant outputs;
8. retain replicate-level evidence rather than only polished summaries.

Community extension is a core acceptance condition: a third-party process must
compose through the public contract without a new engine branch or central
registry entry.

## Architectural commitments

- **R-native composition.** Ordinary functions, named lists and plain vectors
  are the default. A minimal S3 tag aids validation and printing, but
  inheritance is not the process protocol. The package depends on base R only.
- **Explicit order.** The lifecycle is a direct ordered process list. Repetition
  and omission are meaningful and validated.
- **Separated ownership.** Processes own biological transformations. The engine
  owns interval time, process occurrence, replicate RNG streams, run identity,
  event collection,
  provenance, and failure context.
- **Visible state effects.** Population state, global dynamic state, and stable
  identifier allocation are explicit. Hidden global mutation is prohibited.
- **No premature platform.** No YAML lifecycle DSL, plugin manager, dependency-
  injection system, global registry, or S4/R6 hierarchy until demonstrated use
  proves that simpler R composition is inadequate.
- **Authoring is R, not a second language.** The 2.4 authoring layer
  (`pva_model()`, `step_*()`, `compile_scenario()`) exists because closure-heavy
  syntax hid the biology from the ecologists who own it. It stays inside these
  commitments: a model is a plain copy-on-modify value with no registry or
  hidden state; its formulas are ordinary R expressions over a closed
  vocabulary, checked and rewritten once into closures; and the compiled model
  is the same list of `pva_process()` objects, run by the same engine, with
  the same contract and no separate execution path. Inputs live in data frames
  and lists that the user reads however they like; the package defines no
  file format.
- **Clean realignment.** Obsolete controller paths will be removed rather than
  preserved behind compatibility adapters when implementation is authorised.
- **Locked lean defaults.** Replicate-level L'Ecuyer-CMRG streams, declared
  field dependencies, required accounting events, and explicit interval and
  census semantics. Native deterministic execution is deferred: expectations
  are checked against independent matrix and Markov-chain oracles.

## Reference models

Two models exercise the engine end to end, and neither is hard-coded into it:

- the Lord Howe Island woodhen example under `inst/examples/woodhen/`, an
  inherited teaching reconstruction of a fast, territorial bird under habitat
  and captive-breeding interventions;
- the grizzly model under `inst/examples/grizzly/`, an illustrative seasonal
  lifecycle with maternal dependency, delayed parturition and targeted
  adult-female mortality.

Neither is a calibrated assessment or a management recommendation.

## Scope boundaries

OpenPVA is:

- an execution engine and reusable scientific-process library;
- primarily individual-based; an additional aggregate/fractional population
  representation is not required for the first realignment;
- a reproducible analysis substrate for uncertainty, sensitivity, hindcasting,
  scenario comparison, and reporting;
- designed for practising conservation ecologists, who author models from
  tables and ordered steps, and for code-capable ecologists, methodologists
  and AI agents, who extend it with ordinary R processes and community
  packages. Both groups work on the same objects.

OpenPVA is not:

- a black-box extinction-risk calculator;
- a guarantee that a model is identifiable, calibrated, or decision-safe;
- a replacement for integrated population models, habitat models, SDMs,
  optimisation systems, or specialised genetic simulators;
- a requirement that every model include genetics, space, density dependence,
  or every available feature;
- currently a GUI product or a new modelling language.

## Current status and decision boundary

OpenPVA 2.2+ implements the full `GAPPS++` core engine in pure base R:
columnar living-state storage, strict cohort-level accounting, exact conditional
pedigree inbreeding (dense kinship store switching automatically to
level-batched sparse ancestor tracing), optional non-perturbing neutral-locus
gene drop, kinship-aware and seasonal mating with engine-owned cross-interval
sire retention, temporally and spatially correlated environmental variation,
catastrophes, density feedback, inbreeding depression, successive weighted
management and individual state assignments, isolated-stream imperfect surveys
with observation-based quotas, analytical female life tables, expected minimum
abundance, designed ensembles, serial/fork/PSOCK L'Ecuyer-CMRG bit-parity, and
base-graphics plotting. `docs/design/lifecycle_process_contract.md` is the
engine contract.

OpenPVA 2.4 adds the authoring front-end over that unchanged engine: separated
inputs, piped lifecycle steps written as statically compiled formulas,
model-driven and structural ensembles, and parameter-provenance audits.

Empirical parameterisation, formal hindcasting, structured global sensitivity
wrappers, and external calibration workflows remain deliberately outside the
core execution loop and compose around `run_scenario()` and
`run_pva_ensemble()`.

Current capabilities and historical roadmaps are evidence about the starting
point, not the authority for product direction. This document is the authority.
