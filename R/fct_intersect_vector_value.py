# Vector-vector intersection helpers, shared with conservation-profiles.
#
# intersect_vector_values() replaces the old intersect_vector_value(): it
# returns {landscape_id: value} for every landscape in `landscape_fc` -- one
# function and approach for every landscape set and habitat file, whether
# `landscape_fc` has 1 landscape (conservation-profiles' custom-landscape
# case), 29 (Priority Landscapes), or 149 (ecoregions). Internally it loops
# one landscape at a time, intersects, and sums the clipped features
# directly (no dissolve), so all source data must be pre-dissolved -- see
# sum_measure() and #47. intersect_vector_geoms() loops the same way. The
# loop is deliberate: it keeps intersect_with_fallback()'s 0-row check (#24)
# per landscape, so one landscape silently dropping out is caught -- a bulk
# call across all landscapes would only catch an entirely empty result. Takes a
# single boundary only (no chaining) -- conservation-profiles and this repo
# only ever run either a single-boundary extraction or the landscape/
# protected/WTW triad, and the triad goes through
# intersect_vector_values_with_overlaps() instead (see its docstring).
#
# intersect_vector_values_with_overlaps() is for the total/protected/WTW
# triad specifically (04_habitat.R here; the equivalent custom-landscape
# calc in conservation-profiles): it reuses one landscape's input_fc ∩
# landscape clip across the total and every overlay (protected, WTW),
# instead of three separate intersect_vector_values() calls each re-deriving
# that same expensive clip from scratch. Plain intersect_vector_values() is
# still the right call wherever only one figure is needed
# (03_protected_intactness.R, 06_wtw.R, 08_actions.R).
#
# intersect_with_fallback() uses PairwiseIntersect, guarded, not plain
# classic Intersect -- classic Intersect alone was too slow against inputs
# the size of habitat_peatlands (17M+ features). Three real Pairwise bugs
# turned up earlier in this project: PairwiseIntersect silently returning 0
# rows at small scale (issue #24), memory/-workspace non-determinism in
# PairwiseIntersect/PairwiseDissolve (conservation-profiles commit d5a4c94),
# and PairwiseIntersect raising ERROR 160385 ("workspace is read only")
# against a freshly-rebuilt input geodatabase. The memory/-workspace bug is
# moot here (everything below writes to arcpy.env.scratchGDB, never
# memory/, and classic Intersect/Dissolve hit that same bug in memory/ --
# it was never Pairwise-specific). The other two are guarded explicitly in
# intersect_with_fallback(): a 0-row result retries with classic Intersect
# to confirm it's real, and ERROR 160385 falls back to classic Intersect
# outright.
#
# Dissolve stays classic (arcpy.management.Dissolve, via
# dissolve_with_repair() below), not PairwiseDissolve, as the FIRST thing
# tried -- Dissolve isn't the slow step, and classic Intersect/Dissolve
# raising a loud ERROR 160196 on self-intersecting geometry is exactly how
# the habitat_wetland and habitat_peatlands invalid-topology bugs got caught
# in the first place. PairwiseIntersect is known to tolerate invalid
# topology silently rather than erroring (see "13 repair_wetland_geometry.py"'s
# header) -- useful for speed, but it means a future bad-geometry input
# could produce a wrong answer with no error at all, rather than a loud
# failure to investigate. That's an accepted tradeoff for the Intersect step
# now that it's guarded for the two known Pairwise bugs, not a reason to
# avoid Pairwise here entirely -- just a reason classic Dissolve still runs
# first every time, with PairwiseDissolve only as dissolve_with_repair()'s
# last-resort tier (see that function's docstring) once every classic-tool
# option has already failed and raised its own loud error.
#
# Even on clean inputs, Intersect's own output can occasionally come out
# with self-intersecting geometry that then fails Dissolve with ERROR 160196
# ("Invalid Topology") -- seen with habitat_peatlands (17M+ features) and
# habitat_lakes (14.6M+ features), both against the Priority Landscapes
# boundary, with every input independently confirmed clean via
# CheckGeometry. dissolve_with_repair() below catches that specific error
# and retries after a RepairGeometry pass, rather than repairing
# unconditionally (too slow on inputs this size) -- ESRI validation first,
# then the stricter OGC validation if ESRI's repair still isn't enough
# (needed for the habitat_lakes case specifically).
#
# habitat_lakes went a step further: PairwiseIntersect's output there passed
# CheckGeometry cleanly (0 problems) both before and after ESRI/OGC repair,
# yet still failed Dissolve every time -- repair can't fix a problem
# CheckGeometry doesn't flag. Classic Intersect on the identical two inputs
# produced different output that CheckGeometry DID flag (13 self-
# intersections), and dissolved on the first try anyway. So
# dissolve_with_repair()'s third tier, when both repair tiers fail, is to
# redo the intersect step itself with classic Intersect and dissolve that
# instead -- not another repair pass on the Pairwise output.
#
# habitat_peatlands went further still: one specific landscape ("LP Boreal",
# 2.4M features, isolated by splitting the dissolve per landscape to find
# it) failed ALL of the above, plus MultipartToSinglepart and Integrate
# (0.001m tolerance) tried directly against it -- the other 28 landscapes in
# the same run all dissolved fine with plain classic Dissolve, so this
# wasn't a scale problem, just that one landscape's geometry. PairwiseDissolve
# succeeds on it, with a summed area matching the raw undissolved features
# exactly (0.0000% difference) -- confirmed deliberately, since silently
# trusting Pairwise's output here would repeat the exact risk this file
# otherwise avoids by keeping Dissolve classic. It's dissolve_with_repair()'s
# fourth and final tier: every classic-tool option still runs and still
# raises its own loud error first, on every call -- this only engages once
# all of them are already exhausted.
#
# Porting this file back into conservation-profiles replaces the old
# per-landscape intersect_vector_value(); call sites there change from
# `x <- intersect_vector_value(...)` to
# `x <- intersect_vector_values(...)[[landscape_id]]` -- see
# CONSERVATION_PROFILES_CHANGES.md (gitignored, repo root) for the tracked
# list of exactly what needs to change there. Note that conservation-profiles
# independently fixed a "memory/" workspace non-determinism bug on the OLD
# intersect_vector_value() (commit d5a4c94) since this file was first built
# here -- that fix (scratch-gdb intermediates, uuid-tagged names, try/finally
# cleanup) is already folded into intersect_vector_values() below, so porting
# this file replaces d5a4c94's fix with an equivalent one, not a regression.

