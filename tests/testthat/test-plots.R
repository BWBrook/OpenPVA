# Render one view on a null device, to a PDF file and, where the build has it,
# to a PNG file. Each device must preserve graphics styling and the RNG.
render <- function(draw) {
  set.seed(77L)
  seed <- .Random.seed
  devices <- list(null = function() grDevices::pdf(NULL))
  pdf_file <- tempfile(fileext = ".pdf")
  devices$pdf <- function() grDevices::pdf(pdf_file)
  png_file <- tempfile(fileext = ".png")
  if (isTRUE(capabilities("png"))) {
    devices$png <- function() grDevices::png(png_file, width = 640, height = 480)
  }
  on.exit(unlink(c(pdf_file, png_file)), add = TRUE)
  tables <- list()
  coordinates <- c("usr", "xaxp", "yaxp", "xlog", "ylog", "mfg", "page", "plt", "fig", "new",
                   "cin", "cra", "csi", "cxy", "din", "pin")
  for (device in names(devices)) {
    devices[[device]]()
    graphics::par(mar = c(3.5, 4, 2.5, 1), las = 1L)
    before <- graphics::par(no.readonly = TRUE)
    visible <- withVisible(draw())
    after <- graphics::par(no.readonly = TRUE)
    grDevices::dev.off()
    expect_false(visible$visible)
    styling <- setdiff(names(before), coordinates)
    expect_identical(after[styling], before[styling])
    tables[[device]] <- visible$value
  }
  expect_identical(.Random.seed, seed)
  expect_gt(file.size(pdf_file), 1000)
  if (!is.null(devices$png)) expect_gt(file.size(png_file), 1000)
  for (table in tables) expect_identical(table, tables[[1L]])
  expect_false(file.exists("Rplots.pdf"))
  tables[[1L]]
}

plot_scenario <- function(n_runs = 12L, n_steps = 6L, survival = 0.8) {
  scenario_spec(
    "plots", n_runs = n_runs, n_steps = n_steps, seed = 12L,
    init_fun = function() pva_state(pva_population(rep(c("F", "M"), 3L), 1L),
                                    pedigree = TRUE, n_loci = 3L),
    processes = list(
      survival_process(survival),
      reproduction_process(0.5, litter_poisson(1), offspring_sex_bernoulli(0.5),
                           mate = mate_random(always)),
      census_process(genetic_metrics())
    ),
    initial_census = census_process(genetic_metrics())
  )
}

test_that("every run view renders headlessly and returns its summary table", {
  run <- run_scenario(plot_scenario())
  expect_identical(render(function() plot(run, threshold = 3)),
                   summarise_trajectory(run, threshold = 3))
  expect_identical(render(function() plot(run, type = "risk", threshold = 3, main = "Risk")),
                   summarise_trajectory(run, threshold = 3))
  expect_identical(render(function() plot(run, type = "accounting")), summarise_accounting(run))
  expect_identical(render(function() plot(run, runs = 0L, ylim = c(0, 50), log = "")),
                   summarise_trajectory(run))
  expect_error(plot(run, type = "pie"), "arg")
  expect_error(plot(run, metric = "absent"), "metric")
})

test_that("extinct replicates, single runs and single steps still plot", {
  # Every replicate dies out, so genetic metrics go missing and then vanish.
  doomed <- run_scenario(plot_scenario(survival = 0.3))
  expect_gt(sum(doomed$census$n_alive == 0), 20)
  heterozygosity <- render(function() plot(doomed, metric = "expected_heterozygosity"))
  expect_identical(heterozygosity, summarise_trajectory(doomed, metric = "expected_heterozygosity"))
  expect_true(any(heterozygosity$n_observed == 0L) || anyNA(heterozygosity$median) ||
                min(heterozygosity$n_observed) < heterozygosity$n_runs[1L])
  expect_identical(render(function() plot(doomed, type = "risk")), summarise_trajectory(doomed))
  expect_identical(render(function() plot(doomed)), summarise_trajectory(doomed))

  single <- run_scenario(plot_scenario(n_runs = 1L, n_steps = 1L))
  for (type in c("trajectory", "risk")) {
    expect_identical(render(function() plot(single, type = type)), summarise_trajectory(single))
  }
  expect_identical(render(function() plot(single, type = "accounting")),
                   summarise_accounting(single))
  bare <- single
  bare$scenario$initial_census <- NULL
  bare$census <- bare$census[bare$census$phase == "interval", ]
  expect_identical(nrow(render(function() plot(bare))), 1L)
})

