marker_census <- function(state) OpenPVA:::.marker_summary(
  OpenPVA:::.marker_living(state), state$markers$n_loci, state$markers$n_native
)

# Expected heterozygosity of each locus, computed independently of the package.
locus_heterozygosity <- function(alleles, n_loci) {
  vapply(seq_len(n_loci), function(locus) {
    copies <- c(alleles[, locus], alleles[, n_loci + locus])
    1 - sum((table(copies) / length(copies))^2)
  }, numeric(1))
}

test_that("N unrelated founders carry 2N alleles with He = 1 - 1/(2N)", {
  for (n in c(2L, 5L, 12L, 49L)) {
    state <- pva_state(pva_population(rep(c("F", "M"), length.out = n), 1L),
                       pedigree = TRUE, n_loci = 3L)
    summary <- summarise_markers(state)
    expect_identical(summary$n_native_alleles, 2L * n)
    expect_identical(summary$allelic_richness, 2 * n)
    expect_identical(summary$expected_heterozygosity, 1 - 1 / (2 * n))
    expect_identical(summary$observed_heterozygosity, 1)
    expect_identical(summary$allelic_retention, 1)
    expect_identical(summary$native_share, 1)
    expect_identical(summarise_pedigree(state)$founder_genome_equivalents, as.numeric(n))
    metrics <- genetic_metrics()(state$population, state, NULL, NULL)
    expect_identical(metrics[["founder_genome_equivalents"]], as.numeric(n))
    shares <- marker_founder_shares(state)
    expect_identical(shares$id, seq_len(n))
    expect_true(all(shares$native))
    expect_identical(shares$share, rep(1 / n, n))
  }
  plain <- pva_state(adult_population())
  expect_null(plain$markers)
  expect_error(summarise_markers(plain), "not enabled")
  expect_error(pva_state(adult_population(), n_loci = -1), "n_loci")
})

test_that("two full siblings from AB x CD match all sixteen segregation outcomes", {
  # Alleles 1, 3 (dam) and 2, 4 (sire) are the four native alleles; the living
  # population is the two offspring.
  outcomes <- expand.grid(m1 = c(1L, 3L), p1 = c(2L, 4L), m2 = c(1L, 3L), p2 = c(2L, 4L))
  expect_identical(nrow(outcomes), 16L)
  metrics <- vapply(seq_len(16L), function(i) {
    alleles <- matrix(as.integer(c(outcomes$m1[i], outcomes$m2[i],
                                   outcomes$p1[i], outcomes$p2[i])), 2L, 2L)
    OpenPVA:::.marker_summary(alleles, 1L, 4L)
  }, numeric(5))
  expect_identical(mean(metrics["expected_heterozygosity", ]), 5 / 8)
  expect_identical(mean(metrics["allelic_retention", ]), 3 / 4)
  expect_identical(mean(metrics["observed_heterozygosity", ]), 1)

  # The engine reproduces that distribution locus by locus. The marker stream
  # derives from the generator's state, so fix it for a deterministic test.
  set.seed(16L)
  n_loci <- 4000L
  litter <- pva_process("litter", function(state, context, params) {
    state <- add_individuals(state, c("F", "M"), 0L, mother_id = 1L, father_id = 2L)
    pva_result(state, pva_events("birth", 2L))
  }, creates = c("sex", "age"))
  retire <- removal_process(select = function(pop, state, context, params) pop$age > 0L)
  state <- pva_state(pva_population(c("F", "M"), 3L), pedigree = TRUE, n_loci = n_loci)
  expect_identical(unname(OpenPVA:::.marker_living(state)[, c(1L, n_loci + 1L)]),
                   matrix(1:4, 2L, 2L))
  siblings <- execute_processes(state, list(litter, retire))$state
  expect_identical(siblings$population$id, 3:4)
  pedigree <- summarise_pedigree(siblings)
  expect_identical(pedigree$founder_genome_equivalents, 4 / 3)
  expect_identical(pedigree$mean_kinship, 3 / 8)
  alleles <- OpenPVA:::.marker_living(siblings)
  maternal <- alleles[, seq_len(n_loci)]
  paternal <- alleles[, n_loci + seq_len(n_loci)]
  expect_true(all(maternal %in% c(1L, 3L)) && all(paternal %in% c(2L, 4L)))
  outcome <- table(factor(paste(maternal[1L, ], paternal[1L, ], maternal[2L, ], paternal[2L, ]),
                          levels = do.call(paste, outcomes)))
  # Sixteen equally likely outcomes: chi-square with 15 df, 99.9 percent point.
  expect_lt(sum((outcome - n_loci / 16)^2 / (n_loci / 16)), stats::qchisq(0.999, 15L))
  by_locus <- locus_heterozygosity(alleles, n_loci)
  expect_lt(abs(mean(by_locus) - 5 / 8), 4 * stats::sd(by_locus) / sqrt(n_loci))
  summary <- summarise_markers(siblings)
  expect_equal(summary$expected_heterozygosity, mean(by_locus), tolerance = 1e-12)
  retained <- (colSums(maternal == 1L) > 0) + (colSums(maternal == 3L) > 0) +
    (colSums(paternal == 2L) > 0) + (colSums(paternal == 4L) > 0)
  expect_equal(summary$allelic_retention, mean(retained) / 4, tolerance = 1e-12)
  expect_lt(abs(mean(retained) / 4 - 3 / 4), 4 * stats::sd(retained / 4) / sqrt(n_loci))
  expect_identical(summary$n_native_alleles, 4L)
  expect_identical(marker_founder_shares(siblings)$share, c(0.5, 0.5))
})