import arcpy
import os
import sys
import time
import uuid

arcpy.env.overwriteOutput = True


def set_output_projection(reference_path):
    """Sets arcpy's output coordinate system to match a reference dataset,
    so vector intersect outputs land in the same projection as the rest of
    the pipeline."""
    arcpy.env.outputCoordinateSystem = arcpy.Describe(reference_path).spatialReference


def intersect_with_fallback(inputs, out_fc):
    """PairwiseIntersect (faster than classic Intersect, especially against
    large inputs like habitat_peatlands' 17M+ features), with two guards
    against its known failure modes -- see the module-level comment above
    for the history behind both:

    1. ERROR 160385 ("workspace is read only"): caught directly, falls back
       to classic Intersect outright.
    2. Silent 0-row result (#24): PairwiseIntersect can return 0 rows even
       where a real overlap exists, with no error at all. A 0-row result
       here is re-run with classic Intersect to confirm it's genuinely
       empty rather than trusting it -- costs nothing extra in the normal
       (nonzero) case.

    Kept as its own function (rather than inlining the call at each call
    site) so both intersect_vector_values() and intersect_vector_geoms()
    share one place to change tools again if needed.
    """
    try:
        arcpy.analysis.PairwiseIntersect(inputs, out_fc)
    except arcpy.ExecuteError as e:
        if "160385" not in str(e):
            raise
        arcpy.analysis.Intersect(inputs, out_fc)
        return out_fc

    if int(arcpy.management.GetCount(out_fc)[0]) == 0:
        arcpy.analysis.Intersect(inputs, out_fc)

    return out_fc


