test_that("helper forwarding preserves parameter liveness for each step", {
  base <- pva_model(params = list(active = FALSE, extra = 3L, spare = 9),
                    init = pva_population(c("F", "M"), 2L), n_steps = 1L)
  model <- base |>
    step_environment(w = env_ar1(0.4, 0.5), level = env_trend(0.5)) |>
    step_reproduction(0.5, litter_poisson(1), offspring_sex_bernoulli(0.5),
                      mate = mate_min_kinship()) |>
    step_reproduction(0.5, litter_binomial(3L, 2), offspring_sex_bernoulli(1), name = "late") |>
    step_introduce(~ extra, list(sex = "F", age = 1L), enabled = ~ active) |>
    step_census()
  expect_error(compile_scenario(model, list(extra = 4L)), "extra.*only by the disabled")
  expect_identical(describe_parameters(model)$status,
                   c("active", "inactive: only disabled steps use it", "unused"))
  scenario <- compile_scenario(model)
  expect_true(all(vapply(scenario$processes, function(p) !length(p$params$user), logical(1))))

  indirect <- function(pop, state, context, params) params[[tolower("EXTRA")]]
  tagged <- base |>
    step_reproduction(1, litter_poisson(indirect), offspring_sex_bernoulli(), uses = "extra") |>
    step_census()
  scenario <- compile_scenario(tagged, list(extra = 2L), n_runs = 1L, seed = 4L)
  expect_identical(scenario$processes[[1L]]$params$user, list(active = FALSE, extra = 2L, spare = 9))
  expect_true(all(summarise_accounting(run_scenario(scenario))$reconciled))
  undeclared <- base |> step_reproduction(1, litter_poisson(indirect), offspring_sex_bernoulli())
  expect_error(compile_scenario(undeclared), "reproduction.*uses")
  expect_error(compile_scenario(tagged, list(spare = 4)), "spare.*no effect")
  nested <- base |>
    step_reproduction(1, litter_poisson(function(pop, state, context, params) params$extra),
                      offspring_sex_bernoulli())
  expect_identical(describe_parameters(nested)$used_by[[2L]], "reproduction")
  expect_error(step_survival(base, 1, uses = "exrta"), "unknown parameter 'exrta'")

  factory <- function(p) removal_process(count = p[[tolower("EXTRA")]], order = "id")
  expect_error(compile_scenario(base |> step_process(factory)), "step 1 'process'.*uses")
  used <- base |> step_process(factory, uses = "extra") |> step_census()
  run <- run_scenario(compile_scenario(used, list(extra = 1L), n_runs = 1L, seed = 4L))
  expect_equal(tail(run$census$n_alive, 1L), 1)
})

test_that("indirect callbacks bind the full list and declare their override dependencies", {
  base <- pva_model(params = list(harsh = TRUE, s = 0.5, bonus = 0.25, spare = 1),
                    init = pva_population(rep("F", 20L), 1L), n_steps = 2L)
  run <- function(model, ...) {
    run_scenario(compile_scenario(model, overrides = list(...), n_runs = 1L, seed = 13L))$census
  }
  survival <- function(pop, state, context, params) {
    cfg <- params
    rep(if (isTRUE(cfg$harsh)) 0 else 1, length(pop$id))
  }
  model <- function(...) step_survival(base, survival, ...) |> step_census()
  expect_error(compile_scenario(model()), "step 1 'survival'.*uses = c.*uses = character")
  declared <- model(uses = "harsh")
  expect_equal(run(declared)$n_alive, c(20, 0, 0))
  expect_equal(run(declared, harsh = FALSE)$n_alive, c(20, 20, 20))
  expect_error(run(declared, spare = 0), "override 'spare' has no effect")
  expect_equal(run(model(enabled = FALSE))$n_alive, c(20, 20, 20))

  probability <- function(pop, state, context, params) params$s + sum(unlist(params["bonus"]))
  metric <- function(...) step_census(base, list(n_alive = ~N, prob = probability), ...)
  full <- metric(uses = c("s", "bonus"))
  partial <- metric(uses = "s")
  expect_equal(run(full)$prob, rep(0.75, 3L))
  expect_equal(run(partial)$prob, rep(0.75, 3L))
  expect_equal(run(full, bonus = 0.5)$prob, rep(1, 3L))
  expect_equal(run(partial, s = 0.25)$prob, rep(0.5, 3L))
  expect_error(run(partial, bonus = 0.5), "override 'bonus' has no effect")
  expect_identical(describe_parameters(partial)$used_by, c("", "census", "", ""))

  keep_all <- function(pop, unused) rep(1, length(pop$id))
  forward <- function(pop, state, context, params) keep_all(pop, params)
  unread <- base |> step_survival(forward, uses = character()) |> step_census()
  expect_equal(run(unread)$n_alive, c(20, 20, 20))
  expect_error(run(unread, harsh = FALSE), "override 'harsh' has no effect")

  when <- function(state, context, params) isTRUE(as.list(params)$harsh)
  scheduled <- function(...) step_process(base, survival_process(0), when = when, ...) |> step_census()
  expect_error(compile_scenario(scheduled()), "step 1 'survival'.*uses")
  expect_equal(run(scheduled(uses = "s"))$n_alive, c(20, 0, 0))

  default_read <- function(pop, state, context, params, p = params$s) p
  expect_equal(run(base |> step_survival(default_read) |> step_census(), s = 0)$n_alive, c(20, 0, 0))
  native_params <- function(params) {
    survival_process(function(pop, state, context, params) do.call(min, params),
                     params = list(survival = 1))
  }
  expect_equal(run(base |> step_process(native_params) |> step_census())$n_alive, c(20, 20, 20))
})

