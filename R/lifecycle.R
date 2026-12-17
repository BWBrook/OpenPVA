.lifecycle_roles <- list(
  environment = list(label = "Environment", stroke = "#2E6F9E", fill = "#ECF4FA", text = "#173D59"),
  demography  = list(label = "Demography",  stroke = "#1B6B78", fill = "#E7F4F6", text = "#0F3D45"),
  spatial     = list(label = "Spatial",     stroke = "#2A8565", fill = "#E8F6F0", text = "#144736"),
  management  = list(label = "Management",  stroke = "#C97A24", fill = "#FDF3E6", text = "#6E3F0C"),
  survey      = list(label = "Survey",      stroke = "#72559B", fill = "#F3EFF9", text = "#3D2A57"),
  census      = list(label = "Census",      stroke = "#4D646E", fill = "#EEF3F5", text = "#25343A"),
  custom      = list(label = "Custom",      stroke = "#5D6D76", fill = "#F2F4F6", text = "#2B363C")
)

.lifecycle_role <- function(process) {
  if (identical(environment(process$run), environment(.run_survey)) &&
      (identical(process$run, .run_survey) ||
       identical(utils::removeSource(process$run), utils::removeSource(.run_survey)))) {
    return("survey")
  }
  if (!is.null(process$role)) {
    return(process$role)
  }
  .infer_role(process)
}

.default_role <- function(role) structure(role, class = "pva_default_role")

# The role suggested by a process's name, description and declared effects.
.infer_role <- function(process) {
  nm <- tolower(process$name)
  desc <- tolower(if (is.null(process$description)) "" else process$description)
  writes <- process$writes
  creates <- process$creates

  if (!length(writes) && is.null(creates)) {
    if (grepl("census|observe|record|count", paste(nm, desc))) {
      return("census")
    }
    return("custom")
  }
  if (grepl("inbreed", paste(nm, desc))) {
    return("demography")
  }
  if (grepl("catastroph|environment|climate|weather|cyclone|storm|drought", paste(nm, desc)) ||
      (length(writes) && all(grepl("^globals\\.", writes)) && !grepl("survey", nm))) {
    return("environment")
  }
  if ("population.patch_id" %in% writes || grepl("dispers|move|\\bmigrat", desc)) {
    return("spatial")
  }
  if (grepl("remov|harvest|cull|ceil|introduc|releas|transloc|assign|treat|quota", paste(nm, desc))) {
    return("management")
  }
  if (!is.null(creates) && grepl("reproduc|birth|breed|offspring|litter", paste(nm, desc))) {
    return("demography")
  }
  if (!is.null(creates)) {
    return("management")
  }
  if (any(writes %in% c("population.age", "population.alive")) ||
      grepl("surviv|age|mating|pair|inbreed|breed|reproduc", paste(nm, desc))) {
    return("demography")
  }
  "custom"
}

.lifecycle_extract_processes <- function(x, state = NULL) {
  meta <- list(
    scenario_name = NULL,
    n_runs = NA_integer_,
    n_steps = NA_integer_,
    dt = NA_real_,
    seed = NA_integer_,
    has_initial_census = FALSE,
    state = NULL
  )

  if (inherits(x, "pva_lifecycle")) {
    return(list(already = x))
  }
  state_source <- "supplied"
  authoring <- NULL
  if (inherits(x, "pva_model")) {
    compiled <- .compile_model(x)
    x <- .model_scenario(compiled, 1L, NULL, NULL, "strict")
    x$n_runs <- NA_integer_
    if (is.null(state)) state <- compiled$state
    if (!inherits(state, "pva_state")) state <- pva_state(state)
    state_source <- "initial"
  }
  if (inherits(x, "pva_run")) {
    if (is.null(state) && length(x$states)) {
      state <- x$states[[1L]]
      state_source <- "final"
    }
    x <- x$scenario
  }
  if (inherits(x, "pva_scenario")) {
    meta$scenario_name <- x$name
    meta$n_runs <- x$n_runs
    meta$n_steps <- x$n_steps
    meta$dt <- x$dt
    meta$seed <- if (is.null(x$seed)) NA_integer_ else x$seed
    meta$has_initial_census <- !is.null(x$initial_census)
    processes <- x$processes
    initial <- x$initial_census
    authoring <- x$authoring$steps
  } else if (is.list(x)) {
    processes <- validate_processes(x)
    initial <- NULL
  } else {
    .stop("x must be a pva_model, pva_scenario, pva_run, pva_lifecycle, or list of pva_process objects")
  }

  if (!is.null(state)) {
    state <- .validate_state(state)
    meta$state <- list(
      n_living = length(state$population$id),
      source = state_source,
      fields = names(state$population),
      pedigree = !is.null(state$kinship),
      n_loci = if (is.null(state$markers)) 0L else state$markers$n_loci,
      mate_field = if (is.null(state$sires)) NULL else state$sires$field
    )
  }

  list(processes = processes, initial = initial, meta = meta, authoring = authoring)
}

.lifecycle_edges <- function(processes) {
  n <- length(processes)
  if (!n) {
    return(data.frame(
      from_step = integer(),
      to_step = integer(),
      from_name = character(),
      to_name = character(),
      field = character(),
      kind = character(),
      stringsAsFactors = FALSE
    ))
  }
  writes_list <- lapply(processes, `[[`, "writes")
  requires_list <- lapply(processes, `[[`, "requires")
  names_vec <- vapply(processes, `[[`, character(1), "name")

  from_step <- integer()
  to_step <- integer()
  field_vec <- character()
  kind_vec <- character()

  for (j in seq_len(n)) {
    reqs <- setdiff(requires_list[[j]], "population.alive")
    for (f in reqs) {
      writers <- which(vapply(writes_list, function(w) f %in% w, logical(1)))
      if (!length(writers)) next
      earlier <- writers[writers < j]
      if (length(earlier)) {
        src <- max(earlier)
        from_step <- c(from_step, src)
        to_step <- c(to_step, j)
        field_vec <- c(field_vec, f)
        kind_vec <- c(kind_vec, "same_interval")
      } else {
        later <- writers[writers > j]
        if (length(later)) {
          src <- max(later)
          from_step <- c(from_step, src)
          to_step <- c(to_step, j)
          field_vec <- c(field_vec, f)
          kind_vec <- c(kind_vec, "carryover")
        }
      }
    }
  }

  data.frame(
    from_step = from_step,
    to_step = to_step,
    from_name = names_vec[from_step],
    to_name = names_vec[to_step],
    field = field_vec,
    kind = kind_vec,
    stringsAsFactors = FALSE
  )
}

