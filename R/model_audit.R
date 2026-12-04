# Audit views of a pva_model: where every parameter goes, and what the model
# will build, without running a replicate or moving the caller's RNG.

.format_value <- function(value) {
  if (is.matrix(value)) return(sprintf("<%d x %d matrix>", nrow(value), ncol(value)))
  if (is.numeric(value)) return(paste(format(value, digits = 15L, trim = TRUE), collapse = "; "))
  paste(as.character(value), collapse = "; ")
}

.parameter_table <- function(compiled) {
  model <- compiled$model
  labels <- as.character(names(model$params))
  used_by <- vapply(labels, function(name) {
    users <- compiled$consumers[[name]]
    if (!length(users)) return("")
    paste(sprintf("%s%s", compiled$steps$name[users],
                  ifelse(compiled$enabled[users], "", " (disabled)")), collapse = ", ")
  }, character(1))
  status <- ifelse(compiled$live, "active",
                   ifelse(nzchar(used_by), "inactive: only disabled steps use it", "unused"))
  out <- data.frame(
    parameter = labels,
    base = I(unname(model$params)),
    value = I(unname(compiled$params)),
    overridden = labels %in% names(compiled$overrides),
    status = as.character(status),
    used_by = used_by,
    stringsAsFactors = FALSE
  )
  if (!is.null(model$evidence) && ncol(model$evidence)) {
    evidence <- model$evidence
    for (i in which(names(evidence) %in% names(out))) {
      name <- paste0("evidence.", names(evidence)[i])
      while (name %in% names(evidence)) name <- paste0("evidence.", name)
      names(evidence)[i] <- name
    }
    out <- cbind(out, evidence)
  }
  rownames(out) <- NULL
  class(out) <- c("pva_parameters", "data.frame")
  out
}

print.pva_parameters <- function(x, ...) {
  shown <- x
  for (column in intersect(c("base", "value"), names(x))) {
    shown[[column]] <- vapply(x[[column]], .format_value, character(1))
  }
  print.data.frame(shown, ...)
  invisible(x)
}

describe_parameters <- function(model, overrides = list()) {
  .parameter_table(.with_rng_restored(.compile_model(model, overrides)))
}

# Female rates by age for a deterministic life-table check of the authored
# rates. Formulas may use parameters, age and rate() only.
.model_life_table <- function(compiled, spec) {
  if (!is.list(spec) || !all(c("survival", "fecundity") %in% names(spec)) ||
      !all(names(spec) %in% c("survival", "fecundity", "timing", "plus_group", "max_age"))) {
    .stop("life_table must be a list with survival and fecundity (formulas or numeric vectors), ",
          "and optionally timing, plus_group and max_age")
  }
  model <- compiled$model
  max_age <- spec$max_age
  if (is.null(max_age)) {
    bounds <- unlist(lapply(names(model$rates), function(name) {
      table <- model$rates[[name]]
      if (all(c("age_min", "age_max") %in% names(table))) table$age_min
      else if ("age" %in% names(table)) .rate_age_bounds(table$age)$age_min
    }))
    if (!length(bounds)) .stop("life_table needs max_age when the model has no rate table")
    max_age <- max(bounds)
  }
  max_age <- .as_count(max_age, "max_age")
  females <- pva_population(sex = rep("F", max_age + 1L), age = seq.int(0L, max_age))
  vocabulary <- .vocabulary(compiled$params, c("id", "sex", "age"), character(), model$rates,
                            paste0("model '", model$name, "' life table"))
  evaluate <- function(value, label) {
    value <- .capture(value)
    if (!inherits(value, "pva_formula")) return(value)
    compiled <- .compile_formula(value, vocabulary, frame = "individual", numeric = TRUE,
                                 fold = "never", label = paste0("life_table ", label))
    out <- compiled$value(females, NULL, list(time = 0L, dt = model$settings$dt), NULL)
    rep_len(as.numeric(out), max_age + 1L)
  }
  survival <- evaluate(spec$survival, "survival")
  fecundity <- evaluate(spec$fecundity, "fecundity")
  metrics <- life_table_metrics(
    survival, fecundity,
    timing = if (is.null(spec$timing)) "post_breeding" else spec$timing,
    plus_group = if (is.null(spec$plus_group)) TRUE else spec$plus_group
  )
  c(list(age = seq.int(0L, max_age), survival = survival, fecundity = fecundity), metrics)
}

