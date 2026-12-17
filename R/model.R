# The pva_model() authoring layer: separated inputs, an ordered list of step
# specifications and a compiler that turns both into the standard process list
# and scenario_spec(). A model is a plain value; nothing here keeps state.

.syntactic <- function(names) {
  !is.na(names) & nzchar(names) & make.names(names) == names
}

# Parameters arrive as a named list or as an evidence table with one row per
# parameter. Returns the values and, for a table, its other columns.
.model_params <- function(params) {
  if (is.data.frame(params)) {
    key <- intersect(c("parameter", "name", "param"), names(params))
    if (!length(key) || !"value" %in% names(params)) {
      .stop("a parameter table needs a 'parameter' (or 'name') column and a 'value' column")
    }
    key <- key[[1L]]
    labels <- as.character(params[[key]])
    raw <- params$value
    values <- as.list(if (is.factor(raw)) as.character(raw) else raw)
    for (i in seq_along(values)) {
      cell <- values[[i]]
      type <- if ("type" %in% names(params)) as.character(params$type[[i]]) else NA_character_
      if (is.na(type) || !nzchar(type)) {
        if (is.character(cell)) values[[i]] <- utils::type.convert(cell, as.is = TRUE)
      } else {
        value <- switch(type, character = as.character(cell), logical = as.logical(cell),
                        numeric = suppressWarnings(as.numeric(cell)),
                        double = suppressWarnings(as.double(cell)),
                        integer = suppressWarnings(as.integer(cell)))
        if (is.null(value) || anyNA(value) ||
            (type == "integer" && value != suppressWarnings(as.double(cell)))) {
          .stop("parameter '", labels[[i]], "' has invalid ", type, " value '", cell, "'")
        }
        values[[i]] <- value
      }
    }
    names(values) <- labels
    evidence <- params[-match(c(key, "value"), names(params))]
    rownames(evidence) <- NULL
  } else if (is.list(params)) {
    values <- params
    evidence <- NULL
  } else {
    .stop("params must be a named list or a parameter table (data frame)")
  }
  labels <- names(values)
  if (length(values) && (is.null(labels) || !all(.syntactic(labels)) || anyDuplicated(labels))) {
    bad <- if (is.null(labels)) "(unnamed)" else labels[!.syntactic(labels) | duplicated(labels)]
    .stop("parameter names must be unique, syntactic R names; check: ",
          paste(utils::head(unique(bad), 3L), collapse = ", "))
  }
  for (label in labels) {
    value <- values[[label]]
    if (is.null(value) || !is.atomic(value) || !length(value) || is.object(value) ||
        (length(value) == 1L && is.na(value))) {
      .stop("parameter '", label, "' must be a non-missing number, flag, text value, vector or matrix")
    }
  }
  list(values = values, evidence = evidence)
}

cohort_population <- function(counts, ...) {
  if (!is.data.frame(counts) || !"age" %in% names(counts)) {
    .stop("counts must be a data frame with an age column and either (sex, n) or (females, males)")
  }
  long <- all(c("sex", "n") %in% names(counts))
  wide <- all(c("females", "males") %in% names(counts))
  if (long == wide) {
    .stop("counts must hold either the columns (age, sex, n) or (age, females, males)")
  }
  whole <- function(x, label) {
    if (!is.numeric(x) || anyNA(x) || any(!is.finite(x)) || any(x < 0) || any(x != floor(x))) {
      .stop("cohort ", label, " must be non-negative whole numbers without gaps or NA")
    }
    as.integer(x)
  }
  age <- whole(counts$age, "ages")
  count_columns <- if (long) c("sex", "n") else c("females", "males")
  extra <- counts[setdiff(names(counts), c("age", count_columns))]
  if (long) {
    sex <- .normalize_sex(counts$sex)
    if (!all(sex %in% c("F", "M"))) .stop("cohort sex must be 'F' or 'M'")
    n <- whole(counts$n, "counts")
    rows <- rep(seq_len(nrow(counts)), n)
    sexes <- sex[rows]
  } else {
    females <- whole(counts$females, "counts")
    males <- whole(counts$males, "counts")
    rows <- c(rep(seq_len(nrow(counts)), females), rep(seq_len(nrow(counts)), males))
    sexes <- rep(c("F", "M"), c(sum(females), sum(males)))
  }
  if (!length(rows)) .stop("the cohort table describes no individuals")
  fields <- lapply(extra, function(column) {
    if (is.factor(column)) column <- as.character(column)
    column[rows]
  })
  do.call(pva_population, c(list(sex = sexes, age = age[rows]), fields, list(...)))
}

# Turn any accepted `init` into a population (or keep a function for later).
.model_population <- function(init, fields) {
  if (is.function(init)) {
    if (length(formals(init))) .stop("an init function must take no arguments")
    return(init)
  }
  population <- if (is.data.frame(init) &&
                    (("n" %in% names(init) && "sex" %in% names(init)) ||
                     all(c("females", "males") %in% names(init)))) {
    cohort_population(init)
  } else if (is.data.frame(init) || is.list(init)) {
    if (inherits(init, "pva_state")) {
      .stop("init must be a population, cohort table or function, not a pva_state; ",
            "set pedigree, n_loci and mate_field on pva_model()")
    }
    .as_population(init)
  } else {
    .stop("init must be a cohort-count table, a founder table, a pva_population() or a function")
  }
  n <- length(population$id)
  for (field in setdiff(names(fields), names(population))) {
    population[[field]] <- rep(fields[[field]], n)
  }
  for (field in intersect(names(fields), names(population))) {
    if (!identical(typeof(population[[field]]), typeof(fields[[field]]))) {
      .stop("field '", field, "' has default type ", typeof(fields[[field]]),
            " but the initial population stores ", typeof(population[[field]]),
            "; declare the default with the same type (for example NA_integer_ or 0L)")
    }
  }
  .validate_population(population)
}

