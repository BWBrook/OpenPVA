test_that("age_sex_rate() accepts age shorthand, shared sexes and strata", {
  explicit <- data.frame(
    age_min = c(0, 1, 2, 0, 1, 2), age_max = c(0, 1, Inf, 0, 1, Inf),
    sex = rep(c("F", "M"), each = 3L), rate = rep(c(0.4, 0.7, 0.9), 2L)
  )
  shorthand <- data.frame(age = c("0", "1", "2+"), sex = "All", rate = c(0.4, 0.7, 0.9))
  pop <- pva_population(sex = c("F", "M", "F", "M"), age = c(0L, 1L, 5L, 2L))
  expect_identical(age_sex_rate(shorthand, "rate")(pop, NULL, NULL, NULL),
                   age_sex_rate(explicit, "rate")(pop, NULL, NULL, NULL))
  ranged <- data.frame(age = c("0-1", "2-4", "5+"), sex = c("F", "F", "F"), rate = c(0.1, 0.2, 0.3))
  expect_identical(age_sex_rate(ranged, "rate", missing_sex = "zero")(pop, NULL, NULL, NULL),
                   c(0.1, 0, 0.3, 0))
  numeric_age <- data.frame(age = 0:2, sex = "F", rate = c(0.1, 0.2, 0.3))
  expect_identical(age_sex_rate(numeric_age, "rate")(pva_population("F", 2L), NULL, NULL, NULL), 0.3)
  expect_invisible(validate_age_sex_table(shorthand, "rate"))
  expect_error(age_sex_rate(data.frame(age = "old", sex = "F", rate = 1), "rate"), "whole ages, ranges")
  expect_error(age_sex_rate(rbind(shorthand, data.frame(age = "1", sex = "F", rate = 0.5)), "rate"),
               "overlap for sex F")
  expect_error(age_sex_rate(data.frame(age = "0+", sex = "Both", rate = 1), "rate"), "'All'")

  by_patch <- data.frame(
    age = "0+", sex = "All", patch_id = c("north", "south"), rate = c(0.9, 0.5)
  )
  lookup <- age_sex_rate(by_patch, "rate", by = "patch_id")
  placed <- pva_population(sex = c("F", "M", "F"), age = 1L, patch_id = c("south", "north", "south"))
  expect_identical(lookup(placed, NULL, NULL, NULL), c(0.5, 0.9, 0.5))
  expect_error(lookup(pop, NULL, NULL, NULL), "stratified by population field patch_id")
  elsewhere <- pva_population(sex = "F", age = 1L, patch_id = "east")
  expect_error(lookup(elsewhere, NULL, NULL, NULL), "no entry for sex F with patch_id = east")
  expect_error(age_sex_rate(by_patch, "rate"), "overlap")
  expect_error(age_sex_rate(by_patch, "rate", by = "zone"), "by column")
})

test_that("cohort_population() expands both common count layouts without rep()", {
  long <- cohort_population(data.frame(age = c(0L, 2L, 1L), sex = c("F", "M", "F"), n = c(2L, 1L, 0L)))
  expect_identical(long$sex, c("F", "F", "M"))
  expect_identical(long$age, c(0L, 0L, 2L))
  wide <- cohort_population(data.frame(age = 0:1, females = c(2, 1), males = c(1, 2),
                                       patch_id = c("A", "B"), stringsAsFactors = FALSE),
                            mate_id = NA_integer_)
  expect_identical(wide$sex, rep(c("F", "M"), each = 3L))
  expect_identical(wide$age, c(0L, 0L, 1L, 0L, 1L, 1L))
  expect_identical(wide$patch_id, c("A", "A", "B", "A", "B", "B"))
  expect_identical(wide$mate_id, rep(NA_integer_, 6L))
  expect_identical(wide$id, 1:6)
  expect_error(cohort_population(data.frame(age = 1, sex = "F", n = 0)), "no individuals")
  expect_error(cohort_population(data.frame(age = 1, n = 2)), "\\(age, sex, n\\) or \\(age, females, males\\)")
})

