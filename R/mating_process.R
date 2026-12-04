.is_male_capacity <- function(x) {
  is.numeric(x) && is.null(dim(x)) && length(x) == 1L && !is.na(x) &&
    (x == Inf || .is_count(x))
}

.draw_sires <- function(males, n, capacity, weights) {
  w <- if (!is.null(weights)) weights[males]
  if (capacity >= n) {
    if (!is.null(w)) w <- w / max(w)
    return(males[sample.int(length(males), n, replace = TRUE, prob = w)])
  }
  if (capacity == 1L) {
    if (is.null(w)) return(males[sample.int(length(males), n)])
    # Here draw order determines which female receives each sire.
    return(males[.weighted_order(w)[seq_len(n)]])
  }
  slots <- as.double(length(males)) * capacity
  if (slots <= 65536L) {
    # Each sire runs one Poisson clock until his last mating. Ranking
    # cumulative unit-rate waits avoids overflow from division by tiny rates.
    arrivals <- matrix(stats::rexp(slots), nrow = capacity)
    if (capacity <= length(males)) {
      for (k in 2:capacity) arrivals[k, ] <- arrivals[k, ] + arrivals[k - 1L, ]
    } else {
      for (j in seq_along(males)) arrivals[, j] <- cumsum(arrivals[, j])
    }
    if (!is.null(w)) arrivals <- log(arrivals) - rep(log(w), each = capacity)
    first <- order(arrivals)[seq_len(n)]
    return(males[(first - 1L) %/% capacity + 1L])
  }
  remaining <- rep(capacity, length(males))
  drawn <- integer(n)
  prob <- if (!is.null(w)) w / max(w)
  for (i in seq_len(n)) {
    j <- sample.int(length(males), 1L, prob = prob)
    drawn[i] <- males[j]
    remaining[j] <- remaining[j] - 1L
    if (remaining[j] == 0L) {
      males <- males[-j]
      remaining <- remaining[-j]
      if (!is.null(w) && length(males)) {
        w <- w[-j]
        prob <- w / max(w)
      }
    }
  }
  drawn
}

mating_process <- function(
    eligible = NULL,
    male_capacity = Inf,
    weights = NULL,
    by = NULL,
    field = "mate_id",
    name = "mating",
    requires = character(),
    params = list(),
    when = TRUE,
    clear = TRUE) {
  .check_optional_function(eligible, "eligible")
  .check_optional_function(weights, "weights")
  if (!.is_flag(clear)) .stop("clear must be TRUE or FALSE")
  if (!is.function(male_capacity) && !.is_male_capacity(male_capacity)) {
    .stop("male_capacity must be a non-negative whole number, Inf or a count callback")
  }
  capacity <- .count_function(male_capacity, "male_capacity")
  visit <- .when_function(when)
  group_path <- .mating_group_requirement(by)
  if (!.is_name(field) || field %in% .reserved_fields) {
    .stop("field must be a user-defined population field for mate IDs")
  }
  path <- paste0("population.", field)
  pva_process(
    name = name,
    run = function(state, context, params) {
      user <- params$user
      if (!params$when(state, context, user)) {
        return(pva_result(state, pva_events(c("mated_females", "unmated_females"), c(0L, 0L))))
      }
      pop <- state$population
      mate <- pop[[params$field]]
      if (!is.numeric(mate)) .stop("mate field must hold numeric individual IDs")
      rows <- .eligible_rows(params$eligible, pop, state, context, user)
      females <- rows[pop$sex[rows] == "F"]
      males <- rows[pop$sex[rows] == "M"]
      if (params$clear) mate[] <- NA else mate[females] <- NA
      w <- .individual_weights(params$weights, pop, state, context, user)
      if (!is.null(w)) males <- males[w[males] > 0]
      capacity <- params$capacity(state, context, user)
      if (!.is_male_capacity(capacity)) {
        .stop("male_capacity must evaluate to a non-negative whole number or Inf")
      }
      group <- if (is.null(params$by)) rep.int(1L, length(mate)) else pop[[params$by]]
      if (anyNA(group)) .stop("population field ", params$by, " must be non-missing")
      if (capacity > 0 && length(females) && length(males)) {
        group_index <- match(group, unique(group))
        dams <- split(females, group_index[females])
        sires <- split(males, group_index[males])
        for (g in intersect(names(dams), names(sires))) {
          f <- dams[[g]]
          m <- sires[[g]]
          n <- min(length(f), as.double(capacity) * length(m))
          if (capacity < length(f)) f <- f[sample.int(length(f), n)]
          mate[f] <- pop$id[.draw_sires(m, n, capacity, w)]
        }
      }
      state$population[[params$field]] <- mate
      mated <- sum(!is.na(mate[females]))
      pva_result(state, pva_events(c("mated_females", "unmated_females"),
                                   c(mated, length(females) - mated)))
    },
    params = list(eligible = eligible, capacity = capacity, weights = weights, by = by,
                  field = field, when = visit, clear = clear, user = params),
    requires = unique(c("population.sex", path, group_path, requires)), writes = path,
    description = "Record seasonal sires subject to relative male weights, capacity and mating groups.",
    role = .default_role("demography")
  )
}