pva_model <- function(
    params = list(),
    rates = NULL,
    init,
    n_steps,
    fields = list(),
    globals = list(),
    name = "model",
    dt = 1,
    pedigree = FALSE,
    n_loci = 0L,
    mate_field = NULL,
    initial_census = TRUE) {
  parsed <- .model_params(params)
  if (is.data.frame(rates)) rates <- list(rates = rates)
  if (!is.null(rates) &&
      (!is.list(rates) || !length(rates) || is.null(names(rates)) || any(!nzchar(names(rates))) ||
       anyDuplicated(names(rates)) || !all(vapply(rates, is.data.frame, logical(1))))) {
    .stop("rates must be a vital-rate data frame or a uniquely named list of data frames")
  }
  if (!is.list(fields) || (length(fields) && (is.null(names(fields)) ||
      !all(.syntactic(names(fields))) || anyDuplicated(names(fields))))) {
    .stop("fields must be a uniquely named list of default values, such as list(mate_id = NA_integer_)")
  }
  for (field in names(fields)) {
    value <- fields[[field]]
    if (field %in% .reserved_fields) {
      .stop("fields cannot redefine the core field '", field, "'")
    }
    if (!is.atomic(value) || is.null(value) || length(value) != 1L || !is.null(attributes(value)) ||
        (is.logical(value) && is.na(value))) {
      .stop("field '", field, "' needs one typed default value; an untyped NA is ambiguous, ",
            "so write NA_integer_, NA_real_ or NA_character_")
    }
  }
  if (!is.list(globals) || (length(globals) && (is.null(names(globals)) ||
      !all(.syntactic(names(globals))) || anyDuplicated(names(globals))))) {
    .stop("globals must be a uniquely named list of initial shared values")
  }
  if (!.is_name(name)) .stop("name must be one non-empty character value")
  if (!is.numeric(dt) || length(dt) != 1L || !is.finite(dt) || dt <= 0) {
    .stop("dt must be one positive number")
  }
  if (!.is_flag(pedigree)) .stop("pedigree must be TRUE or FALSE")
  if (!is.null(mate_field) && !.is_name(mate_field)) .stop("mate_field must be NULL or one field name")
  if (!.is_flag(initial_census) && !.is_name(initial_census)) {
    .stop("initial_census must be TRUE, FALSE or the name of a census step")
  }
  model <- structure(
    list(
      name = name,
      params = parsed$values,
      evidence = parsed$evidence,
      rates = rates,
      init = .model_population(init, fields),
      fields = fields,
      globals = globals,
      settings = list(
        n_steps = .as_count(n_steps, "n_steps", minimum = 1),
        dt = as.numeric(dt),
        pedigree = pedigree,
        n_loci = .as_count(n_loci, "n_loci"),
        mate_field = mate_field,
        initial_census = initial_census
      ),
      steps = list()
    ),
    class = "pva_model"
  )
  .preview_state(model)
  model
}

# The initial state, built exactly as a hand-written init_fun would build it.
.model_state <- function(model) {
  settings <- model$settings
  initial <- if (is.function(model$init)) model$init() else model$init
  if (inherits(initial, "pva_state")) {
    if (settings$pedigree || settings$n_loci > 0L || !is.null(settings$mate_field) ||
        length(model$globals)) {
      .stop("an init function that returns a pva_state() already fixes pedigree, loci, ",
            "mate_field and globals; do not also set them on pva_model()")
    }
    if (length(model$fields)) {
      initial$population <- .model_population(initial$population, model$fields)
      if (!is.null(initial$sires$records)) {
        initial$sires$records <- .model_population(initial$sires$records, model$fields)
      }
    }
    return(.validate_state(initial, at_entry = TRUE))
  }
  if (is.function(model$init)) initial <- .model_population(initial, model$fields)
  pva_state(initial, globals = model$globals, pedigree = settings$pedigree,
            n_loci = settings$n_loci, mate_field = settings$mate_field)
}

.preview_state <- function(model) {
  inputs <- model[c("init", "globals", "settings", "fields")]
  .preview_call(.model_state, list(model = inputs), user_code = is.function(model$init))
}

.model_init_fun <- function(model) {
  scope <- new.env(parent = .namespace())
  scope$model <- model[c("init", "globals", "settings", "fields")]
  init_fun <- function() .model_state(model)
  environment(init_fun) <- scope
  init_fun
}

.check_model <- function(model) {
  if (!inherits(model, "pva_model")) {
    .stop("model must be created by pva_model(); start a pipeline with pva_model(...) |> step_*()")
  }
  invisible(model)
}

print.pva_model <- function(x, ...) {
  settings <- x$settings
  n <- if (is.function(x$init)) NA_integer_ else length(x$init$id)
  cat(sprintf(
    "<pva_model '%s' | %d steps over %d interval%s (dt = %g) | N0 = %s | %d parameter%s%s%s>\n",
    x$name, length(x$steps), settings$n_steps, if (settings$n_steps == 1L) "" else "s",
    settings$dt, if (is.na(n)) "init function" else format(n),
    length(x$params), if (length(x$params) == 1L) "" else "s",
    if (settings$pedigree) " | pedigree" else "",
    if (settings$n_loci > 0L) sprintf(" | %d loci", settings$n_loci) else ""
  ))
  for (i in seq_along(x$steps)) {
    step <- x$steps[[i]]
    shown <- step$args[!vapply(step$args, is.null, logical(1))]
    if (!is.null(names(step$written))) shown <- shown[names(shown) %in% c(names(step$written), "variables")]
    if (step$type == "environment") shown <- shown$variables
    text <- vapply(names(shown), function(name) {
      paste0(name, " = ", .step_text(step, name, shown[[name]]))
    }, character(1))
    modifiers <- c(
      if (!isTRUE(step$when)) paste0("when = ", .deparse_authored(step$when)),
      if (!isTRUE(step$enabled)) paste0("enabled = ", .deparse_authored(step$enabled))
    )
    cat(sprintf("  %2d. %s [%s]%s%s\n", i, step$name, step$type,
                if (length(text)) paste0("  ", paste(text, collapse = ", ")) else "",
                if (length(modifiers)) paste0("  {", paste(modifiers, collapse = ", "), "}") else ""))
  }
  invisible(x)
}

# ---- step builders --------------------------------------------------------

.add_step <- function(model, type, name, args, when = TRUE, enabled = TRUE,
                      requires = character(), uses = NULL) {
  .check_model(model)
  if (!.is_name(name)) .stop("step name must be one non-empty character value")
  when <- .capture(when)
  enabled <- .capture(enabled)
  if (!inherits(enabled, "pva_formula") && !.is_flag(enabled)) {
    .stop("step '", name, "': enabled must be TRUE, FALSE or a formula naming a flag parameter, ",
          "such as ~releases")
  }
  if (!inherits(when, "pva_formula") && !is.function(when) && !.is_flag(when) &&
      !(is.numeric(when) && !anyNA(when))) {
    .stop("step '", name, "': when must be TRUE, zero-based interval numbers, a formula or a function")
  }
  requires <- .field_names(requires, paste0("step '", name, "' requires"))
  if (!is.null(uses)) uses <- .field_names(uses, paste0("step '", name, "' uses"))
  unknown <- setdiff(uses, names(model$params))
  if (length(unknown)) {
    .stop("step '", name, "' declares unknown parameter '", unknown[[1L]], "'",
          .did_you_mean(unknown[[1L]], names(model$params)))
  }
  # The text of the calling step_*() arguments, kept only to label R callbacks.
  written <- tryCatch({
    call <- match.call(sys.function(-1L), sys.call(-1L), expand.dots = TRUE)
    vapply(as.list(call)[-1L], function(part) {
      text <- paste(deparse(part, width.cutoff = 500L), collapse = " ")
      if (nchar(text) > 80L) paste0(substr(text, 1L, 77L), "...") else text
    }, character(1))
  }, error = function(e) character())
  written <- written[names(written) != "model"]
  model$steps[[length(model$steps) + 1L]] <- list(
    type = type, name = name, args = lapply(args, .capture),
    when = when, enabled = enabled, requires = requires, uses = uses, written = written
  )
  model
}

