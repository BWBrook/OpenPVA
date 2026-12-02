test_that("all four weighted count constructors use the exact successive urn", {
  urn <- function(w, k) {
    flags <- 2^(seq_along(w) - 1L)
    mass <- c(1, numeric(2^length(w) - 1L))
    for (step in seq_len(k)) {
      next_mass <- numeric(length(mass))
      for (i in which(mass > 0)) {
        free <- bitwAnd(i - 1L, flags) == 0L & w > 0
        dest <- i + flags[free]
        next_mass[dest] <- next_mass[dest] + mass[i] * w[free] / sum(w[free])
      }
      mass <- next_mass
    }
    mass
  }
  trials <- 20000L
  w <- c(0, 1, 2, 3, 5, 8)
  flags <- 2^(seq_along(w) - 1L)
  pick <- OpenPVA:::.pick_rows
  state <- pva_state(adult_population(3L, 3L, w = w, patch_id = "a", treated = FALSE))
  weights <- function(pop, ...) pop$w
  for (k in 2:3) {
    set.seed(700L + k)
    masks <- replicate(trials, sum(flags[pick(seq_along(w), k, "random", w)]))
    model <- urn(w, k)
    counts <- tabulate(masks + 1L, nbins = length(model))
    possible <- model > 0
    expect_equal(sum(model), 1)
    expect_true(all(counts[!possible] == 0L))
    chisq <- sum((counts[possible] - trials * model[possible])^2 / (trials * model[possible]))
    expect_gt(stats::pchisq(chisq, sum(possible) - 1L, lower.tail = FALSE), 0.001)
    included <- outer(seq_along(model) - 1L, flags, bitwAnd) != 0
    pi <- as.vector(crossprod(model, included))
    inclusion <- as.vector(crossprod(counts / trials, included))
    expect_true(all(abs(inclusion - pi) <= 3 * sqrt(pi * (1 - pi) / trials)))

    # Replay enough of the same stream through each constructor to see
    # every reachable subset. The 20,000-draw oracle above uses the picker directly.
    prefix <- seq_len(max(match(which(possible) - 1L, masks)))
    lost <- function(pop) !pop$alive
    cases <- list(
      list(removal_process(k, weights = weights), lost),
      list(ceiling_process(length(w) - k, weights = weights), lost),
      list(dispersal_process(function(rows, ...) rep("b", length(rows)),
                             c("a", "b"), count = k, weights = weights),
           function(pop) pop$patch_id == "b"),
      list(assign_process("treated", TRUE, count = k, weights = weights), function(pop) pop$treated)
    )
    for (case in cases) {
      set.seed(700L + k)
      observed <- vapply(prefix, function(i) {
        out <- case[[1L]]$run(state, list(), case[[1L]]$params)
        sum(flags[case[[2L]](out$state$population)])
      }, numeric(1))
      expect_identical(observed, masks[prefix])
    }
  }

  set.seed(20261201L)
  marked <- replicate(trials, sum(pick(1:6, 3L, "random", rep(1, 6L)) <= 2L))
  expected <- stats::dhyper(0:2, 2, 4, 3)
  frequency <- tabulate(marked + 1L, nbins = 3L) / trials
  expect_true(all(abs(frequency - expected) <= 3 * sqrt(expected * (1 - expected) / trials)))
})

test_that("a quota exhausting the urn still gives callbacks the weighted draw order", {
  state <- pva_state(pva_population(rep("F", 3), 1L, capture_order = 0L))
  mark <- assign_process("capture_order", function(rows, ...) seq_along(rows), count = 3L,
                         weights = function(...) c(1, 0, 3))
  set.seed(905L)
  first <- replicate(4000L, OpenPVA:::.pick_rows(1:3, 3L, "random", c(1, 0, 3))[1L])
  expect_lt(abs(mean(first == 3L) - 0.75), 3 * sqrt(0.75 * 0.25 / length(first)))
  set.seed(501L)
  expected <- OpenPVA:::.pick_rows(1:3, 3L, "random", c(1, 0, 3))
  set.seed(501L)
  out <- execute_processes(state, list(mark))
  expect_identical(out$state$population$capture_order[expected], 1:2)
  expect_equal(out$events$value, c(2, 1))
})

