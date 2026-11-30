parity_scenario <- function(n_runs = 6L, seed = 99L) {
  pedigree_scenario(n_runs = n_runs, n_steps = 8L, seed = seed)
}

comparable <- function(result) {
  result[c("census", "events", "accounting", "states", "ledgers")]
}

test_that("a fixed seed reproduces a run and different seeds differ", {
  first <- run_scenario(parity_scenario(), keep = c("census", "events", "accounting", "state", "ledger"))
  second <- run_scenario(parity_scenario(), keep = c("census", "events", "accounting", "state", "ledger"))
  expect_identical(comparable(first), comparable(second))
  other <- run_scenario(parity_scenario(seed = 100L))
  expect_false(identical(first$census, other$census))
  expect_identical(first$provenance$root_seed, 99L)
  expect_identical(length(first$provenance$streams), 6L)
})

test_that("seeded runners restore the caller's RNG on success and failure", {
  set.seed(5L, kind = "Mersenne-Twister")
  before_kind <- RNGkind()
  before_seed <- .Random.seed
  invisible(run_scenario(parity_scenario(n_runs = 2L)))
  expect_identical(RNGkind(), before_kind)
  expect_identical(.Random.seed, before_seed)
  failing <- scenario_spec(
    "fails", n_runs = 1L, n_steps = 1L, seed = 1L,
    init_fun = function() adult_population(),
    processes = list(custom_process(function(state, context, params) stop("boom")))
  )
  expect_error(run_scenario(failing), "boom")
  expect_identical(.Random.seed, before_seed)
})

test_that("unseeded scenarios and ensembles consume exactly their root-seed draws", {
  scenario <- scenario_spec("unseeded", 1L, 1L, function() adult_population(), list(census_process()))
  build <- function(row) list(init_fun = scenario$init_fun, processes = scenario$processes, n_steps = 1L)
  set.seed(108L)
  expected <- replicate(4L, sample.int(.Machine$integer.max, 1L))
  after <- .Random.seed
  set.seed(108L)
  actual <- c(replicate(2L, run_scenario(scenario)$provenance$root_seed),
              replicate(2L, attr(run_pva_ensemble(data.frame(x = 1), build, 1L), "provenance")$root_seed))
  expect_identical(actual, expected)
  expect_identical(.Random.seed, after)
  expect_identical(anyDuplicated(actual), 0L)
})

test_that("serial, fork and PSOCK execution are bit-identical", {
  keep <- c("census", "events", "accounting", "state", "ledger")
  serial <- run_scenario(parity_scenario(), keep = keep)

  if (.Platform$OS.type != "windows") {
    forked <- run_scenario(
      parity_scenario(), parallel = TRUE, workers = 2L, backend = "fork", keep = keep
    )
    expect_identical(comparable(forked), comparable(serial))
  }
  socket <- run_scenario(parity_scenario(), parallel = TRUE, backend = "psock", keep = keep)
  expect_identical(comparable(socket), comparable(serial))
})

test_that("fresh installed-package PSOCK workers receive library paths and callback globals", {
  cluster <- parallel::makePSOCKcluster(2L, rscript_args = "--vanilla")
  on.exit(parallel::stopCluster(cluster), add = TRUE)
  clean <- parallel::clusterEvalQ(cluster, {
    vars <- c("R_LIBS", "R_LIBS_USER", "R_LIBS_SITE")
    Sys.unsetenv(vars)
    .libPaths(.Library, include.site = FALSE)
    all(is.na(Sys.getenv(vars, unset = NA_character_))) && !("OpenPVA" %in% loadedNamespaces())
  })
  expect_true(all(unlist(clean)))
  assign(".openpva_socket_rates", c(0.5, 0.85), envir = .GlobalEnv)
  assign(".openpva_socket_rate", evalq(function() .openpva_socket_rates[2L], .GlobalEnv),
         envir = .GlobalEnv)
  on.exit(rm(".openpva_socket_rate", ".openpva_socket_rates", envir = .GlobalEnv), add = TRUE)
  scenario <- scenario_spec(
    "socket", 4L, 3L, init_fun = function() pva_population(rep(c("F", "M"), 10L), 2L),
    processes = list(survival_process(function(...) .openpva_socket_rate()), census_process()), seed = 7L
  )
  serial <- run_scenario(scenario)
  expect_identical(comparable(run_scenario(scenario, parallel = TRUE, cluster = cluster)), comparable(serial))
  paths <- parallel::clusterEvalQ(cluster, getNamespaceInfo(asNamespace("OpenPVA"), "path"))
  expect_identical(unlist(paths), rep(getNamespaceInfo(asNamespace("OpenPVA"), "path"), 2L))

  assign(".openpva_socket_summary", evalq(function(x) mean(x) * .openpva_socket_rate(), .GlobalEnv),
         envir = .GlobalEnv)
  on.exit(rm(".openpva_socket_summary", envir = .GlobalEnv), add = TRUE)
  build <- function(row) {
    list(n_steps = 2L, init_fun = function() pva_population(c("F", "M"), 2L),
         processes = list(census_process()))
  }
  summarise <- function(result, row) data.frame(rate = .openpva_socket_summary(result$census$n_alive))
  design <- data.frame(x = 1:2)
  expect_identical(
    run_pva_ensemble(design, build, 2L, summarise, seed = 5L, cluster = cluster),
    run_pva_ensemble(design, build, 2L, summarise, seed = 5L)
  )
})

