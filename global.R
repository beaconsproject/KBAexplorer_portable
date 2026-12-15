# Load the packages
TOOLS_REF     <- "v0.2.1"   # git tag of R_tools_public (builder_portable(); v0.2.0's DESCRIPTION said 0.1.0)
TOOLS_VERSION <- "0.2.1"    # Version: in its DESCRIPTION

tools_dev <- Sys.getenv("BEACONS_TOOLS_DEV")
if (nzchar(tools_dev)) {
  # Developers only: use a local R_tools_public copy (unreleased changes)
  pkgload::load_all(tools_dev, export_all = FALSE)
} else {
  if (!requireNamespace("beaconsRtools", quietly = TRUE) ||
      utils::packageVersion("beaconsRtools") < TOOLS_VERSION) {
    message("Installing beaconsRtools ", TOOLS_REF, " from GitHub...")
    if (!requireNamespace("remotes", quietly = TRUE)) install.packages("remotes")
    remotes::install_github(paste0("beaconsproject/R_tools_public@", TOOLS_REF),
                            upgrade = "never")
  }
  library(beaconsRtools)
}

library(shiny)
library(leaflet)
library(sf)
library(shinydashboard)
library(shinyFiles) #shinyDirButton
library(shinyWidgets) #pickerInput
library(shinyjs) #useShinyjs
library(purrr)
library(markdown)
library(tibble)
library(DT)
library(dplyr)
library(terra)
library(exactextractr)
library(tidyr)
library(stringr)
library(ggplot2)
#library(leaflet.extras2)

terra::terraOptions(tempdir = tempdir(), memfrac = 0.5)

# Documentation images: kept in docs/pics and served at "pics/", so the same
# src="pics/<file>.png" works in the app and when the .md files are read on GitHub.
shiny::addResourcePath("pics", "docs/pics")

for (f in list.files("R", pattern = "\\.R$", full.names = TRUE)) source(f)

bnd <- st_read("./www/Canada_WGS84.shp")
intact <- st_read("./www/KBAIntactAreasbnd_nad83.shp")

MB <- 1024^2

UPLOAD_SIZE_MB <- 5000
options(shiny.maxRequestSize = UPLOAD_SIZE_MB*MB)

# Define the last update date (deployment date)
#last_update <- Sys.Date()  # or use Sys.time() for full timestamp
last_update <- "2026-01-23"  # or use Sys.time() for full timestamp

# Read the Markdown file
overview_md <- readLines("docs/overview.md")

# Replace placeholder in the Markdown
overview_md <- c(
  paste0('<div style="text-align: right; font-size:0.9em; color: gray;">Last update: ', last_update, '</div>'),
  overview_md
)

# Convert to a single string for rendering
overview_md_text <- paste(overview_md, collapse = "\n")

# turn off scientifc notation to avoid 1e10
options(scipen = 999)
#########################################################
#########################################################
#         ADDON FUNCTIONS
#########################################################
#########################################################
#---------------------------------------------------------
# Windows / Linux, desktop / server
#---------------------------------------------------------
# Environment variables (all optional on a desktop). Setting either of the first two turns on server
# mode: no folder picker, and layers are uploaded (the server can't read the user's files).
#   KBA_PROJECTS_DIR      the user's own folder, kept between visits (private instance with sign-in, one
#                         folder per user mounted here). Users create, reopen and upload projects; the
#                         app deletes nothing. A job on the server deletes projects not used for
#                         KBA_KEEP_DAYS days (see PROJECT_MARKER).
#   KBA_KEEP_DAYS         days shown to users before an unused project is deleted (default 7). The
#                         deletion itself is done by the server job, which must use the same number.
#   KBA_WORKSPACE         temporary mode (no sign-in): each session works in its own folder
#                         KBA_WORKSPACE/<session>, deleted when the session ends (users download
#                         their project as a .zip and upload it to continue later). Ignored when
#                         KBA_PROJECTS_DIR is set.
#   BENCHMARKBUILDER_DIR  folder holding the BenchmarkBuilder executable. Required in server mode;
#                         on a desktop, defaults to the selected output directory
#   BUILDER_WORKERS       number of BenchmarkBuilder workers (default 0 = as many as it decides)
PROJECTS_DIR <- Sys.getenv("KBA_PROJECTS_DIR")
PERSISTENT   <- nzchar(PROJECTS_DIR)
KEEP_DAYS    <- suppressWarnings(as.integer(Sys.getenv("KBA_KEEP_DAYS", "7")))
if (is.na(KEEP_DAYS) || KEEP_DAYS < 1) KEEP_DAYS <- 7L
SERVER_MODE  <- PERSISTENT || nzchar(Sys.getenv("KBA_WORKSPACE"))
ON_WINDOWS  <- .Platform$OS.type == "windows"
BUILDER_EXE <- if (ON_WINDOWS) "BenchmarkBuilder_cmd.exe" else "BenchmarkBuilder_cmd"

