# Neutral-locus gene drop. The engine owns state$markers, a list with
#   n_loci    number of unlinked neutral loci;
#   id        individuals with a stored genotype: the living, plus those lost
#             earlier in the current interval (a sire may die before birth);
#   alleles   integer matrix with one row per id; columns 1..L hold the
#             maternally inherited copy of each locus and L+1..2L the paternal;
#   source    for every allele label, the individual it entered with;
#   n_native  labels issued to the initial population (labels 1..n_native);
#   seed      state of a marker-only L'Ecuyer stream.
# Segregation draws come from that stream, so enabling markers never moves the
# demographic stream. With n_loci = 0 the slot is NULL and nothing here runs.
#
# Substreams of one L'Ecuyer stream, counted from its start: 0 demography,
# 1 ensemble builders, 2 initial gene drop in init_fun, 3 initial gene drop
# in a builder, 4 subsequent segregation in each replicate's own stream.

.marker_stream <- function(seed, ahead) {
  for (step in seq_len(ahead)) seed <- parallel::nextRNGSubStream(seed)
  seed
}

.with_marker_rng <- function(expr) {
  old <- .GlobalEnv$.Random.seed
  if (is.null(old)) {
    stats::runif(1L)
    initial <- .GlobalEnv$.Random.seed
    on.exit({
      # Restore the uniform generator R will use when no binding exists.
      assign(".Random.seed", initial, envir = .GlobalEnv)
      stats::runif(1L)
      rm(".Random.seed", envir = .GlobalEnv)
    })
  } else {
    on.exit(assign(".Random.seed", old, envir = .GlobalEnv))
  }
  expr
}

.marker_seed <- function() {
  seed <- .GlobalEnv$.Random.seed
  if (!is.null(seed) && seed[1L] %% 100L == 7L) return(.marker_stream(seed, 2L))
  .with_marker_rng({
    # Positive 31-bit words satisfy both CMRG moduli and seed each component.
    words <- as.integer(stats::runif(6L, 1, .Machine$integer.max))
    c(.GlobalEnv$.Random.seed[1L] %/% 100L * 100L + 7L, words)
  })
}

.marker_uniform <- function(seed, n) {
  .with_marker_rng({
    # Changing only the uniform kind preserves Box-Muller's cached normal,
    # which R keeps outside .Random.seed. Keep the stored stream portable.
    header <- seed[1L]
    seed[1L] <- .GlobalEnv$.Random.seed[1L] %/% 100L * 100L + 7L
    assign(".Random.seed", seed, envir = .GlobalEnv)
    u <- stats::runif(n)
    advanced <- .GlobalEnv$.Random.seed
    advanced[1L] <- header
    list(u = u, seed = advanced)
  })
}

.marker_init <- function(population, n_loci) {
  mother <- match(population$mother_id, population$id, 0L)
  father <- match(population$father_id, population$id, 0L)
  if (any(mother == 0L & !is.na(population$mother_id)) ||
      any(father == 0L & !is.na(population$father_id))) {
    .stop("neutral loci need every initial parent ID to identify an initial individual")
  }
  markers <- list(
    n_loci = n_loci, id = integer(), alleles = matrix(0L, 0L, 2L * n_loci),
    source = integer(), n_native = 0L, seed = .marker_seed()
  )
  done <- logical(length(population$id))
  while (!all(done)) {
    resolved <- c(TRUE, done)
    ready <- which(!done & resolved[mother + 1L] & resolved[father + 1L])
    if (!length(ready)) .stop("cyclic initial parentage")
    markers <- .marker_add(markers, population$id[ready],
                           population$mother_id[ready], population$father_id[ready])
    done[ready] <- TRUE
  }
  markers <- .marker_release(markers, population$id)
  markers$n_native <- length(markers$source)
  markers
}

