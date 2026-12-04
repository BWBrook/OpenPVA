# Build the OpenPVA static documentation site using litedown::pkg_site().
# Run from the repository root with OpenPVA (and litedown) installed:
#   Rscript --vanilla scripts/build_site.R [_site]

args <- commandArgs(trailingOnly = TRUE)
out_dir <- if (length(args) >= 1L && nzchar(args[[1L]])) args[[1L]] else "_site"

if (!requireNamespace("litedown", quietly = TRUE)) {
  stop("Building the documentation site requires the suggested package 'litedown'.", call. = FALSE)
}
if (!requireNamespace("OpenPVA", quietly = TRUE)) {
  stop("Install OpenPVA first (e.g. R CMD INSTALL .) before building the site.", call. = FALSE)
}

root_abs <- normalizePath(".", mustWork = TRUE)
site_abs <- normalizePath("site", mustWork = TRUE)
out_abs <- normalizePath(out_dir, mustWork = FALSE)

same_or_inside <- function(a, b) {
  a <- sub("/+$", "", a)
  b <- sub("/+$", "", b)
  identical(a, b) || startsWith(a, paste0(b, "/"))
}
if (same_or_inside(site_abs, out_abs) || same_or_inside(out_abs, site_abs) ||
    same_or_inside(root_abs, out_abs)) {
  stop("Refusing to overwrite repository root or site/ source directory: ", out_dir, call. = FALSE)
}

unlink(out_dir, recursive = TRUE, force = TRUE)
dir.create(out_dir, recursive = TRUE, showWarnings = FALSE)

# Copy repo-local site overrides into the build directory before pkg_site() fills in defaults.
src_files <- list.files("site", all.files = TRUE, no.. = TRUE, full.names = TRUE)
ok <- file.copy(src_files, out_dir, recursive = TRUE, overwrite = TRUE)
if (!all(ok)) {
  stop("Failed to copy site/ sources into ", out_dir, call. = FALSE)
}

pkg_name <- structure("OpenPVA", path = normalizePath(".", mustWork = TRUE))
# litedown starts R in the output directory. Carry the resolved library paths into that session.
Sys.setenv(R_LIBS = paste(.libPaths(), collapse = .Platform$path.sep))
litedown::pkg_site(name = pkg_name, output = out_dir)

# Remove build-only source files so out_dir holds deployable static assets only.
unlink(
  c(
    file.path(out_dir, c("_litedown.yml", "_footer.md", "index.Rmd", "manual.Rmd", "articles.Rmd", "news.Rmd")),
    file.path(out_dir, "playground")
  ),
  recursive = TRUE,
  force = TRUE
)
# Replace external CDN GitHub octicon in the top nav with an inline crisp SVG icon
# so the navigation bar renders cleanly even offline or behind strict firewalls.
github_svg <- paste0(
  '<svg viewBox="0 0 16 16" width="18" height="18" fill="currentColor" ',
  'aria-hidden="true" style="margin-right:0.35rem"><path d="M8 0C3.58 0 0 3.58 ',
  '0 8c0 3.54 2.29 6.53 5.47 7.59.4.07.55-.17.55-.38 0-.19-.01-.82-.01-1.49-2.01.37',
  '-2.53-.49-2.69-.94-.09-.23-.48-.94-.82-1.13-.28-.15-.68-.52-.01-.53.63-.01 ',
  '1.08.58 1.23.82.72 1.21 1.87.87 2.33.66.07-.52.28-.87.51-1.07-1.78-.2-3.64-.89',
  '-3.64-3.95 0-.87.31-1.59.82-2.15-.08-.2-.36-1.02.08-2.12 0 0 .67-.21 2.2.82.64',
  '-.18 1.32-.27 2-.27.68 0 1.36.09 2 .27 1.53-1.04 2.2-.82 2.2-.82.44 1.1.16 1.92',
  '.08 2.12.51.56.82 1.27.82 2.15 0 3.07-1.87 3.75-3.65 3.95.29.25.54.73.54 1.48 0 ',
  '1.07-.01 1.93-.01 2.2 0 .21.15.46.55.38A8.013 8.013 0 0016 8c0-4.42-3.58-8-8-8z"/>',
  '</svg><span>GitHub</span>'
)
html_files <- list.files(out_dir, pattern = "\\.html$", full.names = TRUE)
for (f in html_files) {
  txt <- readLines(f, warn = FALSE, encoding = "UTF-8")
  txt <- gsub(
    '<img src="https://cdn\\.jsdelivr\\.net/npm/@primer/octicons[^>]+>',
    github_svg,
    txt,
    perl = TRUE
  )
  writeLines(txt, f, useBytes = FALSE)
}

file.create(file.path(out_dir, ".nojekyll"))

pages <- sort(list.files(out_dir, pattern = "\\.html$", recursive = TRUE))
cat(sprintf("Built OpenPVA site in %s (%d HTML pages):\n", out_dir, length(pages)))
cat(paste0("  - ", pages), sep = "\n")