# dir_roots: starting points of the folder picker (desktop mode)
dir_roots <- function() {
  if (ON_WINDOWS) {
    drives <- paste0(LETTERS, ":/")
    drives <- drives[file.exists(drives)] # Keep only existing drives
    return(setNames(drives, drives))
  }
  c(Home = path.expand("~"), Root = "/")
}

# builder_dir: folder holding the BenchmarkBuilder executable
builder_dir <- function(rv) {
  d <- Sys.getenv("BENCHMARKBUILDER_DIR")
  if (nzchar(d)) d else rv$dirpath()
}

# dotnet_runtime_installed: is a Microsoft.NETCore.App runtime of this major version installed? (Windows)
dotnet_runtime_installed <- function(major) {
  program_files <- c(Sys.getenv("ProgramW6432"), Sys.getenv("ProgramFiles"))
  roots <- c(Sys.getenv("DOTNET_ROOT"), file.path(program_files[nzchar(program_files)], "dotnet"))
  roots <- unique(roots[nzchar(roots)])
  versions <- unlist(lapply(file.path(roots, "shared", "Microsoft.NETCore.App"), list.dirs, full.names = FALSE, recursive = FALSE))
  any(startsWith(versions, paste0(major, ".")))
}

# builder_problem: NULL if BenchmarkBuilder can run from dir, otherwise a message saying what is wrong.
# Windows: the executable is NOT started (BenchmarkBuilder v3 never exits when started without
# arguments, which froze the app). Its file tells the version instead: v4+ is a .NET (Core) app
# (contains "hostfxr" and the .NET version it needs), v3 and earlier are .NET Framework apps.
# Linux: the binary is started once without arguments (it prints its usage and exits), which catches a
# binary that is not built for this system or misses a system library.
builder_problem <- function(dir) {
  if (is.null(dir) || !nzchar(dir)) return("The folder of the BenchmarkBuilder executable is not set.")
  exe <- file.path(dir, BUILDER_EXE)
  if (!file.exists(exe)) return(paste0(BUILDER_EXE, " was not found in ", dir, "."))

  if (ON_WINDOWS) {
    bytes <- readBin(exe, "raw", file.size(exe))
    if (length(grepRaw("hostfxr", bytes, fixed = TRUE)) == 0) {
      return(paste0(exe, " is an older BenchmarkBuilder (v3 or earlier). This app needs BenchmarkBuilder v4.0.0 or later."))
    }
    needed <- grepRaw("\\.NETCoreApp,Version=v[0-9]+", bytes, all = TRUE, value = TRUE)
    major <- if (length(needed)) max(as.integer(sub(".*=v", "", vapply(needed, rawToChar, "")))) else 10L
    if (!dotnet_runtime_installed(major)) {
      return(paste0("BenchmarkBuilder needs the Microsoft .NET ", major, " Desktop Runtime (x64): https://dotnet.microsoft.com/download/dotnet/", major, ".0"))
    }
    return(NULL)
  }

  if (file.access(exe, mode = 1) != 0) return(paste0(exe, " is not executable (run: chmod +x ", exe, ")."))
  no_input <- tempfile(); file.create(no_input); on.exit(unlink(no_input), add = TRUE)
  out <- tryCatch(suppressWarnings(system2(exe, stdout = TRUE, stderr = TRUE, stdin = no_input, timeout = 10)),
                  error = function(e) paste("ERROR:", conditionMessage(e)))
  status <- attr(out, "status")
  if (isTRUE(status == 124)) {
    return(paste0(BUILDER_EXE, " did not answer within 10 seconds. This app needs BenchmarkBuilder v4.0.0 or later."))
  }
  # 126/127: the system could not run it (wrong architecture, missing system library, ...)
  if (any(grepl("^ERROR:", out)) || isTRUE(status %in% c(126, 127))) {
    return(paste0(BUILDER_EXE, " could not be started: ", paste(out, collapse = " ")))
  }
  NULL
}

# PROJECT_DIRS: sub-folders of a project
PROJECT_DIRS <- c("output", "Builder_input", "Builder_output", "data")

# PROJECT_MARKER: empty file in a project folder, touched each time the project is created, opened or
# closed. Its date is the project's "last used" date, read by the app and by the server clean-up job.
PROJECT_MARKER <- ".last_used"

