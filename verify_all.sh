#!/usr/bin/env bash
set -u

BIN="../dist/HelloPhotogrammetry"
INPUT="../test_runs/Rock36Images"
BASE_DIR="../verification_runs"
STAMP=$(date +"%Y%m%d_%H%M%S")
RUN_DIR="${BASE_DIR}/${STAMP}"
REPORT_FILE="${BASE_DIR}/report_${STAMP}.txt"

mkdir -p "${RUN_DIR}"

if [[ ! -x "${BIN}" ]]; then
    echo "Error: Binary not found or not executable at ${BIN}" | tee -a "${REPORT_FILE}"
    exit 1
fi

if [[ ! -d "${INPUT}" ]]; then
    echo "Error: Input dataset not found at ${INPUT}" | tee -a "${REPORT_FILE}"
    exit 1
fi

log_line() {
    echo "$1" | tee -a "${REPORT_FILE}"
}

SUITE_START=$(date +%s)
START_HUMAN=$(date "+%Y-%m-%d %H:%M:%S")
PASS_COUNT=0
FAIL_COUNT=0

log_line "======================================================================"
log_line "HelloPhotogrammetry Verification Suite"
log_line "Start Time : ${START_HUMAN}"
log_line "Binary     : ${BIN} (version: $("${BIN}" --version 2>&1 || echo "unknown"))"
log_line "Input Set  : ${INPUT}"
log_line "Output Dir : ${RUN_DIR}"
log_line "======================================================================"
log_line ""

run_test() {
    local name="$1"
    local expected_path="$2"
    shift 2
    local cmd=("$@")

    local t_start=$(date +%s)
    local t_stamp=$(date "+%H:%M:%S")
    log_line "[${t_stamp}] START: ${name}"
    log_line "  Options : ${cmd[*]:1}"

    local output_log="${RUN_DIR}/${name}.log"
    "${cmd[@]}" > "${output_log}" 2>&1
    local rc=$?

    local t_end=$(date +%s)
    local elapsed=$((t_end - t_start))

    local status="PASS"
    local detail=""

    if [[ ${rc} -ne 0 ]]; then
        status="FAIL"
        detail="Non-zero exit code (${rc})"
    elif [[ ! -e "${expected_path}" ]]; then
        status="FAIL"
        detail="Expected output missing: ${expected_path}"
    elif [[ -f "${expected_path}" ]]; then
        local bytes=$(stat -f%z "${expected_path}" 2>/dev/null || echo 0)
        if [[ ${bytes} -lt 10000 ]]; then
            status="FAIL"
            detail="Output file suspiciously small (${bytes} bytes)"
        else
            local mb=$(awk "BEGIN {printf \"%.2f MB\", ${bytes}/1048576}")
            detail="File OK (${mb})"
        fi
    elif [[ -d "${expected_path}" ]]; then
        local count=$(find "${expected_path}" -type f ! -name ".*" | wc -l | tr -d ' ')
        if [[ ${count} -eq 0 ]]; then
            status="FAIL"
            detail="Output directory empty"
        else
            detail="Directory OK (${count} files)"
        fi
    fi

    if [[ "${status}" == "PASS" ]]; then
        PASS_COUNT=$((PASS_COUNT + 1))
    else
        FAIL_COUNT=$((FAIL_COUNT + 1))
    fi

    log_line "  Result  : ${status} | Exit=${rc} | Time=${elapsed}s | ${detail}"
    if [[ "${status}" == "FAIL" ]]; then
        log_line "  --- Last 10 lines of ${output_log} ---"
        tail -n 10 "${output_log}" | sed 's/^/    /' | tee -a "${REPORT_FILE}"
        log_line "  --------------------------------------"
    fi
    log_line ""
}

# 1. Base USDZ + Metadata Stamping
run_test "01_base_usdz_metadata" \
    "${RUN_DIR}/01_base.usdz" \
    "${BIN}" "${INPUT}" "${RUN_DIR}/01_base.usdz" -d preview -o sequential -f high --author "VerifyBot" --copyright "© 2026" --config /dev/null

# 2. Quad Topology + Disable Object Masking
run_test "02_quads_unmasked" \
    "${RUN_DIR}/02_quads_unmasked.usdz" \
    "${BIN}" "${INPUT}" "${RUN_DIR}/02_quads_unmasked.usdz" -d preview --quads --disable-object-masking --config /dev/null

# 3. Custom Detail Budget (--max-polygons, --texture-size, --texture-format)
run_test "03_custom_detail_budget" \
    "${RUN_DIR}/03_custom.usdz" \
    "${BIN}" "${INPUT}" "${RUN_DIR}/03_custom.usdz" --max-polygons 25000 --texture-size 1k --texture-format jpeg --quads --config /dev/null

# 4. Unpacked Folder Export (OBJ / MTL / USDA + Textures)
mkdir -p "${RUN_DIR}/04_unpacked_folder"
run_test "04_unpacked_folder" \
    "${RUN_DIR}/04_unpacked_folder" \
    "${BIN}" "${INPUT}" "${RUN_DIR}/04_unpacked_folder" -d preview --quads --config /dev/null

# 5. Custom Config File Override (--config)
CFG_TEST="${RUN_DIR}/test_override.cfg"
cat << 'EOF' > "${CFG_TEST}"
detail=full
quads=true
author=ConfigAuthor
EOF
run_test "05_config_file_override" \
    "${RUN_DIR}/05_cfg.usdz" \
    "${BIN}" "${INPUT}" "${RUN_DIR}/05_cfg.usdz" --config "${CFG_TEST}" -d preview

# 6. Temp & Checkpoint Directory Redirects (--temp-dir, --checkpoint-dir)
run_test "06_temp_and_checkpoint_dirs" \
    "${RUN_DIR}/06_dirs.usdz" \
    "${BIN}" "${INPUT}" "${RUN_DIR}/06_dirs.usdz" -d preview --temp-dir "${RUN_DIR}/06_tmp" --checkpoint-dir "${RUN_DIR}/06_ckpt"

# 7. COLMAP Poses-Only + Bundled 95% JPG Images
run_test "07_colmap_jpg_bundle" \
    "${RUN_DIR}/07_colmap_jpg/images" \
    "${BIN}" "${INPUT}" --poses-only -o sequential -f high --colmap-dir "${RUN_DIR}/07_colmap_jpg/sparse/0"

# 8. COLMAP Poses-Only + PNG Images + Vision Foreground Masks
run_test "08_colmap_png_and_masks" \
    "${RUN_DIR}/08_colmap_png_masks/masks" \
    "${BIN}" "${INPUT}" --poses-only -o sequential -f high --image-format png --export-masks --colmap-dir "${RUN_DIR}/08_colmap_png_masks/sparse/0"

SUITE_END=$(date +%s)
TOTAL_ELAPSED=$((SUITE_END - SUITE_START))
END_HUMAN=$(date "+%Y-%m-%d %H:%M:%S")

log_line "======================================================================"
log_line "Verification Complete : ${END_HUMAN}"
log_line "Total Elapsed Time    : ${TOTAL_ELAPSED}s"
log_line "Summary               : ${PASS_COUNT} PASSED, ${FAIL_COUNT} FAILED"
log_line "Report Saved To       : ${REPORT_FILE}"
log_line "======================================================================"

[[ ${FAIL_COUNT} -eq 0 ]] && exit 0 || exit 1

