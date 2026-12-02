test_that("two-animal detections and zero-triggered releases match their exact distribution", {
  n <- 2048L
  monitor <- survey_process(function(pop, state, context, params) c(1, 3) / 4)
  quota <- survey_quota(rule = function(obs, state, context, params) as.integer(obs$count == 0))
  release <- introduction_process(quota, function(n, state, context, params) list(sex = "F", age = 1L))
  spec <- scenario_spec("two animals", n, 1L, function() pva_population(c("F", "M"), 1L),
                        list(monitor, release, census_process()), seed = 217L)
  result <- run_scenario(spec)
  detections <- result$events$value[result$events$event_type == "survey_detection"]
  observed <- tabulate(detections + 1L, 3L) / n
  expected <- c(3, 10, 3) / 16
  expect_length(detections, n)
  expect_true(all(abs(observed - expected) < 3 * sqrt(expected * (1 - expected) / n)))
  expect_equal(result$census$n_alive, 2L + (detections == 0L))
  expect_lt(abs(mean(result$census$n_alive) - (2 + 3/16)), 3 * sqrt((3/16) * (13/16) / n))
  expect_identical(unique(result$events$event_type),
                   c("survey_visit", "survey_detection", "introduction"))
  expect_true(all(result$accounting$n_after == result$accounting$n_before +
                    result$accounting$introductions))
})

test_that("survey records distinguish an observed zero, a skip, and a stale observation", {
  state <- pva_state(pva_population(c("F", "M"), 1L))
  called <- survey_process(1, eligible = function(pop, ...) pop$sex == "F", when = c(0L, 2L))
  rule <- function(obs, state, context, params) params$quota + obs$count
  quota <- survey_quota(rule = rule, on_skip = 0L)
  release <- introduction_process(quota, function(n, ...) list(sex = "F", age = 0L),
                                  params = list(quota = 2L))
  first <- execute_processes(state, list(called, release), dt = 0.25)
  expect_identical(unclass(first$state$globals$survey),
                   list(run = 1L, time = 0L, dt = 0.25, phase = "interval",
                        visited = TRUE, count = 1L, ids = 1L))
  expect_identical(first$events$value, c(1, 1, 3))
  expect_error(execute_processes(state, list(release), dt = 0.25), "requires|missing")
  expect_error(execute_processes(first$state, list(release), time = 1, dt = 0.25), "stale")
  expect_error(execute_processes(first$state, list(release), run = 2L, dt = 0.25), "stale")
  expect_error(execute_processes(first$state, list(release), dt = 1), "stale")
  expect_error(execute_processes(first$state, list(release), dt = 0.25), "stale")
  reused <- scenario_spec("another scenario", 1L, 1L, function() first$state,
                          list(release), seed = 3L, dt = 0.25)
  expect_error(run_scenario(reused), "stale")
  second <- execute_processes(first$state, list(called, release), time = 1, dt = 0.25)
  expect_identical(unclass(second$state$globals$survey),
                   list(run = 1L, time = 1L, dt = 0.25, phase = "interval",
                        visited = FALSE, count = NA_integer_, ids = integer()))
  expect_identical(second$state$survey_seed, first$state$survey_seed)
  expect_identical(second$events$event_type, c("survey_skip", "introduction"))
  expect_identical(second$events$value, c(1, 0))
  context <- list(run = 1L, time = 1L, dt = 0.25, phase = "interval")
  skip_rule <- function(obs, state, context, params) if (is.na(obs$count)) params$n
  expect_identical(survey_quota(rule = rule, on_skip = skip_rule)(
    second$state, context, list(n = 4)), 4L)
  expect_error(survey_quota(rule)(second$state, context, list()), "skipped")
  expect_error(survey_quota(rule = rule, on_skip = -1), "on_skip")
  expect_error(survey_process(2), "detection")
  expect_error(execute_processes(state, list(survey_process(1, when = function(...) NA))), "when")
  no_animals <- pva_state(pva_population(character(), integer()))
  zero <- execute_processes(no_animals, list(survey_process(1)))$state$globals$survey
  expect_identical(zero$count, 0L)
  expect_identical(zero$ids, integer())
  expect_true(zero$visited)
})