describe_lifecycle <- function(x, state = NULL) {
  extracted <- .lifecycle_extract_processes(x, state = state)
  if (!is.null(extracted$already)) {
    if (!is.null(state)) {
      state <- .validate_state(state)
      meta <- attr(extracted$already, "metadata")
      meta$state <- list(
        n_living = length(state$population$id),
        source = "supplied",
        fields = names(state$population),
        pedigree = !is.null(state$kinship),
        n_loci = if (is.null(state$markers)) 0L else state$markers$n_loci,
        mate_field = if (is.null(state$sires)) NULL else state$sires$field
      )
      attr(extracted$already, "metadata") <- meta
    }
    return(extracted$already)
  }

  processes <- extracted$processes
  initial <- extracted$initial
  meta <- extracted$meta

  make_row <- function(step, phase, proc) {
    data.frame(
      step = as.integer(step),
      phase = phase,
      name = proc$name,
      role = .lifecycle_role(proc),
      requires = paste(proc$requires, collapse = ", "),
      writes = paste(proc$writes, collapse = ", "),
      creates = if (is.null(proc$creates)) "" else paste(proc$creates, collapse = ", "),
      description = if (is.null(proc$description)) "" else proc$description,
      stringsAsFactors = FALSE
    )
  }

  rows <- list()
  if (!is.null(initial)) {
    rows[[length(rows) + 1L]] <- make_row(0L, "initial", initial)
  }
  for (i in seq_along(processes)) {
    rows[[length(rows) + 1L]] <- make_row(i, "interval", processes[[i]])
  }

  out <- if (length(rows)) {
    do.call(rbind, rows)
  } else {
    data.frame(
      step = integer(), phase = character(), name = character(), role = character(),
      requires = character(), writes = character(), creates = character(),
      description = character(), stringsAsFactors = FALSE
    )
  }
  rownames(out) <- NULL
  class(out) <- c("pva_lifecycle", "data.frame")
  attr(out, "edges") <- .lifecycle_edges(processes)
  attr(out, "metadata") <- meta
  if (is.data.frame(extracted$authoring) && nrow(extracted$authoring) == length(processes)) {
    authored <- extracted$authoring
    authored$step <- seq_len(nrow(authored))
    rownames(authored) <- NULL
    attr(out, "authoring") <- authored[c("step", "name", "type", "when", "equations", "parameters")]
  }
  out
}

`[.pva_lifecycle` <- function(x, ...) {
  out <- NextMethod("[")
  if (is.data.frame(out)) {
    attr(out, "edges") <- NULL
    attr(out, "metadata") <- NULL
    attr(out, "authoring") <- NULL
    class(out) <- setdiff(class(out), "pva_lifecycle")
  }
  out
}

print.pva_lifecycle <- function(x, ...) {
  meta <- attr(x, "metadata")
  edges <- attr(x, "edges")
  n_interval <- sum(x$phase == "interval")
  header_parts <- character()
  if (!is.null(meta$scenario_name)) {
    header_parts <- c(header_parts, sprintf("'%s'", meta$scenario_name))
  }
  if (!is.null(meta$n_runs) && !is.na(meta$n_runs)) {
    header_parts <- c(header_parts, sprintf("%d runs x %d steps (dt = %g)", meta$n_runs, meta$n_steps, meta$dt))
  }
  step_label <- sprintf(
    "%d interval %s%s",
    n_interval,
    if (n_interval == 1L) "process" else "processes",
    if (isTRUE(meta$has_initial_census)) " + initial census" else ""
  )
  header_parts <- c(header_parts, step_label)
  if (!is.null(meta$state)) {
    st <- meta$state
    n_tag <- if (identical(st$source, "final")) "N_end" else "N"
    st_bits <- c(
      sprintf("%s = %d", n_tag, st$n_living),
      if (st$pedigree) "pedigree: on" else "pedigree: off",
      if (st$n_loci > 0L) sprintf("loci: %d", st$n_loci) else NULL,
      if (!is.null(st$mate_field)) sprintf("mate_field: %s", st$mate_field) else NULL
    )
    header_parts <- c(header_parts, paste(st_bits, collapse = ", "))
  }
  cat(sprintf("<pva_lifecycle %s>\n", paste(header_parts, collapse = " | ")))

  display <- x[, c("step", "phase", "name", "role", "requires", "writes", "creates"), drop = FALSE]
  for (col in c("requires", "writes", "creates")) {
    display[[col]][!nzchar(display[[col]])] <- "-"
  }
  print.data.frame(display, row.names = FALSE, right = FALSE)

  if (is.data.frame(edges) && nrow(edges)) {
    flow_txt <- vapply(seq_len(nrow(edges)), function(i) {
      tag <- if (edges$kind[[i]] == "carryover") " [next interval]" else ""
      sprintf("%s -> %s (%s)%s", edges$from_name[[i]], edges$to_name[[i]], edges$field[[i]], tag)
    }, character(1))
    cat(sprintf("Data flows (%d): %s\n", nrow(edges), paste(flow_txt, collapse = "; ")))
  }
  authoring <- attr(x, "authoring")
  if (is.data.frame(authoring)) {
    shown <- authoring[nzchar(authoring$equations) | authoring$when != "every interval", , drop = FALSE]
    if (nrow(shown)) {
      cat("Authored steps:\n")
      for (i in seq_len(nrow(shown))) {
        cat(sprintf("  %d. %s: %s%s\n", shown$step[[i]], shown$name[[i]], shown$equations[[i]],
                    if (shown$when[[i]] != "every interval") paste0(" {when = ", shown$when[[i]], "}") else ""))
        if (nzchar(shown$parameters[[i]])) cat(sprintf("       with %s\n", shown$parameters[[i]]))
      }
    }
  }
  invisible(x)
}