test_that("expected and observed heterozygosity match 1 - mean K and 1 - mean F on a fixed pedigree", {
  n_loci <- 3000L
  for (seed in c(41L, 42L)) {
    pedigree <- random_pedigree(seed, n = 24L)
    state <- pedigree_state(pedigree, n_loci = n_loci)
    # Keep the last twelve: a related, inbred sample of the pedigree.
    cull <- removal_process(select = function(pop, state, context, params) pop$id <= 12L)
    state <- execute_processes(state, list(cull))$state
    kinship <- tabular_kinship(pedigree)[13:24, 13:24]
    alleles <- OpenPVA:::.marker_living(state)
    by_locus <- locus_heterozygosity(alleles, n_loci)
    expect_lt(abs(mean(by_locus) - (1 - mean(kinship))), 4 * stats::sd(by_locus) / sqrt(n_loci))
    observed <- colMeans(alleles[, seq_len(n_loci)] != alleles[, n_loci + seq_len(n_loci)])
    expect_lt(abs(mean(observed) - (1 - mean(2 * diag(kinship) - 1))),
              4 * stats::sd(observed) / sqrt(n_loci))
    summary <- summarise_markers(state)
    expect_equal(summary$expected_heterozygosity, mean(by_locus), tolerance = 1e-12)
    expect_equal(summary$observed_heterozygosity, mean(observed), tolerance = 1e-12)
    expect_equal(sum(marker_founder_shares(state)$share), 1, tolerance = 1e-12)
    # The comparison has power: the sample is well short of panmixia.
    expect_gt(mean(kinship), 0.15)
    expect_gt(mean(2 * diag(kinship) - 1), 0.05)
  }
})

