# Hand-written native models and their authored pva_model() twins, used by the
# compilation-equivalence, parity and diagnostic tests.

keep_all <- c("census", "events", "accounting", "state", "ledger")

expect_same_run <- function(native, authored) {
  for (part in c("census", "events", "accounting", "states", "ledgers")) {
    testthat::expect_identical(authored[[part]], native[[part]], label = paste("authored", part))
  }
}

# (a) README minimal model -------------------------------------------------
native_minimal <- function(n_runs = 12L, seed = 2026L) {
  scenario_spec(
    name = "minimal", n_runs = n_runs, n_steps = 15L, seed = seed,
    init_fun = function() pva_population(sex = rep(c("F", "M"), 10), age = 3),
    processes = list(
      survival_process(
        function(pop, state, context, params) ifelse(pop$age == 0, params$juvenile, params$adult),
        requires = "population.age", params = list(juvenile = 0.52, adult = 0.88)
      ),
      age_process(),
      reproduction_process(
        breeding_probability = function(pop, state, context, params) as.numeric(pop$age >= 2),
        litter_size = litter_poisson(1.2), offspring_sex = offspring_sex_bernoulli(0.5),
        mate = mate_random(function(pop, state, context, params) pop$age >= 2),
        requires = "population.age"
      ),
      census_process()
    ),
    initial_census = census_process()
  )
}

authored_minimal <- function() {
  pva_model(
    params = list(juvenile = 0.52, adult = 0.88, maturity = 2, litter = 1.2),
    init = data.frame(sex = rep(c("F", "M"), 10), age = 3),
    n_steps = 15L, name = "minimal"
  ) |>
    step_survival(~ ifelse(age == 0, juvenile, adult)) |>
    step_age() |>
    step_reproduction(~ age >= maturity, litter_poisson(~litter), offspring_sex_bernoulli(0.5),
                      mate = mate_random(~ age >= maturity)) |>
    step_census()
}

# (b) adaptive genetic island from the workflow vignette --------------------
native_island <- function(strategy = c("status_quo", "adaptive", "fixed"),
                          n_runs = 6L, seed = 2026L, n_steps = 14L) {
  strategy <- match.arg(strategy)
  init_fun <- function() {
    pva_state(
      pva_population(sex = rep(c("F", "M"), each = 18L), age = rep(1:6, times = 6L)),
      pedigree = TRUE, n_loci = 8L
    )
  }
  env_proc <- environment_process(list(env = env_ar1(sd = 0.42, phi = 0.45)))
  cyclone <- catastrophe_process(probability = 0.06, mortality = 0.28, name = "cyclone")
  surv_proc <- survival_process(
    probability = function(pop, state, context, params) {
      base <- ifelse(pop$age == 0L, 0.56, 0.84)
      dens <- ceiling_density_multiplier(length(pop$id), capacity = 95)
      inb <- inbreeding_multiplier(pop$pedigree_F, lethal_equivalents = 3.14)
      shift_logit(base, state$globals$env) * dens * inb
    },
    requires = c("population.age", "population.pedigree_F", "globals.env")
  )
  breed_proc <- reproduction_process(
    breeding_probability = function(pop, state, context, params) as.numeric(pop$age >= 2L) * 0.78,
    litter_size = litter_poisson(1.15),
    offspring_sex = offspring_sex_bernoulli(0.5),
    mate = mate_min_kinship(
      eligible = function(pop, state, context, params) pop$age >= 2L, max_kinship = 0.25
    ),
    requires = "population.age"
  )
  release_fields <- function(n, state, context, params) {
    list(sex = rep(c("F", "M"), length.out = n), age = rep(2L, n))
  }
  mgmt <- switch(
    strategy,
    status_quo = list(),
    adaptive = list(
      survey_process(detection = 0.70, when = seq.int(0L, 29L, by = 2L), field = "obs"),
      introduction_process(
        count = survey_quota(
          rule = function(obs, state, context, params) if (obs$count < 26L) 6L else 0L,
          field = "obs", on_skip = 0L
        ),
        fields = release_fields, name = "adaptive_release"
      )
    ),
    fixed = list(
      introduction_process(
        count = function(state, context, params) if (context$time < 12L) 4L else 0L,
        fields = release_fields, name = "fixed_release"
      )
    )
  )
  census <- census_process(genetic_metrics())
  scenario_spec(
    name = strategy, n_runs = n_runs, n_steps = n_steps, init_fun = init_fun,
    processes = c(list(env_proc, cyclone, surv_proc, age_process(), breed_proc), mgmt, list(census)),
    initial_census = census, seed = seed
  )
}

