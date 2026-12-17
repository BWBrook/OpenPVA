.census_matrix <- function(result, metric, process_name, include_initial, occurrence,
                           allow_extinct = FALSE) {
  complete_run <- inherits(result, "pva_run")
  census <- if (complete_run) result$census else result
  if (!is.data.frame(census) ||
      !all(c("run", "time", "phase", "process_name") %in% names(census))) {
    .stop("result must be a pva_run with census rows, or its census data frame")
  }
  if (!.is_name(metric) || !is.numeric(census[[metric]])) {
    .stop("metric must name one numeric census column")
  }
  interval <- which(census$phase == "interval")
  if (!length(interval)) {
    .stop("the census has no interval rows; add a census_process() to the lifecycle")
  }
  runs <- if (complete_run) seq_len(result$scenario$n_runs) else sort(unique(census$run))
  times <- if (complete_run) seq_len(result$scenario$n_steps) - 1L else sort(unique(census$time[interval]))
  if (is.null(process_name)) {
    process_name <- unique(census$process_name[interval])
    if (length(process_name) != 1L) {
      .stop("multiple interval census processes; select one with process_name")
    }
  }
  if (!.is_name(process_name) || !(process_name %in% census$process_name[interval])) {
    .stop("process_name must identify an interval census process")
  }
  interval <- interval[census$process_name[interval] == process_name]
  positions <- if (is.null(census$occurrence)) rep.int(1L, length(interval)) else census$occurrence[interval]
  if (is.null(occurrence)) {
    occurrence <- unique(positions)
    if (length(occurrence) != 1L) {
      .stop("census process '", process_name, "' is repeated; select an occurrence")
    }
  }
  occurrence <- .as_count(occurrence, "occurrence", minimum = 1L)
  interval <- interval[positions == occurrence]
  index <- match(census$run[interval], runs) + (match(census$time[interval], times) - 1) * length(runs)
  if (length(index) != length(runs) * length(times) || anyNA(index) || anyDuplicated(index)) {
    .stop("census process '", process_name, "' must report exactly once per interval and run")
  }
  rows <- matrix(NA_integer_, length(runs), length(times))
  rows[index] <- interval
  years <- times + 1L
  if (is.null(include_initial)) {
    include_initial <- if (complete_run) !is.null(result$scenario$initial_census) else any(census$phase == "initial")
  }
  if (!.is_flag(include_initial)) .stop("include_initial must be TRUE, FALSE or NULL")
  if (include_initial) {
    initial <- which(census$phase == "initial")
    index <- match(runs, census$run[initial])
    if (length(initial) != length(runs) || anyNA(index) || !isTRUE(all(census$time[initial] == 0))) {
      .stop("include_initial = TRUE needs exactly one initial census row per run")
    }
    rows <- cbind(initial[index], rows)
    years <- c(0L, years)
  }
  values <- matrix(as.numeric(census[[metric]][rows]), nrow = length(runs))
  n_extant <- rep.int(NA_integer_, ncol(values))
  invalid <- !is.finite(values)
  if (allow_extinct && "n_alive" %in% names(census)) {
    abundance <- matrix(census[["n_alive"]][rows], nrow = length(runs))
    if (!is.numeric(abundance) || any(!is.finite(abundance))) {
      .stop("n_alive must be finite for every selected census observation")
    }
    n_extant <- as.integer(colSums(abundance > 0))
    invalid <- invalid & !(is.na(values) & !is.nan(values) & abundance == 0)
  }
  if (any(invalid)) {
    .stop("selected census metric must be finite for every observation",
          if (allow_extinct) "; NA is allowed only when the same census records n_alive = 0")
  }
  list(values = values, years = years, process_name = process_name, occurrence = occurrence,
       n_extant = n_extant)
}

# Wilson score interval for a Monte Carlo proportion p estimated from n runs.
.wilson <- function(p, n) {
  z <- stats::qnorm(0.975)
  centre <- (p + z^2 / (2 * n)) / (1 + z^2 / n)
  half <- z * sqrt(p * (1 - p) / n + z^2 / (4 * n^2)) / (1 + z^2 / n)
  list(lower = ifelse(p == 0, 0, pmax(0, centre - half)),
       upper = ifelse(p == 1, 1, pmin(1, centre + half)))
}

