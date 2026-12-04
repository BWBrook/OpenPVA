# O3: every compile-time failure names the step and the offending symbol or
# value, and leaves the caller's random-number state exactly as it was.

diag_rates <- data.frame(age = c("0", "1", "2+"), sex = "All",
                         p_surv = c(0.5, 0.8, 0.9), fecund = c(0, 1, 1.5))

diag_model <- function(rates = diag_rates, params = list(K = 50, b = 0.5), ...) {
  pva_model(params = params, rates = rates,
            init = data.frame(age = 1:2, sex = c("F", "M"), n = 5L), n_steps = 5L, ...)
}

expect_compile_error <- function(object, pattern) {
  kind <- RNGkind()
  on.exit(do.call(RNGkind, as.list(kind)))
  set.seed(4321, normal.kind = "Box-Muller")
  next_normal <- stats::rnorm(2L)[[2L]]
  set.seed(4321, normal.kind = "Box-Muller")
  stats::rnorm(1L)
  before <- .GlobalEnv$.Random.seed
  expect_error(object, pattern)
  expect_identical(.GlobalEnv$.Random.seed, before)
  expect_identical(stats::rnorm(1L), next_normal)
}

test_that("a valid model compiles and validates without touching the RNG", {
  model <- diag_model() |>
    step_survival(~ rate("p_surv")) |> step_age() |>
    step_reproduction(~ b * (age >= 1), litter_poisson(~ rate("fecund")),
                      offspring_sex_bernoulli(0.5)) |>
    step_census()
  set.seed(9)
  before <- .GlobalEnv$.Random.seed
  scenario <- compile_scenario(model, n_runs = 2L, seed = 1L)
  expect_identical(.GlobalEnv$.Random.seed, before)
  expect_s3_class(scenario, "pva_scenario")
  expect_identical(scenario$processes[[1L]]$requires,
                   c("population.alive", "population.age", "population.sex"))
  expect_true(all(summarise_accounting(run_scenario(scenario))$reconciled))
})

test_that("misspelled or unbound formula symbols are rejected with a suggestion", {
  expect_compile_error(
    compile_scenario(diag_model() |> step_survival(~ rate("p_surv") * (N < KK)) |> step_census()),
    "step 1 'survival' \\(probability\\): unknown symbol 'KK'.*did you mean 'K'"
  )
  expect_compile_error(
    compile_scenario(diag_model() |> step_survival(~ rate("p_srv")) |> step_census()),
    "step 1 'survival'.*no vital-rate table has a column 'p_srv'.*did you mean 'p_surv'"
  )
  expect_compile_error(
    compile_scenario(diag_model() |> step_survival(~ logistic(K)) |> step_census()),
    "function 'logistic' is not available in formulas"
  )
  expect_compile_error(
    compile_scenario(diag_model() |> step_survival(0.9) |>
                       step_census(metrics = list(n = ~ observed))),
    "'observed' is the survey count"
  )
})

test_that("name collisions across parameters, fields, globals and reserved names are rejected", {
  expect_compile_error(
    compile_scenario(diag_model(params = list(age = 2)) |> step_survival(0.5) |> step_census()),
    "'age' is used as both a parameter and a population field"
  )
  expect_compile_error(
    compile_scenario(diag_model(params = list(env = 2)) |>
                       step_environment(env = env_ar1(0.2)) |> step_survival(0.5)),
    "'env' is used as both a parameter and a global"
  )
  expect_compile_error(
    compile_scenario(diag_model(params = list(N = 2)) |> step_survival(0.5)),
    "'N' is used as both a parameter and a reserved name"
  )
  expect_compile_error(
    compile_scenario(diag_model(fields = list(obs = 0L)) |> step_survey(0.5, field = "obs")),
    "'obs' is used as both a population field and a global"
  )
})

test_that("unknown, stale and dead overrides are hard errors; unused base parameters are not", {
  model <- diag_model(params = list(K = 50, b = 0.5, releases = FALSE, n_release = 2)) |>
    step_survival(~ rate("p_surv")) |>
    step_introduce(~ n_release, fields = list(sex = "F", age = 1L), name = "release",
                   enabled = ~ releases) |>
    step_census()
  expect_compile_error(compile_scenario(model, overrides = list(n_relase = 3)),
                       "override 'n_relase' is not a parameter.*did you mean 'n_release'")
  expect_compile_error(
    compile_scenario(model, overrides = list(n_release = 3)),
    "override 'n_release' has no effect: it is used only by the disabled step 2 'release'"
  )
  expect_compile_error(compile_scenario(model, overrides = list(K = 3)),
                       "override 'K' has no effect: no step of model")
  expect_compile_error(compile_scenario(model, overrides = list(releases = "yes")),
                       "override 'releases' must be a non-missing flag")
  # the same override is live once the step is enabled
  on <- compile_scenario(model, overrides = list(n_release = 3, releases = TRUE), n_runs = 1L)
  expect_identical(vapply(on$processes, `[[`, character(1), "name"),
                   c("survival", "release", "census"))
  audit <- describe_parameters(model)
  expect_identical(audit$status[audit$parameter %in% c("K", "b")], c("unused", "unused"))
  expect_match(audit$status[audit$parameter == "n_release"], "inactive")
  expect_identical(describe_model(model)$unused, c("K", "b"))
})