mark_project_used <- function(project_dir) {
  if (!is.null(project_dir) && dir.exists(project_dir)) {
    marker <- file.path(project_dir, PROJECT_MARKER)
    if (!file.exists(marker)) file.create(marker) else Sys.setFileTime(marker, Sys.time())
  }
  invisible(project_dir)
}

# list_projects: KBA projects (folders holding output/ and data/) in workspace, most recently used
# first. Returns a named vector for selectInput: names "project (last used <date>)", values folder names.
list_projects <- function(workspace) {
  dirs <- list.dirs(workspace, full.names = TRUE, recursive = FALSE)
  dirs <- dirs[!startsWith(basename(dirs), ".")]   # .upload_* = upload being extracted
  dirs <- dirs[vapply(dirs, function(d) all(dir.exists(file.path(d, c("output", "data")))), logical(1))]
  if (length(dirs) == 0) return(character(0))
  marker <- file.path(dirs, PROJECT_MARKER)
  used <- file.mtime(ifelse(file.exists(marker), marker, dirs))
  o <- order(used, decreasing = TRUE)
  setNames(basename(dirs)[o], paste0(basename(dirs)[o], "  (last used ", format(used[o], "%Y-%m-%d"), ")"))
}

# unique_project_name: name, or name_2, name_3, ... if a folder of that name exists in workspace
unique_project_name <- function(workspace, name) {
  candidate <- name
  i <- 2
  while (dir.exists(file.path(workspace, candidate))) {
    candidate <- paste0(name, "_", i)
    i <- i + 1
  }
  candidate
}

# zip_project: write the project folder (with its name as top folder) to zipfile
zip_project <- function(project_dir, zipfile) {
  zip::zip(zipfile, files = basename(project_dir), root = dirname(project_dir), recurse = TRUE)
}

# unzip_project: extract an uploaded project .zip into workspace.
# Returns the project folder, or stops with a message for the user. The zip may hold the project
# folder itself or only its sub-folders (then the zip name is used as project name).
# replace = TRUE: a project of the same name is replaced (temporary workspace: it is the same project
# uploaded again). replace = FALSE: the upload gets a new name (name_2, ...) so a project kept on the
# server is never overwritten.
unzip_project <- function(zipfile, zip_name, workspace, replace = TRUE) {
  entries <- tryCatch(utils::unzip(zipfile, list = TRUE)$Name, error = function(e) NULL)
  if (length(entries) == 0) stop("The file is not a readable .zip archive.")
  # refuse paths that would be written outside the workspace
  if (any(grepl("(^|[/\\\\])\\.\\.([/\\\\]|$)", entries) | grepl("^([/\\\\]|[A-Za-z]:)", entries))) {
    stop("The .zip contains invalid file paths.")
  }
  tmp <- tempfile(".upload_", tmpdir = workspace)   # hidden: not listed as a project
  on.exit(unlink(tmp, recursive = TRUE), add = TRUE)
  utils::unzip(zipfile, exdir = tmp)

  # project root: the folder holding output/ and data/
  is_root <- function(d) all(dir.exists(file.path(d, c("output", "data"))))
  candidates <- c(tmp, list.dirs(tmp, recursive = TRUE))
  root <- Filter(is_root, candidates)
  if (length(root) == 0) stop("The .zip is not a KBA project: no 'output' and 'data' folders found.")
  root <- root[[1]]

  name <- if (identical(root, tmp)) tools::file_path_sans_ext(zip_name) else basename(root)
  name <- gsub("[^A-Za-z0-9_.-]", "_", name)   # no spaces (BUILDER) or odd characters in folder names
  name <- sub("^\\.+", "", name)               # no hidden folder
  if (!nzchar(name)) name <- "project"
  wanted <- name
  if (replace) {
    unlink(file.path(workspace, name), recursive = TRUE)   # same project uploaded again: replace it
  } else {
    name <- unique_project_name(workspace, name)
  }
  project_dir <- file.path(workspace, name)
  if (name != wanted) attr(project_dir, "renamed_from") <- wanted
  if (!file.rename(root, project_dir)) stop("The project could not be extracted.")
  for (d in PROJECT_DIRS) dir.create(file.path(project_dir, d), showWarnings = FALSE)
  project_dir
}

#########################################################
# Project input layers (data/)
#########################################################
# Every input layer is saved in the project's data/ folder when the layers are confirmed (from a CSV
# or from uploads), and read from there when the project is opened. data/ is used by the app only:
#   vector layers: <layer>.rds (sf object, saveRDS)        raster layers: <layer>.tif (GeoTIFF copy)
# The layer names are those of the layer CSV. A .tif with another name is the custom criterion.
VECTOR_LAYERS <- c("catchments", "stream", "planning region", "protected areas", "reference area")
RASTER_LAYERS <- c("LCC", "LED", "GPP", "CMI")

