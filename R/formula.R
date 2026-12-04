# Static compilation of one-sided formulas used by the pva_model() authoring
# layer. A formula is stored without its environment, resolved once against a
# closed vocabulary (parameters, population fields, globals, context scalars,
# rate-table lookups and an allowlist of pure functions) and rewritten into an
# ordinary closure. Nothing is evaluated per interval beyond the closure body.

.formula_context <- c("time", "dt", "n_steps", "N")
.formula_reserved <- c(.formula_context, "observed", "rate")

# name in a formula -> the call head written into the compiled closure
.formula_functions <- c(
  "+" = "+", "-" = "-", "*" = "*", "/" = "/", "^" = "^", "%%" = "%%", "%/%" = "%/%",
  "(" = "(", "==" = "==", "!=" = "!=", "<" = "<", ">" = ">", "<=" = "<=", ">=" = ">=",
  "&" = "&", "|" = "|", "!" = "!", "&&" = "&&", "||" = "||", "%in%" = "%in%",
  "[" = "[", "[[" = "[[", "if" = "if", "ifelse" = "ifelse", "xor" = "xor",
  "isTRUE" = "isTRUE", "pmin" = "pmin", "pmax" = "pmax", "min" = "min", "max" = "max",
  "sum" = "sum", "mean" = "mean", "prod" = "prod", "range" = "range",
  "abs" = "abs", "sqrt" = "sqrt", "exp" = "exp", "expm1" = "expm1", "log" = "log",
  "log1p" = "log1p", "log2" = "log2", "log10" = "log10", "floor" = "floor",
  "ceiling" = "ceiling", "round" = "round", "trunc" = "trunc", "sign" = "sign",
  "is.na" = "is.na", "is.finite" = "is.finite", "any" = "any", "all" = "all",
  "which" = "which", "length" = "length", "rep" = "rep", "rep_len" = "rep_len",
  "c" = "c", "cbind" = "cbind", "rbind" = "rbind", "rev" = "rev", "cumsum" = "cumsum",
  "match" = "match", "unique" = "unique", "duplicated" = "duplicated",
  "tabulate" = "tabulate",
  "as.numeric" = "as.numeric", "as.integer" = "as.integer",
  "as.logical" = "as.logical", "as.character" = "as.character", "unname" = "unname",
  "plogis" = "stats::plogis", "qlogis" = "stats::qlogis", "pnorm" = "stats::pnorm",
  "qnorm" = "stats::qnorm", "pbeta" = "stats::pbeta", "qbeta" = "stats::qbeta",
  "median" = "stats::median",
  "shift_logit" = "shift_logit", "qbeta_norm" = "qbeta_norm",
  "ceiling_density_multiplier" = "ceiling_density_multiplier",
  "beverton_holt_multiplier" = "beverton_holt_multiplier",
  "ricker_multiplier" = "ricker_multiplier",
  "inbreeding_multiplier" = "inbreeding_multiplier",
  "sex_ratio_effective_size" = "sex_ratio_effective_size",
  "patch_counts" = "patch_counts"
)

.formula_probability_args <- c(shift_logit = "probability", qbeta_norm = "mean",
                               inbreeding_multiplier = "inbreeding",
                               qlogis = "p", qnorm = "p", qbeta = "p")

.formula_impure <- c(
  "<-" = "assignment", "<<-" = "assignment", "=" = "assignment", "->" = "assignment",
  "->>" = "assignment", "assign" = "assignment", "function" = "a function definition",
  "{" = "a code block", "for" = "a loop", "while" = "a loop", "repeat" = "a loop",
  "set.seed" = "seeding the random-number generator", "eval" = "evaluation of code",
  "parse" = "evaluation of code", "library" = "attaching a package",
  "require" = "attaching a package", "source" = "running a script",
  "Sys.time" = "reading the clock", "Sys.Date" = "reading the clock",
  "print" = "output", "cat" = "output", "message" = "output",
  "runif" = "a random draw", "rnorm" = "a random draw", "rbinom" = "a random draw",
  "rpois" = "a random draw", "rbeta" = "a random draw", "rgamma" = "a random draw",
  "rexp" = "a random draw", "rlnorm" = "a random draw", "sample" = "a random draw",
  "sample.int" = "a random draw", "::" = "a namespace-qualified call",
  ":::" = "a namespace-qualified call", "$" = "list extraction with $",
  "@" = "slot extraction", "~" = "a nested formula"
)

