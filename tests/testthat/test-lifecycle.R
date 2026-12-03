test_that("describe_lifecycle inspects scenarios, runs and process lists cleanly", {
  scenario <- scenario_spec(
    name = "adaptive-island",
    n_runs = 10L,
    n_steps = 5L,
    seed = 7L,
    init_fun = function() {
      pva_state(
        pva_population(sex = rep(c("F", "M"), 4L), age = 2L, mate_id = NA_integer_),
        pedigree = TRUE,
        n_loci = 4L,
        mate_field = "mate_id"
      )
    },
    processes = list(
      environment_process(list(env = env_ar1(sd = 0.2, phi = 0.3))),
      survival_process(
        function(pop, state, context, params) {
          shift_logit(ifelse(pop$age == 0L, 0.5, 0.85), state$globals$env)
        },
        requires = c("population.age", "globals.env")
      ),
      age_process(),
      mating_process(field = "mate_id"),
      reproduction_process(
        breeding_probability = function(pop, state, context, params) as.numeric(pop$age >= 2L),
        litter_size = litter_poisson(1.1),
        offspring_sex = offspring_sex_bernoulli(0.5),
        mate = mate_from_field("mate_id"),
        newborn_fields = function(mothers, fathers, offspring_mother, pop, state, context, params) {
          list(mate_id = NA_integer_)
        },
        newborn_field_names = "mate_id",
        requires = c("population.age", "population.mate_id")
      ),
      survey_process(0.7, field = "obs"),
      introduction_process(
        count = survey_quota(
          function(obs, state, context, params) as.integer(obs$count < 6L),
          field = "obs",
          on_skip = 0L
        ),
        fields = function(n, state, context, params) {
          list(sex = rep("F", n), age = rep(2L, n), mate_id = rep(NA_integer_, n))
        },
        creates = c("sex", "age", "mate_id"),
        name = "adaptive_release"
      ),
      census_process()
    ),
    initial_census = census_process()
  )

  # Does not touch RNG or run init_fun unless state is passed
  set.seed(123)
  seed_before <- .GlobalEnv$.Random.seed
  lc <- describe_lifecycle(scenario)
  expect_identical(.GlobalEnv$.Random.seed, seed_before)
  expect_s3_class(lc, "pva_lifecycle")
  expect_s3_class(lc, "data.frame")
  expect_identical(nrow(lc), 9L)
  expect_identical(lc$step, 0:8)
  expect_identical(lc$phase, c("initial", rep("interval", 8L)))
  expect_identical(
    lc$role,
    c("census", "environment", "demography", "demography", "demography",
      "demography", "survey", "management", "census")
  )

  edges <- attr(lc, "edges")
  expect_true(any(edges$from_name == "environment" & edges$to_name == "survival" &
                    edges$field == "globals.env" & edges$kind == "same_interval"))
  expect_true(any(edges$from_name == "age" & edges$to_name == "survival" &
                    edges$field == "population.age" & edges$kind == "carryover"))
  expect_true(any(edges$from_name == "mating" & edges$to_name == "reproduction" &
                    edges$field == "population.mate_id" & edges$kind == "same_interval"))
  expect_true(any(edges$from_name == "survey" & edges$to_name == "adaptive_release" &
                    edges$field == "globals.obs" & edges$kind == "same_interval"))

  # State annotation + printing + text/mermaid/dot export
  lc_state <- describe_lifecycle(scenario, state = scenario$init_fun())
  expect_true(attr(lc_state, "metadata")$state$pedigree)
  expect_identical(attr(lc_state, "metadata")$state$n_loci, 4L)
  expect_identical(attr(lc_state, "metadata")$state$mate_field, "mate_id")

  txt <- format_lifecycle(lc_state, "text")
  expect_match(txt, "adaptive-island")
  expect_match(txt, "pedigree: on")
  expect_match(txt, "mate_field: mate_id")

  mmd <- format_lifecycle(scenario, "mermaid")
  expect_match(mmd, "^flowchart LR")
  expect_match(mmd, 'S1 ==> S2')
  expect_match(mmd, 'S1 -. "env" .-> S2')
  expect_match(mmd, "classDef survey")

  dot <- format_lifecycle(scenario, "dot")
  expect_match(dot, "^digraph OpenPVA_Lifecycle")
  expect_match(dot, 'S6 -> S7 .*label="obs"')

  # Works directly on a process list and on a pva_run
  lc_list <- describe_lifecycle(scenario$processes)
  expect_identical(nrow(lc_list), 8L)
  run <- run_scenario(scenario)
  lc_run <- describe_lifecycle(run)
  expect_identical(lc_run$name, lc$name)

  expect_error(describe_lifecycle(42), "pva_scenario")
})