test_that("a sire lost before birth, unknown parents and introductions segregate correctly", {
  n_loci <- 40L
  loci <- seq_len(n_loci)
  state <- pva_state(pva_population(c("F", "M", "M"), 4L, mate_id = c(2L, 1L, NA)),
                     pedigree = TRUE, n_loci = n_loci)
  start <- OpenPVA:::.marker_living(state)
  harvest <- removal_process(select = function(pop, state, context, params) pop$id == 2L,
                             cause = "autumn_harvest")
  winter_birth <- reproduction_process(
    1, litter_categorical(3L, 1), offspring_sex_bernoulli(0.5), mate = mate_from_field(),
    newborn_fields = function(...) list(mate_id = NA_integer_), newborn_field_names = "mate_id"
  )
  out <- execute_processes(state, list(harvest, winter_birth))$state
  expect_identical(out$population$father_id[3:5], rep(2L, 3L))
  expect_identical(out$markers$id, out$population$id)
  cubs <- OpenPVA:::.marker_living(out)[3:5, ]
  for (cub in 1:3) {
    expect_true(all(cubs[cub, loci] == start[1L, loci] | cubs[cub, loci] == start[1L, n_loci + loci]))
    # The departed sire's two alleles, and nobody else's.
    expect_true(all(cubs[cub, n_loci + loci] == start[2L, loci] |
                      cubs[cub, n_loci + loci] == start[2L, n_loci + loci]))
  }
  expect_gt(length(unique(cubs[1L, n_loci + loci])), 1L)

  # An unrecorded sire contributes one new allele per newborn, at every locus.
  fatherless <- reproduction_process(
    function(pop, state, context, params) as.numeric(pop$id == 1L),
    litter_categorical(2L, 1), offspring_sex_bernoulli(0.5),
    newborn_fields = function(...) list(mate_id = NA_integer_), newborn_field_names = "mate_id"
  )
  out <- execute_processes(state, list(fatherless))$state
  young <- OpenPVA:::.marker_living(out)[4:5, n_loci + loci]
  expect_identical(unname(young), matrix(rep(7:8, n_loci), 2L))
  expect_identical(out$markers$source, c(1:3, 1:3, 4:5))
  expect_identical(out$markers$n_native, 6L)
  shares <- marker_founder_shares(out)
  expect_identical(shares$native, c(TRUE, TRUE, TRUE, FALSE, FALSE))
  expect_identical(summarise_markers(out)$allelic_retention, 1)

  # A release adds alleles and gene copies but cannot restore a lost native one.
  thin <- removal_process(select = function(pop, state, context, params) pop$id == 3L)
  release <- introduction_process(
    count = 2L, creates = c("sex", "age", "mate_id"),
    fields = function(n, state, context, params) {
      list(sex = c("F", "M"), age = 1L, mate_id = NA_integer_)
    }
  )
  thinned <- execute_processes(state, list(thin))$state
  released <- execute_processes(thinned, list(release))$state
  before <- summarise_markers(thinned)
  after <- summarise_markers(released)
  expect_identical(before$allelic_retention, 4 / 6)
  expect_identical(after$allelic_retention, before$allelic_retention)
  expect_identical(after$allelic_richness, before$allelic_richness + 4)
  expect_identical(after$native_share, 0.5)
  expect_identical(after$n_native_alleles, 6L)
  expect_identical(marker_founder_shares(released)$share, c(0.25, 0.25, 0, 0.25, 0.25))
  expect_identical(marker_founder_shares(released)$native, rep(c(TRUE, FALSE), c(3L, 2L)))
})

test_that("recorded initial parentage segregates and unexplained founder kinship is refused", {
  pedigree <- random_pedigree(7L, n = 10L)
  state <- pedigree_state(pedigree, n_loci = 25L)
  alleles <- OpenPVA:::.marker_living(state)
  loci <- seq_len(25L)
  for (child in 5:10) {
    dam <- alleles[pedigree$mother_id[child], ]
    sire <- alleles[pedigree$father_id[child], ]
    expect_true(all(alleles[child, loci] == dam[loci] | alleles[child, loci] == dam[25L + loci]))
    expect_true(all(alleles[child, 25L + loci] == sire[loci] |
                      alleles[child, 25L + loci] == sire[25L + loci]))
  }
  expect_identical(state$markers$n_native, 8L)

  population <- pva_population(pedigree$sex, 2L, mother_id = pedigree$mother_id,
                               father_id = pedigree$father_id)
  implied <- tabular_kinship(pedigree)
  explained <- pva_state(population, pedigree = TRUE, kinship = implied, n_loci = 5L)
  expect_identical(explained$markers$n_native, 8L)
  related <- implied
  related[1L, 2L] <- related[2L, 1L] <- 0.125
  expect_error(pva_state(population, pedigree = TRUE, kinship = related, n_loci = 5L),
               "explained by recorded parentage")
  expect_s3_class(pva_state(population, pedigree = TRUE, kinship = related), "pva_state")
  outside <- pva_population(c("F", "M"), 1L, mother_id = c(NA, 9L))
  expect_error(pva_state(outside, n_loci = 2L), "initial parent ID")
})