.namespace <- function() environment(.namespace)

.is_formula <- function(x) inherits(x, "formula")

.is_authored <- function(x) {
  .is_formula(x) || inherits(x, "pva_formula") || inherits(x, "pva_deferred")
}

.any_authored <- function(...) {
  for (value in list(...)) {
    if (.is_authored(value)) return(TRUE)
    if (is.list(value) && !is.data.frame(value) && !inherits(value, "pva_process")) {
      for (element in value) if (.is_authored(element)) return(TRUE)
    }
  }
  FALSE
}

# Keep the expression, drop the environment: a stored formula can never reach
# the workspace it was written in.
.capture <- function(x) {
  if (.is_formula(x)) {
    if (length(x) != 2L) {
      .stop("model formulas must be one-sided, for example ~ age >= 2")
    }
    return(structure(list(expr = x[[2L]]), class = "pva_formula"))
  }
  if (inherits(x, "pva_formula") || inherits(x, "pva_deferred") ||
      inherits(x, "pva_process") || is.function(x) || is.data.frame(x)) {
    return(x)
  }
  if (is.list(x)) {
    keep <- attributes(x)
    x <- lapply(x, .capture)
    attributes(x) <- keep
  }
  x
}

# A helper such as env_ar1(sd = ~env_sd) cannot run until its formulas are
# bound to parameters, so it returns its own call as data.
.deferred <- function(helper, args) {
  structure(list(helper = helper, args = lapply(args, .capture)), class = "pva_deferred")
}

print.pva_formula <- function(x, ...) {
  cat("~", paste(deparse(x$expr, width.cutoff = 500L), collapse = " "), "\n")
  invisible(x)
}

print.pva_deferred <- function(x, ...) {
  cat("<deferred ", .deparse_authored(x), ">\n", sep = "")
  invisible(x)
}

.deparse_authored <- function(x) {
  if (inherits(x, "pva_formula")) {
    return(paste0("~", paste(deparse(x$expr, width.cutoff = 500L), collapse = " ")))
  }
  if (inherits(x, "pva_deferred")) {
    args <- x$args
    shown <- vapply(names(args), function(name) {
      paste0(name, " = ", .deparse_authored(args[[name]]))
    }, character(1))
    return(paste0(x$helper, "(", paste(shown, collapse = ", "), ")"))
  }
  if (is.function(x)) return("<R function>")
  if (inherits(x, "pva_process")) return(paste0("<pva_process '", x$name, "'>"))
  if (is.list(x) && !is.data.frame(x)) {
    labels <- names(x)
    if (is.null(labels)) labels <- rep("", length(x))
    shown <- vapply(seq_along(x), function(i) {
      paste0(if (nzchar(labels[[i]])) paste0(labels[[i]], " = "), .deparse_authored(x[[i]]))
    }, character(1))
    return(paste0("list(", paste(shown, collapse = ", "), ")"))
  }
  text <- paste(deparse(x, width.cutoff = 500L), collapse = " ")
  if (nchar(text) > 60L) text <- paste0(substr(text, 1L, 57L), "...")
  text
}