step_environment <- function(model, ..., name = "environment", when = TRUE, enabled = TRUE,
                             requires = character(), uses = NULL) {
  variables <- list(...)
  if (!length(variables) || is.null(names(variables)) || !all(.syntactic(names(variables))) ||
      anyDuplicated(names(variables))) {
    .stop("step_environment() needs named variables, for example step_environment(weather = env_ar1(sd = 0.3))")
  }
  .add_step(model, "environment", name, list(variables = variables), when, enabled, requires, uses)
}

step_catastrophe <- function(model, probability, mortality = NULL, eligible = NULL,
                             name = "catastrophe", global = name, when = TRUE, enabled = TRUE,
                             requires = character(), uses = NULL) {
  .add_step(model, "catastrophe", name,
            list(probability = probability, mortality = mortality, eligible = eligible,
                 global = global), when, enabled, requires, uses)
}

step_survival <- function(model, probability, eligible = NULL, cause = "natural", stage = NULL,
                          post_share = NULL, field = "survival_draw",
                          name = if (is.null(stage)) "survival" else paste0("survival_", stage),
                          when = TRUE, enabled = TRUE, requires = character(), uses = NULL) {
  if (is.null(stage)) {
    if (!is.null(post_share)) .stop("post_share applies only to a staged survival step; set stage")
    return(.add_step(model, "survival", name,
                     list(probability = probability, eligible = eligible, cause = cause),
                     when, enabled, requires, uses))
  }
  if (!is.null(eligible)) .stop("a staged survival step applies to every individual; omit eligible")
  if (is.null(post_share)) .stop("a staged survival step needs post_share")
  .add_step(model, "staged_survival", name,
            list(probability = probability, post_share = post_share, stage = stage,
                 field = field, cause = cause), when, enabled, requires, uses)
}

step_age <- function(model, increment = 1L, name = "age", when = TRUE, enabled = TRUE,
                     uses = NULL) {
  .add_step(model, "age", name, list(increment = increment), when, enabled, uses = uses)
}

step_pairing <- function(model, eligible, capacity = Inf, priority = "id", max_kinship = Inf,
                         by = NULL, field = "mate_id", name = "pairing", when = TRUE,
                         enabled = TRUE, requires = character(), uses = NULL) {
  .add_step(model, "pairing", name,
            list(eligible = eligible, capacity = capacity, priority = priority,
                 max_kinship = max_kinship, by = by, field = field), when, enabled, requires, uses)
}

step_mating <- function(model, eligible = NULL, male_capacity = Inf, weights = NULL, by = NULL,
                        field = "mate_id", clear = TRUE, name = "mating", when = TRUE,
                        enabled = TRUE, requires = character(), uses = NULL) {
  .add_step(model, "mating", name,
            list(eligible = eligible, male_capacity = male_capacity, weights = weights,
                 by = by, field = field, clear = clear), when, enabled, requires, uses)
}

step_reproduction <- function(model, breeding_probability, litter_size, offspring_sex,
                              mate = NULL, require_mate = !is.null(mate), newborn_fields = NULL,
                              inherit = character(), name = "reproduction", when = TRUE,
                              enabled = TRUE, requires = character(), uses = NULL) {
  .add_step(model, "reproduction", name,
            list(breeding_probability = breeding_probability, litter_size = litter_size,
                 offspring_sex = offspring_sex, mate = mate, require_mate = require_mate,
                 newborn_fields = newborn_fields, inherit = inherit), when, enabled, requires, uses)
}

step_dispersal <- function(model, transition = NULL, destination = NULL, patches = NULL,
                           eligible = NULL, count = NULL, weights = NULL, field = "patch_id",
                           name = "dispersal", when = TRUE, enabled = TRUE,
                           requires = character(), uses = NULL) {
  if (is.null(transition) == is.null(destination)) {
    .stop("step_dispersal() needs either a transition matrix or a destination rule")
  }
  if (!is.null(transition)) {
    if (!is.null(patches) || !is.null(count) || !is.null(weights)) {
      .stop("a transition matrix names its own patches and moves every eligible individual; ",
            "use destination for count- or weight-targeted moves")
    }
    return(.add_step(model, "markov_dispersal", name,
                     list(transition = transition, eligible = eligible, field = field),
                     when, enabled, requires, uses))
  }
  .add_step(model, "dispersal", name,
            list(destination = destination, patches = patches, eligible = eligible,
                 field = field, count = count, weights = weights), when, enabled, requires, uses)
}

step_survey <- function(model, detection, eligible = NULL, field = "survey", name = "survey",
                        when = TRUE, enabled = TRUE, requires = character(), uses = NULL) {
  .add_step(model, "survey", name,
            list(detection = detection, eligible = eligible, field = field),
            when, enabled, requires, uses)
}

step_remove <- function(model, count = NULL, probability = NULL, select = NULL, eligible = NULL,
                        weights = NULL, order = "random", cause = "removal", name = "removal",
                        when = TRUE, enabled = TRUE, requires = character(), uses = NULL) {
  .add_step(model, "removal", name,
            list(count = count, probability = probability, select = select, eligible = eligible,
                 order = order, cause = cause, weights = weights), when, enabled, requires, uses)
}

step_ceiling <- function(model, capacity, eligible = NULL, weights = NULL, cause = "ceiling",
                         name = "ceiling", when = TRUE, enabled = TRUE, requires = character(), uses = NULL) {
  .add_step(model, "ceiling", name,
            list(capacity = capacity, eligible = eligible, cause = cause, weights = weights),
            when, enabled, requires, uses)
}

step_introduce <- function(model, count, fields, source = "introduction",
                           name = "introduction", when = TRUE, enabled = TRUE,
                           requires = character(), uses = NULL) {
  .add_step(model, "introduction", name,
            list(count = count, fields = fields, source = source), when, enabled, requires, uses)
}

step_assign <- function(model, field, value, count = NULL, probability = NULL, select = NULL,
                        eligible = NULL, weights = NULL, order = "random", event = "assigned",
                        name = "assign", when = TRUE, enabled = TRUE, requires = character(),
                        uses = NULL, role = NULL) {
  .add_step(model, "assign", name,
            list(field = field, value = value, count = count, probability = probability,
                 select = select, eligible = eligible, order = order, weights = weights,
                 event = event, role = role), when, enabled, requires, uses)
}

