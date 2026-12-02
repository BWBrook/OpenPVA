test_that("categorical litters and newborn sex preserve constant draws and follow maternal rates", {
  pop <- pva_population(c("F", "M", "F"), age = c(1L, 3L, 4L))
  mothers <- rep(c(3L, 1L, 1L), 20L)
  sizes <- c(0L, 2L, 4L)
  probability <- c(0.2, 0.3, 0.5)
  set.seed(450L)
  expected <- sizes[sample.int(3L, length(mothers), replace = TRUE, prob = probability)]
  expected_sex <- ifelse(stats::runif(length(mothers)) < 0.42, "F", "M")
  after <- .Random.seed
  for (p in list(probability, function(...) probability)) {
    set.seed(450L)
    expect_identical(litter_categorical(sizes, p)(mothers, pop, NULL, NULL, NULL), expected)
    expect_identical(offspring_sex_bernoulli(0.42)(mothers, pop, NULL, NULL, NULL), expected_sex)
    expect_identical(.Random.seed, after)
  }

  state <- pva_state(pop, globals = list(female = 0.65))
  conditional <- function(pop, state, context, params) {
    cbind(as.numeric(pop$age == 1L), as.numeric(pop$age == 3L), as.numeric(pop$age == 4L))
  }
  expect_identical(litter_categorical(sizes, conditional)(mothers, pop, state, NULL, NULL),
                   c(4L, 0L, 0L)[rep(1:3, 20L)])
  sex <- offspring_sex_bernoulli(function(pop, state, context, params) {
    ifelse(pop$age == context$age, state$globals$female, params$other)
  })
  set.seed(81L)
  reference <- ifelse(stats::runif(length(mothers)) < c(0.1, 0, 0.65)[mothers], "F", "M")
  set.seed(81L)
  expect_identical(sex(mothers, pop, state, list(age = 4L), list(other = 0.1)), reference)
  expect_error(litter_categorical(sizes, function(...) matrix(1, 2, 3))(
    mothers, pop, state, NULL, NULL), "match")
  expect_error(litter_categorical(sizes, function(...) matrix(0, 3, 3))(
    mothers, pop, state, NULL, NULL), "sum to 1")
  expect_error(offspring_sex_bernoulli(function(...) NaN)(mothers, pop, state, NULL, NULL),
               "female_probability")
})

test_that("normal-to-beta transform preserves both moments and Gaussian copula ranks", {
  sigma <- 0.07
  for (mu in c(0.05, 0.5, 0.95)) {
    rate <- function(z) qbeta_norm(z, mu, sigma)
    moment <- stats::integrate(function(z) stats::dnorm(z) * rate(z),
                               -Inf, Inf, rel.tol = 1e-12)$value
    variance <- stats::integrate(function(z) stats::dnorm(z) * (rate(z) - mu)^2,
                                 -Inf, Inf, rel.tol = 1e-12)$value
    expect_lt(abs(moment - mu), 1e-10)
    expect_lt(abs(sqrt(variance) - sigma), 1e-10)
    expect_error(qbeta_norm(0, mu, sqrt(mu * (1 - mu))), "too large")
  }
  expect_error(qbeta_norm(1, 0.9, 0.4), "too large")
  expect_error(qbeta_norm(c(-1, 0, 1), c(0.2, 0.5), 0.01), "length")
  expect_identical(qbeta_norm(c(-Inf, Inf), 0.5, 0.1), c(0, 1))
  boundary <- sqrt(0.95 * 0.05)
  expect_error(beta_shapes(0.95, boundary), "too large")
  expect_error(qbeta_norm(1, 0.95, boundary), "too large")
  expect_gt(beta_shapes(0.95, boundary * (1 - 1e-10))$shape2, 0)
  expect_equal(qbeta_norm(c(-40, 40), 0.5, 0.01),
               c(1 - 0.8438410024043705, 0.8438410024043705), tolerance = 1e-12)
  expect_equal(qbeta_norm(40, c(0.5, 0.9), 0.01),
               c(qbeta_norm(40, 0.5, 0.01), qbeta_norm(40, 0.9, 0.01)))

  rho <- 0.6
  draw <- env_ar1(cor = matrix(c(1, rho, rho, 1), 2L))
  set.seed(20261130L)
  normals <- replicate(12000L, draw(list(globals = list()), list(variable = "weather"), NULL))
  x <- qbeta_norm(normals[1L, ], 0.05, sigma)
  y <- qbeta_norm(normals[2L, ], 0.95, sigma)
  theoretical <- 6 / pi * asin(rho / 2)
  batches <- split(seq_along(x), rep(seq_len(40L), each = 300L))
  correlations <- vapply(batches, function(i) stats::cor(x[i], y[i], method = "spearman"),
                         numeric(1))
  mcse <- stats::sd(correlations) / sqrt(length(batches))
  expect_lt(abs(stats::cor(x, y, method = "spearman") - theoretical), mcse)
})