.proportion_summary <- function(indicator, prefix) {
  n <- length(indicator)
  p <- mean(indicator)
  interval <- .wilson(p, n)
  out <- list(p, sqrt(p * (1 - p) / n), interval$lower, interval$upper)
  names(out) <- paste0(prefix, c("", "_mcse", "_lower", "_upper"))
  out
}

.resolve_dt <- function(result, dt = NULL) {
  if (!is.null(dt)) {
    if (!is.numeric(dt) || length(dt) != 1L || !is.finite(dt) || dt <= 0) {
      .stop("dt must be NULL or one positive number")
    }
    return(as.numeric(dt))
  }
  if (inherits(result, "pva_run") && !is.null(result$scenario$dt)) {
    val <- result$scenario$dt
    if (!is.numeric(val) || length(val) != 1L || !is.finite(val) || val <= 0) {
      .stop("result$scenario$dt must be one positive number")
    }
    return(as.numeric(val))
  }
  NA_real_
}

summarise_pva <- function(
    result,
    metric = "n_alive",
    threshold = 1,
    process_name = NULL,
    include_initial = NULL,
    occurrence = NULL,
    dt = NULL) {
  if (!is.numeric(threshold) || length(threshold) != 1L || is.na(threshold)) {
    .stop("threshold must be one number")
  }
  step_dt <- .resolve_dt(result, dt)
  census <- .census_matrix(result, metric, process_name, include_initial, occurrence)
  values <- census$values
  n_runs <- nrow(values)
  horizon <- census$years[[length(census$years)]]
  horizon_elapsed <- if (is.na(step_dt)) NA_real_ else horizon * step_dt
  below <- values < threshold
  final <- values[, ncol(values)]
  minima <- apply(values, 1L, min)
  ever <- rowSums(below) > 0
  first <- ifelse(ever, census$years[max.col(below, ties.method = "first")], NA_integer_)
  restricted <- ifelse(ever, first, horizon)
  first_elapsed <- first * step_dt
  restricted_elapsed <- restricted * step_dt
  quantiles <- stats::quantile(final, c(0.05, 0.25, 0.5, 0.75, 0.95), names = FALSE)
  mcse <- function(x) if (length(x) > 1L) stats::sd(x) / sqrt(length(x)) else NA_real_
  as.data.frame(c(
    list(
      metric = metric,
      census_process = census$process_name,
      census_occurrence = census$occurrence,
      threshold = threshold,
      n_runs = n_runs,
      horizon = horizon,
      dt = step_dt,
      horizon_elapsed = horizon_elapsed
    ),
    .proportion_summary(final < threshold, "p_below_at_horizon"),
    .proportion_summary(ever, "p_ever_below"),
    list(
      time_to_threshold_mean = if (any(ever)) mean(first[ever]) else NA_real_,
      time_to_threshold_median = if (any(ever)) stats::median(first[ever]) else NA_real_,
      time_to_threshold_restricted_mean = mean(restricted),
      time_to_threshold_restricted_mcse = mcse(restricted),
      elapsed_to_threshold_mean = if (!is.na(step_dt) && any(ever)) mean(first_elapsed[ever]) else NA_real_,
      elapsed_to_threshold_median = if (!is.na(step_dt) && any(ever)) stats::median(first_elapsed[ever]) else NA_real_,
      elapsed_to_threshold_restricted_mean = if (!is.na(step_dt)) mean(restricted_elapsed) else NA_real_,
      elapsed_to_threshold_restricted_mcse = if (!is.na(step_dt)) mcse(restricted_elapsed) else NA_real_,
      final_mean = mean(final),
      final_mcse = mcse(final),
      final_q05 = quantiles[[1L]],
      final_q25 = quantiles[[2L]],
      final_median = quantiles[[3L]],
      final_q75 = quantiles[[4L]],
      final_q95 = quantiles[[5L]],
      ema = mean(minima),
      ema_mcse = mcse(minima)
    )
  ), stringsAsFactors = FALSE)
}

