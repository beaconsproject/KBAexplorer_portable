setParamsServer <- function(input, output, session, rv){
  
  project_is_new <- reactiveVal(FALSE)
  
  ################################################################################################
  # Set dir
  ################################################################################################
  show_message <- function(title, msg) {
    showModal(modalDialog(title = title, msg, easyClose = TRUE, footer = modalButton("OK")))
  }

  if (SERVER_MODE) {
    if (PERSISTENT) {
      # Server with sign-in: the user's own folder, kept between visits. Closing the app marks the
      # open project as used, so the server clean-up counts its days from the last visit.
      workspace <- PROJECTS_DIR
      session$onSessionEnded(function() mark_project_used(isolate(rv$outdir())))
    } else {
      # Server without sign-in: this session works in its own folder, deleted when the session ends
      workspace <- file.path(Sys.getenv("KBA_WORKSPACE"), session$token)
      session$onSessionEnded(function() unlink(workspace, recursive = TRUE))
    }
    dir.create(workspace, recursive = TRUE, showWarnings = FALSE)
    rv$dirpath(workspace)

    problem <- builder_problem(builder_dir(rv))
    if (!is.null(problem)) {
      show_message("Benchmark Builder is not available", paste(problem, "KBAs cannot be built; please contact the app administrator."))
    }
  }

  # Desktop: folder picker starting from the drives (Windows) or home and / (Linux)
  roots <- dir_roots()
  if (!SERVER_MODE) shinyDirChoose(input, "directory", roots = roots, session = getDefaultReactiveDomain())

  # Reactive to store the selected directory path
  dirpath <- reactive({
    req(input$directory)
    i <- parseDirPath(roots, input$directory)
    rv$dirpath(i)
    return(i)
  })
  
  # Show selected directory path
  output$dirpath <- renderText({
    dirpath()
  })
  
  subprojects <- reactive({
    req(rv$dirpath())
    
    # List ONLY subfolders
    folders <- list.dirs(rv$dirpath(), full.names = FALSE, recursive = FALSE)
    folders
  })
  
  output$conf_dir <- renderUI({
    req(rv$dirpath())
    actionButton("set_wd", "Confirm", class = "btn-warning", style="width:200px")
  }) 
  
  ## Observe on actionButton
  observeEvent(input$set_wd, {
    req(rv$dirpath())
    # check no spaces
    if(grepl(" ", rv$dirpath())){
      showModal(modalDialog(
        title = "The output directory cannot have space",
        easyClose = TRUE,
        footer = modalButton("OK")
      ))
      rv$dirpath(NULL)
      return()
    }
    updateActionButton(session, "set_wd", label = "Confirmed", icon = icon("check", lib = "font-awesome"))
    
    # check Benchmark Builder can run (executable present and, on Windows, .NET installed)
    problem <- builder_problem(builder_dir(rv))
    if (!is.null(problem)) {
      show_message("Benchmark Builder cannot run",
                   paste(problem, "Benchmark Builder is required to build KBAs. Please reload and select the directory where the executable is installed."))
      return()
    }
    showModal(modalDialog(
      title = "Note",
      "Ensure all layers use the same projected CRS with units in metres (e.g., NAD 1983 Albers), identified by an EPSG or ESRI code. Geographic (latitude/longitude) and custom projections are not supported.",
      easyClose = FALSE,
      footer = modalButton("OK")
    ))
  })
  
  #***  
  # Observe map click events to update the selected polygon
  observeEvent(input$map_shape_click, {
    rv$selected_polygon(input$map_shape_click$id)  # Store the layerId of the clicked polygon
  })
  #***

  
  #--------
  # reactive UI on existing project
  output$project_ui <- renderUI({
    # Server: new project, a project kept in the user's folder (sign-in only), or a project saved
    # earlier with "Download project (.zip)"
    if (SERVER_MODE) {
      projects <- if (PERSISTENT) list_projects(rv$dirpath()) else character(0)
      choices <- c(if (length(projects) > 0) list("Use an existing project" = "existing"),
                   list("Create a new project" = "new", "Load a project (.zip)" = "upload"))
      return(tagList(
        radioButtons("project_choice", "Select an option:", choices = choices),
        conditionalPanel(
          condition = "input.project_choice == 'existing'",
          div(style = "margin-top: -10px;", selectInput("existing_project", "Choose a project:", choices = projects))
        ),
        conditionalPanel(
          condition = "input.project_choice == 'new'",
          div(style = "margin-top: -10px;", textInput("new_project", "Enter a name for your new project:"))
        ),
        conditionalPanel(
          condition = "input.project_choice == 'upload'",
          div(style = "margin-top: -10px;", fileInput("project_zip", "Project saved as .zip", accept = ".zip"))
        ),
        if (PERSISTENT) div(style = "margin-top: -10px; font-size: 12px; color: #666;",
                            paste0("Projects are kept on the server and deleted after ", KEEP_DAYS,
                                   " days without use. Use 'Download project (.zip)' to keep a copy.")),
        tags$br(),
        div(style = "margin-top: -15px;", actionButton("confirm_project", "Confirm", class = "btn-warning", style="width:200px"))
      ))
    }

    req(input$set_wd)
    folders <- subprojects()
    
    # -------------------------------------------
    # No existing subfolders
    main_ui <- if (length(folders) == 0) {
      tagList(
        textInput("new_project", "Enter a name for your new project:"),
      )
    } else{
      # Subfolders exist = existing projects
      tagList(
        div(style = "margin-top: -10px; margin-left: 15px; font-size:15px; font-weight: bold", "Existing project(s) found in this directory"),
        radioButtons("project_choice", "Select an option:",choices = list("Use an existing project" = "existing",
                                                                          "Create a new project" = "new"
                                                                          )),
        # Shown only if "existing" is selected
        conditionalPanel(
          condition = "input.project_choice == 'existing'",
          div(style = "margin-top: -10px;", selectInput("existing_project", "Choose a project:", choices = folders))
        ),
        
        # Shown only if "new" is selected
        conditionalPanel(
          condition = "input.project_choice == 'new'",
          div(style = "margin-top: -10px;", textInput("new_project", "Enter a name for your new project:"))
        )
      )
    }
    # -------------------------------------------
    tagList(
      main_ui,
      tags$br(),
      div(style = "margin-top: -25px;",actionButton("confirm_project", "Confirm", class = "btn-warning", style="width:200px"))
    )
  })
  

  # reactive UI on existing project
  output$intactCol_ui <- renderUI({
    req(rv$layers_rv$catchments)
    catch_nm <- colnames(rv$layers_rv$catchments)
    tagList(
      br(),
      div(style = "margin-top: -20px;", selectInput("intactColname", label = div(style = "font-size:13px;margin-top: -10px;", "Specify intactness attribute"), choices = c("Please select", catch_nm))),
    )
  })
  
  # reactive UI on protected areas
  output$pas_ui <- renderUI({
    req(input$intactColname != "Please select")
    if (is.null(rv$layers_rv$pas_sf)) {
      div(style = "margin-top: -10px;", fileInput(inputId = "upload_pas", label  = "Upload Protected Areas - OPTIONAL", multiple = TRUE, accept = c(".shp", ".dbf", ".shx", ".prj")))
    } 
  })
  
  #---------
  # Confirm project
  # create_project: new project folder, with its sub-folders, in the output directory
  create_project <- function(name) {
    name <- trimws(name)
    if (!nzchar(name)) {
      show_message("Missing project name", "Please enter a name for your new project.")
      return()
    }
    if (grepl(" ", name)) {
      show_message("The project directory cannot have space", "Please remove the spaces from the project name.")
      return()
    }
    project_path <- file.path(rv$dirpath(), name)
    if (dir.exists(project_path)) {
      show_message("Project name unavailable",
                   paste0("The project name '", name, "' already exists.\n\n", "Please choose a different project name to avoid overwriting data."))
      return()
    }

    rv$project_name(name)
    rv$outdir(project_path)
    project_is_new(TRUE)
    dir.create(project_path, recursive = TRUE)
    for (d in PROJECT_DIRS) dir.create(file.path(project_path, d))
    mark_project_used(project_path)

    show_message("Project created", "Output subdirectories were successfully created. Please select input parameters.")
  }

  # open_project: load an existing project (folder name in the output directory)
  open_project <- function(name) {
      rv$project_name(name)
      rv$outdir(file.path(rv$dirpath(), name))
      project_is_new(FALSE)
      mark_project_used(rv$outdir())

      layers <-NULL
      rv$mapped_kba_layer("KBAs_reducedFALSE")  # new project: the Builder output is the KBA layer shown first
      if(file.exists(file.path(rv$outdir(), "output/KBA_analysis.gpkg"))){
        layers_info <- st_layers(file.path(rv$outdir(), "output/KBA_analysis.gpkg"))
        layers <- layers_info$name
        if("KBAs_reducedFALSE" %in% layers){
          kba_sf <- st_read(file.path(rv$outdir(), "output/KBA_analysis.gpkg"), layer ="KBAs_reducedFALSE")
          rv$kba_sf_reactive(kba_sf)
        }
      }
      
      # Load builder input
      if(file.exists(file.path(rv$outdir(), "Builder_input/seeds.csv"))){
        rv$seed_reactive(read.csv(file.path(rv$outdir(), "Builder_input/seeds.csv")))
      }else{
        showModal(modalDialog(
          title = "Builder input don't exist.",
          "Please create Builder input and run Builder under the tab Build KBAs.",
          easyClose = TRUE,
          footer = modalButton("OK"))
        )
      }
      if(file.exists(file.path(rv$outdir(), "Builder_input/nghbrs.csv"))){
        rv$nghbrs_reactive(read.csv(file.path(rv$outdir(), "Builder_input/nghbrs.csv")))
      }
      
      # Load spatial objects ----
      # All input layers are in data/ (see data_file() in global.R). Projects made before that format
      # are converted first (migrate_project_data copies their layers into data/).
      project_dir <- rv$outdir()
      out_dir <- file.path(project_dir, "output")
      migrate_project_data(project_dir)
      crit5_name <- custom_criterion_name(project_dir)

      # Rasters: use the clipped copy in output/ when both files exist, otherwise the one in data/
      raster_cache <- c("LCC" = "kba_lcc", "LED" = "kba_led", "GPP" = "kba_gpp", "CMI" = "kba_cmi")
      if (!is.null(crit5_name)) raster_cache[crit5_name] <- crit5_name
      has_cache <- vapply(raster_cache, function(f) all(file.exists(file.path(out_dir, paste0(f, c(".tif", "_4326.tif"))))), logical(1))

      # Layers needed: vector layers always, rasters only when there is no clipped copy
      need <- c("catchments", "stream", "planning region", names(raster_cache)[!has_cache])
      gone <- need[!file.exists(vapply(need, function(l) data_file(project_dir, l), character(1)))]
      if (length(gone) > 0) {
        showModal(modalDialog(
          title = "Project layers not found",
          tags$p("These input layers are missing from the project's data folder:"),
          tags$ul(lapply(gone, tags$li)),
          if (file.exists(file.path(project_dir, "data/layer_paths.csv")))
            tags$p("This project was created from a CSV with file paths. Its layers are copied into the project when it is opened,",
                   "but these could not be found at the paths in data/layer_paths.csv. Put them back (or correct the paths), then reopen the project."),
          easyClose = TRUE,
          footer = modalButton("OK")
        ))
        return()
      }

      # Vector layers
      rv$layers_rv$catchments   <- read_vector(project_dir, "catchments")
      rv$layers_rv$streams      <- read_vector(project_dir, "stream")
      rv$layers_rv_4326$streams <- rv$layers_rv$streams %>% st_transform(4326)
      rv$layers_rv$planreg      <- read_vector(project_dir, "planning region")
      rv$layers_rv_4326$planreg <- rv$layers_rv$planreg %>% st_transform(4326)

      pas_sf <- read_vector(project_dir, "protected areas")   # optional
      if (!is.null(pas_sf)) {
        rv$layers_rv$pas_sf      <- pas_sf
        rv$layers_rv_4326$pas_sf <- sf::st_transform(pas_sf, 4326)
      }
      refarea <- read_vector(project_dir, "reference area")   # optional
      if (!is.null(refarea)) rv$refarea_reactive(refarea)

      # Rasters (and the custom criterion)
      rv_name <- c("LCC" = "lcc", "LED" = "led", "GPP" = "gpp", "CMI" = "cmi")
      if (!is.null(crit5_name)) {
        rv_name[crit5_name] <- "criteria5"
        rv$criteria5name(crit5_name)
      }
      for (r in names(rv_name)) {
        if (has_cache[[r]]) {
          rv$layers_rv[[rv_name[[r]]]]      <- terra::rast(file.path(out_dir, paste0(raster_cache[[r]], ".tif")))
          rv$layers_rv_4326[[rv_name[[r]]]] <- terra::rast(file.path(out_dir, paste0(raster_cache[[r]], "_4326.tif")))
        } else {
          rv$layers_rv[[rv_name[[r]]]] <- terra::rast(data_file(project_dir, r))
        }
      }
  }

  observeEvent(input$confirm_project, {
    reset_criteria(rv)  # new project: criteria rasters and legends must be redrawn

    # Desktop with no project in the output directory: only "new" is offered
    choice <- if (!SERVER_MODE && length(subprojects()) == 0) "new" else input$project_choice
    req(choice)

    if (choice == "new") {
      req(input$new_project)
      create_project(input$new_project)
    } else if (choice == "existing") {
      req(input$existing_project)
      open_project(input$existing_project)
    } else if (choice == "upload") {
      if (is.null(input$project_zip)) {
        show_message("No project selected", "Please select the .zip of a project saved with 'Download project (.zip)', then confirm.")
        return()
      }
      project_dir <- tryCatch(
        unzip_project(input$project_zip$datapath, input$project_zip$name, rv$dirpath(), replace = !PERSISTENT),
        error = function(e) {
          show_message("The project could not be opened", conditionMessage(e))
          NULL
        })
      if (!is.null(project_dir)) {
        open_project(basename(project_dir))
        renamed_from <- attr(project_dir, "renamed_from")
        if (!is.null(renamed_from)) {
          show_message("Project loaded under a new name",
                       paste0("A project named '", renamed_from, "' already exists in your folder, so the .zip was loaded as '",
                              basename(project_dir), "'."))
        }
      }
    }
  })
  
  # reactive UI on new project
  output$newproject_ui <- renderUI({
    req(project_is_new())
    # Server: the app can't reach file paths on the user's computer, so layers must be uploaded
    source_choices <- if (SERVER_MODE) list("Upload individual layer" = "indUpload")
                      else list("Use csv with file pathways" = "useCSV", "Upload individual layer" = "indUpload")
    tagList(
      radioButtons("setUpload", "Set the source for spatial dataset:",
                   choices = source_choices,
                   selected = if (SERVER_MODE) "indUpload" else character(0),
                   inline = FALSE),
      conditionalPanel(
        condition="input.setUpload=='useCSV'",
        div(style = "margin-top: -20px;",fileInput("csv_file", "Upload CSV file", accept = ".csv"))
      ),
      conditionalPanel(
        condition=" input.setUpload=='indUpload'",
        div(style = "margin-top: -20px;",fileInput(inputId = "upload_catch", label = "Catchments dataset", multiple = TRUE)),
        div(style = "margin-top: -30px;",fileInput(inputId = "upload_stream", label = "Streams dataset", multiple = TRUE)),
        div(style = "margin-top: -30px;",fileInput(inputId = "upload_planreg", label = "Planning region", multiple = TRUE)),
        div(style = "margin-top: -30px;",fileInput(inputId = "upload_lcc", label = "LCC", multiple = FALSE)),
        div(style = "margin-top: -30px;",fileInput(inputId = "upload_led", label = "LED", multiple = FALSE)),
        div(style = "margin-top: -30px;",fileInput(inputId = "upload_cmi", label = "CMI", multiple = FALSE)),
        div(style = "margin-top: -30px;",fileInput(inputId = "upload_gpp", label = "GPP", multiple = FALSE)),
        div(style = "margin-top: -30px;",fileInput(inputId = "upload_custom", label = "Custom criteria", multiple = FALSE))
      ),
      # Nothing is read when a file is selected: the layers are read and checked on Confirm
      conditionalPanel(
        condition = "input.setUpload=='useCSV' || input.setUpload=='indUpload'",
        div(style = "margin-top: -10px;",
            actionButton("confirm_layers", "Confirm upload", 
                         class = "btn-warning", style = "width:200px"))
      )
    )
  })
  
  ################################################################################################
  # Validate csv
  required_layers <- c("catchments", "stream", "planning region", "CMI", "GPP", "LCC", "LED")
  
  # Reactive function to validate the input file
  validate_csv <- function(csv_file){
    csv_data <- read.csv(csv_file$datapath)
    missing <- csv_data$Path[!file.exists(csv_data$Path)]
    # Find non-existing path
    if (length(missing) > 0) {
      bad_layers <- csv_data$Layer[!file.exists(csv_data$Path)]
      return(
        paste(
          "The following layer paths do not exist:",
          paste(bad_layers, collapse = ", ")
        )
      )
    }
    
    # Find missing layers
    missing_layers <- setdiff(required_layers, csv_data$Layer)
    if (length(missing_layers) > 0) {
      return(
        paste("The uploaded CSV is missing the following layers:",
              paste(missing_layers, collapse = ", "))
        
      )
    }
    return()
  }
  
  ################################################################################################
  # Confirm upload (CSV or individual layers)
  # Nothing is read when a file is selected. On Confirm, every layer is read into local variables
  # and checked, in this order, stopping at the first problem with a single pop-up:
  #   1. required layers provided and readable
  #   2. required columns in the catchments
  #   3. same projection for all layers
  # Only when everything passes are the layers stored in rv (which then shows the intactness
  # selection, draws the map, ...). A failed check leaves nothing half-loaded.
  required_catch_cols <- c("Isolated", "length_m", "FDA_M", "Area_land", "Area_water", "Area_total",
                           "CATCHNUM", "ORDER1", "ORDER2", "ORDER3", "BASIN", "SKELUID", "STRAHLER")

  show_upload_error <- function(title, msg) {
    showModal(modalDialog(title = title, msg, easyClose = TRUE, footer = modalButton("OK")))
  }

  # Warning about catchments removed at confirm: shown once the map has closed its loading pop-up
  clip_warning <- reactiveVal(NULL)

  observeEvent(input$confirm_layers, {
    req(input$setUpload, rv$outdir())
    clip_warning(NULL)

    showModal(modalDialog(title = "Reading and checking layers. Please wait...", footer = NULL))

    pas_sf    <- NULL
    refarea   <- NULL
    criteria5 <- NULL
    crit5name <- NULL
    csv_data  <- NULL

    ## 1. Read the layers ----
    if (input$setUpload == "useCSV") {
      if (is.null(input$csv_file)) {
        show_upload_error("No CSV selected", "Please select the CSV file with the layer pathways, then confirm.")
        return()
      }
      error_msg <- validate_csv(input$csv_file)   # paths exist + required layers listed
      if (!is.null(error_msg)) {
        show_upload_error("Invalid layer path", error_msg)
        return()
      }
      csv_data <- read.csv(input$csv_file$datapath)

      # More than one custom layer?
      known_layers <- c("CMI", "LED", "GPP", "LCC", "catchments", "stream", "planning region", "protected areas", "reference area")
      unexpected_layers <- csv_data$Layer[!csv_data$Layer %in% known_layers]
      if (length(unexpected_layers) > 1) {
        show_upload_error("Provided layer csv pathways include more than one custom layer.",
                          "The app allows only one custom layer at the moment. Please fix the csv.")
        return()
      }

      # read_*_from_csv show their own pop-up and stop (req(FALSE)) if a layer can't be read
      catchments <- read_shp_from_csv(input$csv_file, "catchments")
      streams    <- read_shp_from_csv(input$csv_file, "stream")
      planreg    <- read_shp_from_csv(input$csv_file, "planning region")
      if ("protected areas" %in% csv_data$Layer) pas_sf  <- read_shp_from_csv(input$csv_file, "protected areas")
      if ("reference area"  %in% csv_data$Layer) refarea <- read_shp_from_csv(input$csv_file, "reference area")

      lcc <- read_tif_from_csv(input$csv_file, "LCC")
      led <- read_tif_from_csv(input$csv_file, "LED")
      gpp <- read_tif_from_csv(input$csv_file, "GPP")
      cmi <- read_tif_from_csv(input$csv_file, "CMI")
      if (length(unexpected_layers) == 1) {
        crit5name <- unexpected_layers
        criteria5 <- read_tif_from_csv(input$csv_file, crit5name)
      }

    } else {
      # Required uploads present?
      required_uploads <- c("Catchments" = "upload_catch", "Streams" = "upload_stream", "Planning region" = "upload_planreg",
                            "LCC" = "upload_lcc", "LED" = "upload_led", "GPP" = "upload_gpp", "CMI" = "upload_cmi")
      not_uploaded <- names(required_uploads)[vapply(required_uploads, function(id) is.null(input[[id]]), logical(1))]
      if (length(not_uploaded) > 0) {
        show_upload_error("Missing layer(s)",
                          paste("Please select the following layer(s) before confirming:", paste(not_uploaded, collapse = ", ")))
        return()
      }

      # read_*_from_upload show their own pop-up and return NULL if a layer can't be read
      catchments <- read_shp_from_upload(input$upload_catch, "Catchments");        req(catchments)
      streams    <- read_shp_from_upload(input$upload_stream, "Streams");          req(streams)
      planreg    <- read_shp_from_upload(input$upload_planreg, "Planning region"); req(planreg)

      lcc <- read_tif_from_upload(input$upload_lcc); req(lcc)
      led <- read_tif_from_upload(input$upload_led); req(led)
      gpp <- read_tif_from_upload(input$upload_gpp); req(gpp)
      cmi <- read_tif_from_upload(input$upload_cmi); req(cmi)
      if (!is.null(input$upload_custom)) {
        crit5name <- sub("\\..*$", "", input$upload_custom$name)
        criteria5 <- read_tif_from_upload(input$upload_custom); req(criteria5)
      }
    }

    ## 2. Required columns in the catchments ----
    missing_cols <- check_colnames(catchments, required_catch_cols)
    if (length(missing_cols) > 0) {
      show_upload_error("Missing required column",
                        paste0("In the catchments layer, the following column(s) are missing: ", paste(missing_cols, collapse = ", "),
                               ". Please fix the catchments layer outside the app, then confirm again."))
      return()
    }

    ## 3. Same projection for all layers ----
    crs_layers <- list(
      "Catchments" = catchments, "Streams" = streams, "Planning region" = planreg,
      "Protected areas" = pas_sf, "Reference area" = refarea,
      "LCC" = lcc, "LED" = led, "GPP" = gpp, "CMI" = cmi
    )
    if (!is.null(criteria5)) crs_layers[[crit5name]] <- criteria5
    if (!check_crs_consistency(crs_layers)) return()   # pop-up shown by check_crs_consistency

    ## 4. Catchments within the planning region ----
    # Keep only the catchments inside the planning region, so that KBAs stay inside it and inside the
    # criteria rasters (clipped to reference area + planning region). Catchments are never cut: their
    # attributes (areas, lengths, ...) describe the whole catchment. A catchment crossing the boundary
    # by at most OUTSIDE_TOLERANCE of its area is kept (slivers where the two layers' boundaries differ).
    OUTSIDE_TOLERANCE <- 0.01
    region <- st_union(st_make_valid(st_geometry(planreg)))
    inside   <- lengths(st_covered_by(catchments, region)) > 0
    overlaps <- lengths(st_relate(catchments, region, pattern = "T********")) > 0  # interiors intersect
    cross <- which(overlaps & !inside)                                             # crossing the boundary
    if (length(cross) > 0) {
      g <- st_geometry(catchments)[cross]
      share_out <- 1 - as.numeric(st_area(st_intersection(g, region))) / as.numeric(st_area(g))
      inside[cross] <- share_out <= OUTSIDE_TOLERANCE
    }
    if (!any(inside)) {
      show_upload_error("Catchments outside the planning region",
                        "None of the catchments are inside the planning region. Please check both layers, then confirm again.")
      return()
    }
    if (!all(inside)) {
      n_out   <- sum(!overlaps)
      n_cross <- sum(overlaps & !inside)
      catchments <- catchments[inside, ]
      clip_warning(paste0(n_out + n_cross, " of the ", length(inside), " catchments were removed because they are not inside the planning region (",
                          n_out, " outside it, ", n_cross, " crossing its boundary). ",
                          "KBAs are built from the ", nrow(catchments), " catchments inside the planning region."))
    }

    ## 5. Everything passed: store ----
    if (!is.null(pas_sf)) {
      if (!"PA_ID" %in% colnames(pas_sf)) pas_sf$PA_ID <- seq_len(nrow(pas_sf))
      if (!"NAME"  %in% colnames(pas_sf)) pas_sf$NAME  <- NA_character_
    }

    # Save every layer in data/ (CSV or uploads alike): the project is opened from there (global.R, data_file)
    project_dir <- rv$outdir()
    data_dir <- file.path(project_dir, "data")
    # These layers replace the ones of an earlier confirm (a different custom criterion would stay otherwise)
    old_files <- list.files(data_dir, pattern = "\\.(rds|tif|shp|shx|dbf|prj|cpg)$|^layer_(paths|sources)\\.csv$", full.names = TRUE)
    sources <- unlist(lapply(list(lcc, led, gpp, cmi, criteria5), function(r) if (!is.null(r)) terra::sources(r)))
    keep <- normalizePath(old_files, winslash = "/") %in% normalizePath(sources[nzchar(sources)], winslash = "/", mustWork = FALSE)
    unlink(old_files[!keep])
    if (!is.null(csv_data)) {
      write.csv(csv_data, file.path(data_dir, "layer_sources.csv"), row.names = FALSE)  # record of the source files only
    }
    save_vector(catchments, project_dir, "catchments")   # clipped to the planning region in step 4
    save_vector(streams,    project_dir, "stream")
    save_vector(planreg,    project_dir, "planning region")
    if (!is.null(pas_sf))  save_vector(pas_sf,  project_dir, "protected areas")
    if (!is.null(refarea)) save_vector(refarea, project_dir, "reference area")
    lcc <- save_raster(lcc, project_dir, "LCC")   # rasters now read from their copy in data/
    led <- save_raster(led, project_dir, "LED")
    gpp <- save_raster(gpp, project_dir, "GPP")
    cmi <- save_raster(cmi, project_dir, "CMI")
    if (!is.null(criteria5)) criteria5 <- save_raster(criteria5, project_dir, crit5name)

    streams_redrawn <- !identical(isolate(rv$layers_rv$streams), streams)  # same layer: the map is not redrawn
    rv$layers_rv$catchments   <- catchments
    rv$layers_rv$streams      <- streams
    rv$layers_rv_4326$streams <- streams %>% st_transform(4326)
    rv$layers_rv$planreg      <- planreg
    rv$layers_rv_4326$planreg <- planreg %>% st_transform(4326)

    rv$layers_rv$pas_sf      <- pas_sf
    rv$layers_rv_4326$pas_sf <- if (!is.null(pas_sf)) sf::st_transform(pas_sf, 4326) else NULL

    rv$refarea_reactive(refarea)
    if (!is.null(refarea)) {
      st_write(refarea, dsn = file.path(rv$outdir(), "output/KBA_analysis.gpkg"), layer = "reference area",
               driver = "GPKG", append = FALSE, quiet = TRUE)
    }

    rv$layers_rv$lcc <- lcc
    rv$layers_rv$led <- led
    rv$layers_rv$gpp <- gpp
    rv$layers_rv$cmi <- cmi

    if (!is.null(criteria5)) {
      rv$criteria5name(crit5name)
      rv$layers_rv$criteria5 <- criteria5
      updateSliderInput(session = getDefaultReactiveDomain(), "slidecrit5", label = crit5name)
      updateSliderInput(session = getDefaultReactiveDomain(), "slideNETcrit5", label = crit5name)
    }

    # Close "Reading and checking layers"; the intactness selection now appears
    # (the map observers show and close their own "Please wait" pop-up, then show clip_warning)
    removeModal()
    if (!streams_redrawn && !is.null(clip_warning())) {
      # No map pop-up will follow: show the warning now
      showModal(modalDialog(title = "Catchments clipped to the planning region", clip_warning(),
                            easyClose = TRUE, footer = modalButton("OK")))
      clip_warning(NULL)
    }
  })

  ################################################################################################
  # Layers uploaded after the Confirm (protected areas here, reference area in Assess/Builder tabs)
  # check_new_layer: compare the projection of a newly uploaded layer with the layers already loaded.
  # Stops the observer (after the pop-up listing the projections) if it differs, so it is not stored.
  # replaces: name of a loaded layer the new one replaces (left out of the comparison)
  check_new_layer <- function(name, layer, replaces = NULL) {
    req(layer)
    layers <- input_layers(rv)
    layers[replaces] <- NULL
    layers[[name]] <- layer
    req(check_crs_consistency(layers))
  }

  # Protected areas (optional, uploaded after the main layers): checked against the loaded layers
  observeEvent(input$upload_pas, {
    pas_sf <- read_shp_from_upload(input$upload_pas, "Protected areas")
    check_new_layer("Protected areas", pas_sf)
    n <- nrow(pas_sf)
    if (!"PA_ID" %in% colnames(pas_sf)) {
      pas_sf$PA_ID <- seq_len(n)
    }
    if (!"NAME" %in% colnames(pas_sf)) {
      pas_sf$NAME <- NA_character_
    }
    save_vector(pas_sf, rv$outdir(), "protected areas")
    rv$layers_rv$pas_sf <- pas_sf
    rv$layers_rv_4326$pas_sf <- sf::st_transform(pas_sf, 4326)
  })
  
  ####################################################################################################
  # Map viewer
  ####################################################################################################
  #Control legend
  init_legend <- c("Intact areas")
  rv$overlayGroups(init_legend)
  
  observeEvent(rv$layers_rv$planreg, {
    # Catchments and planning region are stored together on Confirm, after their checks
    req(rv$layers_rv$catchments)
    req(rv$layers_rv$planreg)
    planreg_4326 <- rv$layers_rv_4326$planreg
    
    legend <- c(rv$overlayGroups(), "Planning region")
    rv$overlayGroups(legend)
    map_bounds1 <- planreg_4326 %>% st_bbox() %>% as.character()
    
    leafletProxy("map") %>%
      fitBounds(map_bounds1[1], map_bounds1[2], map_bounds1[3], map_bounds1[4]) %>%
      addPolygons(data=planreg_4326, color='black', fill = F, weight=3, group="Planning region", options = leafletOptions(pane = "ground")) %>%
      addLayersControl(position = "topright",
                       baseGroups=c("Esri.WorldTopoMap", "Esri.WorldImagery", "Blank Background"),
                       overlayGroups = rv$overlayGroups(),
                       options = layersControlOptions(collapsed = FALSE))
    
    if(!is.null(rv$kba_sf_reactive())){
      kba_4326 <- st_transform(rv$kba_sf_reactive(), 4326)
      overlayGroups <- rv$overlayGroups()
      overlayGroups <- c(overlayGroups, "Potential KBAs")
      
      leafletProxy("map") %>%
        addPolygons(data=kba_4326, color = 'black', fillColor = "transparent", fillOpacity = 0, weight = 2,  group="Potential KBAs", options = leafletOptions(pane = "over")) %>%
        addLayersControl(position = "topright",
                         baseGroups=c("Esri.WorldTopoMap", "Esri.WorldImagery", "Blank Background"),
                         overlayGroups = overlayGroups,
                         options = layersControlOptions(collapsed = FALSE))
      rv$overlayGroups(overlayGroups)
    }
  })
  
  # STREAMS
  observeEvent(rv$layers_rv$streams, {
    req(rv$layers_rv$planreg)
    req(rv$layers_rv$streams)
    
    # show pop-up ...
    showModal(modalDialog(
      title = "Uploading layers. Please wait...",
      easyClose = TRUE,
      footer = NULL)
    )
    
    stream_4326 <- rv$layers_rv_4326$streams
    legend <- c(rv$overlayGroups(), "Streams")
    rv$overlayGroups(legend)
    
    leafletProxy("map") %>%
      addPolylines(data=stream_4326, color='#0066FF', weight=1.2, group="Streams", options = leafletOptions(pane = "ground")) %>%
      addLayersControl(position = "topright",
                       baseGroups=c("Esri.WorldTopoMap", "Esri.WorldImagery", "Blank Background"),
                       overlayGroups = rv$overlayGroups(),
                       options = layersControlOptions(collapsed = FALSE))  %>%
      hideGroup(c("Streams")) 
    
    #Remove modal after rendering
    session$sendCustomMessage("remove_modal_js", list())

  })

  # CATCHMENTS: the catchments kept at confirm (inside the planning region), turned off but listed in
  # the layer control, so the user can see which catchments the KBAs are built from
  observeEvent(rv$layers_rv$catchments, {
    req(rv$layers_rv$catchments)
    catch_4326 <- rv$layers_rv$catchments %>%
      st_geometry() %>%
      st_simplify(preserveTopology = TRUE, dTolerance = 100) %>%   # display only (CRS units, m): lighter for the browser
      st_transform(4326)
    rv$overlayGroups(union(rv$overlayGroups(), "Catchments"))

    leafletProxy("map") %>%
      clearGroup("Catchments") %>%
      addPolygons(data = catch_4326, color = "#7f7f7f", weight = 0.6, fill = FALSE, group = "Catchments",
                  options = leafletOptions(pane = "ground")) %>%
      addLayersControl(position = "topright",
                       baseGroups = c("Esri.WorldTopoMap", "Esri.WorldImagery", "Blank Background"),
                       overlayGroups = rv$overlayGroups(),
                       options = layersControlOptions(collapsed = FALSE)) %>%
      hideGroup("Catchments")
  })

  # PROTECTED AREAS
  # -calculate dci + render
  observeEvent(list(rv$layers_rv$pas_sf, input$intactColname), {
    req(rv$layers_rv$pas_sf,
        input$intactColname,
        input$intactColname != "Please select")
    
    # Faire un test PA_ID et Name 
    legend <- c(rv$overlayGroups(), "Protected areas")
    rv$overlayGroups(legend)
    
    showModal(modalDialog(
      title = "Calculating hydrology metrics on protected areas. Please wait...",
      easyClose = TRUE,
      footer = NULL)
    )
    switch_dci <- TRUE
    
    if(file.exists(file.path(rv$outdir(), "output/KBA_analysis.gpkg"))){
      gpkg_path <- file.path(rv$outdir(), "output/KBA_analysis.gpkg")
      layers <- sf::st_layers(gpkg_path)$name
      if("protected_areas" %in% layers){
        pas <- st_read(dsn = file.path(rv$outdir(), "output/KBA_analysis.gpkg"), layer = "protected_areas")
        rv$layers_rv$pas_sf <- pas
        switch_dci <- FALSE
      }
    }
    
    if(switch_dci){
      required_cols <- c("area_km2", "AWI","dci")
      pas <-rv$layers_rv$pas_sf
      pas_colnames <- colnames(pas)
      
      if (any(!required_cols %in% pas_colnames)) {
        catchments <- rv$layers_rv$catchments
        pas_sf <- pas %>%
          mutate(network = sprintf("PA_%03d", row_number()),
                 area_km2 = st_area(.)/1000000)
        
        pas_catch <- st_intersection(pas_sf, catchments)
        area_catch <- pas_catch %>%
          mutate(catch_awi = as.numeric(st_area(.)) * .[[input$intactColname]]) %>%
          st_drop_geometry() %>%
          group_by(network) %>%
          summarize(intact_km2 = sum(catch_awi, na.rm = TRUE)/1000000)
        pas <- merge(pas_sf[,c("network", "NAME", "area_km2")], area_catch[,c("network", "intact_km2")], by = "network", all.x = TRUE)
        pas$AWI <- round(pas$intact_km2/pas$area_km2, 3)
        
        pas$dci <- calc_dci(conservation_areas_sf = pas, stream_sf = rv$layers_rv$streams)
      }
      
      if (any(!c("up_km2", "up_AWI") %in% pas_colnames)){
        catchments <- rv$layers_rv$catchments
        results_list <- list()
        
        # Compute upstream catchments for all polygons (if possible)
        upstream_catchments_list <- lapply(1:nrow(pas), function(i) {
          get_upstream_catchments(pas[i, ], "network", catchments)
        })
        
        # Use mapply to iterate and return the results efficiently
        results_list <- mapply(function(pa_id, upstream_list) {
          if (nrow(upstream_list) == 0) return(NULL)
          
          # Filter catchments for upstream list
          area_intact <- catchments[catchments$CATCHNUM %in% upstream_list[[pa_id]], ] %>%
            st_drop_geometry() %>%
            mutate(up_cAWI = as.numeric(Area_total * .[[input$intactColname]]), 
                   network = pa_id) %>%
            group_by(network) %>%
            summarize(up_intactkm2 = sum(up_cAWI, na.rm = TRUE)/1000000, .groups = "drop")
          
          # Dissolve and merge upstream areas
          upstream_area <- dissolve_catchments_from_table(catchments, upstream_list, "network")
          
          upstream_area <- upstream_area %>%
            st_buffer(dist = 20) %>% 
            st_buffer(dist = -20)
          
          upstream_area <- upstream_area %>%
            left_join(area_intact[, c("network", "up_intactkm2")], by = "network") %>%
            mutate(up_km2 = st_area(.)/1000000,
                   up_AWI = round(up_intactkm2 / as.numeric(up_km2), 3))
          
          return(upstream_area)
        }, pa_id = pas$network, upstream_list = upstream_catchments_list, SIMPLIFY = FALSE)
        
        pas_up <- do.call(rbind, results_list)
        gpkg <- file.path(rv$outdir(), "output/KBA_analysis.gpkg")

        if (!is.null(pas_up)) {
          # Export and add upstream attributes to the PAs
          st_write(pas_up, dsn = gpkg, layer = "protected_areas_upstream", driver = "GPKG", append = FALSE)
          pas_up_att <- pas_up %>% st_drop_geometry()
          pas <- pas %>%
            left_join(pas_up_att[, c("network", "up_km2", "up_AWI")], by = "network")
        } else {
          # No PA has an upstream area: no upstream layer (remove one left from an earlier upload)
          if ("protected_areas_upstream" %in% gpkg_layers(rv$outdir())) {
            sf::st_delete(gpkg, layer = "protected_areas_upstream", quiet = TRUE)
          }
          pas$up_km2 <- NA_real_
          pas$up_AWI <- NA_real_
        }
        # PAs without upstream (some or all): 0, as for networks
        pas <- pas %>%
          mutate(up_km2 = dplyr::coalesce(as.numeric(up_km2), 0),
                 up_AWI = dplyr::coalesce(as.numeric(up_AWI), 0))
      }
      st_write(pas, dsn = file.path(rv$outdir(), "output/KBA_analysis.gpkg"), layer = "protected_areas", driver = "GPKG", append = FALSE) 
    }

    pas_4326 <- pas %>% st_transform(4326)
    
    leafletProxy("map") %>%
      addPolygons(data=pas_4326, color='#6b4b38', fillOpacity = 0.6, weight=2, layerId = pas_4326$network, popup = ~network, group="Protected areas", options = leafletOptions(pane = "over")) %>% 
      addLayersControl(position = "topright",
                       baseGroups=c("Esri.WorldTopoMap", "Esri.WorldImagery", "Blank Background"),
                       overlayGroups = rv$overlayGroups(),
                       options = layersControlOptions(collapsed = FALSE))  %>%
      hideGroup(c("Streams"))
    
    removeModal()
    rv$pas_ready(TRUE)
  }, ignoreInit = TRUE)
  
  # Reference area or custom criterion changed: criteria rasters and legends must be redrawn
  observeEvent(list(rv$refarea_reactive(), rv$criteria5name()), {
    reset_criteria(rv)
  }, ignoreInit = TRUE)

  # Criteria shown in the layer control: the 4 standard ones + the custom criterion (if any)
  observe({
    rv$legendcrit(c("CMI", "LED", "GPP", "LCC", rv$criteria5name()))
  })

  observeEvent(rv$refarea_reactive(), {
    req(rv$refarea_reactive())

    legend <- c(rv$overlayGroups(), "Reference area")
    rv$overlayGroups(legend)
    
    refarea_4326 <- st_transform(rv$refarea_reactive(), 4326)
    
    leafletProxy("map") %>%
      addPolygons(data=refarea_4326, color='red', fill = F, weight=3, group="Reference area", options = leafletOptions(pane = "ground")) %>%
      addLayersControl(position = "topright",
                       baseGroups=c("Esri.WorldTopoMap", "Esri.WorldImagery", "Blank Background"),
                       overlayGroups = rv$overlayGroups(),
                       options = layersControlOptions(collapsed = FALSE))  %>%
      hideGroup(c("Streams"))
  }, once = TRUE)
  
  observeEvent(input$remove_modal, {
    removeModal()
    updateActionButton(session, "confirm_project", label = "Confirmed", icon = icon("check", lib = "font-awesome"))
    if (!is.null(clip_warning())) {
      showModal(modalDialog(title = "Catchments clipped to the planning region", clip_warning(),
                            easyClose = TRUE, footer = modalButton("OK")))
      clip_warning(NULL)
    }
  })
  
  ####################################################################################################
  # -Render bottom PAs statistics table
  ####################################################################################################
  outtabPA <- reactive({
    req(input$tabs == 'tabUpload')
    req(rv$pas_ready())
    
    pas <- st_read(dsn = file.path(rv$outdir(), "output/KBA_analysis.gpkg"), layer = "protected_areas") %>%
      st_drop_geometry()
    
    final <- pas %>%
      mutate(PA_ID = network,
             Name = NAME,
             'Area (km2)' = round(area_km2,3),
             'AWI (%)' = AWI,
             DCI = dci, 
             'Upstream area (km2)' = round(up_km2,3),
             'Upstream AWI (%)' = up_AWI) %>%
      dplyr::select(PA_ID, Name, 'Area (km2)', 'AWI (%)', DCI, 'Upstream area (km2)', 'Upstream AWI (%)')
    
    return(final)
  })
  
  output$pastbl <- DT::renderDT({
    req(input$tabs == 'tabUpload')
    req(rv$pas_ready())
    # Get the reactive data and the selected polygon ID
    table_data <- outtabPA()
    selected_id <- rv$selected_polygon()
    if (is.null(selected_id)) {selected_id <- ""}  # Default to no selection if nothing is clicked
    
    # Create a vector of background colors
    highlight_colors <- ifelse(
      table_data$PA_ID == selected_id,  # Match the selected polygon ID
      "yellow",  # Highlight the matching row
      "white"    # Default background for other rows
    )
    
    # Create the datatable and apply conditional highlight on selected
    datatable(table_data, caption = 'Protected areas statistics', rownames = FALSE, options = list(dom = 'tip', scrollX = TRUE, pageLength = 5),
              class = "compact") %>%
      formatStyle('PA_ID', target = 'row', backgroundColor = styleEqual(
        table_data$PA_ID,  
        highlight_colors))  # Apply corresponding background colors
  })
}
