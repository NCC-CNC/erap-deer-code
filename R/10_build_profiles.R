# Builds one landscape-resiliency-assessment PDF per row of 09_gather_and_
# write.R's final attributes table, from erap_template.html -- same pattern
# as conservation-profiles' R/06_build_profile_html.R: inject a JSON object
# into the template between its BEGIN/END_REPORT_DATA markers, write a temp
# HTML next to the template (so the fonts/ and logo relative paths resolve),
# then pagedown::chrome_print() each one to PDF.
#
# Three inputs aren't already shaped the way the template needs them:
#  - Species header counts (total/at-risk species, how many of each need
#    more protection) aren't in any existing checkpoint -- species_summary.csv
#    is grouped by Source (data provider), not by Theme, so there's no
#    ready-made SAR/non-SAR split. Computed here directly from
#    species_table.csv's per-species rows instead.
#  - actions_table.csv's own Description/Action CMP 2.0/Indicator/Trigger
#    condition/"Map viewer name" columns are a snapshot of the reference
#    table joined in at whatever 08_actions.R run last wrote the checkpoint --
#    stale the moment the reference xlsx is edited afterwards without a full
#    pipeline rerun (confirmed: the checkpoint's ABC5 description still read
#    "...not triggered by the 20% rule" after the live xlsx was updated to
#    15%, matching the ABC4 threshold fix). Only landscape_id/ID/
#    Landscape_value are kept from actions_table.csv here; every
#    human-readable field is re-joined fresh from the live reference xlsx by
#    ID, so profiles always reflect its current wording.
#  - Indigenous territories (data_prep/"12 intersect_indigenous_territories.py")
#    aren't read into this pipeline anywhere else -- read directly from its
#    own output CSV (setup.toml's new [territories] section).
#
# French localization: every build_profiles()/build_report_data() call takes
# a `lang` ("en" or "fr") that picks the right TEMPLATE_LABELS entry (the
# template's own UI chrome -- see erap_template.html's LABELS object, same
# keys) and DATA_LABELS entry (pressure/habitat display names, month names
# for generated_date). Both lists must keep the same keys in "en" and "fr".
PRESSURE_COLS       <- c("energy_pcnt", "forestry_pcnt", "transport_low_pcnt", "transport_high_pcnt", "agriculture_pcnt", "builtup_pcnt")
HABITAT_AREA_TYPES   <- c("forest", "grassland", "wetland", "peatlands", "lakes")
HABITAT_LINEAR_TYPES <- c("rivers", "coastline")

DATA_LABELS <- list(
  en = list(
    pressures = c(
      energy_pcnt         = "Energy and mining",
      forestry_pcnt       = "Forestry",
      transport_low_pcnt  = "Transport \u2014 lower intensity",
      transport_high_pcnt = "Transport \u2014 higher intensity",
      agriculture_pcnt    = "Agriculture",
      builtup_pcnt        = "Urban and built up"
    ),
    habitat_area = c(
      forest    = "Forest",
      grassland = "Grassland",
      wetland   = "Wetland",
      peatlands = "Peatlands",
      lakes     = "Lakes"
    ),
    habitat_linear = c(
      rivers    = "Rivers",
      coastline = "Coastline"
    ),
    months = c("January", "February", "March", "April", "May", "June",
               "July", "August", "September", "October", "November", "December")
  ),
  fr = list(
    pressures = c(
      energy_pcnt         = "Production d'énergie et secteur minier",
      forestry_pcnt       = "Exploitation forestière",
      transport_low_pcnt  = "Transport — faible intensité",
      transport_high_pcnt = "Transport — haute intensité",
      agriculture_pcnt    = "Agriculture",
      builtup_pcnt        = "Milieux urbains et bâtis"
    ),
    habitat_area = c(
      forest    = "Forêts",
      grassland = "Prairies",
      wetland   = "Milieux humides",
      peatlands = "Tourbières",
      lakes     = "Lacs"
    ),
    habitat_linear = c(
      rivers    = "Rivières",
      coastline = "Côtes"
    ),
    months = c("janvier", "février", "mars", "avril", "mai", "juin",
               "juillet", "août", "septembre", "octobre", "novembre", "décembre")
  )
)