summarise_trajectory <- function(
    result,
    metric = "n_alive",
    threshold = 1,
    process_name = NULL,
    include_initial = NULL,
    occurrence = NULL,
    dt = NULL) {
  if (!is.numeric(threshold) || length(threshold) != 1L || is.na(threshold)) {
    .stop("threshold must be one number")
  }
  step_dt <- .resolve_dt(result, dt)
  census <- .census_matrix(result, metric, process_name, include_initial, occurrence,
                           allow_extinct = TRUE)
  values <- census$values
  n_runs <- nrow(values)
  n_observed <- colSums(!is.na(values))
  quantiles <- apply(values, 2L, stats::quantile, probs = c(0.05, 0.25, 0.5, 0.75, 0.95),
                     names = FALSE, na.rm = TRUE)
  below <- values < threshold
  crossed <- rep.int(FALSE, n_runs)
  p_ever <- numeric(ncol(values))
  for (year in seq_len(ncol(values))) {
    crossed <- crossed | (!is.na(below[, year]) & below[, year])
    p_ever[year] <- mean(crossed)
  }
  centre <- colMeans(values, na.rm = TRUE)
  prevalence <- colMeans(below, na.rm = TRUE)
  centre[n_observed == 0L] <- prevalence[n_observed == 0L] <- NA_real_
  interval <- .wilson(p_ever, n_runs)
  elapsed <- if (is.na(step_dt)) rep.int(NA_real_, length(census$years)) else census$years * step_dt
  data.frame(
    year = census$years,
    dt = rep.int(step_dt, length(census$years)),
    elapsed = elapsed,
    metric = metric,
    census_process = census$process_name,
    census_occurrence = census$occurrence,
    n_runs = n_runs,
    n_extant = census$n_extant,
    n_observed = as.integer(n_observed),
    mean = centre,
    mcse = apply(values, 2L, stats::sd, na.rm = TRUE) / sqrt(n_observed),
    q05 = quantiles[1L, ],
    q25 = quantiles[2L, ],
    median = quantiles[3L, ],
    q75 = quantiles[4L, ],
    q95 = quantiles[5L, ],
    p_below = prevalence,
    p_ever_below = p_ever,
    p_ever_below_lower = interval$lower,
    p_ever_below_upper = interval$upper,
    stringsAsFactors = FALSE
  )
}

summarise_accounting <- function(result) {
  accounting <- if (is.list(result) && !is.data.frame(result)) result$accounting else result
  if (!is.data.frame(accounting) || !all(.accounting_columns %in% names(accounting))) {
    .stop("result must carry accounting rows; run with keep = 'accounting'")
  }
  if (is.null(accounting$run)) {
    accounting$run <- 1L
  }
  key <- interaction(accounting$run, accounting$time, drop = TRUE, lex.order = TRUE)
  key <- match(key, unique(key))
  sequence <- order(key, accounting$process_index, method = "radix")
  if (is.unsorted(sequence)) {
    accounting <- accounting[sequence, , drop = FALSE]
    key <- key[sequence]
  }
  first <- !duplicated(key)
  last <- !duplicated(key, fromLast = TRUE)
  flows <- accounting[.accounting_columns[4:11]]
  running <- function(delta) stats::ave(as.numeric(delta), key, FUN = cumsum)
  n_start <- accounting$n_before[first]
  resident <- n_start[key] - running(flows$deaths_resident + flows$removals_resident)
  born <- running(flows$births - flows$deaths_born - flows$removals_born)
  introduced <- running(flows$introductions - flows$deaths_introduced - flows$removals_introduced)
  expected <- resident + born + introduced
  broken <- resident < 0 | born < 0 | introduced < 0 | accounting$n_after != expected
  following <- which(!first)
  broken[following] <- broken[following] |
    accounting$n_before[following] != accounting$n_after[following - 1L]
  broken[is.na(broken)] <- TRUE
  out <- data.frame(
    run = accounting$run[first],
    time = accounting$time[first],
    n_start = n_start,
    rowsum(flows, key, reorder = FALSE),
    n_end = accounting$n_after[last],
    expected_end = expected[last]
  )
  out$residual <- out$n_end - out$expected_end
  out$reconciled <- rowsum(as.integer(broken), key, reorder = FALSE)[, 1L] == 0L
  rownames(out) <- NULL
  out
}

