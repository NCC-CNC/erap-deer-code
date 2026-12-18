# Geometry types sf uses for features with true curves (arcs). Many tools,
# including exactextractr, only accept plain polygons and lines.
CURVED_POLYGON_TYPES <- c("CURVEPOLYGON", "MULTISURFACE")
CURVED_LINE_TYPES    <- c("CIRCULARSTRING", "COMPOUNDCURVE", "MULTICURVE")

read_feature <- function(feature_path, bbox = NULL){

  # spatial pre-filter (GDAL-level, via wkt_filter) -- lets callers avoid
  # reading national-scale layers in full when only a small AOI is needed
  wkt_filter <- if (!is.null(bbox)) sf::st_as_text(sf::st_as_sfc(bbox)) else character(0)

  # shp
  if(endsWith(feature_path, ".shp")){
    return(sf::st_read(feature_path, quiet = TRUE, wkt_filter = wkt_filter))
  # gdb
  } else if(grepl("\\.gdb", feature_path)){
    if(!grepl("\\.gdb/", feature_path))
      stop("GDB path must include a layer name (e.g. 'path/to/file.gdb/LayerName'). Got: ", feature_path)
    split_str <- strsplit(feature_path, ".gdb/")
    dsn   <- paste0(split_str[[1]][1], ".gdb")
    layer <- split_str[[1]][2]
    x <- sf::st_read(dsn, layer, quiet = TRUE, wkt_filter = wkt_filter)

    # A gdb layer can hold true curves (e.g. a boundary drawn with arcs in
    # ArcGIS). If so, read it again with GDAL converting the curves to straight
    # segments: type 6 = MULTIPOLYGON, 5 = MULTILINESTRING. The area is
    # unchanged (checked against arcpy).
    geom_types <- as.character(sf::st_geometry_type(x))
    if (any(geom_types %in% CURVED_POLYGON_TYPES)) {
      x <- sf::st_read(dsn, layer, quiet = TRUE, wkt_filter = wkt_filter, type = 6)
    } else if (any(geom_types %in% CURVED_LINE_TYPES)) {
      x <- sf::st_read(dsn, layer, quiet = TRUE, wkt_filter = wkt_filter, type = 5)
    }
    return(x)
  # csv
  } else if(endsWith(feature_path, ".csv")){
    return(read.csv(feature_path))
  } else{
    return(feature_path)
  }

  # gpkg
  # needs to be added
}
