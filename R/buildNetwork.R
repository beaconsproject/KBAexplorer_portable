buildNetServer <- function(input, output, session, rv){
  
  observeEvent(input$tabs, {
    req(input$tabs == "tabNET", rv$outdir())
    
    layers  <- gpkg_layers(rv$outdir())
    rep_kba <- layers[grepl("^(KBAs_reduced)", layers)]
    pas_ls <- layers[grepl("^protected_areas", layers) & !grepl("protected_areas_upstream", layers)]
    net_list <- c(rep_kba, pas_ls)
    if (length(rep_kba) > 0) { 
      updatePickerInput(session = getDefaultReactiveDomain(), "KBArep", choices = net_list, selected = net_list[1])
      kba_sf <- st_read(dsn = file.path(rv$outdir(), "output/KBA_analysis.gpkg"), layer = net_list[1])
    } else{
      showModal(modalDialog(
        title = "Layers missing", "You need to create KBAs using Builder or upload Protected areas prior to build a network.",
        easyClose = TRUE,
        footer = modalButton("OK"))
      )
      return()
    }
    output$pasInclude <- renderUI({
      if (!is.null(rv$layers_rv$pas_sf)) {
        # If criteria5 is NULL, render the sliderInput with disabled = TRUE
        div(style = "margin-top: -30px;",checkboxInput("forcePAs", label = "Include all PAs in the network", value = F))
      }
    })
  })
    
  observeEvent(input$KBArep, {
    req(input$KBArep)
    
    showModal(modalDialog(
      title = "Mapping potential KBAs", "Please wait...",
      easyClose = TRUE,
      footer = modalButton("OK"))
    )
    
    kba_sf <- st_read(dsn = file.path(rv$outdir(), "output/KBA_analysis.gpkg"), layer = input$KBArep)
    
    if(input$KBArep != rv$mapped_kba_layer()){
      kba_sf_4326 <- st_transform(kba_sf, 4326) %>% st_simplify(dTolerance = 0.001)
      leafletProxy("map") %>%
        clearGroup("Potential KBAs (reduced)") %>%
        clearGroup("Potential KBAs") %>%
        addPolygons(data=kba_sf_4326, color = 'black', fillColor = "transparent", fillOpacity = 0, weight = 2,  group="Potential KBAs", options = leafletOptions(pane = "over")) %>%
        addLayersControl(position = "topright",
                         baseGroups=c("Esri.WorldTopoMap", "Esri.WorldImagery" , "Blank Background"),
                         overlayGroups = c(rv$overlayGroups(), "Potential KBAs"),
                         options = layersControlOptions(collapsed = FALSE)) %>%
        hideGroup(c("Streams"))
      rv$mapped_kba_layer(input$KBArep)
    }
    
    x <- rv$outfreqnet()
    
    x <- x %>% 
      mutate(Count = case_when(Variables == "KBAs" ~  ifelse(!is.null(kba_sf), nrow(kba_sf), NA_integer_),
                               TRUE ~ Count))
    
    layers_info <- st_layers(file.path(rv$outdir(), "output/KBA_analysis.gpkg"))
    layers <- layers_info$name
    if ("protected_areas" %in% layers) {
      pas_sf <- st_read(dsn = file.path(rv$outdir(), "output/KBA_analysis.gpkg"), layer = "protected_areas")
      x <- x %>% 
        mutate(Count = case_when(Variables == "PAs" ~  nrow(pas_sf),
                                 TRUE ~ Count))
    } 
    
    rv$outfreqnet(x)
    removeModal()
  })
  
  observeEvent(input$KBArep, {
    if (input$tabs == "tabNET") {
      layers_info <- st_layers(file.path(rv$outdir(), "output/KBA_analysis.gpkg"))
      layers <- layers_info$name
      # Initialize kba_sf and pas_sf as NULL
      kba_sf <- NULL
      if (!(is.null(input$KBArep))){
        kba_sf <- st_read(dsn = file.path(rv$outdir(), "output/KBA_analysis.gpkg"), layer = input$KBArep)
      } 
      x <- rv$outfreqnet()
      x <- x %>% 
        mutate(Count = case_when(Variables == "KBAs" ~  nrow(kba_sf),
                                 TRUE ~ Count))
      rv$outfreqnet(x)
      
      output$outnetfreq <- renderTable({
        rv$outfreqnet()
      })
    }
  })
  
  observeEvent(input$buildNet, {
    if(input$intactColname == "Please select"){
      showModal(modalDialog(
        title = "Missing intactness column",
        "You must select the column representing the level of intactness in your catchment layer (rangion from 0-1).",
        easyClose = TRUE,
        footer = modalButton("OK")
      ))
      return()
    }
    
    req(input$set_net)
    req(rv$layers_rv$catchments)
    req(!(input$KBArep==""))
    req(rv$refarea_reactive())
    kba_sf <- NULL
    pas_sf <- NULL
    
    n_metrics <- 4L + !is.null(rv$layers_rv$criteria5)
    metric_progress <- .make_metric_progress(n_metrics)
    
    layers_info <- st_layers(file.path(rv$outdir(), "output/KBA_analysis.gpkg"))
    layers <- layers_info$name
    potential_kbas <- st_read(dsn = file.path(rv$outdir(), "output/KBA_analysis.gpkg"), layer = input$KBArep)
    potential_kbas <- potential_kbas %>%
      dplyr::select(network, AWI, area_km2, up_km2, up_AWI, dci)
    
    if ("protected_areas" %in% layers) {
      pas_sf <- st_read(dsn = file.path(rv$outdir(), "output/KBA_analysis.gpkg"), layer = "protected_areas")
    }
    
    if(isTRUE(input$forcePAs)){
      pas_sf <- pas_sf %>%
        dplyr::select(dplyr::any_of(c("network", "AWI", "area_km2", "up_km2", "up_AWI", "dci")))
        
      agg_pa_name <- pas_sf %>%
          dplyr::pull(network) %>%     # Extract the `network` column
          unique() %>%                 # Get unique values
          sort() %>%                   # Sort values (optional)
          paste(collapse = "__")
        
        pas_sf <- pas_sf %>% 
          filter(!network %in% potential_kbas$network)
        
        potential_kbas <- rbind(potential_kbas, pas_sf)
        rv$poly_reactive(potential_kbas)        
    } else {
      agg_pa_name <- NULL
      rv$poly_reactive(potential_kbas)
    }
    
    showModal(modalDialog(
      title = "Processing",
      "Building network. Please wait...",
      footer = NULL
    ))
    
    #Define outdir name
    if(isTRUE(input$forcePAs)){
      netName <- gsub("rep", "", input$KBArep)
      outName <- paste0("net",  netName, "_n", input$set_net, "_includePAs")
    }else{
      netName <- gsub("rep", "", input$KBArep)
      outName <- paste0("net", netName, "_n", input$set_net)
    }
    network_dir <- paste0("output/plot/", outName)
    rv$netDir(network_dir)
    
    # Raise warning on `input$set_net`
    if (is.null(input$set_net) || as.integer(input$set_net) < 2) {
      if(!isTRUE(input$forcePAs)){
        showModal(modalDialog(
          title = "A minimum of 2 potential KBAs per network is required",
          "Please adjust the network settings to include at least 2 KBAs.",
          easyClose = TRUE,
          footer = modalButton("OK")
        ))
        return() 
      }
    }else if(as.integer(input$set_net) > nrow(rv$poly_reactive())){
      showModal(modalDialog(
        title = "The number of KBAs set per network is above the number of KBAs available.",
        "Please revise the number of KBA per network.",
        easyClose = TRUE,
        footer = modalButton("OK")
      ))
      return()
    }
    
    # New clipped rasters will be created: legends and map rasters must be redrawn
    crit_files <- c("kba_cmi", "kba_led", "kba_gpp", "kba_lcc",
                    if (!is.null(rv$layers_rv$criteria5)) rv$criteria5name())
    crit_files <- c(paste0(crit_files, ".tif"), paste0(crit_files, "_4326.tif"))
    if (!all(file.exists(file.path(rv$outdir(), "output", crit_files)))) {
      reset_criteria(rv)
    }

    extent <- st_union(rv$refarea_reactive(), rv$layers_rv$planreg) %>%     
      st_as_sf() %>%
      st_make_valid() 
    
    # Prep criteria: clipped rasters in output/ (created on the first run, reused afterwards)
    cmi <- prep_criterion(rv, rv$layers_rv$cmi, "kba_cmi", fact = 2,  fun = "mean",  clip_extent = extent)
    led <- prep_criterion(rv, rv$layers_rv$led, "kba_led", fact = 4,  fun = "mean",  clip_extent = extent)
    gpp <- prep_criterion(rv, rv$layers_rv$gpp, "kba_gpp", fact = 4,  fun = "mean",  clip_extent = extent)
    lcc <- prep_criterion(rv, rv$layers_rv$lcc, "kba_lcc", fact = 40, fun = "modal", ignored = c(15, 17),  clip_extent = extent)
    kba_cmi <- cmi$original; cmi_4326 <- cmi$projected
    kba_led <- led$original; led_4326 <- led$projected
    kba_gpp <- gpp$original; gpp_4326 <- gpp$projected
    kba_lcc <- lcc$original; lcc_4326 <- lcc$projected

    kba_criteria5 <- crit5_4326 <- NULL
    if (!is.null(rv$layers_rv$criteria5)) {
      crit5 <- prep_criterion(rv, rv$layers_rv$criteria5, rv$criteria5name(), fact = 4, fun = "mean",  clip_extent = extent)
      kba_criteria5 <- crit5$original; crit5_4326 <- crit5$projected
    }

    # LCC classes found in the analysis raster (used by dissimilarity metrics)
    df_label <- lcc_class_labels(kba_lcc, file.path(rv$outdir(), "output/kba_lcc_classes.csv"))

    layer_to_check <- outName
    if (!layer_to_check %in% layers) {
      potential_kbas <- rv$poly_reactive()
      if(attr(potential_kbas, "sf_column") != "geometry"){
        potential_kbas$geometry <- potential_kbas$geom
      }

      if(isTRUE(input$forcePAs)){
          rep_pas <- layers[grepl("^repPAs", layers)]
          pas_ls <- layers[grepl("^protected_areas", layers) & !grepl("protected_areas_upstream", layers)]
          pas_list <- c(rep_pas, pas_ls)
          if(input$KBArep %in% pas_list){
            k <- nrow(potential_kbas)
            network_names <- gen_network_names(in_names = potential_kbas$network, k = k, force_in = agg_pa_name)
          }else{
            k <- nrow(pas_sf) + as.numeric(input$set_net)
            network_names <- gen_network_names(in_names = potential_kbas$network, k = k, force_in = agg_pa_name)
          }
        }else {
          k <- as.numeric(input$set_net)
          network_names <- gen_network_names(in_names = potential_kbas$network, k = k)
        }
        
        #Check and remove overlapping KBAs. 
        overlaps <- list_overlapping_polygons(conservation_areas_sf = potential_kbas, conservation_areas_id = "network")
        network_names <- network_names[!network_names %in% overlaps]
        
        if(length(network_names)==0){
          showModal(modalDialog(
            title = "Error: Potential KBAs provided can't be used to build networks.",
            " Potential KBAs overlap within the network, which prevent the creation of network.",
            easyClose = TRUE,
            footer = modalButton("OK")
          ))
          return()  # Stop further execution
        }
        
        # Build the list of networks using the conservation area polygons. Each network will become a single feature in the polygon object.
        networks_sf <- build_network_polygons(conservation_areas_sf = potential_kbas, conservation_areas_id = "network", network_list = network_names)
        
        result_awi <- lapply(1:nrow(networks_sf), function(i) {
          # Union NET and intersect  with catchments
          net_diss <- st_union(networks_sf[i,]) 
          area_km2 <- net_diss %>% st_area(.)/1000000
          net_catch <- st_intersection(rv$layers_rv$catchments, net_diss)
          
          #Calculate total area and intactness for NET
          AWI <- net_catch %>%
            mutate(catch_awi = as.numeric(st_area(.)) * .[[input$intactColname]]) %>%
            st_drop_geometry() %>%
            summarize(AWI = sum(catch_awi, na.rm = TRUE) / 1000000) %>%
            pull(AWI)
          
          #Return a tibble
          tibble(network = networks_sf$network[i],
                 area_km2 = round(as.numeric(area_km2),2),
                 AWI = round((AWI/as.numeric(area_km2)),4))
        })
        
        
        # Combine all results into a single dataframe
        net_awi <- bind_rows(result_awi)
        
        networks_sf <- networks_sf %>%
          left_join(net_awi[, c("network", "area_km2", "AWI")], by = "network")
        
        #Upstream
        results_list <- list()
        
        # Compute upstream catchments for all polygons (if possible)
        upstream_list <- lapply(1:nrow(networks_sf), function(i) {
          get_upstream_catchments(networks_sf[i, ], "network", rv$layers_rv$catchments)
        })
        
        # Use mapply to iterate and return the results efficiently
        results_list <- mapply(function(pa_id, upstream_list) {
          if (nrow(upstream_list) == 0) return(NULL)
          
          # Dissolve and merge upstream areas
          net_name <- colnames(upstream_list)
          colnames(upstream_list) <- "network"
          upstream_area <- dissolve_catchments_from_table(rv$layers_rv$catchments, upstream_list, "network", calc_area = TRUE, intactness_id  = input$intactColname)
          upstream_area$network <- net_name
          
          st_agr(upstream_area) <- "constant"
          upstream_area <- upstream_area %>%
            st_buffer(dist = 20) %>% 
            st_buffer(dist = -20) %>%
            dplyr::rename(up_km2 = area_km2,
                          up_AWI = AWI) %>%
            mutate(up_km2 = round(up_km2,2),
                   up_AWI = round(up_AWI,4))
          
          return(upstream_area)
        }, pa_id = networks_sf$network, upstream_list = upstream_list, SIMPLIFY = FALSE)
        
        upstream_network_sf <- do.call(rbind, results_list)
        
        if(!is.null(agg_pa_name)){
          # Remove elements of agg_pa_name from the network string
          upstream_network_sf <- upstream_network_sf  %>% 
            mutate(network = str_remove_all(network, paste(agg_pa_name, collapse = "|")),
                   network = str_replace_all(network, "(__)+", "__"),
                   network = str_replace(network, "^__|__$", ""),
                   network = if_else(network =="", "PAs", paste0(network, "__PAs")))
        }
                
        #Fix network name
        if(!is.null(agg_pa_name)){
          networks_sf <- networks_sf  %>% 
            mutate(network = str_remove_all(network, paste(agg_pa_name, collapse = "|")),
                   network = str_replace_all(network, "(__)+", "__"),
                   network = str_replace(network, "^__|__$", ""),
                   network = if_else(network =="", "PAs", paste0(network, "__PAs")))
          #networks_sf <-networks_sf %>% 
          #  mutate(network = str_replace_all(network, agg_pa_name, "PAs"))                 
        }
        
        if(!is.null(upstream_network_sf)){
          rv$upstream_network_reactive(upstream_network_sf)
          st_write(upstream_network_sf, dsn = file.path(rv$outdir(), "output/KBA_analysis.gpkg"), layer = paste0("upstream_", outName), driver = "GPKG", append = FALSE)
          
          upstream_att <- upstream_network_sf %>%
            st_drop_geometry()
          
          networks_sf <- networks_sf %>%
            left_join(upstream_att[, c("network", "up_km2", "up_AWI")], by = "network")

        }else{
          showModal(modalDialog(
            title = "No upstream area found for those network. Layer KBA_upstream won't be created.",
            easyClose = TRUE,
            footer = modalButton("OK"))
          )
          networks_sf$up_km2 <- NA_real_
          networks_sf$up_AWI <- NA_real_
        }
        networks_sf <- networks_sf %>%
          mutate(up_km2 = dplyr::coalesce(up_km2, 0),
                 up_AWI = dplyr::coalesce(up_AWI, 0))        
        # DCI (ON HOLD)
        #networks_sf$dci <- calc_dci(conservation_areas_sf = networks_sf, stream_sf = streams())
        
        # calculate dissimilarity metric 
        calculation_error <- shiny::withProgress(
          message = "Calculating dissimilarity metrics",
          detail = "Preparing calculation...",
          value = 0,
          {
            tryCatch({
              networks_sf$cmi <- round(calc_dissimilarity(conservation_areas_sf = networks_sf, reserves_id = "network", reference_sf = rv$refarea_reactive(), raster_layer = kba_cmi, raster_type = "continuous", plot_out_dir = file.path(rv$outdir(), network_dir, "cmi"), progress = metric_progress("CMI")),3)
              networks_sf$lcc <- round(calc_dissimilarity(conservation_areas_sf = networks_sf, reserves_id = "network", reference_sf = rv$refarea_reactive(), raster_layer = kba_lcc, raster_type = "categorical", categorical_class_values = df_label$values,
                                               plot_out_dir = file.path(rv$outdir(), network_dir, "lcc"), categorical_class_labels = df_label, progress = metric_progress("LCC")),3)
              networks_sf$led <- round(calc_dissimilarity(conservation_areas_sf = networks_sf, reserves_id = "network", reference_sf = rv$refarea_reactive(), raster_layer = kba_led, raster_type = "continuous", plot_out_dir = file.path(rv$outdir(), network_dir, "led"), progress = metric_progress("LED")),3)
              networks_sf$gpp <- round(calc_dissimilarity(conservation_areas_sf = networks_sf, reserves_id = "network", reference_sf = rv$refarea_reactive(), raster_layer = kba_gpp, raster_type = "continuous", plot_out_dir = file.path(rv$outdir(), network_dir, "gpp"), progress = metric_progress("GPP")),3)
              
              if (!is.null(rv$layers_rv$criteria5)) {
                criteria_name <- rv$criteria5name()
                networks_sf[[criteria_name]] <- round(calc_dissimilarity(conservation_areas_sf = networks_sf, reserves_id = "network", reference_sf = rv$refarea_reactive(), raster_layer = kba_criteria5, raster_type = "continuous", plot_out_dir = file.path(rv$outdir(), network_dir, criteria_name), progress = metric_progress(criteria_name)),3)
              }
              NULL
            }, error = function(e) {
              e
            })
          }
        )
        
        if (inherits(calculation_error, "error")) {
          showModal(modalDialog(
            title = "Error calculating dissimilarity",
            paste( "Possible issues may involve partially overlapping objects or a reserve", "being too small relative to the raster resolution. Code error:",
                   calculation_error$message
            ),
            easyClose = FALSE,
            footer = modalButton("OK")
          ))
          return() 
        }
        st_write(networks_sf, dsn = file.path(rv$outdir(), "output/KBA_analysis.gpkg"), layer = outName, driver = "GPKG", append = FALSE)
        rv$network_reactive(networks_sf)      
      
    }else{
      networks_sf <- st_read(dsn = file.path(rv$outdir(), "output/KBA_analysis.gpkg"), layer = layer_to_check)
      rv$network_reactive(networks_sf)
      rv$upstream_network_reactive(read_upstream(rv$outdir(), paste0("upstream_", outName)))
    }
    
    # Extract unique KBA values for selectInput
    unique_network <- unique(networks_sf$network)
    
    # Update selectInput choices based on filtered KBA values
    updateSelectInput(getDefaultReactiveDomain(), "network", choices = unique_network)
    
    networks_4326 <- st_transform(networks_sf, 4326)
    labelKBA <- rv$reactive_labelKBA()
    #pas_4326 <- pas_sf %>% st_transform(4326)
    
    overlay_groups <- setdiff(rv$overlayGroups(), input$KBA)
    rv$overlayGroups(overlay_groups)
    
    leafletProxy("map") %>%
      clearGroup(labelKBA) %>%
      #clearGroup("Potential KBAs") %>%
      clearGroup("Protected areas") %>%
      clearGroup("Upstream")  # Clear previous highlight

    # Criteria rasters and legends (drawn only once per project)
    draw_criteria(rv, cmi_4326, led_4326, gpp_4326, lcc_4326, crit5_4326)

    leafletProxy("map") %>%
      addLayersControl(position = "topright",
                       baseGroups=c("Esri.WorldTopoMap", "Esri.WorldImagery" , "Blank Background"),
                       overlayGroups = unique(c(rv$overlayGroups(), rv$legendcrit(), rv$criteria5name())),
                       options = layersControlOptions(collapsed = TRUE)) %>%
      hideGroup(c("Streams"))
    
    # Close the modal once processing is done
    removeModal()
    
    # Update specific rows based on a condition or manually
    x <- rv$outfreqnet()
    x <- x %>% 
      mutate(Count = case_when(Variables == "Networks" ~ ifelse(!is.null(networks_4326), nrow(networks_4326), NA_integer_),
                               TRUE ~ Count)  # Keep existing values for other rows
      )
    rv$outfreqnet(x)
       
    # Update max upstream slider
    max_value <- as.integer(max(networks_sf$up_km2, na.rm = TRUE)) + 1
    updateSliderInput(
      session = getDefaultReactiveDomain(), 
      inputId = "slideNETUP", 
      max = max_value
    )
  })

  # Slider for the custom criterion (only when one was uploaded)
  output$slideNETcrit5 <- renderUI({
    req(rv$layers_rv$criteria5, rv$criteria5name())
    div(style = "margin-top: -30px;",
        sliderInput("slideNETcrit5", label = paste0(rv$criteria5name(), ":"),
                    min = 0, max = 1, value = 0.2, step = 0.001, ticks = FALSE))
  })
  
  ################################################################################################
  # Filter Network
  ################################################################################################  
  observeEvent(input$filterNet, {
    req(rv$layers_rv$catchments)
    req(rv$network_reactive())
    
    network_sf <- rv$network_reactive()
    # criteria5: only if the layer has its column (it may have been built before it was uploaded)
    use_crit5 <- !is.null(rv$layers_rv$criteria5) && isTruthy(input$slideNETcrit5) && rv$criteria5name() %in% names(network_sf)
    if(use_crit5){
      network_sf_rep <- filter(network_sf, lcc <= input$slideNETLCC & gpp <= input$slideNETGPP & cmi <= input$slideNETCMI & led <= input$slideNETLED & !!sym(rv$criteria5name()) <=input$slideNETcrit5 & up_km2 <= input$slideNETUP)
    }else{
      network_sf_rep <- filter(network_sf, lcc <= input$slideNETLCC & gpp <= input$slideNETGPP & cmi <= input$slideNETCMI & led <= input$slideNETLED &  up_km2 <= input$slideNETUP)
    }
    
    rv$filtered_rep(network_sf_rep)
    # Nothing passed the filters: disable the download so no empty layer is written
    shinyjs::toggleState("downloadNET", condition = nrow(network_sf_rep) > 0)

    x <- rv$outfreqnet()
    x$Count[x$Variables=="Filtered networks"] <- nrow(network_sf_rep)
    rv$outfreqnet(x) 
    
    if(nrow(network_sf_rep)>0){
      showModal(modalDialog(
        title = "Processing",
        "Filter KBAs based on dissimilarity metrics threshold. Please wait...",
        footer = NULL
      ))
      # Extract unique KBA values for selectInput
      unique_net <- unique(network_sf_rep$network)
      
      # Update selectInput choices based on filtered KBA values
      updateSelectInput(getDefaultReactiveDomain(), "network", choices = unique_net)
      
      # Close the modal once processing is done
      removeModal()
    }else{
      showModal(modalDialog(
        title = "No network reaches those threshold",
        easyClose = TRUE,
        footer = modalButton("OK"))
      )
    }
  })
  
  observeEvent(input$network, {
    req(input$network)
    req(rv$network_reactive())
    
    # Filter the `sf` object to get the selected KBA based on the input value
    selected_net <- rv$network_reactive() %>%
      filter(network == input$network) %>%
      st_transform(4326)  # Make sure it's in the correct coordinate system for Leaflet
    
    # Upstream of the selected network (none if no upstream layer or no upstream for this network)
    up <- rv$upstream_network_reactive()
    selected_up <- if (!is.null(up)) up %>% filter(network == input$network) %>% st_transform(4326)
    has_up <- !is.null(selected_up) && nrow(selected_up) > 0
    rv$overlayGroups(setdiff(rv$overlayGroups(), "Upstream"))  # added to the layer control only when drawn

    #Dynamic label
    if(is.null(rv$reactive_labelNET())){
      rv$reactive_labelNET(input$network)
    }
    labelNET <- rv$reactive_labelNET()
    
    # Highlight the selected KBA on the map
    map <- leafletProxy("map") %>%
      clearGroup(labelNET) %>%
      clearGroup("Upstream") %>%  # Clear previous highlight
      addPolygons(data = selected_net, color = "black",  fillColor = "#989898", fillOpacity = 0.9, weight = 3, layerId = ~network,  # Ensure each polygon has a unique ID
                  group = input$network)
    
    if (has_up) {
      map <- map %>% addPolygons(data = selected_up, color = "blue", fillColor = "blue",
                              fillOpacity = 0.2, weight = 2, group = "Upstream")
    }

    map %>% addLayersControl(position = "topright",
                             baseGroups = c("Esri.WorldTopoMap", "Esri.WorldImagery", "Blank Background"),
                             overlayGroups = unique(c(rv$overlayGroups(), input$network, if (has_up) "Upstream", rv$legendcrit())),
                             options = layersControlOptions(collapsed = TRUE))
      
    rv$reactive_labelNET(input$network)
  })
  
  ####################################################################################################
  # Render Rep Analysis Stats and plot per network
  ####################################################################################################
  observeEvent(input$network, {
    req(input$network)  # Ensure there is a selected KBA
    
    if(is.null(rv$layers_rv$criteria5)){
      # Prepare the table for display
      x <- tibble(
        Variables = c("Area km2", "AWI (%)", "Upstream area km2", "Upstream AWI (%)", 
                      "DCI", "CMI", "GPP", "LED", "LCC"),
        Values = NA
      )
    }else{
      # Prepare the table for display
      x <- tibble(
        Variables = c("Area km2", "AWI (%)", "Upstream area km2", "Upstream AWI (%)", 
                      "DCI", "CMI", "GPP", "LED", "LCC", rv$criteria5name()),
        Values = NA
      )
    }
    
    # Get the filtered polygons and select the one matching the KBA choice
    potential_net <- rv$network_reactive()
    selected_network <- potential_net[potential_net$network == input$network, ]
    
    x$Values[x$Variables == "Area km2"] <- as.numeric(st_area(selected_network))/1000000
    x$Values[x$Variables == "AWI (%)"] <- round(as.numeric(selected_network$AWI) * 100, 3)
    x$Values[x$Variables == "Upstream area km2"] <- selected_network$up_km2
    x$Values[x$Variables == "Upstream AWI (%)"] <- round(as.numeric(selected_network$up_AWI) * 100, 3)
    #(ON HOLD)x$Values[x$Variables == "DCI"] <- round(selected_network$dci, 3)
    x$Values[x$Variables == "DCI"] <- NA
    x$Values[x$Variables == "CMI"] <- selected_network$cmi
    x$Values[x$Variables == "GPP"] <- selected_network$gpp
    x$Values[x$Variables == "LED"] <- selected_network$led
    x$Values[x$Variables == "LCC"] <- selected_network$lcc
    
    if(!is.null(rv$layers_rv$criteria5)){
      x$Values[x$Variables == rv$criteria5name()] <- round(selected_network[[rv$criteria5name()]], 3)
    }
    
    formatted_x <- x %>%
      mutate(
        Values = case_when(
          Variables %in% c("Area km2", "Upstream area km2") ~ as.character(as.integer(Values)),  # No decimals
          Variables %in% c("AWI (%)", "Upstream AWI (%)") ~ formatC(as.numeric(Values), format = "f", digits = 2),  # 2 decimals
          TRUE ~ formatC(as.numeric(Values), format = "f", digits = 3)  # 3 decimals for others
        )
      )
    
    output$outnet <- renderTable({
      formatted_x
    }, digits = 0)  # digits is ignored since we manually formatted the values
    
    #############################
    # Render Rep Analysis PLOT per NET
    # Define a route to serve images from the external directory
    shiny::addResourcePath("imageNET", file.path(rv$outdir(), rv$netDir()))
    
    output$images <- renderUI({
      image_box <- function(title, src, id) {
        tags$div(id = id, class = "image-box",
                 tags$div(class = "image-box-header", tags$span(title),
                          tags$button(type = "button", class = "image-expand-btn", onclick = paste0("toggleImageBox('", id, "')"), title = "Expand image", 
                                      tags$i(class = "fa fa-expand"))),
                 tags$div(class = "image-container", tags$img(src = src, class = "kba-image"))
        )
      }
      
      boxes <- list(image_box("CMI", paste0("imageNET/cmi/", input$network, ".png"), "cmi_box"),
                    image_box("GPP", paste0("imageNET/gpp/", input$network, ".png"), "gpp_box"),
                    image_box("LED", paste0("imageNET/led/", input$network, ".png"), "led_box"),
                    image_box("LCC", paste0("imageNET/lcc/", input$network, ".png"), "lcc_box")
      )
      
      if (!is.null(rv$layers_rv$criteria5)) {
        boxes[[5]] <- image_box(rv$criteria5name(), paste0("imageNET/", rv$criteria5name(), "/", input$network, ".png"), "criteria5_box")
      }
      
      tags$div(class = "image-box-container", boxes)
    })
  })
  
  ################################################################################################
  # Download NET
  ################################################################################################  
  observeEvent(input$downloadNET, {
    filtered_sf_rep <- rv$filtered_rep()
    
    if(is.null(filtered_sf_rep)){
      showModal(modalDialog(
        title = "No filtering has been applied",
        "Please apply filtering prior to save filtered network",
        easyClose = TRUE,
        footer = modalButton("OK")
      ))
      return()
    }
    req(nrow(filtered_sf_rep) > 0)   # never write an empty layer (button is also disabled)
    prefix <- sub("_up.*$", "", input$KBArep)
    
    outName <- paste0("net", prefix, "_n",input$set_net,"_up", as.character(input$slideNETUP), "_cmi", as.character(input$slideNETCMI),"_gpp", as.character(input$slideNETGPP),"_led", as.character(input$slideNETLED),
                      "_lcc", as.character(input$slideNETLCC))
    
    # Custom criterion in the name only if it was used by the filter (layer has its column)
    if(!is.null(rv$layers_rv$criteria5) && isTruthy(input$slideNETcrit5) && rv$criteria5name() %in% names(filtered_sf_rep)){
      outName <- paste0(outName, "_", rv$criteria5name(), as.character(input$slideNETcrit5))
      subfolders <- c("cmi", "lcc", "gpp", "led", rv$criteria5name())
    }else{
      subfolders <- c("cmi", "lcc", "gpp", "led")
    }
    
    st_write(filtered_sf_rep, dsn = file.path(rv$outdir(), "output/KBA_analysis.gpkg"), layer = outName, driver = "GPKG", append = FALSE)
    
    source_parent_dir <- file.path(rv$outdir(), rv$netDir())
    destination_parent_dir <- file.path(rv$outdir(), "output/plot", outName)
    
    # Ensure the destination subdirectories exist
    for (subfolder in subfolders) {
      dir.create(file.path(destination_parent_dir, subfolder), recursive = TRUE, showWarnings = FALSE)
    }
    
    # Get the list of networks from the sf object
    network_names <- filtered_sf_rep$network
    
    # Iterate over each subfolder
    for (subfolder in subfolders) {
      for (network in network_names) {
        # Define source and destination file paths
        source_file <- file.path(source_parent_dir, subfolder, paste0(network, ".png"))
        destination_file <- file.path(destination_parent_dir, subfolder, paste0(network, ".png"))
        
        # Check if the source file exists before copying
        if (file.exists(source_file)) {
          file.copy(source_file, destination_file, overwrite = TRUE)
        }
      }
    }
    
    showModal(modalDialog(
      title = "Filtered KBAs/protected_areas downloaded",
      paste0("Filtered KBAs/protected_areas were downloaded in the KBA_analysis.gpkg  under the name ", outName, " found in ", rv$outdir(), "/output"),
      easyClose = TRUE,
      footer = modalButton("OK"))
    )
  })  
}