test_that("factories run exactly once when enabled and cannot draw biology at compile time", {
  calls <- 0L
  make <- function(params) {
    calls <<- calls + 1L
    environment_process(list(w = env_ar1(0)))
  }
  base <- pva_model(init = pva_population("F", 2L), n_steps = 1L)
  model <- base |>
    step_process(function(params) stop("disabled factory ran"), enabled = FALSE) |>
    step_process(make) |> step_survival(~ shift_logit(0.8, w))
  scenario <- compile_scenario(model)
  expect_identical(calls, 1L)
  expect_identical(scenario$processes[[2L]]$requires, c("population.alive", "globals.w"))
  random <- base |> step_process(function(params) survival_process(stats::pnorm(stats::rnorm(1L))))
  for (seed in 1:2) {
    set.seed(seed)
    before <- .GlobalEnv$.Random.seed
    expect_error(compile_scenario(random, seed = 99L), "step 1.*stochastic process factory")
    expect_identical(.GlobalEnv$.Random.seed, before)
  }
})

test_that("initializers and compile diagnostics preserve a pending Box-Muller draw", {
  create <- function() pva_model(
    init = function() pva_population("F", 2L, measurement = stats::rnorm(1L)),
    n_steps = 2L
  ) |> step_census()
  model <- create()
  broken <- model |> step_age(when = ~typo)
  random <- model |> step_process(function(params) survival_process(stats::runif(1L)))
  grDevices::pdf(NULL)
  on.exit(grDevices::dev.off(), add = TRUE)
  kind <- RNGkind()
  on.exit(do.call(RNGkind, as.list(kind)), add = TRUE)
  reseeded <- function() pva_model(init = function() {
    set.seed(88L)
    pva_population("F", 1L, measurement = stats::rnorm(1))
  }, n_steps = 1L)
  reseeding_factory <- model |> step_process(function(p) { set.seed(88L); age_process() })
  actions <- list(create, reseeded,
                  function() expect_error(compile_scenario(reseeding_factory), "changed the RNG"),
                  function() compile_scenario(model), function() describe_model(model),
                  function() describe_parameters(model), function() describe_lifecycle(model),
                  function() plot(model), function() expect_error(compile_scenario(broken), "typo"),
                  function() expect_error(compile_scenario(random), "stochastic process factory"))
  for (action in actions) {
    set.seed(39L, normal.kind = "Box-Muller")
    reference <- stats::rnorm(2L)[[2L]]
    set.seed(39L, normal.kind = "Box-Muller")
    stats::rnorm(1L)
    before <- .GlobalEnv$.Random.seed
    action()
    expect_identical(.GlobalEnv$.Random.seed, before)
    expect_identical(stats::rnorm(1L), reference)
  }
  run <- run_scenario(compile_scenario(model, n_runs = 3L, seed = 23L), keep = "state")
  samples <- vapply(run$states, function(s) s$population$measurement, numeric(1))
  expect_length(unique(samples), 3L)
})

test_that("field plans distinguish schedules, survey records and the founder census", {
  base <- pva_model(init = pva_population(rep("F", 20L), 1L), n_steps = 2L)
  weather <- function(model) model |>
    step_environment(w = env_ar1(0.2), when = ~time >= 1L) |>
    step_survival(~shift_logit(0.8, w))
  expect_error(compile_scenario(weather(base)), "survival.*global 'w'.*scheduled")
  first <- base |> step_environment(w = ~0, when = ~time == 0L) |> step_survival(~shift_logit(0.8, w))
  expect_s3_class(compile_scenario(first), "pva_scenario")
  seasonal <- base |> step_environment(w = ~0, when = ~time >= 1L) |>
    step_survival(~shift_logit(0.8, w), when = ~time >= 1L) |> step_census()
  seasonal_run <- run_scenario(compile_scenario(seasonal, n_runs = 1L, seed = 8L))
  expect_equal(seasonal_run$census$n_alive[1:2], c(20, 20))
  initial <- base
  initial$globals <- list(w = 0)
  expect_s3_class(compile_scenario(weather(initial)), "pva_scenario")
  expect_error(compile_scenario(base |> step_age(when = ~isTRUE(wet)) |> step_environment(wet = ~TRUE)),
               "age.*global 'wet'.*before")
  timed <- base |> step_environment(wet = ~TRUE) |> step_age(when = ~isTRUE(wet))
  expect_true("globals.wet" %in% compile_scenario(timed)$processes[[2L]]$requires)
  quota <- survey_quota(~observed, field = "obs", on_skip = 0L)
  expect_error(compile_scenario(base |> step_environment(obs = ~1) |> step_remove(count = quota)),
               "removal.*survey_quota.*survey writer.*obs")
  expect_error(compile_scenario(base |> step_survey(1, field = "obs") |>
                 step_environment(obs = ~1) |> step_remove(count = quota)), "survey writer.*obs")
  census <- function(model) model |> step_environment(w = ~1) |> step_census(list(weather = ~w))
  expect_error(compile_scenario(census(base)), "initial_census.*census.*globals.w")
  run <- run_scenario(compile_scenario(census(initial), n_runs = 1L, seed = 7L))
  expect_equal(run$census$weather, c(0, 1, 1))
})