def dissolve_with_repair(fc, out_fc, dissolve_field, reintersect_inputs=None):
    """Classic arcpy.management.Dissolve, with a repair-and-retry fallback.
    Intersect's own output can come out with self-intersecting geometry even
    when both its inputs pass CheckGeometry cleanly -- seen with
    habitat_peatlands (17M+ features) against the Priority Landscapes
    boundary, and again with habitat_lakes (14.6M+ features) against the
    same boundary, both ERROR 160196 on Dissolve. RepairGeometry only runs
    when Dissolve actually fails this way, not on every call, since
    unconditionally repairing a layer that size would be slow and usually
    unnecessary.

    Tries RepairGeometry's default "ESRI" validation first, then falls back
    to the stricter "OGC" validation if ESRI's repair still leaves Dissolve
    failing. For habitat_lakes, neither was enough: PairwiseIntersect's
    output there passed CheckGeometry cleanly before AND after both repair
    passes, yet Dissolve kept failing anyway -- whatever is wrong with that
    geometry isn't something CheckGeometry/RepairGeometry can see, so no
    amount of repairing it will help.

    Pass reintersect_inputs (the two feature classes that were intersected
    to produce fc) to enable the next fix: redo the intersect with classic
    arcpy.analysis.Intersect instead of Pairwise, and dissolve that. Classic
    Intersect on habitat_lakes' identical inputs produced different output
    -- CheckGeometry flagged 13 self-intersections in it, more than
    Pairwise's "clean" output -- but it dissolved on the first try
    regardless. Without reintersect_inputs, that tier is skipped and the
    OGC-repair failure just propagates.

    habitat_peatlands' "LP Boreal" landscape (2.4M features) went past even
    that: still ERROR 160196 after the classic reintersect, and after
    MultipartToSinglepart and Integrate (0.001m tolerance) on top of that --
    whatever's wrong with it is invisible to CheckGeometry/RepairGeometry
    and untouched by precision fixes. PairwiseDissolve succeeds on it, with
    a summed area that matches the raw undissolved features exactly (0.0000%
    difference), so it's the true last resort here: classic Dissolve, both
    repair tiers, and the reintersect all still run first and all still
    raise their own loud errors on an ordinary bad-geometry input -- this
    only engages once every classic-tool option is already exhausted.
    """
    try:
        arcpy.management.Dissolve(fc, out_fc, dissolve_field)
        return
    except arcpy.ExecuteError as e:
        if "160196" not in str(e):
            raise

    try:
        arcpy.management.RepairGeometry(fc, "DELETE_NULL", "ESRI")
        arcpy.management.Dissolve(fc, out_fc, dissolve_field)
        return
    except arcpy.ExecuteError as e:
        if "160196" not in str(e):
            raise

    try:
        arcpy.management.RepairGeometry(fc, "DELETE_NULL", "OGC")
        arcpy.management.Dissolve(fc, out_fc, dissolve_field)
        return
    except arcpy.ExecuteError as e:
        if "160196" not in str(e) or reintersect_inputs is None:
            raise

    try:
        arcpy.analysis.Intersect(reintersect_inputs, fc)
        arcpy.management.Dissolve(fc, out_fc, dissolve_field)
        return
    except arcpy.ExecuteError as e:
        if "160196" not in str(e):
            raise

    arcpy.analysis.PairwiseDissolve(fc, out_fc, dissolve_field)