.short_field <- function(x) {
  sub("^(population|globals)\\.", "", x)
}

.escape_dot <- function(x) {
  x <- gsub("\\\\", "\\\\\\\\", x)
  gsub("\"", "\\\\\"", x)
}

.escape_mermaid <- function(x) {
  gsub("\"", "#quot;", x, fixed = TRUE)
}

format_lifecycle <- function(x, format = c("text", "mermaid", "dot"), state = NULL) {
  format <- match.arg(format)
  lc <- describe_lifecycle(x, state = state)
  edges <- attr(lc, "edges")
  meta <- attr(lc, "metadata")
  interval <- lc[lc$phase == "interval", , drop = FALSE]

  if (format == "text") {
    lines <- utils::capture.output(print(lc))
    return(paste(lines, collapse = "\n"))
  }

  if (format == "mermaid") {
    lines <- c("flowchart LR")
    if (isTRUE(meta$has_initial_census)) {
      init_row <- lc[lc$phase == "initial", , drop = FALSE][1L, ]
      lines <- c(
        lines,
        sprintf('  S0["0. %s (t = 0)"]:::census', .escape_mermaid(init_row$name))
      )
    }
    for (i in seq_len(nrow(interval))) {
      nm <- .escape_mermaid(interval$name[[i]])
      sub_bits <- character()
      if (nzchar(interval$writes[[i]])) {
        w <- paste(.short_field(trimws(strsplit(interval$writes[[i]], ",")[[1L]])), collapse = ", ")
        sub_bits <- c(sub_bits, paste0("writes: ", w))
      }
      if (nzchar(interval$creates[[i]])) {
        sub_bits <- c(sub_bits, paste0("creates: ", interval$creates[[i]]))
      }
      lbl <- if (length(sub_bits)) {
        sprintf("%d. %s (%s)", interval$step[[i]], nm, .escape_mermaid(paste(sub_bits, collapse = "; ")))
      } else {
        sprintf("%d. %s", interval$step[[i]], nm)
      }
      lines <- c(lines, sprintf('  S%d["%s"]:::%s', interval$step[[i]], lbl, interval$role[[i]]))
    }
    if (isTRUE(meta$has_initial_census) && nrow(interval)) {
      lines <- c(lines, sprintf("  S0 --> S%d", interval$step[[1L]]))
    }
    if (nrow(interval) > 1L) {
      for (i in seq_len(nrow(interval) - 1L)) {
        lines <- c(lines, sprintf("  S%d ==> S%d", interval$step[[i]], interval$step[[i + 1L]]))
      }
    }
    if (nrow(interval) >= 1L) {
      dt_lbl <- if (!is.na(meta$dt)) sprintf("t + %g", meta$dt) else "next interval"
      lines <- c(lines, sprintf('  S%d -. "%s" .-> S%d',
                                interval$step[[nrow(interval)]], dt_lbl, interval$step[[1L]]))
    }
    if (is.data.frame(edges) && nrow(edges)) {
      for (i in seq_len(nrow(edges))) {
        fld <- .escape_mermaid(.short_field(edges$field[[i]]))
        tag <- if (edges$kind[[i]] == "carryover") paste0(fld, " (carryover)") else fld
        lines <- c(lines, sprintf('  S%d -. "%s" .-> S%d',
                                  edges$from_step[[i]], tag, edges$to_step[[i]]))
      }
    }
    roles_used <- unique(lc$role)
    for (r in roles_used) {
      pal <- .lifecycle_roles[[r]]
      lines <- c(lines, sprintf("  classDef %s fill:%s,stroke:%s,color:%s,stroke-width:2px",
                                r, pal$fill, pal$stroke, pal$text))
    }
    return(paste(lines, collapse = "\n"))
  }

  # Graphviz DOT format
  lines <- c(
    "digraph OpenPVA_Lifecycle {",
    '  rankdir=LR;',
    '  node [shape=box, style="rounded,filled", fontname="Helvetica", fontsize=10];',
    '  edge [fontname="Helvetica", fontsize=9];'
  )
  if (isTRUE(meta$has_initial_census)) {
    init_row <- lc[lc$phase == "initial", , drop = FALSE][1L, ]
    pal <- .lifecycle_roles[["census"]]
    lines <- c(
      lines,
      sprintf('  S0 [label="0. %s\\n(t = 0)", fillcolor="%s", color="%s", fontcolor="%s"];',
              .escape_dot(init_row$name), pal$fill, pal$stroke, pal$text)
    )
  }
  for (i in seq_len(nrow(interval))) {
    pal <- .lifecycle_roles[[interval$role[[i]]]]
    sub_bits <- character()
    if (nzchar(interval$writes[[i]])) {
      w <- paste(.short_field(trimws(strsplit(interval$writes[[i]], ",")[[1L]])), collapse = ", ")
      sub_bits <- c(sub_bits, paste0("writes: ", w))
    }
    if (nzchar(interval$creates[[i]])) {
      sub_bits <- c(sub_bits, paste0("creates: ", interval$creates[[i]]))
    }
    lbl <- if (length(sub_bits)) {
      sprintf("%d. %s\\n%s", interval$step[[i]], .escape_dot(interval$name[[i]]),
              .escape_dot(paste(sub_bits, collapse = "; ")))
    } else {
      sprintf("%d. %s", interval$step[[i]], .escape_dot(interval$name[[i]]))
    }
    lines <- c(
      lines,
      sprintf('  S%d [label="%s", fillcolor="%s", color="%s", fontcolor="%s"];',
              interval$step[[i]], lbl, pal$fill, pal$stroke, pal$text)
    )
  }
  if (isTRUE(meta$has_initial_census) && nrow(interval)) {
    lines <- c(lines, sprintf('  S0 -> S%d [style=dashed, color="#4D646E"];', interval$step[[1L]]))
  }
  if (nrow(interval) > 1L) {
    for (i in seq_len(nrow(interval) - 1L)) {
      lines <- c(lines, sprintf('  S%d -> S%d [penwidth=2, color="#102C37"];',
                                interval$step[[i]], interval$step[[i + 1L]]))
    }
  }
  if (nrow(interval) >= 1L) {
    dt_lbl <- if (!is.na(meta$dt)) sprintf("next interval (t + %g)", meta$dt) else "next interval"
    lines <- c(lines, sprintf('  S%d -> S%d [style=dashed, color="#8C9AA1", label="%s"];',
                              interval$step[[nrow(interval)]], interval$step[[1L]], dt_lbl))
  }
  if (is.data.frame(edges) && nrow(edges)) {
    for (i in seq_len(nrow(edges))) {
      fld <- .escape_dot(.short_field(edges$field[[i]]))
      col <- if (edges$kind[[i]] == "carryover") "#C97A24" else "#1B6B78"
      lines <- c(lines, sprintf('  S%d -> S%d [style=dotted, color="%s", fontcolor="%s", label="%s"];',
                                edges$from_step[[i]], edges$to_step[[i]], col, col, fld))
    }
  }
  lines <- c(lines, "}")
  paste(lines, collapse = "\n")
}

