test_that("populations are columnar, typed and living", {
  population <- pva_population(sex = c("F", "M", "F"), age = c(0, 3, 7), patch = "a")
  expect_identical(population$id, 1:3)
  expect_identical(population$age, c(0L, 3L, 7L))
  expect_identical(population$origin, rep("initial", 3L))
  expect_identical(population$entry_time, rep(-1L, 3L))
  expect_identical(population$patch, rep("a", 3L))
  expect_true(all(is.na(population$mother_id)))

  expect_error(pva_population(sex = c("F", "X"), age = 1), "sex must be")
  expect_error(pva_population(sex = "F", age = 1.5), "whole numbers")
  expect_error(pva_population(sex = "F", age = -1), "non-negative")
  expect_error(pva_population(sex = c("F", "M"), age = 1, weight = 1:3), "length 1 or")
  expect_error(pva_population(sex = "F", age = 1, 3), "must be named")
})

test_that("states validate inputs and own identifiers and pedigree", {
  state <- pva_state(data.frame(sex = c("F", "M"), age = c(2, 4)), globals = list(k = 5))
  expect_s3_class(state, "pva_state")
  expect_identical(state$next_id, 3L)
  expect_null(state$kinship)
  expect_output(print(state), "pedigree: off")

  tracked <- pva_state(adult_population(2L, 1L), pedigree = TRUE)
  expect_identical(tracked$population$pedigree_F, rep(0, 3L))
  expect_identical(tracked$kinship, diag(0.5, 3L))

  related <- matrix(c(0.5, 0.25, 0.25, 0.625), 2L)
  inbred <- pva_state(adult_population(1L, 1L), pedigree = TRUE, kinship = related)
  expect_equal(inbred$population$pedigree_F, c(0, 0.25))

  expect_error(pva_state(adult_population(1L, 1L), globals = list(1)), "uniquely named")
  expect_error(pva_state(adult_population(1L, 1L), kinship = related), "pedigree = TRUE")
  expect_error(
    pva_state(adult_population(1L, 1L), pedigree = TRUE, kinship = diag(0.2, 2L)),
    "self-kinship"
  )
  expect_error(
    pva_state(data.frame(sex = "F", age = 1, pedigree_F = 0)),
    "engine-owned"
  )
  expect_error(pva_state(data.frame(sex = "F", age = 1, id = 4L)), "engine fields")
})

test_that("add_individuals allocates ids and demands complete initialisation", {
  state <- pva_state(adult_population(1L, 1L, patch = "a"))
  grown <- add_individuals(state, sex = c("M", "F"), age = 0L, patch = "b", mother_id = 1L)
  expect_identical(grown$population$id, 1:4)
  expect_identical(grown$next_id, 5L)
  expect_identical(grown$population$patch, c("a", "a", "b", "b"))
  expect_true(all(is.na(grown$population$origin[3:4])))
  expect_identical(add_individuals(state, sex = character(), age = integer()), state)

  expect_error(add_individuals(state, sex = "F", age = 0L), "initialise exactly")
  expect_error(
    add_individuals(state, sex = "F", age = 0L, patch = "a", weight = 1),
    "initialise exactly"
  )
  expect_error(add_individuals(state, sex = "F", age = 0L, patch = 1L), "has type")
})

test_that("population constructors strip vector names and reject other attributes", {
  pop <- pva_population(
    sex = c(f1 = "F", m1 = "M"),
    age = c(f1 = 2L, m1 = 3L),
    patch = c(north = "a"),
    trait = c(f1 = 1.5, m1 = 2.5),
    mate_id = c(f1 = 2L, m1 = NA_integer_)
  )
  expect_null(attributes(pop$age))
  expect_null(attributes(pop$patch))
  expect_null(attributes(pop$trait))
  expect_null(attributes(pop$mate_id))

  expect_error(
    pva_population(sex = "F", age = 1L, stage = factor("adult")),
    "without attributes"
  )
  expect_error(
    pva_population(sex = "F", age = 1L, trait = structure(1, tag = "x")),
    "without attributes"
  )

  state <- pva_state(pop, mate_field = "mate_id")
  grown <- add_individuals(
    state,
    sex = c(f2 = "F"),
    age = c(f2 = 1L),
    patch = c(p = "b"),
    trait = c(t = 3.5),
    mate_id = c(m = NA_integer_)
  )
  expect_null(attributes(grown$population$trait))
  expect_error(
    add_individuals(
      state,
      sex = "F",
      age = 1L,
      patch = "b",
      trait = structure(3.5, tag = "x"),
      mate_id = NA_integer_
    ),
    "without attributes"
  )

  kill_males <- survival_process(function(pop, state, context, params) {
    ifelse(pop$sex == "M", 0, 1)
  })
  for (mode in c("strict", "fast")) {
    step1 <- execute_processes(state, list(kill_males), validation = mode)
    expect_identical(step1$state$sires$records$id, 2L)
    step2 <- execute_processes(step1$state, list(census_process()), validation = mode)
    expect_identical(step2$state$sires$records$id, 2L)
  }
})