`[.pva_ensemble` <- function(x, ...) {
  prov <- attr(x, "provenance")
  out <- NextMethod("[")
  if (is.data.frame(out) && !is.null(prov)) {
    attr(out, "provenance") <- prov
    if (!inherits(out, "pva_ensemble")) {
      class(out) <- c("pva_ensemble", class(out))
    }
  }
  out
}

print.pva_ensemble <- function(x, ...) {
  prov <- attr(x, "provenance")
  cat(sprintf("<pva_ensemble | rows: %d | runs/member: %s | root seed: %s>\n",
              nrow(x), if (is.null(prov$n_runs)) "?" else prov$n_runs,
              if (is.null(prov$root_seed)) "?" else prov$root_seed))
  NextMethod("print")
  invisible(x)
}

.default_ensemble_summary <- function(result, row) summarise_pva(result)

run_pva_ensemble <- function(
    design,
    build,
    n_runs,
    summarise = NULL,
    seed = NULL,
    seed_by = NULL,
    workers = 1L,
    backend = c("auto", "fork", "psock"),
    cluster = NULL,
    validation = c("strict", "fast"),
    cache_dir = NULL,
    cache_key = NULL) {
  if (!is.data.frame(design) || !nrow(design)) {
    .stop("design must be a data frame with one row per ensemble member")
  }
  if (!is.null(seed_by) && !.is_flag(seed_by) &&
      (!is.character(seed_by) || !all(seed_by %in% names(design)))) {
    .stop("seed_by must be TRUE or name design columns")
  }
  models <- .ensemble_models(build)
  if (is.null(models) && !is.function(build)) {
    .stop("build must be a pva_model, a named list of models, or a function of one design row ",
          "returning scenario components")
  }
  if (is.null(summarise)) {
    summarise <- .default_ensemble_summary
  }
  if (!is.function(summarise)) {
    .stop("summarise must be NULL or a function of (result, row)")
  }
  backend <- match.arg(backend)
  validation <- match.arg(validation)
  n_runs <- .as_count(n_runs, "n_runs", minimum = 1)
  workers <- .as_count(workers, "workers", minimum = 1)
  members <- NULL
  if (!is.null(models)) {
    members <- .model_members(models, design, seed_by, n_runs, validation)
    build <- NULL
  }
  if (!is.null(cache_dir)) {
    if (!.is_name(cache_dir)) {
      .stop("cache_dir must be NULL or one directory path")
    }
    dir.create(cache_dir, recursive = TRUE, showWarnings = FALSE)
  }
  if (!is.null(cache_key) && !.is_name(cache_key)) {
    .stop("cache_key must be NULL or a non-empty revision string")
  }

  n_members <- nrow(design)
  block <- if (is.null(seed_by) || isFALSE(seed_by)) {
    seq_len(n_members)
  } else if (isTRUE(seed_by)) {
    rep.int(1L, n_members)
  } else {
    keys <- do.call(paste, c(unname(as.list(design[seed_by])), sep = "\r"))
    match(keys, unique(keys))
  }
  if (is.null(seed)) seed <- sample.int(.Machine$integer.max, 1L)
  seed <- .as_count(seed, "seed")
  version <- as.character(utils::packageVersion("OpenPVA"))
  .with_rng_restored({
    .set_pva_seed(seed)
    rng_kind <- RNGkind()
    rng_header <- .GlobalEnv$.Random.seed[1L]
    block_seeds <- sample.int(.Machine$integer.max, max(block))
    member_seeds <- block_seeds[block]
    model_fingerprints <- NULL
    revision <- if (!is.null(cache_dir)) {
      if (!is.null(models)) {
        fingerprints <- vapply(models, .callback_bindings, character(1), fingerprint = TRUE)
        selected <- if (is.null(names(models))) rep.int(1L, n_members) else as.character(design[["model"]])
        model_fingerprints <- unname(fingerprints[selected])
      }
      list(validation = validation, package_version = version, r_version = R.version.string,
           rng_kind = rng_kind,
           callbacks = .callback_bindings(list(build, summarise), fingerprint = TRUE),
           cache_key = cache_key)
    }
    items <- lapply(seq_len(n_members), function(i) {
      list(index = i, row = as.list(design[i, , drop = FALSE]), seed = member_seeds[[i]],
           scenario = members[[i]], model_fingerprint = model_fingerprints[[i]])
    })
    payload <- list(
      build = build, summarise = summarise, n_runs = n_runs, rng_header = rng_header,
      validation = validation, cache_dir = cache_dir, revision = revision
    )
    summaries <- .dispatch(
      items, .member_worker, payload,
      parallel = workers > 1L || !is.null(cluster),
      workers = min(workers, n_members), backend = backend, cluster = cluster,
      preschedule = FALSE, models = models
    )
  })
  sizes <- vapply(summaries, nrow, integer(1))
  index <- rep(seq_len(n_members), sizes)
  design_rows <- design[index, , drop = FALSE]
  meta_cols <- data.frame(member = index, member_seed = member_seeds[index])
  taken <- names(design_rows)
  for (i in which(names(meta_cols) %in% taken)) {
    name <- paste0("ensemble.", names(meta_cols)[i])
    while (name %in% c(taken, names(meta_cols))) name <- paste0("ensemble.", name)
    names(meta_cols)[i] <- name
  }
  taken <- c(taken, names(meta_cols))
  summary_rows <- .rbind_frames(summaries)
  for (i in which(names(summary_rows) %in% taken)) {
    name <- paste0("summary.", names(summary_rows)[i])
    while (name %in% c(taken, names(summary_rows))) name <- paste0("summary.", name)
    names(summary_rows)[i] <- name
  }
  out <- cbind(design_rows, meta_cols, summary_rows)
  rownames(out) <- NULL
  class(out) <- c("pva_ensemble", "data.frame")
  attr(out, "provenance") <- list(
    root_seed = seed,
    rng_kind = rng_kind,
    n_runs = n_runs,
    design = names(design),
    seed_by = seed_by,
    validation = validation,
    package_version = version,
    r_version = R.version.string
  )
  out
}