test_that("pva_model() separates typed parameter evidence from the lifecycle", {
  table <- data.frame(
    parameter = c("s_adult", "releases", "label", "years"),
    value = c("0.9", "TRUE", "north", "3"),
    unit = c("probability", "flag", "text", "intervals"),
    source = c("Smith 2020", "plan", "map", "plan"), stringsAsFactors = FALSE
  )
  model <- pva_model(params = table, init = data.frame(age = 2L, females = 4L, males = 4L),
                     n_steps = 3L, fields = list(tag = 0L)) |>
    step_survival(~ s_adult) |>
    step_introduce(~ if (time < years) 1 else 0, fields = list(sex = "F", age = 1L),
                   enabled = ~ releases) |>
    step_census()
  expect_identical(model$params, list(s_adult = 0.9, releases = TRUE, label = "north", years = 3L))
  audit <- describe_parameters(model, overrides = list(s_adult = 0.8))
  expect_identical(names(audit), c("parameter", "base", "value", "overridden", "status", "used_by",
                                   "unit", "source"))
  expect_identical(audit$value[[1L]], 0.8)
  expect_identical(audit$base[[1L]], 0.9)
  expect_identical(audit$overridden, c(TRUE, FALSE, FALSE, FALSE))
  expect_identical(audit$status, c("active", "active", "unused", "active"))
  expect_identical(audit$source[[1L]], "Smith 2020")
  expect_identical(audit$used_by[[4L]], "introduction")
  # the model is a value: adding a step returns a new model and leaves this one alone
  longer <- step_age(model)
  expect_length(model$steps, 3L)
  expect_length(longer$steps, 4L)
  state <- compile_scenario(model, n_runs = 1L)$init_fun()
  expect_identical(state$population$tag, rep(0L, 8L))
  expect_output(print(model), "<pva_model 'model' \\| 3 steps over 3 intervals")
  expect_output(print(model), "enabled = ~releases")
  expect_error(pva_model(params = list(1), init = data.frame(age = 1, sex = "F", n = 1), n_steps = 1L),
               "parameter names")
  expect_error(pva_model(params = data.frame(x = 1), init = data.frame(age = 1, sex = "F", n = 1),
                         n_steps = 1L), "'parameter' \\(or 'name'\\) column and a 'value' column")
  expect_error(step_age(list()), "must be created by pva_model")
})

test_that("when schedules a step and enabled removes it at compile time", {
  base <- pva_model(params = list(years = c(0, 2), cull = TRUE),
                    init = data.frame(age = 3L, sex = c("F", "M"), n = 10L), n_steps = 4L)
  scheduled <- base |>
    step_remove(count = 2L, order = "id", name = "cull", when = ~ years, enabled = ~ cull) |>
    step_census()
  run <- run_scenario(compile_scenario(scheduled, n_runs = 2L, seed = 5L))
  removed <- run$events[run$events$event_type == "removal", ]
  expect_identical(removed$time, c(0L, 2L, 0L, 2L))
  expect_identical(run$census$n_alive[run$census$run == 1L], c(20, 18, 18, 16, 16))
  expect_true(all(summarise_accounting(run)$reconciled))
  by_rule <- base |>
    step_remove(count = 2L, order = "id", name = "cull", when = ~ time %% 2 == 0) |> step_census()
  expect_identical(run_scenario(compile_scenario(by_rule, n_runs = 2L, seed = 5L))$census, run$census)
  by_function <- base |>
    step_remove(count = 2L, order = "id", name = "cull",
                when = function(state, context, params) context$time %in% params$years) |>
    step_census()
  expect_identical(run_scenario(compile_scenario(by_function, n_runs = 2L, seed = 5L))$census,
                   run$census)
  off <- compile_scenario(scheduled, overrides = list(cull = FALSE), n_runs = 2L, seed = 5L)
  expect_identical(vapply(off$processes, `[[`, character(1), "name"), "census")
  expect_error(step_age(base, enabled = "yes"), "enabled must be TRUE, FALSE or a formula")
  expect_error(compile_scenario(base |> step_age(enabled = ~ years)), "must give one TRUE or FALSE")
  # a scheduled random removal draws exactly as its hand-written count rule does
  authored <- base |> step_remove(count = 3L, name = "cull", when = c(1, 3)) |> step_census()
  native <- scenario_spec(
    "native", n_runs = 3L, n_steps = 4L, seed = 6L,
    init_fun = function() pva_population(rep(c("F", "M"), each = 10L), 3L),
    processes = list(
      removal_process(count = function(state, context, params) {
        if (context$time %in% c(1, 3)) 3L else 0L
      }, name = "cull"),
      census_process()
    ), initial_census = census_process()
  )
  expect_identical(
    run_scenario(compile_scenario(authored, n_runs = 3L, seed = 6L), keep = "ledger")$ledgers,
    run_scenario(native, keep = "ledger")$ledgers
  )
})

