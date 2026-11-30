eligible_ids <- function(pop, state, context, params) pop$id %in% params$ids

test_that("exact kinship and mean kinship match an independent tabular pedigree in every store", {
  for (seed in 1:4) {
    pedigree <- random_pedigree(seed)
    expected <- tabular_kinship(pedigree)
    for (limit in c(2000L, 1L, 3L)) {
      state <- pedigree_state(pedigree, limit)
      expect_lt(max(abs(kinship_matrix(state) - expected)), 1e-13)
      expect_lt(max(abs(mean_kinship(state) - rowMeans(expected))), 1e-13)
      expect_lt(max(abs(mean_kinship(state, c(7L, 3L)) - rowMeans(expected)[c(7L, 3L)])), 1e-13)
      block <- kinship_matrix(state, 5:9, against = c(2L, 12:18))
      expect_lt(max(abs(block - expected[5:9, c(2L, 12:18)])), 1e-13)
      expect_identical(block, t(kinship_matrix(state, c(2L, 12:18), 5:9)))
      summary <- summarise_pedigree(state)
      expect_equal(summary$founder_genome_equivalents, 1 / (2 * mean(expected)), tolerance = 1e-13)
    }
    # The pedigrees are related and inbred, so the oracle has something to find.
    expect_gt(max(2 * diag(expected) - 1), 0.1)
  }
  expect_error(mean_kinship(pva_state(adult_population())), "not enabled")
  expect_error(mean_kinship(pedigree_state(random_pedigree(1L)), 99L), "living")
  expect_identical(dim(kinship_matrix(state, c(7L, 1L), integer())), c(2L, 0L))
  expect_error(kinship_matrix(state, 3L, c(2L, 2L)), "distinct living")
  expect_error(kinship_matrix(state, 3L, 99L), "living")
})

test_that("N unrelated founders have exactly N founder genome equivalents", {
  for (n in c(2L, 7L, 30L, 49L)) {
    for (limit in c(2000L, 1L)) {
      state <- pva_state(pva_population(rep(c("F", "M"), length.out = n), 1L),
                         pedigree = TRUE, max_dense_kinship = limit)
      expect_identical(summarise_pedigree(state)$founder_genome_equivalents, as.numeric(n))
      expect_identical(mean_kinship(state), rep(1 / (2 * n), n))
    }
  }
  empty <- pva_state(pva_population(character(), integer()), pedigree = TRUE)
  expect_true(is.na(summarise_pedigree(empty)$founder_genome_equivalents))
})

test_that("the assignment solver is optimal against exhaustive enumeration", {
  set.seed(90210L)
  for (case in 1:45) {
    rows <- sample.int(7L, 1L)
    cols <- sample.int(7L, 1L)
    score <- matrix(sample(0:6, rows * cols, replace = TRUE), rows, cols)
    score[runif(rows * cols) < c(0, 0.3, 0.7)[1L + case %% 3L]] <- Inf
    capacity <- sample(0:8, 1L)
    pairs <- OpenPVA:::.min_kinship_pairs(score, capacity)
    best <- exhaustive_matching(score, capacity)
    expect_identical(anyDuplicated(pairs[, 1L]), 0L)
    expect_identical(anyDuplicated(pairs[, 2L]), 0L)
    expect_true(all(is.finite(score[pairs])))
    expect_identical(as.numeric(nrow(pairs)), best[["pairs"]])
    expect_identical(sum(score[pairs]), best[["cost"]])
    if (rows <= 4L && cols <= 4L) {
      expect_identical(enumerated_matching(score, capacity), best)
    }
  }
})