data_file <- function(project_dir, layer) {
  file.path(project_dir, "data", paste0(layer, if (layer %in% VECTOR_LAYERS) ".rds" else ".tif"))
}

save_vector <- function(x, project_dir, layer) saveRDS(x, data_file(project_dir, layer))

read_vector <- function(project_dir, layer) {
  f <- data_file(project_dir, layer)
  if (file.exists(f)) readRDS(f) else NULL
}

# save_raster: copy the raster's GeoTIFF into data/ (fast, keeps its compression); write it when it
# has no .tif file (e.g. another format). Returns the raster read from the copy in data/.
save_raster <- function(r, project_dir, layer) {
  dest <- data_file(project_dir, layer)
  src  <- terra::sources(r)[1]
  is_tif <- nzchar(src) && file.exists(src) && grepl("\\.tiff?$", src, ignore.case = TRUE)
  if (is_tif && identical(normalizePath(src, winslash = "/"), normalizePath(dest, winslash = "/", mustWork = FALSE))) {
    return(r)   # already the copy in data/
  }
  if (!(is_tif && file.copy(src, dest, overwrite = TRUE))) {
    terra::writeRaster(r, dest, overwrite = TRUE, gdal = "COMPRESS=DEFLATE")
  }
  terra::rast(dest)
}

# custom_criterion_name: name of the custom criterion raster in data/, or NULL (none, or more than one)
custom_criterion_name <- function(project_dir) {
  tifs <- tools::file_path_sans_ext(list.files(file.path(project_dir, "data"), pattern = "\\.tif$"))
  custom <- setdiff(tifs, RASTER_LAYERS)
  if (length(custom) == 1) custom else NULL
}

# migrate_project_data: projects made before the data/ format kept their layers as paths in
# data/layer_paths.csv (CSV) or as shapefiles in data/ (uploads), and the reference area in the
# project GeoPackage. Copy them into the data/ format; layers already there are left as they are.
# Sources that can't be found are skipped (the project opening then lists what is missing).
migrate_project_data <- function(project_dir) {
  data_dir <- file.path(project_dir, "data")
  manifest <- file.path(data_dir, "layer_paths.csv")
  old <- list.files(data_dir, pattern = "\\.(shp|tif)$", full.names = TRUE)
  src <- setNames(old, tools::file_path_sans_ext(basename(old)))   # uploads (and PAs added to a CSV project)
  if (file.exists(manifest)) {
    p <- read.csv(manifest, stringsAsFactors = FALSE)
    src <- c(setNames(p$Path, p$Layer), src[!names(src) %in% p$Layer])   # CSV paths first
  }
  # catchments clipped to the planning region were saved as data/catchments.shp
  if (file.exists(file.path(data_dir, "catchments.shp"))) src["catchments"] <- file.path(data_dir, "catchments.shp")

  for (layer in names(src)) {
    if (file.exists(data_file(project_dir, layer)) || !file.exists(src[[layer]])) next
    if (layer %in% VECTOR_LAYERS) {
      save_vector(sf::st_read(src[[layer]], quiet = TRUE), project_dir, layer)
    } else {
      save_raster(terra::rast(src[[layer]]), project_dir, layer)
    }
  }
  gpkg <- gpkg_path(project_dir)
  if (!file.exists(data_file(project_dir, "reference area")) && file.exists(gpkg) &&
      "reference area" %in% sf::st_layers(gpkg)$name) {
    save_vector(sf::st_read(gpkg, layer = "reference area", quiet = TRUE), project_dir, "reference area")
  }
  invisible(NULL)
}

# test prior to map that layer is not null, sf and has rows
isMappable <- function(x) {
  !is.null(x) && inherits(x, "sf") && nrow(x) > 0 && !is.na(sf::st_crs(x))
}

# Layer names in the project's GeoPackage, or character(0) if it doesn't exist yet
gpkg_path <- function(outdir) file.path(outdir, "output", "KBA_analysis.gpkg")

gpkg_layers <- function(outdir) {
  path <- gpkg_path(outdir)
  if (!file.exists(path)) return(character(0))
  sf::st_layers(path)$name
}

# read_upstream: read an upstream layer (e.g. "upstream_KBAs", "protected_areas_upstream") from the
# project GeoPackage, keeping only the network column. Returns NULL if the layer doesn't exist
# (no polygon had an upstream area, so the layer was never written).
read_upstream <- function(outdir, layer) {
  if (!layer %in% gpkg_layers(outdir)) return(NULL)
  sf::st_read(gpkg_path(outdir), layer = layer, quiet = TRUE) %>%
    dplyr::select(network)
}

