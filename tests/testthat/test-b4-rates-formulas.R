test_that("authored rates cover occupied strata, future ages and literal introductions", {
  init <- data.frame(sex = "F", age = 2L, n = 3L, zone = "east")
  table <- data.frame(sex = "F", age = "2-3", zone = "north", s = 1)
  model <- function(table, age = FALSE) {
    pva_model(init = init, rates = table, n_steps = 2L) |>
      step_survival(~ rate("s", by = "zone")) |> step_age(enabled = age) |> step_census()
  }
  expect_error(compile_scenario(model(table)), "step 1 'survival'.*sex F, zone east")
  table$zone <- "east"
  expect_error(compile_scenario(model(table, TRUE)), "open terminal age class.*sex F, zone east")
  expect_s3_class(compile_scenario(model(table)), "pva_scenario")
  table$age <- "2+"
  release <- model(table, TRUE) |> step_introduce(2L, list(age = 3L, sex = "F", zone = "east"))
  expect_s3_class(compile_scenario(release), "pva_scenario")
  pattern <- list(age = c(2L, 3L, 4L), sex = c("F", "M"), zone = "east")
  first <- model(table) |> step_introduce(1L, pattern)
  expect_s3_class(compile_scenario(first), "pva_scenario")
  expect_error(compile_scenario(model(table) |> step_introduce(6L, pattern)), "no rows for sex M")
  juveniles <- model(table) |> step_introduce(1L, list(age = 0L, sex = "F", zone = "east"))
  expect_error(compile_scenario(juveniles), "sex F, zone east at age 0")
  elsewhere <- model(table) |> step_introduce(1L, list(age = 3L, sex = "F", zone = "west"))
  expect_error(compile_scenario(elsewhere), "sex F, zone west")
  gap <- table[c(1L, 1L), ]
  gap$age <- c("0", "2+")
  expect_error(compile_scenario(model(gap)), "age gap.*sex F, zone east.*age 1")
})

test_that("stage rates follow newborn fields and an active maturation step", {
  rates <- data.frame(age = c("0-1", "2+"), sex = "All", stage = c("juvenile", "adult"), s = 1)
  founders <- data.frame(age = 2L, sex = c("F", "M"), stage = "adult")
  lifecycle <- function(table = rates, default = "juvenile", mature = TRUE) {
    pva_model(init = founders, fields = list(stage = default), rates = table, n_steps = 4L) |>
      step_survival(~ rate("s", by = "stage")) |> step_age() |>
      step_assign("stage", "adult", select = ~ age >= 2L, enabled = mature)
  }
  birth <- function(model, ...) {
    step_reproduction(model, 1, litter_binomial(1L, 1L, min_size = 1L), offspring_sex_bernoulli(1),
                      when = ~ time == 0L, ...)
  }
  counts <- function(model) {
    model <- model |> step_census(~ c(juveniles = sum(stage == "juvenile"), adults = sum(stage == "adult")))
    run_scenario(compile_scenario(model, n_runs = 1L, seed = 27L))$census
  }
  census <- counts(birth(lifecycle()))
  expect_equal(census$juveniles, c(0, 1, 1, 0, 0))
  expect_equal(census$adults, c(2, 2, 2, 3, 3))
  explicit <- birth(lifecycle(default = "adult"), newborn_fields = list(stage = "juvenile"))
  expect_identical(counts(explicit), census)
  native <- reproduction_process(1, litter_binomial(1L, 1L), offspring_sex_bernoulli(1),
                                 newborn_fields = list(stage = "juvenile"))
  expect_identical(counts(lifecycle() |> step_process(native, when = ~ time == 0L)), census)
  dynamic <- reproduction_process(1, litter_binomial(1L, 1L), offspring_sex_bernoulli(1),
                                  newborn_fields = function(...) list(stage = "juvenile"),
                                  newborn_field_names = "stage")
  expect_error(compile_scenario(lifecycle() |> step_process(dynamic)), "stage adult at age 0")
  expect_error(compile_scenario(birth(lifecycle(), inherit = "stage")), "stage adult at age 0")
  second <- birth(birth(lifecycle()), name = "second brood", newborn_fields = list(stage = "nursery"))
  expect_error(compile_scenario(second), "has no rows for sex F, stage nursery")

  expect_error(compile_scenario(birth(lifecycle(mature = FALSE))), "open terminal age class.*stage juvenile")
  finite_males <- rbind(transform(rates, sex = "F"), transform(rates, sex = "M", age = c("0-1", "2-3")))
  expect_error(compile_scenario(birth(lifecycle(finite_males))), "open terminal age class for sex M")

  mixed <- rbind(transform(rates, patch_id = "north"),
                 transform(rates, patch_id = "south", age = c("0-1", "2-3")))
  patch_model <- pva_model(init = transform(founders, patch_id = c("north", "south")),
                           fields = list(stage = "juvenile"), rates = mixed, n_steps = 4L) |>
    step_survival(~ rate("s", by = c("stage", "patch_id"))) |> step_age() |>
    step_assign("stage", "adult", select = ~ age >= 2L)
  expect_error(compile_scenario(birth(patch_model, inherit = "patch_id")),
               "open terminal age class for sex F, patch_id south")
})