test_that("disabling a step whose global is needed downstream is rejected", {
  model <- diag_model(params = list(weather = FALSE)) |>
    step_environment(env = env_ar1(0.2), enabled = ~ weather) |>
    step_survival(~ shift_logit(rate("p_surv"), env)) |> step_census()
  expect_compile_error(
    compile_scenario(model),
    "step 2 'survival' needs global 'env', which is written only by the disabled step 1 'environment'"
  )
  expect_s3_class(compile_scenario(model, overrides = list(weather = TRUE)), "pva_scenario")
})

test_that("malformed vital-rate tables are rejected before any run", {
  survive <- function(rates, formula = ~ rate("p_surv")) {
    compile_scenario(diag_model(rates) |> step_survival(formula) |> step_census())
  }
  expect_compile_error(survive(data.frame(age = c("0", "2+"), sex = "All", p_surv = c(0.5, 0.9))),
                       "step 1 'survival': rate\\(\"p_surv\"\\) has an age gap: sex F has no class for age 1")
  expect_compile_error(survive(data.frame(age = c("0-1", "1+"), sex = "All", p_surv = c(0.5, 0.9))),
                       "step 1 'survival'.*age classes overlap for sex F")
  females <- data.frame(age = c("0", "1+"), sex = "F", p_surv = c(0.5, 0.9))
  expect_compile_error(survive(females), "has no rows for sex M.*missing_sex = \"zero\"")
  expect_s3_class(survive(females, ~ rate("p_surv", missing_sex = "zero")), "pva_scenario")
  expect_compile_error(survive(data.frame(age = c("0", "1+"), sex = "All", p_surv = c(0.5, 1.2))),
                       "rate\\(\"p_surv\"\\) is used as a probability, but the table holds 1.2")
  expect_compile_error(survive(data.frame(age = c("young", "1+"), sex = "All", p_surv = c(0.5, 0.9))),
                       "age must be whole ages, ranges")
  expect_compile_error(
    compile_scenario(diag_model(params = list(s = 1.3)) |> step_survival(~ s) |> step_census()),
    "step 1 'survival' \\(probability\\): a probability must lie in \\[0, 1\\], but the value is 1.3"
  )
  no_newborn <- data.frame(age = "1+", sex = "All", p_surv = 0.9)
  expect_compile_error(
    compile_scenario(diag_model(no_newborn) |> step_survival(~ rate("p_surv")) |>
                       step_reproduction(0.5, litter_poisson(1), offspring_sex_bernoulli(0.5)) |>
                       step_census()),
    "has no class for sex F at age 0"
  )
})

test_that("invalid cohort counts and incomplete field types are rejected at construction", {
  expect_compile_error(pva_model(init = data.frame(age = 1, sex = "F", n = -2), n_steps = 2L),
                       "cohort counts must be non-negative whole numbers")
  expect_compile_error(pva_model(init = data.frame(age = 1, sex = "F", n = NA), n_steps = 2L),
                       "cohort counts must be non-negative whole numbers")
  expect_compile_error(pva_model(init = data.frame(age = 1.5, females = 2, males = 1), n_steps = 2L),
                       "cohort ages must be non-negative whole numbers")
  expect_compile_error(pva_model(init = data.frame(age = 1, sex = "X", n = 2), n_steps = 2L),
                       "cohort sex must be 'F' or 'M'")
  expect_compile_error(
    pva_model(init = data.frame(age = 1, sex = "F", n = 2), fields = list(mate_id = NA), n_steps = 2L),
    "field 'mate_id' needs one typed default value"
  )
  expect_compile_error(
    pva_model(init = data.frame(age = 1, sex = "F", tag = 1.5), fields = list(tag = 0L), n_steps = 2L),
    "field 'tag' has default type integer but the initial population stores double"
  )
  # a custom field that newborns would lack is caught by name at compile time
  patchy <- pva_model(init = data.frame(age = 2L, sex = c("F", "M"), n = 4L, patch_id = "A"),
                      n_steps = 2L) |>
    step_reproduction(0.5, litter_poisson(1), offspring_sex_bernoulli(0.5)) |> step_census()
  expect_compile_error(compile_scenario(patchy),
                       "process 'reproduction' creates individuals without initialising: patch_id")
})