.member_worker <- function(item, payload) {
  member <- item$index
  row <- item$row
  seed <- item$seed
  key <- list(row = row, seed = seed, n_runs = payload$n_runs, revision = payload$revision)
  if (!is.null(item$model_fingerprint)) key$model <- item$model_fingerprint
  path <- if (is.null(payload$cache_dir)) {
    NULL
  } else {
    file.path(payload$cache_dir, sprintf("member-%06d.rds", member))
  }
  if (!is.null(path) && file.exists(path)) {
    cached <- readRDS(path)
    if (identical(cached$key, key)) {
      return(cached$summary)
    }
  }
  summary <- .with_rng_restored({
    .set_pva_seed(seed, payload$rng_header)
    assign(".Random.seed", parallel::nextRNGSubStream(.GlobalEnv$.Random.seed), envir = .GlobalEnv)
    if (is.function(payload$build)) {
      components <- payload$build(row)
      if (!is.list(components) ||
          !all(c("init_fun", "processes", "n_steps") %in% names(components))) {
        .stop("build must return a list with init_fun, processes and n_steps")
      }
      scenario <- scenario_spec(
        name = paste0("member-", member),
        n_runs = payload$n_runs,
        n_steps = components$n_steps,
        init_fun = components$init_fun,
        processes = components$processes,
        seed = seed,
        dt = if (is.null(components$dt)) 1 else components$dt,
        initial_census = components$initial_census
      )
      keep <- if (is.null(components$keep)) "census" else components$keep
    } else {
      scenario <- item$scenario
      scenario$seed <- seed
      keep <- "census"
    }
    result <- run_scenario(scenario, validation = payload$validation, keep = keep)
    payload$summarise(result, row)
  })
  if (!is.data.frame(summary) || !nrow(summary)) {
    .stop("summarise must return a data frame with at least one row")
  }
  if (!is.null(path)) {
    temporary <- paste0(path, ".", Sys.getpid(), ".tmp")
    on.exit(unlink(temporary))
    saveRDS(list(key = key, summary = summary), temporary)
    if (!file.rename(temporary, path)) .stop("could not replace ensemble cache file: ", path)
  }
  summary
}