step_census <- function(model, metrics = NULL, name = "census", when = TRUE, enabled = TRUE,
                        requires = character(), uses = NULL) {
  .add_step(model, "census", name, list(metrics = metrics), when, enabled, requires, uses)
}

step_process <- function(model, process, enabled = TRUE, when = TRUE, uses = NULL) {
  .check_model(model)
  if (inherits(process, "pva_process")) {
    name <- process$name
  } else if (is.function(process) && length(formals(process)) == 1L) {
    name <- "process"
  } else {
    .stop("process must be a pva_process (from any OpenPVA constructor or pva_process()) ",
          "or a function of one argument, params, that returns one")
  }
  .add_step(model, "process", name, list(process = process), when, enabled, uses = uses)
}

# ---- compilation ----------------------------------------------------------

# How each argument of a native constructor is resolved:
#   prob / rate / weight / flag / metric  per-individual callbacks
#   chance / count / variable             callbacks of (state, context, params)
#   const                                 a value needed when the model is built
#   value / rows                          callbacks of (rows, pop, ...)
#   helper                                litter, sex and mate helpers
.step_specs <- list(
  survival = list(constructor = "survival_process",
                  kinds = c(probability = "prob", eligible = "flag")),
  staged_survival = list(constructor = "staged_survival_process",
                         kinds = c(probability = "prob", post_share = "const")),
  age = list(constructor = "age_process", kinds = c(increment = "const")),
  catastrophe = list(constructor = "catastrophe_process",
                     kinds = c(probability = "chance", mortality = "prob", eligible = "flag")),
  environment = list(constructor = "environment_process", kinds = character()),
  pairing = list(constructor = "pairing_process",
                 kinds = c(eligible = "flag", capacity = "count", max_kinship = "const")),
  mating = list(constructor = "mating_process", native_when = TRUE,
                kinds = c(eligible = "flag", male_capacity = "count", weights = "weight")),
  reproduction = list(constructor = "reproduction_process",
                      kinds = c(breeding_probability = "prob", litter_size = "helper",
                                offspring_sex = "helper", mate = "helper")),
  dispersal = list(constructor = "dispersal_process",
                   kinds = c(destination = "rows", patches = "const", eligible = "flag",
                             count = "count", weights = "weight")),
  markov_dispersal = list(constructor = "markov_dispersal_process",
                          kinds = c(transition = "const", eligible = "flag")),
  survey = list(constructor = "survey_process", native_when = TRUE,
                kinds = c(detection = "prob", eligible = "flag")),
  removal = list(constructor = "removal_process",
                 kinds = c(count = "count", probability = "prob", select = "flag",
                           eligible = "flag", weights = "weight")),
  ceiling = list(constructor = "ceiling_process",
                 kinds = c(capacity = "count", eligible = "flag", weights = "weight")),
  introduction = list(constructor = "introduction_process", kinds = c(count = "count")),
  assign = list(constructor = "assign_process",
                kinds = c(value = "value", count = "count", probability = "prob",
                          select = "flag", eligible = "flag", weights = "weight",
                          role = "const")),
  census = list(constructor = "census_process", kinds = character())
)

.helper_kinds <- list(
  env_ar1 = c(sd = "const", phi = "const", cor = "const", names = "const"),
  env_trend = c(level = "trend", anomaly = "const"),
  spatial_correlation = c(patches = "const", rho = "const", distances = "const", scale = "const"),
  litter_poisson = c(mean = "rate"),
  litter_binomial = c(size = "const", mean = "rate", min_size = "const"),
  litter_categorical = c(sizes = "const", probabilities = "rate"),
  offspring_sex_bernoulli = c(female_probability = "prob"),
  mate_random = c(eligible = "flag"),
  mate_min_kinship = c(eligible = "flag", max_kinship = "const", ties = "const", by = "const"),
  survey_quota = c(rule = "rule", field = "const", on_skip = "skip")
)

.kind_options <- list(
  prob = list(frame = "individual", numeric = TRUE, fold = "allow"),
  rate = list(frame = "individual", numeric = TRUE, fold = "allow"),
  weight = list(frame = "individual", numeric = TRUE, fold = "never"),
  flag = list(frame = "individual", numeric = FALSE, fold = "never"),
  metric = list(frame = "individual", numeric = FALSE, fold = "never"),
  chance = list(frame = "scalar", numeric = TRUE, fold = "allow"),
  count = list(frame = "scalar", numeric = TRUE, fold = "allow"),
  variable = list(frame = "scalar", numeric = FALSE, fold = "never"),
  when = list(frame = "scalar", numeric = FALSE, fold = "allow"),
  const = list(frame = "scalar", numeric = FALSE, fold = "require"),
  value = list(frame = "rows", numeric = FALSE, fold = "allow"),
  rows = list(frame = "rows", numeric = FALSE, fold = "never"),
  trend = list(frame = "trend", numeric = FALSE, fold = "allow"),
  rule = list(frame = "rule", numeric = FALSE, fold = "never"),
  skip = list(frame = "rule", numeric = FALSE, fold = "allow")
)

.helper_fn <- function(fn, inputs = character()) {
  attr(fn, "pva_helper") <- inputs
  fn
}

.empty_resolution <- function(value = NULL) {
  list(value = value, uses = character(), requires = character(), equation = NULL,
       native = FALSE, opaque = FALSE, rates = list(), quotas = character())
}

.merge_resolution <- function(into, from) {
  into$uses <- unique(c(into$uses, from$uses))
  into$requires <- unique(c(into$requires, from$requires))
  into$native <- into$native || isTRUE(from$native)
  into$opaque <- into$opaque || isTRUE(from$opaque)
  into$quotas <- unique(c(into$quotas, from$quotas))
  into$rates <- c(into$rates, from$rates)
  into
}

.check_probability <- function(value, label) {
  if (is.numeric(value) && (anyNA(value) || any(value < 0 | value > 1))) {
    bad <- value[is.na(value) | value < 0 | value > 1][[1L]]
    .stop(label, ": a probability must lie in [0, 1], but the value is ", format(bad))
  }
  invisible(value)
}