# Each offspring copy is one of that parent's two copies, drawn independently
# per locus. An unknown parent contributes one new allele label.
.marker_add <- function(markers, ids, mother_id, father_id) {
  n <- length(ids)
  n_loci <- markers$n_loci
  new <- matrix(NA_integer_, n, 2L * n_loci)
  parents <- list(mother_id, father_id)
  for (side in 1:2) {
    unknown <- is.na(parents[[side]])
    parent <- match(parents[[side]], markers$id)
    if (anyNA(parent[!unknown])) {
      .stop("a parent has no stored genotype: parents must be living or lost in this interval")
    }
    value <- rep(NA_integer_, n * n_loci)
    if (!all(unknown)) {
      # One draw per known parent and locus, from the marker stream only.
      known <- parent[!unknown]
      draw <- .marker_uniform(markers$seed, length(known) * n_loci)
      markers$seed <- draw$seed
      column <- rep(seq_len(n_loci), each = length(known)) + n_loci * (draw$u >= 0.5)
      value[rep(!unknown, n_loci)] <- markers$alleles[cbind(rep(known, n_loci), column)]
    }
    if (any(unknown)) {
      issued <- length(markers$source)
      if (issued > .Machine$integer.max - sum(unknown)) {
        .stop("the allele label allocator would overflow")
      }
      markers$source <- c(markers$source, ids[unknown])
      value[rep(unknown, n_loci)] <- rep(issued + seq_len(sum(unknown)), n_loci)
    }
    new[, (side - 1L) * n_loci + seq_len(n_loci)] <- value
  }
  markers$id <- c(markers$id, ids)
  markers$alleles <- rbind(markers$alleles, new)
  markers
}

.marker_release <- function(markers, ids) {
  if (!identical(markers$id, ids)) {
    markers$alleles <- markers$alleles[match(ids, markers$id), , drop = FALSE]
    markers$id <- ids
  }
  markers
}

.marker_living <- function(state) {
  .marker_release(state$markers, state$population$id)$alleles
}

.valid_marker_seed <- function(seed) {
  if (!is.integer(seed) || !is.null(dim(seed)) || length(seed) != 7L ||
      !seed[1L] %in% c(7L + (0:5) * 100L, 10007L + (0:5) * 100L)) return(FALSE)
  # R stores the unsigned words as signed integers, including the NA bit pattern.
  words <- as.double(seed[-1L])
  words[is.na(words)] <- 2^31
  negative <- words < 0
  words[negative] <- words[negative] + 2^32
  first <- words[1:3]
  last <- words[4:6]
  all(first < 4294967087) && all(last < 4294944443) && any(first > 0) && any(last > 0)
}

.validate_markers <- function(markers, population, next_id, at_entry) {
  ids <- population$id
  if (!is.list(markers) || !.is_count(markers$n_loci, 1L) || !is.integer(markers$id) ||
      !is.null(dim(markers$id)) || anyNA(markers$id) || any(markers$id < 1L | markers$id >= next_id) ||
      is.unsorted(markers$id, strictly = TRUE) || anyNA(match(ids, markers$id)) ||
      (at_entry && !identical(ids, markers$id)) ||
      !is.matrix(markers$alleles) || !is.integer(markers$alleles) ||
      !all(dim(markers$alleles) == c(length(markers$id), 2 * markers$n_loci)) ||
      anyNA(markers$alleles) || any(markers$alleles < 1L | markers$alleles > length(markers$source)) ||
      !is.integer(markers$source) || !is.null(dim(markers$source)) || anyNA(markers$source) ||
      any(markers$source < 1L | markers$source >= next_id) ||
      anyDuplicated(markers$source[duplicated(markers$source)]) ||
      !.is_count(markers$n_native) || markers$n_native > length(markers$source) ||
      !.valid_marker_seed(markers$seed)) {
    .stop("invalid neutral-locus store")
  }
  native <- markers$n_native
  if (native && native < length(markers$source) &&
      max(markers$source[seq_len(native)]) >= min(markers$source[-seq_len(native)])) {
    .stop("invalid neutral-locus store: native and later sources overlap")
  }
  rows <- match(ids, markers$id)
  maternal <- is.na(population$mother_id)
  paternal <- is.na(population$father_id)
  issued <- tabulate(match(markers$source, ids, 0L), length(ids))
  if (any(issued != maternal + paternal) ||
      any(markers$source[markers$alleles[rows[maternal], 1L]] != ids[maternal]) ||
      any(markers$source[markers$alleles[rows[paternal], markers$n_loci + 1L]] != ids[paternal])) {
    .stop("invalid neutral-locus store: allele sources disagree with recorded parentage")
  }
  invisible(markers)
}

