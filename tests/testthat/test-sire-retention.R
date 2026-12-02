sire_fixture <- function(limit, retain = TRUE) {
  pva_state(pva_population(
    c("F", "M", "F", "M", "M"), 4L, mate_id = NA_integer_,
    coat = c("A", "B", "C", "red", "black"),
    mother_id = c(NA, NA, 1L, 1L, NA), father_id = c(NA, NA, 2L, 2L, NA)
  ), pedigree = TRUE, n_loci = 12L, max_dense_kinship = limit,
  mate_field = if (retain) "mate_id")
}

sire_lifecycle <- function() {
  list(
    mating_process(eligible = function(pop, state, context, params) pop$id %in% 3:4,
                   when = 0L),
    removal_process(select = function(pop, state, context, params) {
      context$time == 0L & pop$id %in% c(1L, 2L, 4L, 5L)
    }),
    reproduction_process(
      function(pop, state, context, params) as.numeric(pop$id == 3L & context$time == 1L),
      litter_categorical(2L, 1), offspring_sex_bernoulli(1), mate = mate_from_field(),
      newborn_fields = function(mothers, fathers, pop, state, context, params) {
        stopifnot(all(pop$sex[fathers] == "M"), all(!pop$alive[fathers]),
                  all(pop$id[fathers] == 4L), all(pop$alive[mothers]),
                  all(state$population$alive))
        list(coat = pop$coat[fathers], mate_id = NA_integer_)
      }, newborn_field_names = c("mate_id", "coat")
    )
  )
}

test_that("referenced sires transmit across censuses and expire with the last reference", {
  set.seed(4201)
  K <- tabular_kinship(data.frame(
    id = 1:7, mother_id = c(NA, NA, 1L, 1L, NA, 3L, 3L),
    father_id = c(NA, NA, 2L, 2L, NA, 4L, 4L)
  ))
  life <- sire_lifecycle()
  clear <- assign_process("mate_id", NA_integer_,
                          select = function(pop, state, context, params) pop$id == 3L)
  for (limit in c(50L, 1L)) for (dt in c(1, 0.25)) {
    initial <- sire_fixture(limit)
    father <- initial$markers$alleles[4L, ]
    state <- execute_processes(initial, life, time = 0L, dt = dt)$state
    expect_identical(state$population$id, 3L)
    expect_identical(state$sires$records$id, 4L)
    expect_identical(state$markers$id, 3:4)
    if (limit == 50L) {
      slots <- state$kinship$ids
      expect_identical(slots[!is.na(slots)], 3:4)
    }
    expect_equal(summarise_markers(state)$n_living, 1L)
    born <- execute_processes(state, life, time = 1L, dt = dt)$state
    ids <- born$population$id
    expect_identical(ids, c(3L, 6L, 7L))
    expect_identical(born$population$father_id[-1L], c(4L, 4L))
    expect_identical(born$population$coat[-1L], c("red", "red"))
    expect_identical(born$population$pedigree_F[-1L], c(0.25, 0.25))
    expect_lt(max(abs(kinship_matrix(born) - K[ids, ids])), 1e-13)
    loci <- seq_len(initial$markers$n_loci)
    for (id in 6:7) {
      inherited <- born$markers$alleles[match(id, born$markers$id), length(loci) + loci]
      expect_true(all(inherited == father[loci] | inherited == father[length(loci) + loci]))
    }

    for (end in list(clear, removal_process(select = function(pop, state, context, params) pop$id == 3L))) {
      inspect <- pva_process("inspect", function(state, context, params) {
        stopifnot(is.null(state$sires$records), !4L %in% state$markers$id)
        if (!is.null(state$kinship$values)) stopifnot(!4L %in% state$kinship$ids)
        pva_result(state)
      })
      final <- execute_processes(born, list(end, inspect), time = 2L, dt = dt)$state
      expect_identical(final$markers$id, final$population$id)
      living <- final$population$id
      expect_lt(max(abs(kinship_matrix(final) - K[living, living])), 1e-13)
      illegal <- pva_process("late", function(state, context, params) {
        pva_result(add_individuals(state, "F", 0, father_id = 4L, mate_id = NA_integer_,
                                   coat = "red"), pva_events("birth", 1))
      }, creates = c("age", "sex", "mate_id", "coat"))
      expect_error(execute_processes(final, list(illegal)), "unknown parent ID")
    }
    spec <- scenario_spec("seasonal", 2L, 2L, function() initial, life, dt = dt, seed = 29L)
    result <- run_scenario(spec, keep = c("state", "accounting"))
    expect_true(all(summarise_accounting(result)$reconciled))
    expect_identical(result$states[[2L]]$population, born$population)
  }
})

test_that("sire attributes are available within an interval without persistent retention", {
  state <- sire_fixture(20L, retain = FALSE)
  life <- sire_lifecycle()
  life[[3L]]$params$breeding_probability <- function(pop, state, context, params) as.numeric(pop$id == 3L)
  out <- execute_processes(state, life)
  expect_identical(out$state$population$coat, c("C", "red", "red"))
  expect_identical(out$state$markers$id, out$state$population$id)
  expect_null(out$state$sires)
  expect_error(execute_processes(out$state, life, time = 1L), "recorded sire")
})

test_that("strict validation protects sire records and the declared sire field", {
  state <- sire_fixture(50L)
  edit <- pva_process("edit", function(state, context, params) {
    state$sires$field <- "coat"
    pva_result(state)
  })
  expect_error(execute_processes(state, list(edit)), "engine-owned sire")
  expect_error(pva_state(state$population[c("sex", "age")], mate_field = "unknown"), "mate_field")
})