.did_you_mean <- function(name, candidates) {
  candidates <- unique(candidates[nzchar(candidates)])
  if (!length(candidates)) return("")
  distance <- utils::adist(name, candidates, ignore.case = TRUE)[1L, ]
  tied <- which(distance == min(distance))
  letters <- strsplit(tolower(name), "", fixed = TRUE)[[1L]]
  overlap <- vapply(strsplit(tolower(candidates[tied]), "", fixed = TRUE), function(chars) {
    length(intersect(letters, chars))
  }, integer(1))
  best <- tied[[which.max(overlap)]]
  if (distance[[best]] <= max(2L, nchar(name) %/% 3L)) {
    return(paste0(" (did you mean '", candidates[[best]], "'?)"))
  }
  ""
}

# The vocabulary a model's formulas may use. `params`, `fields` and `globals`
# must be disjoint from each other and from the reserved names.
.vocabulary <- function(params, fields, globals, rates, where = "model") {
  sets <- list(parameter = names(params), `population field` = fields,
               global = globals, `reserved name` = .formula_reserved)
  labels <- rep(names(sets), lengths(sets))
  symbols <- unlist(sets, use.names = FALSE)
  clash <- unique(symbols[duplicated(symbols)])
  if (length(clash)) {
    first <- clash[[1L]]
    .stop(where, ": the name '", first, "' is used as both a ",
          paste(unique(labels[symbols == first]), collapse = " and a "),
          "; names in formulas must be unambiguous, so rename one of them")
  }
  list(params = params, fields = fields, globals = globals, rates = rates)
}

.frame_formals <- list(
  individual = c("pop", "state", "context", "params"),
  scalar = c("state", "context", "params"),
  rule = c("obs", "state", "context", "params"),
  trend = c("time", "dt", "params"),
  rows = c("rows", "pop", "state", "context", "params")
)

.rate_lookup <- function(args, vocabulary, label) {
  if (!length(args) || !is.character(args[[1L]]) || length(args[[1L]]) != 1L) {
    .stop(label, ": rate() needs a quoted column name, for example rate(\"p_surv\")")
  }
  spec <- list(column = args[[1L]], table = NULL, missing_sex = "error", by = NULL)
  extra <- args[-1L]
  if (length(extra)) {
    if (is.null(names(extra)) || !all(names(extra) %in% c("table", "missing_sex", "by"))) {
      .stop(label, ": rate() accepts only the named options table, missing_sex and by")
    }
    for (name in names(extra)) {
      value <- extra[[name]]
      if (is.call(value) && identical(value[[1L]], as.name("c"))) {
        value <- unlist(as.list(value)[-1L])
      }
      if (!is.character(value)) {
        .stop(label, ": rate() option ", name, " must be a quoted name")
      }
      spec[[name]] <- value
    }
  }
  rates <- vocabulary$rates
  if (!length(rates)) {
    .stop(label, ": rate(\"", spec$column, "\") needs a vital-rate table; supply pva_model(rates = ...)")
  }
  if (is.null(spec$table)) {
    holders <- names(rates)[vapply(rates, function(table) spec$column %in% names(table), logical(1))]
    if (!length(holders)) {
      columns <- unlist(lapply(rates, names), use.names = FALSE)
      .stop(label, ": no vital-rate table has a column '", spec$column, "'",
            .did_you_mean(spec$column, columns))
    }
    if (length(holders) > 1L) {
      .stop(label, ": column '", spec$column, "' is in several rate tables (",
            paste(holders, collapse = ", "), "); name one with rate(\"", spec$column,
            "\", table = \"", holders[[1L]], "\")")
    }
    spec$table <- holders
  } else if (!spec$table %in% names(rates)) {
    .stop(label, ": unknown rate table '", spec$table, "'", .did_you_mean(spec$table, names(rates)))
  } else if (!spec$column %in% names(rates[[spec$table]])) {
    .stop(label, ": rate table '", spec$table, "' has no column '", spec$column, "'",
          .did_you_mean(spec$column, names(rates[[spec$table]])))
  }
  if (!spec$missing_sex %in% c("error", "zero")) {
    .stop(label, ": rate() missing_sex must be \"error\" or \"zero\"")
  }
  spec
}