test_that("a broken accounting ledger is plotted and flagged, not hidden", {
  run <- run_scenario(plot_scenario())
  broken <- run
  broken$accounting$n_after[broken$accounting$time == 2L] <-
    broken$accounting$n_after[broken$accounting$time == 2L] + 1L
  table <- render(function() plot(broken, type = "accounting"))
  expect_identical(table, summarise_accounting(broken))
  expect_false(all(table$reconciled))
  expect_true(all(summarise_accounting(run)$reconciled))
})

test_that("ensembles carry a class and plot their contrasts with intervals", {
  design <- expand.grid(survival = c(0.6, 0.9), harvest = c(0, 1))
  build <- function(row) {
    list(n_steps = 5L, init_fun = function() adult_population(4L, 4L),
         processes = list(survival_process(row$survival), removal_process(count = row$harvest),
                          census_process()))
  }
  ensemble <- run_pva_ensemble(design, build, n_runs = 20L, seed = 2L,
                               summarise = function(result, row) summarise_pva(result, threshold = 3))
  expect_s3_class(ensemble, c("pva_ensemble", "data.frame"), exact = TRUE)
  expect_identical(attr(ensemble, "provenance")$design, c("survival", "harvest"))
  printed <- utils::capture.output(shown <- withVisible(print(ensemble)))
  expect_match(printed[1L], "rows: 4 .*runs/member: 20 .*root seed: 2")
  expect_true(any(grepl("survival", printed, fixed = TRUE)))
  expect_false(shown$visible)
  expect_identical(shown$value, ensemble)
  risk <- render(function() plot(ensemble))
  expect_identical(risk$estimate, ensemble$p_ever_below)
  expect_identical(risk$lower, ensemble$p_ever_below_lower)
  expect_identical(risk$upper, ensemble$p_ever_below_upper)
  expect_identical(risk$label, paste(format(design$survival), format(design$harvest), sep = " | "))
  final <- render(function() plot(ensemble, y = "final_mean", by = "survival"))
  expect_equal(final$upper - final$estimate, stats::qnorm(0.975) * ensemble$final_mcse)
  bare <- render(function() plot(ensemble, y = "final_median", by = "harvest"))
  expect_true(all(is.na(bare$lower)))
  expect_error(plot(ensemble, y = "absent"), "numeric summary column")
  expect_error(plot(ensemble, by = "absent"), "columns of the ensemble")
})

test_that("run overlays and ensemble labels use the current panel's data coordinates", {
  run <- run_scenario(plot_scenario(n_runs = 2L, n_steps = 3L))
  ensemble <- structure(
    data.frame(setting = c("NorthPatch", "SouthPatch"), risk = c(0.25, 0.75)),
    class = c("pva_ensemble", "data.frame"), provenance = list(design = "setting")
  )
  set.seed(311L)
  seed <- .Random.seed
  directory <- tempfile()
  dir.create(directory)
  on.exit(unlink(directory, recursive = TRUE))
  for (xaxt in c("s", "n")) {
    filename <- file.path(directory, paste0(xaxt, "-%d.pdf"))
    grDevices::pdf(filename, onefile = FALSE, compress = FALSE, useKerning = FALSE,
                   colormodel = "rgb")
    tryCatch({
      graphics::par(mfrow = c(1L, 2L))
      plot(run, xlim = c(-1, 4), ylim = c(0, 16), xaxs = "i", yaxs = "i")
      expect_identical(graphics::par("usr"), c(-1, 4, 0, 16))
      graphics::abline(h = 8, col = "magenta")
      overlay <- plot(run, add = TRUE, runs = 0L, col = "purple")
      expect_identical(overlay, summarise_trajectory(run))
      expect_identical(graphics::par("usr"), c(-1, 4, 0, 16))
      expect_identical(graphics::par("mfg")[1:2], c(1L, 1L))
      plot(ensemble, y = "risk", ylim = c(0, 1), xaxs = "i", yaxs = "i", xaxt = xaxt)
      expect_identical(graphics::par("usr"), c(0.5, 2.5, 0, 1))
      expect_identical(graphics::par("mfg")[1:2], c(1L, 2L))
      graphics::abline(h = 0.5, col = "red")
    }, finally = grDevices::dev.off())
    pages <- list.files(directory, pattern = paste0("^", xaxt, "-"), full.names = TRUE)
    expect_length(pages, 1L)
    content <- readLines(pages, warn = FALSE, skipNul = TRUE, encoding = "latin1")
    expect_true(any(grepl("1.000 0.000 1.000 RG", content, fixed = TRUE, useBytes = TRUE)))
    expect_identical(any(grepl("NorthPatch", content, fixed = TRUE, useBytes = TRUE)), xaxt == "s")
  }
  expect_identical(.Random.seed, seed)
})

