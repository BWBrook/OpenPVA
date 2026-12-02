# Run against either installed package. Pass "oracle" for the independent
# cohort-tabular check; omit it for the timed process-tree measurement.
library(OpenPVA)
oracle <- "oracle" %in% commandArgs(trailingOnly = TRUE)
n <- 2000L
generations <- 12L
pairs <- n %/% 2L
dam <- seq.int(1L, n, by = 2L)
set.seed(20261130L)
sires <- replicate(generations, 2L * sample.int(pairs))
birth <- pva_process("birth", function(state, context, params) {
  ids <- state$population$id
  fathers <- params$sires[, context$time + 1L]
  state <- add_individuals(state, rep(c("F", "M"), length(fathers)), 0L,
                           mother_id = rep(ids[params$dam], each = 2L),
                           father_id = rep(ids[fathers], each = 2L))
  pva_result(state, pva_events("birth", length(ids)))
}, params = list(dam = dam, sires = sires), creates = c("age", "sex"))
life <- list(birth, removal_process(select = function(pop, state, context, params) pop$age > 0L),
             age_process())
state <- pva_state(pva_population(rep(c("F", "M"), pairs), 1L), pedigree = TRUE)
stopifnot(is.matrix(state$kinship), state$max_dense_kinship == n)
F_by_generation <- matrix(0, n, generations)
elapsed <- system.time({
  for (g in seq_len(generations)) {
    state <- execute_processes(state, life, time = g - 1L)$state
    stopifnot(length(state$population$id) == n, is.null(state$kinship$values))
    F_by_generation[, g] <- state$population$pedigree_F
  }
})[["elapsed"]]
ids <- state$population$id
probe <- unique(round(seq(1, n, length.out = 24L)))
K_probe <- kinship_matrix(state, ids[probe])
F_error <- K_error <- NA_real_
if (oracle) {
  # Separate generations allow the exact tabular recursion to discard adults.
  K <- diag(0.5, n)
  family <- rep(seq_len(pairs), each = 2L)
  F_error <- 0
  for (g in seq_len(generations)) {
    sire <- sires[, g]
    F <- K[cbind(dam, sire)][family]
    F_error <- max(F_error, abs(F - F_by_generation[, g]))
    sib <- 0.25 * (K[dam, dam] + K[dam, sire] + K[sire, dam] + K[sire, sire])
    K <- sib[family, family]
    diag(K) <- 0.5 * (1 + F)
  }
  K_error <- max(abs(K_probe - K[probe, probe]))
  stopifnot(F_error <= 1e-13, K_error <= 1e-13)
}
write.table(data.frame(version = as.character(packageVersion("OpenPVA")), n = n,
                       peak_living = 2L*n, generations = generations,
                       engine_s = elapsed, max_F = max(F_by_generation),
                       F_error = F_error, kinship_error = K_error),
            file = "", sep = ",", quote = FALSE, row.names = FALSE)
