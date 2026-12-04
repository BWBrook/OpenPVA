.normalize_sex <- function(sex) {
  if (is.logical(sex)) {
    if (anyNA(sex) || any(sex)) .stop("a logical sex column must contain only FALSE (CSV 'F')")
    return(rep("F", length(sex)))
  }
  as.character(sex)
}

# Age classes may be given as age_min/age_max or as one `age` column holding
# whole ages, "a-b" ranges or an open-ended "a+".
.rate_age_bounds <- function(age) {
  if (is.factor(age)) age <- as.character(age)
  if (is.numeric(age)) {
    return(list(age_min = as.numeric(age), age_max = as.numeric(age)))
  }
  text <- gsub("[[:space:]]", "", as.character(age))
  single <- grepl("^[0-9]+$", text)
  open <- grepl("^[0-9]+\\+$", text)
  range <- grepl("^[0-9]+-[0-9]+$", text)
  if (anyNA(age) || !all(single | open | range)) {
    bad <- text[!(single | open | range)]
    .stop("age must be whole ages, ranges such as \"2-4\" or an open class such as \"5+\"; found \"",
          if (length(bad)) bad[[1L]] else "NA", "\"")
  }
  lower <- as.numeric(sub("[+-].*$", "", text))
  upper <- lower
  upper[open] <- Inf
  upper[range] <- as.numeric(sub("^[0-9]+-", "", text[range]))
  list(age_min = lower, age_max = upper)
}

.rate_key <- function(sex, strata) {
  if (!length(strata)) return(as.character(sex))
  do.call(paste, c(list(as.character(sex)), lapply(unname(strata), as.character), sep = "\r"))
}

.rate_stratum_label <- function(table, row, by) {
  if (!length(by)) return(paste("sex", table$sex[[row]]))
  paste0("sex ", table$sex[[row]], ", ",
         paste0(by, " ", vapply(by, function(field) as.character(table[[field]][[row]]), character(1)),
                collapse = ", "))
}

# Validate a rate table and return it with explicit age_min/age_max and with
# sex "All" expanded to both sexes.
.rate_table <- function(table, value, by = NULL) {
  by <- .field_names(by, "by")
  if (any(by %in% c("sex", "age", "age_min", "age_max", value))) {
    .stop("by must name stratifying columns other than sex, age and the value column")
  }
  has_bounds <- is.data.frame(table) && all(c("age_min", "age_max") %in% names(table))
  has_age <- is.data.frame(table) && "age" %in% names(table)
  if (!is.data.frame(table) || !.is_name(value) || !(has_bounds || has_age) ||
      !all(c("sex", value, by) %in% names(table))) {
    .stop("table must be a data frame with age_min, age_max (or age), sex and the value column",
          if (length(by)) paste0(", plus the by column(s) ", paste(by, collapse = ", ")))
  }
  if (!nrow(table)) {
    .stop("table must have at least one row")
  }
  if (!has_bounds) {
    bounds <- .rate_age_bounds(table$age)
    table$age_min <- bounds$age_min
    table$age_max <- bounds$age_max
  }
  if (!is.numeric(table$age_min) || !is.numeric(table$age_max) ||
      anyNA(table$age_min) || anyNA(table$age_max) ||
      any(table$age_min < 0) || any(table$age_min != floor(table$age_min)) ||
      any(is.finite(table$age_max) & table$age_max != floor(table$age_max)) ||
      any(table$age_max < table$age_min)) {
    .stop("age_min and age_max must be whole, non-negative and ordered (age_max may be Inf)")
  }
  sex <- .normalize_sex(table$sex)
  both <- !is.na(sex) & tolower(sex) == "all"
  if (!all(sex[!both] %in% c("F", "M"))) {
    .stop("sex must be 'F' or 'M', or 'All' for a class shared by both sexes")
  }
  table$sex <- sex
  if (any(both)) {
    shared <- table[both, , drop = FALSE]
    female <- male <- shared
    female$sex <- "F"
    male$sex <- "M"
    table <- rbind(table[!both, , drop = FALSE], female, male)
    rownames(table) <- NULL
  }
  if (!is.numeric(table[[value]]) || anyNA(table[[value]])) {
    .stop(value, " must be non-missing numeric")
  }
  for (field in by) {
    if (anyNA(table[[field]])) .stop("by column ", field, " must be non-missing")
  }
  key <- .rate_key(table$sex, table[by])
  for (group in unique(key)) {
    index <- which(key == group)
    index <- index[order(table$age_min[index])]
    if (length(index) > 1L &&
        any(table$age_min[index][-1L] <= table$age_max[index][-length(index)])) {
      .stop("age classes overlap for ", .rate_stratum_label(table, index[[1L]], by))
    }
  }
  table
}