test_that("kinship pairing is the exhaustive optimum on related, inbred pedigrees", {
  cases <- data.frame(
    seed = c(11:16, 11:16, 11:14),
    capacity = c(2, 5, Inf, 2, 5, Inf, Inf, 2, 5, Inf, 3, 1, 4, Inf, 3, 0),
    max_kinship = c(0.1, 0.3, Inf, 0.3, Inf, 0.1, 0.3, Inf, 0.1, 0, 0.05, 0.2, 0.15, 0.25, Inf, Inf)
  )
  set.seed(4L)
  bound <- 0
  for (row in seq_len(nrow(cases))) {
    case <- cases[row, ]
    pedigree <- random_pedigree(case$seed)
    kinship <- tabular_kinship(pedigree)
    females <- which(pedigree$sex == "F")
    males <- which(pedigree$sex == "M")
    females <- sort(females[sample.int(length(females), min(length(females), sample(3:7, 1L)))])
    males <- sort(males[sample.int(length(males), min(length(males), sample(3:7, 1L)))])
    score <- kinship_grid(kinship[females, males, drop = FALSE])
    score[score > kinship_grid(case$max_kinship)] <- Inf
    best <- exhaustive_matching(score, case$capacity)
    for (limit in c(2000L, 1L, 3L)) {
      pairing <- pairing_process(eligible_ids, capacity = case$capacity, priority = "kinship",
                                 max_kinship = case$max_kinship,
                                 params = list(ids = c(females, males)))
      out <- execute_processes(pedigree_state(pedigree, limit), list(pairing))
      mate <- out$state$population$mate_id
      paired <- females[!is.na(mate[females])]
      # Pairs are mutual, within the eligible sets, and admissible.
      expect_identical(mate[mate[paired]], paired)
      expect_true(all(mate[paired] %in% males))
      expect_true(all(is.na(mate[-c(paired, mate[paired])])))
      cost <- sum(score[cbind(match(paired, females), match(mate[paired], males))])
      expect_true(is.finite(cost))
      expect_identical(as.numeric(length(paired)), best[["pairs"]])
      expect_identical(cost, best[["cost"]])
      expect_identical(out$events$value[out$events$event_type == "pairs_formed"],
                       best[["pairs"]])
    }
    bound <- max(bound, best[["pairs"]])
  }
  # The cases include binding limits and unconstrained ones.
  expect_gt(bound, 3)
  expect_error(pairing_process(always, max_kinship = 0.1), "kinship")
  expect_error(pairing_process(always, priority = "kinship", max_kinship = -1), "max_kinship")
  expect_error(
    execute_processes(pva_state(adult_population(mate_id = NA_integer_)),
                      list(pairing_process(always, priority = "kinship"))),
    "pedigree = TRUE"
  )
})

test_that("mate_min_kinship gives every female a least-related admissible male", {
  for (seed in 21:24) {
    pedigree <- random_pedigree(seed)
    kinship <- kinship_grid(tabular_kinship(pedigree))
    females <- which(pedigree$sex == "F")
    males <- which(pedigree$sex == "M" & pedigree$id > 2L)
    least <- apply(kinship[females, males, drop = FALSE], 1L, min)
    for (limit in c(2000L, 1L, 3L)) {
      state <- pedigree_state(pedigree, limit)
      older <- function(pop, state, context, params) pop$id > 2L
      by_id <- mate_min_kinship(older, ties = "id")(state$population, state, NULL, NULL)
      expect_true(all(is.na(by_id[-females])))
      expect_identical(kinship[cbind(females, by_id[females])], least)
      # Lowest identifier among the tied males.
      first <- vapply(seq_along(females), function(i) {
        males[which(kinship[females[i], males] == least[i])[1L]]
      }, integer(1))
      expect_identical(by_id[females], first)

      set.seed(seed)
      random <- mate_min_kinship(older)(state$population, state, NULL, NULL)
      after <- .Random.seed
      expect_identical(kinship[cbind(females, random[females])], least)
      # Exactly one uniform draw per living female, whatever the store.
      set.seed(seed)
      draws <- runif(length(females))
      expect_identical(.Random.seed, after)
      tied <- kinship[females, males, drop = FALSE] == least
      expected <- vapply(seq_along(females), function(i) {
        males[which(tied[i, ])[floor(draws[i] * sum(tied[i, ])) + 1L]]
      }, integer(1))
      expect_identical(random[females], expected)

      limit_score <- sort(least)[ceiling(length(least) / 2)]
      strict <- mate_min_kinship(older, max_kinship = limit_score / 2^30, ties = "id")(
        state$population, state, NULL, NULL
      )
      expect_identical(is.na(strict[females]), least > limit_score)
      expect_identical(strict[females][least <= limit_score], by_id[females][least <= limit_score])
    }
  }
  state <- pedigree_state(random_pedigree(21L))
  nobody <- function(pop, state, context, params) rep(FALSE, length(pop$id))
  expect_true(all(is.na(mate_min_kinship(nobody)(state$population, state, NULL, NULL))))
  expect_error(mate_min_kinship(always)(adult_population(), pva_state(adult_population()),
                                        NULL, NULL), "pedigree = TRUE")
  expect_error(mate_min_kinship(always, max_kinship = NA), "max_kinship")
})

