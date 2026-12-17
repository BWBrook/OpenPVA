.count_function <- function(value, label) {
  if (is.function(value)) {
    return(value)
  }
  if (!is.numeric(value) || length(value) != 1L || is.na(value) || value < 0) {
    .stop(label, " must be one non-negative number or a function of (state, context, params)")
  }
  force(value)
  function(state, context, params) value
}

.when_function <- function(when) {
  if (is.function(when)) {
    return(function(state, context, params) {
      visit <- when(state, context, params)
      if (!.is_flag(visit)) .stop("when must return one non-missing logical value")
      visit
    })
  }
  if (.is_flag(when)) return(function(state, context, params) when)
  if (!is.numeric(when) || !is.null(dim(when)) || any(!is.finite(when)) ||
      any(when < 0 | when != floor(when) | when > .Machine$integer.max)) {
    .stop("when must be a logical flag, non-negative interval indices or a function")
  }
  function(state, context, params) context$time %in% when
}

.individual_weights <- function(callback, pop, state, context, params) {
  if (is.null(callback)) return(NULL)
  w <- callback(pop, state, context, params)
  n <- length(pop$id)
  if (!is.numeric(w) || !is.null(dim(w)) || !(length(w) %in% c(1L, n)) ||
      any(!is.finite(w)) || any(w < 0)) {
    .stop("weights must return finite non-negative values, scalar or one per individual")
  }
  rep_len(w, n)
}

.weighted_order <- function(weights) {
  # Independent exponential waiting times give successive draws proportional
  # to remaining weights. Log times accommodate the full finite weight range.
  order(log(stats::rexp(length(weights))) - log(weights))
}

.pick_rows <- function(rows, n, order, weights = NULL) {
  if (!is.null(weights)) {
    rows <- rows[weights[rows] > 0]
    if (n <= 0 || !length(rows)) return(integer())
    if (length(rows) > 1L) rows <- rows[.weighted_order(weights[rows])]
    return(rows[seq_len(min(n, length(rows)))])
  }
  if (n >= length(rows)) return(rows)
  if (n <= 0) return(integer())
  if (order == "id") rows[seq_len(n)] else rows[sample.int(length(rows), n)]
}

.selection_parameters <- function(count, probability, select, eligible, order, weights, params) {
  if (sum(c(!is.null(count), !is.null(probability), !is.null(select))) != 1L) {
    .stop("supply exactly one of count, probability or select")
  }
  if (!is.null(weights) && (is.null(count) || order != "random")) {
    .stop("weights require count selection with random order")
  }
  .check_optional_function(select, "select")
  .check_optional_function(eligible, "eligible")
  .check_optional_function(weights, "weights")
  list(count = if (!is.null(count)) .count_function(count, "count"),
       probability = if (!is.null(probability)) .rate_function(probability, "probability"),
       select = select, eligible = eligible, order = order, weights = weights, user = params)
}

.select_individuals <- function(state, context, params) {
  pop <- state$population
  user <- params$user
  rows <- .eligible_rows(params$eligible, pop, state, context, user)
  requested <- NULL
  if (!is.null(params$capacity) || !is.null(params$count)) {
    if (!is.null(params$capacity)) {
      limit <- params$capacity(state, context, user)
      if (!is.numeric(limit) || length(limit) != 1L || is.na(limit) || limit < 0) {
        .stop("capacity must evaluate to one non-negative number")
      }
      eligible_n <- length(rows)
      # Legacy ceilings evaluated a supplied eligibility callback twice.
      if (is.null(params$weights) && !is.null(params$eligible)) {
        eligible_n <- length(.eligible_rows(params$eligible, pop, state, context, user))
      }
      requested <- max(0, eligible_n - floor(limit))
    } else {
      requested <- params$count(state, context, user)
      if (!.is_count(requested)) .stop("count must evaluate to one non-negative whole number")
    }
    w <- .individual_weights(params$weights, pop, state, context, user)
    taken <- .pick_rows(rows, requested, params$order, w)
  } else if (!is.null(params$probability)) {
    chance <- .per_individual(params$probability(pop, state, context, user),
                              length(pop$id), "selection probability", 0, 1)
    taken <- rows[stats::runif(length(rows)) < chance[rows]]
  } else {
    taken <- params$select(pop, state, context, user)
    if (is.logical(taken)) {
      if (length(taken) != length(pop$id) || anyNA(taken)) {
        .stop("logical select must return one non-missing value per living individual")
      }
      taken <- which(taken)
    }
    if ((!is.null(taken) && (!is.numeric(taken) || !is.null(dim(taken)))) ||
        anyNA(taken) || anyDuplicated(taken) || !all(taken %in% rows)) {
      .stop("select must return distinct eligible rows")
    }
  }
  list(rows = taken, requested = requested)
}

