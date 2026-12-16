# Builds one CSV per landscape set listing each landscape_id with the
# SharePoint URLs of its English and French report-card PDFs.
#
# File names come from profile_file_name() in R/10_build_profiles.R, the same
# function that names the PDFs, so links match the uploaded files. Each URL is
# checked against the local profiles folder (profiles_dir/eng and /fr); a
# missing local PDF is reported because its link will likely be broken too.
#
# Run from the repo root, after step 10 and the SharePoint upload.
# Output: ERAPs_v2/sharepoint_links_<set>.csv

source("R/10_build_profiles.R")

out_dir  <- "C:/Users/marc.edwards/Documents/PROJECTS/ERAPs_v2"
# Gitignored; create it with one line: sp_base = "https://<site>/<folder>"
sp_config <- "sharepoint_config.toml"
if (!file.exists(sp_config)) stop(sp_config, " not found in the repo root -- see comment above")
sp_base  <- RcppTOML::parseTOML(sp_config)$sp_base

# config -> SharePoint library holding both the English and _FR PDFs
sets <- list(
  ecoregions          = list(toml = "setup_ecoregions.toml",          library = "ERAP Ecoregion Report Cards"),
  priority_landscapes = list(toml = "setup_priority_landscapes.toml", library = "ERAP Priority Landscape Report Cards")
)

for (set_name in names(sets)) {
  s   <- sets[[set_name]]
  cfg <- RcppTOML::parseTOML(s$toml)
  final_tab <- readr::read_csv(
    file.path(cfg$landscape$output_dir, paste0(cfg$landscape$output_name, "_attributes.csv")),
    show_col_types = FALSE
  )

  lib_url <- paste0(sp_base, "/", utils::URLencode(s$library))
  file_en <- profile_file_name(final_tab$landscape_id, "en")
  file_fr <- profile_file_name(final_tab$landscape_id, "fr")

  links <- data.frame(
    landscape_id      = final_tab$landscape_id,
    sharepoint_url_en = paste0(lib_url, "/", file_en),
    sharepoint_url_fr = paste0(lib_url, "/", file_fr)
  )

  if (anyDuplicated(c(file_en, file_fr))) stop(set_name, ": two landscapes map to the same PDF name")
  missing <- c(file_en[!file.exists(file.path(cfg$report$profiles_dir, "eng", file_en))],
               file_fr[!file.exists(file.path(cfg$report$profiles_dir, "fr", file_fr))])
  if (length(missing)) warning(set_name, ": no local PDF for ", paste(missing, collapse = ", "))

  out_csv <- file.path(out_dir, paste0("sharepoint_links_", set_name, ".csv"))
  readr::write_excel_csv(links, out_csv)  # BOM so Excel reads accented ids correctly
  cat(set_name, ":", nrow(links), "landscapes ->", out_csv, "\n")
}
