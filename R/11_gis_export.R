source("R/fct_read_raster.R")
reticulate::source_python("R/fct_gis_export.py", envir = globalenv())

# Exports a clipped copy of every pipeline input layer, one folder per
# Priority Landscape, as a data package for external users.
# Priority-Landscapes-only: a no-op when the active config has no
# [gis_export] section (the ecoregions run doesn't have one), so this can
# always be called at the end of __pipeline__.R regardless of which toml
# is active.
#
# Clips everything to the MARINE landscape polygon, not the terrestrial one
# most other steps use -- marine is the larger extent (it covers the same
# land area plus adjacent water), so clipping to it instead of terrestrial
# avoids cutting off the coastal/marine-adjacent slice of any input layer in
# the delivered package.
gis_export <- function(cfg, landscapes, species_tab) {
  print("11 gis_export...")

  if (is.null(cfg$gis_export)) {
    print("  no gis_export config for this landscape set -- skipping")
    return(invisible(NULL))
  }

  name_col         <- cfg$landscape$name_col
  marine_path      <- cfg$landscape$landscape_path_marine
  terrestrial_path <- cfg$landscape$landscape_path

  vector_inputs <- c(
    cfg$habitat_vector,
    list(
      protected_vector_path = cfg$protected_data$protected_vector_path,
      canada_wtw_2026        = cfg$protected_data$canada_wtw_2026
    )
  )
  raster_inputs <- c(list(habitat_forest = cfg$habitat_raster$habitat_forest), cfg$pressures_raster)

  for (landscape_name in landscapes$marine_sf$landscape_id) {
    print(paste0("  ", landscape_name, "..."))

    # Same folder-name sanitizing as 10_build_profiles.R's safe_name (see
    # that file for why: transliterate accents first so they become the
    # closest ascii letter rather than a bare underscore, collapse a
    # " - " separator to one underscore, then underscore anything else
    # outside [A-Za-z0-9_-]), plus an extra pass turning every remaining
    # dash into an underscore -- unlike the PDF filenames, these are
    # folder names nested under a shared GIS_output root, where a bare
    # "-" reads ambiguously next to the "_"-joined parts right beside it.
    safe_name <- iconv(landscape_name, from = "UTF-8", to = "ASCII//TRANSLIT")
    safe_name <- gsub("\\s+-\\s+", "_", safe_name)
    safe_name <- gsub("[^A-Za-z0-9_-]+", "_", safe_name)
    safe_name <- gsub("-", "_", safe_name)

    landscape_dir <- file.path(cfg$gis_export$output_dir, safe_name)
    rasters_dir   <- file.path(landscape_dir, "rasters")
    dir.create(rasters_dir, recursive = TRUE, showWarnings = FALSE)
    gdb_path <- ensure_file_gdb(landscape_dir, "vectors.gdb")

    for (name in names(vector_inputs)) {
      clip_vector_to_landscape(vector_inputs[[name]], marine_path, name_col, landscape_name, file.path(gdb_path, name))
    }

    copy_landscape_feature(terrestrial_path, name_col, landscape_name, file.path(gdb_path, "priority_landscape_terrestrial"))
    copy_landscape_feature(marine_path,      name_col, landscape_name, file.path(gdb_path, "priority_landscape_marine"))

    marine_row  <- landscapes$marine_sf[landscapes$marine_sf$landscape_id == landscape_name, ]
    marine_vect <- terra::vect(marine_row)
    for (name in names(raster_inputs)) {
      r      <- read_raster(raster_inputs[[name]])
      r_clip <- terra::crop(r, marine_vect, mask = TRUE)
      terra::writeRaster(r_clip, file.path(rasters_dir, paste0(name, ".tif")), overwrite = TRUE)
    }

    readr::write_excel_csv(
      species_tab[species_tab$landscape_id == landscape_name, ],
      file.path(landscape_dir, "species.csv")
    )
  }
}