test_that("dense, traced and mid-run-switched stores make identical mating decisions", {
  keep <- c("census", "events", "accounting", "state", "ledger")
  dense <- run_scenario(managed_scenario(2000L), keep = keep)
  expect_true(all(vapply(dense$states, function(state) is.matrix(state$kinship), NA)))
  discrete <- setdiff(names(dense$ledgers[[1L]]), "pedigree_F")
  for (limit in c(1L, 3L, 14L)) {
    other <- run_scenario(managed_scenario(limit), keep = keep)
    expect_false(any(vapply(other$states, function(state) is.matrix(state$kinship), NA)))
    expect_identical(other[c("census", "events", "accounting")],
                     dense[c("census", "events", "accounting")])
    for (run in seq_along(dense$ledgers)) {
      expect_identical(other$ledgers[[run]][discrete], dense$ledgers[[run]][discrete])
      expect_lt(max(abs(other$ledgers[[run]]$pedigree_F - dense$ledgers[[run]]$pedigree_F)), 1e-13)
    }
  }
  # The limit of 14 starts dense (10 founders) and switches during the run.
  ledger <- dense$ledgers[[1L]]
  expect_gt(max(ledger$pedigree_F), 0)
  expect_gt(sum(dense$events$value[dense$events$event_type == "pairs_formed"]), 20)
  expect_gt(sum(dense$events$value[dense$events$process_name == "floater_births" &
                                     dense$events$event_type == "birth"]), 5)
  expect_true(all(summarise_accounting(dense)$reconciled))
})

test_that("within-tolerance asymmetry in supplied founders has one symmetric interpretation", {
  midpoint <- 0.03125 + 2^-31
  kin <- diag(0.5, 2L)
  kin[1L, 2L] <- midpoint + 2^-48
  kin[2L, 1L] <- midpoint - 2^-48
  for (limit in c(2000L, 1L)) {
    state <- pva_state(adult_population(1L, 1L), pedigree = TRUE, kinship = kin,
                       max_dense_kinship = limit)
    expect_identical(as.numeric(kinship_matrix(state, 1L, 2L)), midpoint)
    choose <- mate_min_kinship(max_kinship = 0.03125, ties = "id")
    expect_identical(choose(state$population, state, NULL, NULL)[1L], 2L)
  }
})

test_that("non-dyadic founder kinships give the same boundary decisions in every store", {
  # Descend separately through each half of the founders until one pair remains.
  # The 2 x 2 block flips when traced in one direction. The 4 x 4 block can
  # flip after two generations even when traced in both directions.
  crosses <- list(
    matrix(c(0.00033948436166158119, 0.0011676369323551082,
             0.043618120468006609, 0.079874760100621861), 2L),
    matrix(c(0.015419790365267545, 0.054865430046338586, 0.047308773228432986,
             0.010542824941221624, 0.051986096550244838, 0.025514103781897578,
             0.04687268487876281, 0.017705592275597155, 0.027641514544375242,
             0.0064298403053544466, 0.010631600052583963, 0.016188818130176516,
             0.042287033675238492, 0.010781206034589558, 0.023986872979439796,
             0.091837825661059469), 4L)
  )
  children <- pva_process("children", function(state, context, params) {
    parents <- params$parents
    m <- parents[seq.int(1L, length(parents), 2L)]
    f <- m + 1L
    state <- add_individuals(state, rep(c("F", "M"), length.out = length(m)), 0L,
                             mother_id = m, father_id = f, mate_id = NA_integer_)
    pva_result(state, pva_events("birth", length(m)))
  }, creates = c("sex", "age", "mate_id"))
  for (cross in crosses) {
    n <- 2L * nrow(cross)
    for (shift in c(0, 2^-30, 2^-40)) {
      threshold <- 0.03125 + if (shift == 2^-30) shift else 0
      founders <- diag(0.5, n)
      left <- seq_len(nrow(cross))
      right <- left + nrow(cross)
      founders[left, right] <- cross + shift
      founders[right, left] <- t(cross + shift)
      for (limit in c(2000L, 1L, if (n == 4L) 4L else 12L)) {
        state <- pva_state(pva_population(rep(c("F", "M"), n / 2L), 1L, mate_id = NA_integer_),
                           pedigree = TRUE, kinship = founders, max_dense_kinship = limit)
        parents <- seq_len(n)
        while (length(parents) > 2L) {
          children$params$parents <- parents
          state <- execute_processes(state, list(children))$state
          parents <- utils::tail(state$population$id, length(parents) / 2L)
        }
        eligible <- function(pop, state, context, params) pop$id %in% parents
        choose <- mate_min_kinship(eligible, max_kinship = threshold, ties = "id")
        sire <- choose(state$population, state, NULL, NULL)[parents[1L]]
        expect_identical(sire, if (shift == 0) parents[2L] else NA_integer_)
        pairing <- pairing_process(eligible, priority = "kinship", max_kinship = threshold)
        mates <- execute_processes(state, list(pairing))$state$population$mate_id
        expect_identical(mates[parents[1L]], sire)
      }
    }
  }
})