describe_model <- function(model, overrides = list(), life_table = NULL) {
  compiled <- .with_rng_restored(.compile_model(model, overrides))
  population <- compiled$state$population
  settings <- model$settings
  custom <- setdiff(names(population), .reserved_fields)
  cohorts <- if (length(population$id)) {
    counts <- as.data.frame(table(sex = population$sex, age = population$age),
                            responseName = "n", stringsAsFactors = FALSE)
    counts$age <- as.integer(counts$age)
    counts <- counts[counts$n > 0L, , drop = FALSE]
    counts <- counts[order(counts$sex, counts$age), , drop = FALSE]
    rownames(counts) <- NULL
    counts
  } else data.frame(sex = character(), age = integer(), n = integer())
  parameters <- .parameter_table(compiled)
  audit <- list(
    name = model$name,
    settings = c(settings[c("n_steps", "dt", "pedigree", "n_loci")],
                 list(mate_field = if (is.null(settings$mate_field)) NA_character_ else settings$mate_field)),
    n_initial = length(population$id),
    initial = cohorts,
    fields = data.frame(
      field = custom,
      type = vapply(population[custom], typeof, character(1)),
      default = vapply(custom, function(field) {
        if (field %in% names(model$fields)) .format_value(model$fields[[field]]) else "(from init)"
      }, character(1)),
      stringsAsFactors = FALSE, row.names = NULL
    ),
    globals = names(compiled$state$globals),
    steps = compiled$steps,
    parameters = parameters,
    unused = parameters$parameter[parameters$status == "unused"],
    life_table = if (!is.null(life_table)) .model_life_table(compiled, life_table)
  )
  class(audit) <- "pva_model_audit"
  audit
}

print.pva_model_audit <- function(x, ...) {
  settings <- x$settings
  cat(sprintf(
    "<pva_model audit '%s' | %d intervals (dt = %g) | N0 = %d | pedigree: %s%s%s>\n",
    x$name, settings$n_steps, settings$dt, x$n_initial, if (settings$pedigree) "on" else "off",
    if (settings$n_loci > 0L) sprintf(" | loci: %d", settings$n_loci) else "",
    if (!is.na(settings$mate_field)) sprintf(" | mate_field: %s", settings$mate_field) else ""
  ))
  if (x$n_initial) {
    by_sex <- tapply(x$initial$n, x$initial$sex, sum)
    cat(sprintf("Initial population: %s; ages %d-%d\n",
                paste(sprintf("%d %s", by_sex, names(by_sex)), collapse = ", "),
                min(x$initial$age), max(x$initial$age)))
  }
  if (nrow(x$fields)) {
    cat(sprintf("Custom fields: %s\n",
                paste(sprintf("%s (%s, default %s)", x$fields$field, x$fields$type, x$fields$default),
                      collapse = "; ")))
  }
  cat("\nSteps:\n")
  steps <- x$steps
  for (i in seq_len(nrow(steps))) {
    cat(sprintf("  %2d. %s [%s]%s%s\n", steps$step[[i]], steps$name[[i]], steps$type[[i]],
                if (steps$enabled[[i]]) "" else "  (disabled)",
                if (steps$when[[i]] != "every interval") paste0("  when ", steps$when[[i]]) else ""))
    if (nzchar(steps$equations[[i]])) cat(sprintf("        %s\n", steps$equations[[i]]))
    if (nzchar(steps$parameters[[i]])) cat(sprintf("        with %s\n", steps$parameters[[i]]))
  }
  cat("\nParameters:\n")
  print(x$parameters, row.names = FALSE, right = FALSE)
  if (length(x$unused)) {
    cat(sprintf("\nDeclared but unused: %s\n", paste(x$unused, collapse = ", ")))
  }
  if (!is.null(x$life_table)) {
    table <- x$life_table
    cat(sprintf(
      "\nFemale life table from the authored rates: lambda = %.4f, R0 = %.3f, generation time = %.2f\n",
      table$lambda, table$R0, table$generation_time
    ))
  }
  invisible(x)
}
