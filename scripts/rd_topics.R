# Documentation source for scripts/build_rd.R. Text is Rd markup.

callback <- r"(\code{(pop, state, context, params)})"

common_arguments <- list(
  weights = r"(Optional function of \code{(pop, state, context, params)} returning a finite non-negative weight for each living individual, or a scalar. Zero excludes an individual.)",
  when = r"(Run in every interval (\code{TRUE}), on the specified zero-based integer intervals, or when a function of \code{(state, context, params)} returns true.)",
  name = "Process name used in events, accounting and error messages.",
  requires = r"(Additional state paths (\code{population.<field>} or \code{globals.<name>}) read by the supplied functions; checked before a run starts.)",
  params = r"(Named list of modeller parameters, passed unchanged to every supplied function as \code{params}.)",
  eligible = paste0(
    "Optional function of ", callback,
    r"( returning one logical value per living individual. \code{NULL} means every living individual.)"
  ),
  state = r"(A \code{pva_state}.)",
  field = "Name of the population field the process reads or writes.",
  by = r"(Optional population field for mating groups. Partners must share a non-missing value of this field, for example \code{"patch_id"}. The process declares the field as a requirement.)",
  cause = r"(Label stored with the accounting event, for example \code{"natural"} or \code{"harvest"}.)",
  result = r"(A \code{pva_run} from \code{\link{run_scenario}}.)",
  validation = r"(\code{"strict"} checks every process transition (declared writes, types, engine-owned fields and cohort accounting). \code{"fast"} skips those checks and gives bit-identical output for a valid model.)",
  backend = r"(\code{"fork"}, \code{"psock"}, or \code{"auto"} (fork on Unix, PSOCK on Windows).)",
  cluster = r"(Optional cluster from \code{parallel::makePSOCKcluster()}. Use this to reuse workers or to initialise dependencies looked up dynamically.)",
  workers = "Number of local worker processes.",
  metric = "Name of the census metric to summarise.",
  threshold = r"(Quasi-extinction threshold: a run is below threshold when \code{metric < threshold}.)",
  process_name = r"(Select the interval census by name when more than one is recorded.)",
  occurrence = "Select the scheduled occurrence (1, 2, ...) when the same census name appears several times.",
  include_initial = "Whether year zero counts. The default includes it when the scenario supplies an initial census.",
  n = "Number of living individuals (or any abundance the feedback acts on).",
  capacity = "Carrying capacity, or a function of (state, context, params) returning it."
)

topics <- list(
  pva_state = list(
    title = "Population state",
    functions = c("pva_population", "pva_state", "add_individuals"),
    arguments = list(
      sex = r"(Character vector of \code{"F"} and \code{"M"}, one per individual.)",
      age = "Whole-number ages (length one, or one per individual).",
      `...` = "Additional named fields: one value, or one per individual. For \\code{add_individuals()} they must be exactly the model's non-core fields.",
      mother_id = r"(Mother identifiers, with \code{NA} for an unknown mother.)",
      father_id = r"(Father identifiers, with \code{NA} for an unknown father.)",
      population = r"(A population from \code{pva_population()}, or a data frame or named list with at least \code{sex} and \code{age}.)",
      globals = "Named list of shared dynamic values, such as the year's environmental deviates.",
      pedigree = r"(Whether the engine tracks exact pedigree inbreeding. When \code{TRUE} the population gains the engine-owned field \code{pedigree_F}.)",
      kinship = "Optional matrix of starting coancestries in population order. It takes precedence over recorded initial parentage.",
      max_dense_kinship = "Maximum number of dense pedigree slots per replicate (default 2000). Once the required slots exceed this limit, the engine uses exact sparse ancestor tracing for the rest of that replicate, even if the population later falls below the limit.",
      mate_field = "Optional numeric field in which females record sire IDs. In the initial population each recorded sire must be a living male. Later references must be allocated IDs. A departed sire's genetic material and attributes are retained until his last living mate releases the reference.",
      n_loci = r"(Number of unlinked neutral loci to drop through the pedigree. The default \code{0} stores no genotypes and draws no random numbers. See \code{\link{summarise_markers}}.)"
    ),
    description = r"(The population is columnar: a named list of equal-length vectors with one element per \emph{living} individual. \code{pva_population()} builds it, \code{pva_state()} wraps it with shared globals and the identifier allocator, and \code{add_individuals()} is the only way for a process to create individuals.)",
    details = r"(Core fields are \code{id}, \code{sex}, \code{age}, \code{alive}, \code{mother_id}, \code{father_id}, \code{origin} and \code{entry_time}. The engine owns \code{id}, \code{origin} (\code{"initial"}, \code{"birth"} or \code{"introduction"}), \code{entry_time} (the interval of entry, \code{-1} for the initial population) and \code{pedigree_F}; processes cannot write them. A process records mortality by setting \code{alive} to \code{FALSE}. After each process the engine moves those records out of the living table into the optional ledger, so every process starts with living individuals only.

When pedigree or markers are enabled, an initial mother must be female and an initial father male whenever their IDs are present. Without a supplied matrix, initial parent IDs must resolve inside the initial population in an acyclic pedigree. Each unknown parent is an unrelated, non-inbred contribution. A newborn's inbreeding coefficient is its parents' kinship. A known parent may die earlier in the interval. With \code{mate_field}, a recorded sire can father offspring in later intervals. The traced pedigree preserves historical ancestry after a mate reference expires. Use \code{\link{kinship_matrix}} for living pairs in either storage mode.)",
    value = r"(\code{pva_population()} returns the columnar population. \code{pva_state()} returns a \code{pva_state} with elements \code{population}, \code{globals}, \code{next_id}, \code{kinship}, \code{max_dense_kinship} and \code{markers}. With sire retention, \code{sires$records} holds referenced departed males at the interval boundary. Surveys add a private \code{survey_seed}. \code{add_individuals()} returns the state with the new records appended and \code{next_id} advanced.)",
    examples = r"(population <- pva_population(sex = c("F", "F", "M"), age = c(3, 1, 4), patch_id = 1L)
state <- pva_state(population, globals = list(year_quality = 1), pedigree = TRUE)
state
state <- add_individuals(state, sex = "F", age = 0L, patch_id = 1L,
                         mother_id = 1L, father_id = 3L)
length(state$population$id))"
  ),
  pva_process = list(
    title = "Lifecycle processes and their execution contract",
    functions = c(
      "pva_process", "pva_result", "pva_events", "validate_processes",
      "execute_processes"
    ),
    arguments = list(
      run = r"(Function of \code{(state, context, params)} returning \code{pva_result()}.)",
      writes = r"(State paths the process may change. Writing \code{population.alive} is how a process records deaths or removals.)",
      creates = r"(For a process that adds individuals: the population fields it initialises. Must include \code{sex} and \code{age} and cover every non-core field.)",
      description = "Optional one-line description.",
      role = r"(Optional ecological role shown by \code{\link{describe_lifecycle}()} and its diagrams: \code{"environment"}, \code{"demography"}, \code{"spatial"}, \code{"management"}, \code{"survey"}, \code{"census"} or \code{"custom"}. A role given here is used as stated, ahead of the role inferred from the process name and effects. Each built-in constructor stores a role on the process it returns: the one its name and effects indicate, which is the role earlier versions displayed, or failing that the constructor's own.)",
      events = r"(\code{NULL} or events from \code{pva_events()}.)",
      census = r"(\code{NULL} or a named numeric vector of census metrics.)",
      event_type = r"(Character vector of event types. \code{"death"}, \code{"removal"}, \code{"birth"} and \code{"introduction"} are accounting events whose values must match the state change.)",
      value = "Numeric event values (length one, or one per event). Each accounting count must be a finite non-negative integer.",
      label = "Optional character labels such as a cause or source.",
      origin_patch_id = "Optional origin patch for each event, recorded as character.",
      destination_patch_id = "Optional destination patch for each event, supplied together with its origin.",
      processes = r"(Ordered list of \code{pva_process} objects.)",
      time = "Zero-based interval index supplied in the process context.",
      dt = "Interval duration supplied in the process context."
    ),
    description = r"(A lifecycle is a direct ordered list of ordinary R process objects. Each wraps a function and declares the state fields it requires, writes and creates. The engine calls the processes in order and owns time, identifiers, random-number streams, accounting and provenance.)",
    details = r"(The \code{context} passed to \code{run} is a read-only list with \code{run}, \code{time}, \code{dt}, \code{phase}, \code{n_steps}, \code{process_index}, \code{process_name}, \code{occurrence} and \code{departed_males} (IDs of males lost in earlier processes of this interval).

Under strict validation the engine checks after every process that only declared fields changed, that field types and lengths are intact, that existing records were neither deleted nor reordered, that new records came from \code{add_individuals()}, and that the accounting events equal the state change for each cohort separately: existing individuals that stopped living must equal the reported deaths or removals, and created individuals must equal the reported births or introductions. A process may report one loss type and one entry type per execution, and individuals it creates must be alive when it returns. Compensating errors that leave the net count unchanged are therefore still detected.

The engine records, for every process and interval, losses split into residents, individuals born in that interval and individuals introduced in that interval; see \code{\link{summarise_accounting}}.)",
    value = r"(\code{pva_process()} returns a validated \code{pva_process}; \code{pva_result()} a \code{pva_result}; \code{pva_events()} an event list. \code{validate_processes()} returns the validated list invisibly and, given a state, also checks the field plan. \code{execute_processes()} runs one interval with the caller's random-number stream and returns the new state with \code{events}, \code{census}, \code{accounting} and \code{ledger} data frames.)",
    examples = r"(harvest <- pva_process(
  name = "harvest_oldest",
  run = function(state, context, params) {
    oldest <- which.max(state$population$age)
    state$population$alive[oldest] <- FALSE
    pva_result(state, pva_events("removal", length(oldest), "harvest"))
  },
  requires = "population.age",
  writes = "population.alive"
)
state <- pva_state(pva_population(sex = c("F", "M", "F"), age = c(2, 9, 4)))
out <- execute_processes(state, list(harvest, census_process()))
out$census
out$accounting)"
  ),
  demography_processes = list(
    title = "Ageing, survival, reproduction and census processes",
    functions = c(
      "age_process", "survival_process", "staged_survival_process",
      "reproduction_process", "census_process"
    ),
    arguments = list(
      post_share = "Share of the interval's mortality hazard that falls after the mid-interval event, in [0, 1].",
      stage = r"(Which stage this process applies: \code{"pre"} (before the event) or \code{"post"} (after it).)",
      field = "Name of an unused temporary global shared by the pre and post stages. The post stage removes it. Use distinct names for overlapping pairs of stages.",
      increment = "Whole number of age units added per execution.",
      probability = paste0(
        "Survival probability over the whole interval: one number, or a function of ", callback,
        " returning one probability per living individual."
      ),
      breeding_probability = paste0(
        "Probability that a female breeds: one number, or a function of ", callback,
        " returning one probability per living individual (values for males are ignored)."
      ),
      litter_size = r"(Function of \code{(mothers, pop, state, context, params)} returning one litter size per breeding female, for example \code{\link{litter_poisson}()}.)",
      offspring_sex = r"(Function of \code{(mothers, pop, state, context, params)} returning \code{"F"} or \code{"M"} for each newborn; \code{mothers} holds one row index per newborn. Required: the engine supplies no default sex ratio.)",
      mate = paste0(
        "Optional function of ", callback,
        r"( returning, for each living individual, the row of its mate (the father of its offspring) or \code{NA}. See \code{\link{mate_random}()} and \code{\link{mate_from_field}()}.)"
      ),
      require_mate = "Whether a recorded mate is required. Supplying a mate function enables this by default. With mate = NULL, reproduction is female-dominant.",
      newborn_fields = r"(Optional function of \code{(mothers, fathers, pop, state, context, params)} returning a named list of the newborns' non-core fields. Index the supplied \code{pop} with \code{mothers} and \code{fathers}. Departed sires needed by the litter appear after the living rows, with their attributes at exit and \code{alive = FALSE}. \code{state$population} contains the living population. An unknown sire has an \code{NA} index. A named list of single values, such as \code{list(mate_id = NA_integer_)}, gives every newborn the same starting values.)",
      newborn_field_names = r"(Names of the fields \code{newborn_fields} returns. When \code{newborn_fields} is a list its names are used.)",
      inherit = "Non-core fields copied from each mother to her offspring.",
      metrics = paste0(
        "Optional function of ", callback,
        " returning a named numeric vector, or a named list of such functions, each giving one number or a logical vector that is counted (a list of conditions). The default reports ",
        r"(\code{n_alive}, \code{n_female} and \code{n_male}.)"
      )
    ),
    description = "Reusable demographic processes. All rate functions are vectorised over the living population.",
    details = r"(Every function supplied to one process sees the same pre-process population, so survival of one individual cannot depend on a death drawn earlier in the same process, and breeding cannot see newborns of the same process. Random draws are taken in population (identifier) order.

\code{staged_survival_process()} splits mortality around events such as a release. Write \eqn{q} for \code{post_share}. An original resident passes the pre stage when its uniform draw is below \eqn{a = s_{pre}^{1-q}}. Survivors carry the draw divided by \eqn{a} into the post stage, where the threshold is \eqn{s_{post}^q}. With fixed stage-specific rates the joint survival probability is their product. If rates are unchanged the final decision matches a single draw against the annual rate exactly. Entrants between stages draw afresh. A zero post share spares all individuals at the post stage.

A census is an ordinary non-mutating process: its position in the lifecycle defines whether it observes the population before or after breeding, mortality or management.)",
    value = r"(A \code{pva_process}.)",
    examples = r"(survival <- survival_process(
  probability = function(pop, state, context, params) ifelse(pop$age == 0, 0.5, 0.9)
)
breeding <- reproduction_process(
  breeding_probability = function(pop, state, context, params) as.numeric(pop$age >= 2),
  litter_size = litter_poisson(1.2),
  offspring_sex = offspring_sex_bernoulli(0.5),
  mate = mate_random(function(pop, state, context, params) pop$age >= 2)
)
scenario <- scenario_spec(
  name = "minimal",
  n_runs = 20, n_steps = 10, seed = 1,
  init_fun = function() pva_population(sex = rep(c("F", "M"), 10), age = 3),
  processes = list(survival, age_process(), breeding, census_process())
)
summarise_pva(run_scenario(scenario), threshold = 10))"
  ),
  reproduction_helpers = list(
    title = "Litter-size, offspring-sex and mating helpers",
    functions = c(
      "litter_poisson", "litter_binomial", "litter_categorical",
      "offspring_sex_bernoulli", "mate_random", "mate_from_field",
      "mate_min_kinship"
    ),
    arguments = list(
      mean = paste0(
        "Mean litter size: one number, or a function of ", callback,
        " returning one mean per living individual."
      ),
      size = "Maximum litter size of the bounded binomial distribution.",
      min_size = "Minimum litter size conditional on breeding. The mean must lie between the two bounds.",
      sizes = "Distinct litter sizes of the categorical distribution.",
      probabilities = r"(Probabilities of \code{sizes}, summing to one. A function of \code{(pop, state, context, params)} can return a shared vector or a matrix with one distribution per living individual (rows) in the order of \code{sizes} (columns).)",
      female_probability = r"(Probability that a newborn is female, or a function of \code{(pop, state, context, params)} giving one probability or one per living individual. Each newborn uses its mother's probability.)",
      field = r"(Name of the population field holding recorded mate IDs. Initialise unpaired individuals with \code{NA_integer_}.)",
      stale = r"(How to handle a female's recorded sire ID when the sire is absent from both the current interval and the retained sire records. The default \code{"error"} rejects that ID. With \code{"unpaired"}, reproduction treats the female as having no mate and preserves the field.)",
      eligible = paste0(
        "Function of ", callback,
        " returning one logical value per living individual. Males flagged TRUE can sire offspring. For mate_min_kinship(), NULL makes every living male eligible."
      ),
      max_kinship = r"(Largest admissible kinship between a female and her sire. A female with no eligible male at or below it receives \code{NA}, so she skips breeding when \code{require_mate = TRUE}.)",
      ties = r"(How \code{mate_min_kinship()} chooses among equally unrelated males: one uniform draw per living female (\code{"random"}) or the lowest identifier (\code{"id"}).)"
    ),
    description = r"(Building blocks for \code{\link{reproduction_process}()}. Litter size can be Poisson, bounded binomial (under-dispersed, with a maximum) or an explicit categorical distribution. \code{mate_random()} gives each female a sire drawn at random from the eligible males, so breeding is limited only when no eligible male is alive. A bounded binomial litter adds \code{min_size} to a binomial draw with \code{size - min_size} trials, giving the specified conditional mean.)",
    details = r"(\code{mate_from_field()} reads a vector of positive integer IDs or \code{NA}. A female's living sire must be male. A sire who died or was removed earlier in the current interval still fathers her offspring in either mode. A sire recorded in the state's designated \code{mate_field} can also father offspring in later intervals. The offspring inherit his ID and \code{newborn_fields} can read his attributes at exit. With \code{stale = "unpaired"}, any other absent sire is treated as \code{NA} for this breeding event. An unpaired female skips breeding unless \code{require_mate = FALSE}, in which case her offspring have an unknown sire.

\code{mate_min_kinship()} gives each female the eligible male with whom her kinship is lowest (polygyny: a male can sire several litters). It needs \code{pva_state(pedigree = TRUE)}. Kinships are compared on a grid of \eqn{2^{-30}}, so the dense and traced pedigree stores choose the same sires, and the number of random draws does not depend on the store or on the number of ties.)",
    value = r"(A function suitable for the corresponding argument of \code{\link{reproduction_process}()}.)",
    examples = r"(cubs <- litter_categorical(sizes = 1:3, probabilities = c(0.2, 0.6, 0.2))