# Resolve one authored value into what the native constructor expects.
.resolve <- function(value, kind, vocabulary, label) {
  if (is.null(value)) return(.empty_resolution())
  options <- .kind_options[[kind]]
  if (inherits(value, "pva_formula")) {
    if (kind == "helper") {
      .stop(label, ": needs a helper such as litter_poisson(~rate(\"litter_mean\")), ",
            "offspring_sex_bernoulli(0.5) or mate_random(~age >= 2), not a bare formula")
    }
    compiled <- .compile_formula(value, vocabulary, frame = options$frame,
                                 numeric = options$numeric, fold = options$fold, label = label,
                                 probability = kind %in% c("prob", "chance"))
    out <- .empty_resolution(compiled$value)
    out$uses <- compiled$uses
    out$requires <- compiled$requires
    out$equation <- compiled$equation
    out$rates <- compiled$rates
    if (compiled$constant && kind %in% c("prob", "chance")) .check_probability(compiled$value, label)
    return(out)
  }
  if (inherits(value, "pva_deferred")) {
    kinds <- .helper_kinds[[value$helper]]
    out <- .empty_resolution()
    args <- value$args
    for (name in names(args)) {
      inner <- kinds[[name]]
      part <- .resolve(args[[name]], if (is.null(inner)) "const" else inner, vocabulary,
                       paste0(label, " ", value$helper, "(", name, ")"))
      args[name] <- list(part$value)
      out <- .merge_resolution(out, part)
    }
    helper <- get(value$helper, envir = .namespace(), inherits = FALSE)
    out$value <- tryCatch(do.call(helper, args), error = function(e) {
      .stop(label, ": ", .deparse_authored(value), " failed: ", conditionMessage(e))
    })
    out$requires <- unique(c(out$requires, attr(out$value, "requires", exact = TRUE)))
    out$quotas <- unique(c(out$quotas, attr(out$value, "survey_field", exact = TRUE)))
    out$equation <- .deparse_authored(value)
    return(out)
  }
  out <- .empty_resolution(value)
  if (is.function(value)) {
    used <- .params_used(value)
    out$uses <- intersect(used$names, names(vocabulary$params))
    out$native <- length(used$names) > 0L || used$opaque
    out$opaque <- used$opaque
    out$requires <- attr(value, "requires", exact = TRUE)
    out$quotas <- attr(value, "survey_field", exact = TRUE)
    out$equation <- "<R function>"
    return(out)
  }
  if (kind %in% c("prob", "chance", "rate") && is.logical(value)) out$value <- .as_prob_numeric(value)
  if (kind %in% c("prob", "chance")) .check_probability(out$value, label)
  out$equation <- .deparse_authored(value)
  out
}

.step_text <- function(step, argument, value) {
  written <- step$written
  if (is.function(value) && !is.null(names(written)) && argument %in% names(written)) {
    return(written[[argument]])
  }
  .deparse_authored(value)
}

.step_label <- function(index, step, argument = NULL) {
  paste0("step ", index, " '", step$name, "'", if (!is.null(argument)) paste0(" (", argument, ")"))
}

.resolve_flag <- function(enabled, vocabulary, label) {
  if (.is_flag(enabled)) return(list(value = enabled, uses = character()))
  resolved <- .compile_formula(enabled, vocabulary, frame = "scalar", fold = "require",
                               label = paste0(label, " (enabled)"))
  value <- resolved$value
  if (is.numeric(value) && length(value) == 1L && value %in% c(0, 1)) value <- value == 1
  if (!.is_flag(value)) {
    .stop(label, ": enabled = ", resolved$equation, " must give one TRUE or FALSE, not ",
          paste(format(resolved$value), collapse = " "))
  }
  list(value = value, uses = resolved$uses)
}

.scheduled_run <- function(run, when, user, reset) {
  force(run)
  force(when)
  force(user)
  force(reset)
  function(state, context, params) {
    if (when(state, context, user)) return(run(state, context, params))
    if (!is.null(reset)) state$globals[[reset]] <- FALSE
    pva_result(state)
  }
}

.survey_schedule <- function(when, user, visit) {
  force(when)
  force(user)
  force(visit)
  function(state, context, params) when(state, context, user) && visit(state, context, params)
}

.schedule_process <- function(process, schedule, user, reset = NULL) {
  if (isTRUE(schedule)) return(process)
  when <- .when_function(schedule)
  if (.is_survey_process(process)) {
    process$params$when <- .survey_schedule(when, user, process$params$when)
  } else {
    run <- .scheduled_run(process$run, when, user, reset)
    if (!is.null(reset)) attr(run, "catastrophe_flag") <- reset
    if (identical(process$run, .update_inbreeding_proxy)) attr(run, "inbreeding_proxy") <- TRUE
    process$run <- run
  }
  process
}

.with_field_defaults <- function(callback, defaults) {
  if (!length(defaults)) return(callback)
  force(callback)
  force(defaults)
  function(...) {
    supplied <- callback(...)
    if (!is.list(supplied) || (length(supplied) && is.null(names(supplied)))) {
      .stop("field callback must return a named list")
    }
    c(supplied, defaults[setdiff(names(defaults), names(supplied))])
  }
}

.build_factory <- function(factory, params, label) {
  kind <- RNGkind()
  before <- .GlobalEnv$.Random.seed
  process <- tryCatch(factory(params), error = function(e) {
    .stop(label, ": the process factory failed: ", conditionMessage(e))
  })
  if (!identical(before, .GlobalEnv$.Random.seed) || !identical(kind, RNGkind())) {
    .stop(label, ": stochastic process factory changed the RNG; draw random values inside the process run")
  }
  if (!inherits(process, "pva_process")) .stop(label, ": the process factory must return a pva_process")
  process
}

# Globals a step writes, known from its specification alone.
.step_globals <- function(step) {
  args <- step$args
  switch(step$type,
    environment = names(args$variables),
    catastrophe = args$global,
    survey = args$field,
    staged_survival = args$field,
    process = {
      process <- if (is.function(args$process)) step$built_process else args$process
      sub("^globals\\.", "", grep("^globals\\.", process$writes, value = TRUE))
    },
    character()
  )
}

.clock_schedule <- function(when, schedule) {
  !is.function(schedule) || (inherits(when, "pva_formula") && !"state" %in% all.vars(body(schedule)))
}

.starts_at_zero <- function(when, schedule, settings) {
  if (!is.function(schedule)) return(isTRUE(schedule) || (is.numeric(schedule) && 0L %in% schedule))
  if (!.clock_schedule(when, schedule)) return(FALSE)
  context <- list(time = 0L, dt = settings$dt, n_steps = settings$n_steps)
  isTRUE(schedule(NULL, context, list()))
}

.bound_step_params <- function(params, step, reads, opaque, label) {
  if (opaque) {
    if (is.null(step$uses)) {
      .stop(label, ": callback reads or forwards params indirectly. Declare uses = c(...) ",
            "with the parameter names it reads, or uses = character() if it forwards params unread.")
    }
    return(params)
  }
  params[union(step$uses, reads)]
}

