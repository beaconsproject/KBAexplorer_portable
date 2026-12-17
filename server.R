server = function(input, output, session) {
  
  # Reactive values 
  reactiveValsList <-  list(dirpath = reactiveVal(NULL),
                            project_name = reactiveVal(NULL),
                            outdir = reactiveVal(NULL),
                            display1_name = reactiveVal(),
                            display2_name = reactiveVal(),
                            display3_name = reactiveVal(),
                            layers_rv = reactiveValues(streams = NULL, 
                                                       planreg = NULL,
                                                       catchments = NULL,
                                                       lcc = NULL,
                                                       cmi = NULL,
                                                       gpp = NULL, 
                                                       led = NULL,
                                                       criteria5 = NULL,
                                                       pas_sf = NULL,
                                                       display1_sf = NULL,
                                                       display2_sf = NULL,
                                                       display3_sf = NULL),
                            layers_rv_4326 = reactiveValues(streams = NULL, 
                                                            planreg = NULL,
                                                            lcc = NULL,
                                                            cmi = NULL,
                                                            gpp = NULL, 
                                                            led = NULL,
                                                            criteria5 = NULL,
                                                            pas_sf = NULL),
                            nghbrs_reactive = reactiveVal(),
                            seed_reactive = reactiveVal(),
                            kba_sf_reactive = reactiveVal(NULL),
                            kba_reduce_reactive = reactiveVal(NULL),
                            mapped_kba_layer = reactiveVal("KBAs_reducedFALSE"),
                            kba_upstream_reactive = reactiveVal(NULL),
                            upstream_reactive = reactiveVal(NULL),
                            pas_sf_reactive = reactiveVal(NULL),
                            pas_upstream_reactive = reactiveVal(NULL),
                            poly_reactive = reactiveVal(),
                            upstream_network_reactive = reactiveVal(),
                            reactive_labelKBA = reactiveVal(NULL),
                            reactive_labelNET = reactiveVal(NULL),
                            reactive_labelVIEW = reactiveVal(NULL),
                            kba_init_label = reactiveVal(NULL),
                            network_reactive = reactiveVal(),
                            plotDir = reactiveVal(),
                            netDir = reactiveVal(),
                            viewDir = reactiveVal(),
                            selected_polygon = reactiveVal(NULL) , # Track the selected polygon on map
                            refarea_reactive = reactiveVal(NULL),
                            pas_ready = reactiveVal(FALSE),
                            filtered_kba = reactiveVal(NULL),
                            filtered_pas = reactiveVal(NULL),
                            filtered_rep = reactiveVal(NULL),
                            overlayGroups = reactiveVal(character()),
                            overlayKBA = reactiveVal(character()),
                            legendcrit =  reactiveVal(c("CMI", "LED", "GPP", "LCC")),
                            criteria5name = reactiveVal(NULL),
                            criteria_drawn = reactiveVal(FALSE),  # criteria rasters/legends already on the map
                            legend_data = reactiveVal(NULL),      # legend bins/labels computed once

                            
                            outfreqhydro = reactiveVal(
                              tibble(Variables = c("KBAs", "Reduced KBAs"), Count = NA_integer_)
                            ),
                            outfreqkba = reactiveVal(
                              tibble(Variables = c("KBAs", "Filtered KBAs", "PAs", "Filtered PAs"), Count = NA_integer_)
                            ),
                            outfreqnet = reactiveVal(
                              tibble(Variables = c("KBAs", "PAs", "Networks", "Filtered networks"), Count = NA_integer_)
                            ),
                            outfreqview = reactiveVal(
                              tibble(Variables = c("KBAs/PAs/Networks", "Filtered KBAs/PAs/Networks"), Count = NA_integer_)
                            )
  )
  
  output$overviewMD <- renderUI({
    HTML(markdown::markdownToHTML(text = overview_md_text, fragment.only = TRUE))
  })

  # User guide PDF (built by docs/build_userguide.R)
  output$dl_userguide <- downloadHandler(
    filename = "KBA_Analysis_User_Guide.pdf",
    content = function(file) file.copy("docs/userguide.pdf", file),
    contentType = "application/pdf"
  )
  # (BenchmarkBuilder, and the .NET runtime it needs on Windows, are checked in setParamsServer)
  ################################################################################################
  # RELOAD
  observeEvent(input$reload_btn, {
    session$reload()
  })
  
  # Render the initial map
  output$map <- renderLeaflet({
    
    intact_4326 <- intact %>% st_transform(4326)
    
    # Render initial map
    isolate({
      map <- leaflet(options = leafletOptions(attributionControl=FALSE)) %>%
        fitBounds(lng1 = -121, lat1 = 44, lng2 = -65, lat2 = 78)%>%
        addMapPane(name = "ground", zIndex=380) %>%
        addMapPane(name = "over", zIndex=420) %>%
        addProviderTiles("Esri.WorldTopoMap", group="Esri.WorldTopoMap") %>% 
        addProviderTiles("Esri.WorldImagery", group="Esri.WorldImagery") %>%
        addProviderTiles("Esri.WorldGrayCanvas", group = "Blank Background") %>%
        addPolygons(data=intact_4326, fill=T, stroke=F, fillColor='#99CC99', fillOpacity=0.5, group="Intact areas", options = leafletOptions(pane = "ground")) %>%
        addPolygons(data=bnd, color='grey', fill=F, weight=1, group="Canada extent", options = leafletOptions(pane = "ground")) %>%
        addLayersControl(position = "topright",
                         baseGroups=c("Esri.WorldTopoMap", "Esri.WorldImagery", "Blank Background"),
                         overlayGroups = reactiveValsList$overlayGroups(),
                         options = layersControlOptions(collapsed = FALSE))
    })
  })
   
  #Control on tab
  modalServer(input, output, session, reactiveValsList)

  # Changing tab: remove what the analyses put on the map (selected KBA/network of each tab, upstream,
  # View layer, criteria rasters and their legends). They come back when the user confirms on the new tab.
  # Legends are controls: clearGroup/hideGroup leave them, only removeControl takes them off
  # (one id per call: leaflet's removeControl ignores a vector of ids).
  observeEvent(input$tabs, {
    rv <- reactiveValsList
    labels <- c(rv$reactive_labelKBA(), rv$reactive_labelNET(), rv$reactive_labelVIEW())
    leafletProxy("map") %>%
      clearGroup(c(labels, "Upstream", "Potential KBAs/PAs/network",
                   "CMI", "GPP", "LED", "LCC", rv$criteria5name())) %>%
      removeControl("legendCMI") %>%
      removeControl("legendGPP") %>%
      removeControl("legendLED") %>%
      removeControl("legendLCC") %>%
      removeControl("legendCustom")
    rv$overlayGroups(setdiff(rv$overlayGroups(), c(labels, "Upstream")))
    rv$criteria_drawn(FALSE)   # draw_criteria() redraws rasters and legends on the next confirm
  })

  # Plots below the map: they follow the select input of the open tab
  # (Assess single KBAs: input$KBA, networks: input$network, View previous analysis: input$KBA_net).
  # Nothing is shown on other tabs, or when the select input is empty.
  output$images <- renderUI({
    rv <- reactiveValsList
    plots <- switch(input$tabs,
      tabKBA  = list(id = input$KBA,     prefix = "imageKBA",  dir = rv$plotDir()),
      tabNET  = list(id = input$network, prefix = "imageNET",
                     dir = if (isTruthy(rv$netDir())) file.path(rv$outdir(), rv$netDir())),
      tabVIEW = list(id = input$KBA_net, prefix = "imageVIEW", dir = rv$viewDir()),
      NULL)
    req(plots, isTruthy(plots$id), isTruthy(plots$dir), dir.exists(plots$dir))
    shiny::addResourcePath(plots$prefix, plots$dir)  # serve the images from the project folder

    image_box <- function(title, folder, box_id) {
      src <- paste0(plots$prefix, "/", folder, "/", plots$id, ".png")
      tags$div(id = box_id, class = "image-box",
               tags$div(class = "image-box-header", tags$span(title),
                        tags$button(type = "button", class = "image-expand-btn", onclick = paste0("toggleImageBox('", box_id, "')"), title = "Expand image",
                                    tags$i(class = "fa fa-expand"))),
               tags$div(class = "image-container", tags$img(src = src, class = "kba-image"))
      )
    }

    boxes <- list(image_box("CMI", "cmi", "cmi_box"),
                  image_box("GPP", "gpp", "gpp_box"),
                  image_box("LED", "led", "led_box"),
                  image_box("LCC", "lcc", "lcc_box"))
    if (!is.null(rv$layers_rv$criteria5)) {
      boxes[[5]] <- image_box(rv$criteria5name(), rv$criteria5name(), "criteria5_box")
    }
    tags$div(class = "image-box-container", boxes)
  })
  
  #Set input parameters
  setParamsServer(input, output, session, reactiveValsList)
  
  # Add display layers
  addDisplayServer(input, output, session, reactiveValsList)
  
  #Run BUILDER
  buildKBAServer(input, output, session, reactiveValsList)
  
  #Assess representation
  assessRepServer(input, output, session, reactiveValsList)
  
  #Build network
  buildNetServer(input, output, session,reactiveValsList)
  
  #Build network
  viewServer(input, output, session, reactiveValsList)

    #Convert to shp
  convertServer(input, output, session, reactiveValsList)
  
}