# Rewrite one expression. `sink` is a local environment that collects what the
# expression reads; it lives only for the duration of one compile call.
.rewrite <- function(expr, vocabulary, frame, sink, label, probability) {
  pop <- if (frame %in% c("individual", "rows")) quote(pop) else quote(state$population)
  walk <- function(node, probability = FALSE) {
    if (is.name(node)) {
      symbol <- as.character(node)
      if (identical(symbol, "")) return(node)
      if (frame == "rule" && symbol == "observed") {
        sink$dynamic <- TRUE
        return(quote(obs$count))
      }
      if (symbol %in% names(vocabulary$params)) {
        sink$uses <- c(sink$uses, symbol)
        return(vocabulary$params[[symbol]])
      }
      if (frame == "trend" && symbol != "pi") {
        if (!symbol %in% c("time", "dt")) {
          .stop(label, ": env_trend() level can read only declared parameters, time and dt; found '",
                symbol, "'")
        }
        sink$dynamic <- TRUE
        return(node)
      }
      if (symbol %in% vocabulary$fields) {
        sink$requires <- c(sink$requires, paste0("population.", symbol))
        return(call("$", pop, node))
      }
      if (symbol %in% vocabulary$globals) {
        sink$requires <- c(sink$requires, paste0("globals.", symbol))
        return(call("$", quote(state$globals), node))
      }
      if (symbol %in% .formula_context) {
        sink$dynamic <- TRUE
        return(switch(symbol,
          time = quote(context$time), dt = quote(context$dt),
          n_steps = quote(context$n_steps), N = call("length", call("$", pop, quote(id)))
        ))
      }
      if (symbol == "pi") return(pi)
      if (symbol == "observed") {
        .stop(label, ": 'observed' is the survey count and is available only inside survey_quota()")
      }
      known <- c(names(vocabulary$params), vocabulary$fields, vocabulary$globals, .formula_context)
      .stop(label, ": unknown symbol '", symbol, "' in a formula", .did_you_mean(symbol, known),
            ". Formulas may use declared parameters, population fields, globals written by a step, ",
            "time, dt, n_steps, N and rate(\"<column>\")")
    }
    if (!is.call(node)) return(node)
    head <- node[[1L]]
    qualified <- is.call(head) && identical(head[[1L]], as.name("::")) && length(head) == 3L
    if (qualified) {
      pkg <- as.character(head[[2L]])
      fn <- as.character(head[[3L]])
      target <- unname(.formula_functions[fn])
      expected <- if (length(target) == 1L && !is.na(target)) {
        if (startsWith(target, "stats::")) "stats"
        else if (exists(fn, envir = baseenv(), inherits = FALSE)) "base"
        else "OpenPVA"
      }
      if (!identical(pkg, expected)) {
        .stop(label, ": namespace-qualified call '", paste(deparse(head), collapse = " "),
              "' is not available in formulas")
      }
    } else if (!is.name(head)) {
      walk(head)
      .stop(label, ": a formula may call only named functions, not ",
            paste(deparse(head), collapse = " "))
    } else {
      fn <- as.character(head)
    }
    if (fn == "$" && length(node) == 3L && identical(node[[2L]], as.name("obs"))) {
      if (frame != "rule" || !as.character(node[[3L]]) %in% c("count", "visited", "ids", "time")) {
        .stop(label, ": obs$count, obs$visited, obs$ids and obs$time are available only inside survey_quota()")
      }
      sink$dynamic <- TRUE
      return(node)
    }
    if (fn %in% names(.formula_impure)) {
      .stop(label, ": formulas must be pure expressions, but this one contains ",
            .formula_impure[[fn]], " ('", fn, "'). Use a native R callback or step_process() ",
            "for anything that assigns, draws random numbers or has side effects")
    }
    args <- as.list(node)[-1L]
    if (fn == "rate") {
      if (frame == "trend") .stop(label, ": env_trend() level cannot read a population rate()")
      spec <- .rate_lookup(args, vocabulary, label)
      if (probability) {
        column <- vocabulary$rates[[spec$table]][[spec$column]]
        bad <- if (is.numeric(column)) which(column < 0 | column > 1)
        if (length(bad)) {
          .stop(label, ": rate(\"", spec$column, "\") is used as a probability, but the table holds ",
                format(column[[bad[[1L]]]]), "; probabilities must lie in [0, 1]")
        }
      }
      key <- paste(spec$table, spec$column, spec$missing_sex, paste(spec$by, collapse = "+"), sep = "|")
      slot <- match(key, names(sink$rates))
      if (is.na(slot)) {
        sink$rates[[key]] <- spec
        slot <- length(sink$rates)
      }
      sink$requires <- c(sink$requires, paste0("population.", c("age", "sex", spec$by)))
      return(call(paste0(".rate", slot), pop, quote(state), quote(context), quote(params)))
    }
    if (!fn %in% names(.formula_functions)) {
      .stop(label, ": function '", fn, "' is not available in formulas",
            .did_you_mean(fn, names(.formula_functions)),
            ". Use a native R callback for anything outside the pure-function list")
    }
    target <- .formula_functions[[fn]]
    domains <- rep(FALSE, length(args))
    if (fn %in% names(.formula_probability_args)) {
      fun <- if (startsWith(target, "stats::")) getExportedValue("stats", fn) else
        get(fn, envir = .namespace(), inherits = FALSE)
      args <- as.list(match.call(fun, node))[-1L]
      if (is.null(args$log.p) || identical(args$log.p, FALSE)) {
        domains <- names(args) == .formula_probability_args[[fn]]
      }
    } else if (probability && fn == "(") {
      domains[] <- TRUE
    }
    for (i in seq_along(args)) {
      if (!identical(args[[i]], quote(expr = ))) args[[i]] <- walk(args[[i]], domains[[i]])
    }
    if (fn == "patch_counts") {
      if (frame == "trend") .stop(label, ": env_trend() level cannot read patch_counts()")
      native <- as.call(c(list(as.name("patch_counts"), pop), args))
      args <- as.list(match.call(patch_counts, native))[-1L]
      field <- if (is.null(args$field)) "patch_id" else args$field
      if (!.is_name(field) || !field %in% vocabulary$fields) {
        .stop(label, ": patch_counts() needs the population field '",
              paste(format(field), collapse = ""), "'")
      }
      sink$requires <- c(sink$requires, paste0("population.", field))
    }
    head <- if (grepl("::", target, fixed = TRUE)) {
      parts <- strsplit(target, "::", fixed = TRUE)[[1L]]
      call("::", as.name(parts[[1L]]), as.name(parts[[2L]]))
    } else {
      as.name(target)
    }
    as.call(c(list(head), args))
  }
  walk(expr, probability)
}

