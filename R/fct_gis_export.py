# arcpy helpers for 11_gis_export.R -- clip one input layer to
# one Priority Landscape at a time, by selecting that landscape's feature by
# name rather than pre-splitting the landscape layer into per-landscape
# files. Output is the full clipped feature set, not dissolved -- unlike
# fct_intersect_vector_value.py's intersect_vector_values(), this is a GIS
# data export, not a summary statistic, so dissolving away the original
# features would lose exactly what the user needs.
#
# PairwiseIntersect first, same guard as intersect_with_fallback() in
# fct_intersect_vector_value.py (ERROR 160385 / a silent 0-row result --
# see that file's header for the history), duplicated here rather than
# imported since this clip skips the dissolve step entirely and so never
# hits the Dissolve-specific ERROR 160196 that file's dissolve_with_repair()
# guards against.

import arcpy

arcpy.env.overwriteOutput = True


def _select_landscape(landscape_fc, landscape_id_field, landscape_name):
    escaped = landscape_name.replace("'", "''")
    layer = arcpy.management.MakeFeatureLayer(landscape_fc, "landscape_sel")
    arcpy.management.SelectLayerByAttribute(layer, "NEW_SELECTION", f"{landscape_id_field} = '{escaped}'")
    return layer


def clip_vector_to_landscape(input_fc, landscape_fc, landscape_id_field, landscape_name, out_fc):
    """Clips input_fc to the single landscape feature named landscape_name,
    writing the full clipped feature set to out_fc."""
    layer = _select_landscape(landscape_fc, landscape_id_field, landscape_name)
    try:
        try:
            arcpy.analysis.PairwiseIntersect([input_fc, layer], out_fc)
        except arcpy.ExecuteError as e:
            if "160385" not in str(e):
                raise
            arcpy.analysis.Intersect([input_fc, layer], out_fc)
            return out_fc
        if int(arcpy.management.GetCount(out_fc)[0]) == 0:
            arcpy.analysis.Intersect([input_fc, layer], out_fc)
    finally:
        arcpy.management.Delete(layer)
    return out_fc


def copy_landscape_feature(landscape_fc, landscape_id_field, landscape_name, out_fc):
    """Copies the single landscape feature named landscape_name to out_fc --
    used to export the Priority Landscape polygon itself (terrestrial and
    marine) alongside the clipped input data."""
    layer = _select_landscape(landscape_fc, landscape_id_field, landscape_name)
    try:
        arcpy.management.CopyFeatures(layer, out_fc)
    finally:
        arcpy.management.Delete(layer)
    return out_fc


def ensure_file_gdb(folder, name):
    """Creates folder/name.gdb if it doesn't already exist."""
    import os
    gdb = os.path.join(folder, name)
    if not arcpy.Exists(gdb):
        arcpy.management.CreateFileGDB(folder, name)
    return gdb