pop <- pva_population(sex = c("F", "F", "M"), age = 6)
set.seed(1)
cubs(mothers = 1:2, pop = pop, state = NULL, context = NULL, params = NULL))"
  ),
  management_processes = list(
    title = "Targeted management and seasonal mating",
    functions = c(
      "removal_process", "ceiling_process", "introduction_process", "assign_process",
      "pairing_process", "mating_process"
    ),
    arguments = list(
      count = r"(Number to assign, remove or introduce per interval, supplied as one number, or a function of \code{(state, context, params)}. A removal takes at most the eligible number and reports any shortfall.)",
      probability = paste0(
        "Per-capita assignment or removal probability, given as one number, or a function of ", callback, "."
      ),
      select = paste0(
        "Function of ", callback,
        " returning the rows (or a logical vector) of the individuals to assign or remove."
      ),
      order = r"(Choose individuals at random or by ascending ID for count removals and assignments. Weights require random order.)",
      capacity = r"(Capacity: one number, or a function of \code{(state, context, params)}. For \code{ceiling_process()} the maximum number of eligible individuals; for \code{pairing_process()} the maximum number of pairs (territories).)",
      fields = r"(Function of \code{(n, state, context, params)} returning a named list with \code{sex}, \code{age} and every non-core field of the \code{n} introduced individuals, or such a list of plain values, each recycled over the introduced individuals (\code{list(sex = c("F", "M"), age = 2L)} releases alternating sexes at age two). Optional \code{mother_id} and \code{father_id} must both be missing when neutral loci are enabled.)",
      creates = r"(Fields that \code{fields} initialises. The names of a \code{fields} list are added automatically.)",
      source = "Label stored with the introduction event.",
      priority = r"(Pair by identifier order (\code{"id"}), random order (\code{"lottery"}), minimum total within-pair kinship (\code{"kinship"}), or minimum total breeder mean kinship followed by minimum within-pair kinship (\code{"mean_kinship"}).)",
      max_kinship = r"(For either kinship priority, the largest admissible kinship within a pair. The default \code{Inf} admits every pair.)",
      eligible = paste0(
        "Function of ", callback,
        r"( returning one logical value per living individual. Optional (\code{NULL} means everyone) except for \code{pairing_process()}.)"
      ),
      value = r"(Scalar to assign, or a function of \code{(rows, pop, state, context, params)} returning one value or one per selected row. Integer fields accept whole, representable doubles. An untyped \code{NA} takes the field's type on fields that support missing values.)",
      event = r"(Name of the assignment count event. Count selection also emits this name with the suffix \code{_shortfall}. The four demographic accounting event names are reserved.)",
      clear = r"(On a scheduled mating, clear all existing mate records before the draw. With \code{FALSE} only eligible females have their records replaced, so other dams can keep a sire until birth.)",
      male_capacity = r"(Maximum matings per eligible positive-weight male per event. Supply a non-negative integer, \code{Inf}, or a function of \code{(state, context, params)} returning either.)",
      field = "Existing model field to assign, or the numeric field receiving mate identifiers.",
      role = r"(Optional lifecycle role for \code{assign_process()}: \code{NULL} (the default, retaining inferred role with \code{"management"} as the usual fallback; for example \code{field = "patch_id"} infers \code{"spatial"}) or one of \code{"environment"}, \code{"demography"}, \code{"spatial"}, \code{"management"}, \code{"survey"}, \code{"census"} and \code{"custom"}. Pass \code{"demography"} when assigning biological transitions such as hatching or maturation.)"
    ),
    description = r"(\code{removal_process()} takes individuals out of the population as accounted removals (harvest, culling, capture). \code{ceiling_process()} imposes a hard abundance ceiling by random deaths. \code{introduction_process()} adds individuals (supplementation, release, immigration). \code{assign_process()} updates an existing typed population field for selected individuals (management treatments by default, or biological transitions when classified with \code{role = "demography"}). \code{pairing_process()} forms monogamous pairs each interval up to a capacity, leaving surplus eligible individuals as unpaired floaters; with unlimited capacity it is a pair (mate) limitation, with finite capacity a territory limit.)",
    details = r"(Count removals, ceilings and assignments choose among eligible positive-weight individuals without replacement, in proportion to the remaining weights at each draw. Marginal inclusion probabilities generally differ from strict probability-proportional-to-size sampling. Assignment and destination callbacks receive the weighted draw order even when every positive-weight animal is selected. Unweighted selection preserves the original draws. The number taken plus its shortfall equals the request, including when all weights are zero. A weighted ceiling can leave the population above capacity. The default assignment events are \code{assigned} and, for counts, \code{assigned_shortfall}.

On scheduled occasions \code{mating_process()} writes a sire ID to each mated female. With the default \code{clear = TRUE} it first clears the entire mate field. Positive male weights govern draws among sires with remaining capacity. With unlimited capacity, draws are independent with replacement. A finite limit bounds each male's matings, and partners must share their group when \code{by} is set. Skipping an occasion preserves the field. The events \code{mated_females} and \code{unmated_females} count eligible females with and without a new mate. Both counts are zero on a skipped occasion. Use \code{mate_from_field()} at birth.

\code{pairing_process()} forms a new set of pairs each time it runs. With \code{priority = "kinship"} it needs \code{pva_state(pedigree = TRUE)} and solves an exact assignment: it forms the largest number of pairs allowed by \code{capacity} and \code{max_kinship} and, among all such sets, one with the smallest sum of within-pair kinships. With \code{priority = "mean_kinship"} the same limits apply. Among maximum-size matchings, the process first minimises the summed mean kinship of the selected breeders to the entire living population, including themselves. Total within-pair kinship breaks ties. Kinships are compared on a grid of \eqn{2^{-30}}; values within eight ulp of a half-grid midpoint snap consistently across dense and traced storage. The solution uses no random numbers and equally good sets resolve by identifier order. Solving takes time cubic in the number of eligible individuals of the rarer sex.)",
    value = r"(A \code{pva_process}.)",
    examples = r"(state <- pva_state(pva_population(
  sex = rep(c("F", "M"), each = 4), age = 2, mate_id = NA_integer_
))
territories <- pairing_process(
  eligible = function(pop, state, context, params) pop$age >= 1,
  capacity = 2
)
cull <- removal_process(count = 1, cause = "cull")
release <- introduction_process(
  count = 2,
  fields = function(n, state, context, params) {
    list(sex = c("F", "M"), age = 1L, mate_id = NA_integer_)
  },
  creates = c("sex", "age", "mate_id")
)
set.seed(1)
out <- execute_processes(state, list(territories, cull, release, census_process()))
out$events[, c("process_name", "event_type", "value")])"
  ),
  survey_processes = list(
    title = "Imperfect surveys and observation-based management",
    functions = c("survey_process", "survey_quota"),
    arguments = list(
      detection = r"(Independent individual detection probability on a visit. Supply a scalar or a function of \code{(pop, state, context, params)} returning a scalar or one probability per living individual.)",
      field = "Name of the observation record in the state globals.",
      rule = r"(Function of \code{(obs, state, context, params)} returning a non-negative whole quota. The observation's \code{count} can be zero on a completed visit.)",
      on_skip = r"(Policy for a skipped visit. The default \code{"error"} signals the skipped visit. Supply a non-negative whole count or a function with the same arguments as \code{rule} to take an action.)"
    ),
    description = "Use an imperfect scheduled count to trigger an ordered management action. The survey draws from replicate substream 5 independently of demography and neutral loci.",
    details = r"(Each visit writes \code{run}, \code{time}, \code{dt}, \code{phase}, \code{visited}, \code{count} and the vector of detected individual IDs (\code{ids}) into \code{state$globals[[field]]}. Its events are \code{survey_visit} and \code{survey_detection}. A skipped visit writes \code{NA_integer_} for the count, clears the IDs to \code{integer(0)} and emits \code{survey_skip}. Surveys within a replicate use the same advancing cursor in execution order. In direct \code{execute_processes()} calls, keep the returned state to continue its survey sequence. Repeated calls on the same initial state and caller RNG position derive the same survey stream and return identical detections. A quota checks the observation's timestamp before invoking the rule or skip policy. A missing or stale record is an error.)",
    value = r"(\code{survey_process()} returns a \code{pva_process}. \code{survey_quota()} returns a count callback for a subsequent removal, introduction, assignment or count-targeted movement.)",
    examples = r"(visit <- survey_process(0.6, when = c(0L, 2L))
quota <- survey_quota(rule = function(obs, state, context, params) as.integer(obs$count == 0L))
release <- introduction_process(quota, fields = function(n, state, context, params) {
  list(sex = rep("F", n), age = 1L)
})
state <- pva_state(pva_population("F", 1L))
execute_processes(state, list(visit, release))$events)"
  ),
  life_table_metrics = list(
    title = "Female life-table projection and generation time",
    functions = "life_table_metrics",
    arguments = list(
      survival = "Survival over one model interval, indexed by physical age from zero.",
      fecundity = "Expected daughters per female at the breeding pulse, in the same age order as survival. Age-zero fecundity must be zero in a multi-age table.",
      timing = r"(\code{"post_breeding"} for survival, ageing and breeding, with newborns in the census. \code{"pre_breeding"} for breeding, survival and ageing, with first-year survivors in the census.)",
      plus_group = r"(Whether survivors can breed repeatedly in the terminal class. With \code{TRUE}, terminal survival must be below one. With \code{FALSE}, individuals leave after the last breeding age.)"
    ),
    description = "Construct the deterministic projection for a female population with a birth pulse once per model interval and a common terminal age class.",
    details = r"(Post-breeding fertility multiplies maternal survival by fecundity at her next age. Pre-breeding recruitment multiplies fecundity at her current age by newborn survival. A single aggregate class first breeds after one interval. Both generation times are in model intervals. For age \eqn{x}, survivorship \eqn{l_x} and daughters per mother \eqn{m_x}, the cohort weights are \eqn{l_x m_x}. Stable-population weights are \eqn{\lambda^{-x} l_x m_x}. They give the same mean maternal age at replacement. Use the stable-population \code{generation_time} for \code{\link{inbreeding_proxy_process}()}.)",
    value = r"(A list with the projection \code{matrix}, dominant growth factor \code{lambda}, its logarithm \code{r}, lifetime daughters per newborn \code{R0}, stable mean maternal age \code{generation_time}, newborn-cohort mean maternal age \code{cohort_generation_time}, \code{stable_age} (sum one) and \code{reproductive_value} (inner product one with stable age). A cohort producing no daughters has undefined mean maternal age. Stable generation time is also \code{NA} when a non-breeding terminal class determines population growth. A zero or repeated dominant root gives undefined eigenvectors.)",
    examples = r"(life_table_metrics(c(0.6, 0.8, 0.7), c(0, 0.5, 1.2))$generation_time)"
  ),
  environment_processes = list(
    title = "Environmental variation and catastrophes",
    functions = c(
      "environment_process", "env_ar1", "env_trend", "spatial_correlation", "catastrophe_process",
      "beta_shapes", "qbeta_norm", "shift_logit"
    ),
    arguments = list(
      variables = r"(Named list of functions of \code{(state, context, params)}. Each value is written to the global of the same name, in order, so later functions can read earlier ones. The variable's own name is supplied as \code{context$variable}.)",
      phi = "Lag-one autocorrelation of the anomaly, strictly between -1 and 1.",
      cor = r"(Optional correlation matrix among the components (patches, vital rates or both). It may be singular: perfect synchrony is allowed. \code{NULL} gives independent components.)",
      names = r"(Optional component order for the returned vector. The default uses matrix dimnames, then names on \code{sd}. Named inputs must match the component names.)",
      level = r"(One constant, a vector indexed by successive intervals (optionally named 0, 1, ...), a matrix with one row per interval and one column per component, or a function of \code{time} accepting optional \code{dt} and \code{params}. Use a matrix or function for patch-specific levels.)",
      patches = "Unique patch identifiers in component order.",
      rho = "Common correlation between distinct patches, at least -1/(p-1) for p > 1 and at most 1.",
      distances = "Symmetric, non-negative matrix of distances between patches with zero diagonal.",
      scale = r"(Positive distance scale for \eqn{\exp(-d/\mathrm{scale})}. Use \code{Inf} for perfect synchrony.)",
      anomaly = r"(Optional name of an environment variable listed earlier in the same \code{environment_process()}, added to the level.)",
      probability = r"(For \code{catastrophe_process()}: the per-interval probability of a catastrophe, as one number or a function of \code{(state, context, params)}. For \code{shift_logit()}: probabilities to shift.)",
      mortality = paste0(
        "Optional direct mortality applied when a catastrophe occurs: one probability, or a function of ",
        callback, "."
      ),
      global = "Name of the logical global that records whether the catastrophe occurred this interval.",
      z = r"(Standard normal deviates for \code{qbeta_norm()}. Arguments may be scalar or have a common vector length.)",
      mean = "Mean of the beta distribution in (0, 1).",
      sd = r"(For \code{beta_shapes()} and \code{qbeta_norm()}, positive beta standard deviation with variance below mean times one minus mean. Values within eight machine epsilons of that limit, relative to the limit, are rejected. For \code{env_ar1()}: the stationary standard deviation of each component (one value, or one per component).)",
      deviation = "Deviation added on the logit scale. Structural probabilities zero and one remain fixed even under infinite shifts."
    ),
    description = r"(\code{environment_process()} draws the interval's shared environmental conditions into globals, where rate functions read them. \code{catastrophe_process()} draws a Bernoulli catastrophe flag and can apply direct mortality. \code{qbeta_norm()} maps a standard normal through its CDF and the beta quantile function, preserving a chosen beta mean and standard deviation. \code{beta_shapes()} converts moments to beta shape parameters, and \code{shift_logit()} perturbs probabilities on the logit scale. \code{env_ar1()} and \code{env_trend()} build variables for \code{environment_process()}: a temporally autocorrelated, cross-correlated anomaly and a deterministic trend or regime shift.)",
    details = r"(\code{env_ar1()} generates \eqn{z_t = \phi z_{t-1} + \sqrt{1 - \phi^2}\,\sigma\,L\epsilon_t}, where \eqn{LL^\top} is \code{cor} and \eqn{\epsilon_t} is standard normal. The first value is drawn from the stationary distribution, so every interval has mean zero, standard deviation \code{sd} and correlation \code{cor}, and the covariance at lag \eqn{k} is \eqn{\phi^k} times the lag-zero covariance. Changing \code{phi} changes the temporal correlation while preserving the stationary standard deviations. Named standard deviations and lagged values follow the component labels. Named correlation matrices must have identical, unique row and column names. The lagged value is read from the variable's own global, so supplying that global in the initial state conditions the first interval on it. The generator draws a fixed number of normal deviates per interval and keeps no state of its own, which keeps replicates bit-identical across serial, fork and PSOCK execution.

\code{spatial_correlation()} constructs a matrix for \code{cor} using a common \code{rho} across patches or exponential decay with distance.

\code{env_trend()} returns the level for the current interval and, when \code{anomaly} is named, adds that interval's anomaly. Because the level is added after the autoregression, a trend or regime shift takes full effect in its own interval.)",
    value = r"(The process constructors return a \code{pva_process}. \code{spatial_correlation()} returns a square numeric matrix. \code{env_ar1()} and \code{env_trend()} return functions for \code{variables}; their values are numeric vectors with one element per component. \code{beta_shapes()} returns a list with \code{shape1} and \code{shape2}; \code{shift_logit()} returns probabilities.)",
    examples = r"(weather <- environment_process(
  variables = list(survival_deviate = function(state, context, params) rnorm(1, 0, 0.3))
)
cyclone <- catastrophe_process(probability = 0.05, mortality = 0.4, name = "cyclone")
survival <- survival_process(
  probability = function(pop, state, context, params) {
    shift_logit(0.85, state$globals$survival_deviate)
  },
  requires = "globals.survival_deviate"
)
state <- pva_state(
  pva_population(sex = rep(c("F", "M"), 25), age = 2),
  globals = list(survival_deviate = 0, cyclone = FALSE)
)
set.seed(3)
execute_processes(state, list(weather, cyclone, survival, census_process()))$census