test_that("staged survival, ceilings, pairing and rule-based dispersal compile to their constructors", {
  model <- pva_model(
    params = list(s = 0.8, share = 0.4, K = 14, K_pairs = 3, mature = 2),
    init = data.frame(age = 2:3, females = 5L, males = 5L, patch_id = c("A", "B"),
                      stringsAsFactors = FALSE),
    fields = list(mate_id = NA_integer_), n_steps = 5L, pedigree = TRUE
  ) |>
    step_survival(~ s, stage = "pre", post_share = ~ share) |>
    step_ceiling(~ K) |>
    step_survival(~ s, stage = "post", post_share = ~ share) |>
    step_pairing(~ age >= mature, capacity = ~ K_pairs, priority = "kinship") |>
    step_reproduction(~ !is.na(mate_id), litter_poisson(1.4), offspring_sex_bernoulli(0.5),
                      mate = mate_from_field(), inherit = "patch_id") |>
    step_dispersal(destination = ~ ifelse(patch_id == "A", "B", "A"), patches = c("A", "B"),
                   eligible = ~ age == 0) |>
    step_age() |>
    step_census(metrics = list(n_alive = ~ N, pairs = ~ sex == "F" & !is.na(mate_id),
                               in_A = ~ patch_id == "A"))
  scenario <- compile_scenario(model, n_runs = 4L, seed = 12L)
  native <- scenario_spec(
    "native", n_runs = 4L, n_steps = 5L, seed = 12L,
    init_fun = function() pva_state(
      pva_population(rep(c("F", "M"), each = 10L), c(rep(2:3, each = 5L), rep(2:3, each = 5L)),
                     patch_id = c(rep(c("A", "B"), each = 5L), rep(c("A", "B"), each = 5L)),
                     mate_id = NA_integer_), pedigree = TRUE
    ),
    processes = list(
      staged_survival_process(0.8, 0.4, "pre"),
      ceiling_process(14),
      staged_survival_process(0.8, 0.4, "post"),
      pairing_process(function(pop, state, context, params) pop$age >= 2, capacity = 3,
                      priority = "kinship", requires = "population.age"),
      reproduction_process(function(pop, ...) as.numeric(!is.na(pop$mate_id)), litter_poisson(1.4),
                           offspring_sex_bernoulli(0.5), mate = mate_from_field(),
                           newborn_fields = list(mate_id = NA_integer_), inherit = "patch_id"),
      dispersal_process(function(rows, pop, ...) ifelse(pop$patch_id[rows] == "A", "B", "A"),
                        c("A", "B"), eligible = function(pop, ...) pop$age == 0),
      age_process(),
      census_process(list(n_alive = function(pop, ...) length(pop$id),
                          pairs = function(pop, ...) pop$sex == "F" & !is.na(pop$mate_id),
                          in_A = function(pop, ...) pop$patch_id == "A"))
    ),
    initial_census = census_process(list(n_alive = function(pop, ...) length(pop$id),
                                         pairs = function(pop, ...) pop$sex == "F" & !is.na(pop$mate_id),
                                         in_A = function(pop, ...) pop$patch_id == "A"))
  )
  expect_same_run(run_scenario(native, keep = keep_all), run_scenario(scenario, keep = keep_all))
  expect_identical(vapply(scenario$processes, `[[`, character(1), "name"),
                   c("survival_pre", "ceiling", "survival_post", "pairing", "reproduction",
                     "dispersal", "age", "census"))
  expect_true(isTRUE(attr(scenario$processes[[4L]]$run, "resets_mate_field")))
  expect_error(step_survival(model, 0.5, stage = "pre"), "needs post_share")
  expect_error(step_dispersal(model), "either a transition matrix or a destination rule")
})

