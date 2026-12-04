environment_process <- function(
    variables,
    name = "environment",
    requires = character(),
    params = list()) {
  if (!is.list(variables) || !length(variables) || is.null(names(variables)) ||
      any(!nzchar(names(variables))) || anyDuplicated(names(variables)) ||
      !all(vapply(variables, is.function, logical(1)))) {
    .stop("variables must be a uniquely named list of functions of (state, context, params)")
  }
  pva_process(
    name = name,
    run = function(state, context, params) {
      for (variable in names(params$variables)) {
        context$variable <- variable
        state$globals[[variable]] <-
          params$variables[[variable]](state, context, params$user)
      }
      pva_result(state)
    },
    params = list(variables = variables, user = params),
    requires = requires,
    writes = paste0("globals.", names(variables)),
    description = "Draw shared environmental conditions for the interval.",
    role = .default_role("environment")
  )
}

# Correlated environmental anomalies. Components may be patches, vital rates
# or both. The lagged value lives in state$globals under the variable's own
# name, never in this closure, so replicates cannot share it.
env_ar1 <- function(sd = 1, phi = 0, cor = NULL, names = NULL) {
  if (.any_authored(sd, phi, cor, names)) {
    return(.deferred("env_ar1", list(sd = sd, phi = phi, cor = cor, names = names)))
  }
  if (!is.numeric(phi) || !is.null(dim(phi)) || length(phi) != 1L ||
      !is.finite(phi) || abs(phi) >= 1) {
    .stop("phi must be one number with |phi| < 1")
  }
  if (!is.numeric(sd) || !is.null(dim(sd)) || !length(sd) ||
      any(!is.finite(sd)) || any(sd < 0)) {
    .stop("sd must be finite, non-negative stationary standard deviations")
  }
  cor_names <- NULL
  if (!is.null(cor)) {
    if (!is.matrix(cor) || !is.numeric(cor) || nrow(cor) != ncol(cor) || !nrow(cor) ||
        any(!is.finite(cor))) {
      .stop("cor must be a non-empty, finite numeric square matrix")
    }
    tol <- nrow(cor) * .Machine$double.eps
    if (any(abs(diag(cor) - 1) > tol) || any(abs(cor - t(cor)) > tol)) {
      .stop("cor must be a symmetric correlation matrix with a unit diagonal")
    }
    cor_names <- .environment_dimnames(cor, "cor")
  }
  size <- if (is.null(cor)) max(length(sd), length(names)) else nrow(cor)
  if (!(length(sd) %in% c(1L, size))) .stop("sd must have length one or one value per component")
  if (is.null(names)) names <- cor_names
  if (is.null(names) && length(sd) == size) names <- base::names(sd)
  if (!is.null(names)) {
    if (length(names) != size) .stop("names must give one name per component")
    names <- .field_names(as.character(names), "component names")
    if (!is.null(cor_names) && !identical(cor_names, names)) {
      if (!setequal(cor_names, names)) .stop("names must match the components of cor")
      cor <- cor[names, names, drop = FALSE]
    }
  }
  if (length(sd) > 1L) sd <- .align_environment(sd, names, "sd")
  sd <- rep_len(as.numeric(sd), size)
  loading <- if (!is.null(cor)) {
    if (any(abs(cor) > 1 + tol)) {
      .stop("cor must be positive semi-definite")
    }
    chol_tol <- max(1e-8, 8 * tol)
    upper <- suppressWarnings(chol(unname(cor), pivot = TRUE, tol = chol_tol))
    rank <- attr(upper, "rank")
    factor <- upper[seq_len(rank), order(attr(upper, "pivot")), drop = FALSE]
    # A rank warning can also indicate an indefinite matrix.
    if (rank < size) {
      for (i in seq_len(size)) {
        if (any(abs(colSums(factor * factor[, i]) - cor[, i]) > chol_tol)) {
          .stop("cor must be positive semi-definite")
        }
      }
    }
    t(factor)
  }
  n_draws <- if (is.null(loading)) size else ncol(loading)
  innovation <- sqrt(1 - phi^2)
  .helper_fn(function(state, context, params) {
    if (!.is_name(context$variable)) {
      .stop("env_ar1() must be used as a variable of environment_process()")
    }
    draws <- stats::rnorm(n_draws)
    shock <- if (is.null(loading)) {
      draws
    } else {
      # Accumulate in R, not through BLAS, so the result is thread-independent.
      total <- numeric(size)
      for (j in seq_len(n_draws)) total <- total + loading[, j] * draws[[j]]
      total
    }
    previous <- state$globals[[context$variable]]
    value <- if (is.null(previous)) {
      sd * shock
    } else {
      if (!is.numeric(previous) || !is.null(dim(previous)) || length(previous) != size ||
          any(!is.finite(previous))) {
        .stop("globals.", context$variable, " must hold one finite lagged value per component")
      }
      previous <- .align_environment(previous, names, "lagged value")
      phi * as.vector(previous) + innovation * sd * shock
    }
    names(value) <- names
    value
  })
}

