# O2: authored models are compiled here inside local function scopes, never in
# the global environment, and must run identically on fresh --vanilla workers.

compiled_closures <- function(scenario) {
  found <- list()
  visit <- function(x) {
    if (is.function(x)) {
      found[[length(found) + 1L]] <<- x
    } else if (is.list(x)) {
      for (part in x) visit(part)
    }
  }
  visit(lapply(scenario$processes, `[[`, "params"))
  found
}

test_that("compiled closures capture nothing from the global environment", {
  local({
    for (scenario in list(
      compile_scenario(authored_island(), list(adaptive = TRUE), n_runs = 2L),
      compile_scenario(authored_two_patch(), n_runs = 2L),
      compile_scenario(authored_herd(), n_runs = 2L)
    )) {
      callbacks <- scenario[c("init_fun", "processes", "initial_census")]
      expect_length(OpenPVA:::.callback_bindings(callbacks), 0L)
      for (closure in compiled_closures(scenario)) {
        scope <- environment(closure)
        if (is.null(scope)) next
        expect_false(identical(scope, globalenv()))
        expect_identical(topenv(scope), asNamespace("OpenPVA"))
      }
    }
  })
})

test_that("authored scenarios match serial execution on PSOCK and fork workers", {
  local({
    scenarios <- list(
      island = compile_scenario(authored_island(), list(adaptive = TRUE), n_runs = 6L, seed = 31L),
      patches = compile_scenario(authored_two_patch(), n_runs = 6L, seed = 32L),
      herd = compile_scenario(authored_herd(), n_runs = 6L, seed = 33L),
      grizzly = compile_scenario(authored_grizzly(0.2, 0.1), n_runs = 6L, seed = 34L)
    )
    for (scenario in scenarios) {
      serial <- run_scenario(scenario, keep = keep_all)
      socket <- run_scenario(scenario, parallel = TRUE, workers = 2L, backend = "psock",
                             keep = keep_all)
      expect_same_run(serial, socket)
      if (.Platform$OS.type != "windows") {
        fork <- run_scenario(scenario, parallel = TRUE, workers = 2L, backend = "fork",
                             keep = keep_all)
        expect_same_run(serial, fork)
      }
    }
  })
})

test_that("authored ensembles match serial execution on PSOCK and fork workers", {
  local({
    design <- data.frame(model = c("connected", "isolated", "connected", "isolated"),
                         capacity = c(30, 30, 18, 18), stringsAsFactors = FALSE)
    models <- list(connected = authored_two_patch(), isolated = authored_two_patch(FALSE))
    run <- function(...) {
      run_pva_ensemble(design, models, n_runs = 4L, seed = 71L, seed_by = TRUE, ...)
    }
    serial <- run()
    expect_identical(run(workers = 2L, backend = "psock"), serial)
    if (.Platform$OS.type != "windows") {
      expect_identical(run(workers = 2L, backend = "fork"), serial)
    }
    paired_by_column <- run_pva_ensemble(design, models, n_runs = 4L, seed = 71L,
                                         seed_by = "capacity")
    expect_length(unique(paired_by_column$member_seed), 2L)
    independent <- run_pva_ensemble(design, models, n_runs = 4L, seed = 71L)
    expect_length(unique(independent$member_seed), 4L)
  })
})

test_that("authoring and audit functions leave the caller's RNG untouched", {
  model <- authored_island()
  grDevices::pdf(NULL)
  on.exit(grDevices::dev.off(), add = TRUE)
  actions <- list(
    pva_model = function() authored_island(),
    compile_scenario = function() compile_scenario(model, list(adaptive = TRUE), n_runs = 2L),
    describe_model = function() describe_model(model, list(fixed = TRUE)),
    describe_parameters = function() describe_parameters(model),
    describe_lifecycle = function() describe_lifecycle(model),
    format_lifecycle = function() format_lifecycle(model, "mermaid"),
    plot = function() plot(model),
    print = function() utils::capture.output(print(model))
  )
  kind <- RNGkind()
  had_seed <- exists(".Random.seed", envir = globalenv(), inherits = FALSE)
  saved <- if (had_seed) get(".Random.seed", envir = globalenv())
  on.exit({
    do.call(RNGkind, as.list(kind))
    if (had_seed) assign(".Random.seed", saved, envir = globalenv())
  }, add = TRUE)
  for (label in names(actions)) {
    # (i) a caller with no seed still has none afterwards
    if (exists(".Random.seed", envir = globalenv(), inherits = FALSE)) {
      rm(".Random.seed", envir = globalenv())
    }
    actions[[label]]()
    expect_false(exists(".Random.seed", envir = globalenv(), inherits = FALSE), label = label)
    # (ii) a pending Box-Muller normal is neither consumed nor discarded
    set.seed(2718, normal.kind = "Box-Muller")
    reference <- stats::rnorm(2L)
    set.seed(2718, normal.kind = "Box-Muller")
    stats::rnorm(1L)
    before <- .GlobalEnv$.Random.seed
    actions[[label]]()
    expect_identical(.GlobalEnv$.Random.seed, before, label = label)
    expect_identical(stats::rnorm(1L), reference[[2L]], label = label)
  }
})

test_that("neutral markers and passive surveys leave demographic histories bit-identical", {
  history <- function(model, overrides = list()) {
    run <- run_scenario(compile_scenario(model, overrides, n_runs = 5L, seed = 90L),
                        keep = c("census", "ledger", "state"))
    list(n = run$census$n_alive,
         ledgers = lapply(run$ledgers, function(ledger) ledger[c("id", "sex", "age", "mother_id",
                                                                 "father_id", "exit_time", "exit_type")]),
         F = lapply(run$states, function(state) state$population$pedigree_F))
  }
  with_markers <- authored_island()
  without_markers <- with_markers
  without_markers$settings$n_loci <- 0L
  expect_identical(history(with_markers), history(without_markers))
  # a survey that nothing acts on draws only from its own substream
  watched <- authored_island()
  watched$steps <- watched$steps[!vapply(watched$steps, function(step) {
    step$name %in% c("adaptive_release", "fixed_release")
  }, logical(1))]
  expect_identical(history(watched, list(adaptive = TRUE)), history(with_markers))
})