# Red noise shared by two patches (correlation 0.6) around a warming step.
climate <- environment_process(list(
  anomaly = env_ar1(sd = 0.3, phi = 0.5,
                    cor = spatial_correlation(c("a", "b"), rho = 0.6)),
  climate = env_trend(function(time) if (time >= 1) 0.5 else 0, anomaly = "anomaly")
))
state <- pva_state(pva_population(sex = c("F", "M"), age = 2))
state <- execute_processes(state, list(climate), time = 0)$state
execute_processes(state, list(climate), time = 1)$state$globals)"
  ),
  density_multipliers = list(
    title = "Density-feedback multipliers",
    functions = c(
      "ceiling_density_multiplier", "beverton_holt_multiplier", "ricker_multiplier"
    ),
    arguments = list(
      capacity = "Abundance at which the feedback reaches its reference strength.",
      growth = "Vital-rate reduction factor (at least 1) reached at capacity; both smooth multipliers equal 1 / growth when n == capacity."
    ),
    description = r"(Multipliers in (0, 1] for a vital rate. \code{ceiling_density_multiplier()} is 1 up to capacity and \code{capacity / n} above it. \code{beverton_holt_multiplier()} is \code{1 / (1 + (growth - 1) n / capacity)} and \code{ricker_multiplier()} is \code{growth^(-n / capacity)}; both equal \code{1 / growth} at capacity.)",
    details = r"(The \code{growth} argument defines the factor by which the \emph{affected vital rate} is divided at \code{n = capacity}. How that translates into population-level replacement (\eqn{\lambda = 1}) depends on where the multiplier enters the life cycle.

When a common multiplier scales all fertilities (or newborn recruitment), the net reproductive rate \eqn{R_0} scales linearly with the multiplier: exact replacement at capacity (\eqn{R_0(K) = 1}, \eqn{\lambda(K) = 1}) requires \code{growth = R0} (for \eqn{R_0 > 1}) in both iteroparous and age- or stage-structured populations. By contrast, passing the per-interval growth factor \eqn{\lambda} gives replacement at capacity only in a semelparous single-interval life cycle with no adult survival carryover (where \eqn{R_0 = \lambda}); whenever adult survival is positive or generation time exceeds one model interval, \eqn{R_0 > \lambda > 1} and dividing fertility by per-interval \eqn{\lambda} leaves positive growth at capacity. Passing an annualised growth factor \eqn{\lambda^{1/\Delta t}} likewise departs from replacement whenever mean generation time differs from one year: it leaves \eqn{\lambda(K) > 1} when generation time exceeds one year and drives \eqn{\lambda(K) < 1} when generation time is shorter than one year. When a multiplier acts on survival across multiple transitions (or on only part of fertility), calibrate \code{growth} directly with \code{\link{life_table_metrics}()}.)",
    value = "A numeric vector of multipliers.",
    examples = r"(n <- c(0, 50, 100, 200)