.environment_dimnames <- function(x, label) {
  labels <- rownames(x)
  if (!identical(labels, colnames(x))) {
    .stop(label, " row and column names must be identical")
  }
  if (!is.null(labels)) .field_names(labels, paste(label, "row and column names"))
  labels
}

.align_environment <- function(x, components, label) {
  if (!is.null(components) && !is.null(names(x)) && !identical(names(x), components)) {
    if (!setequal(names(x), components)) .stop(label, " names must match the components")
    x <- x[components]
  }
  x
}

spatial_correlation <- function(patches = NULL, rho = NULL, distances = NULL, scale = NULL) {
  if (.any_authored(patches, rho, distances, scale)) {
    return(.deferred("spatial_correlation",
                     list(patches = patches, rho = rho, distances = distances, scale = scale)))
  }
  has_rho <- !is.null(rho)
  has_distance <- !is.null(distances) || !is.null(scale)
  if (has_rho == has_distance) {
    .stop("supply either rho with patches or distances with scale")
  }
  if (!is.null(patches)) patches <- .field_names(as.character(patches), "patches")
  if (has_rho) {
    size <- length(patches)
    if (!size) .stop("patches must identify each component for equicorrelation")
    lower <- if (size > 1L) -1 / (size - 1L) else -1
    if (!is.numeric(rho) || !is.null(dim(rho)) || length(rho) != 1L ||
        !is.finite(rho) || rho < lower - 1e-12 || rho > 1) {
      .stop("rho must lie in [", signif(lower, 6L), ", 1] for ", size, " patches")
    }
    out <- matrix(max(lower, rho), size, size)
  } else {
    if (!is.matrix(distances) || !is.numeric(distances) || !nrow(distances) ||
        nrow(distances) != ncol(distances) || any(!is.finite(distances)) || any(distances < 0) ||
        any(abs(distances - t(distances)) > 1e-10) || any(abs(diag(distances)) > 1e-10)) {
      .stop("distances must be a finite symmetric non-negative matrix with zero diagonal")
    }
    if (!is.numeric(scale) || !is.null(dim(scale)) || length(scale) != 1L ||
        is.na(scale) || scale <= 0) {
      .stop("scale must be positive (or Inf for perfect synchrony)")
    }
    labels <- .environment_dimnames(distances, "distances")
    if (is.null(patches)) patches <- labels
    if (!is.null(patches) && length(patches) != nrow(distances)) {
      .stop("patches must identify each row of distances")
    }
    if (!is.null(labels) && !identical(labels, patches)) {
      if (!setequal(labels, patches)) .stop("patches must match distance matrix names")
      distances <- distances[patches, patches, drop = FALSE]
    }
    out <- exp(-(0.5 * distances + 0.5 * t(distances)) / scale)
  }
  diag(out) <- 1
  if (!is.null(patches)) dimnames(out) <- list(patches, patches)
  out
}

