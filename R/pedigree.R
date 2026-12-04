# The small-population store is an ordinary R value. Copy-on-modify isolates
# callbacks, and strict transition validation catches unauthorised writes.
.dense_store <- function(kinship, ids) {
  values <- matrix(0, length(ids), length(ids))
  values[] <- kinship
  list(values = values, ids = ids, pending = NULL, retained = integer())
}

.offspring_kinship_rows <- function(values, mother, father, columns) {
  maternal <- values[mother, columns, drop = FALSE]
  paternal <- values[father, columns, drop = FALSE]
  if (anyNA(mother)) maternal[is.na(mother), ] <- 0
  if (anyNA(father)) paternal[is.na(father), ] <- 0
  0.5 * maternal + 0.5 * paternal
}

.dense_materialise <- function(store) {
  pending <- store$pending
  n <- length(pending$id)
  ids <- store$ids
  if (n) {
    occupied <- which(!is.na(ids))
    capacity <- length(ids)
    needed <- length(occupied) + n
    if (needed > capacity) {
      values <- matrix(0, needed, needed)
      values[seq_len(capacity), seq_len(capacity)] <- store$values
      length(ids) <- needed
    } else {
      values <- store$values
    }
    slots <- which(is.na(ids))[seq_len(n)]
    # Compute inherited kinship once per group of adjacent full siblings.
    mother <- pending$mother
    father <- pending$father
    siblings <- mother[-1L] == mother[-n] & father[-1L] == father[-n]
    first <- c(TRUE, is.na(siblings) | !siblings)
    family <- cumsum(first)
    mother <- mother[first]
    father <- father[first]
    to_old <- .offspring_kinship_rows(store$values, mother, father, occupied)
    from_old <- t(to_old)
    among <- .offspring_kinship_rows(from_old, match(mother, occupied), match(father, occupied),
                                    seq_along(mother))
    among <- 0.5 * (among + t(among))
    values[slots, occupied] <- to_old[family, , drop = FALSE]
    values[occupied, slots] <- from_old[, family, drop = FALSE]
    values[slots, slots] <- among[family, family, drop = FALSE]
    values[cbind(slots, slots)] <- 0.5 * (1 + pending$F)
    ids[slots] <- pending$id
    store$values <- values
  }
  ids[store$retained] <- NA_integer_
  store$ids <- ids
  store$retained <- integer()
  store$pending <- NULL
  store
}

.sire_references <- function(pop, field, next_id = Inf) {
  if (!.is_name(field) || field %in% .reserved_fields || !is.numeric(pop[[field]])) {
    .stop("mate_field must name a numeric model field containing sire IDs")
  }
  ids <- pop[[field]][pop$sex == "F"]
  if (any(is.nan(ids)) || any(ids < 1 | ids > .Machine$integer.max |
                              ids != floor(ids), na.rm = TRUE)) {
    .stop("mate_field must contain positive integer IDs or NA")
  }
  if (any(ids >= next_id, na.rm = TRUE)) .stop("mate_field contains an unallocated sire ID")
  unique(ids[!is.na(ids)])
}

.validate_sires <- function(state) {
  sires <- state$sires
  if (!identical(names(sires), c("field", "records"))) .stop("invalid retained sire store")
  pop <- state$population
  refs <- .sire_references(pop, sires$field, state$next_id)
  records <- sires$records
  if (is.null(records)) return(invisible(TRUE))
  if (!is.list(records) ||
      !identical(names(records), names(pop)) ||
      !identical(vapply(records, typeof, ""), vapply(pop, typeof, "")) ||
      any(vapply(records, function(column) !is.null(attributes(column)), logical(1)))) {
    .stop("invalid retained sire records")
  }
  .validate_population(records, pedigree = !is.null(state$kinship))
  if (any(records$sex != "M" | records$alive | records$id >= state$next_id) ||
      any(records$id %in% pop$id) || !all(records$id %in% refs)) {
    .stop("invalid retained sire records")
  }
  if (!is.null(state$kinship)) {
    store <- state$kinship
    slots <- if (is.list(store)) {
      if (is.null(store$values)) store$id else store$ids
    }
    if (!all(records$id %in% slots)) {
      .stop("retained sire is missing from the pedigree store")
    }
  }
  invisible(TRUE)
}

# Loss snapshots use the population at exit (including changes in that process).
# Materialise only sires needed for a litter or referenced at the boundary.
.sire_records <- function(wanted, retained, losses) {
  pieces <- list()
  if (length(retained$id)) {
    rows <- which(retained$id %in% wanted)
    if (length(rows)) pieces[[1L]] <- lapply(retained, `[`, rows)
  }
  for (loss in losses) {
    rows <- which(loss$id %in% wanted)
    if (length(rows)) pieces[[length(pieces) + 1L]] <- lapply(loss, `[`, rows)
  }
  if (!length(pieces)) return(NULL)
  records <- Reduce(function(x, y) Map(c, x, y), pieces)
  if (is.unsorted(records$id)) records <- lapply(records, `[`, order(records$id))
  records
}