# Function to check if all required shapefile components exist
check_shp <- function(shapefile_path) {
  folder_path <- dirname(shapefile_path)
  base_name <- tools::file_path_sans_ext(basename(shapefile_path))
  
  required_extensions <- c(".shp", ".shx", ".dbf", ".prj")
  required_files <- paste0(file.path(folder_path, base_name), required_extensions)
  missing_files <- required_files[!file.exists(required_files)]
  if (length(missing_files) > 0) {
    showModal(modalDialog(
      title = "Extension File Missing",
      paste(paste(tools::file_ext(missing_files), collapse = ", "), " extension is missing from ", base_name, 
            ". Make sure all required extension (.shp, .shx, .dbf, .prj) files exist prior to upload the shapefile."),
      easyClose = TRUE,
      footer = modalButton("OK")
    ))
    showNotification("Shapefile is incomplete. Please provide all required files.", type = "error")
    req(FALSE)  # Stop further execution
  }
  return(TRUE)  # Return TRUE if all files exist
}

#########################################################
# Projection (CRS) check across all input layers
#########################################################
# The app never reprojects input layers: all of them must already share one projection.

# layer_crs: sf crs of an sf object or a terra SpatRaster (NA if the layer has no projection)
layer_crs <- function(x) {
  if (inherits(x, "SpatRaster")) {
    wkt <- terra::crs(x)
    if (!nzchar(wkt)) return(sf::NA_crs_)
    return(sf::st_crs(wkt))
  }
  sf::st_crs(x)
}

# crs_label: readable projection name, e.g. "NAD83 / Canada Atlas Lambert (EPSG:3978)".
# Without an EPSG code the name alone can hide differences (two custom projections both called
# "NAD_1983_Albers" with different parameters), so the PROJ parameters are added.
crs_label <- function(crs) {
  if (is.na(crs)) return("No projection (.prj missing or not recognised)")
  name <- crs$Name
  if (is.null(name) || is.na(name) || !nzchar(name)) name <- crs$input
  epsg <- crs$epsg
  if (!is.null(epsg) && !is.na(epsg)) return(paste0(name, " (EPSG:", epsg, ")"))
  proj <- crs$proj4string
  if (!is.null(proj) && !is.na(proj) && nzchar(proj)) {
    proj <- trimws(gsub("\\+(no_defs|type=crs)", "", proj))
    name <- paste0(name, " [", proj, "]")
  }
  name
}

# input_layers: named list of the input layers currently loaded (NULL = not loaded)
input_layers <- function(rv) {
  crit5_name <- rv$criteria5name()
  if (is.null(crit5_name) || !nzchar(crit5_name)) crit5_name <- "Custom criterion"
  layers <- list(
    "Catchments"      = rv$layers_rv$catchments,
    "Streams"         = rv$layers_rv$streams,
    "Planning region" = rv$layers_rv$planreg,
    "Protected areas" = rv$layers_rv$pas_sf,
    "Reference area"  = rv$refarea_reactive(),
    "LCC"             = rv$layers_rv$lcc,
    "LED"             = rv$layers_rv$led,
    "GPP"             = rv$layers_rv$gpp,
    "CMI"             = rv$layers_rv$cmi
  )
  layers[[crit5_name]] <- rv$layers_rv$criteria5
  layers
}

