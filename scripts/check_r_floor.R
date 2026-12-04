#!/usr/bin/env Rscript
# Rscript --vanilla scripts/check_r_floor.R <private library> [binom.kind]
args <- commandArgs(trailingOnly = TRUE)
stopifnot(getRversion() >= "4.1.0", length(args) %in% 1:2)
if (length(args) == 2L) {
  if (length(RNGkind()) < 4L) stop("this R interpreter has no binom.kind")
  suppressWarnings(do.call(RNGkind, list(binom.kind = args[[2L]])))
}
private_lib <- normalizePath(args[[1L]], mustWork = TRUE)
.libPaths(c(private_lib, .libPaths()))
library(OpenPVA, lib.loc = private_lib)
cat(R.version.string, "\nOpenPVA", as.character(packageVersion("OpenPVA")), "\n")
cat("Caller RNG:", paste(RNGkind(), collapse = ", "), "\n")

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
         reproduction_process(0.5, litter_binomial(4L, 1), offspring_sex_bernoulli(0.5),
                              mate = mate_min_kinship(by = "patch_id"), inherit = "patch_id",
                              newborn_fields = function(...) list(mate_id = NA_integer_),
                              newborn_field_names = "mate_id"),
         census_process(genetic_metrics())
       ))
}
design <- data.frame(p = c(0.7, 0.9))
scenario <- do.call(scenario_spec, c(list(name = "floor", n_runs = 4L, seed = 23L),
                                     floor_components(design[1L, , drop = FALSE])))

herd <- scenario_spec(
  "seasonal-herd", n_runs = 2L, n_steps = 2L, dt = 0.5, seed = 19L,
  init_fun = function() pva_state(
    pva_population(rep(c("F", "M"), c(4L, 3L)), 2L, patch_id = "north",
                   mate_id = NA_integer_, sterile_until = 0L),
    pedigree = TRUE, max_dense_kinship = 1L, n_loci = 2L, mate_field = "mate_id"
  ),
  processes = list(
    survey_process(1, when = 0L),
    dispersal_process(function(rows, pop, ...) ifelse(pop$id[rows] == 1L, "south", "north"),
                      c("north", "south"), count = 2L, weights = function(pop, ...) 1 * (pop$id <= 2L)),
    assign_process("sterile_until", 2, count = 1L, weights = function(pop, ...) 1 * (pop$id == 4L),
                   event = "contraception"),
    mating_process(function(pop, state, context, ...) pop$sterile_until <= context$time,
                   male_capacity = 2L, weights = function(pop, ...) 1 * (pop$id == 5L),
                   when = 0L, clear = FALSE),
    removal_process(survey_quota(function(obs, ...) {
      stopifnot(identical(obs$ids, 1:7), obs$count == 7L)
      1L
    }, on_skip = function(obs, ...) {
      stopifnot(identical(obs$ids, integer()), is.na(obs$count))
      0L
    }), weights = function(pop, ...) 1 * (pop$id == 5L)),
    ceiling_process(5L, weights = function(pop, ...) 1 * (pop$id == 7L)),
    reproduction_process(
      function(pop, state, context, ...) as.numeric(context$time == 1L & pop$sterile_until == 0L),
      litter_categorical(c(0L, 1L), function(pop, ...) cbind(1 * (pop$age == 0), 1 * (pop$age > 0))),
      offspring_sex_bernoulli(function(pop, ...) as.numeric(pop$age > 0)),
      mate = mate_from_field(), inherit = "patch_id",
      newborn_fields = function(mothers, fathers, pop, ...) {
        stopifnot(all(pop$id[fathers] == 5L), all(!pop$alive[fathers]))
        list(mate_id = NA_integer_, sterile_until = 0L)
      }, newborn_field_names = c("mate_id", "sterile_until")
    ),
    assign_process("mate_id", NA, select = function(pop, state, context, ...) {
      context$time == 1L & pop$sex == "F"
    }, name = "clear_sires"),
    census_process()
  )
)

# 2.4.0: an authored model, built inside a function so nothing it needs can
# come from this script's global environment. Stratified rate lookups,
# compile-time helper binding, a scheduled survey and a quota all travel to
# the socket workers as compiled closures.
floor_authored <- function() {
  rates <- data.frame(age = c("0", "1+", "0", "1+"), sex = "All",
                      patch_id = rep(c("shore", "ridge"), each = 2L),
                      p_surv = c(0.6, 0.85, 0.5, 0.8))
  pva_model(
    params = list(env_sd = 0.3, capacity = 14, detect = 0.8, trigger = 9, releases = TRUE),
    rates = rates,
    init = data.frame(age = 2L, sex = rep(c("F", "M"), 2L), n = 3L,
                      patch_id = rep(c("shore", "ridge"), each = 2L), stringsAsFactors = FALSE),
    fields = list(mate_id = NA_integer_), n_steps = 4L, pedigree = TRUE, n_loci = 3L,
    name = "floor-authored"
  ) |>
    step_environment(weather = env_ar1(sd = ~ env_sd, phi = 0.4)) |>
    step_survival(~ shift_logit(rate("p_surv", by = "patch_id"), weather) *
                    ceiling_density_multiplier(N, capacity)) |>
    step_age() |>
    step_pairing(~ age >= 1, priority = "kinship", by = "patch_id") |>
    step_reproduction(~ !is.na(mate_id), litter_binomial(3L, 1.2), offspring_sex_bernoulli(0.5),
                      mate = mate_from_field(), inherit = "patch_id") |>
    step_survey(~ detect, when = ~ time %% 2 == 0, field = "count", enabled = ~ releases) |>
    step_introduce(survey_quota(~ if (observed < trigger) 2 else 0, field = "count", on_skip = 0L),
                   fields = list(sex = c("F", "M"), age = 1L, patch_id = "shore"),
                   name = "release", enabled = ~ releases) |>
    step_census(list(n_alive = ~ N, on_shore = ~ patch_id == "shore"))
}
authored <- compile_scenario(floor_authored(), n_runs = 4L, seed = 41L)
authored_design <- data.frame(capacity = c(10, 14, 14), releases = c(TRUE, TRUE, FALSE))