beverton_holt_multiplier(n, capacity = 100, growth = 1.5)
ricker_multiplier(n, capacity = 100, growth = 1.5)
ceiling_density_multiplier(n, capacity = 100)

# Delayed reproduction: uniform fertility feedback needs R0, not annual lambda
pulse <- function(d) life_table_metrics(c(1, 1, 0), c(0, 0, 4 * d),
                                        timing = "post_breeding", plus_group = FALSE)
low <- pulse(1)  # lambda = 2, R0 = 4
pulse(beverton_holt_multiplier(100, 100, low$lambda))$lambda  # sqrt(2) > 1
pulse(beverton_holt_multiplier(100, 100, low$R0))$lambda      # 1 (replacement))"
  ),
  inbreeding = list(
    title = "Pedigree summaries and inbreeding depression",
    functions = c(
      "summarise_pedigree", "kinship_matrix", "mean_kinship", "inbreeding_multiplier",
      "inbreeding_proxy_process", "sex_ratio_effective_size"
    ),
    arguments = list(
      ids = "Distinct living IDs, in the desired row order. Defaults to every living individual.",
      against = r"(Distinct living IDs for the matrix columns, in the desired order. Defaults to \code{ids}.)",
      generation_time = r"(Stable-population mean maternal age in model intervals for the effective-size approximation, as returned by \code{\link{life_table_metrics}()}.)",
      inbreeding = "Inbreeding coefficients in [0, 1].",
      lethal_equivalents = r"(Slope \code{B} of the log-linear cost \code{exp(-B * F)}.)",
      effective_size = paste0(
        "Function of ", callback, " returning the interval's effective population size."
      ),
      migration = paste0(
        "Optional function of ", callback,
        " returning the fraction of the gene pool replaced by unrelated immigrants this interval."
      ),
      global = "Name of the numeric global holding the aggregate inbreeding coefficient.",
      n_females = "Number of breeding females.",
      n_males = "Number of breeding males."
    ),
    description = r"(\code{summarise_pedigree()} reports exact mean and maximum individual inbreeding, mean living kinship (including self-kinship), gene diversity and founder genome equivalents, \eqn{1 / (2 \bar{K})}, where \eqn{\bar{K}} averages every living pair including each individual with itself; \eqn{N} unrelated, non-inbred founders give exactly \eqn{N}. \code{mean_kinship(state, ids)} returns each requested individual's mean kinship with every living individual, itself included. \code{kinship_matrix(state, ids, against)} returns the coancestry block for the two sets of living IDs in their supplied order. The retained ancestry grows with the recorded pedigree. Starting animals with nonzero mutual kinship retain a covariance block. A full returned matrix requires quadratic space. \code{inbreeding_multiplier()} scales a particular fitness component by \code{exp(-B * F)} using lethal equivalents for that component and period.)",
    details = r"(The scalar proxy converts per-generation drift to per-interval drift \eqn{d = 1 - (1 - 1/(2N_e))^{1/G}}, with generation time \eqn{G}. The per-generation drift is capped at one, and zero effective size leaves drift at zero. The update is \eqn{(d + (1-d)F)(1-m)^2}, where \eqn{m} is the interval's immigrant gene fraction. Initialise the target global with a coefficient in [0, 1]. An interval with introductions and no migration function raises an error in strict mode and a warning in fast mode. This scalar approximation misses F1 heterosis under supplementation. Use \code{pedigree = TRUE} to distinguish the kinships of individual matings. \code{sex_ratio_effective_size()} gives \eqn{4N_fN_m/(N_f+N_m)}.)",
    value = r"(\code{summarise_pedigree()} returns a one-row data frame; \code{kinship_matrix()} a numeric matrix; \code{mean_kinship()},  \code{inbreeding_multiplier()} and \code{sex_ratio_effective_size()} numeric vectors; \code{inbreeding_proxy_process()} a \code{pva_process}.)",
    examples = r"(inbreeding_multiplier(c(0, 0.125, 0.25), lethal_equivalents = 3)
scenario <- scenario_spec(
  name = "one_pair", n_runs = 1, n_steps = 4, seed = 2,
  init_fun = function() {
    pva_state(pva_population(sex = c("F", "M"), age = 2), pedigree = TRUE)
  },
  processes = list(
    age_process(),
    reproduction_process(
      breeding_probability = function(pop, state, context, params) as.numeric(pop$age >= 2),
      litter_size = litter_categorical(2, 1),
      offspring_sex = offspring_sex_bernoulli(0.5),
      mate = mate_random(function(pop, state, context, params) pop$age >= 2),
      require_mate = TRUE
    ),
    census_process()
  )
)
summarise_pedigree(run_scenario(scenario, keep = "state")$states[[1]]))"
  ),
  scenario = list(
    title = "Define and run replicated scenarios",
    functions = c("scenario_spec", "run_scenario"),
    arguments = list(
      name = "Scenario name.",
      n_runs = "Number of Monte Carlo replicates.",
      n_steps = "Number of lifecycle intervals per replicate.",
      init_fun = r"(Function with no arguments returning a \code{pva_state} (or a population). It is called inside each replicate's random-number stream.)",
      processes = r"(Ordered list of \code{pva_process} objects executed every interval.)",
      seed = r"(Root seed. With \code{NULL} the caller's RNG supplies one root draw, so successive unseeded calls advance.)",
      dt = "Interval duration supplied in the process context.",
      initial_census = "Optional non-mutating census process run once before the first interval.",
      scenario = r"(A scenario from \code{scenario_spec()}.)",
      parallel = "Whether to run replicates on several local workers.",
      keep = r"(Which outputs to retain: any of \code{"census"}, \code{"events"}, \code{"accounting"}, \code{"state"} (final states) and \code{"ledger"} (every individual that ever lived, with its fate). The default retains census, events and accounting. Request final states or ledgers explicitly.)"
    ),
    description = r"(\code{scenario_spec()} bundles an initial state, an ordered lifecycle and a replicate design. \code{run_scenario()} executes it serially or in parallel.)",
    details = r"(Each replicate receives its own L'Ecuyer-CMRG stream, assigned before any work is dispatched, so results are bit-identical for a given seed whether replicates run serially, on fork workers or on a PSOCK cluster. After the optional root draw the caller's RNG is restored, including a cached Box--Muller normal and on error. Provenance records substreams 0 (demography), 1 (ensemble builder), 2 and 3 (initial markers in a replicate and builder respectively), 4 (offspring segregation) and 5 (surveys).

Managed socket workers start with \code{--vanilla}. Both runners propagate the parent library paths and export statically referenced callback helpers and data. A supplied cluster can initialise resources resolved dynamically by the model.)",
    value = r"(\code{scenario_spec()} returns a \code{pva_scenario}. \code{run_scenario()} returns a \code{pva_run}: a list with the scenario, data frames \code{census}, \code{events} and \code{accounting}, lists \code{states} and \code{ledgers}, and \code{provenance} (root seed, streams, validation mode, process plan and versions).)",
    examples = r"(scenario <- scenario_spec(
  name = "decline",
  n_runs = 50, n_steps = 15, seed = 42,
  init_fun = function() pva_population(sex = rep(c("F", "M"), 6), age = 1),
  processes = list(survival_process(0.8), age_process(), census_process())
)
run <- run_scenario(scenario, keep = c("census", "accounting"))
summarise_pva(run, threshold = 2)
all(summarise_accounting(run)$reconciled))"
  ),
  summaries = list(
    title = "Viability, trajectory and accounting summaries",
    functions = c("summarise_pva", "summarise_trajectory", "summarise_accounting"),
    arguments = list(
      result = r"(A \code{pva_run} from \code{\link{run_scenario}} (or its census data frame). \code{summarise_accounting()} also accepts the result of \code{\link{execute_processes}} or a bare accounting data frame.)",
      dt = r"(Optional positive interval duration used to compute elapsed-time columns. Defaults to \code{result$scenario$dt} when \code{result} is a \code{pva_run}, and \code{NA_real_} for a bare census data frame.)"
    ),
    description = r"(\code{summarise_pva()} reports the probability of being below the threshold at the horizon, the probability of ever falling below it (first crossing), time to threshold (both as interval counts and as elapsed time using \code{dt}) and final abundance, each with a Monte Carlo standard error or interval. \code{summarise_trajectory()} gives the same quantities by interval. \code{summarise_accounting()} reconciles every interval by cohort.)",
    details = r"(Proportions carry a binomial Monte Carlo standard error and a 95 percent Wilson interval. The restricted mean time to threshold counts runs that never cross as reaching the horizon.

For backwards compatibility, \code{summarise_trajectory()} labels the integer interval index \code{year} and \code{summarise_pva()} reports interval counts in \code{horizon} and \code{time_to_threshold_*}. Index \code{0} is the initial census (\code{elapsed = 0}); an interval census taken during zero-based interval \code{t} is indexed at \code{t + 1} and reported at the interval endpoint \code{elapsed = (t + 1) * dt}, regardless of where inside the interval the census process runs. When \code{dt} is known (automatically for a \code{pva_run}, or supplied explicitly for a bare census table), \code{summarise_trajectory()} adds \code{dt} and \code{elapsed}, and \code{summarise_pva()} adds \code{dt}, \code{horizon_elapsed} and \code{elapsed_to_threshold_*} (mean, median, restricted mean and restricted MCSE). Both risk functions apply the same initial-census and process selection. Passing the whole run checks every scheduled run and interval, including extinct replicates. A bare census table only identifies runs and times present in that table.

\code{summarise_accounting()} checks each process against the preceding receipt and the running stocks of residents, newborns and introductions. It reports losses by cohort, the expected final stock and the residual (observed minus expected). An interval reconciles only if the receipts join, stocks stay non-negative and each recorded stock agrees with the flows.

\code{summarise_trajectory()} requires finite recorded abundances and accepts a missing metric only alongside \code{n_alive = 0}. Each interval reports \code{n_observed} values, their 5th, 25th, 50th, 75th and 95th percentiles, and \code{n_extant} runs with positive abundance (unknown when abundance was not recorded). Cumulative risk counts observed threshold crossings among all runs, including crossings before rescue. \code{summarise_pva()} requires a finite value for every run and interval. For the selected metric, \code{ema} is the mean of replicate minima across the evaluated censuses. The final two columns are \code{ema} and \code{ema_mcse}. The latter is the sample standard deviation of the minima divided by the square root of the replicate count (undefined for a single replicate).)",
    value = r"(\code{summarise_pva()} returns a one-row data frame, \code{summarise_trajectory()} one row per evaluated census interval, and \code{summarise_accounting()} one row per run and interval with a logical \code{reconciled}.)",
    examples = r"(scenario <- scenario_spec(
  name = "small_population", n_runs = 60, n_steps = 12, seed = 11,
  init_fun = function() pva_population(sex = rep(c("F", "M"), 5), age = 1),
  processes = list(
    survival_process(0.75),
    age_process(),
    reproduction_process(
      breeding_probability = 0.5, litter_size = litter_poisson(1.1),
      offspring_sex = offspring_sex_bernoulli(0.5)
    ),
    census_process()
  ),
  initial_census = census_process()
)
run <- run_scenario(scenario)
summarise_pva(run, threshold = 5)[, c("p_ever_below", "p_ever_below_lower",
                                      "p_ever_below_upper", "final_median")]