# TEMPLATE_LABELS' "en" entry must always mirror erap_template.html's own
# LABELS object key-for-key -- render_profile_pdf() injects whichever
# TEMPLATE_LABELS[[lang]] entry is passed to it in place of that object.
TEMPLATE_LABELS <- list(
  en = list(
    locale = "en-CA",
    eyebrow = "Landscape resiliency assessment",
    areaLabel = "Area",
    areaUnit = "ha",
    ecozoneLabel = "Ecozone(s)",
    logoAlt = "Nature Conservancy of Canada",
    footerOrg = "Nature Conservancy of Canada",
    footerGenerated = "Assessment generated",
    pageLabel1 = "Page 1/2",
    pageLabel2 = "Page 2/2",
    overviewTitle = "Overview",
    tileAreaProtected = "Area protected",
    tileWtw = "Where to Work priority",
    speciesAllTitle = "All species",
    speciesTotalLabel = "total species",
    speciesNeedProtectionLabel = "need more protection",
    speciesAtRiskTitle = "Species at risk",
    speciesAtRiskLabel = "at risk",
    intactnessTitle = "Landscape intactness",
    donutAriaTemplate = "Landscape intactness: intact {intactPct} percent, of which {protIntactPct} percent is protected; modified {modifiedPct} percent, of which {protModifiedPct} percent is protected",
    donutIntactLabel = "INTACT",
    colProtected = "Protected",
    colUnprotected = "Unprotected",
    colTotal = "Total",
    rowIntact = "Intact",
    rowModified = "Modified",
    intactHeadlineTemplate = "{pct}% of landscape is intact",
    unprotectedNone = "There is no unprotected area left in this landscape",
    unprotectedAllIntact = "Unprotected areas are all intact",
    unprotectedAllModified = "Unprotected areas are all modified",
    unprotectedMostlyIntact = "Unprotected areas are mostly intact",
    unprotectedMostlyModified = "Unprotected areas are mostly modified",
    unprotectedMix = "Unprotected areas are a mix of intact and modified land",
    pressuresTitle = "Pressures \u2014 % of landscape*",
    pressuresFootnote = "*Pressures can overlap so sums may not match modified %",
    habitatAreaTitle = "Area habitats - protection and goals",
    habitatAreaFootnote = "Small white bars show % of landscape covered. Habitats can overlap so sum may exceed 100%. Large bars show % of habitat protected relative to a 30% goal and a Where to Work goal for adequate species protection.",
    habitatLinearTitle = "Linear habitats - protection and goals",
    habOfLandscape = "of landscape",
    habProtectedLabel = "Protected:",
    hab30GoalLabel = "30% goal",
    habWtwGoalLabel = "WTW goal:",
    habLinearInLandscape = "in landscape",
    habLinearKmUnit = "km",
    actionsTitle = "Action recommendations",
    actionsEmpty = "No actions are currently recommended for this landscape.",
    territoriesTitle = "Indigenous territories",
    territoriesIntroTemplate = "List shows the % of the landscape covered by the territory, and the % of the full territory that falls in the landscape. Map data provided by {link} for educational and non-commercial use.",
    territoriesLinkText = "Native Land Digital",
    territoriesExampleTemplate = "List rows can be read as follows: {pctLandscape}% of the landscape is covered by the {name} territory, representing {pctTerritory}% of the total territory area",
    territoriesEmpty = "No Indigenous territories are recorded for this landscape in native-land.ca's dataset.",
    terrColTerritory = "Territory",
    terrColLandPct = "Land %",
    terrColTerrPct = "Terr %",
    pctSuffix = "%",
    decimalSep = "."
  ),
  # French from the translation team's workbook ("ERAP report card translation
  # workbook_BIL.xlsx"). French typography: non-breaking space ( ) before
  # ":" and "%", decimal comma -- pctSuffix/decimalSep apply the same rule to
  # numbers the template formats itself.
  fr = list(
    locale = "fr-CA",
    eyebrow = "Évaluation de la résilience à l'échelle du paysage",
    areaLabel = "Superficie",
    areaUnit = "ha",
    ecozoneLabel = "Ecozone(s)",
    logoAlt = "Conservation de la nature Canada",
    footerOrg = "Conservation de la nature Canada",
    footerGenerated = "Évaluation générée",
    pageLabel1 = "Page 1/2",
    pageLabel2 = "Page 2/2",
    overviewTitle = "Aperçu",
    tileAreaProtected = "Superficie protégée",
    tileWtw = "Priorité Où travailler",
    speciesAllTitle = "Toutes les espèces",
    speciesTotalLabel = "espèces au total",
    speciesNeedProtectionLabel = "doivent être mieux protégées",
    speciesAtRiskTitle = "Espèces en péril",
    speciesAtRiskLabel = "en péril",
    intactnessTitle = "Intégrité du paysage",
    donutAriaTemplate = "Intégrité du paysage : {intactPct} % de superficie intacte, dont {protIntactPct} % protégée; {modifiedPct} % de superficie modifiée, dont {protModifiedPct} % protégée.",
    donutIntactLabel = "INTACT",
    colProtected = "Protégé",
    colUnprotected = "Non protégé",
    colTotal = "Total",
    rowIntact = "Intact",
    rowModified = "Modifié",
    intactHeadlineTemplate = "{pct} % du paysage est intact",
    unprotectedNone = "Aucune zone non protégée restante dans ce paysage.",
    unprotectedAllIntact = "Les zones non protégées sont toutes intactes.",
    unprotectedAllModified = "Les zones non protégées sont toutes modifiées.",
    unprotectedMostlyIntact = "Les zones non protégées sont principalement intactes.",
    unprotectedMostlyModified = "Les zones non protégées sont principalement modifiées.",
    unprotectedMix = "Les zones non protégées comprennent des parties intactes et modifiées.",
    pressuresTitle = "Pressions — % du paysage*",
    pressuresFootnote = "Les pressions peuvent se chevaucher - le total peut donc différer du % de zones modifiées.",
    # DRAFT -- the six hab* strings marked below are not from the translation
    # team yet (habitat section was redesigned after the workbook went out);
    # pending their review, along with the new term "Habitats surfaciques".
    habitatAreaTitle = "Habitats surfaciques — protection et objectifs",  # DRAFT
    habitatAreaFootnote = "Les petites barres blanches indiquent le % du paysage couvert. Les habitats peuvent se chevaucher - le total peut donc dépasser 100 %. Les grandes barres indiquent le % de l’habitat protégé par rapport à un objectif de 30 % et à un objectif Priorité Où travailler pour une protection adéquate des espèces.",  # DRAFT
    habitatLinearTitle = "Habitats linéaires — protection et objectifs",  # DRAFT
    habOfLandscape = "du paysage",
    habProtectedLabel = "Protégé :",  # DRAFT
    hab30GoalLabel = "Objectif 30 %",  # DRAFT
    habWtwGoalLabel = "Objectif Où travailler :",  # DRAFT
    habLinearInLandscape = "au sein du paysage",
    habLinearKmUnit = "km",
    actionsTitle = "Recommandations d'actions",
    actionsEmpty = "Aucune action recommandée dans ce paysage pour l'instant",
    territoriesTitle = "Territoires autochtones",
    territoriesIntroTemplate = "La liste indique le % du paysage qu’occupe le territoire et le % de sa superficie totale compris dans le paysage. Données cartographiques de {link} à usage éducatif et non commercial.",
    territoriesLinkText = "Native Land Digital",
    territoriesExampleTemplate = "La liste se lit comme suit : le territoire {name} occupe {pctLandscape} % du paysage, soit {pctTerritory} % de la superficie totale du territoire",
    territoriesEmpty = "Les données de native-land.ca ne répertorient aucun territoire autochtone dans ce paysage.",
    terrColTerritory = "Territoire",
    terrColLandPct = "% pays.",
    terrColTerrPct = "% terr.",
    pctSuffix = " %",
    decimalSep = ","
  )
)