# Ages with no class between the lowest and highest class of a stratum.
.rate_table_gaps <- function(table, by = NULL) {
  key <- .rate_key(table$sex, table[by])
  gaps <- character()
  for (group in unique(key)) {
    index <- which(key == group)
    index <- index[order(table$age_min[index])]
    if (length(index) < 2L) next
    after <- table$age_max[index][-length(index)] + 1
    before <- table$age_min[index][-1L]
    for (hole in which(before > after)) {
      gaps <- c(gaps, sprintf(
        "%s has no class for age%s %s",
        .rate_stratum_label(table, index[[1L]], by),
        if (before[[hole]] - after[[hole]] > 1) "s" else "",
        if (before[[hole]] - after[[hole]] > 1) {
          paste0(after[[hole]], "-", before[[hole]] - 1)
        } else {
          format(after[[hole]])
        }
      ))
    }
  }
  gaps
}

validate_age_sex_table <- function(table, value, by = NULL) {
  .rate_table(table, value, by)
  invisible(table)
}

.check_rate_coverage <- function(model, state, rates_used, newborn_fields, writes, label, releases) {
  for (spec in rates_used) {
    table <- .rate_table(model$rates[[spec$table]], spec$column, spec$by)
    where <- paste0(label, ": rate(\"", spec$column, "\")")
    gaps <- .rate_table_gaps(table, spec$by)
    if (length(gaps)) .stop(where, " has an age gap: ", gaps[[1L]])

    fields <- c("sex", "age", spec$by)
    unknown <- setdiff(fields, names(state$population))
    if (length(unknown)) .stop(where, " needs population field '", unknown[[1L]], "'")
    occupied <- as.data.frame(state$population[fields], stringsAsFactors = FALSE)
    for (release in releases) {
      if (!all(fields %in% names(release$fields))) next
      values <- release$fields[fields]
      limit <- if (is.numeric(release$count)) release$count else Inf
      # Native releases recycle each field independently. One common period
      # covers every combination, or the actual count if it stops earlier.
      n <- 1
      for (size in unique(lengths(values))) {
        a <- n
        b <- size
        while (b > 0) {
          remainder <- a %% b
          a <- b
          b <- remainder
        }
        n <- min(limit, n / a * size)
        if (n == limit) break
      }
      added <- as.data.frame(lapply(values, rep_len, length.out = n), stringsAsFactors = FALSE)
      occupied <- rbind(occupied, added)
    }
    if (length(newborn_fields)) {
      strata <- if (length(spec$by)) unique(occupied[spec$by, drop = FALSE]) else data.frame(row.names = 1L)
      if (!nrow(strata) && length(spec$by)) strata <- unique(table[spec$by, drop = FALSE])
      for (defaults in newborn_fields) {
        newborn <- strata
        if (length(spec$by)) {
          fixed <- intersect(spec$by, names(defaults))
          if (length(fixed)) newborn[fixed] <- defaults[fixed]
          newborn <- unique(newborn)
        }
        newborn$age <- rep(0L, nrow(newborn))
        for (sex in c("F", "M")) {
          newborn$sex <- rep(sex, nrow(newborn))
          occupied <- rbind(occupied, newborn[fields])
        }
      }
    }
    absent_by <- spec$by[vapply(occupied[spec$by], anyNA, logical(1))]
    if (length(absent_by)) .stop(where, " has missing values for population field '", absent_by[[1L]], "'")
    absent <- setdiff(unique(occupied$sex), table$sex)
    if (length(absent) && spec$missing_sex == "error") {
      .stop(where, " has no rows for sex ", absent[[1L]], ", which the model contains; add them, use sex = \"All\", ",
            "or write rate(\"", spec$column, "\", missing_sex = \"zero\") to treat the rate as zero")
    }
    occupied <- unique(occupied[occupied$sex %in% table$sex, , drop = FALSE])
    classes <- split(seq_len(nrow(table)), .rate_key(table$sex, table[spec$by]))
    keys <- .rate_key(occupied$sex, occupied[spec$by])
    for (key in unique(keys)) {
      rows <- which(keys == key)
      stratum <- .rate_stratum_label(occupied, rows[[1L]], spec$by)
      bands <- classes[[key]]
      if (!length(bands)) .stop(where, " has no rows for ", stratum)
      ages <- occupied$age[rows]
      outside <- which(ages < min(table$age_min[bands]) | ages > max(table$age_max[bands]))
      if (length(outside)) {
        .stop(where, " has no class for ", stratum, " at age ", ages[[outside[[1L]]]],
              ", which the model starts with or creates")
      }
    }
    if ("population.age" %in% writes) {
      fixed_by <- spec$by[!paste0("population.", spec$by) %in% writes]
      terminal <- if (length(fixed_by) == length(spec$by)) classes else
        split(seq_len(nrow(table)), .rate_key(table$sex, table[fixed_by]))
      for (bands in terminal) {
        if (max(table$age_max[bands]) != Inf) {
          .stop(where, " needs an open terminal age class for ", .rate_stratum_label(table, bands[[1L]], fixed_by),
                " because the model has an age step")
        }
      }
    }
  }
  invisible(TRUE)
}