# A supplied founder kinship matrix is accepted with markers only when recorded
# parentage explains it; otherwise unique founder alleles would misstate it.
.check_explained_kinship <- function(population, kinship) {
  n <- length(population$id)
  .validate_kinship(kinship, n)
  implied <- .ancestry_matrix(.initial_ancestry(population), population$id)
  if (n && max(abs(implied - kinship)) > 1e-12) {
    .stop(
      "neutral loci need starting kinship explained by recorded parentage: ",
      "the supplied kinship matrix implies other founder relationships"
    )
  }
  invisible(TRUE)
}

.marker_metric_names <- c(
  "observed_heterozygosity", "expected_heterozygosity", "allelic_richness",
  "allelic_retention", "native_share"
)

.marker_summary <- function(alleles, n_loci, n_native) {
  n <- nrow(alleles)
  out <- stats::setNames(rep(NA_real_, 5L), .marker_metric_names)
  if (!n) {
    out["allelic_richness"] <- 0
    if (n_native > 0L) out["allelic_retention"] <- 0
    return(out)
  }
  loci <- seq_len(n_loci)
  span <- max(alleles) + 1
  key <- sort.int(as.vector(alleles) + span * rep(rep(loci - 1L, each = n), 2L))
  first <- c(TRUE, key[-1L] != key[-length(key)])
  count <- diff(c(which(first), length(key) + 1L))
  native <- key[first] %% span <= n_native
  copies <- 2 * n
  out[] <- c(
    mean(alleles[, loci] != alleles[, n_loci + loci]),
    1 - sum(count^2) / (n_loci * copies^2),
    length(count) / n_loci,
    if (n_native) sum(native) / (n_loci * n_native) else NA_real_,
    sum(count[native]) / (n_loci * copies)
  )
  out
}

.require_markers <- function(state) {
  state <- .validate_state(state)
  if (is.null(state$markers)) {
    .stop("neutral loci are not enabled for this state; use pva_state(n_loci = ...)")
  }
  state
}

summarise_markers <- function(state) {
  state <- .require_markers(state)
  markers <- state$markers
  cbind(
    data.frame(
      n_living = length(state$population$id),
      n_loci = markers$n_loci,
      n_native_alleles = markers$n_native
    ),
    as.list(.marker_summary(.marker_living(state), markers$n_loci, markers$n_native))
  )
}

marker_founder_shares <- function(state) {
  state <- .require_markers(state)
  markers <- state$markers
  alleles <- .marker_living(state)
  count <- tabulate(alleles, nbins = length(markers$source))
  total <- rowsum(count, markers$source)
  id <- as.integer(rownames(total))
  native <- id %in% markers$source[seq_len(markers$n_native)]
  share <- if (length(alleles)) total[, 1L] / length(alleles) else rep(NA_real_, length(id))
  keep <- native | total[, 1L] > 0
  data.frame(id = id[keep], native = native[keep], share = unname(share[keep]))
}

genetic_metrics <- function() {
  function(pop, state, context, params) {
    n <- length(pop$id)
    out <- c(n_alive = n)
    if (!is.null(state$kinship)) {
      total <- if (n) sum(.kinship_row_sums(state, seq_len(n))) else NA_real_
      kinship <- total / n^2
      out <- c(
        out,
        mean_inbreeding = if (n) mean(pop$pedigree_F) else NA_real_,
        mean_kinship = kinship,
        gene_diversity = 1 - kinship,
        founder_genome_equivalents = n^2 / (2 * total)
      )
    }
    if (!is.null(state$markers)) {
      out <- c(out, .marker_summary(
        .marker_living(state), state$markers$n_loci, state$markers$n_native
      ))
    }
    if (length(out) == 1L) {
      .stop("genetic_metrics() needs pva_state(pedigree = TRUE) or n_loci > 0")
    }
    out
  }
}