test_that("mean kinship selects rare breeders before minimising pair kinship", {
  kin <- diag(0.5, 8L)
  kin[1:3, 1:3] <- kin[5:7, 5:7] <- 0.25
  diag(kin) <- 0.5
  kin[4L, 8L] <- kin[8L, 4L] <- 0.03125
  pop <- adult_population(4L, 4L, partner = NA_integer_)
  for (limit in c(1L, 2000L)) {
    state <- pva_state(pop, pedigree = TRUE, kinship = kin, max_dense_kinship = limit)
    pair <- function(priority, k = Inf) {
      proc <- pairing_process(always, 1, priority, "partner", max_kinship = k)
      mate <- execute_processes(state, list(proc))$state$population$partner
      f <- which(!is.na(mate) & pop$sex == "F")
      c(f, mate[f])
    }
    expect_identical(pair("mean_kinship"), c(4L, 8L))
    expect_identical(kin[matrix(pair("kinship"), nrow = 1L)], 0)
    allowed <- pair("mean_kinship", 0)
    expect_identical(kin[matrix(allowed, nrow = 1L)], 0)
    expect_identical(sum(allowed %in% c(4L, 8L)), 1L)
  }
})

test_that("secondary pair costs break breeder-cost ties over the entire admissible matching", {
  set.seed(774L)
  for (case in seq_len(30L)) {
    nf <- sample(2:6, 1L)
    nm <- sample(2:6, 1L)
    capacity <- sample.int(min(nf, nm), 1L)
    breeder <- outer(2^29 + sample(0:3, nf, TRUE), 2^29 + sample(0:3, nm, TRUE), "+")
    score <- matrix(sample(c(0, 2^28, 2^28 + 1, Inf), nf * nm, TRUE), nf)
    pairs <- OpenPVA:::.min_kinship_pairs(score, capacity, breeder)
    # Centring limits the oracle's integers to 35 bits even at full capacity.
    packed <- (breeder - min(breeder)) * (capacity * (2^28 + 1) + 1) + score
    best <- exhaustive_matching(packed, capacity)
    expect_identical(as.numeric(nrow(pairs)), best[["pairs"]])
    expect_identical(sum(packed[pairs]), best[["cost"]])
  }
})

test_that("mate callbacks and monogamous priorities form pairs within their declared patch", {
  patches <- c("A", "B", "B", "A", "C", "B")
  pop <- pva_population(rep(c("F", "M"), 3L), 2L, patch = patches, partner = NA_integer_)
  state <- pva_state(pop, pedigree = TRUE)
  choose <- mate_min_kinship(ties = "id", by = "patch")
  breed <- reproduction_process(1, litter_categorical(1L, 1), offspring_sex_bernoulli(1),
                                mate = choose, inherit = c("patch", "partner"))
  expect_true("population.patch" %in% breed$requires)
  born <- execute_processes(state, list(breed))$state$population
  expect_identical(born$mother_id[born$origin == "birth"], c(1L, 3L))
  expect_identical(born$father_id[born$origin == "birth"], c(4L, 2L))
  expect_error(mate_min_kinship(by = c("patch", "sex")), "by")
  for (priority in c("id", "lottery", "kinship", "mean_kinship")) {
    proc <- pairing_process(always, Inf, priority, "partner", by = "patch")
    expect_true("population.patch" %in% proc$requires)
    paired <- execute_processes(state, list(proc))$state$population$partner
    f <- which(!is.na(paired) & pop$sex == "F")
    expect_identical(f, c(1L, 3L))
    expect_identical(patches[f], patches[paired[f]])
  }
  state$population$patch[1L] <- NA_character_
  expect_error(execute_processes(state, list(proc)), "non-missing")
  expect_error(execute_processes(state, list(breed)), "non-missing")
})