test_that("neutral loci never perturb demography, and their stream is private", {
  keep <- c("census", "events", "accounting", "ledger")
  off <- run_scenario(managed_scenario(n_loci = 0L, n_runs = 6L), keep = keep)
  on <- run_scenario(managed_scenario(n_loci = 12L, n_runs = 6L), keep = c(keep, "state"))
  expect_identical(on[keep], off[keep])
  expect_identical(on$provenance$streams, off$provenance$streams)
  expect_gt(sum(off$census$n_alive), 500)
  expect_gt(sum(off$events$value[off$events$event_type == "removal"]), 5)
  traced <- run_scenario(managed_scenario(limit = 1L, n_loci = 12L, n_runs = 6L), keep = "state")
  expect_identical(lapply(traced$states, `[[`, "markers"), lapply(on$states, `[[`, "markers"))

  # Each replicate has a fourth substream for segregation after initialization.
  ahead <- function(seed, n) {
    for (step in seq_len(n)) seed <- parallel::nextRNGSubStream(seed)
    seed
  }
  probe <- scenario_spec("probe", 3L, 1L, seed = 5L, init_fun = function() {
    pva_state(pva_population(c("F", "M"), 1L), n_loci = 1L)
  }, processes = list(census_process()))
  result <- run_scenario(probe, keep = "state")
  for (run in 1:3) {
    stream <- result$provenance$streams[[run]]
    seed <- result$states[[run]]$markers$seed
    expect_identical(seed, ahead(stream, 4L))
    expect_false(any(vapply(result$provenance$streams, identical, NA, seed)))
  }
  set.seed(21L, kind = "L'Ecuyer-CMRG")
  built <- pva_state(pva_population(c("F", "M"), 1L), n_loci = 1L)
  expect_identical(built$markers$seed, ahead(.Random.seed, 2L))

  # One state built beforehand and returned by init_fun still segregates
  # independently in every replicate, serially and on workers.
  prebuilt <- pva_state(pva_population(c("F", "M"), 3L), pedigree = TRUE, n_loci = 40L)
  shared <- scenario_spec(
    "prebuilt", 4L, 1L, seed = 8L, init_fun = function() prebuilt,
    processes = list(reproduction_process(1, litter_categorical(2L, 1),
                                          offspring_sex_bernoulli(0.5), mate = mate_random(always)))
  )
  litters <- lapply(run_scenario(shared, keep = "state")$states, function(state) {
    state$markers$alleles[3:4, ]
  })
  expect_identical(anyDuplicated(litters), 0L)
  parallel_litters <- lapply(
    run_scenario(shared, parallel = TRUE, workers = 2L, keep = "state")$states,
    function(state) state$markers$alleles[3:4, ]
  )
  expect_identical(parallel_litters, litters)

  # Building or advancing a marker state leaves the caller's generator alone.
  for (kind in c("Mersenne-Twister", "L'Ecuyer-CMRG")) {
    set.seed(11L, kind = kind)
    before <- .Random.seed
    state <- pva_state(pva_population(c("F", "M"), 3L), n_loci = 6L)
    expect_identical(.Random.seed, before)
    birth <- reproduction_process(1, litter_categorical(2L, 1), offspring_sex_bernoulli(0.5),
                                  mate = mate_random(always))
    with_loci <- execute_processes(state, list(birth))
    after <- .Random.seed
    set.seed(11L, kind = kind)
    without <- execute_processes(pva_state(pva_population(c("F", "M"), 3L)), list(birth))
    expect_identical(.Random.seed, after)
    expect_identical(with_loci$ledger, without$ledger)
    expect_identical(RNGkind()[[1L]], kind)
  }
  set.seed(1L, kind = "Mersenne-Twister")
})

test_that("related ensemble initial states and newborns use distinct marker substreams", {
  build <- function(row) {
    family <- function() pva_state(
      pva_population(c("F", "M", "F"), 2L, mother_id = c(NA, NA, 1L),
                     father_id = c(NA, NA, 2L)), n_loci = 32L
    )
    if (row$prebuilt) {
      initial <- family()
      init <- function() initial
    } else init <- family
    birth <- pva_process("birth", function(state, context, params) {
      pva_result(add_individuals(state, "F", 0L, mother_id = 1L, father_id = 2L),
                 pva_events("birth", 1L))
    }, creates = c("sex", "age"))
    list(init_fun = init, processes = list(birth), n_steps = 1L, keep = "state")
  }
  genotypes <- function(result, row) {
    code <- function(i) vapply(result$states, function(s) {
      paste(s$markers$alleles[i, ], collapse = ",")
    }, character(1))
    data.frame(daughter = code(3L), newborn = code(4L))
  }
  design <- data.frame(prebuilt = c(TRUE, FALSE))
  serial <- run_pva_ensemble(design, build, 3L, genotypes, seed = 21L)
  socket <- run_pva_ensemble(design, build, 3L, genotypes, seed = 21L,
                             workers = 2L, backend = "psock")
  expect_identical(socket, serial)
  for (group in split(serial, serial$prebuilt)) {
    sisters <- unique(group$daughter)
    expect_length(sisters, if (group$prebuilt[1L]) 1L else 3L)
    expect_identical(anyDuplicated(c(sisters, group$newborn)), 0L)
  }
})

