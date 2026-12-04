# KBAexplorer_portable
Release of the KBA explorer that runs both on Windows and Linux, on a desktop or on a server
(ShinyProxy / Docker).

The app builds KBAs with BenchmarkBuilder v4.0.0 or later through `beaconsRtools::builder_portable()`
(beaconsRtools v0.2.0 or later):

| System  | Executable                 | Requirement                                   |
|---------|----------------------------|-----------------------------------------------|
| Windows | `BenchmarkBuilder_cmd.exe` | Microsoft .NET 10 Desktop Runtime (x64)       |
| Linux   | `BenchmarkBuilder_cmd`     | x86-64; must be executable (`chmod +x`)       |

The app runs the executable once to check that it can start: when the output directory is confirmed
(desktop) or when the session starts (server). If it can't, the app says why (executable missing, not
executable, or .NET missing).

## Desktop (Windows or Linux)

Run the app as usual (`shiny::runApp()`). In **Set input parameters**, select an output directory that
contains the BenchmarkBuilder executable (or set `BENCHMARKBUILDER_DIR`, see below), then create or open
a project. Projects are folders in the output directory.

## Server

Server mode turns on when `KBA_WORKSPACE` is set. Then:

- There is no folder picker. Each browser session works in its own folder `KBA_WORKSPACE/<session id>`,
  which is **deleted when the session ends**. Users never see each other's projects.
- Layers must be uploaded one by one. The "csv with file pathways" option is hidden, because the server
  can't reach files on the user's computer.
- **Convert and download > Download project (.zip)** saves the whole project (inputs, Builder output,
  GeoPackage, plots). Users continue later with **Open a saved project (.zip)**. The same .zip, unzipped,
  is also a normal project folder on a desktop.

### Environment variables

| Variable               | Use                                                                          |
|------------------------|------------------------------------------------------------------------------|
| `KBA_WORKSPACE`        | Server mode on. Writable folder for the session folders (e.g. `/tmp/kba`).   |
| `BENCHMARKBUILDER_DIR` | Folder holding the BenchmarkBuilder executable. Required on the server; on a desktop it replaces the output directory as the place to look for the executable. |
| `BUILDER_WORKERS`      | BenchmarkBuilder background workers. Default `0` (BenchmarkBuilder decides). On a shared server, use a small number (e.g. `2`). |

### Container checklist

- Base image with GDAL/GEOS/PROJ, e.g. `rocker/geospatial` (R >= 4.1).
- R packages: shiny, shinydashboard, shinyFiles, shinyWidgets, shinyjs, leaflet, DT, sf, terra,
  exactextractr, dplyr, tidyr, purrr, tibble, stringr, ggplot2, markdown, zip, remotes, and
  beaconsRtools: `remotes::install_github("beaconsproject/R_tools_public@v0.2.0")`.
  Install them in the image: `global.R` only installs beaconsRtools itself if it is missing, which a
  container should not have to do at start-up.
- The Linux `BenchmarkBuilder_cmd`, either copied into the image or mounted read-only, with `chmod +x`.
  Run it once inside the container: with no arguments it prints `Not enough arguments.`
- Set the environment variables. Example for ShinyProxy `application.yml`:

  ```yaml
  - id: kba-explorer
    container-image: beacons/kba-explorer:v1.0
    container-volumes: [ "/srv/prod-data/shinyproxy/tools/BenchmarkBuilder_v4.0.0:/opt/benchmarkbuilder:ro" ]
    container-env:
      KBA_WORKSPACE: /tmp/kba
      BENCHMARKBUILDER_DIR: /opt/benchmarkbuilder
      BUILDER_WORKERS: 2
  ```
- Uploads can reach 5000 MB (`UPLOAD_SIZE_MB` in `global.R`). If nginx is in front of ShinyProxy, raise
  `client_max_body_size` to match, and allow for the disk space of the session folders.