# check_crs_consistency: compare the projection of all layers (named list of sf / SpatRaster, NULLs ignored).
# All the same -> TRUE, no pop-up.
# Otherwise -> pop-up listing every layer with its projection, the ones that differ in red, and FALSE.
check_crs_consistency <- function(layers) {
  layers <- Filter(Negate(is.null), layers)
  if (length(layers) == 0) return(TRUE)

  crs_list <- lapply(layers, layer_crs)

  # Group layers sharing the same projection (sf compares CRS by meaning, not by text)
  group <- rep(NA_integer_, length(crs_list))
  reps  <- list()
  for (i in seq_along(crs_list)) {
    if (is.na(crs_list[[i]])) next
    hit <- which(vapply(reps, function(r) isTRUE(r == crs_list[[i]]), logical(1)))
    if (length(hit) > 0) {
      group[i] <- hit[1]
    } else {
      reps[[length(reps) + 1]] <- crs_list[[i]]
      group[i] <- length(reps)
    }
  }
  if (!anyNA(group) && length(reps) <= 1) return(TRUE)

  # The projection shared by most layers is the reference; the others are flagged
  main    <- if (all(is.na(group))) NA_integer_ else as.integer(names(which.max(table(group))))
  differs <- is.na(group) | group != main
  differs[is.na(differs)] <- TRUE

  rows <- lapply(seq_along(layers), function(i) {
    style <- if (differs[i]) "color: #c0392b; font-weight: bold;" else ""
    tags$tr(tags$td(style = style, names(layers)[i]),
            tags$td(style = style, crs_label(crs_list[[i]])))
  })

  showModal(modalDialog(
    title = "The layers do not all have the same projection",
    size = "l",
    tags$p("All input layers (shapefiles and rasters) must use the same projection.",
           "The layers in red differ from the others:"),
    tags$table(class = "table table-condensed",
               tags$thead(tags$tr(tags$th("Layer"), tags$th("Projection"))),
               tags$tbody(rows)),
    tags$p("Please reproject these layers outside the app (e.g., in QGIS or ArcGIS) so that all layers",
           "share the same projection, then upload them again."),
    easyClose = TRUE,
    footer = modalButton("OK")
  ))
  FALSE
}

# read_shp_from_csv: read layer from path found in csv uploaded with fileInput
read_shp_from_csv <- function(csv_file, layer_name) {
  req(csv_file)
  
  csv_data <- read.csv(csv_file$datapath, stringsAsFactors = FALSE)
  if (!(layer_name %in% csv_data$Layer)) {
    showModal(modalDialog(
      title = "Layer Not Found",
      paste("The layer", layer_name, "was not found in the CSV."),
      easyClose = TRUE,
      footer = modalButton("OK")
    ))
    #showNotification("Layer not found in CSV. Check your file.", type = "error")
    return(NULL)  # Stop further execution
  }
  
  path <- csv_data$Path[csv_data$Layer == layer_name]
  if (!file.exists(path)) {
    showModal(modalDialog(
      title = "Invalid Path",
      paste("The path for", layer_name, "does not exist."),
      easyClose = TRUE,
      footer = modalButton("OK")
    ))
    showNotification("Invalid file path in CSV. Check your file.", type = "error")
    req(FALSE)  # Stop further execution
  }
  
  # Check if all required shapefile components are present
  check_shp(path)
  # If everything is okay, read the shapefile
  la <- sf::st_read(path) %>%
    dplyr::select(-any_of(c("fid", "FID")))
  return(la)
}

# read_shp_from_upload: read a shapefile from fileInput
# layer_name: shown in the error pop-ups so the user knows which upload is wrong
read_shp_from_upload <- function(upload_input, layer_name = NULL) {
  req(upload_input)
  required_extensions <- c("shp", "shx", "dbf", "prj")
  infile <- upload_input
  file_extensions <- tolower(tools::file_ext(infile$name))
  layer_txt <- if (is.null(layer_name)) "the shapefile" else paste0("the ", layer_name, " layer")
  missing_ext <- setdiff(required_extensions, file_extensions)
  if (length(missing_ext) == 0) {
    dir <- unique(dirname(infile$datapath))
    outfiles <- file.path(dir, infile$name)
    purrr::walk2(infile$datapath, outfiles, ~file.rename(.x, .y))
    shp_path <- outfiles[file_extensions == "shp"][1]
    name <- tools::file_path_sans_ext(basename(shp_path))
    if (file.exists(shp_path)) {
      shp <- sf::st_read(shp_path) %>%
        dplyr::select(-any_of(c("fid", "FID"))) %>%
        sf::st_zm(drop = TRUE, what = "ZM")
      attr(shp, "name") <- name
      return(shp)
    } else {
      showModal(modalDialog(
        title = paste0("Shapefile (.shp) is missing for ", layer_txt),
        "The files uploaded together must share the same name (e.g. catchments.shp, catchments.shx, ...).",
        easyClose = TRUE,
        footer = modalButton("OK")
      ))
      return()
    }
  } else {
    showModal(modalDialog(
      title = paste0("Extension file is missing for ", layer_txt),
      paste0("Missing: ", paste0(".", missing_ext, collapse = ", "),
             ". Please upload all necessary files for ", layer_txt, " (.shp, .shx, .dbf and .prj)."),
      easyClose = TRUE,
      footer = modalButton("OK")
    ))
    return()
  }
}

# read_tif_from_csv: Read raster file from CSV
read_tif_from_csv <- function(csv_file, layer_name) {
  req(csv_file)  # Ensure the CSV file is provided
  csv_data <- read.csv(csv_file$datapath)
  terra::rast(csv_data$Path[csv_data$Layer == layer_name])
}