test_that("marker uniforms preserve the cached Box-Muller normal and an absent seed", {
  old <- .GlobalEnv$.Random.seed
  kind <- RNGkind()
  on.exit({
    suppressWarnings(do.call(RNGkind, as.list(kind)))
    if (is.null(old)) rm(".Random.seed", envir = .GlobalEnv) else
      assign(".Random.seed", old, envir = .GlobalEnv)
  })
  family <- pva_population(c("F", "M", "F"), 1L, mother_id = c(NA, NA, 1L),
                           father_id = c(NA, NA, 2L))
  probe <- function(n_loci, uniform) {
    set.seed(432L, uniform, "Box-Muller")
    stats::rnorm(1L)
    pva_state(family, n_loci = n_loci)
    list(seed = .GlobalEnv$.Random.seed, normals = stats::rnorm(3L))
  }
  for (uniform in c("Mersenne-Twister", "L'Ecuyer-CMRG")) {
    expect_identical(probe(4L, uniform), probe(0L, uniform))
  }
  set.seed(1L, "Mersenne-Twister", "Inversion")
  borrowed <- pva_state(family, n_loci = 4L)$markers$seed
  set.seed(432L, "Mersenne-Twister", "Box-Muller")
  normals <- stats::rnorm(2L)
  set.seed(432L, "Mersenne-Twister", "Box-Muller")
  expect_identical(stats::rnorm(1L), normals[1L])
  OpenPVA:::.marker_uniform(borrowed, 8L)
  expect_identical(stats::rnorm(1L), normals[2L])
  rm(".Random.seed", envir = .GlobalEnv)
  pva_state(family, n_loci = 4L)
  expect_false(exists(".Random.seed", envir = .GlobalEnv, inherits = FALSE))
})

test_that("markers require sex-consistent parents and parentless introductions", {
  for (pedigree in c(TRUE, FALSE)) {
    for (sex in c("F", "M")) {
      invalid <- pva_population(c(sex, "F"), 1L, mother_id = c(NA, 1L), father_id = c(NA, 1L))
      expect_error(pva_state(invalid, pedigree = pedigree, n_loci = 1L), "non-female mother")
      if (pedigree) expect_error(pva_state(invalid, pedigree = TRUE, kinship = diag(0.5, 2L)),
                                 "non-female mother")
    }
    state <- pva_state(pva_population(c("F", "M"), 1L), pedigree = pedigree, n_loci = 4L)
    release <- pva_process("release", function(state, context, params) {
      pva_result(add_individuals(state, "M", 0L, mother_id = 1L, father_id = 2L),
                 pva_events("introduction", 1L))
    }, creates = c("sex", "age"))
    expect_error(execute_processes(state, list(release)), "introductions must have NA")
  }
})