def select_one_landscape(landscape_fc, landscape_id_field, value):
    """Selects the single feature in landscape_fc whose landscape_id_field
    equals value, as a feature layer for use as an intersect input. Quotes
    the value only if landscape_id_field is text -- ecoregions and Priority
    Landscapes both key on a text NAME field today, but a future landscape
    set could use a numeric id."""
    field_type = arcpy.ListFields(landscape_fc, landscape_id_field)[0].type
    if field_type in ("String", "Date", "GUID"):
        escaped = str(value).replace("'", "''")
        clause = f"{landscape_id_field} = '{escaped}'"
    else:
        clause = f"{landscape_id_field} = {value}"
    layer = arcpy.management.MakeFeatureLayer(landscape_fc, f"lyr_{uuid.uuid4().hex[:8]}")
    arcpy.management.SelectLayerByAttribute(layer, "NEW_SELECTION", clause)
    return layer


def distinct_landscape_ids(landscape_fc, landscape_id_field):
    """Distinct values of landscape_id_field in landscape_fc, in a stable
    order -- the set of landscapes to loop over below."""
    return sorted({row[0] for row in arcpy.da.SearchCursor(landscape_fc, [landscape_id_field])})


def log_landscape_progress(name, index, total, start_time):
    """Prints one progress line per landscape in a per-landscape loop,
    with that landscape's own elapsed time -- the ecoregions run is 149
    landscapes against inputs up to 17M+ features, so a single stage-level
    print (e.g. "rivers (vector, terrestrial)...") can go a long time with
    no visible progress otherwise. flush=True so the line shows up
    immediately in a redirected/piped console instead of waiting for
    Python's own stdout buffer to fill."""
    print(f"    [{index}/{total}] {name}: {time.time() - start_time:.1f}s", flush=True)


def sum_measure(fc):
    """Sums planar area (ha, polygons) or length (km, polylines) over every
    feature in fc. Returns None if fc has no rows.

    Features are summed directly, not dissolved first: classic Dissolve
    splits very large results into several rows for the same id, which a
    single-row read silently undercounts (#47). Without a dissolve,
    overlapping features are counted twice, so every source layer passed
    to these functions (habitat, protected, WTW, landscapes) must be
    pre-dissolved / free of self-overlap."""
    if int(arcpy.management.GetCount(fc)[0]) == 0:
        return None
    desc = arcpy.Describe(fc)
    sr = desc.spatialReference
    if sr.type != "Projected":
        sys.exit(f"Projected coordinate system required to measure {fc} (got {sr.name})")
    if desc.shapeType == "Polygon":
        token, to_unit = "SHAPE@AREA", sr.metersPerUnit ** 2 / 10000  # -> ha
    elif desc.shapeType == "Polyline":
        token, to_unit = "SHAPE@LENGTH", sr.metersPerUnit / 1000  # -> km
    else:
        sys.exit(f"Unknown shape type\ndataset path: {fc}\nshape type: {desc.shapeType}")
    total = 0.0
    with arcpy.da.SearchCursor(fc, [token]) as cursor:
        for (v,) in cursor:
            if v:
                total += v
    return round(total * to_unit, 4)


