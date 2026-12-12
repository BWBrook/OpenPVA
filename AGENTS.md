# OpenPVA

Modellers specify the biology in ordinary R. Preserve one pure-R engine
(R ≥ 4.1.0, base/recommended runtime dependencies, no compilation). Keep
species examples out of the package namespace. See [the modelling guide](docs/for-agents.md)
and [the process contract](docs/design/lifecycle_process_contract.md).

Blueprints compile to the same ordered `pva_process()` list as custom models.
Keep formulas statically compiled, state explicit and columnar, callbacks
vectorised over a common pre-process state, and field access declared through
`requires`, `writes` and `creates`. No global registry or runtime formula evaluation.

Protect engine-owned time, IDs, cohort accounting by origin, retained sires,
exact pedigree across the dense/sparse boundary and non-perturbing gene drops.
Preserve caller RNG state including Box–Muller, replicate-specific L'Ecuyer-CMRG
streams, survey substream 5 and bitwise parity across serial, fork and PSOCK.

Use qualified non-base calls. Update callers and tests with API changes.
Edit `scripts/rd_topics.R` and regenerate help with
`Rscript --vanilla scripts/build_rd.R`. Verify demographic and likelihood
calculations, pedigree oracles (error below 1e-13) and the relevant gates:

```sh
Rscript --vanilla scripts/run_tests.R
R CMD build .
R CMD check --as-cran --no-manual OpenPVA_*.tar.gz
bash scripts/benchmark_gate.sh
```

Require zero check errors and warnings. Barry approves CRAN submission,
GitHub or Zenodo release tags and external outreach. Manuscript work is opt-in.