test_that("step_process() drops native, custom and parameterised processes into a pipeline", {
  harvest_oldest <- pva_process(
    name = "harvest_oldest",
    run = function(state, context, params) {
      if (!length(state$population$id)) return(pva_result(state))
      oldest <- which.max(state$population$age)
      state$population$alive[oldest] <- FALSE
      pva_result(state, pva_events("removal", length(oldest), "harvest"))
    },
    requires = "population.age", writes = "population.alive", role = "management"
  )
  quota <- function(params) {
    removal_process(count = params$quota, order = "id", name = "quota_cull")
  }
  model <- pva_model(params = list(s = 0.9, quota = 1, culling = TRUE),
                     init = data.frame(age = 1:4, sex = "F", n = 3L), n_steps = 3L) |>
    step_survival(~ s) |>
    step_process(harvest_oldest) |>
    step_process(quota, enabled = ~ culling) |>
    step_process(age_process()) |>
    step_census()
  scenario <- compile_scenario(model, n_runs = 3L, seed = 2L)
  expect_identical(vapply(scenario$processes, `[[`, character(1), "name"),
                   c("survival", "harvest_oldest", "quota_cull", "age", "census"))
  expect_identical(scenario$processes[[2L]], harvest_oldest)
  run <- run_scenario(scenario)
  expect_true(all(summarise_accounting(run)$reconciled))
  expect_identical(sum(run$events$value[run$events$process_name == "harvest_oldest"]), 9)
  audit <- describe_parameters(model)
  expect_identical(audit$used_by[audit$parameter == "quota"], "quota_cull")
  lifecycle <- describe_lifecycle(model)
  expect_identical(lifecycle$role[lifecycle$name == "harvest_oldest"], "management")
  without <- compile_scenario(model, overrides = list(culling = FALSE), n_runs = 1L)
  expect_identical(length(without$processes), 4L)
  expect_error(compile_scenario(model, overrides = list(quota = 2, culling = FALSE)),
               "override 'quota' has no effect")
  expect_error(step_process(model, function(a, b) NULL), "function of one argument")
  expect_error(compile_scenario(step_process(model, function(params) 1)),
               "must return a pva_process")

  # the engine's inbreeding-proxy guard still sees the native process
  proxy <- pva_model(init = data.frame(age = 2L, sex = c("F", "M"), n = 2L), n_steps = 2L,
                     globals = list(inbreeding_proxy = 0)) |>
    step_process(inbreeding_proxy_process(function(pop, state, context, params) 10,
                                          generation_time = 2)) |>
    step_introduce(1L, fields = list(sex = "F", age = 1L)) |>
    step_census()
  expect_error(run_scenario(compile_scenario(proxy, n_runs = 1L, seed = 1L)),
               "explicit migration function")
})

test_that("R callbacks inside steps receive the bound parameters and are traced", {
  model <- pva_model(params = list(juvenile = 0.5, adult = 0.9, spare = 1),
                     init = data.frame(age = 0:1, sex = "F", n = 6L), n_steps = 3L) |>
    step_survival(function(pop, state, context, params) {
      ifelse(pop$age == 0L, params$juvenile, params[["adult"]])
    }, requires = "population.age") |>
    step_age() |> step_census()
  scenario <- compile_scenario(model, overrides = list(adult = 0.7), n_runs = 2L, seed = 3L)
  expect_identical(scenario$processes[[1L]]$params$user, list(juvenile = 0.5, adult = 0.7))
  expect_true("population.age" %in% scenario$processes[[1L]]$requires)
  native <- scenario_spec(
    "native", n_runs = 2L, n_steps = 3L, seed = 3L,
    init_fun = function() pva_population(rep("F", 12L), rep(0:1, each = 6L)),
    processes = list(survival_process(function(pop, ...) ifelse(pop$age == 0L, 0.5, 0.7)),
                     age_process(), census_process()),
    initial_census = census_process()
  )
  expect_identical(run_scenario(scenario)$census, run_scenario(native)$census)
  audit <- describe_parameters(model)
  expect_identical(audit$used_by, c("survival", "survival", ""))
  expect_error(compile_scenario(model, overrides = list(spare = 2)), "no step of model")
  opaque <- pva_model(params = list(a = 1, spare = 1),
                      init = data.frame(age = 1L, sex = "F", n = 2L), n_steps = 1L) |>
    step_survival(function(pop, state, context, params) do.call(min, params),
                  uses = c("a", "spare")) |> step_census()
  lethal <- compile_scenario(opaque, overrides = list(spare = 0), n_runs = 1L, seed = 3L)
  expect_equal(run_scenario(lethal)$census$n_alive, c(2, 0))
  expect_identical(describe_parameters(opaque)$used_by, c("survival", "survival"))
})