# A deterministic level by interval, optionally plus an anomaly drawn earlier
# in the same environment_process(). The trend is never fed back through the
# autoregression, so it acts in the interval it is specified for.
env_trend <- function(level, anomaly = NULL) {
  if (.any_authored(level, anomaly)) {
    return(.deferred("env_trend", list(level = level, anomaly = anomaly)))
  }
  if (is.function(level)) {
    arguments <- names(formals(level))
    pass_dt <- any(c("dt", "...") %in% arguments)
    pass_params <- any(c("params", "...") %in% arguments)
  } else {
    if (!is.numeric(level) || !length(level) || any(!is.finite(level)) ||
        (!is.null(dim(level)) && !is.matrix(level))) {
      .stop("level must be a time function, one number, an interval series or an interval-by-component matrix")
    }
    if (!is.matrix(level) && length(level) > 1L && !is.null(names(level))) {
      intervals <- as.character(seq_along(level) - 1L)
      if (!setequal(names(level), intervals)) {
        .stop("named level series must identify intervals 0, 1, ...; supply patch levels with a function or matrix")
      }
      level <- unname(level[intervals])
    }
  }
  if (!is.null(anomaly) && !.is_name(anomaly)) {
    .stop("anomaly must be NULL or the name of an environment variable")
  }
  trend <- function(state, context, params) {
    step <- context$time + 1L
    value <- if (is.function(level)) {
      args <- list(context$time)
      if (pass_dt) args$dt <- context$dt
      if (pass_params) args["params"] <- list(params)
      do.call(level, args)
    } else if (is.matrix(level)) {
      if (step > nrow(level)) .stop("level has no row for interval ", context$time)
      level[step, ]
    } else if (length(level) == 1L) {
      level
    } else {
      if (step > length(level)) .stop("level has no value for interval ", context$time)
      level[[step]]
    }
    if (!is.numeric(value) || !is.null(dim(value)) || !length(value) || any(!is.finite(value))) {
      .stop("level must evaluate to finite numbers")
    }
    if (is.null(anomaly)) {
      return(value)
    }
    deviation <- state$globals[[anomaly]]
    if (!is.numeric(deviation) || !is.null(dim(deviation)) || !length(deviation) ||
        any(!is.finite(deviation)) || !(length(value) %in% c(1L, length(deviation)))) {
      .stop("globals.", anomaly, " must be drawn before this variable and match its length")
    }
    if (length(value) > 1L) value <- .align_environment(value, names(deviation), "level")
    value + deviation
  }
  if (!is.null(anomaly)) attr(trend, "requires") <- paste0("globals.", anomaly)
  .helper_fn(trend, "level")
}

catastrophe_process <- function(
    probability,
    mortality = NULL,
    eligible = NULL,
    name = "catastrophe",
    global = name,
    requires = character(),
    params = list()) {
  probability <- .count_function(probability, "probability")
  if (!is.null(mortality)) {
    mortality <- .rate_function(mortality, "mortality")
  }
  .check_optional_function(eligible, "eligible")
  if (!.is_name(global)) {
    .stop("global must be one non-empty name")
  }
  pva_process(
    name = name,
    run = structure(function(state, context, params) {
      user <- params$user
      chance <- params$probability(state, context, user)
      if (!is.numeric(chance) || length(chance) != 1L || is.na(chance) ||
          chance < 0 || chance > 1) {
        .stop("catastrophe probability must evaluate to one number in [0, 1]")
      }
      occurs <- stats::runif(1L) < chance
      state$globals[[params$global]] <- occurs
      n_died <- 0L
      if (occurs && !is.null(params$mortality)) {
        pop <- state$population
        rows <- .eligible_rows(params$eligible, pop, state, context, user)
        risk <- .per_individual(
          params$mortality(pop, state, context, user),
          length(pop$id), "catastrophe mortality", 0, 1
        )
        died <- rows[stats::runif(length(rows)) < risk[rows]]
        n_died <- length(died)
        if (n_died) {
          state$population$alive[died] <- FALSE
        }
      }
      pva_result(
        state,
        pva_events(c("catastrophe", "death"), c(as.numeric(occurs), n_died), params$global)
      )
    }, catastrophe_flag = global),
    params = list(
      probability = probability,
      mortality = mortality,
      eligible = eligible,
      global = global,
      user = params
    ),
    requires = unique(c("population.alive", requires)),
    writes = c(paste0("globals.", global), "population.alive"),
    description = "Bernoulli catastrophe flag with optional direct mortality.",
    role = .default_role("environment")
  )
}