test_that("plot.pva_run respects sub-annual dt and time_axis across all three views", {
  m_month <- pva_model(
    init = pva_population(sex = c("F", "M"), age = c(0L, 0L)),
    n_steps = 12L, dt = 1 / 12
  ) |>
    step_remove(count = 1L, when = ~ time == 5L) |>
    step_census()
  fit <- run_scenario(compile_scenario(m_month, n_runs = 2L, seed = 81L))

  expect_identical(render(function() plot(fit, threshold = 2)),
                   summarise_trajectory(fit, threshold = 2))
  expect_identical(render(function() plot(fit, type = "risk", threshold = 2)),
                   summarise_trajectory(fit, threshold = 2))
  expect_identical(render(function() plot(fit, type = "accounting")),
                   summarise_accounting(fit))
  expect_identical(render(function() plot(fit, time_axis = "interval", threshold = 2)),
                   summarise_trajectory(fit, threshold = 2))

  # Verify actual plotted coordinates and axis labels in uncompressed PDF output
  for (view in c("trajectory", "risk", "accounting")) {
    tf_elapsed <- tempfile(fileext = ".pdf")
    tf_interval <- tempfile(fileext = ".pdf")
    tf_custom <- tempfile(fileext = ".pdf")
    on.exit(unlink(c(tf_elapsed, tf_interval, tf_custom)), add = TRUE)

    grDevices::pdf(tf_elapsed, compress = FALSE, useKerning = FALSE)
    plot(fit, type = view, threshold = 2, xaxs = "i")
    usr_elapsed <- graphics::par("usr")[1:2]
    grDevices::dev.off()

    grDevices::pdf(tf_interval, compress = FALSE, useKerning = FALSE)
    plot(fit, type = view, threshold = 2, time_axis = "interval", xaxs = "i")
    usr_interval <- graphics::par("usr")[1:2]
    grDevices::dev.off()

    grDevices::pdf(tf_custom, compress = FALSE, useKerning = FALSE)
    plot(fit, type = view, threshold = 2, xlab = "Years")
    grDevices::dev.off()

    if (view == "accounting") {
      expect_equal(usr_elapsed, c(0.5, 12.5) / 12)
      expect_equal(usr_interval, c(0.5, 12.5))
    } else {
      expect_equal(usr_elapsed, c(0, 1))
      expect_equal(usr_interval, c(0, 12))
    }

    txt_elapsed <- readLines(tf_elapsed, warn = FALSE, skipNul = TRUE, encoding = "latin1")
    txt_interval <- readLines(tf_interval, warn = FALSE, skipNul = TRUE, encoding = "latin1")
    txt_custom <- readLines(tf_custom, warn = FALSE, skipNul = TRUE, encoding = "latin1")
    expect_true(any(grepl("Elapsed time", txt_elapsed, fixed = TRUE, useBytes = TRUE)))
    expect_false(any(grepl("(Year)", txt_elapsed, fixed = TRUE, useBytes = TRUE)))
    expect_true(any(grepl("Interval", txt_interval, fixed = TRUE, useBytes = TRUE)))
    expect_true(any(grepl("Years", txt_custom, fixed = TRUE, useBytes = TRUE)))
  }

  # Missing dt falls back cleanly under "auto" and errors under "elapsed"
  no_dt <- fit
  no_dt$scenario$dt <- NULL
  tf_nodt <- tempfile(fileext = ".pdf")
  on.exit(unlink(tf_nodt), add = TRUE)
  grDevices::pdf(tf_nodt, compress = FALSE, useKerning = FALSE)
  plot(no_dt, xaxs = "i")
  usr_nodt <- graphics::par("usr")[1:2]
  grDevices::dev.off()
  expect_equal(usr_nodt, c(0, 12))
  expect_error(plot(no_dt, time_axis = "elapsed"), "dt")
})
