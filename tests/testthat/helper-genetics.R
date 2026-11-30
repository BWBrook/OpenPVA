# A random pedigree in identifier order: four unrelated founders, then
# individuals whose parents are drawn from everyone earlier, so matings
# between close relatives (and inbred parents) are common.
random_pedigree <- function(seed, n = 18L) {
  set.seed(seed)
  sex <- c("F", "M", "F", "M", sample(c("F", "M"), n - 4L, replace = TRUE))
  mother <- father <- rep(NA_integer_, n)
  for (i in seq.int(5L, n)) {
    earlier <- seq_len(i - 1L)
    dams <- earlier[sex[earlier] == "F"]
    sires <- earlier[sex[earlier] == "M"]
    mother[i] <- dams[sample.int(length(dams), 1L)]
    father[i] <- sires[sample.int(length(sires), 1L)]
  }
  data.frame(id = seq_len(n), sex = sex, mother_id = mother, father_id = father,
             stringsAsFactors = FALSE)
}

# Independent tabular kinship of a pedigree listed in identifier order.
tabular_kinship <- function(pedigree) dense_relationship(pedigree) / 2

pedigree_state <- function(pedigree, limit = 2000L, n_loci = 0L) {
  pva_state(
    pva_population(pedigree$sex, 2L, mother_id = pedigree$mother_id,
                   father_id = pedigree$father_id, mate_id = NA_integer_),
    pedigree = TRUE, max_dense_kinship = limit, n_loci = n_loci
  )
}

kinship_grid <- function(kinship) round(kinship * 2^30)

# Exhaustive optimum over every matching, by dynamic programming over the set
# of used columns: the largest number of admissible pairs up to `capacity`,
# and the smallest total score among matchings of that size.
exhaustive_matching <- function(score, capacity) {
  n_cols <- ncol(score)
  best <- rep(Inf, 2^n_cols)
  best[1L] <- 0
  for (i in seq_len(nrow(score))) {
    updated <- best
    for (mask in which(is.finite(best)) - 1L) {
      for (j in seq_len(n_cols)) {
        bit <- bitwShiftL(1L, j - 1L)
        if (bitwAnd(mask, bit) == 0L && is.finite(score[i, j])) {
          target <- bitwOr(mask, bit) + 1L
          updated[target] <- min(updated[target], best[mask + 1L] + score[i, j])
        }
      }
    }
    best <- updated
  }
  size <- vapply(seq_along(best) - 1L, function(mask) sum(bitwAnd(mask, 2^(0:(n_cols - 1L))) > 0), 1)
  reachable <- is.finite(best) & size <= capacity
  pairs <- max(size[reachable])
  c(pairs = pairs, cost = min(best[reachable & size == pairs]))
}

# The same optimum by listing every matching explicitly (small cases only).
enumerated_matching <- function(score, capacity) {
  best <- c(pairs = 0, cost = 0)
  visit <- function(row, used, pairs, cost) {
    if (row > nrow(score)) {
      if (pairs <= capacity && (pairs > best[["pairs"]] ||
                                (pairs == best[["pairs"]] && cost < best[["cost"]]))) {
        best <<- c(pairs = pairs, cost = cost)
      }
      return(invisible())
    }
    visit(row + 1L, used, pairs, cost)
    for (j in which(!used & is.finite(score[row, ]))) {
      taken <- used
      taken[j] <- TRUE
      visit(row + 1L, taken, pairs + 1, cost + score[row, j])
    }
  }
  visit(1L, logical(ncol(score)), 0, 0)
  best
}

# A small managed population that exercises both kinship rules, releases and a
# harvest that can remove a sire between pairing and birth.
managed_scenario <- function(limit = 2000L, n_loci = 0L, n_runs = 3L, n_steps = 8L,
                             seed = 31L, census = census_process()) {
  breeder <- function(pop, state, context, params) pop$age >= 1L
  scenario_spec(
    name = "managed", n_runs = n_runs, n_steps = n_steps, seed = seed,
    init_fun = function() {
      pva_state(
        pva_population(rep(c("F", "M"), 5L), 2L, mate_id = NA_integer_),
        pedigree = TRUE, max_dense_kinship = limit, n_loci = n_loci
      )
    },
    processes = list(
      age_process(),
      pairing_process(breeder, capacity = 4, priority = "kinship", max_kinship = 0.2,
                      requires = "population.age"),
      removal_process(probability = 0.15, cause = "harvest", name = "harvest",
                      eligible = function(pop, state, context, params) pop$sex == "M"),
      reproduction_process(
        breeding_probability = function(pop, state, context, params) {
          as.numeric(!is.na(pop$mate_id))
        },
        litter_size = litter_poisson(1.8), offspring_sex = offspring_sex_bernoulli(0.5),
        mate = mate_from_field(stale = "unpaired"),
        newborn_fields = function(mothers, fathers, pop, state, context, params) {
          list(mate_id = NA_integer_)
        },
        newborn_field_names = "mate_id", name = "pair_births",
        requires = "population.mate_id"
      ),
      reproduction_process(
        breeding_probability = function(pop, state, context, params) {
          0.4 * (pop$age >= 1L & is.na(pop$mate_id))
        },
        litter_size = litter_poisson(1.2), offspring_sex = offspring_sex_bernoulli(0.5),
        mate = mate_min_kinship(breeder, max_kinship = 0.3),
        newborn_fields = function(mothers, fathers, pop, state, context, params) {
          list(mate_id = NA_integer_)
        },
        newborn_field_names = "mate_id", name = "floater_births",
        requires = c("population.age", "population.mate_id")
      ),
      introduction_process(
        count = function(state, context, params) if (context$time == 3L) 2L else 0L,
        fields = function(n, state, context, params) {
          list(sex = c("F", "M"), age = 1L, mate_id = NA_integer_)
        },
        creates = c("sex", "age", "mate_id")
      ),
      survival_process(function(pop, state, context, params) {
        c(0.6, 0.8)[1L + (pop$age > 0L)]
      }, requires = "population.age"),
      ceiling_process(capacity = 26),
      census
    ),
    initial_census = census
  )
}