test_that("both census matrices satisfy cohort renewal, replacement and eigenvector identities", {
  s <- c(0.5, 0.8, 0.75, 0)
  b <- c(0, 0.3, 1.4, 2.2)
  births <- c(0.5 * 0.3, 0.4 * 1.4, 0.3 * 2.2)
  post <- rbind(c(0.15, 1.12, 1.65, 0), c(0.5, 0, 0, 0),
                c(0, 0.8, 0, 0), c(0, 0, 0.75, 0))
  pre <- rbind(c(0.15, 0.7, 1.1), c(0.8, 0, 0), c(0, 0.75, 0))
  for (timing in c("post_breeding", "pre_breeding")) {
    life <- life_table_metrics(s, b, timing)
    expect_equal(unname(life$matrix), if (timing == "post_breeding") post else pre)
    expect_lt(abs(sum(births / life$lambda^(1:3)) - 1), 1e-12)
    expect_equal(life$R0, sum(births))
    expect_equal(life$generation_time, sum(1:3 * births / life$lambda^(1:3)))
    expect_equal(life$cohort_generation_time, sum(1:3 * births) / sum(births))
    expect_equal(life$r, log(life$lambda))
    expect_equal(sum(life$stable_age), 1)
    expect_equal(sum(life$stable_age * life$reproductive_value), 1)
    expect_lt(max(abs(drop(life$matrix %*% life$stable_age) - life$lambda * life$stable_age)),
              1e-12)
    expect_lt(max(abs(drop(life$reproductive_value %*% life$matrix) -
                        life$lambda * life$reproductive_value)), 1e-12)
    for (scale in c(0.7, 1, 1.3)) {
      replacement <- life_table_metrics(s, b * scale / sum(births), timing)
      expect_lt(abs(replacement$R0 - scale), 1e-12)
      if (scale == 1) {
        expect_lt(abs(replacement$lambda - 1), 1e-12)
        expect_equal(replacement$generation_time, replacement$cohort_generation_time)
      } else {
        expect_equal(sign(replacement$lambda - 1), sign(scale - 1))
      }
    }

    plus <- life_table_metrics(s[1:3], b[1:3], timing)
    terminal <- births[2L] / (1 - 0.75)
    expect_equal(plus$R0, births[1L] + terminal)
    expect_equal(plus$cohort_generation_time,
                 (births[1L] + (2 + 0.75 / 0.25) * terminal) / plus$R0)
    ages <- 1:200
    cohort_births <- c(births[1L], births[2L] * 0.75^(ages[-1L] - 2L))
    expect_equal(plus$generation_time, sum(ages * cohort_births / plus$lambda^ages))
    expect_lt(abs(births[1L] / plus$lambda +
                    births[2L] / plus$lambda^2 / (1 - 0.75 / plus$lambda) - 1), 1e-12)
    single <- life_table_metrics(0.8, 0.4, timing)
    expect_equal(c(single$lambda, single$R0, single$generation_time, single$cohort_generation_time),
                 c(1.12, 1.6, 3.5, 5))
    semelparous <- life_table_metrics(0.8, 0.4, timing, plus_group = FALSE)
    expect_equal(c(semelparous$lambda, semelparous$R0, semelparous$generation_time),
                 c(0.32, 0.32, 1))
    finite <- life_table_metrics(c(s[1:3], 1), b, timing, plus_group = FALSE)
    expect_equal(finite, life)
    senescent <- life_table_metrics(c(0.5, 0.6, 0.95), c(0, 1, 0), timing)
    expect_equal(c(senescent$lambda, senescent$cohort_generation_time), c(0.95, 1))
    expect_identical(senescent$generation_time, NA_real_)
  }
  infertile <- life_table_metrics(c(0.7, 0), c(0, 0))
  expect_identical(c(infertile$lambda, infertile$r, infertile$R0), c(0, -Inf, 0))
  expect_true(is.na(infertile$generation_time) && all(is.na(infertile$stable_age)))
  expect_error(life_table_metrics(c(0.7, 1), c(0, 1)), "terminal survival")
  expect_error(life_table_metrics(c(0.7, 0), c(0.01, 1)), "age 0")
  expect_error(life_table_metrics(c(0.7, 0), c(0, 1), plus_group = NA), "plus_group")
})