test_that("describe_model() audits inputs, equations, bindings and a life-table check", {
  rates <- data.frame(age = c("0", "1", "2+"), sex = "All",
                      p_surv = c(0.5, 0.8, 0.9), p_breed = c(0, 0.6, 1), litter = c(0, 1.2, 2.2))
  model <- pva_model(
    params = list(female_share = 0.5, K = 80), rates = rates,
    init = data.frame(age = 0:2, females = c(4L, 3L, 6L), males = c(4L, 3L, 5L)),
    n_steps = 10L, name = "audited"
  ) |>
    step_survival(~ rate("p_surv") * ceiling_density_multiplier(N, K)) |>
    step_age() |>
    step_reproduction(~ rate("p_breed"), litter_poisson(~ rate("litter")),
                      offspring_sex_bernoulli(~ female_share)) |>
    step_census()
  audit <- describe_model(model, overrides = list(K = 60), life_table = list(
    survival = ~ rate("p_surv"), fecundity = ~ rate("p_breed") * rate("litter") * female_share
  ))
  expect_s3_class(audit, "pva_model_audit")
  expect_identical(audit$n_initial, 25L)
  expect_identical(audit$initial$n[audit$initial$sex == "M"], c(4L, 3L, 5L))
  expect_identical(audit$steps$equations[[1L]],
                   "probability = ~rate(\"p_surv\") * ceiling_density_multiplier(N, K)")
  expect_identical(audit$steps$parameters[[1L]], "K = 60")
  expect_identical(audit$parameters$value[[which(audit$parameters$parameter == "K")]], 60)
  expected <- life_table_metrics(c(0.5, 0.8, 0.9), c(0, 0.6 * 1.2 * 0.5, 1 * 2.2 * 0.5))
  expect_identical(audit$life_table$lambda, expected$lambda)
  expect_identical(audit$life_table$survival, c(0.5, 0.8, 0.9))
  expect_output(print(audit), "Female life table from the authored rates: lambda")
  expect_output(print(audit), "with K = 60")
  expect_error(describe_model(model, life_table = list(survival = ~ rate("p_surv"))),
               "survival and fecundity")

  lifecycle <- describe_lifecycle(model)
  expect_s3_class(lifecycle, "pva_lifecycle")
  expect_identical(lifecycle$role, c("census", "demography", "demography", "demography", "census"))
  expect_identical(attr(lifecycle, "authoring")$parameters[[1L]], "K = 80")
  expect_identical(attr(lifecycle, "metadata")$state$n_living, 25L)
  text <- format_lifecycle(model)
  expect_match(text, "Authored steps:", fixed = TRUE)
  expect_match(text, "litter_poisson(mean = ~rate(\"litter\"))", fixed = TRUE)
  expect_match(format_lifecycle(model, "mermaid"), "flowchart LR", fixed = TRUE)
  expect_null(attr(lifecycle[, c("name", "role")], "authoring"))
  # a compiled scenario and its run carry the same audit
  scenario <- compile_scenario(model, n_runs = 2L, seed = 1L)
  expect_identical(attr(describe_lifecycle(scenario), "authoring"), attr(lifecycle, "authoring"))
  expect_identical(attr(describe_lifecycle(run_scenario(scenario)), "authoring"),
                   attr(lifecycle, "authoring"))
})

