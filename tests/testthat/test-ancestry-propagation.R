test_that("depthless traced kinship agrees with tabular recursion across source blocks", {
  founders <- diag(c(0.625, 0.5, 0.5, 0.5))
  founders[1L, 4L] <- founders[4L, 1L] <- 0.125
  state <- pva_state(pva_population(c("F", "M", "F", "M"), 2L), pedigree = TRUE,
                     kinship = founders, max_dense_kinship = 2L)
  dams <- seq.int(5L, by = 2L, length.out = 70L)
  sires <- dams + 1L
  cohorts <- list(
    cbind(rep(c(1L, 3L), 70L), rep(c(4L, 2L, NA_integer_, 4L), 35L)),
    cbind(rev(dams), sires[c(2:70, 1L)]),
    cbind(c(145L, 145L, 3L, NA_integer_), c(4L, 6L, 146L, 146L))
  )
  for (parents in cohorts) {
    litter <- pva_process("litter", function(state, context, params) {
      parents <- params$parents
      state <- add_individuals(state, rep(c("F", "M"), length.out = nrow(parents)), 0L,
                               mother_id = parents[, 1L], father_id = parents[, 2L])
      pva_result(state, pva_events("birth", nrow(parents)))
    }, params = list(parents = parents), creates = c("age", "sex"))
    state <- execute_processes(state, list(litter))$state
  }
  expect_null(state$kinship[["depth"]])
  parents <- do.call(rbind, cohorts)
  parents[is.na(parents)] <- 0L
  n <- length(state$population$id)
  # Row 1 is an unrecorded parent, unrelated to every animal.
  K <- matrix(0, n + 1L, n + 1L)
  K[2:5, 2:5] <- founders
  for (j in seq_len(nrow(parents))) {
    child <- 5L + j
    prior <- seq_len(child - 1L)
    m <- parents[j, 1L] + 1L
    f <- parents[j, 2L] + 1L
    K[child, prior] <- K[prior, child] <- (K[m, prior] + K[f, prior]) / 2
    K[child, child] <- (1 + K[m, f]) / 2
  }
  K <- K[-1L, -1L]
  expect_lt(max(abs(state$population$pedigree_F - (2 * diag(K) - 1))), 1e-13)
  expect_lt(max(abs(kinship_matrix(state, rev(sires), dams) - K[rev(sires), dams])), 1e-13)
  expect_lt(max(abs(kinship_matrix(state) - K)), 1e-13)
  expect_lt(max(abs(mean_kinship(state) - rowMeans(K))), 1e-13)
})
