# Row indices follow pedigree order. Zero denotes an unrecorded, unrelated
# parent. A supplied founder block can contain arbitrary starting kinships.
.ancestry_base <- function(ids, base = NULL) {
  n <- length(ids)
  diagonal <- if (is.null(base)) rep(0.5, n) else diag(base)
  related <- integer()
  if (!is.null(base)) {
    related <- which(vapply(seq_len(n), function(j) sum(base[, j] != 0) > 1L, logical(1)))
    if (length(related) < n) base <- base[related, related, drop = FALSE]
  }
  residual <- diagonal
  residual[related] <- 0
  list(id = ids, mother = integer(n), father = integer(n), F = 2 * diagonal - 1,
       d = residual, related = related, base = base)
}

.ancestor_graph <- function(ped, rows) {
  # Index 1 marks the unrecorded parent. Visit each ancestor once, then
  # reuse the visited indices to map parent rows into this subgraph.
  index <- integer(length(ped$id) + 1L)
  index[1L] <- -1L
  frontier <- unique(rows)
  index[frontier + 1L] <- 1L
  while (length(frontier)) {
    parents <- c(ped$mother[frontier], ped$father[frontier]) + 1L
    unseen <- unique(parents[index[parents] == 0L])
    index[unseen] <- 1L
    frontier <- unseen - 1L
  }
  active <- which(index == 1L) - 1L
  nil <- length(active) + 1L
  index[1L] <- nil
  index[active + 1L] <- seq_along(active)
  mother <- index[ped$mother[active] + 1L]
  father <- index[ped$father[active] + 1L]
  remaining <- which(mother != nil | father != nil)
  ready <- rep.int(TRUE, nil)
  ready[remaining] <- FALSE
  levels <- list()
  while (length(remaining)) {
    resolved <- ready[mother[remaining]] & ready[father[remaining]]
    level <- remaining[resolved]
    if (!length(level)) .stop("cyclic ancestry in traced pedigree")
    levels[[length(levels) + 1L]] <- level
    ready[level] <- TRUE
    remaining <- remaining[!resolved]
  }
  index <- match(active, ped$related, 0L)
  base <- which(index > 0L)
  list(rows = active, mother = mother, father = father,
       levels = levels, d = ped$d[active],
       base = base, base_K = ped$base[index[base], index[base], drop = FALSE])
}

# K = T D T'. No node has a parent on its own level. Sum
# contributions to shared parents in the backward pass, then propagate the
# founder covariances and Mendelian sampling variances forward level by level.
.graph_propagate <- function(graph, source, target, summed = FALSE) {
  weight <- matrix(0, length(graph$rows) + 1L, if (summed) 1L else length(source))
  if (summed) {
    weight[source, 1L] <- 1
  } else {
    weight[cbind(source, seq_along(source))] <- 1
  }
  populated <- needed <- logical(nrow(weight))
  populated[source] <- TRUE
  needed[target] <- TRUE
  forward <- graph$levels
  for (i in rev(seq_along(graph$levels))) {
    level <- graph$levels[[i]]
    nodes <- level[needed[level]]
    forward[[i]] <- nodes
    needed[c(graph$mother[nodes], graph$father[nodes])] <- TRUE
    nodes <- level[populated[level]]
    if (!length(nodes)) next
    m <- graph$mother[nodes]
    f <- graph$father[nodes]
    half <- 0.5 * weight[nodes, , drop = FALSE]
    # Full siblings transmit their summed contributions to the same parents.
    first <- c(TRUE, diff(m) != 0L | diff(f) != 0L)
    if (!all(first)) {
      half <- rowsum(half, cumsum(first), reorder = FALSE)
      m <- m[first]
      f <- f[first]
    }
    for (parents in list(m, f)) {
      to <- unique(parents)
      delta <- half
      if (length(to) < length(parents)) delta <- rowsum(half, parents, reorder = FALSE)
      if (any(populated[to])) delta <- delta + weight[to, , drop = FALSE]
      weight[to, ] <- delta
      populated[to] <- TRUE
    }
  }
  b <- graph$base
  if (length(b)) founder <- graph$base_K %*% weight[b, , drop = FALSE]
  weight <- weight * c(graph$d, 0)
  if (length(b)) weight[b, ] <- founder
  for (nodes in forward) {
    weight[nodes, ] <- weight[nodes, , drop = FALSE] +
      0.5 * (weight[graph$mother[nodes], , drop = FALSE] + weight[graph$father[nodes], , drop = FALSE])
  }
  weight
}

# Linearity gives the sum against all living sources in a single column.
.graph_covariance <- function(graph, source, target) {
  .graph_propagate(graph, source, target, summed = TRUE)[target, 1L]
}