# ECOREGION_NAME_FR is a true translation of this landscape's own name only
# when name_col is itself ECOREGION_NAME_EN (the ecoregions run) -- for
# Priority Landscapes that column instead lists the ecoregion(s) the
# landscape overlaps, so it must never stand in for the landscape's own
# name there. Priority Landscape names are the same in both languages
# (confirmed with Marc), so they fall through to landscape_id unchanged.
landscape_display_name <- function(row, lang, name_col) {
  has_fr_name <- lang == "fr" && identical(name_col, "ECOREGION_NAME_EN") &&
    !is.na(row$ECOREGION_NAME_FR) && nzchar(row$ECOREGION_NAME_FR)
  if (has_fr_name) row$ECOREGION_NAME_FR else row$landscape_id
}

# English: "November 25, 2026"; French: "25 novembre 2026" (day-month-year,
# no comma -- standard French date order, not a numeral house style).
format_generated_date <- function(date, lang) {
  month_name <- DATA_LABELS[[lang]]$months[as.integer(format(date, "%m"))]
  day  <- as.integer(format(date, "%d"))
  year <- format(date, "%Y")
  if (lang == "fr") paste0(day, " ", month_name, " ", year) else paste0(month_name, " ", day, ", ", year)
}

# "Need more protection" reuses the same per-species boolean
# summarise_species_tab() already sums per Source (Canada_Protection_Gap_km2 > 0
# OR Landscape_Protection_Gap_km2 > 0 -- a national or landscape-level
# shortfall), applied here per Theme instead: all species for the "All
# species" card, Theme == "SAR (NCC AOH)" for "Species at risk".
species_header_counts <- function(species_tab, id) {
  sub <- species_tab[species_tab$landscape_id == id, ]
  needs_protection <- sub$Canada_Protection_Gap_km2 > 0 | sub$Landscape_Protection_Gap_km2 > 0
  is_sar <- sub$Theme == "SAR (NCC AOH)"
  list(
    total                = nrow(sub),
    needProtection       = sum(needs_protection),
    atRisk               = sum(is_sar),
    atRiskNeedProtection = sum(is_sar & needs_protection)
  )
}