def intersect_vector_values(input_fc, landscape_fc, landscape_id_field):
    """Computes the area (polygons, ha) or length (polylines, km) of
    input_fc within landscape_fc, per distinct landscape_id_field value in
    landscape_fc -- i.e. "how much of input_fc falls in each landscape".
    For the total/protected/WTW triad (habitat ∩ landscape ∩ protected or
    wtw), use intersect_vector_values_with_overlaps() instead -- this
    function only takes the one landscape/AOI boundary.

    Returns {landscape_id: value}, always a dict -- even for a single
    landscape (e.g. conservation-profiles' custom-landscape case). A
    landscape with no overlap simply has no key in the result; callers
    already treat a missing landscape_id as 0 (see e.g. 04_habitat.R's
    lookup_or_zero()), not an error.

    Loops over each landscape individually -- selecting one feature from
    landscape_fc, intersecting input_fc against it, then summing the
    clipped features with sum_measure(). Looping keeps the 0-row check in
    intersect_with_fallback() (#24) per landscape; don't collapse this into
    one bulk intersect. Source data must be pre-dissolved; see sum_measure()
    and #47.

    Intermediates are written to arcpy's scratch file geodatabase
    (arcpy.env.scratchGDB), not the "memory/" workspace -- conservation-profiles
    found intersects/dissolves into memory/ non-deterministic (identical
    calls returned different areas, dropping up to ~6% of habitat in chained
    landscape x protected/WTW intersects), with both PairwiseIntersect and
    classic Intersect, parallel processing on or off (see that repo's commit
    d5a4c94, "Avoid use of memory for intermediate files..."). Writing to a
    file gdb gave identical results on every repeat there. Names carry a
    per-call uuid tag since the scratch gdb, unlike memory/, is shared
    across concurrently running processes.
    """
    scratch = arcpy.env.scratchGDB
    values = {}

    landscape_names = distinct_landscape_ids(landscape_fc, landscape_id_field)
    for i, name in enumerate(landscape_names, 1):
        t0 = time.time()
        run_tag = uuid.uuid4().hex[:8]
        landscape_layer = None
        intermediates = []
        try:
            landscape_layer = select_one_landscape(landscape_fc, landscape_id_field, name)

            clipped = os.path.join(scratch, f"i_{run_tag}")
            intermediates.append(clipped)
            intersect_with_fallback([input_fc, landscape_layer], clipped)

            value = sum_measure(clipped)
            if value is not None:
                values[name] = value
        finally:
            if landscape_layer is not None:
                arcpy.management.Delete(landscape_layer)
            for out in intermediates:
                if arcpy.Exists(out):
                    arcpy.management.Delete(out)
            log_landscape_progress(name, i, len(landscape_names), t0)

    return values


def intersect_vector_values_with_overlaps(input_fc, landscape_fc, landscape_id_field, overlays):
    """Computes a habitat's plain total (area ha / length km within each
    landscape) together with its overlap against each of `overlays`, e.g.
    {"protected": protected_path, "wtw": wtw_path} -- the total/protected/
    WTW triad every vector habitat type in 04_habitat.R needs.

    Reuses the landscape-clipped input_fc intermediate across the total and
    every overlay, instead of calling intersect_vector_values() three
    separate times (once for the total, once per overlay) -- each of those
    calls would independently redo input_fc ∩ landscape from scratch, which
    is the single most expensive step for a large input_fc like
    habitat_peatlands (17M+ features) or habitat_lakes (14.6M+ features).
    Here that clip runs exactly once per landscape; every overlay is then
    just a cheap intersect of that already-small intermediate against
    overlays[name], which is itself far smaller than input_fc.

    Returns {"total": {landscape_id: value}, **{name: {landscape_id: value}
    for name in overlays}} -- same "missing landscape_id means 0" dict
    convention as intersect_vector_values(), for every key.

    Values are summed from the clipped features without a dissolve, so
    input_fc and every overlay must be pre-dissolved; see sum_measure()
    and #47.
    """
    scratch = arcpy.env.scratchGDB
    results = {"total": {}}
    for name in overlays:
        results[name] = {}

    landscape_names = distinct_landscape_ids(landscape_fc, landscape_id_field)
    for i, landscape_name in enumerate(landscape_names, 1):
        t0 = time.time()
        run_tag = uuid.uuid4().hex[:8]
        landscape_layer = None
        intermediates = []
        try:
            landscape_layer = select_one_landscape(landscape_fc, landscape_id_field, landscape_name)

            clipped = os.path.join(scratch, f"c_{run_tag}")
            intermediates.append(clipped)
            intersect_with_fallback([input_fc, landscape_layer], clipped)
            if int(arcpy.management.GetCount(clipped)[0]) == 0:
                continue  # no overlap at all -- total and every overlay stay 0 for this landscape

            results["total"][landscape_name] = sum_measure(clipped)

            for overlay_name, overlay_path in overlays.items():
                overlay_out = os.path.join(scratch, f"o_{overlay_name}_{run_tag}")
                intermediates.append(overlay_out)
                intersect_with_fallback([clipped, overlay_path], overlay_out)

                value = sum_measure(overlay_out)
                if value is not None:
                    results[overlay_name][landscape_name] = value
        finally:
            if landscape_layer is not None:
                arcpy.management.Delete(landscape_layer)
            for out in intermediates:
                if arcpy.Exists(out):
                    arcpy.management.Delete(out)
            log_landscape_progress(landscape_name, i, len(landscape_names), t0)

    return results