tail(summarise_trajectory(run, threshold = 5)[, c("year", "median", "q05", "q95",
                                                  "p_ever_below")], 3)
all(summarise_accounting(run)$reconciled))"
  ),
  run_pva_ensemble = list(
    title = "Run a designed ensemble of scenarios",
    functions = "run_pva_ensemble",
    arguments = list(
      design = "Data frame with one row per ensemble member, for example the cross of structural variants, parameter draws and management options.",
      build = r"(What each design row builds. A \code{\link{pva_model}()}: every design column that names a model parameter overrides it for that row. A named list of models: the design column \code{model} selects one per row, for structural comparisons. Or a function of one design row (a named list) returning a list with \code{init_fun}, \code{processes} and \code{n_steps}, and optionally \code{initial_census}, \code{dt} and \code{keep}.)",
      n_runs = "Number of inner Monte Carlo replicates per member.",
      summarise = r"(Function of \code{(result, row)} returning a data frame of summaries for one member. The default is \code{\link{summarise_pva}()}.)",
      seed = "Root seed from which member seeds are derived.",
      seed_by = r"(\code{NULL} gives every row its own seed. \code{TRUE} pairs all rows on one seed (common random numbers). Design column names define blocks that share a seed, for example the structural and parametric columns when management options should be compared on paired streams within each block.)",
      cache_dir = "Optional directory for resumable member summaries.",
      cache_key = "Optional revision string for model inputs read from external files or resolved dynamically."
    ),
    description = "Separates the outer design (structure, parameters, management) from the inner Monte Carlo replicates. For an authored model, the coordinator compiles each design row once and passes the scenario to the worker. A function builder runs on the worker. Each worker returns the member summary.",
    details = r"(The builder and summary draw on a reproducible member substream. Cache entries record callback code and statically referenced inputs, package and R versions, the row, member seed, full RNG specification (including the binomial generator when available), replicate count, validation mode and cache key. Member seeds are a deterministic function of \code{seed} and the design order, so the ensemble is reproducible and independent of the number of workers and of the backend.

With a model as \code{build}, a design cell that is \code{NA} leaves the parameter at its base value, declared parameters take precedence over descriptive columns (\code{label} and \code{scenario}) and may also appear in \code{seed_by}. A named list of structural models reserves \code{model} for selection. Any other column that is not a parameter is an error, as is an override that cannot change the row's model (see \code{\link{compile_scenario}()}). Every row is compiled and validated before a seed is drawn or a worker started, and each cache entry records its own selected model's parameters, rate tables and steps. Editing one structure recomputes its members.

A shared seed gives the rows the same replicate streams at the start of every run. Environmental draws and demography share one stream, so rows whose trajectories diverge then consume it differently: pairing removes between-row seed noise but does not hold the environmental sequence fixed.)",
    value = r"(A data frame of class \code{pva_ensemble}: the design rows, \code{member}, \code{member_seed} and the summary columns. Any summary column whose name collides with a design or metadata column is prefixed with \code{summary.} (and colliding metadata columns with \code{ensemble.}) so column names stay unique and design provenance is preserved. Provenance is attached as an attribute. \code{\link[=plot.pva_ensemble]{plot()}} contrasts the members.)",
    examples = r"(design <- expand.grid(survival = c(0.7, 0.9), harvest = c(0, 2))
build <- function(row) {
  list(
    n_steps = 10,
    init_fun = function() pva_population(sex = rep(c("F", "M"), 10), age = 1),
    processes = list(
      survival_process(row$survival),
      removal_process(count = row$harvest),
      census_process()
    )
  )
}
run_pva_ensemble(design, build, n_runs = 40, seed = 7,
  summarise = function(result, row) summarise_pva(result, threshold = 5)
)[, c("survival", "harvest", "p_ever_below", "p_ever_below_mcse")])"
  ),
  age_sex_rate = list(
    title = "Vital rates from age-by-sex tables",
    functions = c("validate_age_sex_table", "age_sex_rate"),
    arguments = list(
      table = r"(Data frame with \code{sex}, the value column and the age classes, given either as \code{age_min} and \code{age_max} (which may be \code{Inf}) or as one \code{age} column holding whole ages, ranges such as \code{"2-4"} or an open class such as \code{"5+"}. \code{sex} is \code{"F"}, \code{"M"} or \code{"All"} for a class shared by both sexes.)",
      by = r"(Optional names of further table columns that stratify the rates, for example \code{"patch_id"} or a stage field. Each must also be a population field; an individual's rate is looked up within its own stratum.)",
      value = "Name of the column holding the rate.",
      missing_sex = r"(When a living individual's sex has no rows in the table, \code{"error"} (the default) raises an error and \code{"zero"} returns zero for that individual. Use \code{"zero"} for a female-only fecundity table when males should receive zero.)"
    ),
    description = r"(\code{age_sex_rate()} compiles a table into a vectorised rate function for \code{\link{survival_process}()} or \code{\link{reproduction_process}()}. An uncovered age for a represented sex raises an error in either mode.)",
    details = r"(Age classes must not overlap within a sex (and stratum). A gap between classes is found when an individual of that age is looked up; a \code{\link{pva_model}()} that uses the table through \code{rate()} rejects gaps, a missing sex and uncovered starting or newborn ages when it is compiled, before any replicate runs.)",
    value = paste0(
      r"(\code{validate_age_sex_table()} returns the table invisibly. \code{age_sex_rate()} returns a function of )",
      callback, "."
    ),
    examples = r"(rates <- data.frame(
  age_min = c(0, 1, 0), age_max = c(0, Inf, Inf),
  sex = c("F", "F", "M"), p_surv = c(0.5, 0.9, 0.8)
)
survival <- age_sex_rate(rates, "p_surv")
survival(pva_population(sex = c("F", "F", "M"), age = c(0, 5, 2)), NULL, NULL, NULL)

# the same idea in the shorthand an ecologist would type into a spreadsheet
shorthand <- data.frame(age = c("0", "1-2", "3+"), sex = "All", p_surv = c(0.5, 0.8, 0.9))
age_sex_rate(shorthand, "p_surv")(pva_population(sex = c("F", "M"), age = c(2, 7)),
                                  NULL, NULL, NULL))"
  ),
  spatial = list(
    title = "Movement among discrete patches",
    functions = c("patch_counts", "dispersal_process", "markov_dispersal_process"),
    arguments = list(
      pop = "A columnar population.",
      patches = "Vector of the declared patch identifiers.",
      destination = r"(Function of \code{(rows, pop, state, context, params)} returning one declared patch per selected individual.)",
      count = r"(Optional target number to move or a count function of \code{(state, context, params)}. Positive weights govern successive selection without replacement.)",
      transition = "Square row-stochastic matrix whose row and column names are the patch identifiers.",
      field = "Population field holding each individual's patch."
    ),
    description = r"(\code{dispersal_process()} moves eligible individuals to modeller-chosen patches; \code{markov_dispersal_process()} draws each destination from a transition matrix. The \code{dispersal} event counts movers. Each \code{patch_transition} row reports one realised origin, destination and count, including selected individuals assigned their original patch. For a count target, \code{dispersal + dispersal_shortfall} equals the requested count. A selected animal assigned its current patch contributes one to the shortfall. Unselected animals stay in place. \code{patch_counts()} tabulates abundance by patch for patch-specific density feedback.)",
    details = r"(\code{markov_dispersal_process()} validates and fixes its transition matrix when the process is constructed (and \code{\link{step_dispersal}(transition = )} folds a formula against model parameters at compile time). When movement probabilities vary by interval or depend on environmental globals during a run, store the current matrix in \code{state$globals} via \code{\link{environment_process}()} or \code{\link{step_environment}()} and pass a \code{destination} callback to \code{dispersal_process(destination = ..., patches = ..., requires = "globals.<name>")} or, in an authored model, \code{\link{step_dispersal}(destination = ..., patches = ..., requires = "globals.<name>", uses = character())} when the callback does not read \code{params}. This preserves native \code{dispersal} and \code{patch_transition} event accounting.)",
    value = r"(The constructors return a \code{pva_process}; \code{patch_counts()} returns a named integer vector.)",
    examples = r"(transition <- matrix(c(0.9, 0.1, 0.2, 0.8), 2, byrow = TRUE,
                     dimnames = list(c("north", "south"), c("north", "south")))