test_that("female cohort projections match stochastic pre- and post-breeding censuses", {
  survival <- c(0.5, 0.8, 0.75, 0)
  fecundity <- c(0, 0.3, 1.4, 2.2)
  survive <- survival_process(function(pop, state, context, params) survival[pop$age + 1L])
  breed <- reproduction_process(1, litter_poisson(function(pop, state, context, params) {
    fecundity[pop$age + 1L]
  }), offspring_sex_bernoulli(1))
  for (timing in c("post_breeding", "pre_breeding")) {
    life <- life_table_metrics(survival, fecundity, timing)
    post <- timing == "post_breeding"
    processes <- if (post) list(survive, age_process(), breed) else list(breed, survive, age_process())
    ages <- if (post) 0:3 else 1:3
    n <- c(13L, 19L, 11L, 7L)[ages + 1L]
    initial <- pva_population(rep("F", sum(n)), rep(ages, n))
    spec <- scenario_spec(timing, 240L, 3L, function() initial,
                          c(processes, list(census_process())), seed = 20261130L)
    result <- run_scenario(spec, keep = "census")
    observed <- summarise_trajectory(result)
    expected <- numeric(3L)
    for (i in seq_along(expected)) {
      n <- life$matrix %*% n
      expected[i] <- sum(n)
    }
    expect_lt(max(abs(observed$mean - expected) / observed$mcse), 3)
  }
})

test_that("EMA uses the minimum of each selected path including absorbing extinction", {
  n <- rbind(c(1, 5, 2, 7), c(7, 3, 0, 0), c(3, 6, 4, 5))
  census <- data.frame(run = rep(1:3, each = 4L), time = rep(c(0L, 0:2), 3L),
                       phase = rep(c("initial", rep("interval", 3L)), 3L),
                       process_name = "counts", n_alive = as.vector(t(n)))
  for (initial in c(FALSE, TRUE)) {
    out <- summarise_pva(census, include_initial = initial)
    minima <- if (initial) c(1, 0, 3) else c(2, 0, 4)
    expect_equal(out$ema, mean(minima))
    expect_equal(out$ema_mcse, stats::sd(minima) / sqrt(3))
  }
  single <- summarise_pva(census[census$run == 1L, ])
  expect_identical(single$ema, 1)
  expect_true(is.na(single$ema_mcse))

  spec <- scenario_spec("absorbing", 80L, 4L, function() pva_population(c("F", "F"), 1L),
                        list(survival_process(0.6),
                             reproduction_process(1, litter_poisson(0.65), offspring_sex_bernoulli(1)),
                             census_process()), seed = 17L)
  run <- run_scenario(spec, keep = "census")
  paths <- split(run$census$n_alive, run$census$run)
  minima <- vapply(paths, min, numeric(1))
  expect_true(any(minima == 0))
  expect_true(all(vapply(paths[minima == 0], function(z) all(z[match(0, z):length(z)] == 0),
                         logical(1))))
  expect_true(any(minima < vapply(paths, function(z) z[length(z)], numeric(1))))
  out <- summarise_pva(run)
  expect_equal(out$ema, mean(minima))
  expect_equal(out$ema_mcse, stats::sd(minima) / sqrt(length(minima)))
})
