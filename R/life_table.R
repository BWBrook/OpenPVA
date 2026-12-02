life_table_metrics <- function(survival, fecundity, timing = c("post_breeding", "pre_breeding"),
                               plus_group = TRUE) {
  timing <- match.arg(timing)
  n <- length(survival)
  if (!is.numeric(survival) || !is.null(dim(survival)) || !n ||
      any(!is.finite(survival)) || any(survival < 0 | survival > 1)) {
    .stop("survival must give one finite probability per age class")
  }
  if (!is.numeric(fecundity) || !is.null(dim(fecundity)) || length(fecundity) != n ||
      any(!is.finite(fecundity)) || any(fecundity < 0)) {
    .stop("fecundity must give finite non-negative daughters per female in each age class")
  }
  if (n > 1L && fecundity[[1L]] > 0) .stop("fecundity at age 0 must be zero")
  if (!.is_flag(plus_group)) .stop("plus_group must be TRUE or FALSE")
  terminal <- if (plus_group) survival[[n]] else 0
  if (terminal == 1) .stop("terminal survival must be below one for a finite cohort life table")

  classes <- seq_len(n)
  next_class <- pmin(classes + 1L, n)
  projection <- matrix(0, n, n)
  transitions <- survival
  transitions[n] <- terminal
  projection[cbind(next_class, classes)] <- transitions
  ages <- classes - 1L
  if (timing == "post_breeding") {
    to_breeding <- if (n == 1L) survival else transitions
    projection[1L, ] <- projection[1L, ] + to_breeding * fecundity[next_class]
  } else {
    first <- next_class[1L]
    projection[first, ] <- projection[first, ] + survival[1L] * fecundity
    present <- seq.int(first, n)
    projection <- projection[present, present, drop = FALSE]
    ages <- pmax(1L, ages[present])
  }
  labels <- as.character(ages)
  if (terminal > 0) labels[length(ages)] <- paste0(ages[length(ages)], "+")
  dimnames(projection) <- list(labels, labels)

  # At stable growth, mothers of age x contribute their cohort daughters
  # discounted by lambda^x. Repeated terminal pulses form a geometric tail.
  breeding_age <- seq_len(max(1L, n - 1L))
  daughters <- cumprod(survival[breeding_age]) * fecundity[next_class[breeding_age]]
  maternity <- function(growth) {
    count <- daughters
    age <- breeding_age
    if (growth != 1) {
      producing <- count > 0
      count[producing] <- exp(log(count[producing]) - age[producing] * log(growth))
    }
    last <- length(age)
    if (daughters[last] > 0 && terminal > 0) {
      if (growth <= terminal) return(c(Inf, NA_real_))
      extra <- terminal / (growth - terminal)
      count[last] <- count[last] * (1 + extra)
      age[last] <- age[last] + extra
    }
    total <- sum(count)
    c(total, if (total > 0 && is.finite(total)) sum(age * (count / total)) else NA_real_)
  }
  cohort <- maternity(1)

  right <- eigen(projection)
  index <- which.max(Re(right$values))
  lambda <- Re(right$values[index])
  stable <- value <- rep(NA_real_, nrow(projection))
  generation_time <- NA_real_
  tolerance <- 16 * .Machine$double.eps * length(stable) * lambda
  if (lambda > 0 && sum(Mod(right$values - lambda) <= tolerance) == 1L) {
    stable <- abs(Re(right$vectors[, index]))
    stable <- stable / sum(stable)
    left <- eigen(t(projection))
    value <- abs(Re(left$vectors[, which.max(Re(left$values))]))
    value <- value / sum(value * stable)
    if (cohort[1L] > 0) {
      mothers <- maternity(lambda)
      if (mothers[1L] >= 1 - 1e-9) generation_time <- mothers[2L]
    }
  }
  names(stable) <- names(value) <- labels
  list(matrix = projection, lambda = lambda, r = log(lambda), R0 = cohort[1L],
       generation_time = generation_time, cohort_generation_time = cohort[2L],
       stable_age = stable, reproductive_value = value)
}