build_report_data <- function(row, species_tab, actions_tab, territories_tab, logo_path, generated_date, lang = "en", name_col = NULL) {
  id <- row$landscape_id
  L  <- DATA_LABELS[[lang]]

  pressures <- lapply(PRESSURE_COLS, function(col) {
    list(name = unname(L$pressures[[col]]), pct = row[[col]])
  })
  pressures <- pressures[order(-vapply(pressures, `[[`, numeric(1), "pct"))]

  habitat_area <- lapply(HABITAT_AREA_TYPES, function(hab) {
    list(
      name         = unname(L$habitat_area[[hab]]),
      coverPct     = row[[paste0("pcnt_landscape_", hab, "_cover")]],
      ha           = row[[paste0(hab, "_ha")]],
      protectedPct = row[[paste0("pcnt_", hab, "_protected")]],
      wtwPct       = row[[paste0("pcnt_", hab, "_wtw")]]
    )
  })
  habitat_area <- habitat_area[order(-vapply(habitat_area, `[[`, numeric(1), "coverPct"))]

  habitat_linear <- lapply(HABITAT_LINEAR_TYPES, function(hab) {
    list(
      name         = unname(L$habitat_linear[[hab]]),
      km           = row[[paste0(hab, "_km")]],
      protectedPct = row[[paste0("pcnt_", hab, "_protected")]],
      wtwPct       = row[[paste0("pcnt_", hab, "_wtw")]]
    )
  })
  habitat_linear <- habitat_linear[order(-vapply(habitat_linear, `[[`, numeric(1), "km"))]

  sp <- species_header_counts(species_tab, id)

  landscape_actions <- actions_tab[actions_tab$landscape_id == id, ]
  actions <- if (nrow(landscape_actions) == 1 && landscape_actions$ID[1] == "No recommended actions") {
    list()
  } else {
    lapply(seq_len(nrow(landscape_actions)), function(i) {
      list(title = landscape_actions$`Map viewer name`[i], description = landscape_actions$Description[i])
    })
  }

  landscape_territories <- territories_tab[territories_tab$landscape_id == id, ]
  landscape_territories <- landscape_territories[order(-landscape_territories$overlap_km2, landscape_territories$NATION_NAME), ]
  territories <- lapply(seq_len(nrow(landscape_territories)), function(i) {
    list(
      name          = landscape_territories$NATION_NAME[i],
      url           = landscape_territories$NATION_URL[i],
      pctLandscape  = landscape_territories$overlap_pcnt_landscape[i],
      pctTerritory  = landscape_territories$overlap_pcnt_territory[i]
    )
  })

  ecozone_name <- if (lang == "fr") row$ECOZONE_NAME_FR else row$ECOZONE_NAME_EN

  list(
    landscapeName = landscape_display_name(row, lang, name_col),
    areaHa        = round(row$landscape_ha, 0),
    ecozone       = ecozone_name,
    logoUrl       = logo_path,
    generatedDate = generated_date,
    overview      = list(protectedPct = row$protected_pcnt, wtwPct = row$wtw_percent),
    species       = sp,
    intactness    = list(
      intactPct              = row$intact_pcnt,
      modifiedPct            = row$modified_pcnt,
      protectedIntactPct     = row$protected_intact_pcnt,
      protectedModifiedPct   = row$protected_modified_pcnt,
      unprotectedIntactPct   = row$unprotected_intact_pcnt,
      unprotectedModifiedPct = row$unprotected_modified_pcnt
    ),
    pressures     = pressures,
    habitatArea   = habitat_area,
    habitatLinear = habitat_linear,
    actions       = actions,
    territories   = territories
  )
}