.rates_at_ages <- function(ages, classes, value, sex) {
  index <- findInterval(ages, classes$age_min)
  if (any(index == 0L) || any(ages > classes$age_max[index])) {
    missing <- which(index == 0L | ages > classes$age_max[pmax.int(1L, index)])[[1L]]
    .stop("no ", value, " class covers sex ", sex, " at age ", ages[[missing]])
  }
  classes$value[index]
}

age_sex_rate <- function(table, value, missing_sex = c("error", "zero"), by = NULL) {
  missing_sex <- match.arg(missing_sex)
  table <- .rate_table(table, value, by)
  by <- .field_names(by, "by")
  groups <- split(seq_len(nrow(table)), .rate_key(table$sex, table[by]))
  lookup <- lapply(groups, function(index) {
    index <- index[order(table$age_min[index])]
    list(
      age_min = as.numeric(table$age_min[index]),
      age_max = as.numeric(table$age_max[index]),
      value = as.numeric(table[[value]][index])
    )
  })
  sexes <- unique(table$sex)
  rm(table, groups)
  if (!length(by)) {
    return(function(pop, state, context, params) {
      out <- numeric(length(pop$id))
      for (sex in unique(pop$sex)) {
        classes <- lookup[[sex]]
        if (is.null(classes)) {
          if (missing_sex == "error") .stop(value, " table has no entry for sex ", sex)
          next
        }
        rows <- which(pop$sex == sex)
        out[rows] <- .rates_at_ages(pop$age[rows], classes, value, sex)
      }
      out
    })
  }
  function(pop, state, context, params) {
    out <- numeric(length(pop$id))
    absent <- by[!by %in% names(pop)]
    if (length(absent)) {
      .stop(value, " table is stratified by population field ", absent[[1L]],
            ", which the population does not carry")
    }
    group <- .rate_key(pop$sex, pop[by])
    for (stratum in unique(group)) {
      classes <- lookup[[stratum]]
      rows <- which(group == stratum)
      sex <- pop$sex[[rows[[1L]]]]
      if (is.null(classes)) {
        if (!sex %in% sexes) {
          if (missing_sex == "error") {
            .stop(value, " table has no entry for sex ", sex)
          }
          next
        }
        .stop(value, " table has no entry for sex ", sex, " with ",
              paste0(by, " = ", vapply(by, function(field) {
                as.character(pop[[field]][[rows[[1L]]]])
              }, character(1)), collapse = ", "))
      }
      out[rows] <- .rates_at_ages(pop$age[rows], classes, value, sex)
    }
    out
  }
}