state <- pva_state(pva_population(sex = rep(c("F", "M"), 10), age = 2, patch_id = "north"))
set.seed(4)
moved <- execute_processes(state, list(markov_dispersal_process(transition)))
patch_counts(moved$state$population, c("north", "south")))"
  ),
  markers = list(
    title = "Neutral-locus gene drop and genetic census metrics",
    functions = c("summarise_markers", "marker_founder_shares", "genetic_metrics"),
    arguments = list(),
    description = r"(\code{pva_state(n_loci = L)} drops \eqn{L} unlinked neutral loci through the simulated pedigree. \code{summarise_markers()} reports heterozygosity, allelic richness and the retention of the starting population's alleles; \code{marker_founder_shares()} reports the share of the living gene pool that descends from each source individual; \code{genetic_metrics()} supplies both pedigree and marker metrics to \code{\link{census_process}()}.)",
    details = r"(Every initial individual without recorded parents carries two unique alleles at every locus. An offspring inherits, independently at each locus, one of its mother's two copies and one of its father's two. An unknown parent contributes one new allele. Introductions must have two unknown parents and bring two novel alleles. A birth with only an unrecorded sire brings one. A parent lost earlier in the same interval or a sire retained through \code{pva_state(mate_field = )} still transmits its alleles. The alleles issued to the initial population are the \emph{native} alleles.

Member builders, initial gene drops and subsequent segregation in each replicate use distinct L'Ecuyer substreams. When \code{init_fun} returns a prebuilt family, replicates share its initial genotypes and draw offspring independently. Repeated direct \code{pva_state(n_loci = )} calls from the same caller RNG position draw the same initial gene drop because state construction does not advance the caller's stream. Enabling neutral loci therefore leaves every demographic outcome of a seeded run unchanged, and with \code{n_loci = 0} nothing is stored or drawn. The genotypes are engine-owned: a process cannot change them. A supplied starting \code{kinship} matrix is accepted together with \code{n_loci > 0} only if recorded initial parentage reproduces it, because unique founder alleles would otherwise contradict the stated relationships.

The metrics are: \code{observed_heterozygosity}, the proportion of living individual-locus genotypes with two different alleles; \code{expected_heterozygosity}, \eqn{1 - \frac{1}{L}\sum_{l,a} p_{l,a}^2} with \eqn{p} the allele frequencies among the living (no small-sample correction); \code{allelic_richness}, the mean number of distinct alleles per locus; \code{allelic_retention}, the mean proportion of native alleles still present, which later introductions cannot raise; and \code{native_share}, the proportion of living gene copies that are native. Conditional on the pedigree, expected heterozygosity has mean \eqn{1 - \bar{K}} and observed heterozygosity mean \eqn{1 - \bar{F}} when the founders are unrelated. At extinction richness is zero. Retention is zero when the initial population contributed alleles and otherwise undefined. Heterozygosity, native share and founder genome equivalents are undefined (\code{NA}).

\code{genetic_metrics()} returns \code{n_alive}, then, with \code{pedigree = TRUE}, \code{mean_inbreeding}, \code{mean_kinship}, \code{gene_diversity} and \code{founder_genome_equivalents}, then the five marker metrics when \code{n_loci > 0}.)",
    value = r"(\code{summarise_markers()} returns a one-row data frame. \code{marker_founder_shares()} returns one row per source individual with its \code{id}, whether its alleles are \code{native}, and its \code{share}; every native source is listed, including those whose alleles are lost. \code{genetic_metrics()} returns a function for the \code{metrics} argument of \code{census_process()}.)",
    examples = r"(scenario <- scenario_spec(
  name = "gene_drop", n_runs = 20, n_steps = 10, seed = 5,
  init_fun = function() {
    pva_state(pva_population(sex = rep(c("F", "M"), 4), age = 2),
              pedigree = TRUE, n_loci = 20)
  },
  processes = list(
    survival_process(0.8),
    age_process(),
    reproduction_process(
      breeding_probability = function(pop, state, context, params) as.numeric(pop$age >= 2),
      litter_size = litter_poisson(1.5),
      offspring_sex = offspring_sex_bernoulli(0.5),
      mate = mate_min_kinship(function(pop, state, context, params) pop$age >= 2),
      requires = "population.age"
    ),
    census_process(genetic_metrics())
  ),
  initial_census = census_process(genetic_metrics())
)
run <- run_scenario(scenario, keep = c("census", "state"))
summarise_trajectory(run, metric = "expected_heterozygosity")[
  c(1, 11), c("year", "n_observed", "mean", "q05", "q95")]
summarise_markers(run$states[[1]])
head(marker_founder_shares(run$states[[1]]), 3))"
  ),
  plot.pva_run = list(
    title = "Diagnostic plots of runs and ensembles",
    functions = character(),
    methods = c("plot.pva_run", "plot.pva_ensemble"),
    arguments = list(
      x = r"(A \code{pva_run} from \code{\link{run_scenario}}, or a \code{pva_ensemble} from \code{\link{run_pva_ensemble}}.)",
      type = r"(The view to draw. \code{"trajectory"} shows central 50 and 90 percent ribbons with the median and sample replicates, \code{"risk"} shows cumulative first-crossing probability and its Wilson interval as steps or \code{"accounting"} (mean entries and losses per interval against the net change).)",
      add = r"(Draw this run in the current panel using its existing axes and limits.)",
      time_axis = r"(Horizontal time scale for \code{plot.pva_run()}: \code{"auto"} (default) plots elapsed time using \code{x$scenario$dt} when present and falls back to interval indices otherwise; \code{"elapsed"} requires \code{x$scenario$dt}; \code{"interval"} plots integer interval counts. Override the default axis title (\code{"Elapsed time"} or \code{"Interval"}) through \code{xlab}.)",
      runs = "Number of individual replicate trajectories to overlay (the first ones, so no random numbers are drawn).",
      y = "Name of the numeric summary column to contrast among ensemble members.",
      by = "Design columns that label the members. The default uses every design column.",
      `...` = r"(Further arguments for \code{\link[graphics]{plot.default}}, such as \code{main}, \code{ylim} or \code{log}.)"
    ),
    description = r"(Base-graphics views of a run or an ensemble. Each view draws one exported summary and returns it, so the numbers behind a figure are always available.)",
    details = r"(The trajectory and risk views plot \code{\link{summarise_trajectory}()}. A metric that is missing for extinct replicates is summarised over the extant ones. The accounting view plots \code{\link{summarise_accounting}()}: births and introductions above zero, deaths and removals below, the mean net change as points, and a cross on any interval in which a replicate fails to reconcile.

By default (\code{time_axis = "auto"}), \code{plot.pva_run()} plots interval endpoints on the elapsed-time scale \code{year * dt} (and scales accounting bar widths to \code{0.8 * dt}), with the neutral default label \code{"Elapsed time"} so sub-annual models (such as \code{dt = 1/12}) display elapsed time rather than raw interval counts labeled as years. Use \code{time_axis = "interval"} for integer interval indices, or pass \code{xlab = "Years"} (or another unit) via \code{\dots}.

\code{plot.pva_ensemble()} shows one point per ensemble row with an interval: \code{<y>_lower} and \code{<y>_upper} when the summary has them (as the proportions of \code{\link{summarise_pva}()} do), otherwise 1.96 Monte Carlo standard errors from \code{<y>_mcse}.

The methods preserve styling, respect the current layout and leave the plotted coordinates active for \code{abline()}, \code{lines()} or \code{legend()}. Use \code{plot(other_run, add = TRUE)} to overlay a second run. Plotting draws no random numbers.)",
    value = r"(Invisibly, the plotted table: \code{summarise_trajectory()} for the trajectory and risk views, \code{summarise_accounting()} for the accounting view, and for an ensemble a data frame with \code{label}, \code{estimate}, \code{lower} and \code{upper}.)",
    examples = r"(scenario <- scenario_spec(
  name = "decline", n_runs = 60, n_steps = 15, seed = 42,
  init_fun = function() pva_population(sex = rep(c("F", "M"), 8), age = 1),
  processes = list(survival_process(0.85), age_process(), census_process()),
  initial_census = census_process()
)
run <- run_scenario(scenario)
plot(run, threshold = 4)
risk <- plot(run, type = "risk", threshold = 4)
tail(risk[, c("year", "p_ever_below", "p_ever_below_lower", "p_ever_below_upper")], 2)
plot(run, type = "accounting")

design <- data.frame(survival = c(0.75, 0.85, 0.95))
build <- function(row) {
  list(n_steps = 15,
       init_fun = function() pva_population(sex = rep(c("F", "M"), 8), age = 1),
       processes = list(survival_process(row$survival), census_process()))
}
ensemble <- run_pva_ensemble(design, build, n_runs = 60, seed = 7,
  summarise = function(result, row) summarise_pva(result, threshold = 4))