authored_island <- function(n_steps = 14L) {
  pva_model(
    params = data.frame(
      parameter = c("env_sd", "env_phi", "cyclone_p", "cyclone_kill", "s0", "s1", "K",
                    "lethal_equivalents", "breed", "maturity", "litter", "max_kin", "detect",
                    "trigger", "release_n", "fixed_n", "fixed_years", "adaptive", "fixed"),
      value = c("0.42", "0.45", "0.06", "0.28", "0.56", "0.84", "95", "3.14", "0.78", "2",
                "1.15", "0.25", "0.70", "26", "6", "4", "12", "FALSE", "FALSE"),
      source = "workflow vignette", stringsAsFactors = FALSE
    ),
    init = data.frame(sex = rep(c("F", "M"), each = 18L), age = rep(1:6, times = 6L)),
    n_steps = n_steps, pedigree = TRUE, n_loci = 8L, name = "island"
  ) |>
    step_environment(env = env_ar1(sd = ~env_sd, phi = ~env_phi)) |>
    step_catastrophe(~cyclone_p, mortality = ~cyclone_kill, name = "cyclone") |>
    step_survival(
      ~ shift_logit(ifelse(age == 0, s0, s1), env) *
        ceiling_density_multiplier(N, capacity = K) *
        inbreeding_multiplier(pedigree_F, lethal_equivalents = lethal_equivalents)
    ) |>
    step_age() |>
    step_reproduction(
      ~ as.numeric(age >= maturity) * breed, litter_poisson(~litter),
      offspring_sex_bernoulli(0.5),
      mate = mate_min_kinship(eligible = ~ age >= maturity, max_kinship = ~max_kin)
    ) |>
    step_survey(~detect, when = seq.int(0L, 29L, by = 2L), field = "obs", enabled = ~adaptive) |>
    step_introduce(
      count = survey_quota(~ if (observed < trigger) release_n else 0, field = "obs", on_skip = 0L),
      fields = list(sex = c("F", "M"), age = 2L), name = "adaptive_release", enabled = ~adaptive
    ) |>
    step_introduce(
      count = ~ if (time < fixed_years) fixed_n else 0,
      fields = list(sex = c("F", "M"), age = 2L), name = "fixed_release", enabled = ~fixed
    ) |>
    step_census(metrics = genetic_metrics())
}

# (c) seasonal grizzly: the shipped native example and a closure-free twin ---
grizzly_native_env <- function() {
  env <- new.env()
  sys.source(system.file("examples", "grizzly", "model.R", package = "OpenPVA"), env)
  env
}

authored_grizzly <- function(adult_female_mortality = 0, adult_male_mortality = 0, n_steps = 12L) {
  pva_model(
    params = list(
      weaning_age = 3L, maturity_age = 5L, breeding_probability = 0.7, litter_mean = 2,
      dependent_survival = 0.78, independent_survival = 0.93,
      adult_female_mortality = adult_female_mortality, adult_male_mortality = adult_male_mortality
    ),
    init = data.frame(
      sex = c(rep("F", 6L), rep("M", 4L), "F", "M"), age = c(rep(6L, 10L), 0L, 0L),
      mother_id = c(rep(NA_integer_, 10L), 1L, 1L), father_id = c(rep(NA_integer_, 10L), 7L, 7L)
    ),
    fields = list(mate_id = NA_integer_), pedigree = TRUE, n_steps = n_steps, name = "grizzly"
  ) |>
    step_age(name = "spring_ageing") |>
    step_survival(~ ifelse(age < weaning_age, dependent_survival, independent_survival),
                  name = "natural_survival") |>
    step_mating(
      eligible = ~ age >= maturity_age & (sex == "M" | !(id %in% mother_id[age < weaning_age])),
      name = "summer_mating"
    ) |>
    step_survival(~ 1 - ifelse(sex == "F", adult_female_mortality, adult_male_mortality),
                  eligible = ~ age >= maturity_age, name = "autumn_harvest", cause = "harvest") |>
    step_survival(0, eligible = ~ age < weaning_age & !(mother_id %in% id),
                  name = "orphan_loss", cause = "loss_of_mother") |>
    step_reproduction(~breeding_probability, litter_binomial(3L, ~litter_mean, min_size = 1L),
                      offspring_sex_bernoulli(0.5), mate = mate_from_field(),
                      name = "winter_birth") |>
    step_census(metrics = list(
      n_alive = ~N, n_dependent = ~ age < weaning_age,
      n_adult_female = ~ sex == "F" & age >= maturity_age
    ))
}