.compile_step <- function(index, step, vocabulary, model, user_params, build) {
  label <- .step_label(index, step)
  spec <- .step_specs[[step$type]]
  args <- step$args
  meta <- .empty_resolution()
  if (!is.null(step$uses)) meta$uses <- step$uses
  equations <- character()
  resolve <- function(value, kind, argument) {
    part <- .resolve(value, kind, vocabulary, .step_label(index, step, argument))
    meta <<- .merge_resolution(meta, part)
    if (!is.null(part$equation) &&
        (!is.atomic(value) || argument %in% names(step$written) || !argument %in% names(args))) {
      equations[[argument]] <<- if (is.function(value)) .step_text(step, argument, value) else part$equation
    }
    part$value
  }
  schedule <- if (isTRUE(step$when)) TRUE else resolve(step$when, "when", "when")
  if (step$type == "process") {
    process <- args$process
    if (is.function(process)) {
      used <- step$factory_reads
      meta$uses <- union(meta$uses, used$names)
      meta$opaque <- meta$opaque || used$opaque
      process <- step$built_process
      equations[["process"]] <- if (build) paste0("<factory for '", process$name, "'>") else "<disabled factory>"
    } else {
      equations[["process"]] <- "<native pva_process>"
    }
    if (build) {
      meta$quotas <- unique(unlist(lapply(process$params, attr, which = "survey_field", exact = TRUE)))
      process$requires <- unique(c(process$requires, meta$requires))
      user <- .bound_step_params(user_params, step, meta$uses, meta$opaque, label)
      process <- .schedule_process(process, schedule, user,
                                   reset = attr(process$run, "catastrophe_flag", exact = TRUE))
    }
    return(list(process = process, meta = meta, equations = equations, schedule = schedule,
                name = if (is.null(process)) step$name else process$name))
  }
  custom <- setdiff(vocabulary$fields, .reserved_fields)
  native <- list()
  for (argument in names(args)) {
    value <- args[[argument]]
    kind <- spec$kinds[argument]
    if (step$type == "environment" && argument == "variables") {
      native$variables <- list()
      for (variable in names(value)) {
        entry <- value[[variable]]
        if (!inherits(entry, "pva_formula") && !inherits(entry, "pva_deferred") &&
            !is.function(entry)) {
          .stop(label, ": variable '", variable, "' must be a formula, env_ar1(), env_trend() or a function")
        }
        part <- .resolve(entry, "variable", vocabulary, .step_label(index, step, variable))
        # A variable may read those drawn before it in the same step.
        part$requires <- setdiff(part$requires, paste0("globals.", names(native$variables)))
        meta <- .merge_resolution(meta, part)
        equations[[variable]] <- if (is.function(entry)) .step_text(step, variable, entry) else part$equation
        native$variables[[variable]] <- part$value
      }
    } else if (step$type == "census" && argument == "metrics") {
      native$metrics <- if (is.list(value) && !inherits(value, "pva_formula")) {
        if (is.null(names(value)) || any(!nzchar(names(value)))) {
          .stop(label, ": census metrics given as a list must be named")
        }
        lapply(stats::setNames(names(value), names(value)), function(metric) {
          resolve(value[[metric]], "metric", metric)
        })
      } else {
        resolve(value, "metric", "metrics")
      }
    } else if (step$type == "introduction" && argument == "fields") {
      if (is.function(value)) {
        native$fields <- .with_field_defaults(resolve(value, "const", "fields"), model$fields)
        native$creates <- unique(c("sex", "age", custom))
      } else {
        if (!is.list(value) || is.null(names(value))) {
          .stop(label, ": fields must be a named list such as list(sex = c(\"F\", \"M\"), age = 2L)")
        }
        resolved <- lapply(stats::setNames(names(value), names(value)), function(field) {
          resolve(value[[field]], "const", paste0("fields$", field))
        })
        defaults <- model$fields[setdiff(names(model$fields), names(resolved))]
        native$fields <- c(resolved, defaults)
        unknown <- setdiff(names(native$fields), c("sex", "age", "mother_id", "father_id", custom))
        if (length(unknown)) {
          .stop(label, ": introduced individuals set '", unknown[[1L]],
                "', which is not a population field", .did_you_mean(unknown[[1L]], custom))
        }
      }
    } else if (step$type == "reproduction" && argument == "newborn_fields") {
      inherit <- args$inherit
      defaults <- model$fields[setdiff(names(model$fields), inherit)]
      if (is.function(value)) {
        native$newborn_fields <- .with_field_defaults(resolve(value, "const", "newborn_fields"), defaults)
        native$newborn_field_names <- setdiff(custom, inherit)
      } else {
        if (!is.null(value) && (!is.list(value) || is.null(names(value)))) {
          .stop(label, ": newborn_fields must be a named list or a function")
        }
        resolved <- lapply(stats::setNames(names(value), names(value)), function(field) {
          resolve(value[[field]], "const", paste0("newborn_fields$", field))
        })
        fields <- c(resolved, defaults[setdiff(names(defaults), names(resolved))])
        if (length(fields)) {
          native$newborn_fields <- fields
          native$newborn_field_names <- names(fields)
        }
      }
    } else if (is.na(kind)) {
      native[argument] <- list(resolve(value, "const", argument))
    } else {
      native[argument] <- list(resolve(value, kind, argument))
    }
  }
  if (isTRUE(spec$native_when)) native$when <- schedule
  if (!build) return(list(process = NULL, meta = meta, equations = equations, name = step$name))
  constructor <- get(spec$constructor, envir = .namespace(), inherits = FALSE)
  accepted <- names(formals(constructor))
  native$name <- step$name
  user <- if (meta$native || length(step$uses)) {
    .bound_step_params(user_params, step, meta$uses, meta$opaque, label)
  } else list()
  if ("params" %in% accepted && length(user)) native$params <- user
  native <- native[!vapply(native, is.null, logical(1))]
  process <- tryCatch(do.call(constructor, native), error = function(e) {
    .stop(label, ": ", conditionMessage(e))
  })
  process$requires <- unique(c(process$requires, meta$requires, step$requires))
  if (!isTRUE(spec$native_when)) {
    process <- .schedule_process(process, schedule, user, reset = if (step$type == "catastrophe") native$global)
  }
  list(process = process, meta = meta, equations = equations, name = step$name, schedule = schedule,
       release = if (step$type == "introduction" && is.list(native$fields)) {
         list(fields = native$fields, count = native$count)
       })
}

.check_overrides <- function(model, overrides, where) {
  if (is.null(overrides)) overrides <- list()
  if (!is.list(overrides) || (length(overrides) && (is.null(names(overrides)) ||
      any(!nzchar(names(overrides))) || anyDuplicated(names(overrides))))) {
    .stop(where, "overrides must be a uniquely named list of parameter values")
  }
  for (name in names(overrides)) {
    if (!name %in% names(model$params)) {
      .stop(where, "override '", name, "' is not a parameter of model '", model$name, "'",
            .did_you_mean(name, names(model$params)))
    }
    base <- model$params[[name]]
    value <- overrides[[name]]
    kind <- function(x) if (is.numeric(x)) "number" else if (is.logical(x)) "flag" else typeof(x)
    compatible <- identical(kind(base), kind(value)) ||
      (is.logical(base) && is.numeric(value) && all(value %in% c(0, 1)))
    if (is.null(value) || !is.atomic(value) || anyNA(value) || !compatible) {
      .stop(where, "override '", name, "' must be a non-missing ", kind(base),
            " like the base value ", .deparse_authored(base))
    }
    if (is.logical(base) && is.numeric(value)) overrides[[name]] <- value == 1
  }
  overrides
}