test_that("standalone surveys advance foreign CMRG words and preserve caller normals", {
  OpenPVA:::.with_rng_restored({
    initial <- pva_state(pva_population(rep("F", 12L), 1L))
    OpenPVA:::.set_pva_seed(74L)
    native <- .GlobalEnv$.Random.seed
    detected <- which(stats::runif(12L) < 0.5)
    advanced <- .GlobalEnv$.Random.seed
    next_normal <- function() {
      set.seed(18L, "Mersenne-Twister", "Box-Muller")
      stats::rnorm(1L)
      .GlobalEnv$.Random.seed
    }
    next_normal()
    expected <- stats::rnorm(1L)
    for (header in c(10407L, 110407L)) {
      initial$survey_seed <- native
      initial$survey_seed[1L] <- header
      before <- next_normal()
      state <- expect_no_warning(execute_processes(initial, list(survey_process(0.5))))$state
      expect_identical(.GlobalEnv$.Random.seed, before)
      expect_identical(stats::rnorm(1L), expected)
      expect_identical(state$globals$survey$ids, detected)
      expect_identical(state$survey_seed, c(header, advanced[-1L]))
      before <- next_normal()
      broken <- survey_process(function(...) { stats::rnorm(3L); stop("callback failed") })
      expect_error(execute_processes(initial, list(broken)), "callback failed")
      expect_identical(.GlobalEnv$.Random.seed, before)
      expect_identical(stats::rnorm(1L), expected)
      expect_identical(initial$survey_seed, c(header, native[-1L]))
    }
  })
})

test_that("saved surveys with source references retain their private stream on workers", {
  monitor <- survey_process(0.5)
  callback <- monitor$run
  body(callback) <- parse(text = deparse(body(callback)), keep.source = TRUE)[[1L]]
  monitor$run <- unserialize(serialize(callback, NULL))
  model <- scenario_spec("saved survey", 2L, 2L, function() pva_population(c("F", "M"), 1L),
                         list(monitor), seed = 23L)
  serial <- run_scenario(model, keep = "state")
  socket <- run_scenario(model, parallel = TRUE, workers = 2L, backend = "psock", keep = "state")
  expect_identical(serial$states, socket$states)
  expect_length(serial$states[[1L]]$survey_seed, 7L)
  edit <- pva_process("survey", function(state, context, params) {
    state$survey_seed <- parallel::nextRNGSubStream(state$survey_seed)
    pva_result(state)
  })
  expect_error(execute_processes(serial$states[[1L]], list(edit)), "engine-owned survey")
})

test_that("all surveys consume replicate substream five in process and interval order", {
  init <- function() {
    stats::runif(5L)
    pva_population(c("F", "M", "F"), 1L)
  }
  two_fields <- list(survey_process(0.4, field = "north"),
                     survey_process(0.8, field = "south", when = c(0L, 2L)))
  run <- run_scenario(scenario_spec("two surveys", 3L, 3L, init, two_fields, seed = 197L),
                      keep = c("state", "events"))
  expect_identical(run$provenance$substreams[["survey"]], 5L)
  for (i in seq_along(run$states)) {
    cursor <- run$provenance$streams[[i]]
    for (j in seq_len(5L)) cursor <- parallel::nextRNGSubStream(cursor)
    reference <- OpenPVA:::.with_rng_restored({
      assign(".Random.seed", cursor, envir = .GlobalEnv)
      counts <- vapply(c(0.4, 0.8, 0.4, 0.4, 0.8), function(p) sum(stats::runif(3L) < p),
                       integer(1))
      list(counts = counts, cursor = .GlobalEnv$.Random.seed)
    })
    rows <- run$events$run == i & run$events$event_type == "survey_detection"
    expect_equal(run$events$value[rows], reference$counts)
    expect_identical(run$states[[i]]$survey_seed, reference$cursor)
    expect_identical(run$events$label[rows], c("north", "south", "north", "north", "south"))
  }
})

test_that("observation alone leaves demographic histories, genotypes and pedigree identical on all backends", {
  base <- managed_scenario(limit = 14L, n_loci = 8L, n_runs = 4L, n_steps = 5L, seed = 31L)
  view <- survey_process(
    function(pop, state, context, params) stats::pnorm(stats::rnorm(length(pop$id))),
    when = function(state, context, params) stats::runif(1L) < 0.8, name = "monitor")
  observed <- base
  observed$processes <- c(observed$processes, list(view))
  keep <- c("census", "events", "accounting", "ledger", "state")
  truth <- run_scenario(base, keep = keep)
  serial <- run_scenario(observed, keep = keep)
  for (backend in c("psock", if (.Platform$OS.type != "windows") "fork")) {
    other <- run_scenario(observed, parallel = TRUE, backend = backend, workers = 2L, keep = keep)
    compare <- c("states", "events", "census", "accounting", "ledgers", "provenance")
    expect_identical(other[compare], serial[compare])
  }
  expect_identical(serial$census, truth$census)
  expect_identical(serial$ledgers, truth$ledgers)
  demographic_events <- serial$events[serial$events$process_name != "monitor", , drop = FALSE]
  rownames(demographic_events) <- NULL
  expect_identical(demographic_events, truth$events)
  accounts <- serial$accounting[serial$accounting$process_index <= length(base$processes), ]
  rownames(accounts) <- NULL
  expect_identical(accounts, truth$accounting)
  for (i in seq_along(truth$states)) {
    expect_identical(serial$states[[i]]$population, truth$states[[i]]$population)
    expect_identical(serial$states[[i]]$kinship, truth$states[[i]]$kinship)
    expect_identical(serial$states[[i]]$markers, truth$states[[i]]$markers)
  }
})