plot(ensemble))"
  ),
  lifecycle = list(
    title = "Inspect and diagram a model lifecycle",
    functions = c("describe_lifecycle", "format_lifecycle"),
    methods = c("plot.pva_scenario", "plot.pva_model", "plot.pva_lifecycle"),
    arguments = list(
      x = r"(A \code{\link{pva_model}()}, a \code{pva_scenario} from \code{\link{scenario_spec}()} or \code{\link{compile_scenario}()}, a \code{pva_run} from \code{\link{run_scenario}()}, a \code{pva_lifecycle} from \code{describe_lifecycle()}, or an ordered list of \code{\link{pva_process}()} objects.)",
      state = r"(Optional \code{\link{pva_state}()} object used to annotate the summary and diagram with starting abundance, pedigree tracking, neutral loci and \code{mate_field} without invoking \code{init_fun()}.)",
      format = r"(Output format for \code{format_lifecycle()}: \code{"text"} for a console summary, \code{"mermaid"} for a Mermaid flowchart or \code{"dot"} for Graphviz DOT.)",
      show_flows = r"(Whether to draw dashed inter-process data-flow arcs inferred from declared \code{writes} and \code{requires} fields. \code{TRUE} (the default) suppresses broadcast \code{population.age} fans when three or more steps read age; use \code{"all"} to draw every arc or \code{FALSE} to omit arcs.)",
      main = r"(Optional title for the lifecycle diagram.)",
      `...` = r"(Reserved for future graphical extensions.)"
    ),
    description = r"(Translate any OpenPVA process list, scenario or run into an ordered audit table, a base-graphics node-and-edge lifecycle flow diagram or a Mermaid/Graphviz specification. Inspection draws no random numbers.)",
    details = r"(\code{describe_lifecycle()} classifies each process into an ecological role (\code{environment}, \code{demography}, \code{spatial}, \code{management}, \code{survey}, \code{census} or \code{custom}) and infers inter-process data flows from declared \code{writes} and \code{requires} paths. A field required before it is written later in the same interval is recorded as a \code{carryover} dependency for the next interval. A role stored on a process is used as given. \code{pva_process(role = )} sets one explicitly. A built-in constructor stores the role its process name and declared effects indicate, so a \code{survival_process()} named \code{"autumn_harvest"} is shown under management as in earlier versions, and falls back to the constructor's own role when they indicate none. A process with no stored role is classified from its name and declared effects each time it is inspected.

A \code{pva_model} is compiled with its base parameters and described with its own initial state. For a model, or a scenario or run compiled from one, the result also carries an \code{"authoring"} attribute with each step's formulas and the parameter values bound into them, and the text summary lists them under "Authored steps". Mermaid, DOT and diagram output are the same for authored and hand-written lifecycles.

\code{plot.pva_scenario()} and \code{plot.pva_lifecycle()} render a pure-base-R node-and-edge flow diagram: a single left-to-right row for up to five interval processes, or a two-row clockwise cycle for six or more processes, with dashed data-flow arcs and an interval-return loop.

\code{format_lifecycle()} returns a single character string ready to paste into Markdown/Quarto (\code{"mermaid"}), Graphviz (\code{"dot"}) or plain-text reports (\code{"text"}).)",
    value = r"(\code{describe_lifecycle()} returns a data frame of class \code{pva_lifecycle} with one row per ordered step and \code{"edges"} and \code{"metadata"} attributes. \code{format_lifecycle()} returns a length-one character string. The \code{plot()} methods return the \code{pva_lifecycle} object invisibly.)",
    examples = r"(scenario <- scenario_spec(
  name = "island-adaptive", n_runs = 50, n_steps = 20, seed = 1,
  init_fun = function() pva_population(sex = rep(c("F", "M"), 8), age = 2),
  processes = list(
    environment_process(list(env = env_ar1(sd = 0.3, phi = 0.4))),
    survival_process(
      function(pop, state, context, params) shift_logit(0.85, state$globals$env),
      requires = "globals.env"
    ),
    age_process(),
    survey_process(0.7, field = "obs"),
    introduction_process(
      count = survey_quota(function(obs, state, context, params) as.integer(obs$count < 10L),
                           field = "obs", on_skip = 0L),
      fields = function(n, state, context, params) list(sex = rep("F", n), age = rep(2L, n))
    ),
    census_process()
  ),
  initial_census = census_process()
)
lc <- describe_lifecycle(scenario)
lc
plot(scenario)
cat(format_lifecycle(scenario, "mermaid"), "\n"))"
  ),
  pva_model = list(
    title = "Author a model from separated inputs",
    functions = c("pva_model", "cohort_population", "compile_scenario"),
    arguments = list(
      params = r"(Model parameters: a named list, or a parameter table (data frame, for example from \code{read.csv()}) with a \code{parameter} (or \code{name}) column, a \code{value} column and any further evidence columns such as \code{unit}, \code{source} or \code{notes}, which are kept for \code{\link{describe_parameters}()}. Values in a text column are read as numbers, \code{TRUE}/\code{FALSE} or text, one parameter per row. Set \code{type = "character"} to preserve a code such as \code{"001"} when the input value is text. A list may also hold vectors and matrices.)",
      rates = r"(Vital-rate table for \code{rate("<column>")} lookups in formulas, in any layout \code{\link{age_sex_rate}()} accepts, or a named list of such tables.)",
      init = r"(The initial population: a cohort-count table as for \code{cohort_population()}; a founder table with one row per individual (\code{sex}, \code{age} and optionally \code{mother_id}, \code{father_id} and custom fields); a \code{\link{pva_population}()}; or a function of no arguments returning one of these.)",
      n_steps = "Number of intervals to simulate.",
      fields = r"(Named list of default values for custom individual fields, for example \code{list(mate_id = NA_integer_)}. Each default is added to the initial population when absent, given to newborns by \code{\link{step_reproduction}()} and to released animals by \code{\link{step_introduce}()}, unless a step sets or inherits the field itself. A default needs an explicit type: write \code{NA_integer_}, not \code{NA}.)",
      globals = "Named list of starting values for shared globals that a step reads before any step has written them.",
      name = "Model name, used as the default scenario name.",
      dt = "Duration of one interval.",
      pedigree = r"(Whether the engine tracks exact pedigree inbreeding; see \code{\link{pva_state}()}.)",
      n_loci = "Number of unlinked neutral loci dropped through the pedigree.",
      mate_field = r"(Optional custom field in which females keep a sire across intervals; see \code{\link{pva_state}()}.)",
      initial_census = r"(\code{TRUE} takes a year-zero census with the model's last \code{\link{step_census}()} (none if the model has no census), \code{FALSE} takes none, and a step name selects that census.)",
      counts = r"(Cohort-count table with an \code{age} column and either \code{sex} and \code{n}, or \code{females} and \code{males}. Any further column, such as \code{patch_id}, becomes a population field with that row's value. Individuals are created in row order; the \code{females}/\code{males} layout lists all females before all males.)",
      `...` = r"(Further fields given to every individual, as in \code{\link{pva_population}()}.)",
      model = r"(A \code{pva_model}.)",
      overrides = "Named list of parameter values that replace the model's base values for this scenario.",
      n_runs = "Number of replicate runs.",
      seed = r"(Optional root seed, as in \code{\link{scenario_spec}()}.)",
      validation = r"(Default execution mode for \code{\link{run_scenario}()}. Choose \code{"strict"} for complete transition checks or \code{"fast"} for a previously validated model. Both modes check the compiled process list against the initial state. An explicit mode in \code{run_scenario()} overrides this default.)"
    ),
    description = r"(\code{pva_model()} holds a model's inputs apart from its lifecycle: parameters, vital-rate tables, the initial population and the custom individual fields. Steps are then added in order with the \code{\link[=lifecycle_steps]{step_*()}} functions, usually in a pipe. \code{compile_scenario()} turns the model into an ordinary \code{pva_scenario}, built from the same constructors a hand-written model uses, for \code{\link{run_scenario}()}.)",
    details = r"(A \code{pva_model} is a plain value. Adding a step returns a new model; nothing is registered or stored elsewhere, and a stored formula keeps only its expression, never the environment it was written in.

Compilation resolves every formula once against the model's parameters, population fields, globals, the context values \code{time}, \code{dt}, \code{n_steps} and \code{N}, and its \code{rate()} tables, and rewrites it into an ordinary closure with the parameter values written in (see \code{\link{lifecycle_steps}}). The closure is bound to the package namespace or a locked child environment holding its rate lookups, so it runs as fast as the hand-written equivalent and travels unchanged to fork and socket workers. The required fields of every process are derived from what its formulas read.

Compilation fails, before any random number is drawn, on: a symbol that is not in the vocabulary; a name used for two things (say a parameter and a population field); a function outside the pure-function list, an assignment or a random draw in a formula; a rate table with overlapping or missing age classes in a sex or stratum, no open terminal age class for a sex and its fixed strata when ageing is enabled, or a probability outside [0, 1]; a step that reads a global written only by a disabled step, or a survey quota placed before its survey; an unknown override; and an override that cannot affect the scenario because only disabled steps use that parameter. The message names the step and the offending symbol or value. A base parameter that no step uses is not an error; \code{\link{describe_parameters}()} lists it as unused.

\code{cohort_population()} is the population builder \code{pva_model()} applies to a cohort table; use it directly with \code{\link{pva_state}()} in hand-written models.)",
    value = r"(\code{pva_model()} returns a \code{pva_model}. \code{cohort_population()} returns a population as \code{\link{pva_population}()} does. \code{compile_scenario()} returns a \code{pva_scenario} whose \code{authoring} element records each step's formulas and bound parameter values for \code{\link{describe_lifecycle}()}.)",
    seealso = r"(\code{\link{lifecycle_steps}} for the steps and the formula vocabulary, \code{\link{describe_model}()} for the audit, and \code{\link{run_pva_ensemble}()}, which accepts a model directly.)",
    examples = r"(parameters <- data.frame(
  parameter = c("capacity", "female_share", "releases", "release_size"),
  value = c("60", "0.5", "FALSE", "4"),
  source = c("habitat map", "assumed", "scenario", "scenario")
)
rates <- data.frame(
  age = c("0", "1", "2+"), sex = "All",
  p_surv = c(0.55, 0.80, 0.88), p_breed = c(0, 0.5, 0.9), litter = c(0, 1.2, 1.6)
)
cohorts <- data.frame(age = 0:2, females = c(6, 4, 8), males = c(6, 4, 7))

model <- pva_model(parameters, rates, cohorts, n_steps = 15, name = "island") |>
  step_survival(~ rate("p_surv") * ceiling_density_multiplier(N, capacity)) |>
  step_age() |>
  step_reproduction(~ rate("p_breed"), litter_poisson(~ rate("litter")),
                    offspring_sex_bernoulli(~ female_share),
                    mate = mate_random(~ age >= 1)) |>
  step_introduce(~ release_size, fields = list(sex = c("F", "M"), age = 1L),
                 name = "release", when = 0:4, enabled = ~ releases) |>
  step_census()
model

result <- run_scenario(compile_scenario(model, n_runs = 20, seed = 1))
summarise_pva(result, threshold = 10)[c("p_ever_below", "final_mean")]