.check_parents <- function(pop, n_before, context, dead_females, retained) {
  new <- seq.int(n_before + 1L, length(pop$id))
  m <- pop$mother_id[new]
  f <- pop$father_id[new]
  existing <- seq_len(n_before)
  females <- pop$sex[existing] == "F"
  ids <- pop$id[existing]
  if (any(!is.na(m) & !m %in% c(ids[females], dead_females)) ||
      any(!is.na(f) & !f %in% c(ids[!females], context$departed_males, retained))) {
    .stop("process '", context$process_name,
          "' supplied an unknown parent ID, non-female mother or non-male father in this interval")
  }
  invisible(TRUE)
}

.kinship_births <- function(store, pop, n_before, limit) {
  new <- seq.int(n_before + 1L, length(pop$id))
  m <- pop$mother_id[new]
  f <- pop$father_id[new]
  if (!is.null(store$values)) {
    store <- .dense_materialise(store)
    occupied <- which(!is.na(store$ids))
    if (length(occupied) + length(new) > limit) {
      store <- .ancestry_base(store$ids[occupied], store$values[occupied, occupied, drop = FALSE])
    }
  }
  if (is.null(store$values)) {
    store <- .ancestry_add(store, pop$id[new], match(m, store$id, 0L), match(f, store$id, 0L))
    coefficient <- utils::tail(store$F, length(new))
  } else {
    mother <- match(m, store$ids, incomparables = NA)
    father <- match(f, store$ids, incomparables = NA)
    known <- which(!is.na(mother) & !is.na(father))
    coefficient <- numeric(length(new))
    coefficient[known] <- store$values[cbind(mother[known], father[known])]
    store$pending <- list(id = pop$id[new], mother = mother, father = father, F = coefficient)
  }
  list(store = store, F = coefficient)
}

# Keep all parents available through parturition. After the interval only
# parents needed to resolve pending rows must keep their occupied slots.
.kinship_release <- function(store, dead_ids) {
  if (is.null(store$values) || !length(dead_ids)) return(store)
  pending <- store$pending
  if (length(pending$id)) {
    keep <- !pending$id %in% dead_ids
    store$pending <- if (any(keep)) lapply(pending, `[`, keep) else NULL
  }
  slots <- match(dead_ids, store$ids, 0L)
  slots <- slots[slots != 0L]
  if (length(store$pending$id)) {
    store$retained <- c(store$retained, slots)
  } else {
    store$ids[c(slots, store$retained)] <- NA_integer_
    store$retained <- integer()
  }
  store
}

.open_kinship <- function(state) {
  if (is.matrix(state$kinship)) {
    state$kinship <- .dense_store(state$kinship, state$population$id)
  }
  state
}

.close_kinship <- function(state) {
  if (is.list(state$kinship) && !is.null(state$kinship$values) &&
      !length(state$sires$records$id)) {
    state$kinship <- kinship_matrix(state)
  }
  state
}

.living_kinship_rows <- function(ids, living) {
  rows <- match(ids, living)
  if (anyNA(rows) || anyDuplicated(rows)) .stop("ids must identify distinct living individuals")
  rows
}

kinship_matrix <- function(state, ids = state$population$id, against = ids) {
  if (is.null(state$kinship)) .stop("pedigree tracking is not enabled for this state")
  living <- state$population$id
  rows <- .living_kinship_rows(ids, living)
  columns <- if (missing(against)) rows else .living_kinship_rows(against, living)
  .kinship_block(state, rows, columns)
}

# Kinship of population rows a with rows b, without building the full matrix.
.kinship_block <- function(state, a, b) {
  store <- state$kinship
  ids <- state$population$id
  if (is.matrix(store)) return(store[a, b, drop = FALSE])
  if (is.null(store$values)) {
    return(.ancestry_block(store, match(ids[a], store$id), match(ids[b], store$id)))
  }
  store <- .dense_materialise(store)
  store$values[match(ids[a], store$ids), match(ids[b], store$ids), drop = FALSE]
}

# Sum of kinships with every living individual, itself included.
.kinship_row_sums <- function(state, rows) {
  store <- state$kinship
  living <- seq_along(state$population$id)
  if (is.list(store) && is.null(store$values)) {
    all <- match(state$population$id, store$id)
    graph <- .ancestor_graph(store, all)
    local <- match(all, graph$rows)
    return(.graph_covariance(graph, local, local[rows]))
  }
  rowSums(.kinship_block(state, rows, living))
}

# The dense recurrence and traced covariance can differ by a few ulps at an
# exact half-grid boundary. Resolve that numerical tie with round-to-even.
.kinship_score <- function(kinship) {
  scaled <- kinship * 1073741824
  half <- floor(scaled) + 0.5
  tied <- is.finite(scaled) & abs(scaled - half) <= 8 * .Machine$double.eps * abs(scaled)
  scaled[tied] <- half[tied]
  round(scaled)
}