.as_prob_numeric <- function(value) {
  if (is.logical(value)) as.numeric(value) else value
}

# Compile a stored formula.
#   frame  - which callback signature the closure must have
#   numeric - convert logical probabilities and rates to their numeric values
#   fold   - "allow" returns a constant when the formula reads parameters only,
#            "require" insists on that, "never" always returns a closure
.compile_formula <- function(formula, vocabulary, frame = "individual", numeric = FALSE,
                             fold = "allow", label = "formula", probability = FALSE) {
  sink <- new.env(parent = emptyenv())
  sink$uses <- character()
  sink$requires <- character()
  sink$rates <- list()
  sink$dynamic <- FALSE
  body <- .rewrite(formula$expr, vocabulary, frame, sink, label, probability)
  if (numeric) body <- call(".as_prob_numeric", body)
  constant <- !length(sink$requires) && !sink$dynamic && !length(sink$rates)
  out <- list(uses = unique(sink$uses), requires = unique(sink$requires),
              rates = unname(sink$rates),
              equation = .deparse_authored(formula))
  if (fold == "require" && !constant) {
    .stop(label, ": ", out$equation, " must depend on parameters only, because it is ",
          "needed when the model is built")
  }
  if (constant && fold != "never") {
    value <- tryCatch(
      eval(body, new.env(parent = .namespace())),
      error = function(e) .stop(label, ": ", out$equation, " could not be evaluated: ",
                                conditionMessage(e))
    )
    out$value <- value
    out$constant <- TRUE
    return(out)
  }
  if (frame == "rows") {
    body <- call("{", call("<-", quote(value), body),
                 quote(if (length(value) == 1L) rep_len(value, length(rows)) else value[rows]))
  }
  scope <- .namespace()
  if (length(sink$rates)) {
    scope <- new.env(parent = .namespace())
    for (slot in seq_along(sink$rates)) {
      spec <- sink$rates[[slot]]
      lookup <- tryCatch(
        age_sex_rate(vocabulary$rates[[spec$table]], spec$column,
                     missing_sex = spec$missing_sex, by = spec$by),
        error = function(e) .stop(label, ": rate(\"", spec$column, "\") cannot use rate table '",
                                  spec$table, "': ", conditionMessage(e))
      )
      assign(paste0(".rate", slot), lookup, envir = scope)
    }
    lockEnvironment(scope, bindings = TRUE)
  }
  arguments <- .frame_formals[[frame]]
  closure <- as.function(c(
    stats::setNames(rep(list(quote(expr = )), length(arguments)), arguments), list(body)
  ), envir = scope)
  out$value <- closure
  out$constant <- FALSE
  out
}