keep <- c("state", "events", "census", "accounting")
season <- run_scenario(herd, keep = keep)
events <- function(type) season$events$value[season$events$event_type == type]
stopifnot(identical(events("dispersal"), rep(c(1, 0), 2L)),
          identical(events("dispersal_shortfall"), rep(c(1, 2), 2L)),
          identical(events("mated_females"), rep(c(2, 0), 2L)),
          identical(events("unmated_females"), rep(c(1, 0), 2L)),
          all(events("contraception") == 1), all(summarise_accounting(season)$reconciled))
for (state in season$states) {
  pop <- state$population
  newborn <- pop$origin == "birth"
  stopifnot(identical(pop$father_id[newborn], c(5L, 5L)), all(pop$sex[newborn] == "F"),
            !4L %in% pop$mother_id[newborn], is.null(state$sires$records))
}
minimum <- summarise_pva(season)
life <- life_table_metrics(c(1, 0.5), c(0, 1))
terminal <- life_table_metrics(c(1, 0.5), c(0, 1), "pre_breeding", plus_group = FALSE)
stopifnot(minimum$ema == 5, minimum$ema_mcse == 0,
          abs(life$generation_time - 1.5) < 1e-12, life$cohort_generation_time == 2,
          terminal$generation_time == 1, terminal$cohort_generation_time == 1,
          abs(qbeta_norm(40, 0.5, 0.01) - 0.8438410024) < 1e-9)
cat("Two half-year intervals verified survey decisions, management, retained paternity and EMA.\n")

Sys.unsetenv(c("R_LIBS", "R_LIBS_USER", "R_LIBS_SITE"))
cl <- parallel::makePSOCKcluster(2L, rscript_args = "--vanilla")
tryCatch({
  workers <- parallel::clusterCall(cl, function() {
    .libPaths(.Library, include.site = FALSE)
    list(version = as.character(getRversion()), paths = .libPaths(),
         loaded = "OpenPVA" %in% loadedNamespaces(), found = nzchar(system.file(package = "OpenPVA")))
  })
  for (worker in workers) {
    stopifnot(identical(worker$version, as.character(getRversion())), identical(worker$paths, .Library),
              !worker$loaded, !worker$found)
  }
  cat("Both --vanilla workers match the caller's R version and start with only the base library.\n")
  set.seed(521L)
  before <- .Random.seed
  serial <- run_scenario(scenario)
  socket <- run_scenario(scenario, parallel = TRUE, cluster = cl)
  socket_season <- run_scenario(herd, parallel = TRUE, cluster = cl, keep = keep)
  loaded <- parallel::clusterCall(cl, function() getNamespaceInfo(asNamespace("OpenPVA"), "path"))
  stopifnot(identical(serial, socket), identical(season, socket_season), identical(before, .Random.seed),
            all(unlist(loaded) == find.package("OpenPVA", lib.loc = private_lib)))
  cat("Scenario results match serial and both workers loaded the private installation.\n")
  authored_serial <- run_scenario(authored, keep = keep)
  authored_socket <- run_scenario(authored, parallel = TRUE, cluster = cl, keep = keep)
  stopifnot(identical(authored_serial, authored_socket), identical(before, .Random.seed),
            all(summarise_accounting(authored_serial)$reconciled),
            any(authored_serial$events$event_type == "survey_visit"),
            sum(authored_serial$events$value[authored_serial$events$event_type == "birth"]) > 0)
  cat("The authored model matches serial on both --vanilla workers.\n")
}, finally = parallel::stopCluster(cl))
floor_summary <- function(result, row) {
  summary <- summarise_pva(result)
  summary$member_rng <- paste(result$provenance$rng_kind, collapse = "/")
  summary
}
authored_serial_design <- run_pva_ensemble(authored_design, floor_authored(), 3L, floor_summary,
                                           seed = 38L, seed_by = TRUE)
authored_socket_design <- run_pva_ensemble(authored_design, floor_authored(), 3L, floor_summary,
                                           seed = 38L, seed_by = TRUE, workers = 2L,
                                           backend = "psock")
stopifnot(identical(authored_serial_design, authored_socket_design),
          length(unique(authored_serial_design$member_seed)) == 1L)
cat("The authored ensemble matches serial on fresh socket workers.\n")
serial_design <- run_pva_ensemble(design, floor_components, 3L, floor_summary, seed = 37L)
socket_design <- run_pva_ensemble(design, floor_components, 3L, floor_summary, seed = 37L,
                                 workers = 2L, backend = "psock")
stopifnot(identical(serial_design, socket_design), identical(before, .Random.seed),
          all(serial_design$member_rng == paste(serial$provenance$rng_kind, collapse = "/")))
cat("Ensemble results match serial on a second, internally created PSOCK cluster.\n")
if (.Platform$OS.type != "windows") {
  forked <- run_scenario(scenario, parallel = TRUE, workers = 2L, backend = "fork")
  fork_season <- run_scenario(herd, parallel = TRUE, workers = 2L, backend = "fork", keep = keep)
  fork_authored <- run_scenario(authored, parallel = TRUE, workers = 2L, backend = "fork", keep = keep)
  stopifnot(identical(forked, serial), identical(season, fork_season),
            identical(fork_authored, authored_serial), identical(before, .Random.seed))
  cat("Forked and serial scenarios also agree.\n")
}
cat("All seeded calls restored the caller's RNG.\n")
