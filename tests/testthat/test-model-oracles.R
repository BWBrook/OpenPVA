test_that("O1a: the authored minimal model is bit-identical to its native twin", {
  native <- run_scenario(native_minimal(), keep = keep_all)
  authored <- run_scenario(compile_scenario(authored_minimal(), n_runs = 12L, seed = 2026L),
                           keep = keep_all)
  expect_same_run(native, authored)
  expect_true(all(summarise_accounting(authored)$reconciled))
})

test_that("O1b: the adaptive genetic island matches under every management strategy", {
  model <- authored_island()
  overrides <- list(status_quo = list(), adaptive = list(adaptive = TRUE), fixed = list(fixed = TRUE))
  for (strategy in names(overrides)) {
    native <- run_scenario(native_island(strategy), keep = keep_all)
    scenario <- compile_scenario(model, overrides[[strategy]], n_runs = 6L, seed = 2026L)
    authored <- run_scenario(scenario, keep = keep_all)
    expect_same_run(native, authored)
    expect_identical(
      vapply(scenario$processes, `[[`, character(1), "name"),
      vapply(native_island(strategy)$processes, `[[`, character(1), "name")
    )
    # kinship stores and neutral alleles are part of the compared final states
    expect_false(is.null(authored$states[[1L]]$kinship))
    expect_identical(authored$states[[1L]]$markers$n_loci, 8L)
  }
})

test_that("O1c: the closure-free grizzly matches the shipped native lifecycle", {
  grizzly <- grizzly_native_env()
  for (mortality in c(0, 0.25)) {
    parameters <- grizzly$grizzly_parameters(adult_female_mortality = mortality,
                                             adult_male_mortality = mortality / 2)
    native <- run_scenario(grizzly$grizzly_scenario(parameters, n_runs = 10L, n_steps = 12L,
                                                    seed = 1987L), keep = keep_all)
    model <- authored_grizzly(mortality, mortality / 2)
    authored <- run_scenario(compile_scenario(model, n_runs = 10L, seed = 1987L), keep = keep_all)
    expect_same_run(native, authored)
  }
  expect_true(any(native$events$event_type == "death" & native$events$label == "loss_of_mother" &
                    native$events$value > 0))
})

test_that("O1d: two-patch dispersal matches as a run and as paired and structural ensembles", {
  native <- run_scenario(native_two_patch(), keep = keep_all)
  authored <- run_scenario(compile_scenario(authored_two_patch(), n_runs = 6L, seed = 77L),
                           keep = keep_all)
  expect_same_run(native, authored)
  expect_true(any(authored$events$event_type == "patch_transition"))

  summarise <- function(run, row) {
    cbind(summarise_pva(run, threshold = 10), B_final = mean(run$census$B[run$census$time == 13L]))
  }
  design <- data.frame(capacity = c(30, 30, 18), base_survival = c(0.8, 0.7, 0.8))
  native_design <- cbind(design, pair = 1L)
  native_ensemble <- run_pva_ensemble(
    native_design,
    build = function(row) native_two_patch(row$capacity, row$base_survival),
    n_runs = 5L, summarise = summarise, seed = 404L, seed_by = "pair"
  )
  authored_ensemble <- run_pva_ensemble(
    design, build = authored_two_patch(), n_runs = 5L, summarise = summarise,
    seed = 404L, seed_by = TRUE
  )
  shared <- setdiff(names(authored_ensemble), "pair")
  expect_identical(as.data.frame(authored_ensemble)[shared],
                   as.data.frame(native_ensemble)[shared])
  expect_length(unique(authored_ensemble$member_seed), 1L)
  expect_true(isTRUE(attr(authored_ensemble, "provenance")$seed_by))

  # structural comparison: the same parameters with and without the dispersal step
  structural <- data.frame(model = c("connected", "isolated", "connected"),
                           capacity = c(30, 30, 18), stringsAsFactors = FALSE)
  native_structural <- run_pva_ensemble(
    cbind(structural, pair = 1L),
    build = function(row) native_two_patch(row$capacity, disperse = row$model == "connected"),
    n_runs = 5L, summarise = summarise, seed = 405L, seed_by = "pair"
  )
  authored_structural <- run_pva_ensemble(
    structural,
    build = list(connected = authored_two_patch(), isolated = authored_two_patch(disperse = FALSE)),
    n_runs = 5L, summarise = summarise, seed = 405L, seed_by = TRUE
  )
  shared <- setdiff(names(authored_structural), "pair")
  expect_identical(as.data.frame(authored_structural)[shared],
                   as.data.frame(native_structural)[shared])
  expect_false(identical(authored_structural$final_mean[[1L]], authored_structural$final_mean[[2L]]))
})

test_that("O1: step order is biology - releases after or before total mortality", {
  base <- pva_model(init = data.frame(age = 2L, sex = c("F", "M"), n = 3L), n_steps = 1L)
  release <- function(model) {
    step_introduce(model, count = 2L, fields = list(sex = c("F", "M"), age = 1L), name = "release")
  }
  after <- base |> step_survival(0) |> release() |> step_census()
  before <- base |> release() |> step_survival(0) |> step_census()
  run_after <- run_scenario(compile_scenario(after, n_runs = 3L, seed = 1L))
  run_before <- run_scenario(compile_scenario(before, n_runs = 3L, seed = 1L))
  final <- function(run) run$census$n_alive[run$census$phase == "interval"]
  expect_identical(final(run_after), rep(2, 3L))
  expect_identical(final(run_before), rep(0, 3L))
  expect_identical(sum(run_after$accounting$deaths_introduced), 0L)
  expect_identical(sum(run_before$accounting$deaths_introduced), 6L)
  expect_identical(sum(run_after$accounting$introductions), 6L)
  expect_true(all(summarise_accounting(run_before)$reconciled))
})

test_that("O1e: surveys, weighted quotas and retained sires survive compilation unchanged", {
  native_scenario <- native_herd()
  scenario <- compile_scenario(authored_herd(), n_runs = 8L, seed = 1993L)
  native <- run_scenario(native_scenario, keep = keep_all)
  authored <- run_scenario(scenario, keep = keep_all)
  expect_same_run(native, authored)
  # the engine still recognises the survey and the cross-interval sire lookup
  execution <- OpenPVA:::.prepare_execution(scenario$processes)
  reference <- OpenPVA:::.prepare_execution(native_scenario$processes)
  expect_identical(execution$survey, reference$survey)
  expect_identical(execution$sire_lookup, reference$sire_lookup)
  expect_identical(execution$snapshot_sires, reference$snapshot_sires)
  expect_true(execution$has_survey)
  fawns <- do.call(rbind, authored$ledgers)
  fawns <- fawns[fawns$origin == "birth", ]
  expect_gt(nrow(fawns), 0L)
  expect_identical(run_scenario(scenario, validation = "fast", keep = keep_all)$ledgers,
                   authored$ledgers)
})
