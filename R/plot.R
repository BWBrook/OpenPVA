.plot_frame <- function(x, y, defaults, dots, add = FALSE) {
  if (add) return(invisible(NULL))
  settings <- utils::modifyList(defaults, dots)
  do.call(graphics::plot.default, c(list(x = x, y = y, type = "n"), settings))
}

.plot_range <- function(..., fallback = c(0, 1)) {
  values <- c(...)
  values <- values[is.finite(values)]
  if (length(values)) range(values) else fallback
}

# A ribbon between two curves, drawn separately over each run of years in
# which both are defined.
.plot_ribbon <- function(x, lower, upper, col, step = FALSE) {
  if (step) {
    corners <- rep(seq_along(x), each = 2L)
    x <- x[corners[-1L]]
    heights <- corners[-length(corners)]
    lower <- lower[heights]
    upper <- upper[heights]
  }
  ok <- !is.na(lower) & !is.na(upper)
  group <- cumsum(c(TRUE, diff(ok) != 0L))
  for (piece in unique(group[ok])) {
    rows <- which(group == piece)
    if (length(rows) > 1L) {
      graphics::polygon(c(x[rows], rev(x[rows])), c(lower[rows], rev(upper[rows])),
                        col = col, border = NA)
    } else {
      graphics::segments(x[rows], lower[rows], x[rows], upper[rows], col = col, lwd = 3)
    }
  }
}

plot.pva_run <- function(
    x,
    type = c("trajectory", "risk", "accounting"),
    metric = "n_alive",
    threshold = 1,
    runs = 20L,
    process_name = NULL,
    include_initial = NULL,
    occurrence = NULL,
    add = FALSE,
    time_axis = c("auto", "elapsed", "interval"),
    ...) {
  type <- match.arg(type)
  time_axis <- match.arg(time_axis)
  runs <- .as_count(runs, "runs")
  if (!.is_flag(add)) .stop("add must be TRUE or FALSE")
  step_dt <- .resolve_dt(x)
  use_elapsed <- switch(
    time_axis,
    auto = !is.na(step_dt),
    elapsed = {
      if (is.na(step_dt)) .stop("time_axis = 'elapsed' requires a positive x$scenario$dt")
      TRUE
    },
    interval = FALSE
  )
  default_xlab <- if (use_elapsed) "Elapsed time" else "Interval"
  dots <- list(...)
  ink <- if (is.null(dots[["col"]])) "#1F4E79" else dots[["col"]][1L]
  band <- grDevices::adjustcolor(ink, alpha.f = 0.25)
  if (type == "accounting") {
    table <- summarise_accounting(x)
    time <- sort(unique(table$time))
    n_runs <- length(unique(table$run))
    index <- match(table$time, time)
    average <- function(value) as.vector(rowsum(value, index)) / n_runs
    births <- average(table$births)
    released <- average(table$introductions)
    deaths <- average(table$deaths_resident + table$deaths_born + table$deaths_introduced)
    removed <- average(table$removals_resident + table$removals_born +
                         table$removals_introduced)
    net <- average(table$n_end - table$n_start)
    failed <- as.vector(rowsum(as.integer(!table$reconciled), index))
    x_step <- if (use_elapsed) step_dt else 1
    x_pos <- (time + 1L) * x_step
    .plot_frame(
      x_pos, net,
      list(xlab = default_xlab, ylab = "Mean individuals per replicate",
           main = paste0(x$scenario$name, ": accounting"),
           xlim = range(x_pos) + c(-0.5, 0.5) * x_step,
           ylim = .plot_range(births + released, -(deaths + removed), net)),
      dots, add
    )
    fills <- c(births = "#4C9F70", introductions = "#A6D8B7",
               deaths = "#B5533C", removals = "#E3A792")
    left <- x_pos - 0.4 * x_step
    right <- x_pos + 0.4 * x_step
    graphics::rect(left, 0, right, births, col = fills[[1L]], border = NA)
    graphics::rect(left, births, right, births + released, col = fills[[2L]], border = NA)
    graphics::rect(left, -deaths, right, 0, col = fills[[3L]], border = NA)
    graphics::rect(left, -(deaths + removed), right, -deaths, col = fills[[4L]], border = NA)
    graphics::abline(h = 0, col = "grey40")
    graphics::points(x_pos, net, pch = 21, bg = "white", type = "b")
    bad <- failed > 0
    if (any(bad)) {
      graphics::points(x_pos[bad], net[bad], pch = 4, col = "red", lwd = 2, cex = 1.6)
    }
    if (!add) {
      graphics::legend(
        "topright", bty = "n", cex = 0.8,
        legend = c(names(fills), "net change",
                   sprintf("unreconciled intervals: %d", sum(bad))),
        fill = c(fills, NA, NA), border = NA,
        pch = c(rep(NA, 4L), 21, 4), col = c(rep(NA, 4L), "black", "red")
      )
    }
    return(invisible(table))
  }
  table <- summarise_trajectory(x, metric, threshold, process_name, include_initial, occurrence)
  x_pos <- if (use_elapsed) table$elapsed else table$year
  shape <- if (length(x_pos) > 1L) "l" else "p"
  if (type == "risk") {
    .plot_frame(
      x_pos, table$p_ever_below,
      list(xlab = default_xlab, ylim = c(0, 1),
           ylab = sprintf("P(%s has fallen below %g)", metric, threshold),
           main = paste0(x$scenario$name, ": cumulative risk")),
      dots, add
    )
    .plot_ribbon(x_pos, table$p_ever_below_lower, table$p_ever_below_upper, band, step = TRUE)
    graphics::lines(x_pos, table$p_ever_below, type = if (shape == "l") "s" else "p",
                    col = ink, lwd = 2, pch = 16)
    return(invisible(table))
  }
  paths <- .census_matrix(x, metric, process_name, include_initial, occurrence,
                          allow_extinct = TRUE)$values
  paths <- paths[seq_len(min(runs, nrow(paths))), , drop = FALSE]
  .plot_frame(
    x_pos, table$median,
    list(xlab = default_xlab, ylab = metric, main = paste0(x$scenario$name, ": trajectories"),
         ylim = .plot_range(table$q05, table$q95, paths, threshold)),
    dots, add
  )
  .plot_ribbon(x_pos, table$q05, table$q95, band)
  .plot_ribbon(x_pos, table$q25, table$q75, grDevices::adjustcolor(ink, alpha.f = 0.4))
  for (run in seq_len(nrow(paths))) {
    graphics::lines(x_pos, paths[run, ], type = shape, pch = 1, col = "grey60", lwd = 0.6)
  }
  graphics::lines(x_pos, table$median, type = shape, pch = 16, col = ink, lwd = 2)
  graphics::abline(h = threshold, lty = 2, col = "grey30")
  invisible(table)
}

