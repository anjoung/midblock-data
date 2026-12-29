# Installs the R packages the build loads, at the exact versions the author's machine used when the build was
# checked against its earlier results. Their own dependencies come from a dated copy of CRAN on Posit Package
# Manager (free, ready-built for Ubuntu), so a rerun installs the same versions.
# The system libraries come first, from .github/scripts/system_libraries.txt (see .github/workflows/rebuild.yml).
# Run on Ubuntu 26.04:  Rscript .github/scripts/install_packages.R

versions <- c(data.table = "1.18.0", sf = "1.1-0", ggplot2 = "3.5.2", gifski = "1.32.0-2", av = "0.9.6",
              jsonlite = "2.0.0", pdftools = "3.9.1", openssl = "2.3.3", isoband = "0.2.7", patchwork = "1.3.2")
snapshot <- "2026-12-01"

options(repos = c(CRAN = sprintf("https://packagemanager.posit.co/cran/__linux__/resolute/%s", snapshot)),
        HTTPUserAgent = sprintf("R/%s R (%s)", getRversion(), paste(getRversion(), R.version$platform, R.version$arch, R.version$os)))

ok <- function(p) requireNamespace(p, quietly = TRUE) && packageVersion(p) == package_version(versions[[p]])
if (!all(vapply(names(versions), ok, TRUE))) {
  if (!requireNamespace("pak", quietly = TRUE)) install.packages("pak")
  Sys.setenv(PKG_SYSREQS = "false")
  pak::pkg_install(sprintf("%s@%s", names(versions), versions), ask = FALSE, upgrade = FALSE)
}

# Every package must load at its pinned version: a missing system library shows up here, not mid-build.
loads <- vapply(names(versions), function(p) isTRUE(tryCatch({loadNamespace(p); ok(p)}, error = function(e) {message(conditionMessage(e)); FALSE})), TRUE)
for (p in names(versions)) cat(sprintf("%-12s %-10s %s\n", p, versions[[p]], if (loads[[p]]) "ok" else "FAILED"))
if (!all(loads)) stop("not installed at the pinned version: ", paste(names(versions)[!loads], collapse = ", "))