test_that("a skipped catastrophe clears its flag without further mortality", {
  model <- pva_model(init = pva_population(rep("F", 1000L), 1L), n_steps = 3L) |>
    step_catastrophe(1, name = "storm", when = ~time == 0L) |>
    step_survival(~ifelse(storm, 0.5, 1)) |> step_census()
  result <- run_scenario(compile_scenario(model, n_runs = 1L, seed = 1L), keep = c("census", "state"))
  n <- result$census$n_alive
  expect_equal(n[[1L]], 1000)
  expect_true(n[[2L]] > 400 && n[[2L]] < 600)
  expect_identical(n[2:4], rep(n[[2L]], 3L))
  expect_false(result$states[[1L]]$globals$storm)
})

test_that("the escape hatch preserves native survey schedules and substream five", {
  base <- pva_model(params = list(last = 1), init = pva_population(rep("F", 40L), 2L),
                    n_steps = 3L)
  watched <- base |>
    step_process(survey_process(0.5, when = 1:2),
                 when = function(state, context, params) context$time <= params$last) |>
    step_survival(0.8) |> step_census()
  scenario <- compile_scenario(watched, n_runs = 1L, seed = 82L)
  expect_identical(scenario$processes[[1L]]$run, OpenPVA:::.run_survey)
  run <- run_scenario(scenario)
  expect_identical(run$events$time[run$events$event_type == "survey_skip"], c(0L, 2L))
  expect_identical(run$events$time[run$events$event_type == "survey_visit"], 1L)
  bare <- base |> step_survival(0.8) |> step_census()
  control <- run_scenario(compile_scenario(bare, n_runs = 1L, seed = 82L))
  expect_identical(run$census$n_alive, control$census$n_alive)
  expect_identical(run$events$value[run$events$event_type == "death"],
                   control$events$value[control$events$event_type == "death"])
})

test_that("initial, newborn and release callbacks fill or override model field defaults", {
  defaults <- list(tag = 3L, site = "west")
  for (as_state in c(FALSE, TRUE)) {
    init <- function() {
      pop <- pva_population("F", 2L, tag = 9L)
      if (as_state) pva_state(pop) else pop
    }
    model <- pva_model(init = init, fields = defaults, n_steps = 1L) |>
      step_reproduction(1, litter_binomial(1L, 1), offspring_sex_bernoulli(1),
                        newborn_fields = function(...) list(site = "east")) |>
      step_introduce(2L, fields = function(...) list(sex = "M", age = 4L, tag = 7L)) |>
      step_census()
    audit <- describe_model(model)
    expect_equal(audit$n_initial, 1)
    pop <- run_scenario(compile_scenario(model, n_runs = 1L, seed = 1L), keep = "state")$states[[1]]$population
    expect_identical(pop$origin, c("initial", "birth", "introduction", "introduction"))
    expect_identical(pop$tag, c(9L, 3L, 7L, 7L))
    expect_identical(pop$site, c("west", "east", "west", "west"))
  }
})

test_that("compile validation chooses an execution default and always checks field plans", {
  base <- pva_model(init = pva_population("F", 1L), n_steps = 1L)
  model <- base |> step_census()
  for (mode in c("strict", "fast")) {
    other <- if (mode == "fast") "strict" else "fast"
    scenario <- compile_scenario(model, n_runs = 1L, seed = 2L, validation = mode)
    expect_identical(scenario$validation, mode)
    expect_identical(run_scenario(scenario)$provenance$validation, mode)
    expect_identical(run_scenario(scenario, validation = other)$provenance$validation, other)
    bad <- base |> step_process(pva_process("missing", function(state, context, params) pva_result(state),
                                            requires = "population.unknown"))
    expect_error(compile_scenario(bad, validation = mode), "missing.*population.unknown")
  }
  expect_error(compile_scenario(model, validation = TRUE), "arg")
})