.compile_model <- function(model, overrides = list(), where = "") {
  .check_model(model)
  overrides <- .check_overrides(model, overrides, where)
  params <- model$params
  params[names(overrides)] <- overrides
  state <- .preview_state(model)
  steps <- model$steps
  if (!length(steps)) {
    .stop(where, "model '", model$name, "' has no steps; add them with step_*()")
  }
  fields <- names(state$population)
  flag_vocabulary <- .vocabulary(params, character(), character(), model$rates,
                                 paste0(where, "model '", model$name, "'"))
  flags <- lapply(seq_along(steps), function(index) {
    .resolve_flag(steps[[index]]$enabled, flag_vocabulary, paste0(where, .step_label(index, steps[[index]])))
  })
  enabled <- vapply(flags, `[[`, logical(1), "value")
  for (index in seq_along(steps)) {
    step <- steps[[index]]
    factory <- step$args$process
    if (step$type != "process" || !is.function(factory)) next
    used <- .params_used(factory, names(formals(factory))[[1L]])
    used$names <- intersect(used$names, names(params))
    steps[[index]]$factory_reads <- used
    if (enabled[[index]]) {
      label <- paste0(where, .step_label(index, step))
      bound <- .bound_step_params(params, step, used$names, used$opaque, label)
      args <- list(factory = factory, params = bound, label = label)
      steps[[index]]$built_process <- .preview_call(.build_factory, args, user_code = TRUE)
    }
  }
  globals <- unique(c(names(state$globals), unlist(lapply(steps, .step_globals))))
  vocabulary <- .vocabulary(params, fields, globals, model$rates,
                            paste0(where, "model '", model$name, "'"))
  compiled <- vector("list", length(steps))
  for (index in seq_along(steps)) {
    compiled[[index]] <- withCallingHandlers(
      .compile_step(index, steps[[index]], vocabulary, model, params, build = enabled[[index]]),
      error = function(e) {
        if (nzchar(where)) .stop(where, conditionMessage(e))
      }
    )
    compiled[[index]]$meta$uses <- unique(c(compiled[[index]]$meta$uses, flags[[index]]$uses))
    compiled[[index]]$toggle <- flags[[index]]$uses
  }
  labels <- vapply(seq_along(steps), function(index) .step_label(index, steps[[index]]), character(1))
  processes <- lapply(compiled[enabled], `[[`, "process")

  # Globals must exist before the step that reads them.
  available <- if (length(state$globals)) paste0("globals.", names(state$globals))
  survey_fields <- character()
  conditional <- integer()
  writers <- lapply(seq_along(steps), function(index) {
    if (enabled[[index]]) {
      grep("^globals\\.", compiled[[index]]$process$writes, value = TRUE)
    } else {
      paste0("globals.", .step_globals(steps[[index]]))
    }
  })
  for (index in which(enabled)) {
    step <- compiled[[index]]
    needed <- grep("^globals\\.", step$process$requires, value = TRUE)
    for (path in setdiff(needed, available)) {
      prior <- conditional[vapply(writers[conditional], function(w) path %in% w, logical(1))]
      if (length(prior) && .clock_schedule(steps[[index]]$when, step$schedule) &&
          any(vapply(steps[prior], function(s) identical(s$when, steps[[index]]$when), logical(1)))) next
      global <- sub("^globals\\.", "", path)
      off <- which(!enabled & vapply(writers, function(w) path %in% w, logical(1)))
      later <- which(enabled & seq_along(steps) > index &
                       vapply(writers, function(w) path %in% w, logical(1)))
      if (length(later) && steps[[later[[1L]]]]$type == "survey") {
        .stop(where, labels[[index]], " reads the survey record '", global, "' before ",
              labels[[later[[1L]]]], " writes it; a survey_quota() must come after its step_survey()")
      }
      if (length(later)) {
        .stop(where, labels[[index]], " reads global '", global, "' before ", labels[[later[[1L]]]],
              " writes it; reorder the steps or give a starting value with pva_model(globals = list(",
              global, " = ...))")
      }
      if (length(off)) {
        .stop(where, labels[[index]], " needs global '", global, "', which is written only by the disabled ",
              labels[[off[[1L]]]], "; enable that step or disable this one too")
      }
      if (length(prior)) {
        .stop(where, labels[[index]], " reads global '", global, "' from a scheduled writer; ",
              "supply its initial value in pva_model(globals = ...) or make the writer unconditional")
      }
      .stop(where, labels[[index]], " needs global '", global, "', which no step writes")
    }
    missing_survey <- setdiff(step$meta$quotas, survey_fields)
    if (length(missing_survey)) {
      .stop(where, labels[[index]], ": survey_quota() requires an upstream survey writer for '",
            missing_survey[[1L]], "'; use step_survey(field = ...) before this step")
    }
    survey <- .is_survey_process(step$process)
    survey_fields <- setdiff(survey_fields, sub("^globals\\.", "", writers[[index]]))
    if (survey) survey_fields <- c(survey_fields, step$process$params$field)
    if (!length(writers[[index]])) next
    if (.starts_at_zero(steps[[index]]$when, step$schedule, model$settings) ||
        survey || steps[[index]]$type == "catastrophe" ||
        !is.null(attr(step$process$run, "catastrophe_flag", exact = TRUE))) {
      available <- c(available, writers[[index]])
    } else {
      conditional <- c(conditional, index)
    }
  }

  active <- Filter(function(step) !isFALSE(step$schedule), compiled[enabled])
  active_processes <- lapply(active, "[[", "process")
  breeding <- Filter(function(p) !is.null(p$params$breeding_probability), active_processes)
  newborn_fields <- lapply(breeding, function(p) attr(p$params$newborn_fields, "pva_newborn_fields", exact = TRUE))
  writes <- unique(unlist(lapply(active_processes, "[[", "writes"), use.names = FALSE))
  releases <- Filter(Negate(is.null), lapply(active, "[[", "release"))
  for (index in which(enabled)) {
    .check_rate_coverage(model, state, compiled[[index]]$meta$rates, newborn_fields, writes,
                         paste0(where, labels[[index]]), releases)
  }

  # Who consumes each parameter, and whether an override can have any effect.
  consumers <- lapply(stats::setNames(names(params), names(params)), function(name) {
    which(vapply(compiled, function(step) name %in% step$meta$uses, logical(1)))
  })
  live <- vapply(names(params), function(name) {
    users <- consumers[[name]]
    any(enabled[users]) ||
      any(vapply(compiled[users], function(step) name %in% step$toggle, logical(1)))
  }, logical(1))
  for (name in names(overrides)) {
    if (live[[name]]) next
    users <- consumers[[name]]
    if (length(users)) {
      .stop(where, "override '", name, "' has no effect: it is used only by the disabled ",
            paste(labels[users], collapse = ", "), "; drop the override or enable the step")
    }
    .stop(where, "override '", name, "' has no effect: no step of model '", model$name,
          "' uses that parameter")
  }

  census <- which(enabled & vapply(steps, function(step) step$type == "census", logical(1)))
  choice <- model$settings$initial_census
  initial_census <- NULL
  if (is.character(choice)) {
    named <- census[vapply(steps[census], function(step) step$name == choice, logical(1))]
    if (!length(named)) {
      .stop(where, "initial_census = '", choice, "' does not name an enabled census step")
    }
    census <- named
    choice <- TRUE
  }
  if (isTRUE(choice) && length(census)) {
    last <- census[[length(census)]]
    initial_census <- compiled[[last]]$process
    if (!isTRUE(steps[[last]]$when)) {
      observer <- steps[[last]]
      observer$when <- TRUE
      initial_census <- .compile_step(last, observer, vocabulary, model, params, build = TRUE)$process
    }
    tryCatch(.validate_field_plan(list(initial_census), state), error = function(e) {
      .stop(where, "initial_census at ", labels[[last]], ": ", conditionMessage(e))
    })
  }

  step_table <- data.frame(
    step = seq_along(steps),
    name = vapply(compiled, `[[`, character(1), "name"),
    type = vapply(steps, `[[`, character(1), "type"),
    enabled = enabled,
    when = vapply(steps, function(step) {
      if (isTRUE(step$when)) "every interval" else .deparse_authored(step$when)
    }, character(1)),
    equations = vapply(compiled, function(step) {
      shown <- step$equations[setdiff(names(step$equations), "when")]
      paste(sprintf("%s = %s", names(shown), shown), collapse = "; ")
    }, character(1)),
    parameters = vapply(compiled, function(step) {
      used <- step$meta$uses
      if (!length(used)) return("")
      paste(sprintf("%s = %s", used, vapply(params[used], .deparse_authored, character(1))),
            collapse = "; ")
    }, character(1)),
    stringsAsFactors = FALSE
  )
  list(
    model = model, params = params, overrides = overrides, state = state,
    processes = processes, initial_census = initial_census, enabled = enabled,
    steps = step_table, consumers = consumers, live = live, labels = labels
  )
}