.selection_events <- function(type, n, requested, label) {
  if (is.null(requested)) return(pva_events(type, n, label))
  pva_events(c(type, paste0(type, "_shortfall")), c(n, requested - n), label)
}

.loss_process <- function(name, loss, cause, selection, requires, description) {
  if (!.is_name(cause)) .stop("cause must be one non-empty character value")
  pva_process(
    name = name,
    run = function(state, context, params) {
      pick <- .select_individuals(state, context, params)
      if (length(pick$rows)) state$population$alive[pick$rows] <- FALSE
      events <- .selection_events(params$loss, length(pick$rows), pick$requested, params$cause)
      pva_result(state, events)
    },
    params = c(list(loss = loss, cause = cause), selection),
    requires = unique(c("population.alive", attr(selection$count, "requires", exact = TRUE), requires)),
    writes = "population.alive",
    description = description,
    role = .default_role("management")
  )
}

removal_process <- function(
    count = NULL,
    probability = NULL,
    select = NULL,
    eligible = NULL,
    order = c("random", "id"),
    cause = "removal",
    name = "removal",
    requires = character(),
    params = list(),
    weights = NULL) {
  selection <- .selection_parameters(count, probability, select, eligible, match.arg(order),
                                     weights, params)
  .loss_process(name, "removal", cause, selection, requires,
                "Harvest, cull or capture living individuals as accounted removals.")
}

ceiling_process <- function(
    capacity,
    eligible = NULL,
    cause = "ceiling",
    name = "ceiling",
    requires = character(),
    params = list(),
    weights = NULL) {
  .check_optional_function(eligible, "eligible")
  .check_optional_function(weights, "weights")
  selection <- list(capacity = .count_function(capacity, "capacity"), eligible = eligible,
                    order = "random", weights = weights, user = params)
  .loss_process(name, "death", cause, selection, requires,
                "Apply accounted deaths above the eligible population ceiling.")
}

.field_values <- function(value, column, n, field) {
  if (!is.atomic(value) || is.null(value) || is.object(value) || !is.null(dim(value)) ||
      !(length(value) %in% c(1L, n))) {
    .stop("value must supply one plain value or one per selected row for population.", field)
  }
  untyped <- is.logical(value) && all(is.na(value))
  if (is.integer(column) && (is.numeric(value) || untyped)) {
    value <- .whole_field(value, paste0("values for integer field population.", field))
  } else if (is.double(column) && (is.numeric(value) || untyped)) {
    value <- as.double(value)
  } else if (untyped && !is.raw(column)) {
    storage.mode(value) <- typeof(column)
  }
  if (!identical(typeof(value), typeof(column))) {
    .stop("value must match the field type for population.", field)
  }
  value
}

assign_process <- function(
    field,
    value,
    count = NULL,
    probability = NULL,
    select = NULL,
    eligible = NULL,
    order = c("random", "id"),
    name = "assign",
    requires = character(),
    params = list(),
    weights = NULL,
    event = "assigned",
    role = NULL) {
  if (!.is_name(field) || field %in% .reserved_fields) {
    .stop("field must be an existing user-defined population field")
  }
  if (!.is_name(event) || event %in% .accounting_events) {
    .stop("event must be a non-empty name other than an accounting event")
  }
  if (!is.function(value) && (!is.atomic(value) || length(value) != 1L ||
                              !is.null(dim(value)) || is.object(value))) {
    .stop("value must be a typed scalar or a function of (rows, pop, state, context, params)")
  }
  selection <- .selection_parameters(count, probability, select, eligible, match.arg(order),
                                     weights, params)
  path <- paste0("population.", field)
  pva_process(
    name = name,
    run = function(state, context, params) {
      pick <- .select_individuals(state, context, params)
      rows <- pick$rows
      if (length(rows)) {
        pop <- state$population
        v <- params$value
        if (is.function(v)) v <- v(rows, pop, state, context, params$user)
        state$population[[params$field]][rows] <-
          .field_values(v, pop[[params$field]], length(rows), params$field)
      }
      pva_result(state, .selection_events(params$event, length(rows), pick$requested, params$field))
    },
    params = c(list(field = field, value = value, event = event), selection),
    requires = unique(c(path, attr(count, "requires", exact = TRUE), requires)), writes = path,
    description = "Assign a treatment or state value to selected living individuals.",
    role = if (is.null(role)) .default_role("management") else role
  )
}