# (d) two correlated patches with dispersal ---------------------------------
native_two_patch <- function(capacity = 30, base_survival = 0.8, disperse = TRUE,
                             n_runs = 6L, seed = 77L, n_steps = 14L) {
  patches <- c("A", "B")
  adult <- function(pop, state, context, params) pop$age >= 1L
  climate <- environment_process(list(
    anomaly = env_ar1(sd = 0.5, phi = 0.6, cor = spatial_correlation(patches, rho = 0.7)),
    climate = env_trend(function(time) c(A = 0, B = if (time >= 10) -0.8 else 0),
                        anomaly = "anomaly")
  ))
  moves <- matrix(c(0.9, 0.1, 0.1, 0.9), 2, byrow = TRUE, dimnames = list(patches, patches))
  processes <- list(
    climate,
    survival_process(function(pop, state, context, params) {
      shift_logit(base_survival, state$globals$climate[pop$patch_id])
    }, requires = c("population.patch_id", "globals.climate")),
    age_process(),
    reproduction_process(
      breeding_probability = function(pop, state, context, params) {
        local <- patch_counts(pop, patches)[pop$patch_id]
        0.9 * (pop$age >= 1L) * beverton_holt_multiplier(local, capacity = capacity, growth = 2)
      },
      litter_size = litter_poisson(1.3), offspring_sex = offspring_sex_bernoulli(0.5),
      mate = mate_min_kinship(adult, by = "patch_id"),
      inherit = "patch_id", requires = c("population.age", "population.patch_id")
    )
  )
  if (disperse) {
    processes <- c(processes, list(markov_dispersal_process(
      moves, eligible = function(pop, state, context, params) pop$age == 1L,
      requires = "population.age"
    )))
  }
  census <- census_process(function(pop, state, context, params) {
    c(n_alive = length(pop$id), patch_counts(pop, patches))
  })
  scenario_spec(
    name = "two_patch", n_runs = n_runs, n_steps = n_steps, seed = seed,
    init_fun = function() {
      pva_state(pva_population(sex = rep(c("F", "M"), 20), age = 2L,
                               patch_id = rep(patches, each = 20)), pedigree = TRUE)
    },
    processes = c(processes, list(census)), initial_census = census
  )
}

authored_two_patch <- function(disperse = TRUE, n_steps = 14L) {
  patches <- c("A", "B")
  pva_model(
    params = list(
      patches = patches, rho = 0.7, env_sd = 0.5, env_phi = 0.6, shift_year = 10, shift_B = -0.8,
      base_survival = 0.8, breed = 0.9, capacity = 30, growth = 2, litter = 1.3,
      moves = matrix(c(0.9, 0.1, 0.1, 0.9), 2, byrow = TRUE, dimnames = list(patches, patches)),
      disperse = disperse
    ),
    init = data.frame(sex = rep(c("F", "M"), 20), age = 2L, patch_id = rep(patches, each = 20),
                      stringsAsFactors = FALSE),
    pedigree = TRUE, n_steps = n_steps, name = "two_patch"
  ) |>
    step_environment(
      anomaly = env_ar1(sd = ~env_sd, phi = ~env_phi, cor = spatial_correlation(~patches, rho = ~rho)),
      climate = ~ c(A = 0, B = if (time >= shift_year) shift_B else 0) + anomaly
    ) |>
    step_survival(~ shift_logit(base_survival, climate[patch_id])) |>
    step_age() |>
    step_reproduction(
      ~ breed * (age >= 1) *
        beverton_holt_multiplier(patch_counts(patches)[patch_id], capacity = capacity, growth = growth),
      litter_poisson(~litter), offspring_sex_bernoulli(0.5),
      mate = mate_min_kinship(~ age >= 1, by = "patch_id"), inherit = "patch_id"
    ) |>
    step_dispersal(transition = ~moves, eligible = ~ age == 1, enabled = ~disperse) |>
    step_census(metrics = ~ c(n_alive = N, patch_counts(patches)))
}