test_that("weighted counts reconcile and the original uniform draws are preserved", {
  state <- pva_state(adult_population(3L, 3L))
  chosen <- function(process) execute_processes(state, list(process))
  w <- function(pop, state, context, params) params$w
  params <- list(w = c(0, 1, 0, 2, 0, 0))
  loss <- chosen(removal_process(5L, weights = w, params = params))
  expect_identical(loss$state$population$id, c(1L, 3L, 5L, 6L))
  expect_identical(loss$events$value, c(2, 3))
  cap <- chosen(ceiling_process(1L, weights = w, params = params))
  expect_identical(cap$state$population$id, loss$state$population$id)
  expect_identical(cap$events$value, c(2, 3))
  expect_identical(chosen(ceiling_process(0, weights = function(...) 0))$events$value, c(0, 6))
  expect_identical(chosen(removal_process(2, weights = function(...) 0))$events$value, c(0, 2))
  for (bad in list(-1, Inf, NA_real_, NaN, c(1, 2))) {
    expect_error(chosen(removal_process(1L, weights = function(...) bad)), "weights")
  }
  dominant <- c(1e-300, 1e300, 1, 1, 1, 1)
  set.seed(719L)
  weighted <- chosen(removal_process(1L, weights = function(...) dominant))
  expect_identical(weighted$state$population$id, (1:6)[-2L])
  expect_error(removal_process(probability = 1, weights = w), "count")
  expect_error(removal_process(1, order = "id", weights = w), "random order")

  for (p in list(removal_process(2L, weights = NULL), ceiling_process(4L, weights = NULL))) {
    set.seed(731L)
    expected <- (1:6)[-sample.int(6L, 2L)]
    seed_after <- .Random.seed
    set.seed(731L)
    expect_identical(chosen(p)$state$population$id, expected)
    expect_identical(.Random.seed, seed_after)
  }
})

test_that("assignments preserve column types, shortfalls and individual accounting", {
  state <- pva_state(adult_population(3L, 2L, expires = NA_integer_, origin_tag = "local"))
  process <- assign_process("expires", function(rows, pop, state, context, params) {
    pop$age[rows] + params$duration
  }, count = 3L, weights = function(pop, ...) as.numeric(pop$id %in% c(2L, 5L)),
  params = list(duration = 4L))
  out <- execute_processes(state, list(process))
  expect_identical(out$state$population$expires, c(NA, 6L, NA, NA, 6L))
  expect_identical(out$events$event_type, c("assigned", "assigned_shortfall"))
  expect_identical(out$events$label, c("expires", "expires"))
  expect_identical(out$events$value, c(2, 1))
  expect_identical(out$accounting$n_before, out$accounting$n_after)

  mark <- assign_process("origin_tag", "release", select = function(pop, ...) pop$sex == "M")
  out <- execute_processes(out$state, list(mark))
  expect_identical(out$state$population$origin_tag, c(rep("local", 3L), rep("release", 2L)))
  expect_equal(out$events$value, 2)
  for (field in OpenPVA:::.reserved_fields) {
    expect_error(assign_process(field, NA, count = 1), "user-defined")
  }
  mark <- assign_process("expires", 1, count = 7L, event = "contraception")
  marked <- execute_processes(state, list(mark))
  expect_identical(marked$state$population$expires, rep(1L, 5L))
  expect_identical(marked$events$event_type, c("contraception", "contraception_shortfall"))
  expect_identical(marked$events$value, c(5, 2))
  clear <- assign_process("expires", NA, select = function(pop, ...) pop$sex == "M")
  expect_identical(execute_processes(marked$state, list(clear))$state$population$expires,
                   c(1L, 1L, 1L, NA, NA))
  for (invalid in list(2.5, Inf, NaN, 2^31)) {
    expect_error(execute_processes(state, list(assign_process("expires", invalid, count = 1))),
                 "whole numbers")
  }
  expect_error(assign_process("expires", NA, count = 1, event = "birth"), "accounting")
})

test_that("contraception multiplies the deterministic birth expectation by the untreated fraction", {
  female <- c(12L, 8L)
  breeding <- c(0.55, 0.85)
  litter <- c(1L, 2L)
  treated <- 7L
  init <- function() pva_population(rep("F", sum(female)), rep(1:2, female), sterile = FALSE)
  processes <- list(
    assign_process("sterile", TRUE, count = treated, eligible = function(pop, ...) pop$sex == "F"),
    reproduction_process(function(pop, ...) (!pop$sterile) * breeding[pop$age],
                         function(mothers, pop, ...) litter[pop$age[mothers]],
                         offspring_sex_bernoulli(1), inherit = "sterile",
                         requires = c("population.sterile", "population.age"))
  )
  result <- run_scenario(scenario_spec("contraception", 500L, 1L, init, processes, seed = 1832L),
                         keep = "events")
  obs <- result$events$value[result$events$event_type == "birth"]
  leslie <- rbind(breeding * litter, c(1, 1))
  expected <- (1 - treated / sum(female)) * (leslie %*% female)[1L]
  expect_lt(abs(mean(obs) - expected), 3 * stats::sd(obs) / sqrt(length(obs)))
  mark <- assign_process("sterile", TRUE, probability = function(pop, ...) as.numeric(pop$age == 2L))
  expect_identical(execute_processes(pva_state(init()), list(mark))$state$population$sterile,
                   rep(c(FALSE, TRUE), female))
})