test_that("probability inputs follow the formals of pure functions", {
  model <- pva_model(init = data.frame(sex = "F", age = 0L, n = 2L),
                     rates = data.frame(age = "0+", sex = "All", s = 1.2), n_steps = 1L)
  invalid <- model |> step_survival(~ OpenPVA::shift_logit(deviation = 0, probability = rate("s")))
  expect_error(compile_scenario(invalid), "step 1 'survival'.*s.*probability.*1.2")
  expect_error(compile_scenario(model |> step_survival(~ stats::qlogis(p = rate("s")))),
               "step 1 'survival'.*s.*probability.*1.2")
  valid <- model |> step_survival(~ stats::plogis(rate("s"))) |>
    step_reproduction(0, litter_poisson(~ rate("s")), offspring_sex_bernoulli(0.5)) |> step_census()
  expect_s3_class(compile_scenario(valid), "pva_scenario")
  expect_error(compile_scenario(model |> step_survival(~ stats::shift_logit(1, 0))),
               "stats::shift_logit")
})

test_that("logical F from CSV is unambiguous in cohorts, founders and rates", {
  cohorts <- utils::read.csv(text = "sex,age,n\nF,0,2\nF,1,3")
  expect_type(cohorts$sex, "logical")
  expect_identical(cohort_population(cohorts)$sex, rep("F", 5L))
  founders <- cohorts[c("sex", "age")]
  rates <- utils::read.csv(text = "sex,age,s\nF,0,0\nF,1+,1")
  model <- pva_model(init = founders, rates = rates, n_steps = 1L) |>
    step_survival(~ rate("s")) |> step_census()
  scenario <- compile_scenario(model, n_runs = 1L, seed = 9L)
  expect_identical(model$init$sex, c("F", "F"))
  expect_equal(run_scenario(scenario)$census$n_alive, c(2, 1))
  scope <- environment(scenario$processes[[1L]]$params$probability)
  expect_true(environmentIsLocked(scope))
  expect_true(bindingIsLocked(".rate1", scope))
  expect_false(exists("table", environment(scope$.rate1), inherits = FALSE))
  for (invalid in list(TRUE, NA)) {
    rates$sex <- invalid
    expect_error(age_sex_rate(rates, "s"), "logical sex")
  }
})

test_that("scalar row destinations recycle and patch_counts matches positional fields", {
  model <- pva_model(init = data.frame(sex = "F", age = 2L, n = 7L, zone = "north"),
                     n_steps = 1L) |>
    step_dispersal(destination = ~ "south", patches = c("north", "south"), field = "zone") |>
    step_census(~ OpenPVA::patch_counts(c("north", "south"), "zone"))
  scenario <- compile_scenario(model, n_runs = 1L, seed = 4L)
  expect_true("population.zone" %in% scenario$processes[[2L]]$requires)
  census <- run_scenario(scenario)$census
  expect_equal(census$north, c(7, 0))
  expect_equal(census$south, c(0, 7))
})

test_that("probability and rate formulas coerce logical results and preserve missing errors", {
  model <- pva_model(init = data.frame(age = 0:1, sex = "F", fertile = c(FALSE, TRUE)), n_steps = 1L)
  counts <- function(formula) {
    run <- run_scenario(compile_scenario(model |> step_survival(formula) |> step_census(),
                                         n_runs = 1L, seed = 12L))
    run$census$n_alive
  }
  expect_equal(counts(~ ifelse(age > 0, TRUE, FALSE)), c(2, 1))
  expect_equal(counts(~ fertile), c(2, 1))
  expect_equal(counts(~ TRUE), c(2, 2))
  expect_equal(counts(TRUE), c(2, 2))
  expect_error(counts(~ ifelse(age > 0, NA, FALSE)), "non-missing")
})

test_that("time trends, scoped survey fields and name suggestions resolve precisely", {
  model <- pva_model(init = data.frame(age = 1L, sex = "F", n = 3L),
                     params = list(slope = 0.5), n_steps = 2L, initial_census = FALSE)
  trend <- model |> step_environment(anomaly = ~ 1, trend = env_trend(~ slope * time + dt, "anomaly")) |>
    step_census(~ c(n_alive = N, signal = trend))
  expect_equal(run_scenario(compile_scenario(trend, n_runs = 1L, seed = 5L))$census$signal,
               c(2, 2.5))
  missing <- model |> step_environment(trend = env_trend(~ slope * time, "anomaly"))
  expect_error(compile_scenario(missing), "step 1 'environment'.*anomaly")
  expect_error(compile_scenario(model |> step_environment(t = env_trend(~ slope * N))),
               "env_trend.*N")

  surveyed <- model |> step_survey(1, field = "count") |>
    step_remove(count = survey_quota(
      ~ if (obs$visited && obs$time == 0 && length(obs$ids) == obs$count) observed - 1L else 0L,
      field = "count")) |> step_census()
  expect_equal(run_scenario(compile_scenario(surveyed, n_runs = 1L, seed = 5L))$census$n_alive,
               c(1, 1))
  expect_error(compile_scenario(model |> step_census(~ obs$count)), "only inside survey_quota")
  expect_error(compile_scenario(model |> step_survey(1, field = "count") |>
                 step_census(~ cnt)), "did you mean 'count'")
})
