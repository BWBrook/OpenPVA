# Drive a generator directly: `steps` successive values of one chain, each fed
# back through state$globals as environment_process() does.
ar1_chain <- function(generator, steps) {
  state <- list(globals = list())
  out <- NULL
  for (step in seq_len(steps)) {
    value <- generator(state, list(variable = "z", time = step - 1L), NULL)
    state$globals$z <- value
    out <- rbind(out, value)
  }
  out
}

test_that("the first two steps through a regime shift are exactly the stated recursion", {
  patches <- c("north", "mid", "south")
  cor <- matrix(c(1, 0.6, 0.2, 0.6, 1, 0.4, 0.2, 0.4, 1), 3L,
                dimnames = list(patches, patches))
  sd <- c(0.5, 1, 2)
  phi <- 0.7
  level <- function(time) if (time >= 1L) c(5, -3, 0.25) else c(0, 0, 0)
  climate <- environment_process(list(
    anomaly = env_ar1(sd = sd, phi = phi, cor = cor),
    climate = env_trend(level, anomaly = "anomaly")
  ))
  state <- pva_state(adult_population(1L, 1L))
  set.seed(808L)
  first <- execute_processes(state, list(climate), time = 0L)$state
  second <- execute_processes(first, list(climate), time = 1L)$state
  after <- .Random.seed

  # Replay with the pivoted Cholesky factor, checked to reproduce cor.
  upper <- chol(cor, pivot = TRUE)
  lower <- t(upper[, order(attr(upper, "pivot"))])
  expect_equal(unname(lower %*% t(lower)), unname(cor), tolerance = 1e-14)
  combine <- function(draws) {
    as.vector(lower[, 1L] * draws[1L] + lower[, 2L] * draws[2L] + lower[, 3L] * draws[3L])
  }
  set.seed(808L)
  z0 <- sd * combine(rnorm(3L))
  z1 <- phi * z0 + sqrt(1 - phi^2) * sd * combine(rnorm(3L))
  expect_identical(.Random.seed, after)
  expect_identical(unname(first$globals$anomaly), z0)
  expect_identical(unname(second$globals$anomaly), z1)
  expect_identical(names(first$globals$anomaly), c("north", "mid", "south"))
  # The level acts in its own interval: no part of the shift is lagged.
  expect_identical(first$globals$climate, first$globals$anomaly)
  expect_identical(second$globals$climate, c(5, -3, 0.25) + second$globals$anomaly)
  expect_identical(unname(second$globals$anomaly),
                   phi * unname(first$globals$anomaly) +
                     (unname(second$globals$anomaly) - phi * unname(first$globals$anomaly)))

  # Without cor and with phi = 0 the generator is sd * rnorm(k), bit for bit.
  white <- env_ar1(sd = c(2, 3), phi = 0)
  set.seed(4L)
  values <- ar1_chain(white, 3L)
  set.seed(4L)
  expect_identical(unname(values), rbind(c(2, 3) * rnorm(2L), c(2, 3) * rnorm(2L),
                                         c(2, 3) * rnorm(2L)))

  # Vector, matrix and constant levels index the interval.
  context <- function(time) list(time = time, variable = "x")
  expect_identical(env_trend(c(1, 2, 4))(state, context(2L), NULL), 4)
  expect_identical(env_trend(matrix(1:6, 3L))(state, context(1L), NULL), c(2L, 5L))
  expect_identical(env_trend(7)(state, context(30L), NULL), 7)
  expect_error(env_trend(c(1, 2))(state, context(2L), NULL), "interval 2")
  expect_error(env_trend(1, anomaly = "missing")(state, context(0L), NULL), "drawn before")
})

test_that("independent chains have the stated mean, variance, lag and cross correlation", {
  partial <- matrix(c(1, 0.6, -0.3, 0.6, 1, 0.2, -0.3, 0.2, 1), 3L)
  sd <- c(0.5, 1, 2)
  n <- 2500L
  steps <- 4L
  cases <- list(list(-0.5, partial), list(0, partial), list(0.7, partial),
                list(0.7, matrix(1, 3L, 3L)))
  for (case in cases) {
    phi <- case[[1L]]
    cor <- case[[2L]]
    generator <- env_ar1(sd = sd, phi = phi, cor = cor)
    set.seed(1000L + round(10 * phi) + sum(cor))
    chains <- array(NA_real_, c(n, steps, 3L))
    for (chain in seq_len(n)) chains[chain, , ] <- ar1_chain(generator, steps)
    covariance <- cor * outer(sd, sd)
    for (step in seq_len(steps)) {
      x <- chains[, step, ]
      # Stationary from the first value: mean zero and the lag-zero covariance.
      expect_lt(max(abs(colMeans(x)) / (sd / sqrt(n))), 4.5)
      error <- sqrt((outer(sd^2, sd^2) + covariance^2) / n)
      expect_lt(max(abs(stats::cov(x) - covariance) / error), 4.5)
      # Lag-k covariance is phi^k times the lag-zero covariance.
      for (lag in seq_len(step - 1L)) {
        lagged <- stats::cov(chains[, step - lag, ], x)
        expect_lt(max(abs(lagged - phi^lag * covariance) / error), 4.5)
      }
    }
    expect_lt(max(abs(stats::cor(chains[, steps, ]) - cor)), 0.08)
  }
})