test_that("correlated environments, kinship mating and neutral loci are bit-identical on every backend", {
  patches <- c("a", "b", "c")
  cor <- matrix(c(1, 0.8, 1, 0.8, 1, 0.8, 1, 0.8, 1), 3L, dimnames = list(patches, patches))
  weather <- environment_process(list(
    anomaly = env_ar1(sd = c(0.4, 0.6, 0.4), phi = 0.6, cor = cor),
    climate = env_trend(function(time) c(0, 0.1 * time, if (time >= 3L) -1 else 0),
                        anomaly = "anomaly")
  ))
  scenario <- managed_scenario(limit = 14L, n_loci = 6L, n_runs = 6L, n_steps = 6L,
                               census = census_process(genetic_metrics()))
  # The environment is drawn first and drives survival through a global.
  scenario$processes <- c(list(weather), scenario$processes)
  scenario$processes[[8L]] <- survival_process(function(pop, state, context, params) {
    shift_logit(c(0.6, 0.8)[1L + (pop$age > 0L)], mean(state$globals$climate))
  }, requires = c("population.age", "globals.climate"))
  keep <- c("census", "events", "accounting", "state", "ledger")
  serial <- run_scenario(scenario, keep = keep)
  expect_identical(comparable(run_scenario(scenario, keep = keep)), comparable(serial))
  if (.Platform$OS.type != "windows") {
    forked <- run_scenario(scenario, parallel = TRUE, workers = 2L, backend = "fork", keep = keep)
    expect_identical(comparable(forked), comparable(serial))
  }
  socket <- run_scenario(scenario, parallel = TRUE, workers = 2L, backend = "psock", keep = keep)
  expect_identical(comparable(socket), comparable(serial))

  # The run exercised what it claims to: red noise, synchrony, loci and kinship.
  final <- serial$states[[1L]]
  expect_identical(final$globals$anomaly[["a"]], final$globals$anomaly[["c"]])
  expect_false(identical(final$globals$anomaly[["a"]], final$globals$anomaly[["b"]]))
  expect_identical(final$globals$climate, c(0, 0.5, -1) + final$globals$anomaly)
  expect_identical(final$markers$n_loci, 6L)
  expect_false(is.matrix(final$kinship))

  # No generator state survives from one replicate to the next: in a serial run
  # every replicate's first anomaly is the stationary draw from its own stream.
  first <- scenario
  first$n_steps <- 1L
  first$processes <- list(weather)
  one_step <- run_scenario(first, keep = "state")
  upper <- suppressWarnings(chol(cor, pivot = TRUE))
  loading <- unname(t(upper[seq_len(attr(upper, "rank")), order(attr(upper, "pivot")), drop = FALSE]))
  expect_identical(ncol(loading), 2L)
  old_seed <- .Random.seed
  for (run in seq_len(first$n_runs)) {
    assign(".Random.seed", one_step$provenance$streams[[run]], envir = .GlobalEnv)
    draws <- rnorm(2L)
    expected <- c(0.4, 0.6, 0.4) * (loading[, 1L] * draws[1L] + loading[, 2L] * draws[2L])
    expect_equal(unname(one_step$states[[run]]$globals$anomaly), expected, tolerance = 1e-14)
  }
  assign(".Random.seed", old_seed, envir = .GlobalEnv)
})

test_that("fast validation gives bit-identical output to strict validation", {
  keep <- c("census", "events", "accounting", "state", "ledger")
  strict <- run_scenario(parity_scenario(), validation = "strict", keep = keep)
  fast <- run_scenario(parity_scenario(), validation = "fast", keep = keep)
  expect_identical(comparable(fast), comparable(strict))
  expect_identical(fast$provenance$validation, "fast")

  # Retaining less output does not change what is retained.
  lean <- run_scenario(parity_scenario(), validation = "fast", keep = "census")
  expect_identical(lean$census, strict$census)
  expect_null(lean$events)
  expect_null(lean$states)
})

test_that("scenario inputs are validated", {
  ok <- list(survival_process(0.9))
  init <- function() adult_population()
  expect_error(scenario_spec("s", 0, 1, init, ok), "n_runs")
  expect_error(scenario_spec("s", 1, 1, function(x) x, ok), "no arguments")
  expect_error(scenario_spec("s", 1, 1, init, ok, seed = -1), "seed")
  expect_error(scenario_spec("s", 1, 1, init, ok, dt = 0), "dt")
  expect_error(
    scenario_spec("s", 1, 1, init, ok, initial_census = survival_process(0.5)),
    "non-mutating"
  )
  scenario <- scenario_spec("s", 2, 3, init, ok, seed = 1)
  expect_output(print(scenario), "runs: 2")
  expect_error(run_scenario(scenario, keep = "everything"), "keep must be")
  expect_error(run_scenario(list()), "scenario_spec")
  expect_output(print(run_scenario(scenario)), "root seed: 1")
  expect_null(run_scenario(scenario)$states)
})