.ancestry_pairs <- function(ped, mother, father) {
  out <- numeric(length(mother))
  known <- which(mother > 0L & father > 0L)
  if (!length(known)) return(out)
  m <- mother[known]
  f <- father[known]
  root <- ped$mother == 0L & ped$father == 0L
  if (length(ped$related)) {
    i <- match(m, ped$related, 0L)
    j <- match(f, ped$related, 0L)
    base <- which(i != 0L & j != 0L)
    out[known[base]] <- ped$base[cbind(i[base], j[base])]
  }
  same <- m == f
  out[known[same]] <- 0.5 * (1 + ped$F[m[same]])
  query <- known[!same & !(root[m] & root[f])]
  if (!length(query)) return(out)
  a <- mother[query]
  b <- father[query]
  if (length(unique(b)) < length(unique(a))) {
    a <- father[query]
    b <- mother[query]
  }
  # Nearby parents often share ancestors. Bound the union of their pedigrees
  # by grouping distinct sources in pedigree order, regardless of litter order.
  group <- (match(a, sort.int(unique(a))) - 1L) %/% 64L
  for (pairs in split(seq_along(query), group)) {
    graph <- .ancestor_graph(ped, c(a[pairs], b[pairs]))
    out[query[pairs]] <- .graph_block(graph, match(a[pairs], graph$rows),
                                      match(b[pairs], graph$rows), paired = TRUE)
  }
  out
}

.ancestry_add <- function(ped, ids, mother, father) {
  coefficient <- .ancestry_pairs(ped, mother, father)
  self <- c(0, 0.5 * (1 + ped$F))
  ped$d <- c(ped$d, 0.5 - 0.25 * (self[mother + 1L] + self[father + 1L]))
  ped$id <- c(ped$id, ids)
  ped$mother <- c(ped$mother, mother)
  ped$father <- c(ped$father, father)
  ped$F <- c(ped$F, coefficient)
  ped
}

# A repeated source needs only one column, even when queried with many mates.
# Reduce the block size for large graphs to budget a million entries per matrix.
.graph_block <- function(graph, source, target, paired = FALSE) {
  out <- if (paired) numeric(length(source)) else matrix(0, length(source), length(target))
  sources <- sort.int(unique(source))
  index <- match(source, sources)
  size <- max(1L, min(64L, 1e6 %/% (length(graph$rows) + 1L)))
  for (rows in split(seq_along(source), (index - 1L) %/% size)) {
    block <- seq.int(min(index[rows]), max(index[rows]))
    value <- .graph_propagate(graph, sources[block], if (paired) target[rows] else target)
    columns <- index[rows] - block[1L] + 1L
    if (paired) {
      out[rows] <- value[cbind(target[rows], columns)]
    } else {
      out[rows, ] <- t(value[target, columns, drop = FALSE])
    }
  }
  out
}

.ancestry_block <- function(ped, a, b) {
  if (!length(a) || !length(b)) return(matrix(0, length(a), length(b)))
  graph <- .ancestor_graph(ped, c(a, b))
  a <- match(a, graph$rows)
  b <- match(b, graph$rows)
  forward <- .graph_block(graph, a, b)
  reverse <- if (identical(a, b)) forward else .graph_block(graph, b, a)
  0.5 * (forward + t(reverse))
}

.ancestry_matrix <- function(ped, ids) {
  rows <- match(ids, ped$id)
  .ancestry_block(ped, rows, rows)
}

.initial_ancestry <- function(pop) {
  n <- length(pop$id)
  m <- match(pop$mother_id, pop$id, 0L)
  f <- match(pop$father_id, pop$id, 0L)
  if (any(m == 0L & !is.na(pop$mother_id)) || any(f == 0L & !is.na(pop$father_id))) {
    .stop("unresolvable initial parent ID: supply an aligned initial kinship matrix")
  }
  rows <- which(m == 0L & f == 0L)
  ped <- .ancestry_base(pop$id[rows])
  position <- integer(n)
  position[rows] <- seq_along(rows)
  while (length(ped$id) < n) {
    lookup <- c(0L, position)
    mother <- lookup[m + 1L]
    father <- lookup[f + 1L]
    rows <- which(position == 0L & (m == 0L | mother > 0L) & (f == 0L | father > 0L))
    if (!length(rows)) .stop("cyclic initial parentage: supply an aligned initial kinship matrix")
    position[rows] <- length(ped$id) + seq_along(rows)
    ped <- .ancestry_add(ped, pop$id[rows], mother[rows], father[rows])
  }
  ped
}