# read_tif_from_upload: Read raster file from fileInput
read_tif_from_upload <- function(upload_input) {
  req(upload_input)  # Ensure the file is uploaded
  path <- upload_input$datapath
  if (file.exists(path)) {
    return(terra::rast(path))
  } else {
    showModal(modalDialog(
      title = "The uploaded raster file does not exist.",
      easyClose = TRUE,
      footer = modalButton("OK")
    ))
    return()
    #stop("The uploaded raster file does not exist.")
  }
}

#########################################################
# Criteria rasters on the map
#########################################################
process_raster <- function(input_raster, dir_path, file_name, fact = 4,  aggregation_fun = NULL, ignored = NULL) {
  output_path <- file.path(dir_path, "output", paste0(file_name, ".tif"))
  
  projected_path <- file.path(dir_path, "output", paste0(file_name, "_4326.tif"))
  r <- terra::trim(input_raster, value = NA)
  
  if (!is.null(ignored)) {
    r[r %in% ignored] <- NA # cropland = 15, urban = 17 are NA 
  }
  
  terra::writeRaster(r, output_path, filetype = "GTiff", overwrite = TRUE)
  aggregated <- terra::aggregate(r, fact = fact, fun = aggregation_fun)
  projected <- project(aggregated, "EPSG:4326")
  terra::writeRaster(projected, projected_path, filetype = "GTiff", overwrite = TRUE)

  list(original = r, projected = projected)
}

# prep_criterion: clipped analysis raster (original) + display raster (projected) for one criterion.
prep_criterion <- function(rv, raster, file_name, fact, fun, ignored = NULL, clip_extent = NULL) {
  out <- file.path(rv$outdir(), "output", paste0(file_name, c(".tif", "_4326.tif")))
  if (all(file.exists(out))) {
    return(list(original = terra::rast(out[1]), projected = terra::rast(out[2])))
  }
  if (file_name == "kba_lcc") unlink(file.path(rv$outdir(), "output/kba_lcc_classes.csv"))  # new kba_lcc.tif: cached classes are outdated
  raster <- terra::mask(terra::crop(raster, terra::vect(clip_extent)), terra::vect(clip_extent))
  process_raster(raster, rv$outdir(), file_name, fact, fun, ignored)
}

# LCC class labels and colours (read once at start-up)
LCC_CLASSES <- data.frame(values = c(1,2,5,6,8,10,11,12,13,14,15,16,17,18,19),
                          labels = c("Temperate conifer forest", "Taiga conifer forest",
                                     "Broadleaf forest", "Mixed Forest", "Shrubland", "Grassland",
                                     "Shrubland-lichen-moss", "Grassland-lichen-moss","Barren-lichen-moss",
                                     "Wetland", "Cropland", "Barren Lands", "Urban", "Water", "Snow"))
lc_cols_tab <- read.csv("www/lc_cols.csv")
LCC_COLS <- setNames(rgb(lc_cols_tab$red, lc_cols_tab$green, lc_cols_tab$blue, maxColorValue = 255), lc_cols_tab$value)

# lcc_class_labels: LCC classes present in a raster (used for dissimilarity and legend)
# If cache_file is given, classes are read from it when it exists, otherwise computed and saved to it
lcc_class_labels <- function(lcc, cache_file = NULL) {
  if (!is.null(cache_file) && file.exists(cache_file)) {
    present <- read.csv(cache_file)$value
  } else {
    present <- as.data.frame(terra::freq(lcc, bylayer = FALSE))$value
    if (!is.null(cache_file)) write.csv(data.frame(value = present), cache_file, row.names = FALSE)
  }
  LCC_CLASSES[LCC_CLASSES$values %in% present, ]
}

# raster_range: min/max of a raster without loading all cells in R
raster_range <- function(r) {
  terra::setMinMax(r)
  rg <- as.numeric(terra::minmax(r))
  if (any(!is.finite(rg))) rg <- range(terra::values(r), na.rm = TRUE)
  rg
}

# prep_legend_fast: legend bins/labels from the display (4326) rasters
prep_legend <- function(cmi, led, gpp, lcc, crit5 = NULL) {
  bins <- function(r) {
    rg <- raster_range(r)
    seq(floor(rg[1]), ceiling(rg[2]), length.out = 5)
  }
  df_label <- lcc_class_labels(lcc)
  list(cmi_bins = bins(cmi), led_bins = bins(led), gpp_bins = bins(gpp),
       crit_bins = if (!is.null(crit5)) bins(crit5),
       lcc_labels = df_label$labels,
       lcc_cols = unname(LCC_COLS[as.character(df_label$values)]))
}