# (e) seasonal surveyed herd from the rosetta vignette: survey-driven cull,
# contraception, autumn rut with sires retained until spring fawning ---------
native_herd <- function(n_runs = 8L, seed = 1993L) {
  autumn <- function(state, context, params) context$time %% 2L == 0L
  survey <- survey_process(0.7, when = autumn)
  cull <- removal_process(
    count = survey_quota(function(obs, state, context, params) {
      max(0L, round(obs$count / 0.7) - 30L)
    }, on_skip = 0L),
    weights = function(pop, ...) ifelse(pop$sex == "M", 3, 1), requires = "population.sex"
  )
  untreated <- function(pop, state, context, params) {
    pop$sex == "F" & pop$age >= 4L & pop$treated_until <= context$time
  }
  dart <- assign_process(
    "treated_until", function(rows, pop, state, context, params) context$time + 4L,
    count = function(state, context, params) 3L * autumn(state, context, params),
    eligible = untreated, event = "contracepted", requires = c("population.sex", "population.age")
  )
  rut <- mating_process(
    when = autumn, male_capacity = 5L, weights = function(pop, ...) pop$age,
    eligible = function(pop, state, context, params) {
      (pop$sex == "M" & pop$age >= 4L) | untreated(pop, state, context, params)
    }, requires = c("population.age", "population.treated_until")
  )
  fawn <- reproduction_process(
    function(pop, state, context, params) 0.9 * !autumn(state, context, params),
    litter_poisson(1.2), offspring_sex_bernoulli(0.5), mate = mate_from_field(),
    newborn_fields = function(...) list(mate_id = NA_integer_, treated_until = -1L),
    newborn_field_names = c("mate_id", "treated_until")
  )
  clear_sires <- assign_process("mate_id", NA, select = function(pop, state, context, params) {
    !autumn(state, context, params) & !is.na(pop$mate_id)
  })
  scenario_spec(
    "seasonal herd", n_runs = n_runs, n_steps = 8L, dt = 0.5, seed = seed,
    init_fun = function() pva_state(
      pva_population(rep(c("F", "M"), c(22L, 8L)), rep(c(4L, 8L, 12L), 10L),
                     mate_id = NA_integer_, treated_until = -1L),
      pedigree = TRUE, mate_field = "mate_id"
    ),
    processes = list(survey, cull, dart, rut,
      survival_process(function(pop, ...) ifelse(pop$sex == "M", 0.85, 0.93),
                       requires = "population.sex"),
      fawn, clear_sires, age_process(), census_process()),
    initial_census = census_process()
  )
}

authored_herd <- function() {
  pva_model(
    params = list(detect = 0.7, target = 30, cull_bias = 3, max_treated = 3, treatment = 4,
                  mature = 4, harem = 5L, s_male = 0.85, s_female = 0.93, fawning = 0.9,
                  litter = 1.2),
    init = data.frame(sex = rep(c("F", "M"), c(22L, 8L)), age = rep(c(4L, 8L, 12L), 10L)),
    fields = list(mate_id = NA_integer_, treated_until = -1L),
    pedigree = TRUE, mate_field = "mate_id", n_steps = 8L, dt = 0.5, name = "seasonal herd"
  ) |>
    step_survey(~detect, when = ~ time %% 2 == 0) |>
    step_remove(
      count = survey_quota(~ max(0, round(observed / detect) - target), on_skip = 0L),
      weights = ~ ifelse(sex == "M", cull_bias, 1)
    ) |>
    step_assign("treated_until", value = ~ time + treatment,
                count = ~ max_treated * (time %% 2 == 0),
                eligible = ~ sex == "F" & age >= mature & treated_until <= time,
                event = "contracepted") |>
    step_mating(
      when = ~ time %% 2 == 0, male_capacity = ~harem, weights = ~age,
      eligible = ~ (sex == "M" & age >= mature) |
        (sex == "F" & age >= mature & treated_until <= time)
    ) |>
    step_survival(~ ifelse(sex == "M", s_male, s_female)) |>
    step_reproduction(~ fawning * !(time %% 2 == 0), litter_poisson(~litter),
                      offspring_sex_bernoulli(0.5), mate = mate_from_field()) |>
    step_assign("mate_id", NA, select = ~ !(time %% 2 == 0) & !is.na(mate_id)) |>
    step_age() |>
    step_census()
}