test_that("count translocation reconstructs every patch stock and every directed flow", {
  patches <- c("a", "b", "c")
  origin <- rep(patches, c(3L, 3L, 2L))
  state <- pva_state(adult_population(4L, 4L, patch_id = origin))
  dest <- c("b", "a", "c", "b", "a", "b", "c", "c")
  move <- dispersal_process(function(rows, ...) dest[rows], patches, count = 6L,
                            weights = function(pop, ...) as.numeric(pop$id %% 2L == 1L))
  result <- execute_processes(state, list(move))
  pop <- result$state$population
  expect_identical(pop$id, state$population$id)
  expect_identical(pop$patch_id, dest)
  e <- result$events
  expect_identical(e$value[match(c("dispersal", "dispersal_shortfall"), e$event_type)], c(3, 3))
  flow <- e[e$event_type == "patch_transition", ]
  observed <- matrix(0, 3L, 3L, dimnames = list(patches, patches))
  observed[cbind(match(flow$origin_patch_id, patches), match(flow$destination_patch_id, patches))] <-
    flow$value
  selected <- c(1L, 3L, 5L, 7L)
  expected <- table(factor(origin[selected], levels = patches), factor(dest[selected], levels = patches))
  expect_equal(as.numeric(observed), as.numeric(expected))
  expect_equal(as.numeric(patch_counts(state$population, patches) + colSums(observed) - rowSums(observed)),
               as.numeric(patch_counts(pop, patches)))
  expect_identical(result$accounting$n_after, result$accounting$n_before)
  none <- dispersal_process(function(...) stop("no destinations expected"), patches,
                            count = 3L, weights = function(...) 0)
  expect_equal(execute_processes(state, list(none))$events$value, c(0, 3))
})

test_that("unlimited weighted mating has multinomial sire counts", {
  dams <- 6000L
  state <- pva_state(adult_population(dams, 4L, mate_id = NA_integer_))
  w <- c(0, 1, 2, 4)
  mating <- mating_process(weights = function(pop, ...) c(numeric(dams), w))
  set.seed(260612L)
  result <- execute_processes(state, list(mating))
  ids <- result$state$population$mate_id
  observed <- tabulate(ids[seq_len(dams)] - dams, nbins = 4L)
  expected <- dams * w[-1L] / sum(w)
  expect_identical(observed[1L], 0L)
  expect_identical(sum(observed), dams)
  expect_true(all(is.na(tail(ids, 4L))))
  chisq <- sum((observed[-1L] - expected)^2 / expected)
  expect_lt(chisq, stats::qchisq(0.9973, 2))
  expect_equal(result$events$value, c(dams, 0))
})

test_that("finite male capacity, groups and seasonal schedules constrain stored mate IDs", {
  state <- pva_state(adult_population(12L, 5L, mate_id = NA_integer_,
                                     patch_id = c(rep(1:2, c(8L, 4L)), rep(1:2, c(2L, 3L)))))
  pop <- state$population
  mating <- mating_process(male_capacity = 2L, by = "patch_id", when = 0L)
  set.seed(201L)
  out <- execute_processes(state, list(mating))
  mates <- out$state$population$mate_id
  paired <- which(!is.na(mates))
  expect_true(all(pop$sex[paired] == "F" & pop$sex[mates[paired]] == "M"))
  expect_identical(pop$patch_id[paired], pop$patch_id[mates[paired]])
  expect_lte(max(tabulate(mates[paired], length(mates))), 2L)
  expect_identical(tabulate(pop$patch_id[paired], nbins = 2L), c(4L, 4L))
  expect_identical(out$events$event_type, c("mated_females", "unmated_females"))
  expect_equal(out$events$value, c(8, 4))
  skipped <- execute_processes(out$state, list(mating), time = 1L)
  expect_identical(skipped$state$population$mate_id, mates)
  expect_equal(skipped$events$value, c(0, 0))
  clear <- mating_process(male_capacity = function(...) 0L, when = function(...) TRUE)
  expect_true(all(is.na(execute_processes(skipped$state, list(clear))$state$population$mate_id)))
  weighted <- mating_process(male_capacity = 2L, by = "patch_id",
                             weights = function(pop, ...) as.numeric(pop$id %% 2L == 0L))
  limited <- execute_processes(state, list(weighted))$state$population$mate_id
  positive <- pop$id[pop$sex == "M" & pop$id %% 2L == 0L]
  expect_equal(tabulate(match(limited, positive), length(positive)), c(2L, 2L))
  expect_true(all(stats::na.omit(limited) %in% positive))
  expect_error(mating_process(male_capacity = 0.5), "male_capacity")
  expect_error(execute_processes(state, list(mating_process(weights = function(...) Inf))), "weights")
})

