# Kinship-aware mate choice. Scores are kinships on the 2^-30 grid (whole
# numbers held as doubles), so all comparisons and sums below are exact.

mate_min_kinship <- function(eligible = NULL, max_kinship = Inf, ties = c("random", "id"),
                             by = NULL) {
  if (.any_authored(eligible, max_kinship, by)) {
    return(.deferred("mate_min_kinship",
                     list(eligible = eligible, max_kinship = max_kinship, ties = ties, by = by)))
  }
  .check_optional_function(eligible, "eligible")
  limit <- .kinship_limit(max_kinship)
  ties <- match.arg(ties)
  requirement <- .mating_group_requirement(by)
  chooser <- function(pop, state, context, params) {
    .require_kinship(state, "mate_min_kinship()")
    n <- length(pop$id)
    out <- rep(NA_integer_, n)
    females <- which(pop$sex == "F")
    males <- .eligible_rows(eligible, pop, state, context, params)
    males <- males[pop$sex[males] == "M"]
    # One draw per female whatever the kinship store or the number of ties.
    pick <- if (ties == "random") stats::runif(length(females)) else numeric(length(females))
    if (!length(females) || !length(males)) {
      return(out)
    }
    score <- .kinship_score(.kinship_block(state, females, males))
    score <- .restrict_mating_group(score, pop, by, females, males)
    best <- score[, 1L]
    for (j in seq_along(males)[-1L]) best <- pmin(best, score[, j])
    tied <- score == best
    wanted <- floor(pick * rowSums(tied)) + 1
    seen <- numeric(length(females))
    choice <- integer(length(females))
    for (j in seq_along(males)) {
      seen <- seen + tied[, j]
      hit <- tied[, j] & seen == wanted
      choice[hit] <- j
    }
    admissible <- is.finite(best) & best <= limit
    out[females[admissible]] <- males[choice[admissible]]
    out
  }
  attr(chooser, "mate_requires") <- requirement
  .helper_fn(chooser, "eligible")
}

.mating_group_requirement <- function(by) {
  if (is.null(by)) return(NULL)
  if (!.is_name(by)) .stop("by must be NULL or one population field name")
  paste0("population.", by)
}

.restrict_mating_group <- function(score, pop, by, females, males) {
  if (is.null(by)) return(score)
  group <- pop[[by]]
  if (is.null(group) || anyNA(group)) {
    .stop("population field ", by, " must be present and non-missing")
  }
  score[outer(group[females], group[males], "!=")] <- Inf
  score
}

.kinship_limit <- function(max_kinship) {
  if (!is.numeric(max_kinship) || length(max_kinship) != 1L || is.na(max_kinship) ||
      max_kinship < 0) {
    .stop("max_kinship must be one non-negative number (Inf for no limit)")
  }
  .kinship_score(max_kinship)
}

# Minimum-cost assignment of every row to a distinct column (rows <= columns),
# by shortest augmenting paths with row and column potentials. Each step of
# the inner loop is vectorised over columns. Ties resolve to the lowest column.
.assignment <- function(cost, dual = FALSE) {
  n_rows <- nrow(cost)
  n_cols <- ncol(cost)
  by_row <- t(cost)
  u <- numeric(n_rows)
  v <- numeric(n_cols)
  owner <- integer(n_cols)
  for (i in seq_len(n_rows)) {
    way <- integer(n_cols)
    reach <- rep(Inf, n_cols)
    used <- logical(n_cols)
    row <- i
    col <- 0L
    repeat {
      free <- which(!used)
      reduced <- by_row[free, row] - u[row] - v[free]
      better <- reduced < reach[free]
      reach[free[better]] <- reduced[better]
      way[free[better]] <- col
      nearest <- free[which.min(reach[free])]
      delta <- reach[nearest]
      tree <- c(i, owner[used])
      u[tree] <- u[tree] + delta
      v[used] <- v[used] - delta
      reach[free] <- reach[free] - delta
      col <- nearest
      used[col] <- TRUE
      row <- owner[col]
      if (row == 0L) break
    }
    repeat {
      previous <- way[col]
      owner[col] <- if (previous == 0L) i else owner[previous]
      col <- previous
      if (col == 0L) break
    }
  }
  if (dual) list(row = u, column = v) else match(seq_len(n_rows), owner)
}

# Pairs (row, column) of a score matrix in which Inf marks an inadmissible
# pair. The result has the largest possible number of admissible pairs not
# exceeding `capacity` and, among all such sets, the smallest total score.
.min_kinship_pairs <- function(score, capacity, breeder_cost = NULL) {
  flipped <- nrow(score) > ncol(score)
  if (flipped) {
    score <- t(score)
    if (!is.null(breeder_cost)) breeder_cost <- t(breeder_cost)
  }
  a <- nrow(score)
  b <- ncol(score)
  wanted <- as.integer(min(capacity, a))
  empty <- matrix(0L, 0L, 2L)
  if (wanted < 1L || !b) {
    return(empty)
  }
  admissible <- is.finite(score)
  blocked <- !all(admissible)
  # A row left without a real partner costs more than any set of real pairs.
  cost <- if (is.null(breeder_cost)) score else breeder_cost
  alone <- wanted * max(0, cost[admissible]) + 1
  cost[!admissible] <- 2 * alone
  # Rows beyond the capacity are parked at a cost below any real pair.
  cost <- cbind(
    cost,
    matrix(-1, a, a - wanted),
    if (blocked) matrix(alone, a, wanted)
  )
  if (!is.null(breeder_cost)) {
    # An assignment minimises breeder cost exactly when it uses only tight
    # edges and covers every column with negative dual potential. Among those
    # assignments minimise pair kinship on its original integer grid.
    dual <- .assignment(cost, dual = TRUE)
    tight <- cost == outer(dual$row, dual$column, "+")
    cost[,] <- 0
    cost[, seq_len(b)] <- score
    mandatory <- dual$column < 0
    bonus <- wanted * max(0, score[admissible]) + 1
    cost[, mandatory] <- cost[, mandatory, drop = FALSE] - bonus
    cost[!tight] <- Inf
  }
  column <- .assignment(cost)
  rows <- which(column <= b)
  rows <- rows[admissible[cbind(rows, column[rows])]]
  pairs <- cbind(rows, column[rows])
  if (flipped) pairs <- pairs[order(pairs[, 2L]), 2:1, drop = FALSE]
  unname(pairs)
}