.draw_rounded_box <- function(x0, y0, x1, y1, r, col, border, lwd = 1.6) {
  rx <- min(r, (x1 - x0) / 4)
  ry <- min(r * 1.15, (y1 - y0) / 4)
  angles <- seq(0, pi / 2, length.out = 10L)
  xs <- c(
    x1 - rx + rx * cos(angles),
    x0 + rx - rx * sin(angles),
    x0 + rx - rx * cos(angles),
    x1 - rx + rx * sin(angles)
  )
  ys <- c(
    y1 - ry + ry * sin(angles),
    y1 - ry + ry * cos(angles),
    y0 + ry - ry * sin(angles),
    y0 + ry - ry * cos(angles)
  )
  graphics::polygon(xs, ys, col = col, border = border, lwd = lwd)
}

.draw_top_bar <- function(x0, y0, x1, y1, r, col) {
  rx <- min(r, (x1 - x0) / 4)
  ry <- min(r * 1.15, (y1 - y0) / 2)
  angles <- seq(0, pi / 2, length.out = 10L)
  xs <- c(
    x1,
    x1 - rx + rx * cos(angles),
    x0 + rx - rx * sin(angles),
    x0
  )
  ys <- c(
    y0,
    y1 - ry + ry * sin(angles),
    y1 - ry + ry * cos(angles),
    y0
  )
  graphics::polygon(xs, ys, col = col, border = NA)
}

.draw_pill_label <- function(x, y, label, col, cex = 0.66) {
  w <- graphics::strwidth(label, cex = cex, font = 3)
  h <- graphics::strheight(label, cex = cex, font = 3)
  pad_x <- 0.85
  pad_y <- 0.65
  graphics::rect(
    x - w / 2 - pad_x, y - h / 2 - pad_y,
    x + w / 2 + pad_x, y + h / 2 + pad_y,
    col = grDevices::adjustcolor("white", alpha.f = 0.92),
    border = NA
  )
  graphics::text(x, y, label, cex = cex, col = col, font = 3)
}

.draw_bezier <- function(x0, y0, cx, cy, x1, y1, col, lty = 1, lwd = 1.5, arrow = TRUE,
                         label_t = 0.5) {
  t <- seq(0, 1, length.out = 36L)
  bx <- (1 - t)^2 * x0 + 2 * (1 - t) * t * cx + t^2 * x1
  by <- (1 - t)^2 * y0 + 2 * (1 - t) * t * cy + t^2 * y1
  graphics::lines(bx, by, col = col, lty = lty, lwd = lwd)
  if (arrow) {
    n <- length(bx)
    graphics::arrows(bx[n - 1L], by[n - 1L], bx[n], by[n],
                     length = 0.08, angle = 24, col = col, lwd = lwd)
  }
  idx <- max(1L, min(length(bx), as.integer(round(1 + label_t * (length(bx) - 1L)))))
  list(x = bx[idx], y = by[idx], bx = bx, by = by)
}

.format_dt <- function(dt) {
  short <- sprintf("%.4g", dt)
  if (abs(as.numeric(short) - dt) <= 1e-12 * max(1, abs(dt))) return(short)
  if (dt > 0 && dt < 1) {
    denom <- round(1 / dt)
    if (denom >= 2 && denom <= 366 && abs(dt - 1 / denom) <= 1e-12) {
      return(sprintf("1/%d", as.integer(denom)))
    }
  }
  short
}

.trunc_label <- function(text, width) {
  if (nchar(text) <= width) return(text)
  paste0(substr(text, 1L, max(1L, width - 3L)), "...")
}

.trunc_to_width <- function(text, max_w, cex, font) {
  if (!nzchar(text) || max_w <= 0) return("")
  if (graphics::strwidth(text, cex = cex, font = font) <= max_w) return(text)
  if (graphics::strwidth("...", cex = cex, font = font) >= max_w) {
    first <- substr(text, 1L, 1L)
    return(if (graphics::strwidth(first, cex = cex, font = font) <= max_w) first else "")
  }
  lo <- 1L
  hi <- nchar(text)
  best <- 0L
  while (lo <= hi) {
    mid <- (lo + hi) %/% 2L
    cand <- paste0(substr(text, 1L, mid), "...")
    if (graphics::strwidth(cand, cex = cex, font = font) <= max_w) {
      best <- mid
      lo <- mid + 1L
    } else {
      hi <- mid - 1L
    }
  }
  if (best > 0L) paste0(substr(text, 1L, best), "...") else "..."
}

