convertServer <- function(input, output, session, rv){

  # Download the whole project folder as a .zip: the only way to keep results made on the server
  # (its session folder is deleted when the session ends). The .zip can be opened again on the
  # server ("Open a saved project (.zip)") or unzipped into an output directory on a desktop.
  observe({
    shinyjs::toggleState("dwdProject", condition = !is.null(rv$outdir()) && dir.exists(rv$outdir()))
  })

  output$dwdProject <- downloadHandler(
    filename = function() paste0(rv$project_name(), "_", format(Sys.Date(), "%Y-%m-%d"), ".zip"),
    content = function(file) {
      withProgress(message = "Compressing project", value = 0.5, {
        zip_project(rv$outdir(), file)
      })
    },
    contentType = "application/zip"
  )

  observeEvent(input$dwdSHP,{
    
    if(file.exists(file.path(rv$outdir(), "output/KBA_analysis.gpkg"))){
      showModal(modalDialog(
        title = "Converting output data into shapefile",
        "Please wait",
        easyClose = TRUE,
        footer = NULL
      ))

      out_path <- file.path(rv$outdir(), "output")
      layers_info <- st_layers(file.path(rv$outdir(), "output/KBA_analysis.gpkg"))
      layers <- layers_info$name
      
      for(l in layers){
        i <- st_read(dsn = file.path(out_path, "KBA_analysis.gpkg"), layer = l)
        l_name <- str_replace_all(l, " ", "_")
        st_write(i, dsn = file.path(out_path, paste0(l_name, ".shp")), driver = "ESRI Shapefile", append = FALSE)
      }
      showModal(modalDialog(
        title = "Data converted",
        if (SERVER_MODE) "Data were converted to shapefiles in the project's output folder. Use 'Download project (.zip)' to get them."
        else "Data are now accessible as shapefile in the output folder. ",
        easyClose = TRUE,
        footer = modalButton("OK")
      ))
    } else {
      #Test on required layers
      showModal(modalDialog(
        title = "Missing Data",
        "No data were yet created. Please run the analysis prior to download data into shapefile. ",
        easyClose = TRUE,
        footer = modalButton("OK")
      ))
      return()
    }
  })

}