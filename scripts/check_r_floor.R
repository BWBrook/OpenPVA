#!/usr/bin/env Rscript
# Run with R 4.1.0: Rscript --vanilla scripts/check_r_floor.R <private library>
args <- commandArgs(trailingOnly = TRUE)
stopifnot(getRversion() == "4.1.0", length(args) == 1L)
private_lib <- normalizePath(args[[1L]], mustWork = TRUE)
.libPaths(c(private_lib, .libPaths()))
library(OpenPVA, lib.loc = private_lib)
cat(R.version.string, "\nOpenPVA", as.character(packageVersion("OpenPVA")), "\n")

floor_population <- function() pva_state(
  pva_population(rep(c("F", "M"), 4L), 2L, mate_id = NA_integer_,
                 patch_id = rep(c("shore", "ridge"), each = 4L)),
  pedigree = TRUE, n_loci = 4L
)
floor_everyone <- function(pop, state, context, params) rep(TRUE, length(pop$id))
floor_components <- function(row) {
  # Exercises the 2.1.0 additions: correlated environments, kinship-aware
  # pairing and mating, neutral loci and the genetic census.
  list(init_fun = floor_population, n_steps = 4L,
       processes = list(
         environment_process(list(weather = env_ar1(
           sd = c(ridge = 0.3, shore = 0.15), phi = 0.5,
           cor = spatial_correlation(c("shore", "ridge"), rho = 0.5)
         ))),
         survival_process(function(pop, state, context, params) {
           shift_logit(params$p, state$globals$weather[pop$patch_id])
         }, requires = c("globals.weather", "population.patch_id"), params = list(p = row$p)),
         pairing_process(floor_everyone, priority = "mean_kinship", max_kinship = 0.3,
                         by = "patch_id"),
         reproduction_process(0.5, litter_poisson(1), offspring_sex_bernoulli(0.5),
                              mate = mate_min_kinship(by = "patch_id"), inherit = "patch_id",
                              newborn_fields = function(...) list(mate_id = NA_integer_),
                              newborn_field_names = "mate_id"),
         census_process(genetic_metrics())
       ))
}
design <- data.frame(p = c(0.7, 0.9))
scenario <- do.call(scenario_spec, c(list(name = "floor", n_runs = 4L, seed = 23L),
                                     floor_components(design[1L, , drop = FALSE])))

Sys.unsetenv(c("R_LIBS", "R_LIBS_USER", "R_LIBS_SITE"))
cl <- parallel::makePSOCKcluster(2L, rscript_args = "--vanilla")
tryCatch({
  workers <- parallel::clusterCall(cl, function() {
    .libPaths(.Library, include.site = FALSE)
    list(version = as.character(getRversion()), paths = .libPaths(),
         loaded = "OpenPVA" %in% loadedNamespaces(), found = nzchar(system.file(package = "OpenPVA")))
  })
  for (worker in workers) {
    stopifnot(identical(worker$version, "4.1.0"), identical(worker$paths, .Library),
              !worker$loaded, !worker$found)
  }
  cat("Both --vanilla R 4.1.0 workers have only the base library and cannot find OpenPVA.\n")
  set.seed(521L)
  before <- .Random.seed
  serial <- run_scenario(scenario)
  socket <- run_scenario(scenario, parallel = TRUE, cluster = cl)
  loaded <- parallel::clusterCall(cl, function() getNamespaceInfo(asNamespace("OpenPVA"), "path"))
  stopifnot(identical(serial, socket), identical(before, .Random.seed),
            all(unlist(loaded) == find.package("OpenPVA", lib.loc = private_lib)))
  cat("Scenario results match serial and both workers loaded the private installation.\n")
}, finally = parallel::stopCluster(cl))
serial_design <- run_pva_ensemble(design, floor_components, 3L, seed = 37L)
socket_design <- run_pva_ensemble(design, floor_components, 3L, seed = 37L,
                                 workers = 2L, backend = "psock")
stopifnot(identical(serial_design, socket_design), identical(before, .Random.seed))
cat("Ensemble results match serial on a second, internally created PSOCK cluster.\n")
if (.Platform$OS.type != "windows") {
  forked <- run_scenario(scenario, parallel = TRUE, workers = 2L, backend = "fork")
  stopifnot(identical(forked, serial), identical(before, .Random.seed))
  cat("Forked and serial scenarios also agree.\n")
}
cat("All seeded calls restored the caller's RNG.\n")