# add criteria rasters and their legends to a leaflet proxy
add_criteria_layers <- function(map, r, leg, crit_name = NULL) {
  pal <- function(b, p) leaflet::colorBin(p, b, bins = b, na.color = "transparent")
  lab <- function(type, breaks) c("Low", "", "", "High")

  map <- map %>%
    clearGroup(c("CMI", "GPP", "LED", "LCC", crit_name)) %>%
    removeControl(c("legendCMI", "legendGPP", "legendLED", "legendLCC", "legendCustom")) %>%
    addRasterImage(r$lcc, colors = leg$lcc_cols, opacity = 1, group = "LCC", maxBytes = 10 * 1024 * 1024) %>%
    addRasterImage(r$led, colors = "Blues", opacity = 1, group = "LED", maxBytes = 10 * 1024 * 1024) %>%
    addRasterImage(r$gpp, colors = "RdYlBu", opacity = 1, group = "GPP", maxBytes = 10 * 1024 * 1024) %>%
    addRasterImage(r$cmi, colors = "RdYlBu", opacity = 1, group = "CMI", maxBytes = 10 * 1024 * 1024) %>%
    addLegend(pal = pal(leg$cmi_bins, "RdYlBu"), values = leg$cmi_bins, opacity = 1, title = "CMI",
              position = "bottomright", group = "CMI", layerId = "legendCMI", labFormat = lab) %>%
    addLegend(pal = pal(leg$gpp_bins, "RdYlBu"), values = leg$gpp_bins, opacity = 1, title = "GPP",
              position = "bottomright", group = "GPP", layerId = "legendGPP", labFormat = lab) %>%
    addLegend(pal = pal(leg$led_bins, "Blues"), values = leg$led_bins, opacity = 1, title = "LED",
              position = "bottomright", group = "LED", layerId = "legendLED", labFormat = lab) %>%
    addLegend(colors = leg$lcc_cols, labels = leg$lcc_labels, opacity = 1, title = "LCC",
              position = "bottomleft", group = "LCC", layerId = "legendLCC")

  if (!is.null(crit_name) && !is.null(r$crit5)) {
    map <- map %>%
      addRasterImage(r$crit5, colors = "RdYlBu", opacity = 1, group = crit_name, maxBytes = 10 * 1024 * 1024) %>%
      addLegend(pal = pal(leg$crit_bins, "RdYlBu"), values = leg$crit_bins, opacity = 1, title = crit_name,
                position = "bottomright", group = crit_name, layerId = "legendCustom", labFormat = lab)
  }
  map
}

# draw criteria rasters once; skipped when already on the map
draw_criteria <- function(rv, cmi, led, gpp, lcc, crit5 = NULL) {
  
  if (isTRUE(rv$criteria_drawn())) return(invisible(FALSE))
  if (is.null(rv$legend_data())) {
    rv$legend_data(prep_legend(cmi, led, gpp, lcc, crit5))
  }
  leafletProxy("map") %>%
    add_criteria_layers(list(cmi = cmi, led = led, gpp = gpp, lcc = lcc, crit5 = crit5),
                        rv$legend_data(), rv$criteria5name())
  rv$criteria_drawn(TRUE)
  invisible(TRUE)
}

# force criteria rasters and legends to be recomputed and redrawn
reset_criteria <- function(rv) {
  rv$criteria_drawn(FALSE)
  rv$legend_data(NULL)
}

.make_metric_progress <- function(n_metrics) {
  metric_number <- 0L
  function(metric_name) {
    metric_number <<- metric_number + 1L
    start <- (metric_number - 1L) / n_metrics
    end <- metric_number / n_metrics
    function(value, detail) {
      shiny::setProgress(
        value = start + (end - start) * value,
        detail = paste0(metric_name, ": ", detail)
      )
    }
  }
}

.copy_contents <- function(source_dir, destination_dir) {
  if (!dir.exists(source_dir)) {
    return(invisible(FALSE))
  }
  
  dir.create(destination_dir, recursive = TRUE, showWarnings = FALSE)
  items <- list.files(source_dir, full.names = TRUE, all.files = TRUE, no.. = TRUE, recursive = TRUE)
  
  for (item in items) {
    relative_path <- substring(item, nchar(source_dir) + 2)
    destination <- file.path(destination_dir, relative_path)
    
    if (dir.exists(item)) {
      dir.create(destination, recursive = TRUE, showWarnings = FALSE)
    } else {
      dir.create(dirname(destination), recursive = TRUE,showWarnings = FALSE)
      file.copy(item, destination, overwrite = FALSE)
    }
  }
  
  invisible(TRUE)
}