test_that("plot.pva_scenario and plot.pva_lifecycle render single- and two-row diagrams without touching RNG", {
  short_sc <- scenario_spec(
    name = "short",
    n_runs = 5L,
    n_steps = 5L,
    seed = 1L,
    init_fun = function() pva_population(sex = c("F", "M"), age = 2L),
    processes = list(survival_process(0.8), age_process(), census_process())
  )
  long_sc <- scenario_spec(
    name = "long",
    n_runs = 5L,
    n_steps = 5L,
    seed = 1L,
    init_fun = function() pva_population(sex = c("F", "M"), age = 2L),
    processes = list(
      environment_process(list(env = env_ar1(sd = 0.2, phi = 0.3))),
      catastrophe_process(0.05, 0.2, name = "storm"),
      survival_process(function(pop, state, context, params) shift_logit(0.85, state$globals$env),
                       requires = "globals.env"),
      age_process(),
      survey_process(0.8, field = "obs"),
      removal_process(count = survey_quota(function(obs, state, context, params) 0L, field = "obs", on_skip = 0L)),
      census_process()
    ),
    initial_census = census_process()
  )

  tf <- tempfile(fileext = ".pdf")
  on.exit(unlink(tf), add = TRUE)
  grDevices::pdf(tf, width = 9, height = 5)
  on.exit(grDevices::dev.off(), add = TRUE)

  set.seed(99)
  seed_before <- .GlobalEnv$.Random.seed
  res1 <- plot(short_sc)
  res2 <- plot(long_sc, state = pva_state(long_sc$init_fun(), pedigree = TRUE))
  res3 <- plot(describe_lifecycle(long_sc), show_flows = FALSE)
  expect_identical(.GlobalEnv$.Random.seed, seed_before)
  expect_s3_class(res1, "pva_lifecycle")
  expect_s3_class(res2, "pva_lifecycle")
  expect_s3_class(res3, "pva_lifecycle")
})

test_that("Layer 4 UX fixes: shift_logit handles empty ifelse(), ensemble subset keeps provenance, plot.pva_ensemble respects col", {
  # 1. Empty logical(0) from ifelse() on extinct replicate
  expect_identical(shift_logit(ifelse(integer(0) == 0L, 0.5, 0.8), 0.3), numeric(0))
  expect_error(shift_logit(TRUE, 0.3), "probability")
  expect_error(shift_logit(numeric(0), NA_real_), "deviation")

  # End-to-end extinct replicate with ifelse() inside shift_logit()
  extinct_sc <- scenario_spec(
    name = "extinct-ifelse",
    n_runs = 4L,
    n_steps = 4L,
    seed = 1L,
    init_fun = function() pva_population(sex = "F", age = 1L),
    processes = list(
      environment_process(list(env = env_ar1(sd = 0.2, phi = 0))),
      survival_process(
        function(pop, state, context, params) {
          shift_logit(ifelse(pop$age == 0L, 0.0, 0.0), state$globals$env)
        },
        requires = c("population.age", "globals.env")
      ),
      census_process()
    )
  )
  ext_run <- run_scenario(extinct_sc)
  expect_identical(summarise_pva(ext_run, threshold = 1)$p_ever_below, 1)

  # 2. Subsetting pva_ensemble preserves provenance
  design <- data.frame(s = c(0.7, 0.9), label = c("low", "high"), stringsAsFactors = FALSE)
  ens <- run_pva_ensemble(
    design = design,
    build = function(row) list(
      n_steps = 5L,
      init_fun = function() pva_population(sex = rep(c("F", "M"), 5L), age = 2L),
      processes = list(survival_process(row$s), census_process())
    ),
    n_runs = 10L,
    seed = 42L,
    summarise = function(run, row) summarise_pva(run, threshold = 3)
  )
  sub_ens <- ens[, c("label", "p_ever_below")]
  expect_s3_class(sub_ens, "pva_ensemble")
  expect_identical(attr(sub_ens, "provenance")$n_runs, 10L)
  expect_identical(attr(sub_ens, "provenance")$root_seed, 42L)
  out_txt <- paste(utils::capture.output(print(sub_ens)), collapse = "\n")
  expect_match(out_txt, "runs/member: 10")
  expect_match(out_txt, "root seed: 42")
  expect_true(is.numeric(ens[, "p_ever_below"]))

  # 3. plot.pva_ensemble accepts scalar and per-member col cleanly
  tf <- tempfile(fileext = ".pdf")
  on.exit(unlink(tf), add = TRUE)
  grDevices::pdf(tf, width = 6, height = 4)
  on.exit(grDevices::dev.off(), add = TRUE)
  expect_silent(plot(ens, y = "p_ever_below", by = "label", col = c("#B84A39", "#1B6B78")))
  expect_silent(plot(ens, y = "p_ever_below", by = "label", col = "#1B6B78"))
  # Default col must draw non-NA intervals for all members, and subsetted design cols must auto-label
  expect_silent(plot(sub_ens, y = "p_ever_below"))
  ens3 <- run_pva_ensemble(
    design = data.frame(s = c(0.7, 0.8, 0.9), label = c("low", "mid", "high"), pair = 1L,
                        stringsAsFactors = FALSE),
    build = function(row) list(
      n_steps = 5L,
      init_fun = function() pva_population(sex = rep(c("F", "M"), 5L), age = 2L),
      processes = list(survival_process(row$s), census_process())
    ),
    n_runs = 10L,
    seed = 42L,
    seed_by = "pair",
    summarise = function(run, row) summarise_pva(run, threshold = 3)
  )
  expect_identical(length(unique(ens3$member_seed)), 1L)
  cap <- new.env(parent = emptyenv())
  cap$cols <- NULL
  suppressMessages(trace(
    graphics::segments,
    tracer = bquote(assign("cols", col, envir = .(cap))),
    print = FALSE
  ))
  on.exit(suppressMessages(untrace(graphics::segments)), add = TRUE)
  plot(ens3, y = "p_ever_below")
  expect_length(cap$cols, 3L)
  expect_false(anyNA(cap$cols))
})