test_that("survey evaluation and seeded runners preserve the caller's pending Box-Muller deviate", {
  old <- .GlobalEnv$.Random.seed
  kind <- RNGkind()
  on.exit({
    suppressWarnings(do.call(RNGkind, as.list(kind)))
    if (is.null(old)) rm(".Random.seed", envir = .GlobalEnv) else
      assign(".Random.seed", old, envir = .GlobalEnv)
  })
  survey <- survey_process(function(pop, ...) stats::pnorm(stats::rnorm(length(pop$id))),
                           when = function(...) { stats::rnorm(1L); TRUE })
  broken <- survey_process(function(...) { stats::rnorm(1L); stop("detection failed") })
  init <- function() pva_population(c("F", "M"), 1L)
  state <- pva_state(init())
  build <- function(row) list(n_steps = 1L, init_fun = init, processes = list(survey, census_process()))
  spec <- scenario_spec("observed", 2L, 1L, init, list(survey), seed = 1L)
  probe <- function(action, uniform) {
    set.seed(276L, uniform, "Box-Muller")
    stats::rnorm(1L)
    action()
    list(seed = .GlobalEnv$.Random.seed, kind = RNGkind(), normals = stats::rnorm(3L))
  }
  actions <- list(function() execute_processes(state, list(survey)),
                  function() expect_error(execute_processes(state, list(broken)), "detection failed"),
                  function() run_scenario(spec),
                  function() run_scenario(spec, parallel = TRUE, backend = "psock"),
                  function() run_pva_ensemble(data.frame(x = 1L), build, n_runs = 2L, seed = 1L),
                  function() {
                    spec$processes <- list(broken)
                    expect_error(run_scenario(spec), "detection failed")
                  })
  if (.Platform$OS.type != "windows") {
    actions <- c(actions, list(function() run_scenario(spec, parallel = TRUE, backend = "fork")))
  }
  for (uniform in c("Mersenne-Twister", "L'Ecuyer-CMRG")) {
    expected <- probe(function() NULL, uniform)
    for (action in actions) expect_identical(probe(action, uniform), expected)
  }
  rm(".Random.seed", envir = .GlobalEnv)
  invisible(execute_processes(state, list(survey)))
  expect_false(exists(".Random.seed", envir = .GlobalEnv, inherits = FALSE))
  invisible(run_scenario(spec))
  expect_false(exists(".Random.seed", envir = .GlobalEnv, inherits = FALSE))
})

test_that("CMRG roots equal base R including rejected and signed-NA generator words", {
  seeds <- c(0L, 1L, 217L, .Machine$integer.max, 1741922965L, 75348296L, 1303866489L)
  OpenPVA:::.with_rng_restored({
    for (seed in seeds) {
      set.seed(seed, "L'Ecuyer-CMRG", "Inversion", "Rejection")
      reference <- .GlobalEnv$.Random.seed
      OpenPVA:::.set_pva_seed(seed)
      expect_identical(.GlobalEnv$.Random.seed, reference)
    }
  })
  expect_identical(OpenPVA:::.pva_rng_header(100203L), 110407L)
  expect_identical(OpenPVA:::.pva_rng_header(1000203L), 1010407L)
  if ("binom.kind" %in% names(formals(RNGkind))) {
    for (method in c("Buggy BTPE", "BTPE")) {
      OpenPVA:::.with_rng_restored({
        suppressWarnings(do.call(set.seed, list(seed = 23L, kind = "L'Ecuyer-CMRG",
          normal.kind = "Inversion", sample.kind = "Rejection", binom.kind = method)))
        base_seed <- .GlobalEnv$.Random.seed
        probe <- scenario_spec("root", 1L, 1L, function() pva_population("F", 1L),
                               list(survey_process(0.5)), seed = 23L)
        result <- run_scenario(probe, keep = "state")
        expect_identical(result$provenance$streams[[1L]], base_seed)
        expect_identical(result$states[[1L]]$survey_seed[1L], base_seed[1L])
      })
    }
  }
})