.fit_box_label <- function(text, max_w, cex = 0.85, font = 2L, max_lines = 2L) {
  if (!nzchar(text) || max_w <= 0) {
    return(list(label = "", lines = 1L, cex = cex))
  }
  w1 <- graphics::strwidth(text, cex = cex, font = font)
  if (w1 <= max_w) {
    return(list(label = text, lines = 1L, cex = cex))
  }
  min_one_cex <- cex * 0.82
  if (w1 * (min_one_cex / cex) <= max_w) {
    return(list(label = text, lines = 1L, cex = max(min_one_cex, cex * (max_w / w1) * 0.98)))
  }
  if (max_lines >= 2L) {
    seps <- gregexpr("[_ -]", text)[[1L]]
    seps <- seps[seps > 1L & seps < nchar(text)]
    if (length(seps)) {
      cex2 <- min(cex, 0.78)
      best_w <- Inf
      best_pair <- NULL
      for (pos in seps) {
        ch <- substr(text, pos, pos)
        l1 <- if (ch == " ") substr(text, 1L, pos - 1L) else substr(text, 1L, pos)
        l2 <- substr(text, pos + 1L, nchar(text))
        if (!nzchar(l1) || !nzchar(l2)) next
        mw <- max(
          graphics::strwidth(l1, cex = cex2, font = font),
          graphics::strwidth(l2, cex = cex2, font = font)
        )
        if (mw < best_w) {
          best_w <- mw
          best_pair <- c(l1, l2)
        }
      }
      if (!is.null(best_pair)) {
        min_two_cex <- 0.56
        if (best_w <= max_w) {
          return(list(label = paste(best_pair, collapse = "\n"), lines = 2L, cex = cex2))
        }
        scaled <- cex2 * (max_w / best_w) * 0.98
        if (scaled >= min_two_cex) {
          return(list(label = paste(best_pair, collapse = "\n"), lines = 2L, cex = scaled))
        }
        l1 <- .trunc_to_width(best_pair[[1L]], max_w, min_two_cex, font)
        l2 <- .trunc_to_width(best_pair[[2L]], max_w, min_two_cex, font)
        return(list(label = paste(c(l1, l2), collapse = "\n"), lines = 2L, cex = min_two_cex))
      }
    }
  }
  min_cex <- if (max_lines >= 2L) 0.62 else max(0.54, cex * 0.82)
  if (w1 * (min_cex / cex) <= max_w) {
    return(list(label = text, lines = 1L, cex = max(min_cex, cex * (max_w / w1) * 0.98)))
  }
  list(label = .trunc_to_width(text, max_w, min_cex, font), lines = 1L, cex = min_cex)
}

.place_pill_labels <- function(pills, cex = 0.66) {
  if (!length(pills)) return(pills)
  placed <- list()
  pad_x <- 0.85
  pad_y <- 0.65
  margin <- 0.55
  overlaps <- function(x, y, w, h) {
    for (p in placed) {
      if (abs(x - p$x) < (w + p$w) / 2 + margin &&
          abs(y - p$y) < (h + p$h) / 2 + margin) {
        return(TRUE)
      }
    }
    FALSE
  }
  overlap_area <- function(x, y, w, h) {
    area <- 0
    for (p in placed) {
      ox <- max(0, (w + p$w) / 2 + margin - abs(x - p$x))
      oy <- max(0, (h + p$h) / 2 + margin - abs(y - p$y))
      area <- area + ox * oy
    }
    area
  }
  for (k in seq_along(pills)) {
    item <- pills[[k]]
    w <- graphics::strwidth(item$label, cex = cex, font = 3) + 2 * pad_x
    h <- graphics::strheight(item$label, cex = cex, font = 3) + 2 * pad_y
    lo_x <- w / 2 + 1.5
    hi_x <- 98.5 - w / 2
    clamp_x <- function(xv) if (lo_x >= hi_x) 50 else min(max(xv, lo_x), hi_x)
    lo_y <- item$ymin + h / 2
    hi_y <- item$ymax - h / 2
    clamp_y <- function(yv) if (lo_y >= hi_y) (item$ymin + item$ymax) / 2 else min(max(yv, lo_y), hi_y)

    x0 <- clamp_x(item$x)
    y0 <- clamp_y(item$y)
    cand_x <- x0
    cand_y <- y0
    if (!is.null(item$bx) && !is.null(item$by)) {
      idx <- unique(as.integer(round(seq(7L, length(item$bx) - 6L, length.out = 9L))))
      cand_x <- c(cand_x, vapply(item$bx[idx], clamp_x, numeric(1)))
      cand_y <- c(cand_y, vapply(item$by[idx], clamp_y, numeric(1)))
    }
    dy <- max(h + margin, 2.8)
    for (mult in c(1, -1, 2, -2, 3, -3)) {
      cand_x <- c(cand_x, x0)
      cand_y <- c(cand_y, clamp_y(y0 + mult * dy))
    }
    dx <- max(w * 0.65, 5.5)
    for (sx in c(1, -1)) {
      for (sy in c(0, 1, -1, 2, -2)) {
        cand_x <- c(cand_x, clamp_x(x0 + sx * dx))
        cand_y <- c(cand_y, clamp_y(y0 + sy * dy))
      }
    }
    best_i <- 1L
    best_score <- Inf
    for (i in seq_along(cand_x)) {
      if (!overlaps(cand_x[[i]], cand_y[[i]], w, h)) {
        best_i <- i
        best_score <- 0
        break
      }
      sc <- overlap_area(cand_x[[i]], cand_y[[i]], w, h) +
        0.01 * (abs(cand_x[[i]] - x0) + abs(cand_y[[i]] - y0))
      if (sc < best_score) {
        best_score <- sc
        best_i <- i
      }
    }
    item$x <- cand_x[[best_i]]
    item$y <- cand_y[[best_i]]
    item$w <- w
    item$h <- h
    pills[[k]] <- item
    placed[[length(placed) + 1L]] <- item
  }
  pills
}