introduction_process <- function(
    count,
    fields,
    creates = c("sex", "age"),
    source = "introduction",
    name = "introduction",
    requires = character(),
    params = list()) {
  count <- .count_function(count, "count")
  if (is.list(fields)) {
    creates <- unique(c(creates, names(fields)))
    fields <- .constant_fields(fields, "fields")
  }
  if (!is.function(fields)) {
    .stop("fields must be a function of (n, state, context, params) or a named list")
  }
  if (!.is_name(source)) {
    .stop("source must be one non-empty character value")
  }
  pva_process(
    name = name,
    run = function(state, context, params) {
      n <- params$count(state, context, params$user)
      if (!.is_count(n)) {
        .stop("introduction count must evaluate to one non-negative whole number")
      }
      if (n > 0) {
        new <- params$fields(as.integer(n), state, context, params$user)
        if (!is.list(new) || !all(c("sex", "age") %in% names(new)) ||
            !(length(new$sex) %in% c(1L, n))) {
          .stop("fields must return a named list with sex and age for n individuals")
        }
        new$sex <- rep_len(new$sex, n)
        state <- do.call(add_individuals, c(list(state), new))
      }
      pva_result(state, pva_events("introduction", n, params$source))
    },
    params = list(count = count, fields = fields, source = source, user = params),
    requires = unique(c(attr(count, "requires", exact = TRUE), requires)),
    creates = unique(c("sex", "age", creates)),
    description = "Scheduled supplementation, release or immigration with engine-allocated ids.",
    role = .default_role("management")
  )
}

pairing_process <- function(
    eligible,
    capacity = Inf,
    priority = c("id", "lottery", "kinship", "mean_kinship"),
    field = "mate_id",
    name = "pairing",
    requires = character(),
    params = list(),
    max_kinship = Inf,
    by = NULL) {
  if (!is.function(eligible)) {
    .stop("eligible must be a function of (pop, state, context, params)")
  }
  capacity <- .count_function(capacity, "capacity")
  priority <- match.arg(priority)
  limit <- .kinship_limit(max_kinship)
  genetic <- priority %in% c("kinship", "mean_kinship")
  if (!genetic && is.finite(limit)) {
    .stop("max_kinship needs priority = 'kinship' or 'mean_kinship'")
  }
  requirement <- .mating_group_requirement(by)
  if (!.is_name(field)) {
    .stop("field must be one non-empty name")
  }
  pva_process(
    name = name,
    run = structure(function(state, context, params) {
      pop <- state$population
      rows <- .eligible_rows(params$eligible, pop, state, context, params$user)
      females <- rows[pop$sex[rows] == "F"]
      males <- rows[pop$sex[rows] == "M"]
      limit <- params$capacity(state, context, params$user)
      if (!is.numeric(limit) || length(limit) != 1L || is.na(limit) || limit < 0) {
        .stop("capacity must evaluate to one non-negative number")
      }
      n_pairs <- as.integer(min(floor(limit), length(females), length(males)))
      if (params$genetic) .require_kinship(state, "kinship-aware pairing")
      if (!n_pairs) {
        females <- males <- integer()
      } else if (params$genetic || !is.null(params$by)) {
        breeder_cost <- NULL
        if (params$genetic) {
          score <- .kinship_score(.kinship_block(state, females, males))
          score[score > params$max_kinship] <- Inf
        } else {
          if (params$priority == "lottery") {
            females <- females[sample.int(length(females))]
            males <- males[sample.int(length(males))]
          }
          score <- outer(seq_along(females), seq_along(males), "+")
        }
        score <- .restrict_mating_group(score, pop, params$by, females, males)
        all_breed <- n_pairs == length(females) && n_pairs == length(males) && all(is.finite(score))
        if (params$priority == "mean_kinship" && !all_breed) {
          rows <- c(females, males)
          mk <- .kinship_score(.kinship_row_sums(state, rows) / length(pop$id))
          breeder_cost <- outer(mk[seq_along(females)], mk[length(females) + seq_along(males)], "+")
        }
        pairs <- .min_kinship_pairs(score, n_pairs, breeder_cost)
        n_pairs <- nrow(pairs)
        females <- females[pairs[, 1L]]
        males <- males[pairs[, 2L]]
      } else {
        order <- if (params$priority == "id") "id" else "random"
        females <- .pick_rows(females, n_pairs, order)
        males <- .pick_rows(males, n_pairs, order)
        if (order == "random" && n_pairs > 1L) {
          males <- males[sample.int(n_pairs)]
        }
      }
      mate <- rep(NA_integer_, length(pop$id))
      mate[females] <- pop$id[males]
      mate[males] <- pop$id[females]
      state$population[[params$field]] <- mate
      pva_result(
        state,
        pva_events(
          c("pairs_formed", "unpaired_eligible"),
          c(n_pairs, length(rows) - 2L * n_pairs)
        )
      )
    }, resets_mate_field = TRUE),
    params = list(
      eligible = eligible,
      capacity = capacity,
      priority = priority,
      genetic = genetic,
      max_kinship = limit,
      by = by,
      field = field,
      user = params
    ),
    requires = unique(c(
      "population.sex", "population.alive", paste0("population.", field), requirement, requires
    )),
    writes = paste0("population.", field),
    description = "Form monogamous pairs up to a capacity; unpaired eligible individuals remain as floaters.",
    role = .default_role("demography")
  )
}