test_that("imperative or impure code inside a formula is rejected", {
  impure <- list(
    list(~ { x <- 1; x }, "code block"),
    list(~ (K <- 2), "contains assignment \\('<-'\\)"),
    list(~ (K <<- 2), "contains assignment \\('<<-'\\)"),
    list(~ (b = 2), "contains assignment \\('='\\)"),
    list(~ (function(x) x)(1), "a function definition"),
    list(~ set.seed(1), "seeding the random-number generator \\('set.seed'\\)"),
    list(~ runif(1), "a random draw \\('runif'\\)"),
    list(~ base::set.seed(1), "set.seed"),
    list(~ Sys.time(), "reading the clock")
  )
  for (case in impure) {
    expect_compile_error(
      compile_scenario(diag_model() |> step_survival(case[[1L]]) |> step_census()),
      paste0("step 1 'survival' \\(probability\\).*", case[[2L]])
    )
  }
  expect_error(diag_model() |> step_survival(p ~ K), "one-sided")
})

test_that("a survey_quota placed before its survey is rejected", {
  model <- diag_model(params = list(trigger = 5)) |>
    step_survival(0.9) |>
    step_introduce(survey_quota(~ if (observed < trigger) 2 else 0, field = "obs", on_skip = 0L),
                   fields = list(sex = "F", age = 1L)) |>
    step_survey(0.7, field = "obs") |>
    step_census()
  expect_compile_error(
    compile_scenario(model),
    "step 2 'introduction' reads the survey record 'obs' before step 3 'survey' writes it"
  )
})

test_that("ensemble designs are validated row by row before any seed is drawn", {
  model <- diag_model(params = list(K = 50, releases = FALSE, n_release = 2)) |>
    step_survival(~ rate("p_surv") * ceiling_density_multiplier(N, K)) |>
    step_introduce(~ n_release, fields = list(sex = "F", age = 1L), name = "release",
                   enabled = ~ releases) |>
    step_census()
  expect_compile_error(run_pva_ensemble(data.frame(Kx = 1:2), model, n_runs = 2L),
                       "design column 'Kx' is not a parameter of any supplied model.*did you mean 'K'")
  expect_compile_error(
    run_pva_ensemble(data.frame(releases = c(TRUE, FALSE), n_release = c(2, 3)), model, n_runs = 2L),
    "design row 2: override 'n_release' has no effect"
  )
  expect_compile_error(
    run_pva_ensemble(data.frame(K = c(40, 60)), list(a = model, b = model), n_runs = 2L),
    "needs a design column 'model'"
  )
  expect_compile_error(
    run_pva_ensemble(data.frame(model = c("a", "c")), list(a = model, b = model), n_runs = 2L),
    "design row 2: the design column 'model' must name one of: a, b"
  )
  # NA cells mean "no override", so a release size can sit beside disabled rows
  design <- data.frame(label = c("none", "release"), releases = c(FALSE, TRUE),
                       n_release = c(NA, 3), stringsAsFactors = FALSE)
  ensemble <- run_pva_ensemble(design, model, n_runs = 3L, seed = 8L, seed_by = TRUE)
  expect_identical(ensemble$label, c("none", "release"))
  expect_length(unique(ensemble$member_seed), 1L)
})

test_that("the ensemble cache hits on an unchanged model and misses after an edit", {
  receipt <- tempfile()
  summarise <- function(run, row) {
    cat("ran\n", file = receipt, append = TRUE)
    summarise_pva(run)[c("final_mean", "ema")]
  }
  build <- function(rates = diag_rates, K = 50) {
    diag_model(rates, params = list(K = K, s = 1)) |>
      step_survival(~ s * rate("p_surv") * ceiling_density_multiplier(N, K)) |> step_age() |>
      step_census()
  }
  cache <- tempfile("model-cache")
  design <- data.frame(s = c(1, 0.9))
  run <- function(model) {
    run_pva_ensemble(design, model, n_runs = 4L, summarise = summarise, seed = 3L,
                     seed_by = TRUE, cache_dir = cache)
  }
  receipts <- function() length(readLines(receipt))
  first <- run(build())
  expect_identical(receipts(), 2L)
  expect_identical(run(build()), first)
  expect_identical(receipts(), 2L)                # cache hit: nothing re-ran
  run(build(K = 12))                              # edited parameter
  expect_identical(receipts(), 4L)
  edited <- diag_rates
  edited$p_surv[[2L]] <- 0.6                      # edited rate-table cell
  changed <- run(build(edited))
  expect_identical(receipts(), 6L)
  expect_false(identical(changed$final_mean, first$final_mean))
  run(build() |> step_ceiling(40L))               # edited model structure
  expect_identical(receipts(), 8L)
  expect_identical(run(build()), first)           # original inputs: recomputed, same answer
})