def intersect_vector_geoms(landscape_fc, clip_fc, landscape_id_field):
    """Like intersect_vector_values(), but for callers that need the actual
    clipped geometry afterward (e.g. to exact_extract a raster against it),
    not just a summed area -- 03_protected_intactness.R/04_habitat.R use
    this to build "protected area within each landscape"/"WTW opportunity
    within each landscape" once, then read the result into R and bulk
    exact_extract pressure/forest rasters against it per landscape_id, one
    call for every landscape at once instead of looping.

    Loops over each landscape individually -- selecting one feature from
    landscape_fc, intersecting and dissolving it against clip_fc on its
    own, then merging every landscape's result together.

    Classic Dissolve can split a very large landscape's result into several
    rows with the same landscape_id_field value (#47), so callers must
    combine rows per id rather than assume one row per landscape (see
    intersect_raster_values() in fct_intersect_raster_value.R).

    Returns the path to a feature class in arcpy's scratch gdb holding
    landscape_fc ∩ clip_fc, dissolved by landscape_id_field, for every
    landscape that has any overlap -- unlike intersect_vector_values()'s
    intermediates, this one is NOT deleted before returning, since the
    caller still needs to read it. Call delete_fc() on the returned path
    once done with it. A landscape with no overlap simply has no row in
    the result; callers should treat a missing landscape_id as 0, not an
    error.
    """
    scratch = arcpy.env.scratchGDB
    out_fc = os.path.join(scratch, f"g_{uuid.uuid4().hex[:8]}")
    per_landscape = []
    try:
        landscape_names = distinct_landscape_ids(landscape_fc, landscape_id_field)
        for i, name in enumerate(landscape_names, 1):
            t0 = time.time()
            run_tag = uuid.uuid4().hex[:8]
            landscape_layer = select_one_landscape(landscape_fc, landscape_id_field, name)
            intersected = os.path.join(scratch, f"x_{run_tag}")
            dissolved = os.path.join(scratch, f"d_{run_tag}")
            try:
                intersect_with_fallback([landscape_layer, clip_fc], intersected)
                if int(arcpy.management.GetCount(intersected)[0]) == 0:
                    continue
                dissolve_with_repair(
                    intersected, dissolved, landscape_id_field,
                    reintersect_inputs=[landscape_layer, clip_fc],
                )
                per_landscape.append(dissolved)
            finally:
                arcpy.management.Delete(landscape_layer)
                if arcpy.Exists(intersected):
                    arcpy.management.Delete(intersected)
                log_landscape_progress(name, i, len(landscape_names), t0)

        if per_landscape:
            arcpy.management.Merge(per_landscape, out_fc)
        else:
            arcpy.management.CreateFeatureclass(
                scratch, os.path.basename(out_fc), template=clip_fc,
                spatial_reference=arcpy.Describe(clip_fc).spatialReference,
            )
    finally:
        for fc in per_landscape:
            if arcpy.Exists(fc):
                arcpy.management.Delete(fc)
    # forward slashes -- R's read_feature() splits on the literal substring
    # ".gdb/", which a raw Windows backslash path (arcpy.env.scratchGDB's
    # native form) would never match
    return out_fc.replace("\\", "/")


def delete_fc(path):
    """Deletes an arcpy dataset -- used by R callers to clean up a
    persistent output from intersect_vector_geoms() once they're done
    reading it (e.g. after exact_extract()'ing a raster against it)."""
    if arcpy.Exists(path):
        arcpy.management.Delete(path)