test_that("declared mate IDs cannot anticipate a future allocation", {
  pop <- pva_population(c("F", "M"), 2L, mate_id = c(2L, NA_integer_))
  initial <- pva_state(pop, mate_field = "mate_id")
  for (bad in c(1L, 3L)) {
    pop$mate_id[1L] <- bad
    expect_error(pva_state(pop, mate_field = "mate_id"), "living initial males")
  }
  female <- function(pop, ...) pop$sex == "F"
  future <- assign_process("mate_id", 3L, select = female)
  release <- introduction_process(1L, function(...) list(sex = "M", age = 2L, mate_id = NA_integer_),
                                  creates = "mate_id")
  for (mode in c("strict", "fast")) {
    expect_error(execute_processes(initial, list(future, release), validation = mode), "unallocated")
  }
  stale <- execute_processes(initial, list(assign_process("mate_id", NA_integer_, select = female),
                                   removal_process(select = function(pop, ...) pop$sex == "M")))$state
  observed <- execute_processes(stale, list(assign_process("mate_id", 2L, select = female)))$state
  mate <- mate_from_field(stale = "unpaired")
  expect_identical(mate(observed$population, observed, list(), list()), NA_integer_)
  expect_null(observed$sires$records)
})

test_that("entry reconciles both directions of the dense slots and retained sire records", {
  retained <- execute_processes(sire_fixture(50L), sire_lifecycle(), time = 0L)$state
  check <- function(state) validate_processes(list(census_process()), state)
  expect_silent(check(retained))
  x <- retained
  x["markers"] <- list(NULL)
  x$sires["records"] <- list(NULL)
  expect_error(check(x), "occupied dense kinship slots")
  x <- retained
  x$kinship$ids[x$kinship$ids %in% 3L] <- NA_integer_
  expect_error(check(x), "occupied dense kinship slots")
  x <- retained
  x$kinship$values[3L, 4L] <- 0.01
  expect_error(check(x), "symmetric")
  x$kinship$values[3L, 4L] <- x$kinship$values[4L, 3L] <- 1.1
  expect_error(check(x), "in \\[0, 1\\]")
  x <- retained
  x$sires$records$age <- -1L
  expect_error(check(x), "age")
  x <- retained
  x$sires$records$coat <- 5L
  expect_error(check(x), "sire records")
  x <- retained
  x$sires$records$coat <- structure("red", class = "label")
  expect_error(check(x), "sire records")
  x <- retained
  x$sires$records$id <- x$next_id
  expect_error(check(x), "slot|sire records")
  x <- retained
  x$markers <- OpenPVA:::.marker_release(x$markers, x$population$id)
  expect_error(check(x), "neutral-locus store")
  legacy <- pva_state(pva_population("F", 1L), pedigree = TRUE)
  expect_length(legacy, 6L)
  expect_silent(check(legacy))
})

test_that("late mate designation can recover attributes after an intervening pairing", {
  initial <- sire_fixture(20L, retain = FALSE)
  litter <- sire_lifecycle()[[3L]]
  lose <- removal_process(select = function(pop, ...) pop$id != 3L)
  pair <- pairing_process(function(pop, ...) rep(TRUE, length(pop$id)))
  routine <- list(lose, pair, litter)
  expect_false(any(OpenPVA:::.prepare_execution(routine)$snapshot_sires[1:2]))
  late <- assign_process("mate_id", 4L, select = function(pop, ...) pop$sex == "F")
  life <- list(lose, pair, late, litter)
  expect_true(OpenPVA:::.prepare_execution(life)$snapshot_sires[1L])
  out <- execute_processes(initial, life, time = 1L)$state
  expect_identical(out$population$father_id[-1L], c(4L, 4L))
  expect_identical(out$population$coat, c("C", "red", "red"))
  expect_identical(out$population$pedigree_F[-1L], c(0.25, 0.25))
})

test_that("two dams share one retained genotype through a dense-to-traced conversion", {
  initial <- pva_state(pva_population(c("F", "F", "M"), 3L, mate_id = NA_integer_),
                       pedigree = TRUE, n_loci = 3L, max_dense_kinship = 3L, mate_field = "mate_id")
  stored <- execute_processes(initial, list(mating_process(),
    removal_process(select = function(pop, ...) pop$sex == "M")))$state
  expect_identical(stored$sires$records$id, 3L)
  clear_one <- assign_process("mate_id", NA_integer_, select = function(pop, ...) pop$id == 1L)
  births <- reproduction_process(1, litter_categorical(2L, 1), offspring_sex_bernoulli(1),
    mate = mate_from_field(), newborn_fields = function(...) list(mate_id = NA_integer_),
    newborn_field_names = "mate_id")
  born <- execute_processes(stored, list(clear_one, births), time = 1L)$state
  expect_null(born$kinship$values)
  expect_identical(born$population$father_id, c(NA_integer_, NA_integer_, 3L, 3L))
  expect_identical(born$sires$records$id, 3L)
  expect_identical(born$markers$id, 1:5)
  expect_identical(kinship_matrix(born, 4L, 5L)[1L, 1L], 0.25)
  final <- execute_processes(born, list(removal_process(select = function(pop, ...) pop$id == 2L)),
                             time = 2L)$state
  expect_null(final$sires$records)
  expect_identical(final$markers$id, c(1L, 4L, 5L))
})