.require_kinship <- function(state, caller) {
  if (is.null(state$kinship)) {
    .stop(caller, " needs exact kinship: create the state with pva_state(pedigree = TRUE)")
  }
  invisible(state)
}

mean_kinship <- function(state, ids = state$population$id) {
  state <- .validate_state(state)
  if (is.null(state$kinship)) .stop("pedigree tracking is not enabled for this state")
  rows <- .living_kinship_rows(ids, state$population$id)
  if (!length(rows)) return(numeric())
  .kinship_row_sums(state, rows) / length(state$population$id)
}

summarise_pedigree <- function(state) {
  state <- .validate_state(state)
  if (is.null(state$kinship)) .stop("pedigree tracking is not enabled for this state")
  n <- length(state$population$id)
  if (!n) {
    return(data.frame(
      n_living = 0L,
      n_founders = 0L,
      mean_inbreeding = NA_real_,
      max_inbreeding = NA_real_,
      mean_kinship = NA_real_,
      gene_diversity = NA_real_,
      founder_genome_equivalents = NA_real_
    ))
  }
  coefficient <- state$population$pedigree_F
  founders <- is.na(state$population$mother_id) & is.na(state$population$father_id)
  total_kinship <- sum(.kinship_row_sums(state, seq_len(n)))
  mean_kinship <- total_kinship / n^2
  data.frame(
    n_living = n,
    n_founders = as.integer(sum(founders)),
    mean_inbreeding = mean(coefficient),
    max_inbreeding = max(coefficient),
    mean_kinship = mean_kinship,
    gene_diversity = 1 - mean_kinship,
    founder_genome_equivalents = n^2 / (2 * total_kinship)
  )
}

inbreeding_multiplier <- function(inbreeding, lethal_equivalents) {
  if (!is.numeric(inbreeding) || anyNA(inbreeding) || any(inbreeding < 0 | inbreeding > 1)) {
    .stop("inbreeding must be non-missing coefficients in [0, 1]")
  }
  if (!is.numeric(lethal_equivalents) || length(lethal_equivalents) != 1L ||
      !is.finite(lethal_equivalents) || lethal_equivalents < 0) {
    .stop("lethal_equivalents must be one non-negative number")
  }
  exp(-lethal_equivalents * inbreeding)
}

.update_inbreeding_proxy <- function(state, context, params) {
  current <- state$globals[[params$global]]
  if (!is.numeric(current) || length(current) != 1L || !is.finite(current) ||
      current < 0 || current > 1) {
    .stop("initialise globals.", params$global, " with one numeric inbreeding coefficient in [0, 1]")
  }
  size <- params$effective_size(state$population, state, context, params$user)
  rate <- if (is.null(params$migration)) {
    0
  } else {
    params$migration(state$population, state, context, params$user)
  }
  if (!is.numeric(size) || length(size) != 1L || is.na(size) || size < 0 ||
      !is.numeric(rate) || length(rate) != 1L || is.na(rate) || rate < 0 || rate > 1) {
    .stop("inbreeding proxy needs one effective size >= 0 and one migration rate in [0, 1]")
  }
  drift <- if (size > 0) min(1, 1 / (2 * size)) else 0
  drift <- -expm1(log1p(-drift) / params$generation_time)
  state$globals[[params$global]] <-
    (drift + (1 - drift) * current) * (1 - rate)^2
  pva_result(state)
}

inbreeding_proxy_process <- function(
    effective_size,
    generation_time,
    migration = NULL,
    name = "inbreeding_proxy",
    global = "inbreeding_proxy",
    requires = character(),
    params = list()) {
  if (missing(generation_time) || !is.numeric(generation_time) || length(generation_time) != 1L ||
      !is.finite(generation_time) || generation_time <= 0) {
    .stop("generation_time must be explicit and positive, in model intervals")
  }
  if (!is.function(effective_size)) {
    .stop("effective_size must be a function of (pop, state, context, params)")
  }
  if (!is.null(migration) && !is.function(migration)) {
    .stop("migration must be NULL or a function of (pop, state, context, params)")
  }
  if (!.is_name(global)) {
    .stop("global must be one non-empty name")
  }
  pva_process(
    name = name,
    run = .update_inbreeding_proxy,
    params = list(
      effective_size = effective_size,
      generation_time = generation_time,
      migration = migration,
      global = global,
      user = params
    ),
    requires = unique(c(paste0("globals.", global), requires)),
    writes = paste0("globals.", global),
    description = "Update an aggregate expected inbreeding coefficient from effective size.",
    role = .default_role("demography")
  )
}

sex_ratio_effective_size <- function(n_females, n_males) {
  if (!is.numeric(n_females) || !is.numeric(n_males) ||
      anyNA(n_females) || anyNA(n_males) || any(n_females < 0) || any(n_males < 0)) {
    .stop("n_females and n_males must be non-negative numbers")
  }
  total <- n_females + n_males
  ifelse(total > 0, 4 * n_females * n_males / pmax(total, 1), 0)
}
