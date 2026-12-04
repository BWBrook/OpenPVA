.standalone_survey_seed <- function() {
  .with_rng_restored({
    seed <- .GlobalEnv$.Random.seed
    if (seed[1L] %% 100L != 7L) {
      seed <- c(seed[1L], as.integer(stats::runif(6L, 1, .Machine$integer.max)))
    }
    seed[1L] <- .pva_rng_header(seed[1L])
    .rng_substream(seed, 5L)
  })
}

.invalidate_survey_records <- function(state) {
  # A new execution can reuse the run and interval indices of an input state.
  for (field in names(state$globals)) {
    if (inherits(state$globals[[field]], "pva_survey_observation")) {
      state$globals[[field]]$run <- NA_integer_
    }
  }
  state
}

.run_survey <- function(state, context, params) {
  observation <- .with_rng_restored({
    seed <- state$survey_seed
    header <- seed[1L]
    seed[1L] <- .pva_rng_header(.GlobalEnv$.Random.seed[1L])
    assign(".Random.seed", seed, envir = .GlobalEnv)
    visited <- params$when(state, context, params$user)
    count <- NA_integer_
    ids <- integer()
    if (visited) {
      pop <- state$population
      rows <- .eligible_rows(params$eligible, pop, state, context, params$user)
      chance <- .per_individual(params$detection(pop, state, context, params$user),
                                length(pop$id), "detection probability", 0, 1)
      ids <- pop$id[rows[stats::runif(length(rows)) < chance[rows]]]
      count <- length(ids)
    }
    state$survey_seed <- .GlobalEnv$.Random.seed
    state$survey_seed[1L] <- header
    structure(list(run = context$run, time = context$time, dt = context$dt,
                   phase = context$phase, visited = visited, count = count, ids = ids),
              class = "pva_survey_observation")
  })
  state$globals[[params$field]] <- observation
  events <- if (observation$visited) {
    pva_events(c("survey_visit", "survey_detection"), c(1L, observation$count), params$field)
  } else {
    pva_events("survey_skip", 1L, params$field)
  }
  pva_result(state, events)
}

survey_process <- function(detection, eligible = NULL, when = TRUE, field = "survey",
                           name = "survey", requires = character(), params = list()) {
  if (!.is_name(field)) .stop("field must be one non-empty global name")
  if (!is.function(detection)) .per_individual(detection, 1L, "detection probability", 0, 1)
  detection <- .rate_function(detection, "detection")
  .check_optional_function(eligible, "eligible")
  pva_process(
    name, .run_survey,
    params = list(detection = detection, eligible = eligible, when = .when_function(when),
                  field = field, user = params),
    requires = requires, writes = paste0("globals.", field),
    description = "Count independent individual detections on scheduled visits.",
    role = .default_role("survey")
  )
}

survey_quota <- function(rule, field = "survey", on_skip = "error") {
  if (.any_authored(rule, field, on_skip)) {
    return(.deferred("survey_quota", list(rule = rule, field = field, on_skip = on_skip)))
  }
  if (!.is_name(field)) .stop("field must be one non-empty global name")
  if (!is.function(rule)) .stop("rule must be a function of (obs, state, context, params)")
  if (!.is_count(on_skip) && !identical(on_skip, "error") && !is.function(on_skip)) {
    .stop("on_skip must be a non-negative whole count, a function, or 'error'")
  }
  quota <- function(state, context, params) {
    obs <- state$globals[[field]]
    if (!inherits(obs, "pva_survey_observation") || !.is_flag(obs$visited) ||
        !(if (obs$visited) .is_count(obs$count) else identical(obs$count, NA_integer_))) {
      .stop("missing or invalid survey record in globals.", field)
    }
    if (!identical(obs$run, context$run) || !identical(obs$time, context$time) ||
        !isTRUE(obs$dt == context$dt) || !identical(obs$phase, context$phase)) {
      .stop("stale survey record in globals.", field)
    }
    if (obs$visited) {
      value <- rule(obs, state, context, params)
    } else if (is.function(on_skip)) {
      value <- on_skip(obs, state, context, params)
    } else if (identical(on_skip, "error")) {
      .stop("survey skipped in globals.", field)
    } else {
      value <- on_skip
    }
    .as_count(value, "survey quota")
  }
  attr(quota, "requires") <- paste0("globals.", field)
  attr(quota, "survey_field") <- field
  .helper_fn(quota, c("rule", "on_skip"))
}
