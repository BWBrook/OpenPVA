# Rscript --vanilla scripts/benchmark_kinship_mating.R (installed OpenPVA)
# Times kinship-aware mating with 200 eligible females and 200 eligible males
# after ten discrete generations of random mating, under the dense store and
# under ancestor tracing, and checks that both stores choose the same mates.
library(OpenPVA)

everyone <- function(pop, state, context, params) rep(TRUE, length(pop$id))
generation <- pva_process(
  "generation", function(state, context, params) {
    pop <- state$population
    dams <- which(pop$sex == "F")
    sires <- which(pop$sex == "M")
    n <- length(pop$id)
    state <- add_individuals(
      state, rep(c("F", "M"), n / 2L), 0L, mate_id = NA_integer_,
      mother_id = pop$id[dams[sample.int(length(dams), n, replace = TRUE)]],
      father_id = pop$id[sires[sample.int(length(sires), n, replace = TRUE)]]
    )
    pva_result(state, pva_events("birth", n))
  }, creates = c("age", "sex", "mate_id")
)
replace_adults <- removal_process(select = function(pop, state, context, params) pop$age > 0L)
life <- list(generation, replace_adults, age_process())

build <- function(limit, generations = 10L) {
  set.seed(20261127L)
  state <- pva_state(pva_population(rep(c("F", "M"), 200L), 1L, mate_id = NA_integer_),
                     pedigree = TRUE, max_dense_kinship = limit)
  for (step in seq_len(generations)) {
    state <- execute_processes(state, life, time = step - 1L, validation = "fast")$state
  }
  state
}

pairing <- pairing_process(everyone, priority = "kinship")
polygyny <- mate_min_kinship(everyone, ties = "id")
cat(R.version.string, "| OpenPVA", as.character(packageVersion("OpenPVA")), "\n")
results <- list()
for (store in c("dense", "traced")) {
  state <- build(if (store == "dense") 2000L else 1L)
  stopifnot(is.matrix(state$kinship) == (store == "dense"), length(state$population$id) == 400L)
  seconds <- function(expr) system.time(expr)[["elapsed"]]
  for (priority in c("kinship", "mean_kinship")) {
    full <- pairing_process(everyone, priority = priority)
    limited <- pairing_process(everyone, capacity = 150, priority = priority, max_kinship = 0.02)
    t_pair <- seconds(paired <- execute_processes(state, list(full), validation = "fast"))
    t_limited <- seconds(capped <- execute_processes(state, list(limited), validation = "fast"))
    mates <- paired$state$population$mate_id
    capped <- capped$state$population$mate_id
    results[[store]][[priority]] <- list(pairs = mates, capped = capped)
    cat(sprintf(paste0("%-6s | %-12s | 200 x 200 %.3f s (%d pairs) | ",
                       "capacity 150, max_kinship 0.02: %.3f s (%d pairs)\n"),
                store, priority, t_pair, sum(!is.na(mates)) / 2L,
                t_limited, sum(!is.na(capped)) / 2L))
  }
  t_mate <- seconds(sires <- polygyny(state$population, state, NULL, NULL))
  t_mean <- seconds(mk <- mean_kinship(state))
  results[[store]]$sires <- sires
  results[[store]]$mk <- mk
  cat(sprintf("%-6s | mate_min_kinship %.3f s | mean_kinship %.3f s | mean kinship %.5f\n",
              store, t_mate, t_mean, mean(mk)))
}
stopifnot(
  identical(results$dense$kinship, results$traced$kinship),
  identical(results$dense$mean_kinship, results$traced$mean_kinship),
  identical(results$dense$sires, results$traced$sires),
  max(abs(results$dense$mk - results$traced$mk)) < 1e-13
)
cat("Dense and traced stores chose identical mates.\n")

# Traced queries beyond the benchmark size: 1,000 females by 1,000 males.
large <- local({
  set.seed(20261127L)
  state <- pva_state(pva_population(rep(c("F", "M"), 1000L), 1L, mate_id = NA_integer_),
                     pedigree = TRUE, max_dense_kinship = 1L)
  for (step in 1:6) {
    state <- execute_processes(state, life, time = step - 1L, validation = "fast")$state
  }
  state
})
stopifnot(!is.matrix(large$kinship), length(large$population$id) == 2000L)
t_mate <- system.time(polygyny(large$population, large, NULL, NULL))[["elapsed"]]
t_pair <- system.time(execute_processes(large, list(pairing), validation = "fast"))[["elapsed"]]
cat(sprintf("traced | 1000 x 1000 after 6 generations: mate_min_kinship %.3f s | exact pairing %.3f s\n",
            t_mate, t_pair))

# The solver alone on dense random scores, with and without constraints.
set.seed(1L)
score <- matrix(as.numeric(sample.int(2^20, 200L * 200L, replace = TRUE)), 200L)
t_free <- system.time(free <- OpenPVA:::.min_kinship_pairs(score, 200))[["elapsed"]]
blocked <- score
blocked[score > 2^18] <- Inf
t_blocked <- system.time(some <- OpenPVA:::.min_kinship_pairs(blocked, 150))[["elapsed"]]
cat(sprintf("solver 200 x 200: unconstrained %.3f s (%d pairs); 75%% inadmissible, capacity 150: %.3f s (%d pairs)\n",
            t_free, nrow(free), t_blocked, nrow(some)))