compile_scenario <- function(model, overrides = list(), n_runs = 100L, seed = NULL, name = NULL,
                             validation = c("strict", "fast")) {
  .compile_scenario(model, overrides, n_runs, seed, name, validation)
}

.compile_scenario <- function(model, overrides, n_runs, seed, name, validation, where = "") {
  validation <- match.arg(validation, c("strict", "fast"))
  .model_scenario(.compile_model(model, overrides, where), n_runs, seed, name, validation, where)
}

.model_scenario <- function(compiled, n_runs, seed, name, validation, where = "") {
  model <- compiled$model
  scenario <- scenario_spec(
    name = if (is.null(name)) model$name else name,
    n_runs = n_runs,
    n_steps = model$settings$n_steps,
    init_fun = .model_init_fun(model),
    processes = compiled$processes,
    seed = seed,
    dt = model$settings$dt,
    initial_census = compiled$initial_census
  )
  tryCatch(validate_processes(scenario$processes, compiled$state), error = function(e) {
    .stop(where, "model '", model$name, "': ", conditionMessage(e))
  })
  scenario$validation <- validation
  scenario$authoring <- list(
    model = model$name, overrides = compiled$overrides,
    steps = compiled$steps[compiled$enabled, , drop = FALSE]
  )
  scenario
}

# ---- ensembles built from models ------------------------------------------

.ensemble_models <- function(build) {
  if (inherits(build, "pva_model")) return(list(build))
  if (is.list(build) && length(build) && !is.function(build) &&
      all(vapply(build, inherits, logical(1), "pva_model"))) {
    if (is.null(names(build)) || anyNA(names(build)) || any(!nzchar(names(build))) ||
        anyDuplicated(names(build))) {
      .stop("a list of models needs unique names, matched against the design column 'model'")
    }
    conflicts <- vapply(build, function(model) "model" %in% names(model$params), logical(1))
    if (any(conflicts)) {
      .stop("structural model '", names(build)[which(conflicts)[1L]],
            "' declares parameter 'model', reserved for model selection")
    }
    return(build)
  }
  NULL
}

# One design row -> the model it selects and the overrides it carries.
.design_row <- function(models, row, metadata, where) {
  row <- lapply(row, function(value) {
    if (is.list(value)) value <- value[[1L]]
    if (is.factor(value)) as.character(value) else value
  })
  if (is.null(names(models))) {
    model <- models[[1L]]
  } else {
    choice <- row[["model"]]
    if (is.null(choice) || length(choice) != 1L || is.na(choice) || !choice %in% names(models)) {
      .stop(where, "the design column 'model' must name one of: ",
            paste(names(models), collapse = ", "))
    }
    model <- models[[as.character(choice)]]
  }
  overrides <- list()
  for (column in names(row)) {
    value <- row[[column]]
    if (length(value) == 1L && is.na(value)) next
    if (!column %in% names(model$params)) {
      if (column %in% metadata) next
      .stop(where, "design column '", column, "' is not a parameter of model '", model$name, "'",
            .did_you_mean(column, names(model$params)),
            "; leave the cell NA where it does not apply, or name descriptive columns 'label' or 'scenario'")
    }
    overrides[[column]] <- value
  }
  list(model = model, overrides = overrides)
}

# Compile the members before assigning any seeds or looking up cached summaries.
.model_members <- function(models, design, seed_by, n_runs, validation) {
  known <- unique(unlist(lapply(models, function(model) names(model$params))))
  structural <- !is.null(names(models))
  metadata <- c("label", "scenario", if (structural) "model", if (is.character(seed_by)) seed_by)
  if (structural && !"model" %in% names(design)) {
    .stop("a list of models needs a design column 'model' naming the model for each row")
  }
  stray <- setdiff(names(design), c(metadata, known))
  if (length(stray)) {
    .stop("design column '", stray[[1L]], "' is not a parameter of any supplied model",
          .did_you_mean(stray[[1L]], known),
          "; name descriptive columns 'label' or 'scenario'")
  }
  lapply(seq_len(nrow(design)), function(member) {
    where <- paste0("design row ", member, ": ")
    chosen <- .design_row(models, as.list(design[member, , drop = FALSE]), metadata, where)
    .compile_scenario(chosen$model, chosen$overrides, n_runs, NULL, paste0("member-", member),
                      validation, where)
  })
}