render_profile_pdf <- function(report_data, labels, output_path, template_path) {
  json_str   <- jsonlite::toJSON(report_data, auto_unbox = TRUE, pretty = TRUE)
  labels_str <- jsonlite::toJSON(labels, auto_unbox = TRUE, pretty = TRUE)
  html_text  <- paste(readLines(template_path, encoding = "UTF-8", warn = FALSE), collapse = "\n")

  html_text <- sub(
    "(?s)/\\* >>> BEGIN_REPORT_DATA[^*]*\\*/.*?/\\* >>> END_REPORT_DATA <<< \\*/",
    paste0("/* >>> BEGIN_REPORT_DATA (pipeline replaces this object) <<< */\nconst REPORT_DATA = ",
           json_str,
           ";\n/* >>> END_REPORT_DATA <<< */"),
    html_text,
    perl = TRUE
  )
  html_text <- sub(
    "(?s)/\\* >>> BEGIN_LABELS[^*]*\\*/.*?/\\* >>> END_LABELS <<< \\*/",
    paste0("/* >>> BEGIN_LABELS (pipeline replaces this object) <<< */\nconst LABELS = ",
           labels_str,
           ";\n/* >>> END_LABELS <<< */"),
    html_text,
    perl = TRUE
  )

  # Write next to the template so its relative fonts/ and logo paths resolve.
  tmp_html <- tempfile(fileext = ".html", tmpdir = normalizePath(dirname(template_path), mustWork = FALSE))
  on.exit(unlink(tmp_html), add = TRUE)
  writeLines(html_text, tmp_html, useBytes = TRUE)

  # --no-sandbox: Chrome/Edge's sandbox needs OS-level process isolation
  # that's often blocked under a restricted server/service account, which
  # otherwise crashes the render process mid-print (surfaces as a WebSocket
  # connection reset, not a clean error) -- same flag conservation-profiles
  # uses for the same reason.
  pagedown::chrome_print(
    tmp_html,
    output = normalizePath(output_path, mustWork = FALSE),
    wait = 5,
    extra_args = c("--disable-gpu", "--no-sandbox")
  )
}