test_that("declared roles take precedence and native output is unchanged without them", {
  silent <- function(state, context, params) pva_result(state)
  expect_identical(describe_lifecycle(list(pva_process("harvest_tally", silent)))$role, "custom")
  expect_identical(
    describe_lifecycle(list(pva_process("harvest_tally", silent, role = "management")))$role,
    "management"
  )
  # Built-in constructors declare the role 2.3.0 displayed for them, so a
  # renamed process keeps its place in existing lifecycle output.
  expect_identical(survival_process(0.9)$role, "demography")
  expect_identical(
    describe_lifecycle(list(survival_process(0.9, name = "autumn_harvest")))$role, "management"
  )
  expect_error(pva_process("x", silent, role = "ecology"), "role must be NULL or one of")
  expect_false("role" %in% names(pva_process("x", silent)))
  native <- list(survival_process(0.9), age_process(), census_process())
  expect_false(grepl("Authored steps", format_lifecycle(native), fixed = TRUE))
  expect_null(attr(describe_lifecycle(native), "authoring"))
})

test_that("native constructors accept plain lists for created fields and census conditions", {
  state <- pva_state(pva_population(c("F", "M"), 3L, mate_id = NA_integer_))
  release <- introduction_process(3L, fields = list(sex = c("F", "M"), age = 2L, mate_id = NA_integer_))
  expect_identical(release$creates, c("sex", "age", "mate_id"))
  after <- execute_processes(state, list(release))$state$population
  expect_identical(after$sex, c("F", "M", "F", "M", "F"))
  expect_identical(after$age, c(3L, 3L, 2L, 2L, 2L))
  expect_error(introduction_process(1L, fields = list(sex = "F")), "must include sex and age")
  breeding <- reproduction_process(1, litter_poisson(3), offspring_sex_bernoulli(1),
                                   newborn_fields = list(mate_id = NA_integer_))
  expect_identical(breeding$creates, c("sex", "age", "mother_id", "father_id", "mate_id"))
  set.seed(1)
  born <- execute_processes(state, list(breeding))$state$population
  expect_true(all(is.na(born$mate_id)))
  expect_error(reproduction_process(1, litter_poisson(3), offspring_sex_bernoulli(1),
                                    newborn_fields = list(mate_id = c(1L, 2L))), "one value per field")
  census <- census_process(list(females = function(pop, ...) pop$sex == "F",
                                oldest = function(pop, ...) max(pop$age)))
  expect_identical(execute_processes(state, list(census))$census[c("females", "oldest")],
                   data.frame(females = 1, oldest = 3))
  expect_error(census_process(list(function(pop, ...) 1)), "uniquely named functions")
  bad <- census_process(list(ages = function(pop, ...) pop$age))
  expect_error(execute_processes(state, list(bad)), "census metric ages must be one number")
})

test_that("deferred helpers bind constructor-time parameters at compile time", {
  deferred <- env_ar1(sd = ~ env_sd, phi = 0.2)
  expect_s3_class(deferred, "pva_deferred")
  expect_output(print(deferred), "env_ar1\\(sd = ~env_sd, phi = 0.2")
  expect_true(is.function(env_ar1(sd = 0.3, phi = 0.2)))
  model <- pva_model(params = list(env_sd = 0.3, size = 3L, mean = 1.5),
                     init = data.frame(age = 2L, sex = c("F", "M"), n = 6L), n_steps = 3L) |>
    step_environment(weather = env_ar1(sd = ~ env_sd, phi = 0.2)) |>
    step_survival(~ shift_logit(0.8, weather)) |>
    step_reproduction(0.5, litter_binomial(~ size, ~ mean), offspring_sex_bernoulli(0.5)) |>
    step_census()
  authored <- run_scenario(compile_scenario(model, list(env_sd = 0.6), n_runs = 3L, seed = 4L))
  native <- scenario_spec(
    "native", n_runs = 3L, n_steps = 3L, seed = 4L,
    init_fun = function() pva_population(rep(c("F", "M"), each = 6L), 2L),
    processes = list(
      environment_process(list(weather = env_ar1(sd = 0.6, phi = 0.2))),
      survival_process(function(pop, state, ...) shift_logit(0.8, state$globals$weather)),
      reproduction_process(0.5, litter_binomial(3L, 1.5), offspring_sex_bernoulli(0.5)),
      census_process()
    ), initial_census = census_process()
  )
  expect_identical(authored$census, run_scenario(native)$census)
  expect_error(
    compile_scenario(model, list(env_sd = -1)),
    "step 1 'environment' \\(weather\\): env_ar1\\(sd = ~env_sd, phi = 0.2.*sd must be finite"
  )
  expect_error(
    compile_scenario(pva_model(init = data.frame(age = 1L, sex = "F", n = 1L), n_steps = 1L) |>
                       step_environment(weather = env_ar1(sd = ~ N))),
    "must depend on parameters only"
  )
})

