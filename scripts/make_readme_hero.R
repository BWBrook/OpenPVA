# Generate the reproducible README hero figure from real OpenPVA output.
# Run from the repository root with OpenPVA installed:
#   Rscript --vanilla scripts/make_readme_hero.R

suppressPackageStartupMessages(library(OpenPVA))

build_island_scenario <- function(name, strategy = c("status_quo", "adaptive_release", "annual_release")) {
  strategy <- match.arg(strategy)

  init_fun <- function() {
    pva_state(
      pva_population(
        sex = rep(c("F", "M"), each = 18L),
        age = rep(c(1L, 2L, 3L, 4L, 5L, 6L), times = 6L)
      ),
      pedigree = TRUE,
      n_loci = 12L
    )
  }

  env_proc <- environment_process(
    list(env = env_ar1(sd = 0.42, phi = 0.45))
  )

  catastrophe <- catastrophe_process(
    probability = 0.06,
    mortality = 0.28,
    name = "cyclone"
  )

  surv_proc <- survival_process(
    probability = function(pop, state, context, params) {
      if (!length(pop$id)) return(numeric(0))
      base <- ifelse(pop$age == 0L, 0.56, 0.84)
      dens <- ceiling_density_multiplier(length(pop$id), capacity = 95)
      inb <- inbreeding_multiplier(pop$pedigree_F, lethal_equivalents = 3.14)
      shift_logit(base, state$globals$env) * dens * inb
    },
    requires = c("population.age", "population.pedigree_F", "globals.env")
  )

  breed_proc <- reproduction_process(
    breeding_probability = function(pop, state, context, params) {
      as.numeric(pop$age >= 2L) * 0.78
    },
    litter_size = litter_poisson(1.15),
    offspring_sex = offspring_sex_bernoulli(0.5),
    mate = mate_min_kinship(
      eligible = function(pop, state, context, params) pop$age >= 2L,
      max_kinship = 0.25
    ),
    requires = "population.age"
  )

  survey <- survey_process(
    detection = 0.70,
    when = seq.int(0L, 39L, by = 2L),
    field = "obs"
  )

  release_fields <- function(n, state, context, params) {
    list(sex = rep(c("F", "M"), length.out = n), age = rep(2L, n))
  }

  mgmt <- switch(
    strategy,
    status_quo = list(),
    adaptive_release = list(
      survey,
      introduction_process(
        count = survey_quota(
          rule = function(obs, state, context, params) {
            if (obs$count < 26L) 6L else 0L
          },
          field = "obs",
          on_skip = 0L
        ),
        fields = release_fields,
        name = "adaptive_release"
      )
    ),
    annual_release = list(
      introduction_process(
        count = function(state, context, params) if (context$time < 15L) 4L else 0L,
        fields = release_fields,
        name = "annual_release"
      )
    )
  )

  scenario_spec(
    name = name,
    n_runs = 300L,
    n_steps = 40L,
    init_fun = init_fun,
    processes = c(
      list(env_proc, catastrophe, surv_proc, age_process(), breed_proc),
      mgmt,
      list(census_process())
    ),
    initial_census = census_process(),
    seed = 202603L
  )
}

threshold <- 15
col_sq <- "#B84A39"
col_ar <- "#1B6B78"
col_an <- "#C88A2B"

# Run one paired ensemble on a single worker so we retain the exact replicate
# objects used to compute Panel C and plot identical data across Panels A–C.
stored_runs <- new.env(parent = emptyenv())
ens <- run_pva_ensemble(
  design = data.frame(
    strategy = c("status_quo", "adaptive_release", "annual_release"),
    label = c("Status quo", "Survey-triggered", "Fixed 15-yr release"),
    stringsAsFactors = FALSE
  ),
  build = function(row) build_island_scenario(row$label, row$strategy),
  n_runs = 300L,
  summarise = function(run, row) {
    stored_runs[[row$strategy]] <- run
    summarise_pva(run, threshold = threshold)
  },
  seed = 202603L,
  workers = 1L
)
run_sq <- stored_runs[["status_quo"]]
run_ar <- stored_runs[["adaptive_release"]]