test_that("perfect synchrony is exact and invalid inputs are rejected", {
  synchronised <- env_ar1(sd = 1, phi = 0.4, cor = matrix(1, 3L, 3L))
  set.seed(9L)
  values <- ar1_chain(synchronised, 50L)
  expect_identical(values[, 2L], values[, 1L])
  expect_identical(values[, 3L], values[, 1L])
  set.seed(9L)
  scaled <- ar1_chain(env_ar1(sd = c(1, 3), phi = 0.4, cor = matrix(1, 2L, 2L)), 50L)
  expect_lt(max(abs(scaled[, 2L] - 3 * scaled[, 1L])), 1e-12)
  expect_identical(scaled[, 1L], values[, 1L])
  # One normal deviate per step: the factor has rank one.
  set.seed(9L)
  draws <- rnorm(50L)
  expect_identical(unname(values[1L, 1L]), draws[1L])
  expect_equal(unname(values[2L, 1L]), 0.4 * draws[1L] + sqrt(1 - 0.16) * draws[2L],
               tolerance = 1e-14)

  # A singular but imperfect matrix (the third patch is the mean of two).
  base <- cbind(c(1, 0, 1 / sqrt(2)), c(0, 1, 1 / sqrt(2)))
  singular <- tcrossprod(base)
  set.seed(2L)
  mixed <- ar1_chain(env_ar1(cor = singular), 40L)
  expect_lt(max(abs(mixed[, 3L] - (mixed[, 1L] + mixed[, 2L]) / sqrt(2))), 1e-12)

  expect_error(env_ar1(phi = 1), "phi")
  expect_error(env_ar1(phi = -1.2), "phi")
  expect_error(env_ar1(sd = -1), "sd")
  expect_error(env_ar1(cor = matrix(c(1, 2, 2, 1), 2L)), "positive semi-definite")
  expect_error(env_ar1(cor = matrix(c(1, 0.5, 0.2, 1), 2L)), "symmetric")
  expect_error(env_ar1(sd = c(1, 2, 3), cor = diag(2L)), "one value per component")
  expect_error(env_ar1()(list(globals = list()), list(time = 0L), NULL), "environment_process")
  expect_error(
    env_ar1(sd = c(1, 1))(list(globals = list(z = 1)), list(time = 0L, variable = "z"), NULL),
    "lagged value"
  )
  # A supplied starting value conditions the first interval on it.
  set.seed(3L)
  conditioned <- env_ar1(phi = 0.5)(list(globals = list(z = 4)), list(variable = "z"), NULL)
  set.seed(3L)
  expect_identical(conditioned, 0.5 * 4 + sqrt(0.75) * rnorm(1L))
})

test_that("AR(1) deviations and lagged values follow patch names", {
  patches <- c("A", "B")
  for (rho in c(0.4, 1)) {
    correlation <- spatial_correlation(patches, rho)
    set.seed(86L)
    ordered <- ar1_chain(env_ar1(c(A = 1, B = 3), cor = correlation), 10L)
    set.seed(86L)
    reversed <- ar1_chain(env_ar1(c(B = 3, A = 1), cor = correlation), 10L)
    expect_identical(reversed, ordered)
    expect_identical(colnames(reversed), patches)
    if (rho == 1) expect_identical(reversed[, "B"], 3 * reversed[, "A"])
  }
  lagged <- list(globals = list(z = c(B = -4, A = 6)))
  lag <- env_ar1(0, phi = 0.5, cor = correlation)
  expect_identical(lag(lagged, list(variable = "z"), NULL), c(A = 3, B = -2))
  expect_error(env_ar1(c(C = 1, A = 1), cor = correlation), "sd names")
  dimnames(correlation) <- list(patches, rev(patches))
  expect_error(env_ar1(cor = correlation), "row and column names")
  dimnames(correlation) <- list(patches, NULL)
  expect_error(env_ar1(cor = correlation), "row and column names")
  dimnames(correlation) <- list(c("A", "A"), c("A", "A"))
  expect_error(env_ar1(cor = correlation), "unique")
  almost <- matrix(c(1, 1 + 1e-10, 1 + 1e-10, 1), 2L)
  expect_error(env_ar1(cor = almost), "positive semi-definite")
  set.seed(123L)
  rounded <- signif(stats::cor(matrix(stats::rnorm(12L), 3L, 4L)), 12L)
  diag(rounded) <- 1
  rounded <- 0.5 * (rounded + t(rounded))
  expect_true(is.function(env_ar1(cor = rounded)))
})