# PDF file name for a landscape_id. Also used by data_prep's SharePoint link
# script, so links always match the uploaded file names. Vectorised.
profile_file_name <- function(landscape_id, lang = "en") {
  # Transliterate accents (e.g. french names) so each becomes its closest
  # ascii letter rather than an underscore.
  safe_name <- iconv(landscape_id, from = "UTF-8", to = "ASCII//TRANSLIT")
  # " - " (e.g. "BC - Northwest") becomes one underscore; a bare compound
  # hyphen (e.g. "Algonquin-Lake Nipissing") is kept.
  safe_name <- gsub("\\s+-\\s+", "_", safe_name)
  safe_name <- gsub("[^A-Za-z0-9_-]+", "_", safe_name)
  # _FR suffix so English and French PDFs can share one folder (e.g. SharePoint).
  paste0(safe_name, if (lang == "fr") "_FR" else "", ".pdf")
}

# lang selects both label sets above and the output subfolder
# (profiles_dir/eng or profiles_dir/fr) and logo (cfg$report$logo_path vs
# logo_path_fr), so an "en" and an "fr" build never collide or mix text.
build_profiles <- function(cfg, final_tab, species_tab, actions_tab, lang = "en") {
  print(paste0("10 build profiles (", lang, ")..."))

  template_path <- cfg$report$template_path
  logo_path     <- if (lang == "fr") cfg$report$logo_path_fr else cfg$report$logo_path
  profiles_dir  <- file.path(cfg$report$profiles_dir, if (lang == "fr") "fr" else "eng")
  if (!dir.exists(profiles_dir)) dir.create(profiles_dir, recursive = TRUE)

  # French action text comes from the reference xlsx's "Map viewer name (FR)"/
  # "Description (FR)" columns; falls back to English if those are missing.
  actions_ref_raw <- readxl::read_excel(cfg$actions$actions_reference_path)
  title_col <- if (lang == "fr" && "Map viewer name (FR)" %in% names(actions_ref_raw)) "Map viewer name (FR)" else "Map viewer name"
  desc_col  <- if (lang == "fr" && "Description (FR)"    %in% names(actions_ref_raw)) "Description (FR)"    else "Description"
  actions_ref <- actions_ref_raw[, c("ID", title_col, desc_col)]
  names(actions_ref) <- c("ID", "Map viewer name", "Description")
  actions_tab <- actions_tab[, c("landscape_id", "ID", "Landscape_value")] |>
    dplyr::left_join(actions_ref, by = "ID")

  territories_tab <- readr::read_csv(cfg$territories$territories_path, show_col_types = FALSE)
  names(territories_tab)[names(territories_tab) == cfg$landscape$name_col] <- "landscape_id"

  generated_date <- format_generated_date(Sys.Date(), lang)
  labels         <- TEMPLATE_LABELS[[lang]]

  for (i in seq_len(nrow(final_tab))) {
    row <- final_tab[i, ]
    print(paste0("  ", i, "/", nrow(final_tab), ": ", row$landscape_id))
    report_data <- build_report_data(row, species_tab, actions_tab, territories_tab, logo_path, generated_date, lang, cfg$landscape$name_col)
    output_path <- file.path(profiles_dir, profile_file_name(row$landscape_id, lang))
    render_profile_pdf(report_data, labels, output_path, template_path)
  }
}