test_that("genotypes are engine-owned and genetic censuses survive extinction", {
  state <- pva_state(pva_population(c("F", "M"), 3L), pedigree = TRUE, n_loci = 2L)
  tamper <- custom_process(function(state, context, params) {
    state$markers$alleles[1L, 1L] <- 99L
    pva_result(state)
  })
  expect_error(execute_processes(state, list(tamper)), "neutral-locus store")
  broken <- state
  broken$markers$alleles <- broken$markers$alleles[, 1:2]
  expect_error(execute_processes(broken, list(census_process())), "neutral-locus store")
  broken <- state
  broken$markers$alleles[1L, 1L] <- 99L
  expect_error(execute_processes(broken, list(census_process())), "neutral-locus store")
  expect_error(marker_founder_shares(broken), "neutral-locus store")
  invalid <- list(source = rev(state$markers$source), id = c(1L, 1L),
                  n_native = 5L, seed = 1:7,
                  seed = c(NA_integer_, 1L, 2L, 3L, 4L, 5L, 6L),
                  seed = c(-93L, 1L, 2L, 3L, 4L, 5L, 6L),
                  seed = c(10407L, 0L, 0L, 0L, 1L, 2L, 3L))
  for (i in seq_along(invalid)) {
    broken <- state
    broken$markers[[names(invalid)[i]]] <- invalid[[i]]
    expect_error(execute_processes(broken, list(census_process())), "neutral-locus store")
  }
  r_devel_header <- state
  r_devel_header$markers$seed[1L] <- 1010407L
  expect_identical(
    summarise_markers(execute_processes(r_devel_header, list(census_process()))$state),
    summarise_markers(state)
  )
  expect_output(print(state), "neutral loci: 2")
  expect_error(
    execute_processes(pva_state(adult_population()), list(census_process(genetic_metrics()))),
    "pedigree = TRUE"
  )

  doomed <- scenario_spec(
    "doomed", n_runs = 30L, n_steps = 6L, seed = 3L,
    init_fun = function() pva_state(pva_population(c("F", "M", "F"), 1L),
                                    pedigree = TRUE, n_loci = 4L),
    processes = list(survival_process(0.5), census_process(genetic_metrics())),
    initial_census = census_process(genetic_metrics())
  )
  run <- run_scenario(doomed)
  extinct <- run$census$n_alive == 0
  expect_gt(sum(extinct), 20)
  expect_gt(sum(!extinct & run$census$phase == "interval"), 20)
  genetic <- c("mean_inbreeding", "mean_kinship", "gene_diversity", "founder_genome_equivalents",
               "observed_heterozygosity", "expected_heterozygosity", "allelic_richness",
               "allelic_retention", "native_share")
  expect_identical(names(run$census)[-(1:6)], genetic)
  counts <- c("allelic_richness", "allelic_retention")
  expect_true(all(run$census[extinct, counts] == 0))
  expect_true(all(is.na(run$census[extinct, setdiff(genetic, counts)])))
  expect_false(anyNA(run$census[!extinct, genetic]))
  # Year zero is observed through the initial census.
  initial <- run$census[run$census$phase == "initial", ]
  expect_identical(initial$expected_heterozygosity, rep(1 - 1 / 6, 30L))
  expect_identical(initial$founder_genome_equivalents, rep(3, 30L))

  trajectory <- summarise_trajectory(run, metric = "expected_heterozygosity")
  living <- summarise_trajectory(run)
  alive <- tapply(!extinct, run$census$time + (run$census$phase == "interval"), sum)
  expect_identical(trajectory$n_observed, as.integer(alive))
  expect_identical(trajectory$n_runs, rep(30L, 7L))
  expect_identical(living$n_observed, rep(30L, 7L))
  final <- run$census[run$census$time == 5L & run$census$phase == "interval" & !extinct, ]
  expect_equal(trajectory$mean[7L], mean(final$expected_heterozygosity))
  expect_equal(trajectory$median[7L], stats::median(final$expected_heterozygosity))
  expect_error(summarise_pva(run, metric = "expected_heterozygosity"), "finite")
  expect_identical(summarise_pva(run)$n_runs, 30L)

  # A year in which every replicate is extinct has no genetic summary at all.
  gone <- scenario_spec("gone", 2L, 2L, seed = 1L, init_fun = doomed$init_fun,
                        processes = list(survival_process(0), census_process(genetic_metrics())))
  extinct_run <- run_scenario(gone)
  empty <- summarise_trajectory(extinct_run, metric = "expected_heterozygosity")
  expect_identical(empty$n_observed, c(0L, 0L))
  expect_true(all(is.na(empty[c("mean", "mcse", "q05", "median", "q95", "p_below")])))
  retained <- summarise_trajectory(extinct_run, metric = "allelic_retention")
  expect_identical(retained$mean, c(0, 0))
  expect_identical(retained$n_extant, c(0L, 0L))
  no_founders <- pva_state(pva_population(character(), integer()), n_loci = 1L)
  expect_identical(summarise_markers(no_founders)$allelic_richness, 0)
  expect_identical(summarise_markers(no_founders)$allelic_retention, NA_real_)
})