dir.create("man/figures", recursive = TRUE, showWarnings = FALSE)
out_file <- file.path("man", "figures", "readme-hero.png")

grDevices::png(out_file, width = 1800, height = 560, res = 180, bg = "white")
op <- graphics::par(
  mfrow = c(1L, 3L),
  mar = c(4.3, 4.4, 3.0, 1.2),
  mgp = c(2.5, 0.7, 0),
  las = 1,
  bty = "l",
  cex.main = 1.04,
  cex.lab = 0.96,
  cex.axis = 0.88,
  family = "sans"
)
on.exit({
  graphics::par(op)
  grDevices::dev.off()
}, add = TRUE)

# Panel A: Abundance trajectories (50% & 90% envelopes + medians)
plot(
  run_sq,
  type = "trajectory",
  threshold = threshold,
  runs = 0L,
  col = col_sq,
  ylim = c(0, 118),
  xlab = "Year",
  ylab = "Living individuals (N)",
  main = "A. Stochastic trajectories (50% & 90%)"
)
graphics::grid(col = "grey92", lty = 1)
plot(
  run_ar,
  type = "trajectory",
  threshold = threshold,
  runs = 0L,
  col = col_ar,
  add = TRUE
)
graphics::abline(h = threshold, lty = 2, col = "grey30", lwd = 1.2)
graphics::text(0.5, threshold - 3.2, sprintf("Threshold (N = %d)", threshold),
               adj = c(0, 1), cex = 0.78, col = "grey30")
graphics::legend(
  "topleft",
  legend = c("Survey-triggered release", "Status quo"),
  col = c(col_ar, col_sq),
  lwd = 2.6,
  bty = "n",
  cex = 0.84
)

# Panel B: Cumulative quasi-extinction risk with Wilson 95% intervals
plot(
  run_sq,
  type = "risk",
  threshold = threshold,
  col = col_sq,
  ylim = c(0, 0.92),
  xlab = "Year",
  ylab = sprintf("P(N < %d by year t)", threshold),
  main = "B. Cumulative risk (95% Wilson CI)"
)
graphics::grid(col = "grey92", lty = 1)
plot(
  run_ar,
  type = "risk",
  threshold = threshold,
  col = col_ar,
  add = TRUE
)
graphics::legend(
  "topleft",
  legend = c("Status quo", "Survey-triggered release"),
  col = c(col_sq, col_ar),
  lwd = 2.6,
  bty = "n",
  cex = 0.84
)

# Panel C: Management ensemble contrast
plot(
  ens,
  y = "p_ever_below",
  by = "label",
  ylim = c(0, 0.92),
  xlab = "",
  ylab = sprintf("40-yr quasi-extinction risk (N < %d)", threshold),
  main = "C. Ensemble management comparison",
  xaxt = "n"
)
graphics::grid(nx = NA, ny = NULL, col = "grey92", lty = 1)
cols <- c(col_sq, col_ar, col_an)
pos <- seq_len(nrow(ens))
graphics::segments(pos, ens$p_ever_below_lower, pos, ens$p_ever_below_upper, col = cols, lwd = 2.8)
graphics::points(pos, ens$p_ever_below, pch = 21, bg = "white", col = cols, lwd = 2.4, cex = 1.55)
graphics::axis(1L, at = pos, labels = c("Status\nquo", "Survey-\ntriggered", "Fixed 15-yr\nrelease"),
               tick = FALSE, line = 0.4, cex.axis = 0.86)
graphics::text(
  pos,
  ens$p_ever_below_upper + 0.04,
  sprintf("%.0f%%\n(EMA %.0f)", 100 * ens$p_ever_below, ens$ema),
  adj = c(0.5, 0),
  cex = 0.78,
  col = "grey25"
)

cat("Wrote", out_file, "\n")
print(as.data.frame(ens[, c("label", "p_ever_below", "p_ever_below_lower", "p_ever_below_upper", "ema", "final_mean")]))