plot.pva_ensemble <- function(x, y = "p_ever_below", by = NULL, ...) {
  if (!.is_name(y) || !is.numeric(x[[y]])) {
    .stop("y must name one numeric summary column of the ensemble")
  }
  if (is.null(by)) {
    by <- intersect(attr(x, "provenance")$design, names(x))
  }
  if (!is.character(by) || !length(by) || !all(by %in% names(x))) {
    .stop("by must name one or more columns of the ensemble")
  }
  estimate <- x[[y]]
  spread <- sub("_mean$", "", y)
  lower <- x[[paste0(y, "_lower")]]
  upper <- x[[paste0(y, "_upper")]]
  if (is.null(lower) || is.null(upper)) {
    error <- x[[paste0(spread, "_mcse")]]
    half <- if (is.null(error)) NA_real_ else stats::qnorm(0.975) * error
    lower <- estimate - half
    upper <- estimate + half
  }
  label <- do.call(paste, c(unname(lapply(by, function(column) format(x[[column]]))), sep = " | "))
  table <- data.frame(
    label = label, estimate = estimate, lower = lower, upper = upper,
    stringsAsFactors = FALSE
  )
  position <- seq_len(nrow(table))
  dots <- list(...)
  ink <- rep_len(if (is.null(dots[["col"]])) "#1F4E79" else dots[["col"]], nrow(table))
  dots[["col"]] <- NULL
  xaxt <- if (is.null(dots$xaxt)) graphics::par("xaxt") else dots$xaxt
  dots$xaxt <- "n"
  .plot_frame(
    position, estimate,
    list(xlab = paste(by, collapse = " | "), ylab = y,
         xlim = c(0.5, nrow(table) + 0.5),
         ylim = .plot_range(estimate, lower, upper)),
    dots
  )
  if (xaxt != "n" && !isFALSE(dots$axes)) {
    graphics::axis(1L, at = position, labels = label, xaxt = xaxt)
  }
  ok <- !is.na(lower) & !is.na(upper)
  graphics::segments(position[ok], lower[ok], position[ok], upper[ok], col = ink[ok], lwd = 2)
  graphics::points(position, estimate, pch = 21, bg = "white", col = ink, cex = 1.3)
  invisible(table)
}