# Parameters a hand-written callback reads through its `params` argument.
# Keep direct names even when another read or forwarding operation is opaque.
.params_used <- function(fn, argument = "params") {
  if (!is.function(fn) || is.primitive(fn)) return(list(names = character(), opaque = FALSE))
  bindings <- attr(fn, "pva_helper", exact = TRUE)
  if (!is.null(bindings)) {
    parts <- lapply(mget(bindings, envir = environment(fn), inherits = FALSE), .params_used)
    return(list(names = unique(unlist(lapply(parts, `[[`, "names"), use.names = FALSE)),
                opaque = any(vapply(parts, `[[`, logical(1), "opaque"))))
  }
  if (!argument %in% names(formals(fn))) return(list(names = character(), opaque = FALSE))
  found <- character()
  opaque <- FALSE
  target <- as.name(argument)
  walk <- function(node) {
    if (is.name(node)) {
      if (identical(node, target)) opaque <<- TRUE
      return(invisible())
    }
    if (!is.call(node)) return(invisible())
    head <- node[[1L]]
    if (identical(head, as.name("function"))) {
      if (!argument %in% names(node[[2L]])) {
        walk_parts(node[[2L]])
        walk(node[[3L]])
      }
      return(invisible())
    }
    if (is.name(head) && as.character(head) %in% c("$", "[[") && length(node) == 3L &&
        identical(node[[2L]], target)) {
      key <- node[[3L]]
      if (is.name(key) && identical(as.character(head), "$")) {
        found <<- c(found, as.character(key))
        return(invisible())
      }
      if (is.character(key) && length(key) == 1L) {
        found <<- c(found, key)
        return(invisible())
      }
    }
    if (identical(head, as.name("$")) || identical(head, as.name("@"))) {
      walk(node[[2L]])
      return(invisible())
    }
    walk_parts(as.list(node))
  }
  walk_parts <- function(parts) {
    for (i in seq_along(parts)) {
      if (!identical(parts[[i]], quote(expr = ))) walk(parts[[i]])
    }
    invisible()
  }
  walk_parts(formals(fn))
  walk(body(fn))
  list(names = unique(found), opaque = opaque)
}
