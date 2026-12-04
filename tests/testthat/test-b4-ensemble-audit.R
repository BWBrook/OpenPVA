test_that("design parameters take precedence over descriptive and seed-block columns", {
  model <- pva_model(params = list(scenario = 1, label = 1, model = 1),
                     init = data.frame(age = 2L, sex = "F", n = 20L), n_steps = 1L) |>
    step_survival(~ scenario * label * model) |> step_census()
  paired <- run_pva_ensemble(data.frame(scenario = 0:1), model, 2L, seed = 17, seed_by = TRUE)
  expect_identical(paired$final_mean, c(0, 20))
  expect_length(unique(paired$member_seed), 1L)

  design <- data.frame(scenario = c(0, 0, 1, 1), label = c(1, 1, 0, 1))
  blocked <- run_pva_ensemble(design, model, 2L, seed = 17, seed_by = "scenario")
  expect_identical(blocked$final_mean, c(0, 0, 0, 20))
  expect_identical(match(blocked$member_seed, unique(blocked$member_seed)), c(1L, 1L, 2L, 2L))
  single <- run_pva_ensemble(data.frame(model = 0:1), model, 1L, seed = 17)
  expect_identical(single$final_mean, c(0, 20))
  expect_error(run_pva_ensemble(data.frame(model = "a"), list(a = model), 1L),
               "structural model 'a'.*parameter 'model'.*reserved")
})

test_that("preflight constructs each member once and caches only its selected model", {
  calls <- tempfile()
  summaries <- tempfile()
  cache <- tempfile()
  make_model <- function(s) {
    pva_model(init = data.frame(age = 2L, sex = "F", n = 5L), n_steps = 1L) |>
      step_process(function(params) {
        cat("built\n", file = calls, append = TRUE)
        survival_process(s)
      }) |> step_census()
  }
  report <- function(result, row) {
    cat(row$model, "\n", file = summaries, append = TRUE, sep = "")
    summarise_pva(result)["final_mean"]
  }
  design <- data.frame(model = c("a", "b"))
  models <- list(a = make_model(1), b = make_model(1))
  run <- function(models) {
    run_pva_ensemble(design, models, 1L, summarise = report, seed = 9, cache_dir = cache)
  }
  first <- run(models)
  expect_identical(first$final_mean, c(5, 5))
  expect_length(readLines(calls), 2L)
  expect_identical(run(models), first)
  expect_length(readLines(calls), 4L)
  expect_identical(readLines(summaries), c("a", "b"))
  models$b <- make_model(0)
  expect_identical(run(models)$final_mean, c(5, 0))
  expect_length(readLines(calls), 6L)
  expect_identical(readLines(summaries), c("a", "b", "b"))
})

test_that("socket ensemble tasks carry only their own model and resolve caller callbacks", {
  assign(".openpva_p1_survival", 1, envir = .GlobalEnv)
  assign(".openpva_p1_metric", "n_alive", envir = .GlobalEnv)
  on.exit(rm(".openpva_p1_survival", ".openpva_p1_metric", envir = .GlobalEnv))
  survival <- evalq(function(pop, state, context, params) params$s * .openpva_p1_survival,
                    .GlobalEnv)
  model <- pva_model(params = list(s = 1), init = data.frame(age = 2L, sex = "F", n = 12L),
                     n_steps = 1L) |> step_survival(survival)
  models <- list(a = step_census(model), b = step_census(step_age(model)))
  design <- data.frame(model = c("a", "b", "a", "b"), s = c(0, 1, 0.5, 0.8))
  inspect <- evalq(function(result, row) {
    worker <- Filter(function(frame) {
      exists("item", frame, inherits = FALSE) && exists("payload", frame, inherits = FALSE)
    }, sys.frames())[[1L]]
    count_models <- function(x) {
      if (inherits(x, c("pva_scenario", "pva_model"))) return(1L)
      if (!is.list(x)) return(0L)
      sum(vapply(x, count_models, integer(1)))
    }
    data.frame(n = mean(result$census[[.openpva_p1_metric]][result$census$phase == "interval"]),
               shared_models = count_models(worker$payload), item_models = count_models(worker$item),
               assigned = worker$item$scenario$name)
  }, .GlobalEnv)
  run <- function(...) run_pva_ensemble(design, models, 3L, inspect, seed = 19L, ...)
  serial <- run()
  socket <- run(workers = 2L, backend = "psock")
  expect_identical(socket, serial)
  expect_identical(socket$n[1:2], c(0, 12))
  expect_identical(socket$shared_models, rep(0L, 4L))
  expect_identical(socket$item_models, rep(1L, 4L))
  expect_identical(socket$assigned, paste0("member-", 1:4))
  if (.Platform$OS.type != "windows") expect_identical(run(workers = 2L, backend = "fork"), serial)
})

test_that("parameter audits preserve explicit character values and colliding evidence", {
  evidence <- data.frame(parameter = "band", value = "001", type = "character",
                         base = "annex A", status = "measured", used_by = "field team",
                         overridden = "field season", parameter = "band number",
                         value = "original record", check.names = FALSE)
  model <- pva_model(params = evidence, init = pva_population(character(), integer()),
                     n_steps = 1L) |>
    step_census(list(n_alive = ~ N, marked = ~ N * (band == "001")))
  audit <- describe_model(model)
  expect_output(print(audit), "N0 = 0")
  expect_identical(audit$initial, data.frame(sex = character(), age = integer(), n = integer()))
  values <- audit$parameters
  expect_identical(values$base[[1L]], "001")
  expect_identical(values$status, "active")
  expect_identical(values$evidence.base, "annex A")
  expect_identical(values$evidence.status, "measured")
  expect_identical(values$evidence.used_by, "field team")
  expect_identical(values$evidence.overridden, "field season")
  expect_identical(values$evidence.parameter, "band number")
  expect_identical(values$evidence.value, "original record")
})

test_that("audits distinguish literal survival and retain complete transition matrices", {
  patches <- c("north", "south")
  move <- matrix(c(0.6, 0.3, 0.4, 0.7), 2L, dimnames = list(patches, patches))
  stay <- diag(2L)
  dimnames(stay) <- dimnames(move)
  model <- pva_model(params = list(moves = move), init = pva_population("F", 1L, patch_id = "north"),
                     n_steps = 1L) |> step_dispersal(transition = ~ moves)
  audit <- describe_model(model, list(moves = stay))
  expect_identical(audit$parameters$base[[1L]], move)
  expect_identical(audit$parameters$value[[1L]], stay)
  expect_output(print(audit), "<2 x 2 matrix>")
  expect_output(print(audit$parameters), "<2 x 2 matrix>")
  expect_output(print(audit$parameters[1L, c("parameter", "value")]), "<2 x 2 matrix>")
  zero <- describe_model(step_survival(model, 0))$steps$equations[[2L]]
  one <- describe_model(step_survival(model, 1))$steps$equations[[2L]]
  expect_match(zero, "probability = 0")
  expect_match(one, "probability = 1")
})