# the same model with the release step switched on, paired on one seed
run_pva_ensemble(data.frame(releases = c(FALSE, TRUE)), model, n_runs = 20,
                 seed = 1, seed_by = TRUE)[c("releases", "final_mean", "ema")])"
  ),
  lifecycle_steps = list(
    title = "Lifecycle steps for an authored model",
    functions = c(
      "step_environment", "step_catastrophe", "step_survival", "step_age", "step_pairing",
      "step_mating", "step_reproduction", "step_dispersal", "step_survey", "step_remove",
      "step_ceiling", "step_introduce", "step_assign", "step_census", "step_process"
    ),
    arguments = list(
      model = r"(A \code{\link{pva_model}()}.)",
      `...` = r"(Named environment variables, drawn in the order given. Each is \code{\link{env_ar1}()}, \code{\link{env_trend}()}, a formula giving the variable's value for the interval, or a function of \code{(state, context, params)}. A formula may read variables listed before it.)",
      when = r"(When the step runs: every interval (\code{TRUE}), the listed zero-based intervals, a formula such as \code{~ time \%\% 2 == 0} or \code{~ release_years}, or a function of \code{(state, context, params)}. On a skipped interval, a survey emits \code{survey_skip} and clears its observation, and a catastrophe sets its flag to \code{FALSE}. Other skipped steps leave the state unchanged.)",
      enabled = r"(Whether the step is part of the compiled lifecycle: \code{TRUE}, \code{FALSE}, or a formula naming a flag parameter, such as \code{~ releases}, so a scenario can switch the step by overriding that parameter.)",
      requires = r"(Additional state paths read by any R function supplied to the step. Fields and globals read by formulas are declared automatically.)",
      uses = r"(With the default \code{NULL}, the compiler traces direct reads such as \code{params$capacity} and \code{params[["capacity"]]}. If an enabled callback or factory reads or forwards \code{params} indirectly, declare the names it reads. Use \code{character()} if it forwards the list unread. Such callbacks receive the full parameter list with overrides applied. The declared and directly traced names determine which overrides are accepted and which uses appear in the audit.)",
      probability = "Per-individual probability: of surviving the interval, of removal or assignment, or (for a catastrophe) the chance that the event occurs in an interval.",
      mortality = "Probability that an eligible individual dies when the catastrophe occurs.",
      eligible = "Condition selecting the individuals the step applies to. Omit it to apply the step to every living individual.",
      cause = r"(Label stored with the step's accounting events, for example \code{"harvest"}.)",
      global = "Name of the global that records whether the catastrophe occurred.",
      stage = r"(\code{NULL} for ordinary survival. \code{"pre"} or \code{"post"} splits one interval's survival around a mid-interval event, as \code{\link{staged_survival_process}()} does.)",
      post_share = "For a staged step, the share of the interval's mortality that falls after the mid-interval event.",
      field = r"(The population field or global the step uses: the mate field for pairing and mating, the patch field for dispersal, the field to set for \code{step_assign()}, the global holding the survey record, or the temporary global shared by staged survival steps.)",
      increment = "Whole number of age units added.",
      capacity = "Maximum number of pairs for pairing, or of eligible individuals for a ceiling.",
      priority = r"(How pairs form; see \code{\link{pairing_process}()}.)",
      max_kinship = "Largest admissible kinship within a pair.",
      by = "Optional population field; partners must share its value.",
      male_capacity = "Maximum number of females one male can sire in the step.",
      weights = "Relative weight of each individual for weighted selection; zero excludes it.",
      clear = r"(Whether mating first clears every recorded mate; see \code{\link{mating_process}()}.)",
      breeding_probability = "Probability that a female breeds.",
      litter_size = r"(A litter helper such as \code{\link{litter_poisson}()}, \code{\link{litter_binomial}()} or \code{\link{litter_categorical}()}.)",
      offspring_sex = r"(An offspring-sex helper such as \code{\link{offspring_sex_bernoulli}()}. Required: no sex ratio is assumed.)",
      mate = r"(Optional mate helper: \code{\link{mate_random}()}, \code{\link{mate_min_kinship}()} or \code{\link{mate_from_field}()}.)",
      require_mate = "Whether a female needs a mate to breed.",
      newborn_fields = r"(Named list of newborn values for custom fields, overriding the model's \code{fields} defaults, or a function as for \code{\link{reproduction_process}()}.)",
      inherit = "Custom fields copied from each mother to her offspring.",
      transition = "Square matrix of movement probabilities with patch names on rows and columns, resolved at compile time; every eligible individual moves by its row.",
      destination = r"(Rule giving each individual's destination patch, as an alternative to a static transition matrix. Use a callback reading \code{state$globals} (with \code{requires} and \code{uses = character()}) when movement matrices vary during a run.)",
      patches = "Patch identifiers, needed with a destination rule.",
      count = "Number of individuals to move, remove, introduce or assign in the interval.",
      detection = "Per-individual detection probability.",
      select = "Condition choosing exactly which individuals to remove or assign.",
      order = r"(Take individuals at random (\code{"random"}) or by ascending identifier (\code{"id"}) when \code{count} is given.)",
      fields = r"(Named list with \code{sex}, \code{age} and any custom field of the introduced individuals; values are recycled over them. The model's \code{fields} defaults fill what the list omits. A function as for \code{\link{introduction_process}()} is also accepted.)",
      source = "Label stored with the introduction event.",
      value = "Value to assign: a constant, a formula evaluated for the selected individuals, or a function.",
      event = "Name of the event that counts assigned individuals.",
      role = r"(Optional lifecycle role for \code{step_assign()}: \code{NULL} (the default, retaining inferred role with \code{"management"} as the usual fallback) or one of the seven roles accepted by \code{\link{pva_process}()}, such as \code{"demography"} for biological hatching or maturation.)",
      metrics = r"(Census metrics: a named list of formulas, each giving one number or a condition to count (\code{list(n_alive = ~ N, adult_females = ~ sex == "F" & age >= 2)}); one formula returning a named vector; or a function as for \code{\link{census_process}()}. \code{NULL} reports \code{n_alive}, \code{n_female} and \code{n_male}.)",
      process = r"(Any \code{pva_process}: the output of an OpenPVA constructor or of \code{\link{pva_process}()}. A deterministic factory of one argument, \code{params}, returning a process is called once per enabled step with the scenario's bound parameters.)"
    ),
    description = r"(Each \code{step_*()} adds one step to the end of a \code{\link{pva_model}()} and returns the new model, so a lifecycle reads top to bottom in a pipe. Order is biology: survival before ageing is pre-ageing mortality, and a census observes whatever precedes it. Every step compiles to the OpenPVA constructor of the same purpose, and \code{step_process()} inserts any hand-written or native process at that exact position.)",
    details = r"(\strong{Values, formulas or functions.} Wherever a step takes a rate, condition, count or value you can give a constant, a one-sided formula, or an R function with the signature the underlying constructor documents. A formula is the closure-free form: \code{~ ifelse(age == 0, s_juvenile, s_adult)} instead of \code{function(pop, state, context, params) ifelse(pop$age == 0, params$s_juvenile, params$s_adult)}.

\strong{What a formula may contain.}
\itemize{
\item parameters declared in \code{pva_model(params = )};
\item population fields: \code{age}, \code{sex}, \code{id}, \code{mother_id}, \code{father_id}, \code{pedigree_F} (with a pedigree) and the model's custom fields such as \code{mate_id} or \code{patch_id};
\item globals written by an earlier step, such as an environment variable or a catastrophe flag, or given a starting value in \code{pva_model(globals = )};
\item \code{time} (the zero-based interval), \code{dt}, \code{n_steps} and \code{N} (the number of living individuals);
\item \code{rate("<column>")}, the age-and-sex lookup of that column of the model's rate table, with the options \code{table = }, \code{missing_sex = "zero"} and \code{by = } (see \code{\link{age_sex_rate}()});
\item arithmetic, comparison and logical operators, indexing with \code{[}, \code{if}/\code{ifelse}, and the pure functions \code{abs}, \code{sqrt}, \code{exp}, \code{log}, \code{floor}, \code{ceiling}, \code{round}, \code{min}, \code{max}, \code{pmin}, \code{pmax}, \code{sum}, \code{mean}, \code{prod}, \code{any}, \code{all}, \code{which}, \code{length}, \code{c}, \code{rep}, \code{is.na}, \code{\%in\%}, \code{match}, \code{unique}, \code{cumsum}, \code{as.numeric} and relatives, \code{plogis}, \code{qlogis}, \code{pnorm}, \code{qnorm}, \code{pbeta}, \code{qbeta} and \code{median};
\item the OpenPVA helpers \code{\link{shift_logit}()}, \code{\link{qbeta_norm}()}, \code{\link{inbreeding_multiplier}()}, \code{\link{ceiling_density_multiplier}()}, \code{\link{beverton_holt_multiplier}()}, \code{\link{ricker_multiplier}()}, \code{\link{sex_ratio_effective_size}()} and \code{patch_counts(patches)}, which counts the living population by patch.
}
Names must be unambiguous, so a parameter cannot share a name with a field, a global or one of the reserved words. Assignment, function definitions, random draws and anything with a side effect are rejected: write those as an R function or a \code{step_process()}.

Functions in the allowlist may be namespace-qualified, for example \code{stats::plogis()} and \code{OpenPVA::shift_logit()}. A per-individual formula is evaluated once per step for the whole living population. Logical probabilities contribute 0 or 1. A formula that reads only parameters is evaluated when the model is compiled and passed on as a constant.

\strong{Helpers inside steps.} \code{\link{env_ar1}()}, \code{\link{env_trend}()}, \code{\link{spatial_correlation}()}, the litter, offspring-sex and mate helpers and \code{\link{survey_quota}()} accept formulas for their own arguments when used in a step, for example \code{env_ar1(sd = ~ env_sd)}, \code{litter_poisson(~ rate("litter"))} or \code{mate_random(~ age >= maturity)}. They are then bound to the scenario's parameters at compile time. Inside \code{survey_quota()}, \code{observed} and \code{obs$count} give the survey count. The current observation also exposes \code{obs$visited}, \code{obs$ids} and \code{obs$time}.

\strong{Fields of new individuals.} Newborns and released animals receive the model's \code{fields} defaults for every custom field a step does not set or inherit. A custom field with no default and no value on the step is reported when the model is compiled.

\strong{Scheduling and switching.} \code{when} restricts a step to some intervals; \code{enabled} decides at compile time whether the step exists in a scenario at all. A step disabled through a flag parameter draws no random numbers and leaves no rows in the event or accounting tables.)",
    value = r"(The \code{pva_model} with the step appended.)",
    seealso = r"(\code{\link{pva_model}()}, \code{\link{compile_scenario}()} and \code{\link{describe_model}()}; the constructors each step compiles to, \code{\link{survival_process}()}, \code{\link{reproduction_process}()}, \code{\link{removal_process}()}, \code{\link{environment_process}()}, \code{\link{dispersal_process}()} and \code{\link{survey_process}()}.)",
    examples = r"(model <- pva_model(
  params = list(s_juvenile = 0.5, s_adult = 0.85, env_sd = 0.3, maturity = 2,
                detect = 0.7, trigger = 12, release = 4),
  init = data.frame(age = c(1, 3), sex = c("F", "M"), n = 8),
  n_steps = 10, pedigree = TRUE
) |>
  step_environment(weather = env_ar1(sd = ~ env_sd, phi = 0.4)) |>
  step_survival(~ shift_logit(ifelse(age == 0, s_juvenile, s_adult), weather) *
                  inbreeding_multiplier(pedigree_F, 3.14)) |>
  step_age() |>
  step_reproduction(~ 0.8 * (age >= maturity), litter_poisson(1.3),
                    offspring_sex_bernoulli(0.5),
                    mate = mate_min_kinship(~ age >= maturity)) |>
  step_survey(~ detect, when = ~ time %% 2 == 0, field = "count") |>
  step_introduce(
    survey_quota(~ if (observed < trigger) release else 0, field = "count", on_skip = 0),
    fields = list(sex = c("F", "M"), age = 2L), name = "release"
  ) |>
  step_process(pva_process(
    "tag_oldest", function(state, context, params) pva_result(state),
    requires = "population.age"
  )) |>
  step_census(list(n_alive = ~ N, breeders = ~ age >= maturity))

describe_lifecycle(model)
run <- run_scenario(compile_scenario(model, n_runs = 10, seed = 3))
all(summarise_accounting(run)$reconciled))"
  ),
  model_audit = list(
    title = "Audit an authored model and its parameters",
    functions = c("describe_model", "describe_parameters"),
    arguments = list(
      model = r"(A \code{\link{pva_model}()}.)",
      overrides = r"(Named list of parameter overrides to audit, as for \code{\link{compile_scenario}()}.)",
      life_table = r"(Optional list for a deterministic check of the authored rates with \code{\link{life_table_metrics}()}: \code{survival} and \code{fecundity} (daughters per female), each a numeric vector by age or a formula of parameters, \code{age} and \code{rate()}, evaluated for females of every age class; and optionally \code{timing}, \code{plus_group} and \code{max_age}.)"
    ),
    description = r"(\code{describe_model()} reports what a model will build before anything runs: the initial cohorts, custom fields, each step with its formulas and the parameter values bound into them, and the parameter table. \code{describe_parameters()} returns that table alone. Neither draws a random number.)",
    details = r"(The parameter table has one row per declared parameter: its \code{base} value, the effective \code{value} once \code{overrides} are applied, whether it is \code{overridden}, the steps that use it (\code{used_by}), a \code{status}, and the evidence columns of the parameter table the model was built from. The status is \code{"active"} when an enabled step or a step switch uses the parameter, \code{"inactive"} when only disabled steps do, and \code{"unused"} when nothing does. For indirect parameter reads in a callback or factory, supply the names in the step's \code{uses} argument. The \code{base} and \code{value} columns are lists. Use \code{[[i]]} to extract row \code{i} in its original type, including matrix dimensions and dimnames. Evidence columns that share a name with an audit column receive the prefix \code{evidence.}.

Unused base parameters are reported, not rejected, because a disabled step may legitimately leave a parameter idle. An \emph{override} of such a parameter is an error.)",
    value = r"(\code{describe_parameters()} returns a data frame. \code{describe_model()} returns a list of class \code{pva_model_audit} with \code{name}, \code{settings}, \code{n_initial}, \code{initial} (counts by sex and age), \code{fields}, \code{globals}, \code{steps} (one row per step, including disabled ones), \code{parameters}, \code{unused} and, when requested, \code{life_table}; printing it gives a readable report.)",
    seealso = r"(\code{\link{describe_lifecycle}()} and \code{plot()} for the process-level view of the same model.)",
    examples = r"(rates <- data.frame(age = c("0", "1", "2+"), sex = "All",
                    p_surv = c(0.5, 0.8, 0.9), p_breed = c(0, 0.6, 1), litter = c(0, 1.2, 2))
model <- pva_model(
  params = data.frame(parameter = c("capacity", "female_share", "spare"),
                      value = c(80, 0.5, 1), unit = c("animals", "proportion", "-")),
  rates = rates, init = data.frame(age = 0:2, females = c(4, 3, 6), males = c(4, 3, 5)),
  n_steps = 20
) |>
  step_survival(~ rate("p_surv") * ceiling_density_multiplier(N, capacity)) |>
  step_age() |>
  step_reproduction(~ rate("p_breed"), litter_poisson(~ rate("litter")),
                    offspring_sex_bernoulli(~ female_share)) |>
  step_census()

describe_parameters(model, overrides = list(capacity = 60))
describe_model(model, life_table = list(
  survival = ~ rate("p_surv"),
  fecundity = ~ rate("p_breed") * rate("litter") * female_share
)))"
  )
)