test_that("a model does not depend on how its pipeline was spelled", {
  core <- pva_model(params = list(s = 0.8), init = data.frame(age = 1L, sex = "F", n = 5L),
                    n_steps = 2L) |>
    step_survival(~ s)
  piped <- core |> step_census()
  whole <- pva_model(params = list(s = 0.8), init = data.frame(age = 1L, sex = "F", n = 5L),
                     n_steps = 2L) |>
    step_survival(~ s) |>
    step_census()
  expect_identical(piped, whole)
})

test_that("built-in constructors validate a process before resolving its role", {
  expect_error(survival_process(0.9, name = c("a", "b")),
               "process name must be one non-empty character value")
})

test_that("step_dispersal supports runtime-varying transition matrices via destination callback", {
  Z <- c("A", "B")
  # Distinct matrices: P0 sends every patch to B; P1 sends every patch to A
  P0 <- matrix(c(0, 1, 0, 1), 2L, byrow = TRUE, dimnames = list(Z, Z))
  P1 <- matrix(c(1, 0, 1, 0), 2L, byrow = TRUE, dimnames = list(Z, Z))
  expect_false(identical(P0, P1))

  # Static transition formula still rejects runtime globals at compile time
  bad <- pva_model(
    init = pva_population(sex = "F", age = 1L, patch_id = "A"),
    fields = list(patch_id = "A"),
    globals = list(P = P0),
    n_steps = 1L
  ) |>
    step_dispersal(transition = ~ P, field = "patch_id")
  expect_error(compile_scenario(bad, n_runs = 1L, seed = 1L), "must depend on parameters only")

  # Runtime destination callback reads state$globals$P and reconciles accounting
  sample_from_matrix <- function(rows, pop, state, context, params) {
    P <- state$globals$P
    patches <- rownames(P)
    origin <- match(as.character(pop$patch_id[rows]), patches)
    out <- character(length(rows))
    for (p in unique(origin)) {
      here <- which(origin == p)
      out[here] <- sample(patches, length(here), replace = TRUE, prob = P[p, ])
    }
    out
  }

  m <- pva_model(
    init = pva_population(sex = "F", age = 1L, patch_id = "A"),
    fields = list(patch_id = "A"),
    globals = list(P = P0),
    n_steps = 2L,
    name = "dynamic-movement"
  ) |>
    step_environment(
      P = function(state, context, params) if (context$time == 0L) P0 else P1,
      uses = character()
    ) |>
    step_dispersal(
      destination = sample_from_matrix,
      patches = Z,
      field = "patch_id",
      requires = "globals.P",
      uses = character()
    ) |>
    step_census(list(n_A = ~ sum(patch_id == "A"), n_B = ~ sum(patch_id == "B")))

  fit <- run_scenario(compile_scenario(m, n_runs = 2L, seed = 42L), validation = "strict")
  expect_true(all(summarise_accounting(fit)$reconciled))
  r1 <- fit$census[fit$census$run == 1L, ]
  expect_identical(as.integer(r1$n_A), c(1L, 0L, 1L))
  expect_identical(as.integer(r1$n_B), c(0L, 1L, 0L))
  trans <- fit$events[fit$events$run == 1L & fit$events$event_type == "patch_transition", ]
  expect_identical(trans$origin_patch_id, c("A", "B"))
  expect_identical(trans$destination_patch_id, c("B", "A"))
  expect_identical(as.integer(trans$value), c(1L, 1L))
})