beta_shapes <- function(mean, sd) {
  if (!is.numeric(mean) || !is.numeric(sd) || anyNA(mean) || anyNA(sd) ||
      any(mean <= 0 | mean >= 1) || any(sd <= 0)) {
    .stop("mean must lie in (0, 1) and sd must be positive")
  }
  max_variance <- mean * (1 - mean)
  variance <- sd^2
  if (any(max_variance - variance <= 8 * .Machine$double.eps * max_variance)) {
    .stop("sd is too large for a beta distribution with this mean")
  }
  scale <- max_variance / variance - 1
  shape1 <- mean * scale
  shape2 <- (1 - mean) * scale
  if (any(!is.finite(shape1) | !is.finite(shape2) | shape1 <= 0 | shape2 <= 0)) {
    .stop("beta shapes exceed the finite numeric range")
  }
  list(shape1 = shape1, shape2 = shape2)
}

qbeta_norm <- function(z, mean, sd) {
  if (!is.numeric(z) || anyNA(z)) .stop("z must contain non-missing normal deviates")
  sizes <- c(length(z), length(mean), length(sd))
  if (!length(mean) || !length(sd) || any(!sizes[sizes > 0L] %in% c(1L, max(sizes)))) {
    .stop("z, mean and sd must have compatible lengths (scalar or common length)")
  }
  shapes <- beta_shapes(mean, sd)
  if (!length(z)) return(numeric())
  n <- max(sizes)
  result <- if (length(z) == n) z else shapes$shape1
  z <- rep_len(z, n)
  a <- rep_len(shapes$shape1, n)
  b <- rep_len(shapes$shape2, n)
  upper <- z > 0
  result[upper] <- stats::qbeta(stats::pnorm(z[upper], lower.tail = FALSE, log.p = TRUE),
                                a[upper], b[upper], lower.tail = FALSE, log.p = TRUE)
  result[!upper] <- stats::qbeta(stats::pnorm(z[!upper], log.p = TRUE),
                                 a[!upper], b[!upper], log.p = TRUE)
  result
}

shift_logit <- function(probability, deviation) {
  if (is.logical(probability) && !length(probability)) {
    probability <- numeric(0)
  }
  if (!is.numeric(probability) || anyNA(probability) ||
      any(probability < 0 | probability > 1)) {
    .stop("probability must be non-missing values in [0, 1]")
  }
  if (!is.numeric(deviation) || anyNA(deviation)) .stop("deviation must be non-missing numeric")
  if (!length(probability)) return(numeric(0))
  result <- stats::plogis(stats::qlogis(probability) + deviation)
  p <- rep_len(probability, length(result))
  result[p == 0 | p == 1] <- p[p == 0 | p == 1]
  result
}

ceiling_density_multiplier <- function(n, capacity) {
  .check_density_inputs(n, capacity)
  ifelse(n > capacity, capacity / pmax(n, 1), 1)
}

beverton_holt_multiplier <- function(n, capacity, growth) {
  .check_density_inputs(n, capacity, growth)
  1 / (1 + (growth - 1) * n / capacity)
}

ricker_multiplier <- function(n, capacity, growth) {
  .check_density_inputs(n, capacity, growth)
  exp(-log(growth) * n / capacity)
}

.check_density_inputs <- function(n, capacity, growth = NULL) {
  if (!is.numeric(n) || anyNA(n) || any(n < 0)) {
    .stop("n must be non-negative numbers")
  }
  if (!is.numeric(capacity) || anyNA(capacity) || any(capacity <= 0)) {
    .stop("capacity must be positive")
  }
  if (!is.null(growth) &&
      (!is.numeric(growth) || anyNA(growth) || any(growth < 1))) {
    .stop("growth must be a low-density multiplier of at least 1")
  }
  invisible(TRUE)
}