plot.pva_lifecycle <- function(x, show_flows = TRUE, main = NULL, ...) {
  if (!inherits(x, "pva_lifecycle")) {
    .stop("x must be created by describe_lifecycle()")
  }
  if (!.is_flag(show_flows) && !identical(show_flows, "all")) {
    .stop("show_flows must be TRUE, FALSE or \"all\"")
  }
  meta <- attr(x, "metadata")
  edges <- attr(x, "edges")
  if (isTRUE(show_flows) && is.data.frame(edges) && nrow(edges) &&
      sum(edges$field == "population.age") > 2L) {
    edges <- edges[edges$field != "population.age", , drop = FALSE]
  }
  draw_flows <- isTRUE(show_flows) || identical(show_flows, "all")
  interval <- x[x$phase == "interval", , drop = FALSE]
  n <- nrow(interval)

  if (is.null(main)) {
    main <- if (!is.null(meta$scenario_name)) {
      paste0(meta$scenario_name, ": lifecycle flow")
    } else {
      "OpenPVA lifecycle flow"
    }
  }

  sub_bits <- character()
  if (!is.null(meta$n_runs) && !is.na(meta$n_runs)) {
    sub_bits <- c(sub_bits, sprintf("%d runs x %d steps (dt = %g)", meta$n_runs, meta$n_steps, meta$dt))
  }
  if (!is.null(meta$seed) && !is.na(meta$seed)) {
    sub_bits <- c(sub_bits, sprintf("seed = %d", meta$seed))
  }
  if (isTRUE(meta$has_initial_census)) {
    sub_bits <- c(sub_bits, "initial census at t = 0")
  }
  if (!is.null(meta$state)) {
    st <- meta$state
    n_tag <- if (identical(st$source, "final")) "N_end" else "N"
    sub_bits <- c(
      sub_bits,
      sprintf("%s = %d", n_tag, st$n_living),
      if (st$pedigree) "pedigree = TRUE" else NULL,
      if (st$n_loci > 0L) sprintf("n_loci = %d", st$n_loci) else NULL,
      if (!is.null(st$mate_field)) sprintf("mate_field = '%s'", st$mate_field) else NULL
    )
  }

  op <- graphics::par(mar = c(0.6, 0.6, 2.8, 0.6), xpd = NA)
  on.exit(graphics::par(op), add = TRUE)

  graphics::plot.new()
  graphics::plot.window(xlim = c(0, 100), ylim = c(0, 100))
  graphics::title(main = main, col.main = "#102C37", cex.main = 1.15, line = 1.4)
  if (length(sub_bits)) {
    graphics::mtext(paste(sub_bits, collapse = "  |  "), side = 3L, line = 0.2,
                    cex = 0.80, col = "#4A616A")
  }

  if (!n) {
    graphics::text(50, 52, "No interval processes", col = "#4A616A", cex = 1.0)
    return(invisible(x))
  }

  # Layout: single horizontal row for <= 5 processes; 2-row clockwise loop for >= 6.
  two_row <- n >= 6L
  if (!two_row) {
    n_cols <- n
    margin_x <- 6
    gap_x <- if (n > 1L) 4.5 else 0
    box_w <- min(20, (100 - 2 * margin_x - (n_cols - 1L) * gap_x) / n_cols)
    total_w <- n_cols * box_w + (n_cols - 1L) * gap_x
    start_x <- (100 - total_w) / 2
    cx <- start_x + (seq_len(n) - 1L) * (box_w + gap_x) + box_w / 2
    cy <- rep(50, n)
    box_h <- 20
    row_id <- rep(1L, n)
  } else {
    n_top <- ceiling(n / 2)
    n_bot <- n - n_top
    n_cols <- max(n_top, n_bot)
    margin_x <- if (n_cols <= 6L) 9 else 4
    avail_w <- 100 - 2 * margin_x
    gap_x <- if (n_cols > 1L) min(4.5, avail_w / (3 * n_cols)) else 0
    box_w <- max(1.5, min(18.5, (avail_w - (n_cols - 1L) * gap_x) / n_cols))
    total_w <- n_cols * box_w + (n_cols - 1L) * gap_x
    start_x <- (100 - total_w) / 2
    col_x <- start_x + (seq_len(n_cols) - 1L) * (box_w + gap_x) + box_w / 2
    # Clockwise loop: top row left->right, bottom row right->left
    bot_cols <- rev(col_x[seq_len(n_bot)])
    if (n_bot < n_cols) {
      bot_cols <- rev(seq(col_x[1L], col_x[n_cols], length.out = max(2L, n_bot)))[seq_len(n_bot)]
    }
    cx <- c(col_x[seq_len(n_top)], bot_cols)
    cy <- c(rep(70, n_top), rep(30, n_bot))
    box_h <- 18
    row_id <- c(rep(1L, n_top), rep(2L, n_bot))
  }

  # 1. Execution backbone arrows
  arrow_col <- "#102C37"
  if (n > 1L) {
    for (i in seq_len(n - 1L)) {
      if (row_id[i] == row_id[i + 1L]) {
        dir_x <- sign(cx[i + 1L] - cx[i])
        graphics::arrows(
          cx[i] + dir_x * (box_w / 2 + 0.5), cy[i],
          cx[i + 1L] - dir_x * (box_w / 2 + 0.5), cy[i + 1L],
          length = 0.09, angle = 24, col = arrow_col, lwd = 2.0
        )
      } else {
        # Turn cleanly down right-hand side from end of top row to start of bottom row
        turn_x <- max(cx[i], cx[i + 1L]) + box_w / 2 + 3.5
        graphics::lines(
          c(cx[i] + box_w / 2 + 0.4, turn_x, turn_x),
          c(cy[i], cy[i], cy[i + 1L]),
          col = arrow_col, lwd = 2.0
        )
        graphics::arrows(
          turn_x, cy[i + 1L],
          cx[i + 1L] + box_w / 2 + 0.6, cy[i + 1L],
          length = 0.09, angle = 24, col = arrow_col, lwd = 2.0
        )
      }
    }
  }

  # 2. Cycle-return loop arrow (closes the interval back to step 1)
  dt_lbl <- if (!is.na(meta$dt)) sprintf("next interval (t + %s)", .format_dt(meta$dt)) else "next interval"
  loop_col <- "#7D919A"
  if (!two_row) {
    y_bot <- cy[1L] - box_h / 2 - 11
    x_out <- if (n == 1L) cx[1L] + box_w * 0.24 else cx[n]
    x_in <- if (n == 1L) cx[1L] - box_w * 0.24 else cx[1L]
    graphics::lines(
      c(x_out, x_out, x_in),
      c(cy[n] - box_h / 2 - 0.5, y_bot, y_bot),
      col = loop_col, lwd = 1.6, lty = 2
    )
    graphics::arrows(
      x_in, y_bot, x_in, cy[1L] - box_h / 2 - 0.8,
      length = 0.08, angle = 24, col = loop_col, lwd = 1.6
    )
    graphics::text((x_out + x_in) / 2, y_bot - 3.0, dt_lbl, cex = 0.74, col = "#5B6F78", font = 3)
  } else {
    left_x <- min(cx) - box_w / 2 - 3.8
    graphics::lines(
      c(cx[n] - box_w / 2 - 0.4, left_x, left_x),
      c(cy[n], cy[n], cy[1L]),
      col = loop_col, lwd = 1.6, lty = 2
    )
    graphics::arrows(
      left_x, cy[1L], cx[1L] - box_w / 2 - 0.6, cy[1L],
      length = 0.08, angle = 24, col = loop_col, lwd = 1.6
    )
    graphics::text(left_x - 2.2, (cy[1L] + cy[n]) / 2, dt_lbl,
                   srt = 90, cex = 0.72, col = "#5B6F78", font = 3)
  }

  # 3. Data-flow dependency arcs (draw all curves first, then deconflicted pill labels)
  if (draw_flows && is.data.frame(edges) && nrow(edges)) {
    # Collapse parallel edges between the same (from_step, to_step, kind) pair
    keys <- paste(edges$from_step, edges$to_step, edges$kind, sep = ":")
    uniq <- unique(keys)
    # Count cross-row flows upfront to stagger label anchors cleanly across the central channel
    n_mid <- if (two_row) {
      sum(vapply(uniq, function(u) {
        idx <- match(u, keys)
        row_id[edges$from_step[[idx]]] != row_id[edges$to_step[[idx]]]
      }, logical(1)))
    } else 0L
    mid_ts <- if (n_mid <= 1L) 0.5 else seq(0.28, 0.72, length.out = min(n_mid, 5L))
    # Track arc index per zone so multiple arcs stack gracefully without collision
    zone_counts <- list(top = 0L, mid = 0L, bot = 0L)
    pills <- list()
    for (u in uniq) {
      sub_e <- edges[keys == u, , drop = FALSE]
      s <- sub_e$from_step[[1L]]
      t_idx <- sub_e$to_step[[1L]]
      carry <- sub_e$kind[[1L]] == "carryover"
      lbl <- paste(.short_field(sub_e$field), collapse = ", ")
      if (carry) lbl <- paste0(lbl, " (t+1)")
      fcol <- if (carry) "#C97A24" else "#1B6B78"

      if (!two_row) {
        zone_counts$top <- zone_counts$top + 1L
        lift <- 12 + 8 * (zone_counts$top - 1L)
        y_edge <- cy[1L] + box_h / 2 + 0.5
        mid <- .draw_bezier(
          cx[s], y_edge, (cx[s] + cx[t_idx]) / 2, min(97, y_edge + lift),
          cx[t_idx], y_edge, col = fcol, lty = if (carry) 3 else 2, lwd = 1.45
        )
        pills[[length(pills) + 1L]] <- list(
          x = mid$x, y = mid$y + 1.8, label = .trunc_label(lbl, 24L), col = fcol,
          ymin = y_edge + 1.8, ymax = 97.5, bx = NULL, by = NULL
        )
      } else if (row_id[s] == 1L && row_id[t_idx] == 1L) {
        zone_counts$top <- zone_counts$top + 1L
        lift <- 9 + 6.5 * (zone_counts$top - 1L)
        y_edge <- cy[s] + box_h / 2 + 0.5
        mid <- .draw_bezier(
          cx[s], y_edge, (cx[s] + cx[t_idx]) / 2, min(97, y_edge + lift),
          cx[t_idx], y_edge, col = fcol, lty = if (carry) 3 else 2, lwd = 1.45
        )
        pills[[length(pills) + 1L]] <- list(
          x = mid$x, y = mid$y + 1.8, label = .trunc_label(lbl, 24L), col = fcol,
          ymin = y_edge + 1.8, ymax = 97.5, bx = NULL, by = NULL
        )
      } else if (row_id[s] == 2L && row_id[t_idx] == 2L) {
        zone_counts$bot <- zone_counts$bot + 1L
        drop <- 9 + 6.5 * (zone_counts$bot - 1L)
        y_edge <- cy[s] - box_h / 2 - 0.5
        mid <- .draw_bezier(
          cx[s], y_edge, (cx[s] + cx[t_idx]) / 2, max(10, y_edge - drop),
          cx[t_idx], y_edge, col = fcol, lty = if (carry) 3 else 2, lwd = 1.45
        )
        pills[[length(pills) + 1L]] <- list(
          x = mid$x, y = mid$y - 1.9, label = .trunc_label(lbl, 24L), col = fcol,
          ymin = 7.5, ymax = y_edge - 1.8, bx = NULL, by = NULL
        )
      } else {
        # Cross-row flow through the central channel between y = 39 and y = 61
        zone_counts$mid <- zone_counts$mid + 1L
        y_start <- if (row_id[s] == 1L) cy[s] - box_h / 2 - 0.5 else cy[s] + box_h / 2 + 0.5
        y_end <- if (row_id[t_idx] == 1L) cy[t_idx] - box_h / 2 - 0.5 else cy[t_idx] + box_h / 2 + 0.5
        x_shift <- ((zone_counts$mid %% 2L) * 2L - 1L) * min(11, 3.8 * ceiling(zone_counts$mid / 2))
        ctrl_x <- min(max((cx[s] + cx[t_idx]) / 2 + x_shift, 6), 94)
        lbl_t <- mid_ts[((zone_counts$mid - 1L) %% length(mid_ts)) + 1L]
        mid <- .draw_bezier(
          cx[s], y_start, ctrl_x, 50,
          cx[t_idx], y_end, col = fcol, lty = if (carry) 3 else 2, lwd = 1.45,
          label_t = lbl_t
        )
        pills[[length(pills) + 1L]] <- list(
          x = mid$x, y = mid$y, label = .trunc_label(lbl, 22L), col = fcol,
          ymin = 41.2, ymax = 58.8, bx = mid$bx, by = mid$by
        )
      }
    }
    pills <- .place_pill_labels(pills, cex = 0.66)
    for (p in pills) {
      .draw_pill_label(p$x, p$y, p$label, col = p$col, cex = 0.66)
    }
  }

  # 4. Process node boxes
  for (i in seq_len(n)) {
    role <- interval$role[[i]]
    pal <- .lifecycle_roles[[role]]
    x0 <- cx[i] - box_w / 2
    x1 <- cx[i] + box_w / 2
    y0 <- cy[i] - box_h / 2
    y1 <- cy[i] + box_h / 2

    .draw_rounded_box(x0, y0, x1, y1, r = 1.6, col = pal$fill, border = NA)
    # Crisp role-colored top bar with matching rounded upper corners
    bar_h <- 4.5
    .draw_top_bar(x0, y1 - bar_h, x1, y1, r = 1.6, col = pal$stroke)
    .draw_rounded_box(x0, y0, x1, y1, r = 1.6, col = NA, border = pal$stroke, lwd = 1.8)
    step_lbl <- sprintf("%d", interval$step[[i]])
    graphics::text(x0 + 1.1, y1 - bar_h / 2, step_lbl,
                   adj = c(0, 0.5), cex = 0.72, font = 2, col = "white")
    step_w <- graphics::strwidth(step_lbl, cex = 0.72, font = 2)
    role_avail <- box_w - step_w - 2.6
    if (role_avail > 1.5) {
      role_w <- graphics::strwidth(pal$label, cex = 0.62)
      role_cex <- if (role_w <= role_avail) 0.62 else 0.62 * (role_avail / role_w) * 0.96
      if (role_cex >= 0.44) {
        graphics::text(x1 - 1.0, y1 - bar_h / 2, pal$label,
                       adj = c(1, 0.5), cex = role_cex, col = "#F2F7F8")
      }
    }

    # Process name centered, wrapping onto two lines before truncating
    inner_w <- max(0.5, box_w - 1.6)
    title_fit <- .fit_box_label(interval$name[[i]], inner_w, cex = 0.85, font = 2L, max_lines = 2L)
    title_y <- if (title_fit$lines == 2L) cy[i] + 0.1 else cy[i] + 0.7
    graphics::text(cx[i], title_y, title_fit$label,
                   cex = title_fit$cex, font = 2, col = pal$text)

    # Concise field-effect subtitle
    tag <- if (nzchar(interval$creates[[i]])) {
      cf <- trimws(strsplit(interval$creates[[i]], ",")[[1L]])
      extra <- setdiff(cf, c("sex", "age", "mother_id", "father_id"))
      if (role == "demography") {
        if (length(extra)) paste0("+ births (", paste(extra, collapse = ", "), ")") else "+ births"
      } else {
        if (length(extra)) paste0("+ releases (", paste(extra, collapse = ", "), ")") else "+ releases"
      }
    } else if (nzchar(interval$writes[[i]])) {
      w <- .short_field(trimws(strsplit(interval$writes[[i]], ",")[[1L]]))
      paste0("writes: ", paste(w, collapse = ", "))
    } else {
      "observer"
    }
    sub_fit <- .fit_box_label(tag, inner_w, cex = 0.66, font = 1L, max_lines = 1L)
    sub_y <- if (title_fit$lines == 2L) cy[i] - 5.9 else cy[i] - 4.8
    graphics::text(cx[i], sub_y, sub_fit$label,
                   cex = sub_fit$cex, col = "#4A616A")
  }

  # 5. Compact bottom role legend (only roles actually present)
  roles_used <- intersect(names(.lifecycle_roles), unique(interval$role))
  if (length(roles_used)) {
    leg_labels <- vapply(roles_used, function(r) .lifecycle_roles[[r]]$label, character(1))
    leg_fills <- vapply(roles_used, function(r) .lifecycle_roles[[r]]$fill, character(1))
    leg_borders <- vapply(roles_used, function(r) .lifecycle_roles[[r]]$stroke, character(1))
    graphics::legend(
      "bottom",
      legend = leg_labels,
      fill = leg_fills,
      border = leg_borders,
      horiz = TRUE,
      bty = "n",
      cex = 0.75,
      inset = c(0, -0.02)
    )
  }

  invisible(x)
}

plot.pva_scenario <- function(x, state = NULL, show_flows = TRUE, main = NULL, ...) {
  lc <- describe_lifecycle(x, state = state)
  plot.pva_lifecycle(lc, show_flows = show_flows, main = main, ...)
}

plot.pva_model <- function(x, state = NULL, show_flows = TRUE, main = NULL, ...) {
  lc <- describe_lifecycle(x, state = state)
  plot.pva_lifecycle(lc, show_flows = show_flows, main = main, ...)
}