test_that("Astra challenge regressions: pva_lifecycle subsetting, N_end label, roles, escaping, and large-n layout", {
  # Subsetting pva_lifecycle drops lifecycle class so print() works cleanly on any slice
  sc <- scenario_spec(
    name = "die", n_runs = 1L, n_steps = 1L, seed = 5L,
    init_fun = function() {
      pva_state(
        pva_population(sex = c("F", "M"), age = 2L),
        globals = list(inbreeding_proxy = 0)
      )
    },
    processes = list(
      inbreeding_proxy_process(function(pop, state, context, params) 10, generation_time = 2),
      survival_process(0),
      census_process()
    )
  )
  run <- run_scenario(sc, keep = c("census", "state"))
  lc <- describe_lifecycle(run)
  expect_identical(lc$role[[1L]], "demography")
  expect_identical(attr(lc, "metadata")$state$source, "final")
  txt <- paste(utils::capture.output(print(lc)), collapse = "\n")
  expect_match(txt, "N_end = 0")
  expect_false(grepl("N0 = 0", txt, fixed = TRUE))

  sub_lc <- lc[, c("name", "role")]
  expect_false(inherits(sub_lc, "pva_lifecycle"))
  expect_s3_class(sub_lc, "data.frame")
  expect_null(attr(sub_lc, "edges"))
  expect_output(print(sub_lc), "inbreeding_proxy")

  # Double quotes preserved via Mermaid #quot; entity
  quoted <- pva_process('step "A"', function(state, context, params) pva_result(state))
  mmd <- format_lifecycle(list(quoted), "mermaid")
  expect_match(mmd, "#quot;A#quot;", fixed = TRUE)

  # Single-step and 39-step diagrams keep strictly positive box widths
  tf <- tempfile(fileext = ".pdf")
  on.exit(unlink(tf), add = TRUE)
  grDevices::pdf(tf, width = 9, height = 5)
  on.exit(grDevices::dev.off(), add = TRUE)
  cap_w <- new.env(parent = emptyenv())
  cap_w$widths <- numeric()
  suppressMessages(trace(
    OpenPVA:::.draw_rounded_box,
    tracer = bquote(assign("widths", c(get("widths", envir = .(cap_w)), x1 - x0), envir = .(cap_w))),
    print = FALSE
  ))
  on.exit(suppressMessages(untrace(OpenPVA:::.draw_rounded_box)), add = TRUE)
  plot(describe_lifecycle(list(age_process())))
  plot(describe_lifecycle(rep(list(age_process()), 39L)))
  expect_true(length(cap_w$widths) > 0L)
  expect_true(all(cap_w$widths > 0))
})