test_that("finite-capacity matings follow the exact successive sire probabilities", {
  weights <- c(1, 2, 5)
  males <- seq_along(weights)
  draw <- OpenPVA:::.draw_sires
  trials <- 8000L
  set.seed(4L)
  for (capacity in 1:2) {
    n <- capacity + 1L
    sequences <- as.matrix(expand.grid(rep(list(males), n)))
    law <- apply(sequences, 1L, function(sires) {
      remaining <- rep.int(capacity, length(males))
      p <- 1
      for (sire in sires) {
        if (!remaining[sire]) return(0)
        p <- p * weights[sire] / sum(weights[remaining > 0])
        remaining[sire] <- remaining[sire] - 1L
      }
      p
    })
    expect_equal(sum(law), 1)
    counts <- replicate(trials, draw(males, n, capacity, weights))
    keys <- 1L + colSums((counts - 1L) * length(males)^(seq_len(n) - 1L))
    observed <- tabulate(keys, length(law))
    possible <- law > 0
    expect_true(all(observed[!possible] == 0L))
    chi <- sum((observed[possible] - trials * law[possible])^2 / (trials * law[possible]))
    expect_gt(stats::pchisq(chi, sum(possible) - 1L, lower.tail = FALSE), 0.001)
    for (i in males) {
      sired <- colSums(counts == i)
      expected <- sum(law * rowSums(sequences == i))
      expect_lt(abs(mean(sired) - expected), 3 * stats::sd(sired) / sqrt(trials))
    }
  }
})

test_that("capped sire races handle extreme weights and bound the arrival allocation", {
  draw <- OpenPVA:::.draw_sires
  for (weights in list(c(1, 2, 5), c(1, 2, 5) * 1e-310, c(1, 2, 5) * 2e307)) {
    set.seed(460L)
    observed <- replicate(40L, draw(1:3, 3L, 2L, weights))
    set.seed(460L)
    expect_identical(observed, replicate(40L, draw(1:3, 3L, 2L, c(1, 2, 5))))
  }
  set.seed(101L)
  mixed <- replicate(1500L, draw(1:3, 3L, 2L, c(1e308, 1e-310, 9e-310)))
  expect_true(all(mixed[1:2, ] == 1L))
  expect_lt(abs(mean(mixed[3L, ] == 3L) - 0.9), 3 * sqrt(0.9 * 0.1 / ncol(mixed)))

  # One million possible arrivals exceed the 65,536-slot bound. Compare the
  # actual draws and final RNG state with sequential rescaling after saturation.
  males <- seq_len(10000L)
  weights <- c(1e308, rep(1e-310, length(males) - 2L), 1e-306)
  set.seed(824L)
  observed <- draw(males, 101L, 100L, weights)
  after <- .Random.seed
  set.seed(824L)
  dominant <- replicate(100L, sample.int(length(males), 1L, prob = weights / max(weights)))
  remaining <- weights[-1L]
  last <- males[-1L][sample.int(length(remaining), 1L, prob = remaining / max(remaining))]
  expect_identical(observed, c(dominant, last))
  expect_identical(after, .Random.seed)
})

test_that("staggered matings preserve ineligible dams and count only this occasion", {
  state <- pva_state(adult_population(3L, 2L, mate_id = c(4L, 5L, 4L, NA, NA)))
  eligible <- function(pop, ...) pop$id %in% c(1L, 2L, 5L)
  retain <- mating_process(eligible, male_capacity = 1L, clear = FALSE)
  set.seed(503L)
  out <- execute_processes(state, list(retain))
  expect_identical(out$state$population$mate_id[3L], 4L)
  expect_equal(sum(out$state$population$mate_id[1:2] == 5L, na.rm = TRUE), 1L)
  expect_equal(sum(is.na(out$state$population$mate_id[1:2])), 1L)
  expect_identical(out$events$value, c(1, 1))
  clear <- mating_process(eligible, male_capacity = 1L)
  expect_true(is.na(execute_processes(state, list(clear))$state$population$mate_id[3L]))
  expect_error(mating_process(clear = NA), "clear")
  expect_error(execute_processes(state, list(mating_process(male_capacity = function(...) 1.5))),
               "male_capacity")
  for (field in OpenPVA:::.reserved_fields) expect_error(mating_process(field = field), "user-defined")
})