test_that("patch levels are supplied by a callback or interval-by-patch matrix", {
  state <- list(globals = list(anomaly = c(A = 1, B = -1)))
  context <- list(time = 1L, dt = 0.25)
  expect_error(env_trend(c(B = -1, A = 7)), "patch levels")
  series <- env_trend(c("1" = 3, "0" = 7))
  expect_identical(series(state, context, NULL), 3)
  matrix_level <- rbind(c(B = 31, A = 8), c(B = 32, A = 9))
  expect_identical(env_trend(matrix_level, "anomaly")(state, context, NULL), c(A = 10, B = 31))
  level <- function(time, dt, params) c(B = -2, A = time * dt + params$offset)
  climate <- environment_process(list(local = env_trend(level, "anomaly")),
                                 params = list(offset = 3))
  initial <- pva_state(adult_population(1L, 1L), globals = state$globals)
  realised <- execute_processes(initial, list(climate), time = 1L, dt = 0.25)
  expect_identical(realised$state$globals$local, c(A = 4.25, B = -3))
})

test_that("spatial correlations use equicorrelation or exponential distance decay", {
  patches <- c("lower", "upper", "ridge")
  distances <- as.matrix(stats::dist(stats::setNames(c(0, 2, 5), patches)))
  dimnames(distances) <- list(patches, patches)
  expect_equal(spatial_correlation(distances = distances, scale = 2), exp(-distances / 2))
  expect_equal(spatial_correlation(rev(patches), distances = distances, scale = 2),
               exp(-distances[rev(patches), rev(patches)] / 2))
  expect_error(spatial_correlation(c("X", "Y", "Z"), distances = distances, scale = 2),
               "match distance matrix names")
  expect_identical(spatial_correlation(distances = distances, scale = Inf),
                   spatial_correlation(patches, rho = 1))
  boundary <- spatial_correlation(patches, rho = -0.5)
  set.seed(37L)
  expect_lt(max(abs(rowSums(ar1_chain(env_ar1(cor = boundary), 5L)))), 1e-14)
  expect_error(spatial_correlation(patches, rho = -0.6), "rho")
  expect_error(spatial_correlation(patches, rho = 0, distances = distances), "either")
  expect_error(spatial_correlation(distances = distances, scale = 0), "scale")
  distances[1, 3] <- 1
  expect_error(spatial_correlation(distances = distances, scale = 2), "symmetric")
})

test_that("density multipliers return 1/growth at capacity; structured replacement depends on life-cycle entry", {
  pulse <- function(d) {
    life_table_metrics(c(1, 1, 0), c(0, 0, 4 * d),
                       timing = "post_breeding", plus_group = FALSE)
  }
  low_density <- pulse(1)
  expect_equal(low_density$lambda, 2)
  expect_equal(low_density$R0, 4)

  for (mult in list(beverton_holt_multiplier, ricker_multiplier)) {
    # Both multipliers equal 1 / growth at capacity
    expect_equal(mult(100, 100, low_density$lambda), 1 / low_density$lambda)
    expect_equal(mult(100, 100, low_density$R0), 1 / low_density$R0)

    # Feeding per-interval lambda to uniform fertility leaves lambda(K) = sqrt(2) > 1
    at_lambda <- pulse(mult(100, 100, low_density$lambda))
    expect_equal(at_lambda$lambda, sqrt(2))
    expect_equal(at_lambda$R0, 2)

    # Feeding annualised lambda when generation time < 1 year (e.g. quarterly dt = 1/4) over-compensates
    annual_quarterly <- low_density$lambda^4
    expect_equal(pulse(mult(100, 100, annual_quarterly))$lambda, 0.5)

    # Feeding lifetime R0 achieves exact replacement at capacity
    at_R0 <- pulse(mult(100, 100, low_density$R0))
    expect_equal(at_R0$lambda, 1)
    expect_equal(at_R0$R0, 1)

    # Single-class iteroparous life cycle with adult survival carryover also needs R0, not lambda
    itero <- function(d) life_table_metrics(0.5, 3 * d, timing = "post_breeding", plus_group = TRUE)
    itero_low <- itero(1)  # lambda = 2, R0 = 3
    expect_equal(itero_low$lambda, 2)
    expect_equal(itero_low$R0, 3)
    expect_equal(itero(mult(100, 100, itero_low$lambda))$lambda, 1.25)
    expect_equal(itero(mult(100, 100, itero_low$R0))$lambda, 1)

    # Applying the same multiplier across two pre-breeding survival transitions squares its effect
    two_step <- function(d) {
      life_table_metrics(c(d, d, 0), c(0, 0, 4),
                         timing = "post_breeding", plus_group = FALSE)
    }
    expect_equal(two_step(mult(100, 100, low_density$R0))$R0, 1 / low_density$R0)
    expect_equal(two_step(mult(100, 100, sqrt(low_density$R0)))$lambda, 1)
  }
})
